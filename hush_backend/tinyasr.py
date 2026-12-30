"""TinyASR (Telegram): ctypes binding to libtinyasr, the Rust runtime of github.com/dkaraush/tinyasr.

The library is built next to this file by macos/scripts/tinyasr.sh. The model is a set of
language packs (models/<languages>.tzf.gz, about 32 MB each). A recognition takes exactly one
language, so auto-detect asks tinylid, in the same library, which of the packs' languages is spoken.

Two ways to recognize: Engine.transcribe, a full pass over a finished recording (what gets pasted),
and Engine.live, the text while the audio comes in (what the overlay shows).
"""

import ctypes as C
import gzip
import json
import threading
from pathlib import Path

import numpy as np

LIB = Path(__file__).with_name("libtinyasr.dylib")
# Measured on an M3 Ultra: 25 s of audio takes 477 ms on 1 thread, 195 ms on 4, 259 ms on 12.
THREADS = 4
ERR = 512
RATE = 16000
FLOATS = C.POINTER(C.c_float)

SIGNATURES = {
    "tinyasr_load": (C.c_void_p, [C.c_char_p, C.c_size_t, C.c_char_p, C.c_size_t, C.c_char_p, C.c_size_t]),
    "tinyasr_set_threads": (None, [C.c_void_p, C.c_uint32]),
    "tinyasr_file_new": (C.c_void_p, [C.c_void_p, C.c_char_p, C.c_uint32, C.c_char_p, C.c_size_t]),
    "tinyasr_file_push": (None, [C.c_void_p, FLOATS, C.c_size_t]),
    "tinyasr_file_finish": (None, [C.c_void_p]),
    "tinyasr_file_next": (C.c_char_p, [C.c_void_p]),
    "tinyasr_file_free": (None, [C.c_void_p]),
    "tinyasr_session_new": (C.c_void_p, [C.c_void_p, C.c_char_p, C.c_void_p, C.c_uint32, C.c_int, C.c_char_p,
                                         C.c_size_t]),
    "tinyasr_session_push": (C.c_char_p, [C.c_void_p, FLOATS, C.c_size_t]),
    "tinyasr_session_free": (None, [C.c_void_p]),
    "tinylid_load": (C.c_void_p, [C.c_char_p, C.c_size_t]),
    "tinylid_set_vad": (C.c_int32, [C.c_void_p, C.c_char_p, C.c_size_t]),
    "tinylid_set_threads": (None, [C.c_void_p, C.c_uint32]),
    "tinylid_detect": (C.c_int32, [C.c_void_p, FLOATS, C.c_size_t, C.c_char_p, C.c_char_p, C.c_size_t,
                                   C.POINTER(C.c_float)]),
}


def _pcm(audio: np.ndarray):
    a = np.ascontiguousarray(audio, dtype=np.float32)
    return a, a.ctypes.data_as(FLOATS)


def _join(words: list[dict]) -> str:
    """"join" marks a word written without a space before it."""
    return "".join(w["text"] if w.get("join") else " " + w["text"] for w in words).strip()


