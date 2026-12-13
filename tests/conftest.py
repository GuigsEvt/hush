import json
import sys
import threading
import time
from pathlib import Path

import numpy as np
import pytest

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))


class Sink:
    """Collects what a Channel writes; parsed messages are in .messages."""

    def __init__(self):
        self.messages: list[dict] = []
        self._buf = ""
        self._lock = threading.Lock()

    def write(self, s):
        with self._lock:
            self._buf += s
            *lines, self._buf = self._buf.split("\n")
            self.messages += [json.loads(l) for l in lines if l]

    def flush(self):
        pass

    def events(self, name):
        return [m["data"] for m in list(self.messages) if m.get("event") == name]

    def reply(self, req_id):
        return next(m for m in self.messages if m.get("id") == req_id and "ok" in m)

    def wait_event(self, name, timeout=10, count=1):
        deadline = time.time() + timeout
        while time.time() < deadline:
            found = self.events(name)
            if len(found) >= count:
                return found[count - 1]
            time.sleep(0.02)
        raise AssertionError(f"no {name} event; got {[m.get('event') for m in self.messages]}")


class FakeRecorder:
    def __init__(self, audio):
        self.audio, self.frames, self.is_recording = audio, [], False

    def start(self):
        self.is_recording, self.frames = True, [b"\x00\x10" * 512]

    def stop(self):
        if not self.is_recording:
            return None
        self.is_recording = False
        return self.audio

    def cleanup(self):
        pass


class FakeApp:
    def __init__(self, text="bonjour tout le monde", backend="parakeet"):
        self.text, self.calls, self.backend = text, 0, backend

    def transcribe(self, audio):
        self.calls += 1
        return self.text


def speech(seconds=1.0):
    t = np.arange(int(16000 * seconds)) / 16000
    return (0.2 * np.sin(2 * np.pi * 220 * t)).astype(np.float32)


@pytest.fixture
def sink():
    return Sink()
