#!/usr/bin/env python3
"""
Vosk STT service — OpenAI-compatible.
Endpoints:
  GET  /health
  GET  /v1/models
  GET  /v1/models/{model_id}
  POST /v1/audio/transcriptions   (json|text|srt|vtt|verbose_json)
"""
import io
import os
import json
import time
import logging
import wave
from contextlib import asynccontextmanager

import numpy as np
from fastapi import FastAPI, File, UploadFile, Form, HTTPException, Request
from fastapi.responses import JSONResponse, PlainTextResponse, Response
from vosk import Model, KaldiRecognizer, SetLogLevel

logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(message)s")
log = logging.getLogger("vosk-stt")

MODEL_PATH = os.environ.get("VOSK_MODEL_PATH", "/models/vosk-model-small-en-us-0.15")
MODEL_ID = os.environ.get("VOSK_MODEL_ID", os.path.basename(MODEL_PATH.rstrip("/")))
PORT = int(os.environ.get("PORT", "9132"))
SAMPLE_RATE = 16000
CREATED_TS = int(time.time())

model: Model | None = None


@asynccontextmanager
async def lifespan(app: FastAPI):
    global model
    SetLogLevel(-1)
    if not os.path.isdir(MODEL_PATH):
        raise RuntimeError(f"Model Vosk tidak dijumpai di {MODEL_PATH}")
    log.info("Memuatkan model Vosk dari %s", MODEL_PATH)
    model = Model(MODEL_PATH)
    log.info("Model Vosk sedia. id=%s port=%d", MODEL_ID, PORT)
    yield
    model = None


app = FastAPI(title="Vosk STT (OpenAI-compatible)", lifespan=lifespan)


def _model_obj(mid: str) -> dict:
    return {
        "id": mid,
        "object": "model",
        "created": CREATED_TS,
        "owned_by": "alphacephei",
    }


def _wav_bytes_to_pcm16(wav_bytes: bytes) -> bytes:
    with wave.open(io.BytesIO(wav_bytes), "rb") as wf:
        n_channels = wf.getnchannels()
        sampwidth = wf.getsampwidth()
        framerate = wf.getframerate()
        frames = wf.readframes(wf.getnframes())

    if sampwidth != 2:
        raise HTTPException(400, f"Hanya WAV PCM16 disokong (sampwidth={sampwidth})")

    audio = np.frombuffer(frames, dtype=np.int16)
    if n_channels > 1:
        audio = audio.reshape(-1, n_channels).mean(axis=1).astype(np.int16)

    if framerate != SAMPLE_RATE:
        audio_f = audio.astype(np.float32) / 32768.0
        duration = len(audio_f) / framerate
        n_out = int(duration * SAMPLE_RATE)
        idx = np.linspace(0, len(audio_f) - 1, n_out)
        audio_f = np.interp(idx, np.arange(len(audio_f)), audio_f)
        audio = (audio_f * 32767.0).astype(np.int16)

    return audio.tobytes()


def _fmt_timestamp_srt(seconds: float) -> str:
    if seconds < 0:
        seconds = 0.0
    ms = int(round(seconds * 1000.0))
    h = ms // 3600000
    m = (ms % 3600000) // 60000
    s = (ms % 60000) // 1000
    msec = ms % 1000
    return f"{h:02d}:{m:02d}:{s:02d},{msec:03d}"


def _fmt_timestamp_vtt(seconds: float) -> str:
    if seconds < 0:
        seconds = 0.0
    ms = int(round(seconds * 1000.0))
    h = ms // 3600000
    m = (ms % 3600000) // 60000
    s = (ms % 60000) // 1000
    msec = ms % 1000
    return f"{h:02d}:{m:02d}:{s:02d}.{msec:03d}"


def _build_segments(words: list[dict], max_gap: float = 0.6) -> list[dict]:
    if not words:
        return []
    segments = []
    cur = [words[0]]
    for w in words[1:]:
        gap = w["start"] - cur[-1]["end"]
        if gap > max_gap:
            segments.append(cur)
            cur = [w]
        else:
            cur.append(w)
    segments.append(cur)
    out = []
    for seg in segments:
        out.append({
            "start": seg[0]["start"],
            "end": seg[-1]["end"],
            "text": " ".join(x["word"] for x in seg),
            "words": seg,
        })
    return out


def _to_srt(segments: list[dict]) -> str:
    lines = []
    for i, seg in enumerate(segments, start=1):
        lines.append(str(i))
        lines.append(f"{_fmt_timestamp_srt(seg['start'])} --> {_fmt_timestamp_srt(seg['end'])}")
        lines.append(seg["text"])
        lines.append("")
    return "\n".join(lines)


def _to_vtt(segments: list[dict]) -> str:
    lines = ["WEBVTT", ""]
    for i, seg in enumerate(segments, start=1):
        lines.append(str(i))
        lines.append(f"{_fmt_timestamp_vtt(seg['start'])} --> {_fmt_timestamp_vtt(seg['end'])}")
        lines.append(seg["text"])
        lines.append("")
    return "\n".join(lines)


@app.get("/health")
async def health():
    return {
        "status": "ok",
        "model": MODEL_ID,
        "model_path": MODEL_PATH,
        "port": PORT,
    }


@app.get("/v1/models")
async def list_models():
    return {"object": "list", "data": [_model_obj(MODEL_ID)]}


@app.get("/v1/models/{model_id}")
async def get_model(model_id: str):
    if model_id != MODEL_ID:
        raise HTTPException(404, f"Model '{model_id}' not found")
    return _model_obj(model_id)


@app.post("/v1/audio/transcriptions")
async def transcriptions(
    request: Request,
    file: UploadFile = File(...),
    model_name: str = Form("vosk"),
    language: str = Form("en"),
    response_format: str = Form("json"),
    temperature: float = Form(0.0),
    prompt: str = Form(""),
):
    if model is None:
        raise HTTPException(503, "Model belum sedia")

    rf = (response_format or "json").lower()
    if rf not in ("json", "text", "srt", "vtt", "verbose_json"):
        raise HTTPException(400, f"response_format '{response_format}' tidak disokong")

    raw = await file.read()
    if not raw:
        raise HTTPException(400, "Fail kosong")

    try:
        pcm = _wav_bytes_to_pcm16(raw)
    except HTTPException:
        raise
    except Exception as e:
        raise HTTPException(400, f"Gagal baca WAV: {e}")

    rec = KaldiRecognizer(model, SAMPLE_RATE)
    rec.SetWords(True)
    rec.AcceptWaveform(pcm)
    result = json.loads(rec.FinalResult())
    text = (result.get("text") or "").strip()
    words = result.get("result") or []

    log.info("Transkripsi: rf=%s model=%s lang=%s text=%r", rf, model_name, language, text[:120])

    if rf == "text":
        return PlainTextResponse(text)

    if rf == "srt":
        segments = _build_segments(words)
        return Response(_to_srt(segments), media_type="application/x-subrip")

    if rf == "vtt":
        segments = _build_segments(words)
        return Response(_to_vtt(segments), media_type="text/vtt")

    if rf == "verbose_json":
        segments = _build_segments(words)
        duration = (words[-1]["end"] if words else 0.0)
        return JSONResponse({
            "task": "transcribe",
            "language": language,
            "duration": duration,
            "text": text,
            "segments": segments,
            "words": words,
        })

    return JSONResponse({"text": text})


if __name__ == "__main__":
    import uvicorn
    uvicorn.run("server:app", host="0.0.0.0", port=PORT, log_level="info")