class Engine:
    """Packs are loaded on first use: each one takes about 100 MB of RAM."""

    def __init__(self, snapshot: str):
        self.lib = C.CDLL(str(LIB))
        for name, (restype, argtypes) in SIGNATURES.items():
            fn = getattr(self.lib, name)
            fn.restype, fn.argtypes = restype, argtypes
        models = Path(snapshot) / "models"
        self.packs = {lang: p for p in sorted(models.glob("*.tzf.gz"))
                      for lang in p.name.removesuffix(".tzf.gz").split("-")}
        if not self.packs:
            raise RuntimeError(f"no TinyASR language pack in {models}")
        self.vad = gzip.decompress((models / "silero_vad.onnx.gz").read_bytes())
        lid = gzip.decompress((models / "tinylid.bin.gz").read_bytes())
        self.lid = self.lib.tinylid_load(lid, len(lid))
        if not self.lid:
            raise RuntimeError("TinyASR: invalid language identification model")
        self.lib.tinylid_set_vad(self.lid, self.vad, len(self.vad))
        self.lib.tinylid_set_threads(self.lid, THREADS)
        self._loaded: dict[Path, int] = {}
        self._lock = threading.Lock()  # transcribe and live run on different threads
        # The last language auto-detect found: live text starts in it, before any audio is heard.
        self.last_language: str | None = None

    def _pack(self, lang: str) -> int:
        path = self.packs[lang]
        with self._lock:
            if path not in self._loaded:
                data, err = gzip.decompress(path.read_bytes()), C.create_string_buffer(ERR)
                m = self.lib.tinyasr_load(data, len(data), self.vad, len(self.vad), err, ERR)
                if not m:
                    raise RuntimeError(f"TinyASR: {err.value.decode()}")
                self.lib.tinyasr_set_threads(m, THREADS)
                self._loaded[path] = m
            return self._loaded[path]

    def detect(self, audio: np.ndarray) -> str | None:
        """The pack language spoken in `audio`, or None when tinylid hears no speech."""
        a, p = _pcm(audio)
        out = C.create_string_buffer(32)
        found = self.lib.tinylid_detect(self.lid, p, len(a), ",".join(self.packs).encode(), out, 32, None)
        return out.value.decode() if found == 1 else None

    def transcribe(self, audio: np.ndarray, language: str | None = None) -> str:
        if language not in self.packs:
            # Very short clips ("Allô ?") can pass under tinylid's speech detector: the last language then.
            self.last_language = language = self.detect(audio) or self.last_language
            if language is None:
                return ""
        err = C.create_string_buffer(ERR)
        f = self.lib.tinyasr_file_new(self._pack(language), language.encode(), 0, err, ERR)
        if not f:
            raise RuntimeError(f"TinyASR: {err.value.decode()}")
        a, p = _pcm(audio)
        words: list[dict] = []
        try:
            self.lib.tinyasr_file_push(f, p, len(a))
            self.lib.tinyasr_file_finish(f)
            while (piece := self.lib.tinyasr_file_next(f)) is not None:
                words += json.loads(piece)
        finally:
            self.lib.tinyasr_file_free(f)
        return _join(words)

    def live(self, language: str | None = None) -> "Live":
        return Live(self, language if language in self.packs else self.last_language)


class Live:
    """The text while the audio comes in: the sentences already final, and the open one, which is
    rewritten as more is heard. For display; one thread drives it."""

    def __init__(self, engine: Engine, language: str | None):
        self.engine, self.language = engine, language
        self.session = None
        self.pending: list[np.ndarray] = []  # audio heard before the session starts
        self.detect_at = 2 * RATE  # tinylid needs a few seconds of speech
        self.final: list[dict] = []
        self.open: list[dict] = []
        self.shown = ("", "")

    def push(self, audio: np.ndarray) -> tuple[str, str] | None:
        """Feeds audio. Returns (final sentences, open sentence) when what to show changed."""
        lib = self.engine.lib
        if self.session is None:
            self.pending.append(audio)
            if self.language is None:  # auto-detect, first dictation: ask tinylid, again every half second
                heard = sum(map(len, self.pending))
                if heard < self.detect_at:
                    return None
                self.detect_at = heard + RATE // 2
                self.language = self.engine.detect(np.concatenate(self.pending))
                if self.language is None:
                    return None
            err = C.create_string_buffer(ERR)
            self.session = lib.tinyasr_session_new(self.engine._pack(self.language), self.language.encode(),
                                                   None, 0, 0, err, ERR)
            if not self.session:
                raise RuntimeError(f"TinyASR: {err.value.decode()}")
            audio, self.pending = np.concatenate(self.pending), []
        a, p = _pcm(audio)
        for event in json.loads(lib.tinyasr_session_push(self.session, p, len(a)) or b"[]"):
            if event["type"] == "commit":
                self.final += event["words"]
                self.open = []
            elif event["type"] == "partial":
                self.open = event["open"] + event["tail"]
        shown = (_join(self.final), _join(self.open))
        if shown == self.shown:
            return None
        self.shown = shown
        return shown

    def close(self):
        if self.session:
            self.engine.lib.tinyasr_session_free(self.session)
            self.session = None
