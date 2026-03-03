#!/usr/bin/env python3
"""
Whisper Dictate — Local voice-to-text for macOS.

Hold a hotkey, speak, release — text appears at your cursor.
Runs 100% locally using MLX Whisper on Apple Silicon.
"""

import argparse
import io
import os
import subprocess
import sys
import tempfile
import threading
import time
import wave
from pathlib import Path

import numpy as np
import pyaudio
import pyperclip
import yaml
from pynput import keyboard

# ---------------------------------------------------------------------------
# Configuration
# ---------------------------------------------------------------------------

DEFAULT_CONFIG = {
    "model": "mlx-community/whisper-small-mlx",
    "language": "en",
    "hotkey": "Key.cmd_r",
    "sound_on_start": True,
    "sound_on_stop": True,
    "auto_paste": True,
    "trailing_space": True,
}

SAMPLE_RATE = 16000  # Whisper expects 16 kHz
CHANNELS = 1
CHUNK_SIZE = 1024
FORMAT = pyaudio.paInt16


def load_config(config_path: str = "config.yaml") -> dict:
    """Load config from YAML file, falling back to defaults."""
    config = DEFAULT_CONFIG.copy()
    path = Path(config_path)
    if path.exists():
        with open(path) as f:
            user_config = yaml.safe_load(f) or {}
        config.update(user_config)
    return config


# ---------------------------------------------------------------------------
# Audio Recording
# ---------------------------------------------------------------------------

class AudioRecorder:
    """Records audio from the microphone into a buffer."""

    def __init__(self, device_index: int | None = None):
        self.device_index = device_index
        self.pa = pyaudio.PyAudio()
        self.stream = None
        self.frames: list[bytes] = []
        self.is_recording = False
        self._lock = threading.Lock()

    def start(self):
        """Start recording audio."""
        with self._lock:
            if self.is_recording:
                return
            self.frames = []
            self.is_recording = True

        stream_kwargs = {
            "format": FORMAT,
            "channels": CHANNELS,
            "rate": SAMPLE_RATE,
            "input": True,
            "frames_per_buffer": CHUNK_SIZE,
            "stream_callback": self._callback,
        }
        if self.device_index is not None:
            stream_kwargs["input_device_index"] = self.device_index

        self.stream = self.pa.open(**stream_kwargs)
        self.stream.start_stream()

    def stop(self) -> np.ndarray | None:
        """Stop recording and return audio as a float32 numpy array."""
        with self._lock:
            if not self.is_recording:
                return None
            self.is_recording = False

        if self.stream:
            self.stream.stop_stream()
            self.stream.close()
            self.stream = None

        if not self.frames:
            return None

        # Convert raw bytes to float32 numpy array normalized to [-1, 1]
        audio_data = b"".join(self.frames)
        audio_np = np.frombuffer(audio_data, dtype=np.int16).astype(np.float32) / 32768.0
        return audio_np

    def _callback(self, in_data, frame_count, time_info, status):
        """PyAudio callback — runs on audio thread."""
        if self.is_recording:
            self.frames.append(in_data)
        return (None, pyaudio.paContinue)

    def list_devices(self):
        """Print available audio input devices."""
        print("\nAvailable audio input devices:\n")
        for i in range(self.pa.get_device_count()):
            info = self.pa.get_device_info_by_index(i)
            if info["maxInputChannels"] > 0:
                marker = " (DEFAULT)" if i == self.pa.get_default_input_device_info()["index"] else ""
                print(f"  [{i}] {info['name']}{marker}")
        print()

    def cleanup(self):
        """Release PyAudio resources."""
        self.pa.terminate()


# ---------------------------------------------------------------------------
# Transcription
# ---------------------------------------------------------------------------

class Transcriber:
    """Transcribes audio using MLX Whisper."""

    def __init__(self, model: str, language: str | None = None, verbose: bool = False):
        self.model = model
        self.language = language
        self.verbose = verbose
        self._loaded = False

    def warmup(self):
        """Pre-load the model so first transcription is fast."""
        print(f"Loading model: {self.model}")
        print("(First run downloads the model — this may take a minute...)\n")
        import mlx_whisper

        # Transcribe silence to trigger model load
        silence = np.zeros(SAMPLE_RATE, dtype=np.float32)
        mlx_whisper.transcribe(
            silence,
            path_or_hf_repo=self.model,
            language=self.language,
        )
        self._loaded = True
        print("Model loaded and ready!\n")

    def transcribe(self, audio: np.ndarray) -> str:
        """Transcribe audio array to text."""
        import mlx_whisper

        t0 = time.time()
        result = mlx_whisper.transcribe(
            audio,
            path_or_hf_repo=self.model,
            language=self.language,
        )
        elapsed = time.time() - t0

        text = result.get("text", "").strip()

        if self.verbose and text:
            duration = len(audio) / SAMPLE_RATE
            print(f"  Transcribed {duration:.1f}s audio in {elapsed:.2f}s: \"{text}\"")

        return text


# ---------------------------------------------------------------------------
# Text Injection
# ---------------------------------------------------------------------------

def inject_text(text: str, auto_paste: bool = True):
    """Copy text to clipboard and optionally paste it."""
    pyperclip.copy(text)

    if auto_paste:
        # Small delay to ensure clipboard is ready
        time.sleep(0.05)
        # Use osascript to simulate Cmd+V (more reliable than pyautogui on macOS)
        subprocess.run(
            [
                "osascript",
                "-e",
                'tell application "System Events" to keystroke "v" using command down',
            ],
            capture_output=True,
        )


# ---------------------------------------------------------------------------
# Sound Feedback
# ---------------------------------------------------------------------------

