# Vosk STT

[FastAPI-based] OpenAI-compatible speech-to-text service using Vosk.

## Features

- OpenAI-compatible endpoints:
  - `GET /health`
  - `GET /v1/models`
  - `GET /v1/models/{model_id}`
  - `POST /v1/audio/transcriptions`
- `response_format`: `json`, `text`, `srt`, `vtt`, `verbose_json`
- Lightweight (40MB model, CPU-only)
- Multi-stage Docker build (python:3.12-slim)

## Variants

| Variant | Image | Notes |
|---|---|---|
| `std` | `xchaix74/vosk:std` | Python 3.12-slim, model mounted at runtime |
| `fat` | `vosk:fat` | (coming) Model bundled in image |
| `slim` | `vosk:slim` | (coming) |
| `slimplus` | `vosk:slimplus` | (coming) |

## Quick start (std)

~~~bash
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
~~~

## Endpoints

### `GET /health`

~~~json
{"status":"ok","model":"vosk-model-small-en-us-0.15","model_path":"/models/vosk-model-small-en-us-0.15","port":9132}
~~~

### `GET /v1/models`

~~~json
{"object":"list","data":[{"id":"vosk-model-small-en-us-0.15","object":"model","created":1796384972,"owned_by":"alphacephei"}]}
~~~

### `POST /v1/audio/transcriptions`

Multipart form:
- `file` — WAV PCM16 mono 16kHz
- `model_name` — string (default `vosk`)
- `language` — string (default `en`)
- `response_format` — `json` (default), `text`, `srt`, `vtt`, `verbose_json`

Response (`json`):
~~~json
{"text":"..."}
~~~

## Model

### vosk-model-small-en-us-0.15

| Property | Value |
|---|---|
| Size | 40 MB |
| Word Error Rate (WER) | 9.85% (librispeech test-clean), 10.38% (tedlium) |
| Type | Lightweight wideband model for Android and Raspberry Pi |
| License | Apache 2.0 |
| Source | https://alphacephei.com/vosk/models/ |

### Languages supported by Vosk

Each Vosk model recognises **one language only**. It cannot do multi-language recognition in a single model.

Available languages (small models, ~40-100 MB each):

- **Europe**: English (US, UK, India), German, French, Spanish, Italian, Portuguese, Dutch, Russian, Ukrainian, Polish, Czech, Swedish, Greek, Catalan
- **Asia**: Chinese (Mandarin), Japanese, Korean, Vietnamese, Hindi, Telugu, Kazakh, Uzbek, Kyrgyz, Tajik, Persian
- **Others**: Arabic (incl. Tunisian), Turkish, Esperanto, Georgian, Gujarati

For a full list, see the official catalogue: https://alphacephei.com/vosk/models

## License

Apache License 2.0. See `LICENSE`.

Vosk: Apache 2.0 (https://github.com/alphacep/vosk-api).

**Note**: While the Vosk-API code is Apache 2.0, **model licenses vary**. Some models (e.g. Czech, Swedish) use MIT. For commercial use, check the license of the specific model.

## Maintenance status

- **Vosk Python package** (`vosk==0.3.45`) has had no new release since December 2022. Snyk classifies it as "Inactive".
- The project still works well for CPU inference, but be aware of this risk for long-term production use.

## Acknowledgements

- Vosk by Alpha Cephei Inc. (https://alphacephei.com/vosk/)
- vosk-api (https://github.com/alphacep/vosk-api)
