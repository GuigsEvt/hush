import json
import os
import subprocess
import sys
from pathlib import Path

import numpy as np

from conftest import FakeApp, FakeRecorder, speech
from hush_backend import VERSION
from hush_backend.server import Backend, Channel

ROOT = Path(__file__).resolve().parent.parent


def backend(tmp_path, sink, audio, **settings):
    pasted = []
    b = Backend(Channel(sink), recorder_factory=lambda d: FakeRecorder(audio),
                paste_fn=lambda text, auto: pasted.append(text), test_mode=True, home=tmp_path)
    b.settings.update({"sounds": False, **settings})
    b.app, b.model_state = FakeApp(), "ready"
    b._configure_machine()
    return b, pasted


def call(b, sink, cmd, **args):
    req_id = len(sink.messages) + 1000
    b.handle({"id": req_id, "cmd": cmd, "args": args})
    return sink.reply(req_id)


def hold(b, sink, seconds=0.3):
    call(b, sink, "simulate_key", key="hotkey", down=True)
    import time; time.sleep(seconds)
    call(b, sink, "simulate_key", key="hotkey", down=False)


def test_hold_transcribes_pastes_and_stores(tmp_path, sink):
    b, pasted = backend(tmp_path, sink, speech())
    hold(b, sink)
    d = sink.wait_event("transcribed")["dictation"]
    assert d["status"] == "ok" and d["text"] == "bonjour tout le monde" and d["words"] == 4
    assert d["audio_path"] and Path(d["audio_path"]).exists()
    assert pasted == ["bonjour tout le monde "]
    assert [m.get("event") for m in sink.messages if m.get("event") in ("recording_started", "processing")] \
        == ["recording_started", "processing"]
    assert call(b, sink, "history")["result"][0]["id"] == d["id"]
    assert call(b, sink, "stats")["result"]["total_words"] == 4


def test_parakeet_numbers_in_words_become_digits_unless_disabled(tmp_path, sink):
    spoken = "on disait mille neuf cent cinquante-deux et soixante fois trente-deux"
    b, pasted = backend(tmp_path, sink, speech())
    b.app = FakeApp(spoken)
    hold(b, sink)
    assert sink.wait_event("transcribed")["dictation"]["text"] == "on disait 1952 et 60 fois 32"
    sink.messages.clear()
    call(b, sink, "set_settings", patch={"numbers_as_digits": False})
    hold(b, sink)
    assert sink.wait_event("transcribed")["dictation"]["text"] == spoken


def test_numbers_left_alone_for_models_that_write_digits(tmp_path, sink):
    b, _ = backend(tmp_path, sink, speech())
    b.app = FakeApp("soixante-quatre", backend="cohere")
    hold(b, sink)
    assert sink.wait_event("transcribed")["dictation"]["text"] == "soixante-quatre"


def test_missing_accessibility_keeps_text_and_reports_it(tmp_path, sink):
    b, _ = backend(tmp_path, sink, speech())
    b.paste = lambda text, auto: False
    hold(b, sink)
    assert sink.wait_event("transcribed")["dictation"]["text"] == "bonjour tout le monde"
    assert sink.wait_event("error")["code"] == "no_accessibility"


def test_silence_is_stored_empty_and_not_pasted(tmp_path, sink):
    b, pasted = backend(tmp_path, sink, np.zeros(16000 * 2, dtype=np.float32))
    hold(b, sink)
    d = sink.wait_event("transcribed")["dictation"]
    assert d["status"] == "empty" and pasted == [] and b.app.calls == 0
    assert call(b, sink, "history")["result"] == []
    import time; deadline = time.time() + 5
    while b.processing and time.time() < deadline:
        time.sleep(0.02)
    assert sink.events("error") == []


def test_escape_dismisses_and_recover_retranscribes(tmp_path, sink):
    b, pasted = backend(tmp_path, sink, speech())
    call(b, sink, "simulate_key", key="hotkey", down=True)
    call(b, sink, "simulate_key", key="esc")
    d = sink.wait_event("dismissed")["dictation"]
    assert d["status"] == "dismissed" and d["audio_path"] and pasted == []
    r = call(b, sink, "retranscribe", id=d["id"])["result"]
    assert r["status"] == "ok" and r["text"] == "bonjour tout le monde" and pasted == []


