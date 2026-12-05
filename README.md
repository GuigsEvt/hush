# Whisper Dictate

Local voice-to-text dictation for macOS. Hold a key, speak, release -- text appears at your cursor. Runs 100% locally on Apple Silicon (NVIDIA Parakeet by default, also Cohere Transcribe or Whisper). No internet required after the first model download.

![Whisper Dictate Demo](assets/demo.gif)

## Hush, the macOS app

Hush wraps this backend in a native macOS app for everyday dictation: hold `fn`, speak, release, and the text is pasted where your cursor is. Everything runs locally on Apple Silicon. No account, no quota, no cloud.

- **Hold** the key to dictate, **double-tap** it to keep recording hands-free until the next press, **Esc** to cancel (the recording is kept and can be recovered).
- **Home**: every dictation grouped by day, with search, audio playback, copy, transcribe again, delete; word count, words per minute, streak and an 8-week chart.
- **Settings**: microphone with a live meter, shortcut, silence threshold, models, language, audio retention, permissions.
- **Models**, downloaded from Settings (none at first launch): Parakeet v3 (fastest, 25 European languages, recommended), Cohere Transcribe (most accurate, 14 languages, gated: accept its license on Hugging Face and paste a token, stored in the keychain), Whisper large-v3 turbo (~100 languages, the only one that translates to English).
- Silent recordings are not transcribed, so models never paste text they invented on silence.

Data lives in `~/Library/Application Support/Hush/` (`settings.json`, `history.sqlite`, `audio/`, `models/`), logs in `~/Library/Logs/Hush/`. Deleting both folders removes everything.

### How it works

The SwiftUI app (`macos/`) only draws the interface: window, menu bar, overlay, onboarding. It starts `python -m hush_backend` as a child process and talks to it in JSON lines over stdin/stdout ([protocol](docs/protocol.md)). The backend does the rest (hotkey, microphone, transcription, paste, history, models, settings) and reuses the transcribers of `dictate.py`. The app restarts the backend if it crashes (5 attempts, then an error in the window) and stops it on quit.

Because the backend is a child of Hush.app, macOS attributes its microphone, Accessibility and Input Monitoring access to **Hush**, not to Python.

### Build

Requirements: Xcode 16+ (Swift 6), Homebrew `portaudio` (to build PyAudio), and `./setup.sh` for the tests.

```bash
cd macos
make test   # backend tests (pytest) + Swift tests
make run    # swift build, embedded Python, dist/Hush.app, open it
make dmg    # dist/Hush.dmg, signed and notarized (Developer ID)
make release  # GitHub release v<version> with Hush.dmg, marked latest
make icon   # rebuild AppIcon.icns from AppIcon.svg (needs librsvg)
```

