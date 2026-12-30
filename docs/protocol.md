# Hush backend protocol

The macOS app starts the backend as a child process:

```
python -m hush_backend [--test-mode] [--audio-file FILE]
```

They talk in **JSON lines** over the child's stdin (app → backend) and stdout (backend → app).
One JSON object per line, UTF-8. No network port. stderr is free-form logging, also written to
`~/Library/Logs/Hush/backend.log`. The backend exits when its stdin closes.

## Messages

**Request** (app → backend). `id` is any JSON value chosen by the app, `args` is optional.

```json
{"id": 7, "cmd": "history", "args": {"query": "invoice", "limit": 50}}
```

**Response** (backend → app), always with the request's `id`. Requests are handled concurrently, so
responses may arrive out of order.

```json
{"id": 7, "ok": true, "result": [...]}
{"id": 7, "ok": false, "error": "audio not available"}
```

**Event** (backend → app), pushed at any time, no `id`.

```json
{"event": "level", "data": {"value": 0.42}}
```

A line that is not valid JSON gets `{"id": null, "ok": false, "error": "invalid JSON"}`.

## Objects

**Dictation**

| field | type | |
|---|---|---|
| `id` | string | |
| `created_at` | number | Unix time, seconds |
| `text` | string | may contain line breaks |
| `duration` | number | audio seconds |
| `words` | int | |
| `model` | string? | catalog id |
| `language` | string? | `auto` or a code |
| `status` | string | `ok`, `dismissed` (Esc), `empty` (silence, nothing pasted) |
| `audio_path` | string? | FLAC 16 kHz mono, null once purged |

**Model**: `id`, `name`, `repo`, `backend`, `languages` (codes), `auto_detect`, `fixed_language`
(a language must be chosen), `translate` (can translate to English), `gated` (needs an HF token),
`license`, `approx_bytes`, `note`, `url`, `installed`, `downloading`, `size_on_disk`.

**Settings**: see `hush_backend/settings.py` (`DEFAULTS`). Stored in
`~/Library/Application Support/Hush/settings.json`.

## Commands

| cmd | args | result |
|---|---|---|
| `hello` | | `{app, bundle_id, version, settings, models, model_state, paused, support_dir}` |
| `get_settings` | | settings |
| `set_settings` | `patch` | settings. Reloads the model, hotkey or microphone when needed |
| `list_models` | | `[Model]` |
| `download_model` | `id` | null; progress comes as events |
| `cancel_download` | `id` | null |
| `delete_model` | `id` | `[Model]`; deactivates it if it was active |
| `activate_model` | `id` | settings; loading comes as `model_state` events |
| `set_hf_token` | `token` (string or null) | null. Used for gated downloads, never stored by the backend |
| `list_devices` | | `[{index, name, default}]` |
| `mic_test` | `on` | null; while on, `level` events flow |
| `key_test` | `on` | null; while on, hotkey presses emit `key_test` events and nothing is recorded (onboarding check) |
| `set_paused` | `paused` | null; the hotkey is ignored while paused |
| `history` | `query`, `before` (created_at of the last item), `limit` | `[Dictation]`, newest first, `empty` hidden |
| `last_dictation` | | Dictation or null (last `ok`) |
| `retranscribe` | `id` | Dictation, transcribed again with the active model. Also "Recover" for dismissed ones |
| `delete_dictation` | `id` | null |
| `clear_history` | | null |
| `stats` | | `{total_words, words_per_minute, streak_days, words_this_week, weeks: [{week_start, words}] × 8}` |
| `simulate_key` | `key` (`hotkey` or `esc`), `down` | null. Only with `--test-mode` |

## Events

| event | data | |
|---|---|---|
| `ready` | `{version}` | first line, backend is listening |
| `model_state` | `{state, id, message?}` | `none`, `loading`, `ready`, `error`. Dictation needs `ready` |
| `model_progress` | `{id, downloaded, total}` | bytes, every 0.5 s while downloading |
| `model_installed` | `{model}` | |
| `model_cancelled` | `{id}` | partial files removed |
| `model_error` | `{id, message}` | |
| `recording_started` | | hotkey pressed |
| `locked` | | double tap: recording continues until the next press |
| `level` | `{value}` | microphone level 0..1, ~20 Hz while recording or testing the mic |
| `partial` | `{text, tail}` | TinyASR only, while recording: the text so far, for the overlay. `text` holds the sentences already final, `tail` the open sentence, rewritten as more is heard. The pasted text comes with `transcribed` and can differ |
| `processing` | | recording stopped, transcribing |
| `transcribed` | `{dictation}` | done; `status` is `ok` (pasted) or `empty` (silence, nothing pasted) |
| `dismissed` | `{dictation}` | Esc: kept with its audio, nothing pasted |
| `discarded` | | isolated short tap: nothing recorded |
| `key_test` | `{down, actions}` | key test mode only: `down` is true/false for a press/release, null for a timeout or Esc; `actions` are the hotkey machine's (`start`, `lock`, `stop`, `discard`, `cancel`) |
| `error` | `{code, message}` | `no_model`, `no_audio`, `input_monitoring`, `transcription`, `no_accessibility` (text copied, not pasted) |

## Hotkey

- Hold: records while held, transcribes and pastes on release.
- Double tap (two presses shorter than `tap_max_ms`, at most `double_tap_window_ms` apart): locked
  mode, recording continues hands-free until the next press.
- Esc while recording: cancel, kept as `dismissed`.
- A single short tap is ignored (`discarded`).

## Test mode

`--test-mode` starts no keyboard listener, never touches the clipboard (paste is logged) and enables
`simulate_key`. `--audio-file` replaces the microphone with a 16 kHz file. `HUSH_HOME` moves all data
and logs to another folder.
