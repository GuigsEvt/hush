import sys
import time

from hush_backend.models import CATALOG, ModelManager

FAKE = r'''
import json, os, sys, time
repo = sys.argv[1]
d = os.path.join(os.environ["HF_HOME"], "hub", "models--" + repo.replace("/", "--"))
os.makedirs(d + "/blobs", exist_ok=True)
print(json.dumps({"total": 4000}), flush=True)
delay = float(os.environ.get("FAKE_DELAY", "0.2"))
for i in range(4):
    with open(f"{d}/blobs/part{i}", "wb") as f: f.write(b"x" * 1000)
    time.sleep(delay)
print(json.dumps({"path": d + "/snapshots/abc"}), flush=True)
'''


def manager(tmp_path, events, delay="0.2"):
    import os
    os.environ["FAKE_DELAY"] = delay
    script = tmp_path / "fake_dl.py"
    script.write_text(FAKE)
    mm = ModelManager(tmp_path / "models", lambda name, **d: events.append((name, d)))
    mm.download_cmd = lambda repo: [sys.executable, str(script), repo]
    return mm


def wait(events, name, timeout=10):
    deadline = time.time() + timeout
    while time.time() < deadline:
        for n, d in events:
            if n == name:
                return d
        time.sleep(0.05)
    raise AssertionError(f"no {name}: {events}")


def test_catalog_has_three_models():
    # TinyASR is listed only when its native library is built (macos/scripts/tinyasr.sh).
    assert [m["id"] for m in CATALOG if m["id"] != "tinyasr"] == ["parakeet-v3", "cohere-transcribe", "whisper-turbo"]
    assert [m["id"] for m in CATALOG if m["translate"]] == ["whisper-turbo"]
    assert [m["id"] for m in CATALOG if m["gated"]] == ["cohere-transcribe"]


def test_download_reports_bytes_then_installs(tmp_path):
    events = []
    mm = manager(tmp_path, events)
    assert not mm.describe("parakeet-v3")["installed"]
    mm.download("parakeet-v3")
    installed = wait(events, "model_installed")["model"]
    progress = [d for n, d in events if n == "model_progress"]
    assert progress and progress[-1]["total"] == 4000 and 0 < progress[-1]["downloaded"] <= 4000
    assert installed["installed"] and installed["size_on_disk"] == 4000
    assert mm.local_path("parakeet-v3").endswith("snapshots/abc")
    mm.delete("parakeet-v3")
    assert not mm.describe("parakeet-v3")["installed"] and not mm.repo_dir("parakeet-v3").exists()


def test_cancel_removes_partial_files(tmp_path):
    events = []
    mm = manager(tmp_path, events, delay="2")
    mm.download("whisper-turbo")
    time.sleep(0.5)
    assert mm.describe("whisper-turbo")["downloading"]
    mm.cancel("whisper-turbo")
    assert wait(events, "model_cancelled")["id"] == "whisper-turbo"
    assert not mm.repo_dir("whisper-turbo").exists() and mm.local_path("whisper-turbo") is None


def test_failed_download_reports_gated_error(tmp_path):
    events = []
    mm = ModelManager(tmp_path / "models", lambda name, **d: events.append((name, d)))
    mm.download_cmd = lambda repo: [sys.executable, "-c", "import sys; sys.stderr.write('401 Client Error: gated repo'); sys.exit(1)"]
    mm.download("cohere-transcribe")
    assert "license" in wait(events, "model_error")["message"]


def test_download_fetches_only_the_files_of_the_model(tmp_path, monkeypatch):
    from hush_backend.models import BY_ID
    monkeypatch.setitem(BY_ID["parakeet-v3"], "files", ["models/a.gz", "models/b.gz"])
    events = []
    mm = ModelManager(tmp_path / "models", lambda name, **d: events.append((name, d)))
    argv = tmp_path / "argv"
    mm.download_cmd = lambda repo: [sys.executable, "-c",
                                    f"import sys; open({str(argv)!r}, 'w').write(' '.join(sys.argv[1:])); sys.exit(1)", repo]
    mm.download("parakeet-v3")
    wait(events, "model_error")
    assert argv.read_text() == "mlx-community/parakeet-tdt-0.6b-v3 models/a.gz models/b.gz"
