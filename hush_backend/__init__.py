"""Hush backend: hotkey, microphone, transcription, paste, history and models,
driven by the macOS app over JSON lines on stdin/stdout."""

import os
from pathlib import Path

# The only place the app name and bundle ID are defined on the Python side.
APP_NAME = "Hush"
BUNDLE_ID = "ai.flowpace.hush"
VERSION = "0.1.0"

# HUSH_HOME relocates all data and logs (used by tests).
_home = os.environ.get("HUSH_HOME")
SUPPORT_DIR = Path(_home) if _home else Path.home() / "Library" / "Application Support" / APP_NAME
LOG_DIR = Path(_home) / "logs" if _home else Path.home() / "Library" / "Logs" / APP_NAME