def test_double_tap_locks(tmp_path, sink):
    import time
    b, pasted = backend(tmp_path, sink, speech())
    for _ in range(2):
        call(b, sink, "simulate_key", key="hotkey", down=True)
        call(b, sink, "simulate_key", key="hotkey", down=False)
    sink.wait_event("locked")
    time.sleep(0.5)  # longer than the double-tap window: still recording
    assert not sink.events("discarded")
    call(b, sink, "simulate_key", key="hotkey", down=True)
    sink.wait_event("transcribed")
    assert pasted == ["bonjour tout le monde "]


def test_isolated_tap_is_ignored(tmp_path, sink):
    b, pasted = backend(tmp_path, sink, speech())
    call(b, sink, "simulate_key", key="hotkey", down=True)
    call(b, sink, "simulate_key", key="hotkey", down=False)
    sink.wait_event("discarded", timeout=2)
    assert not sink.events("processing") and pasted == []


def test_no_model_reports_error(tmp_path, sink):
    b, _ = backend(tmp_path, sink, speech())
    b.app, b.model_state = None, "none"
    call(b, sink, "simulate_key", key="hotkey", down=True)
    assert sink.events("error")[0]["code"] == "no_model"
    assert not sink.events("recording_started")


def test_settings_and_errors(tmp_path, sink):
    b, _ = backend(tmp_path, sink, speech())
    r = call(b, sink, "set_settings", patch={"trailing_space": False})
    assert r["ok"] and r["result"]["trailing_space"] is False
    assert json.loads((tmp_path / "settings.json").read_text())["trailing_space"] is False
    assert not call(b, sink, "set_settings", patch={"nope": 1})["ok"]
    assert not call(b, sink, "frobnicate")["ok"]
    assert not call(b, sink, "activate_model", id="parakeet-v3")["ok"]  # not installed


def test_stdio_server(tmp_path):
    env = dict(os.environ, HUSH_HOME=str(tmp_path))
    proc = subprocess.Popen([sys.executable, "-m", "hush_backend", "--test-mode"], cwd=ROOT, env=env,
                            stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True)
    proc.stdin.write('{"id": 1, "cmd": "hello"}\nnot json\n{"id": 2, "cmd": "nope"}\n')
    proc.stdin.flush()
    msgs = []
    while len([m for m in msgs if "ok" in m]) < 3:
        line = proc.stdout.readline()
        assert line, "backend closed stdout"
        msgs.append(json.loads(line))  # every stdout line is valid JSON
    proc.stdin.close()
    assert proc.wait(timeout=10) == 0
    assert msgs[0] == {"event": "ready", "data": {"version": VERSION}}
    replies = {m["id"]: m for m in msgs if "ok" in m}
    assert replies[1]["ok"] and replies[1]["result"]["app"] == "Hush"
    assert replies[1]["result"]["settings"]["active_model"] is None
    assert replies[None]["error"] == "invalid JSON"
    assert not replies[2]["ok"]
    assert {"event": "model_state", "data": {"state": "none", "id": None}} in msgs


def test_key_test_reports_presses_without_recording(tmp_path, sink):
    b, pasted = backend(tmp_path, sink, speech())
    b.app, b.model_state = None, "none"  # works before any model is installed
    assert call(b, sink, "key_test", on=True)["ok"]
    hold(b, sink)
    for _ in range(2):
        call(b, sink, "simulate_key", key="hotkey", down=True)
        call(b, sink, "simulate_key", key="hotkey", down=False)
    call(b, sink, "simulate_key", key="hotkey", down=True)
    got = [(e["down"], e["actions"]) for e in sink.events("key_test")]
    assert got == [(True, ["start"]), (False, ["stop"]),
                   (True, ["start"]), (False, []), (True, ["lock"]), (False, []), (True, ["stop"])]
    assert not sink.events("recording_started") and not sink.events("error") and pasted == []
    call(b, sink, "key_test", on=False)
    b.app, b.model_state = FakeApp(), "ready"
    hold(b, sink)
    sink.wait_event("transcribed")
