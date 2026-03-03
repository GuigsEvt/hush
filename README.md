# Whisper Dictate

A lightweight, fully local voice-to-text dictation app for macOS. Press a hotkey, speak, and your words appear wherever your cursor is — no internet required, no data leaves your machine.

Built on OpenAI's Whisper model running locally via [MLX Whisper](https://github.com/ml-explore/mlx-examples/tree/main/whisper) (optimized for Apple Silicon).

## How It Works

```
Hold hotkey → Speak → Release hotkey → Text appears at your cursor
```

1. **You press and hold** the configured hotkey (default: Right Command)
2. **Audio is captured** from your microphone
3. **Whisper processes** the audio locally on your Mac's Neural Engine / GPU
4. **Text is injected** into whatever app is focused (via clipboard + Cmd+V)

Everything runs on your machine. Zero network calls. Zero latency from API round-trips.

---

## Features

- 100% local — no internet, no API keys, no subscriptions
- Works in any app (VSCode, Slack, Chrome, Notes, Terminal, etc.)
- Apple Silicon optimized via MLX framework
- Configurable hotkey, model size, and language
- Sound feedback when recording starts/stops
- Menubar icon shows recording state

---

## Requirements

### Hardware

- **Mac with Apple Silicon** (M1/M2/M3/M4, any variant)
- **RAM**: See model table below (you have 512GB — any model works)
- **Storage**: 50MB to 3GB depending on model choice

### Software

- macOS 13 (Ventura) or later
- Python 3.11+ (via Homebrew)
- Homebrew (`/opt/homebrew/bin/brew`)

---

## Whisper Models — Which One to Choose?

All models are free, open-source, and run fully locally. Bigger models are more accurate but use more memory and take longer.

| Model | Size on Disk | RAM Usage | Speed (M3 Ultra) | English Accuracy | Best For |
|-------|-------------|-----------|-------------------|-----------------|----------|
| **tiny** | ~75 MB | ~400 MB | Real-time (instant) | Good (~85%) | Quick notes, low resource usage |
| **base** | ~150 MB | ~500 MB | Real-time (instant) | Better (~90%) | Casual dictation |
| **small** | ~500 MB | ~1 GB | Real-time (instant) | Great (~93%) | **Recommended starting point** |
| **medium** | ~1.5 GB | ~3 GB | Near real-time | Excellent (~96%) | Serious dictation, accents |
| **large-v3** | ~3 GB | ~6 GB | ~1-2s processing | Best (~98%) | Maximum accuracy, rare words |
| **large-v3-turbo** | ~1.6 GB | ~3.5 GB | Near real-time | Excellent (~97%) | Best speed/accuracy trade-off |

### Recommendations

- **Start with `small`** — it's instant on your hardware and handles English very well
- **Upgrade to `large-v3-turbo`** if you want near-perfect accuracy without slowdown
- **Use `large-v3`** if you need maximum accuracy and don't mind a 1-2 second delay
- **Use `tiny`** only for testing or if you want absolute minimum resource usage

With your **M3 Ultra + 512GB RAM**, you can comfortably run `large-v3` with zero impact on your system.

### Multi-Language Support

All models support 99 languages. Whisper auto-detects the spoken language, or you can lock it to English for better performance. The `large-v3` model is significantly better for non-English languages.

---

## Installation

### Quick Setup (Recommended)

```bash
cd /Users/tradeverse/Documents/Gen3Labs/whisper-dictate
chmod +x setup.sh
./setup.sh
```

The setup script will:
1. Create a Python virtual environment
2. Install all dependencies (MLX Whisper, PyAudio, pynput, etc.)
3. Download the default Whisper model
4. Test your microphone

### Manual Setup

```bash
# Create virtual environment with Python 3.12
python3.12 -m venv venv
source venv/bin/activate

# Install dependencies
pip install -r requirements.txt

# Download the model (first run will auto-download, but you can pre-fetch)
python -c "import mlx_whisper; mlx_whisper.transcribe('test', path_or_hf_repo='mlx-community/whisper-small-mlx')"
```

### Install PortAudio (required for microphone access)

```bash
brew install portaudio
```

---

## macOS Permissions Setup

This app needs two macOS permissions to work. You'll be prompted automatically on first run, but here's what to expect:

### 1. Microphone Access

- On first run, macOS will show: *"Terminal (or Python) wants to access the microphone"*
- Click **Allow**
- If you missed the prompt: **System Settings → Privacy & Security → Microphone** → enable for Terminal / your terminal app

### 2. Accessibility Access (for global hotkey + text injection)

The app needs Accessibility access to:
- Listen for the hotkey when other apps are focused
- Simulate Cmd+V to paste transcribed text

**Setup:**
1. Open **System Settings → Privacy & Security → Accessibility**
2. Click the **+** button
3. Add your **Terminal app** (Terminal.app, iTerm2, Warp, etc.)
4. Toggle it **ON**
5. If running from an IDE, add that IDE too (e.g., VSCode)

> **Note:** If the hotkey doesn't work after granting access, try restarting your terminal.

### 3. Input Monitoring (may be required)

Some macOS versions also require Input Monitoring for global key listeners:

1. Open **System Settings → Privacy & Security → Input Monitoring**
2. Add your terminal app
3. Toggle it **ON**

---

## Configuration

Edit `config.yaml` to customize behavior:

