"""python -m hush_backend [--test-mode] [--audio-file FILE]"""

import argparse
import logging
import os
import sys

from . import LOG_DIR, SUPPORT_DIR


def main():
    parser = argparse.ArgumentParser(prog="hush_backend")
    parser.add_argument("--test-mode", action="store_true",
                        help="no keyboard listener, no paste; enables the simulate_key command")
    parser.add_argument("--audio-file", help="16 kHz WAV/FLAC used instead of the microphone")
    args = parser.parse_args()

    # stdout carries the protocol only: keep a private handle on it, then send fd 1
    # (print() in dictate.py, native libraries) to stderr.
    protocol_out = os.fdopen(os.dup(1), "w", encoding="utf-8", buffering=1)
    os.dup2(2, 1)
    sys.stdout = sys.stderr

    LOG_DIR.mkdir(parents=True, exist_ok=True)
    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(name)s %(levelname)s %(message)s",
                        handlers=[logging.FileHandler(LOG_DIR / "backend.log"), logging.StreamHandler(sys.stderr)])

    # Before anything imports huggingface_hub: models live in the app's folder.
    os.environ["HF_HOME"] = str(SUPPORT_DIR / "models")

    from .server import Backend, Channel, paste, serve

    recorder_factory = None
    if args.audio_file:
        from .audio import FileRecorder
        recorder_factory = lambda device: FileRecorder(args.audio_file)
    paste_fn = (lambda text, auto: logging.info("fake paste: %r", text)) if args.test_mode else paste

    channel = Channel(protocol_out)
    serve(sys.stdin, channel, Backend(channel, recorder_factory, paste_fn, args.test_mode))
    os._exit(0)  # do not wait for the model thread or daemon threads


if __name__ == "__main__":
    main()