def play_sound(sound_file: str):
    """Play a sound file asynchronously using afplay (macOS)."""
    path = Path(__file__).parent / "sounds" / sound_file
    if path.exists():
        subprocess.Popen(["afplay", str(path)], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)


# ---------------------------------------------------------------------------
# Main App
# ---------------------------------------------------------------------------

class DictateApp:
    """Main application — ties hotkey, recording, transcription, and paste together."""

    def __init__(self, config: dict, device: int | None = None, verbose: bool = False):
        self.config = config
        self.verbose = verbose
        self.recorder = AudioRecorder(device_index=device)
        self.transcriber = Transcriber(
            model=config["model"],
            language=config.get("language"),
            verbose=verbose,
        )
        self.hotkey = self._parse_hotkey(config["hotkey"])
        self._recording = False
        self._processing = False

    @staticmethod
    def _parse_hotkey(key_str: str):
        """Parse a hotkey string like 'Key.cmd_r' into a pynput Key."""
        if key_str.startswith("Key."):
            attr = key_str[4:]
            try:
                return getattr(keyboard.Key, attr)
            except AttributeError:
                print(f"Warning: Unknown key '{key_str}', falling back to Key.cmd_r")
                return keyboard.Key.cmd_r
        # Single character key
        return keyboard.KeyCode.from_char(key_str)

    def on_press(self, key):
        """Handle key press — start recording."""
        if key == self.hotkey and not self._recording and not self._processing:
            self._recording = True
            if self.config.get("sound_on_start"):
                play_sound("start.wav")
            self.recorder.start()
            print("  Recording... (speak now)")

    def on_release(self, key):
        """Handle key release — stop recording and transcribe."""
        if key == self.hotkey and self._recording:
            self._recording = False
            self._processing = True

            if self.config.get("sound_on_stop"):
                play_sound("stop.wav")

            audio = self.recorder.stop()
            print("  Processing...")

            if audio is not None and len(audio) > SAMPLE_RATE * 0.3:
                # Only transcribe if audio is longer than 0.3 seconds
                text = self.transcriber.transcribe(audio)
                if text:
                    if self.config.get("trailing_space", True):
                        text += " "
                    inject_text(text, auto_paste=self.config.get("auto_paste", True))
                    print(f"  >> {text.strip()}")
                else:
                    print("  (no speech detected)")
            else:
                print("  (too short, skipped)")

            self._processing = False

    def run(self):
        """Start the dictation app."""
        print("=" * 56)
        print("  Whisper Dictate — Local Voice-to-Text")
        print("=" * 56)
        print()
        print(f"  Model:    {self.config['model'].split('/')[-1]}")
        print(f"  Language:  {self.config.get('language', 'auto-detect')}")
        print(f"  Hotkey:   {self.config['hotkey']}")
        print(f"  Paste:    {'auto' if self.config.get('auto_paste') else 'clipboard only'}")
        print()

        # Warm up the model
        self.transcriber.warmup()

        print("-" * 56)
        print(f"  Ready! Hold [{self.config['hotkey']}] and speak.")
        print("  Press Ctrl+C to quit.")
        print("-" * 56)
        print()

        # Start global hotkey listener
        with keyboard.Listener(
            on_press=self.on_press,
            on_release=self.on_release,
        ) as listener:
            try:
                listener.join()
            except KeyboardInterrupt:
                pass

        self.recorder.cleanup()
        print("\nGoodbye!")


# ---------------------------------------------------------------------------
# CLI
# ---------------------------------------------------------------------------

def main():
    parser = argparse.ArgumentParser(
        description="Whisper Dictate — Local voice-to-text for macOS",
        formatter_class=argparse.RawDescriptionHelpFormatter,
        epilog="""
Examples:
  python dictate.py                                    # Run with defaults
  python dictate.py --model mlx-community/whisper-large-v3-turbo-mlx
  python dictate.py --hotkey Key.alt_r                 # Use Right Option key
  python dictate.py --language en --verbose             # English, show timing
  python dictate.py --list-devices                      # Show microphones
  python dictate.py --device 2                          # Use specific mic
  python dictate.py --no-auto-paste                     # Clipboard only
        """,
    )
    parser.add_argument(
        "--model",
        help="MLX Whisper model (e.g., mlx-community/whisper-small-mlx)",
    )
    parser.add_argument(
        "--language",
        help="Language code (e.g., 'en' for English, omit for auto-detect)",
    )
    parser.add_argument(
        "--hotkey",
        help="Hotkey to hold for recording (e.g., Key.cmd_r, Key.alt_r)",
    )
    parser.add_argument(
        "--config",
        default="config.yaml",
        help="Path to config file (default: config.yaml)",
    )
    parser.add_argument(
        "--device",
        type=int,
        help="Audio input device index",
    )
    parser.add_argument(
        "--list-devices",
        action="store_true",
        help="List available audio input devices and exit",
    )
    parser.add_argument(
        "--no-auto-paste",
        action="store_true",
        help="Don't auto-paste — just copy to clipboard",
    )
    parser.add_argument(
        "--verbose", "-v",
        action="store_true",
        help="Show transcription timing details",
    )

    args = parser.parse_args()

    # List devices and exit
    if args.list_devices:
        recorder = AudioRecorder()
        recorder.list_devices()
        recorder.cleanup()
        sys.exit(0)

    # Load config, override with CLI args
    config = load_config(args.config)
    if args.model:
        config["model"] = args.model
    if args.language:
        config["language"] = args.language
    if args.hotkey:
        config["hotkey"] = args.hotkey
    if args.no_auto_paste:
        config["auto_paste"] = False

    app = DictateApp(config, device=args.device, verbose=args.verbose)
    app.run()


if __name__ == "__main__":
    main()
