"""settings.json: defaults merged with what the user changed."""

import json
import threading
from pathlib import Path

DEFAULTS = {
    "active_model": None,          # catalog id; None until a model is installed and chosen
    "language": "auto",            # "auto" or a language code
    "translate": False,            # translate to English (Whisper only)
    "hotkey": "fn",                # fn, alt_r, ctrl_r, ... (see dictate.KEY_MAP)
    "double_tap_lock": True,
    "tap_max_ms": 250,             # a press shorter than this is a tap, not a hold
    "double_tap_window_ms": 1000,  # max gap between the two taps of a double tap
    "silence_threshold_db": -45,   # recordings quieter than this are not transcribed
    "device": None,                # input device name; None = system default
    "sounds": True,
    "show_overlay": True,
    "show_menu_bar_icon": True,
    "auto_paste": True,            # False = copy to clipboard only
    "trailing_space": True,
    "numbers_as_digits": True,     # Parakeet only: "soixante-quatre" -> "64" after transcription
    "audio_retention_days": 30,    # 7, 30, or None to keep forever
    "onboarding_done": False,
}


class Settings:
    def __init__(self, path: Path):
        self.path = path
        self._lock = threading.Lock()
        self.values = dict(DEFAULTS)
        if path.exists():
            stored = json.loads(path.read_text() or "{}")
            self.values.update({k: v for k, v in stored.items() if k in DEFAULTS})

    def __getitem__(self, key):
        return self.values[key]

    def update(self, patch: dict) -> dict:
        unknown = set(patch) - set(DEFAULTS)
        if unknown:
            raise ValueError(f"unknown settings: {', '.join(sorted(unknown))}")
        with self._lock:
            self.values.update(patch)
            self.path.parent.mkdir(parents=True, exist_ok=True)
            tmp = self.path.with_suffix(".tmp")
            tmp.write_text(json.dumps(self.values, indent=2))
            tmp.replace(self.path)
            return dict(self.values)
