"""End to end, without microphone or keyboard: the backend in server mode reads a
`say` recording instead of the mic, a simulated hotkey drives it, the paste is fake.
Runs for each catalog model found in the local Hugging Face cache (skipped otherwise)."""

import json
import os
import sqlite3
import subprocess
import sys
import time
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parent.parent
HF_CACHE = Path.home() / ".cache/huggingface/hub"
MODELS = {"parakeet-v3": "mlx-community/parakeet-tdt-0.6b-v3",
          "whisper-turbo": "mlx-community/whisper-large-v3-turbo",
          "cohere-transcribe": "CohereLabs/cohere-transcribe-03-2026",
          "tinyasr": "TelegramMessenger/TinyASR"}


def cached_snapshot(repo):
    snaps = HF_CACHE / ("models--" + repo.replace("/", "--")) / "snapshots"
    found = sorted({p.parent for p in snaps.glob("*/*.safetensors")}
                   | {p.parent.parent for p in snaps.glob("*/models/*.tzf.gz")}) if snaps.exists() else []
    return found[0] if found else None


@pytest.mark.parametrize("model_id", list(MODELS))
def test_spoken_wav_is_transcribed_and_stored(tmp_path, model_id):
    snapshot = cached_snapshot(MODELS[model_id])
    if snapshot is None:
        pytest.skip(f"{model_id} not in the local HF cache")
    aiff, wav = tmp_path / "s.aiff", tmp_path / "s.wav"
    subprocess.run(["say", "-v", "Thomas", "-o", str(aiff), "Bonjour, ceci est un test de dictée."], check=True)
    subprocess.run(["afconvert", "-f", "WAVE", "-d", "LEI16@16000", "-c", "1", str(aiff), str(wav)], check=True)

    home = tmp_path / "home"
    (home / "models" / "installed").mkdir(parents=True)
    (home / "models" / "installed" / model_id).write_text(str(snapshot))
    # TinyASR with a set language: its live text then starts at once, without waiting to detect it.
    (home / "settings.json").write_text(json.dumps({"sounds": False, **({"language": "fr"} if model_id == "tinyasr" else {})}))

    # HUSH_E2E_PYTHON / HUSH_E2E_BACKEND run the same test against the Python embedded in Hush.app.
    python = os.environ.get("HUSH_E2E_PYTHON", sys.executable)
    backend_dir = os.environ.get("HUSH_E2E_BACKEND", str(ROOT))
    env = dict(os.environ, HUSH_HOME=str(home), PYTHONPATH=backend_dir, PYTHONDONTWRITEBYTECODE="1")
    proc = subprocess.Popen([python, "-m", "hush_backend", "--test-mode", "--audio-file", str(wav)],
                            cwd=backend_dir, env=env, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                            stderr=subprocess.PIPE, text=True)
    msgs: list[dict] = []

    def send(i, cmd, **args):
        proc.stdin.write(json.dumps({"id": i, "cmd": cmd, "args": args}) + "\n")
        proc.stdin.flush()

    def wait_for(pred, timeout=120):
        deadline = time.time() + timeout
        while time.time() < deadline:
            line = proc.stdout.readline()
            assert line, "backend exited"
            msgs.append(json.loads(line))
            if pred(msgs[-1]):
                return msgs[-1]
        raise AssertionError("timeout")

    try:
        send(1, "activate_model", id=model_id)
        state = wait_for(lambda m: m.get("event") == "model_state" and m["data"]["state"] in ("ready", "error"))
        assert state["data"]["state"] == "ready", state
        send(2, "simulate_key", key="hotkey", down=True)
        pressed = time.time()
        if model_id == "tinyasr":  # the text shows in the overlay while recording
            live = wait_for(lambda m: m.get("event") == "partial")["data"]
            assert "bonjour" in (live["text"] + " " + live["tail"]).lower()
        # Hold for half a second: a shorter press is a tap, which records nothing.
        time.sleep(max(0.0, 0.5 - (time.time() - pressed)))
        send(3, "simulate_key", key="hotkey", down=False)
        d = wait_for(lambda m: m.get("event") == "transcribed")["data"]["dictation"]
    finally:
        proc.stdin.close()
        proc.wait(timeout=20)

    assert d["status"] == "ok"
    assert "test" in d["text"].lower() and "dict" in d["text"].lower()
    assert any(m.get("event") == "level" for m in msgs)
    assert Path(d["audio_path"]).exists()
    row = sqlite3.connect(home / "history.sqlite").execute(
        "SELECT text, status, model FROM dictations WHERE id=?", (d["id"],)).fetchone()
    assert row == (d["text"], "ok", model_id)
    log = (home / "logs" / "backend.log").read_text()
    assert "fake paste" in log
