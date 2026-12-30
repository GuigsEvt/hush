"""JSON lines server: the backend of the Hush app. See docs/protocol.md."""

import json
import logging
import threading
import time

import numpy as np
import pyaudio
import pyperclip
import Quartz

from dictate import SAMPLE_RATE, AudioRecorder, DictateApp, play_sound

from . import APP_NAME, BUNDLE_ID, SUPPORT_DIR, VERSION
from .audio import is_silent, level, load_audio, save_flac
from .history import DISMISSED, EMPTY, OK, History
from .hotkey import HotkeyMachine
from .keys import KeyListener
from .models import BY_ID, ModelManager
from .numbers import to_digits
from .settings import Settings

log = logging.getLogger("hush")

MIN_DURATION = 0.3  # seconds; shorter recordings are not transcribed (as in dictate.py)
KEYCODE_V = 9


class Channel:
    """Thread-safe writer of JSON lines."""

    def __init__(self, stream):
        self._stream = stream
        self._lock = threading.Lock()

    def send(self, msg: dict):
        line = json.dumps(msg, ensure_ascii=False)
        with self._lock:
            self._stream.write(line + "\n")
            self._stream.flush()

    def event(self, name: str, **data):
        self.send({"event": name, "data": data})


def paste(text: str, auto_paste: bool) -> bool:
    """Copy to the clipboard, then Cmd+V through a Quartz event (Accessibility only, no Apple Events).

    Returns False when Accessibility is missing: posting the event anyway would make macOS pop its
    permission dialog in the middle of whatever the user is typing into. The text stays on the clipboard.
    """
    pyperclip.copy(text)
    if not auto_paste:
        return True
    if not Quartz.CGPreflightPostEventAccess():
        return False
    time.sleep(0.05)
    for down in (True, False):
        e = Quartz.CGEventCreateKeyboardEvent(None, KEYCODE_V, down)
        Quartz.CGEventSetFlags(e, Quartz.kCGEventFlagMaskCommand)
        Quartz.CGEventPost(Quartz.kCGHIDEventTap, e)
    return True


def list_devices() -> list[dict]:
    """Fresh PortAudio instance: its device list is frozen at init."""
    pa = pyaudio.PyAudio()
    try:
        try:
            default = pa.get_default_input_device_info()["index"]
        except OSError:
            default = None
        return [{"index": i, "name": info["name"], "default": i == default}
                for i in range(pa.get_device_count())
                if (info := pa.get_device_info_by_index(i))["maxInputChannels"] > 0]
    finally:
        pa.terminate()


