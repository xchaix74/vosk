#!/usr/bin/env bash
# Uji Vosk STT di port 9132
set -euo pipefail
PORT="${PORT:-9132}"
WAV="${1:-/opt/03-ai-heavy/audio/en/1.wav}"
URL="http://127.0.0.1:${PORT}"

echo "== Health =="
curl -sS "${URL}/health" | python3 -m json.tool

echo ""
echo "== Transkripsi: ${WAV} =="
if [ ! -f "${WAV}" ]; then
  echo "FAIL: WAV tiada: ${WAV}"
  exit 1
fi
curl -sS -X POST "${URL}/v1/audio/transcriptions" \
  -F "file=@${WAV}" \
  -F "model_name=vosk" \
  -F "language=en" | python3 -m json.tool
