# Hush

Local voice dictation for macOS. Hold `fn`, speak, release: the text is pasted where your cursor is, in any app. Everything runs on your Mac, on Apple Silicon. No account, no quota, no cloud.

![Hush](assets/demo.gif)

**[Download Hush for Mac](https://github.com/GuigsEvt/hush/releases/latest/download/Hush.dmg)** · [hush.flowpace.ai](https://hush.flowpace.ai) · Free and open source (MIT)

Requires macOS 15 or later on Apple Silicon (M1 or newer).

## Install

1. Download `Hush.dmg` and open it.
2. Drag Hush into Applications, then open it from Applications.
3. Follow the first-launch setup: it asks for the permissions below, checks the `fn` key and downloads a model.

The app is signed and notarized by Apple.

## Use

- **Hold** `fn` to dictate, release to paste.
- **Double-tap** `fn` to keep recording hands-free until the next press.
- **Esc** cancels. The recording is kept and can be recovered from the history.

The shortcut can be changed in Settings. If pressing `fn` opens the emoji picker or starts macOS Dictation, set **System Settings > Keyboard > Press fn key to > Do Nothing**.

## Features

- **Home**: every dictation grouped by day, with search, audio playback, copy, transcribe again and delete; word count, words per minute, streak and an 8-week chart.
- **Settings**: microphone with a live level meter, shortcut, silence threshold, models, language, audio retention, permissions.
- **Live text**: with TinyASR, the words appear under the pill while you speak. The sentence in progress is dimmer, because the model can still rewrite it. The text is pasted when you release the key.
- **Silence detection**: silent recordings are not transcribed, so a model never pastes text it invented on silence.

## Models

No model ships with the app. Open **Settings > Models** and click Download on one: Hush fetches it from Hugging Face once, then works offline.

| Model | Languages | Size | Notes |
|---|---|---|---|
| **[Parakeet v3](https://huggingface.co/mlx-community/parakeet-tdt-0.6b-v3)** (recommended) | 25 European languages, detected automatically | 2.5 GB | Fastest. By NVIDIA ([original](https://huggingface.co/nvidia/parakeet-tdt-0.6b-v3)), CC-BY-4.0 |
| [Cohere Transcribe](https://huggingface.co/CohereLabs/cohere-transcribe-03-2026) | 14 languages, pick one | 4.2 GB | Most accurate. By Cohere Labs, Apache-2.0 |
| [Whisper large-v3 turbo](https://huggingface.co/mlx-community/whisper-large-v3-turbo) | About 100 languages | 1.6 GB | The only one that translates to English. By OpenAI ([original](https://huggingface.co/openai/whisper-large-v3-turbo)), MIT |
| [TinyASR](https://huggingface.co/TelegramMessenger/TinyASR) (experimental) | French, German, English, Spanish, Italian, Portuguese, detected automatically | 70 MB | The only one that shows the text while you speak. Smallest, less accurate. By Telegram, Apache-2.0 |

Cohere Transcribe is gated. Before downloading it:

1. Sign in to Hugging Face and accept the terms on the [model page](https://huggingface.co/CohereLabs/cohere-transcribe-03-2026).
2. Create a token with read access in [Settings > Access Tokens](https://huggingface.co/settings/tokens).
3. Paste it in Hush, under Settings > Models. It is stored in the macOS keychain.

## Privacy

Audio never leaves your Mac. The only network access is downloading models from Hugging Face.

Data lives in `~/Library/Application Support/Hush/` (`settings.json`, `history.sqlite`, `audio/`, `models/`), logs in `~/Library/Logs/Hush/`. Deleting both folders removes everything.

## Permissions

| Permission | Why |
|---|---|
| Microphone | record while you hold the key |
| Accessibility | paste the text into the app you are using |
| Input Monitoring | detect the shortcut in every app |

After granting Input Monitoring, macOS may ask you to quit and reopen Hush.

## Troubleshooting

| Problem | Fix |
|---|---|
| The shortcut does nothing | Check Accessibility and Input Monitoring in System Settings > Privacy & Security, then quit and reopen Hush |
| Text pasted twice | Another dictation app, or macOS Dictation, also listens to `fn`. Turn it off or change the shortcut |
| "The backend stopped" | Send `~/Library/Logs/Hush/backend.log` and the latest `python3.12-*.ips` in `~/Library/Logs/DiagnosticReports/` with an issue |

## How it works

The SwiftUI app (`macos/`) only draws the interface: window, menu bar, overlay, onboarding. It starts `python -m hush_backend` (an embedded Python) as a child process and talks to it in JSON lines over stdin/stdout ([protocol](docs/protocol.md)). The backend does the rest: hotkey, microphone, transcription, paste, history, models and settings. The app restarts the backend if it crashes (5 attempts, then an error in the window) and stops it on quit.

Parakeet, Cohere Transcribe and Whisper run on [MLX](https://github.com/ml-explore/mlx). TinyASR runs on its own small native library ([tinyasr](https://github.com/dkaraush/tinyasr), Rust), on the CPU. While you speak, it transcribes the audio as it comes in and the backend sends the text to the overlay; the pasted text comes from a second pass over the whole recording.

Because the backend is a child of Hush.app, macOS attributes its microphone, Accessibility and Input Monitoring access to **Hush**, not to Python.

## Build from source

Requirements: Xcode 16+ (Swift 6), Homebrew `portaudio` (to build PyAudio), and `./setup.sh` for the tests. TinyASR also needs [rustup](https://rustup.rs).

```bash
git clone https://github.com/GuigsEvt/hush.git
cd hush/macos
make test     # backend tests (pytest) + Swift tests
make tinyasr  # build TinyASR's library (Rust); without it the app does not offer the model
make run      # swift build, embedded Python, dist/Hush.app, open it
make dmg      # dist/Hush.dmg, signed and notarized (Developer ID)
make release  # GitHub release v<version> with Hush.dmg, marked latest
make icon     # rebuild AppIcon.icns from AppIcon.svg (needs librsvg)
```

`make tinyasr` fetches the tinyasr sources at a pinned commit into `macos/vendor/`, installs the pinned Rust toolchain if missing and writes `hush_backend/libtinyasr.dylib`, which `make app` then ships and signs. It is optional for a local build and required by `make dmg`.

`make app` downloads [python-build-standalone](https://github.com/astral-sh/python-build-standalone) 3.12 (pinned release, SHA-256 checked, cached in `macos/vendor/`), installs `macos/requirements-app.txt` into the bundle, ships PortAudio next to PyAudio and signs every Mach-O inside. MLX is installed from the wheel built for the minimum macOS (`LSMinimumSystemVersion`), not the build machine's: a newer wheel crashes on older systems.

During development, `swift run` in `macos/` uses the repository's `venv/` instead of the embedded Python.

### Signing and notarization

| | `make app` (local) | `make dmg` (distribution) |
|---|---|---|
| Identity | `DEVELOPER_ID` (name or SHA-1), default the maintainer's Developer ID; ad hoc if absent from the keychain | Developer ID required |
| Hardened runtime | yes | yes |
| Secure timestamp | no (works offline) | yes |
| Notarized | no | app and DMG, both stapled |

Bump `VERSION` in `hush_backend/__init__.py` before each release. The download link above always serves the newest release.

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

`dictate.py` is the same engine without the app, for the terminal. It needs Python 3.11+ and Homebrew.

### Setup

```bash
git clone https://github.com/GuigsEvt/hush.git
cd hush
./setup.sh
```

Or by hand:

```bash
brew install portaudio
python3 -m venv venv
source venv/bin/activate
pip install -r requirements.txt
```

With uv: `uv venv && source .venv/bin/activate && uv pip install -r requirements.txt`.

Models download from Hugging Face on first run. `./download-model.sh` saves Whisper models to `models/` for offline use instead.

### Run

```bash
source venv/bin/activate

python dictate.py                          # terminal mode: hold SPACE to record, release to transcribe
python dictate.py --global                 # hold fn in any app (needs Input Monitoring)
python dictate.py --language en            # skip the language prompt
python dictate.py --language auto          # auto-detect the language
python dictate.py --global --hotkey esc    # another hotkey
python dictate.py --model models/whisper-small-mlx   # a local model
```

| Mode | Command | How it works | Permissions |
|------|---------|--------------|-------------|
| **Terminal** (default) | `python dictate.py` | Hold SPACE to record | None |
| **Global** | `python dictate.py --global` | Hold fn in any app | Microphone, Accessibility, Input Monitoring for your terminal |

Terminal mode reads raw stdin and needs no permission. Global mode uses a Quartz event tap for the fn key and [pynput](https://github.com/moses-palmer/pynput) for the other keys; grant the permissions to your terminal in System Settings > Privacy & Security, then restart it.

### Language

Without `--language`, `dictate.py` asks which language you will speak (or auto-detect), then whether the text should be in that language or translated to English. Translation uses Whisper's built-in translation, so it needs the `mlx` backend.

### Backends

| Backend | Model | Languages | Notes |
|---------|-------|-----------|-------|
| **parakeet** (default) | `mlx-community/parakeet-tdt-0.6b-v3` | 25 European, auto-detected | Fastest (~0.1 s for 8 s of audio), punctuation included. Cannot translate. |
| cohere | `CohereLabs/cohere-transcribe-03-2026` | 14, set with `--language` (defaults to `fr`) | Most accurate on the Open ASR leaderboard. Gated: accept the license on Hugging Face and log in with `hf auth login`. Cannot translate. |
| mlx | Whisper models below | ~100, auto-detect or `--language` | Only backend that can translate to English. |
| faster-whisper | Systran models | ~100 | NVIDIA GPU or CPU. |

```bash
python dictate.py --global --language fr                         # Parakeet (config default)
python dictate.py --global --language fr --backend cohere --model CohereLabs/cohere-transcribe-03-2026
python dictate.py --global --language fr --backend mlx --model mlx-community/whisper-large-v3-turbo
```

Parakeet and Cohere can produce a few words on near-silent recordings; keep recordings to actual speech.

Whisper models for the `mlx` backend:

| Model | Size | Command |
|-------|------|---------|
| tiny | ~75 MB | `--model mlx-community/whisper-tiny-mlx` |
| base | ~150 MB | `--model mlx-community/whisper-base-mlx` |
| small | ~500 MB | `--model mlx-community/whisper-small-mlx` |
| medium | ~1.5 GB | `--model mlx-community/whisper-medium-mlx` |
| large-v3 | ~3 GB | `--model mlx-community/whisper-large-v3-mlx` |
| **large-v3-turbo** (best tradeoff) | ~1.6 GB | `--model mlx-community/whisper-large-v3-turbo-mlx` |

For NVIDIA GPU or CPU-only systems: in `requirements.txt`, comment out `mlx-whisper` and uncomment `faster-whisper`, reinstall, set `backend: "faster-whisper"` in `config.yaml` and use a Systran model (`--model Systran/faster-whisper-small`).

### Configuration

Edit `config.yaml`:

```yaml
backend: "parakeet"                           # parakeet, cohere, mlx or faster-whisper
model: "mlx-community/parakeet-tdt-0.6b-v3"   # HuggingFace repo or local path
language: "en"                                # en, fr, de, etc. or null for auto-detect
hotkey: "fn"                                  # fn key (bottom-left on Mac)
auto_paste: true                              # auto Cmd+V after transcription
show_overlay: true                            # floating "Listening..." indicator
sound_on_start: true
sound_on_stop: true
trailing_space: true
```

Hotkeys: `fn` (default), `esc`, `ctrl_r`, `ctrl_l`, `alt_r`, `alt_l`, `cmd_r`, `shift_r`, `space`, `tab`, `enter`, `f1`-`f12`, or any single character. The legacy `Key.xxx` format (e.g. `Key.ctrl_r`) also works.

### Options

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

### Troubleshooting

| Problem | Fix |
|---------|-----|
| `portaudio.h not found` | `brew install portaudio` then `pip install pyaudio` |
| `ModuleNotFoundError` | Activate the venv: `source venv/bin/activate` |
| Hotkey not detected (global mode) | Grant Input Monitoring, restart the terminal. Test with `--debug-keys` |
| No audio devices | `python dictate.py --list-devices`, check the mic is connected |
| Text pasted twice | Another dictation app (or macOS Dictation) also listens to fn. Quit it or use `--hotkey alt_r` |
| Poor accuracy | Try `--backend cohere`, prefer the built-in mic over Bluetooth headsets (`--list-devices`, `--device N`) |
| First transcription slow | The model downloads on first use, then stays cached in `~/.cache/huggingface/` |

## Project structure

```
macos/                  Hush, the SwiftUI app (SwiftPM, make app / make dmg)
hush_backend/           Backend of the app (JSON lines server, hotkey state machine, history, models)
docs/protocol.md        App <-> backend protocol
dictate.py              Transcription engine and command-line tool (parakeet/cohere/mlx/faster-whisper)
overlay.py              Floating "Listening..." indicator of the command line (PyObjC)
config.yaml             Command-line configuration
setup.sh                Automated setup
download-model.sh       Interactive Whisper model downloader
requirements.txt        Python dependencies
tests/                  pytest suite, including an end-to-end run of the backend
test_e2e.py             End-to-end test of the command line (simulates key events via Quartz)
sounds/                 Recording start and stop feedback
```

## License

[MIT](LICENSE). The app also bundles open-source libraries under their own licenses, and each model keeps the license of its author: see [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
