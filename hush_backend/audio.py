"""Audio helpers: silence filter, meter level, FLAC storage, file-backed recorder for tests."""

from pathlib import Path

import numpy as np
import soundfile as sf

from dictate import CHUNK_SIZE, SAMPLE_RATE

WINDOW = SAMPLE_RATE // 20  # 50 ms


def peak_dbfs(audio: np.ndarray) -> float:
    """Loudest 50 ms window, in dBFS. Short speech inside a long silence still counts."""
    if len(audio) == 0:
        return -120.0
    n = len(audio) // WINDOW
    windows = audio[: n * WINDOW].reshape(n, WINDOW) if n else audio[None, :]
    rms = np.sqrt(np.mean(windows.astype(np.float64) ** 2, axis=1)).max()
    return float(20 * np.log10(max(rms, 1e-6)))


def is_silent(audio: np.ndarray, threshold_db: float) -> bool:
    return peak_dbfs(audio) < threshold_db


def level(chunk: bytes) -> float:
    """Meter level 0..1 of a raw int16 chunk (-60 dBFS -> 0, 0 dBFS -> 1)."""
    if not chunk:
        return 0.0
    x = np.frombuffer(chunk, dtype=np.int16).astype(np.float64) / 32768.0
    db = 20 * np.log10(max(np.sqrt(np.mean(x ** 2)), 1e-6))
    return float(min(max((db + 60) / 60, 0.0), 1.0))


def save_flac(path: Path, audio: np.ndarray):
    path.parent.mkdir(parents=True, exist_ok=True)
    sf.write(str(path), audio, SAMPLE_RATE, format="FLAC", subtype="PCM_16")


def load_audio(path: Path) -> np.ndarray:
    audio, sr = sf.read(str(path), dtype="float32", always_2d=False)
    if sr != SAMPLE_RATE:
        raise ValueError(f"{path} is {sr} Hz, expected {SAMPLE_RATE}")
    return audio if audio.ndim == 1 else audio.mean(axis=1)


class FileRecorder:
    """Stands in for dictate.AudioRecorder: every recording returns the same file."""

    def __init__(self, path: str):
        self.audio = load_audio(Path(path))
        pcm = (self.audio * 32767).astype(np.int16).tobytes()
        self._chunks = [pcm[i:i + CHUNK_SIZE * 2] for i in range(0, len(pcm), CHUNK_SIZE * 2)]
        self.frames: list[bytes] = []
        self.is_recording = False

    def start(self):
        self.frames, self.is_recording = list(self._chunks), True

    def stop(self):
        if not self.is_recording:
            return None
        self.is_recording = False
        return self.audio.copy()

    def cleanup(self):
        pass