class Backend:
    def __init__(self, channel: Channel, recorder_factory=None, paste_fn=paste, test_mode=False,
                 home=SUPPORT_DIR):
        self.ch = channel
        self.emit = channel.event
        self.test_mode = test_mode
        self.home = home
        self.settings = Settings(home / "settings.json")
        self.history = History(home / "history.sqlite", home / "audio")
        self.models = ModelManager(home / "models", self.emit)
        self.paste = paste_fn
        self._recorder_factory = recorder_factory or (lambda device: AudioRecorder(device_index=device))
        self.recorder = self._recorder_factory(self._device_index())

        self.app: DictateApp | None = None
        self.model_state = "none"  # none, loading, ready, error
        self._load_gen = 0

        self._lock = threading.RLock()
        self.machine = HotkeyMachine()
        # Onboarding key test: key presses are reported as "key_test" events and nothing is recorded.
        self.key_test = False
        self._configure_machine()
        self.recording = self.processing = self.paused = self.mic_test = False
        self._live_stop = threading.Event()
        self.listener: KeyListener | None = None

    # --- lifecycle ------------------------------------------------------------

    def start(self):
        self.history.purge_audio(self.settings["audio_retention_days"])
        if not self.test_mode:
            self._start_listener()
        self._load_model()

    def close(self):
        if self.listener:
            self.listener.stop()
        for m in BY_ID:
            self.models.cancel(m)
        self.recorder.stop()
        self.recorder.cleanup()

    def _start_listener(self):
        if self.listener:
            self.listener.stop()
        self.listener = KeyListener(self.settings["hotkey"], self.on_hotkey, self.on_esc,
                                    lambda code, msg: self.emit("error", code=code, message=msg))
        self.listener.start()

    def _configure_machine(self):
        s = self.settings
        self.machine.tap_max = s["tap_max_ms"] / 1000
        self.machine.double_tap_window = s["double_tap_window_ms"] / 1000
        self.machine.double_tap_lock = s["double_tap_lock"]

    def _device_index(self) -> int | None:
        name = self.settings["device"]
        if name is None:
            return None
        match = [d["index"] for d in list_devices() if d["name"] == name]
        return match[0] if match else None

    # --- model ----------------------------------------------------------------

    def _load_model(self):
        """(Re)load the active model on DictateApp's single model thread."""
        model_id = self.settings["active_model"]
        path = self.models.local_path(model_id) if model_id in BY_ID else None
        self._load_gen += 1
        gen = self._load_gen
        if path is None:
            self.app, self.model_state = None, "none"
            self.emit("model_state", state="none", id=None)
            return
        m = BY_ID[model_id]
        lang = self.settings["language"]
        config = {"backend": m["backend"], "model": path, "hotkey": self.settings["hotkey"],
                  "language": None if lang == "auto" else lang,
                  "task": "translate" if m["translate"] and self.settings["translate"] else "transcribe"}
        self.model_state = "loading"
        self.emit("model_state", state="loading", id=model_id)

        def load():
            try:
                app = DictateApp(config)
                app.recorder.cleanup()  # Hush records with its own recorder
                app.warmup()
            except Exception as e:
                log.exception("model load failed")
                if gen == self._load_gen:
                    self.model_state = "error"
                    self.emit("model_state", state="error", id=model_id, message=str(e))
                return
            if gen != self._load_gen:  # superseded by a newer load
                app._model_thread.shutdown(wait=False)
                return
            old, self.app, self.model_state = self.app, app, "ready"
            if old:
                old._model_thread.shutdown(wait=False)
            self.emit("model_state", state="ready", id=model_id)

        threading.Thread(target=load, name="model-load", daemon=True).start()

    # --- hotkey ---------------------------------------------------------------

    def on_hotkey(self, down: bool):
        with self._lock:
            t = time.monotonic()
            self._run(self.machine.key_down(t) if down else self.machine.key_up(t), down)

    def on_esc(self):
        with self._lock:
            self._run(self.machine.escape())

    def _on_timeout(self):
        with self._lock:
            self._run(self.machine.timeout(time.monotonic()))

    def _run(self, actions: list[str], down: bool | None = None):
        if self.key_test:
            if down is not None or actions:
                log.info("key test: down=%s actions=%s", down, actions)
                self.emit("key_test", down=down, actions=actions)
        else:
            for action in actions:
                if action == "start":
                    if not self._start_recording():
                        self.machine.reset()
                        return
                elif action == "lock":
                    self.emit("locked")
                else:
                    self._finish(action)
        if self.machine.deadline is not None:
            delay = self.machine.deadline - time.monotonic() + 0.01
            threading.Timer(max(delay, 0), self._on_timeout).start()

    def _start_recording(self) -> bool:
        if self.paused or self.processing:
            return False
        if self.model_state != "ready":
            self.emit("error", code="no_model", message="No model is ready. Install and select one in Settings.")
            return False
        self._stop_mic_test()
        self.recorder.start()
        self.recording = True
        if self.settings["sounds"]:
            play_sound("start.wav")
        self.emit("recording_started")
        threading.Thread(target=self._meter, args=(lambda: self.recording,), daemon=True).start()
        if self.app.backend == "tinyasr" and self.settings["show_overlay"]:
            self._live_stop = threading.Event()
            threading.Thread(target=self._live_text, args=(self._live_stop,), name="live-text", daemon=True).start()
        return True

    def _meter(self, active):
        while active():
            frames = self.recorder.frames
            self.emit("level", value=round(level(frames[-1] if frames else b""), 3))
            time.sleep(0.05)

    def _live_text(self, stop: threading.Event):
        """TinyASR only: the text so far, for the overlay, while the audio comes in ("partial" events).
        Display only: what gets pasted is the full pass over the whole recording at release."""
        lang = self.settings["language"]
        live = self.app.transcriber.engine.live(None if lang == "auto" else lang)
        sent = 0
        try:
            while not stop.wait(0.1):
                frames = self.recorder.frames[sent:]
                if not frames:
                    continue
                sent += len(frames)
                shown = live.push(np.frombuffer(b"".join(frames), dtype=np.int16).astype(np.float32) / 32768.0)
                if shown and not stop.is_set():
                    self.emit("partial", text=shown[0], tail=shown[1])
        except Exception:
            log.exception("live text failed")
        finally:
            live.close()

    def _finish(self, action: str):
        audio = self.recorder.stop()
        self.recording = False
        self._live_stop.set()
        if action == "discard":
            self.emit("discarded")
            return
        if self.settings["sounds"]:
            play_sound("stop.wav")
        if action == "cancel":
            d = self._store(audio, "", DISMISSED)
            self.emit("dismissed", dictation=d)
            return
        self.processing = True
        self.emit("processing")
        threading.Thread(target=self._process, args=(audio,), name="process", daemon=True).start()

    def _store(self, audio, text: str, status: str) -> dict:
        duration = len(audio) / SAMPLE_RATE if audio is not None else 0.0
        d = self.history.add(text, duration, self.settings["active_model"], self.settings["language"], status)
        if audio is not None and status != EMPTY:
            save_flac(self.history.audio_path(d["id"]), audio)
        return self.history.get(d["id"])

    def _process(self, audio):
        try:
            if audio is None:
                self.emit("error", code="no_audio", message="No audio captured. Check the microphone permission.")
                return
            text = ""
            if len(audio) / SAMPLE_RATE >= MIN_DURATION and not is_silent(audio, self.settings["silence_threshold_db"]):
                text = self._transcribe(audio)
            d = self._store(audio, text, OK if text else EMPTY)
            pasted = None
            if text:
                pasted = self.paste(text + (" " if self.settings["trailing_space"] else ""), self.settings["auto_paste"])
            self.emit("transcribed", dictation=d)
            if pasted is False:
                self.emit("error", code="no_accessibility",
                          message="Copied to the clipboard. Grant Accessibility to paste automatically.")
            self.history.purge_audio(self.settings["audio_retention_days"])
        except Exception as e:
            log.exception("transcription failed")
            self.emit("error", code="transcription", message=str(e))
        finally:
            self.processing = False

    def _transcribe(self, audio) -> str:
        text = self.app.transcribe(audio)
        # Only Parakeet writes numbers in words; Cohere and Whisper already write digits.
        if text and self.app.backend == "parakeet" and self.settings["numbers_as_digits"]:
            lang = self.settings["language"]
            text = to_digits(text, None if lang == "auto" else lang)
        return text

    # --- mic test (Settings vumeter) --------------------------------------------

    def _stop_mic_test(self):
        if self.mic_test:
            self.mic_test = False
            self.recorder.stop()

    # --- commands -------------------------------------------------------------

    def handle(self, msg: dict):
        req_id, cmd, args = msg.get("id"), msg.get("cmd", ""), msg.get("args") or {}
        fn = getattr(self, f"cmd_{cmd}", None)
        if fn is None or (cmd == "simulate_key" and not self.test_mode):
            self.ch.send({"id": req_id, "ok": False, "error": f"unknown command: {cmd}"})
            return
        try:
            result = fn(**args)
            self.ch.send({"id": req_id, "ok": True, "result": result})
        except Exception as e:
            log.exception("command %s failed", cmd)
            self.ch.send({"id": req_id, "ok": False, "error": str(e)})

    def cmd_hello(self):
        return {"app": APP_NAME, "bundle_id": BUNDLE_ID, "version": VERSION, "settings": self.settings.values,
                "models": self.models.list(), "model_state": self.model_state, "paused": self.paused,
                "support_dir": str(self.home)}

    def cmd_get_settings(self):
        return self.settings.values

    def cmd_set_settings(self, patch: dict):
        old = dict(self.settings.values)
        if self.recording and "device" in patch and patch["device"] != old["device"]:
            raise RuntimeError("Finish the dictation before changing the microphone.")
        new = self.settings.update(patch)
        changed = {k for k in patch if old[k] != new[k]}
        if "hotkey" in changed and not self.test_mode:
            self._start_listener()
        if changed & {"tap_max_ms", "double_tap_window_ms", "double_tap_lock"}:
            self._configure_machine()
        if "device" in changed:
            with self._lock:
                self._stop_mic_test()
                self.recorder.cleanup()
                self.recorder = self._recorder_factory(self._device_index())
        backend = BY_ID[new["active_model"]]["backend"] if new["active_model"] in BY_ID else None
        if "active_model" in changed or (changed & {"language", "translate"} and backend in ("mlx", "cohere", "tinyasr")):
            self._load_model()
        if "audio_retention_days" in changed:
            self.history.purge_audio(new["audio_retention_days"])
        return new

    def cmd_list_models(self):
        return self.models.list()

    def cmd_download_model(self, id: str):
        self.models.download(id)

    def cmd_cancel_download(self, id: str):
        self.models.cancel(id)

    def cmd_delete_model(self, id: str):
        self.models.delete(id)
        if self.settings["active_model"] == id:
            self.settings.update({"active_model": None})
            self._load_model()
        return self.models.list()

    def cmd_activate_model(self, id: str):
        if self.models.local_path(id) is None:
            raise ValueError(f"model {id} is not installed")
        return self.cmd_set_settings({"active_model": id})

    def cmd_set_hf_token(self, token: str | None):
        self.models.hf_token = token or None

    def cmd_list_devices(self):
        return list_devices()

    def cmd_mic_test(self, on: bool):
        with self._lock:
            if on and not (self.recording or self.mic_test):
                self.mic_test = True
                self.recorder.start()
                threading.Thread(target=self._meter, args=(lambda: self.mic_test,), daemon=True).start()
            elif not on:
                self._stop_mic_test()

    def cmd_key_test(self, on: bool):
        with self._lock:
            if on and self.recording:
                raise ValueError("cannot test the key while recording")
            self.key_test = on
            self.machine.reset()
            log.info("key test %s", "on" if on else "off")

    def cmd_set_paused(self, paused: bool):
        self.paused = paused

    def cmd_history(self, query: str = "", before: float | None = None, limit: int = 50):
        return self.history.list(query, before, limit)

    def cmd_last_dictation(self):
        return self.history.last_ok()

    def cmd_delete_dictation(self, id: str):
        self.history.delete(id)

    def cmd_clear_history(self):
        self.history.clear()

    def cmd_retranscribe(self, id: str):
        """Transcribe a stored dictation again with the active model (also "Recover" for dismissed ones)."""
        d = self.history.get(id)
        if d is None or d["audio_path"] is None:
            raise ValueError("audio not available")
        if self.model_state != "ready":
            raise ValueError("no model is ready")
        text = self._transcribe(load_audio(d["audio_path"]))
        return self.history.update_text(id, text, self.settings["active_model"], self.settings["language"],
                                        OK if text else d["status"])

    def cmd_stats(self):
        return self.history.stats()

    def cmd_simulate_key(self, key: str, down: bool = True):
        """Test mode only: feed the hotkey machine without a keyboard."""
        if key == "esc":
            self.on_esc()
        else:
            self.on_hotkey(down)


SLOW_COMMANDS = {"retranscribe", "list_devices", "delete_model", "clear_history"}


def serve(stdin, channel: Channel, backend: Backend):
    """Read requests until stdin closes (the app quit or died)."""
    channel.event("ready", version=VERSION)
    backend.start()
    for line in stdin:
        line = line.strip()
        if not line:
            continue
        try:
            msg = json.loads(line)
        except json.JSONDecodeError:
            channel.send({"id": None, "ok": False, "error": "invalid JSON"})
            continue
        # Commands run in the order they arrive, so quick successive changes (settings, mic or key
        # test on/off) cannot overtake each other. Only the slow ones get a thread.
        if msg.get("cmd") in SLOW_COMMANDS:
            threading.Thread(target=backend.handle, args=(msg,), daemon=True).start()
        else:
            backend.handle(msg)
    backend.close()