```yaml
# Whisper model — see model table above
model: "mlx-community/whisper-small-mlx"

# Language — "en" for English-only (faster), null for auto-detect
language: "en"

# Hotkey — the key that triggers recording
# Options: Key.cmd_r (Right Cmd), Key.f18, Key.ctrl_r, Key.alt_r
hotkey: "Key.cmd_r"

# Sound feedback
sound_on_start: true
sound_on_stop: true

# Auto-paste after transcription (if false, just copies to clipboard)
auto_paste: true

# Add trailing space after transcription
trailing_space: true
```

### Hotkey Options

| Key | Config Value | Notes |
|-----|-------------|-------|
| Right Command | `Key.cmd_r` | **Default** — doesn't conflict with shortcuts |
| Right Option | `Key.alt_r` | Good alternative |
| Right Control | `Key.ctrl_r` | Works well |
| Fn key | `Key.fn` | May not work on all keyboards (macOS intercepts it) |
| F18 | `Key.f18` | Great if you remap Caps Lock to F18 via Karabiner |
| Caps Lock | — | Remap to F18 using [Karabiner-Elements](https://karabiner-elements.pqrs.org/) |

#### Recommended: Remap Caps Lock to F18

The best dictation experience uses a dedicated key. Caps Lock is perfect because:
- It's easy to reach
- You probably never use it
- It won't conflict with any app shortcuts

Install [Karabiner-Elements](https://karabiner-elements.pqrs.org/) and remap Caps Lock → F18, then set `hotkey: "Key.f18"` in config.

---

## Usage

### Start the App

```bash
cd /Users/tradeverse/Documents/Gen3Labs/whisper-dictate
source venv/bin/activate
python dictate.py
```

### Daily Use

1. Start the app (it runs in the background in your terminal)
2. Open any app (browser, editor, chat, etc.)
3. Place your cursor where you want text
4. **Hold the hotkey** and speak naturally
5. **Release the hotkey** — text appears at your cursor

### Command-Line Options

```bash
# Use a specific model
python dictate.py --model mlx-community/whisper-large-v3-turbo-mlx

# Change the hotkey
python dictate.py --hotkey Key.alt_r

# Specify language
python dictate.py --language en

# Verbose output (shows transcription timing)
python dictate.py --verbose

# List available audio devices
python dictate.py --list-devices

# Use a specific microphone
python dictate.py --device 2
```

### Stop the App

Press `Ctrl+C` in the terminal, or close the terminal window.

---

## Changing Models

You can switch models anytime. The new model downloads automatically on first use.

```bash
# Small (default) — fast, good accuracy
python dictate.py --model mlx-community/whisper-small-mlx

# Large v3 Turbo — best speed/accuracy balance
python dictate.py --model mlx-community/whisper-large-v3-turbo-mlx

# Large v3 — maximum accuracy
python dictate.py --model mlx-community/whisper-large-v3-mlx

# Tiny — minimum resources
python dictate.py --model mlx-community/whisper-tiny-mlx

# Base
python dictate.py --model mlx-community/whisper-base-mlx

# Medium
python dictate.py --model mlx-community/whisper-medium-mlx
```

Models are cached in `~/.cache/huggingface/` so they only download once.

---

## Troubleshooting

### "No audio devices found"
- Run `python dictate.py --list-devices` to see available devices
- Make sure PortAudio is installed: `brew install portaudio`

### Hotkey doesn't work
- Grant Accessibility access to your terminal (see Permissions section)
- Grant Input Monitoring access to your terminal
- Restart your terminal after granting permissions
- Try a different hotkey: `python dictate.py --hotkey Key.alt_r`

### Poor transcription quality
- Upgrade to a larger model: `--model mlx-community/whisper-large-v3-turbo-mlx`
- Speak clearly and at normal pace
- Reduce background noise
- Lock language to English: `--language en`

### "ModuleNotFoundError: No module named 'mlx'"
- Make sure you're using the virtual environment: `source venv/bin/activate`
- Reinstall: `pip install -r requirements.txt`

### First run is slow
- The model needs to download on first run (500MB - 3GB depending on model)
- Subsequent runs load from cache and start in seconds
- MLX also compiles the model on first use — second run will be faster

### Text doesn't paste
- Grant Accessibility access to your terminal
- Try `python dictate.py --no-auto-paste` to just copy to clipboard without auto-paste
- Then manually Cmd+V

---

## Architecture

```
dictate.py              # Main app — hotkey listener, recording, transcription, paste
config.yaml             # User configuration
setup.sh                # Automated installation script
requirements.txt        # Python dependencies
sounds/
  start.wav             # Recording start sound
  stop.wav              # Recording stop sound
```

### How the Pipeline Works

```
┌─────────────┐     ┌──────────────┐     ┌─────────────┐     ┌───────────┐
│ Hotkey Held  │────▶│ Record Audio │────▶│ MLX Whisper │────▶│  Paste    │
│ (pynput)     │     │ (PyAudio)    │     │ Transcribe  │     │ (Cmd+V)   │
└─────────────┘     └──────────────┘     └─────────────┘     └───────────┘
```

1. **pynput** listens for global key events
2. **PyAudio** captures microphone audio into a buffer
3. **MLX Whisper** runs the Whisper model on Apple Silicon (Metal GPU)
4. **pyperclip + pyautogui** copies text to clipboard and simulates Cmd+V

---

## License

MIT — do whatever you want with it.