`make app` downloads [python-build-standalone](https://github.com/astral-sh/python-build-standalone) 3.12 (pinned release, SHA-256 checked, cached in `macos/vendor/`), installs `macos/requirements-app.txt` into the bundle, ships PortAudio next to PyAudio and signs every Mach-O inside.

During development, `swift run` in `macos/` uses the repository's `venv/` instead of the embedded Python.

### Signing and notarization

| | `make app` (local) | `make dmg` (distribution) |
|---|---|---|
| Identity | `DEVELOPER_ID` (name or SHA-1), default the maintainer's Developer ID; ad hoc if absent from the keychain | Developer ID required |
| Hardened runtime | yes | yes |
| Secure timestamp | no (works offline) | yes |
| Notarized | no | app and DMG, both stapled |

Download link that always serves the newest release: `https://github.com/GuigsEvt/whisper-dictate/releases/latest/download/Hush.dmg`. Bump `VERSION` in `hush_backend/__init__.py` before each release.

`make dmg` uses the notarytool keychain profile `NOTARY_PROFILE` (default `notarytool`), created once with `xcrun notarytool store-credentials notarytool --apple-id <email> --team-id <TEAMID>`. Force an ad hoc build with `DEVELOPER_ID=- make app`.

Sign local builds with a stable identity: macOS ties Accessibility and Input Monitoring to the signature, and an ad hoc one changes at every build, so granted permissions stop applying.

Entitlements (outside the App Store: the sandbox forbids listening to the keyboard globally and pasting into other apps):

| Binary | Entitlement | Why |
|---|---|---|
| Hush | `device.audio-input` | the hardened runtime blocks the microphone without it |
| Python | `device.audio-input` | the backend opens the microphone itself |
| Python | `cs.allow-unsigned-executable-memory` | mlx-whisper imports numba, whose LLVM JIT makes pages executable at import time |
| Python, ad hoc only | `cs.disable-library-validation` | ad hoc signatures have no Team ID, so library validation would reject every library |

Accessibility and Input Monitoring are privacy permissions granted in System Settings, not entitlements.

## Command line

The original command-line tool works on its own, without the app.

### Quick Start

### Option A: Automated setup

```bash
git clone https://github.com/GuigsEvt/whisper-dictate.git
cd whisper-dictate
chmod +x setup.sh download-model.sh
./setup.sh
```

### Option B: Manual setup with pip

```bash
git clone https://github.com/GuigsEvt/whisper-dictate.git
cd whisper-dictate
brew install portaudio
python3 -m venv venv
source venv/bin/activate
pip install -r requirements.txt
```

### Option C: Manual setup with uv

```bash
git clone https://github.com/GuigsEvt/whisper-dictate.git
cd whisper-dictate
brew install portaudio
uv venv
source .venv/bin/activate
uv pip install -r requirements.txt
```

### Download a model (optional)

```bash
./download-model.sh
```

Models auto-download from HuggingFace on first run if you skip this step.

### Run

```bash
source venv/bin/activate   # or .venv/bin/activate if using uv

# Terminal mode (default) -- hold SPACE to record, release to transcribe
python dictate.py

# Global mode -- hold fn key in any app (needs Input Monitoring permission)
python dictate.py --global

# Skip language prompt (use English directly)
python dictate.py --language en

# Auto-detect any language
python dictate.py --language auto

# Global mode with a different hotkey
python dictate.py --global --hotkey esc

# Use a local model
python dictate.py --model models/whisper-small-mlx
```

## Requirements

- macOS with Apple Silicon (M1/M2/M3/M4)
- Python 3.11+
- Homebrew
- PortAudio (`brew install portaudio`)

## Modes

| Mode | Command | How It Works | Permissions |
|------|---------|--------------|-------------|
| **Terminal** (default) | `python dictate.py` | Hold SPACE to record | None |
| **Global** | `python dictate.py --global` | Hold fn key in any app | Input Monitoring |

Terminal mode uses raw stdin -- works immediately, no permissions needed. Global mode uses Quartz event tap for the fn key and [pynput](https://github.com/moses-palmer/pynput) for other keys -- works in any app.

## Language

On launch, Whisper Dictate asks two questions:

**1. What language will you speak?**

```
  [0]  Auto-detect (any language)
  [1]  English (en) *
  [2]  French (fr)
  [3]  German (de)
  ...
  Speak [1]:
```

**2. What language should the text be in?**

```
  [0]  Same as spoken language
  [1]  English (translate to English)
  Output [0]:
```

This means you can:
- Speak French and get French text (transcription)
- Speak French and get English text (translation)
- Speak any language with auto-detect and get text in that language
- Skip both prompts with `--language en` or `--language auto` on the command line

Translation to English uses Whisper's built-in translation model -- no extra tools needed.

Supported: English, French, German, Spanish, Italian, Portuguese, Dutch, Japanese, Chinese, Korean, Russian, Arabic, Hindi, Polish, Turkish, Swedish, Danish, Norwegian, Finnish, Ukrainian -- or any language code Whisper supports.

## Backends

| Backend | Model | Languages | Notes |
|---------|-------|-----------|-------|
| **parakeet** (default) | `mlx-community/parakeet-tdt-0.6b-v3` | 25 European, auto-detected | Fastest (~0.1s for 8s of audio), punctuation included. Cannot translate. |
| cohere | `CohereLabs/cohere-transcribe-03-2026` | 14, set with `--language` (defaults to `fr`) | Most accurate on the Open ASR leaderboard. Gated: accept the license on Hugging Face and log in with `hf auth login`. Cannot translate. |
| mlx | Whisper models below | ~100, auto-detect or `--language` | Only backend that can translate to English. |
| faster-whisper | Systran models | ~100 | NVIDIA GPU or CPU. |

```bash
python dictate.py --global --language fr                         # Parakeet (config default)
python dictate.py --global --language fr --backend cohere --model CohereLabs/cohere-transcribe-03-2026
python dictate.py --global --language fr --backend mlx --model mlx-community/whisper-large-v3-turbo
```

Parakeet and Cohere can produce a few words on near-silent recordings; keep recordings to actual speech.

### Whisper models (`mlx` backend)

| Model | Size | Accuracy | Command |
|-------|------|----------|---------|
| tiny | ~75 MB | Good | `--model mlx-community/whisper-tiny-mlx` |
| base | ~150 MB | Better | `--model mlx-community/whisper-base-mlx` |
| **small** | ~500 MB | **Great** | `--model mlx-community/whisper-small-mlx` |
| medium | ~1.5 GB | Excellent | `--model mlx-community/whisper-medium-mlx` |
| large-v3 | ~3 GB | Best | `--model mlx-community/whisper-large-v3-mlx` |
| large-v3-turbo | ~1.6 GB | Best tradeoff | `--model mlx-community/whisper-large-v3-turbo-mlx` |

**large-v3-turbo** is the best tradeoff.

Use `./download-model.sh` to save Whisper models locally in `models/` for offline use. Otherwise they auto-download to `~/.cache/huggingface/` on first run.

## Configuration

Edit `config.yaml`:

```yaml
backend: "parakeet"                           # parakeet, cohere, mlx or faster-whisper
model: "mlx-community/parakeet-tdt-0.6b-v3"   # HuggingFace repo or local path
language: "en"                              # en, fr, de, etc. or null for auto-detect
hotkey: "fn"                                # fn key (bottom-left on Mac)
auto_paste: true                            # auto Cmd+V after transcription
show_overlay: true                          # floating "Listening..." indicator
sound_on_start: true
sound_on_stop: true
trailing_space: true
```

### Hotkey Options

`fn` (default), `esc`, `ctrl_r`, `ctrl_l`, `alt_r`, `alt_l`, `cmd_r`, `shift_r`, `space`, `tab`, `enter`, `f1`-`f12`, or any single character.

Legacy `Key.xxx` format (e.g. `Key.ctrl_r`) also works.

### fn Key Setup

The fn (Globe) key is the bottom-left key on Mac keyboards. By default macOS maps it to the emoji picker, so you need to disable that:

**System Settings > Keyboard > "Press fn key to" > "Do Nothing"**

This frees the fn key for Whisper Dictate to use.

## CLI Reference

```
python dictate.py [options]

--global              Global hotkey mode (hold key in any app)
--hotkey KEY          Hotkey for global mode (default: fn). Options: fn, esc, ctrl_r, etc.
--model PATH          Model path or HuggingFace repo
--language LANG       Language code (default: en). Use "auto" for auto-detect. Skips interactive prompt.
--backend BACKEND     parakeet, cohere, mlx or faster-whisper
--config FILE         Config file path (default: config.yaml)
--device N            Audio input device index (or `device:` in config.yaml)
--list-devices        List available microphones
--no-auto-paste       Copy to clipboard only, no Cmd+V
--verbose, -v         Show timing and key events
--debug-keys          Show all key events pynput detects
--test                Self-test: load model, show overlay, record, transcribe
```

## Overlay

When recording, a floating "Listening..." indicator with a pulsing red dot appears at the top-center of your screen. Disable with `show_overlay: false` in `config.yaml`.

## faster-whisper Backend

For NVIDIA GPU or CPU-only systems:

1. Edit `requirements.txt` -- comment out `mlx-whisper`, uncomment `faster-whisper`
2. Reinstall: `pip install -r requirements.txt`
3. Set `backend: "faster-whisper"` in `config.yaml`
4. Use Systran models: `--model Systran/faster-whisper-small`

## macOS Permissions

**Terminal mode** (default) works without any special permissions.

**Global mode** (`--global`) requires:

1. **Microphone** -- System Settings > Privacy & Security > Microphone > enable your terminal
2. **Accessibility** -- System Settings > Privacy & Security > Accessibility > add your terminal
3. **Input Monitoring** -- System Settings > Privacy & Security > Input Monitoring > add your terminal

Restart your terminal after granting. Use `--debug-keys` to verify pynput can see your keystrokes.

## Troubleshooting

| Problem | Fix |
|---------|-----|
| `portaudio.h not found` | `brew install portaudio` then `pip install pyaudio` |
| `ModuleNotFoundError` | Activate venv: `source venv/bin/activate` |
| Hotkey not detected (global mode) | Grant Input Monitoring, restart terminal. Test with `--debug-keys` |
| No audio devices | `python dictate.py --list-devices` -- check mic is connected |
| Text pasted twice | Another dictation app (or macOS Dictation) also listens to fn. Quit it or use `--hotkey alt_r` |
| Poor accuracy | Try `--backend cohere`, prefer the built-in mic over Bluetooth headsets (`--list-devices`, `--device N`) |
| `There is no Stream(cpu, 1) in current thread` | Update to latest version (all model calls now run on one worker thread) |
| First transcription slow | Model downloads on first use, cached in `~/.cache/huggingface/` after |
| SPACE triggers multiple recordings | Update to latest version (fixed key-repeat timeout) |

## Project Structure

```
dictate.py              Main app -- hotkey, recording, transcription (parakeet/cohere/mlx/faster-whisper), paste
overlay.py              Floating "Listening..." indicator (PyObjC)
config.yaml             User configuration
download-model.sh       Interactive Whisper model downloader
setup.sh                Automated setup script
requirements.txt        Python dependencies
test_e2e.py             End-to-end test (simulates key events via Quartz)
hush_backend/           Backend of the Hush app (JSON lines server, hotkey state machine, history, models)
tests/                  pytest suite, including an end-to-end run of the backend
macos/                  Hush, the SwiftUI app (SwiftPM, make app / make dmg)
docs/protocol.md        App <-> backend protocol
models/                 Downloaded models (git-ignored)
sounds/
  start.wav             Recording start feedback
  stop.wav              Recording stop feedback
```

## License

MIT
