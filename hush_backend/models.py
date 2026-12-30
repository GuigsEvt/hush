"""Model catalog and manager: download (real byte progress, cancellable), delete, status.

Models live in the Hugging Face cache under <support dir>/models (HF_HOME points there).
A download runs in a child process (`python -m hush_backend.download`) so that
cancelling is a plain terminate; progress is the size of the repo folder on disk.
A model counts as installed only once its marker file exists in `installed/`.
"""

import json
import os
import shutil
from collections import deque
import subprocess
import sys
import threading
import time
from pathlib import Path

from .tinyasr import LIB as TINYASR_LIB

PARAKEET_LANGS = ["bg", "hr", "cs", "da", "nl", "en", "et", "fi", "fr", "de", "el", "hu", "it",
                  "lv", "lt", "mt", "pl", "pt", "ro", "sk", "sl", "es", "sv", "ru", "uk"]
COHERE_LANGS = ["ar", "de", "el", "en", "es", "fr", "it", "ja", "ko", "nl", "pl", "pt", "vi", "zh"]
TINYASR_LANGS = ["fr", "de", "en", "es", "it", "pt"]  # the languages of the packs listed in "files"


def _whisper_langs() -> list[str]:
    try:
        from mlx_whisper.tokenizer import LANGUAGES
        return list(LANGUAGES)
    except ImportError:
        return ["en", "fr", "de", "es", "it", "pt", "nl", "ja", "zh", "ko", "ru"]


# The only place the model catalog is defined.
CATALOG = [
    {"id": "parakeet-v3", "name": "Parakeet v3", "repo": "mlx-community/parakeet-tdt-0.6b-v3",
     "backend": "parakeet", "languages": PARAKEET_LANGS, "auto_detect": True, "fixed_language": False,
     "translate": False, "gated": False, "license": "CC-BY-4.0", "approx_bytes": 2_470_000_000,
     "note": "Fastest. 25 European languages, detected automatically."},
    {"id": "cohere-transcribe", "name": "Cohere Transcribe", "repo": "CohereLabs/cohere-transcribe-03-2026",
     "backend": "cohere", "languages": COHERE_LANGS, "auto_detect": False, "fixed_language": True,
     "translate": False, "gated": True, "license": "Apache-2.0", "approx_bytes": 4_150_000_000,
     "note": "Most accurate. 14 languages, pick one. Requires accepting the license on Hugging Face and a token."},
    {"id": "whisper-turbo", "name": "Whisper large-v3 turbo", "repo": "mlx-community/whisper-large-v3-turbo",
     "backend": "mlx", "languages": None, "auto_detect": True, "fixed_language": False,
     "translate": True, "gated": False, "license": "MIT", "approx_bytes": 1_610_000_000,
     "note": "About 100 languages. The only model that can translate to English."},
    # "files": the only files of the repo to download (it holds 11 GB: every language pack and checkpoint).
    {"id": "tinyasr", "name": "TinyASR", "repo": "TelegramMessenger/TinyASR",
     "files": ["models/fr-de.tzf.gz", "models/en-es-it-pt.tzf.gz", "models/tinylid.bin.gz",
               "models/silero_vad.onnx.gz"],
     "backend": "tinyasr", "languages": TINYASR_LANGS, "auto_detect": True, "fixed_language": False,
     "translate": False, "gated": False, "license": "Apache-2.0", "approx_bytes": 70_000_000,
     "note": "Experimental. Tiny and instant, less accurate. 6 languages. By Telegram."},
]
if not TINYASR_LIB.exists():  # built by macos/scripts/tinyasr.sh; without it the model cannot run
    CATALOG = [m for m in CATALOG if m["backend"] != "tinyasr"]
BY_ID = {m["id"]: m for m in CATALOG}


def languages(model_id: str) -> list[str]:
    return BY_ID[model_id]["languages"] or _whisper_langs()


def hf_url(model_id: str) -> str:
    return f"https://huggingface.co/{BY_ID[model_id]['repo']}"


def _dir_size(path: Path) -> int:
    total = 0
    for root, _, files in os.walk(path):
        for f in files:
            p = Path(root) / f
            if not p.is_symlink():
                total += p.stat().st_size
    return total


