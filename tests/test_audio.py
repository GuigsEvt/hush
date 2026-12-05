import numpy as np

from hush_backend.audio import is_silent, level, load_audio, peak_dbfs, save_flac

SR = 16000


def test_silence_is_filtered():
    assert is_silent(np.zeros(SR * 3, dtype=np.float32), -45)
    noise = np.random.default_rng(0).normal(0, 0.001, SR * 3).astype(np.float32)  # about -60 dBFS
    assert is_silent(noise, -45)


def test_short_speech_in_long_silence_passes():
    audio = np.zeros(SR * 5, dtype=np.float32)
    t = np.arange(int(SR * 0.3)) / SR
    audio[SR * 2: SR * 2 + len(t)] = 0.2 * np.sin(2 * np.pi * 220 * t)
    assert peak_dbfs(audio) > -20
    assert not is_silent(audio, -45)


def test_level_range():
    assert level(b"") == 0.0
    assert level(np.zeros(1024, dtype=np.int16).tobytes()) == 0.0
    assert level(np.full(1024, 32767, dtype=np.int16).tobytes()) > 0.99


def test_flac_roundtrip(tmp_path):
    audio = (0.1 * np.sin(np.arange(SR) / 10)).astype(np.float32)
    save_flac(tmp_path / "a.flac", audio)
    back = load_audio(tmp_path / "a.flac")
    assert len(back) == SR and np.abs(back - audio).max() < 1e-3
