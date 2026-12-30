# Third-party notices

Hush's own code is under the [MIT license](LICENSE). The app bundle also ships the software below, each under its own license. The full license texts are inside the app, next to each package: `Hush.app/Contents/Resources/python/lib/python3.12/` (`LICENSE.txt`, and the `*.dist-info` folder of each package in `site-packages/`). The license of the tinyasr library is in `Hush.app/Contents/Resources/backend/hush_backend/LICENSE-tinyasr.txt`.

## Bundled software

| Software | License |
|---|---|
| Python 3.12 ([python-build-standalone](https://github.com/astral-sh/python-build-standalone)) | PSF-2.0 |
| [MLX](https://github.com/ml-explore/mlx), mlx-metal, mlx-whisper, mlx-audio | MIT |
| [tinyasr](https://github.com/dkaraush/tinyasr) (`libtinyasr.dylib`, the library that runs the TinyASR model) | Apache-2.0 |
| [parakeet-mlx](https://github.com/senstella/parakeet-mlx), transformers, huggingface_hub, tokenizers, safetensors, sentencepiece, requests, regex | Apache-2.0 |
| [PortAudio](https://www.portaudio.com), PyAudio, PyObjC, PyYAML, pydantic, tiktoken, urllib3 and other MIT packages | MIT |
| NumPy, SciPy, Numba, llvmlite, soundfile, Jinja2 and other BSD packages | BSD |
| [pynput](https://github.com/moses-palmer/pynput) | LGPL-3.0 |
| [libsndfile](https://github.com/libsndfile/libsndfile) (inside soundfile) | LGPL-2.1 |
| certifi, tqdm | MPL-2.0 |

The LGPL and MPL components are shipped unmodified, as separate files (Python sources and dynamic libraries) that can be replaced inside the bundle. Their source code is available at the links above and on PyPI.

## Models

No model ships with Hush. Each one is downloaded from Hugging Face on request, under its own license:

| Model | Author | License |
|---|---|---|
| [Parakeet TDT 0.6B v3](https://huggingface.co/nvidia/parakeet-tdt-0.6b-v3) ([MLX conversion](https://huggingface.co/mlx-community/parakeet-tdt-0.6b-v3)) | NVIDIA | CC-BY-4.0 |
| [Cohere Transcribe](https://huggingface.co/CohereLabs/cohere-transcribe-03-2026) | Cohere Labs | Apache-2.0, gated: accept its terms on Hugging Face |
| [Whisper large-v3 turbo](https://huggingface.co/openai/whisper-large-v3-turbo) ([MLX conversion](https://huggingface.co/mlx-community/whisper-large-v3-turbo)) | OpenAI | MIT |
| [TinyASR](https://huggingface.co/TelegramMessenger/TinyASR) | Telegram | Apache-2.0. Downloaded with it: [Silero VAD](https://github.com/snakers4/silero-vad), MIT |