class ModelManager:
    def __init__(self, models_dir: Path, emit, hf_token: str | None = None):
        self.dir = models_dir
        self.hub = models_dir / "hub"
        self.markers = models_dir / "installed"
        self.emit = emit
        self.hf_token = hf_token
        self._downloads: dict[str, subprocess.Popen] = {}
        self._cancelled: set[str] = set()
        self._lock = threading.Lock()
        # Replaced by tests with a fake downloader command.
        self.download_cmd = lambda repo: [sys.executable, "-m", "hush_backend.download", repo]

    def repo_dir(self, model_id: str) -> Path:
        return self.hub / ("models--" + BY_ID[model_id]["repo"].replace("/", "--"))

    def local_path(self, model_id: str) -> str | None:
        marker = self.markers / model_id
        return marker.read_text().strip() if marker.exists() else None

    def describe(self, model_id: str) -> dict:
        m = BY_ID[model_id]
        installed = self.local_path(model_id) is not None
        return {**{k: m[k] for k in ("id", "name", "repo", "backend", "auto_detect", "fixed_language",
                                     "translate", "gated", "license", "approx_bytes", "note")},
                "languages": languages(model_id), "url": hf_url(model_id),
                "installed": installed, "downloading": model_id in self._downloads,
                "size_on_disk": _dir_size(self.repo_dir(model_id)) if installed else 0}

    def list(self) -> list[dict]:
        return [self.describe(m["id"]) for m in CATALOG]

    def download(self, model_id: str):
        repo = BY_ID[model_id]["repo"]
        with self._lock:
            if model_id in self._downloads or self.local_path(model_id):
                return
            env = dict(os.environ, HF_HOME=str(self.dir), HF_HUB_DISABLE_XET="1")
            if self.hf_token:
                env["HF_TOKEN"] = self.hf_token
            proc = subprocess.Popen(self.download_cmd(repo) + BY_ID[model_id].get("files", []), env=env, stdout=subprocess.PIPE,
                                    stderr=subprocess.PIPE, text=True)
            self._downloads[model_id] = proc
            self._cancelled.discard(model_id)
        threading.Thread(target=self._watch, args=(model_id, proc), daemon=True).start()

    def _watch(self, model_id: str, proc: subprocess.Popen):
        total = 0
        stderr_tail: deque[str] = deque(maxlen=50)  # progress output of a multi-GB download
        threading.Thread(target=lambda: stderr_tail.extend(proc.stderr), daemon=True).start()
        result: dict = {}

        def read_stdout():
            nonlocal total
            for line in proc.stdout:
                msg = json.loads(line)
                total = msg.get("total", total)
                result.update(msg)
        reader = threading.Thread(target=read_stdout, daemon=True)
        reader.start()

        while proc.poll() is None:
            self.emit("model_progress", id=model_id, downloaded=_dir_size(self.repo_dir(model_id)), total=total)
            time.sleep(0.5)
        reader.join(timeout=2)

        with self._lock:
            self._downloads.pop(model_id, None)
            cancelled = model_id in self._cancelled
        if cancelled:
            shutil.rmtree(self.repo_dir(model_id), ignore_errors=True)
            self.emit("model_cancelled", id=model_id)
        elif proc.returncode == 0 and "path" in result:
            self.markers.mkdir(parents=True, exist_ok=True)
            (self.markers / model_id).write_text(result["path"])
            self.emit("model_installed", model=self.describe(model_id))
        else:
            self.emit("model_error", id=model_id, message=_download_error("".join(stderr_tail)))

    def cancel(self, model_id: str):
        with self._lock:
            proc = self._downloads.get(model_id)
            if proc:
                self._cancelled.add(model_id)
                proc.terminate()

    def delete(self, model_id: str):
        if model_id not in BY_ID:  # the id becomes a path below
            raise KeyError(f"unknown model: {model_id}")
        self.cancel(model_id)
        (self.markers / model_id).unlink(missing_ok=True)
        shutil.rmtree(self.repo_dir(model_id), ignore_errors=True)


def _download_error(stderr: str) -> str:
    low = stderr.lower()
    if "401" in low or "403" in low or "gated" in low or "restricted" in low:
        return "Access denied. Accept the model license on Hugging Face and add your token in Settings."
    if "connection" in low or "resolve" in low or "offline" in low:
        return "Network error. Check your connection and try again."
    lines = [l for l in stderr.strip().splitlines() if l.strip()]
    return lines[-1] if lines else "Download failed."
