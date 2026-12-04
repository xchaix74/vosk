# Vosk STT

Vosk speech-to-text service. OpenAI-compatible endpoint.

## Variants

| Variant | Image | Notes |
|---|---|---|
| `std` | `vosk:std` | Python 3.12-slim, model mounted at runtime |
| `fat` | `vosk:fat` | (coming) Model bundled in image |
| `slim` | `vosk:slim` | (coming) |
| `slimplus` | `vosk:slimplus` | (coming) |

## Quick start (std)

```bash
# 1. Download model (40MB)
mkdir -p models
cd models
curl -fsSLO https://alphacephei.com/vosk/models/vosk-model-small-en-us-0.15.zip
unzip vosk-model-small-en-us-0.15.zip
rm vosk-model-small-en-us-0.15.zip
cd ..

# 2. Build & run
cd std
./scripts/dev.sh install

# 3. Test
curl -sS -X POST http://127.0.0.1:9132/v1/audio/transcriptions \
  -F "file=@/path/to/audio.wav" \
  -F "model_name=vosk" \
  -F "language=en"
```

## Endpoints

### `GET /health`

```json
{"status":"ok","model":"/models/vosk-model-small-en-us-0.15","port":9132}
```

### `POST /v1/audio/transcriptions`

Multipart form:
- `file` — WAV PCM16 mono 16kHz
- `model_name` — string (default `vosk`)
- `language` — string (default `en`)

Response:
```json
{"text":"...","model":"vosk","language":"en"}
```

## Model

- `vosk-model-small-en-us-0.15` (40MB, WER ~9.85%, Apache 2.0)
- Source: https://alphacephei.com/vosk/models/
- License: Apache 2.0

## License

Apache License 2.0. See LICENSE.

Vosk: Apache 2.0 (https://github.com/alphacep/vosk-api).

## Acknowledgements

- Vosk by Alpha Cephei Inc. (https://alphacephei.com/vosk/)
- vosk-api (https://github.com/alphacep/vosk-api)
