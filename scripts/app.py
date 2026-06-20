"""
Persian TTS API — XTTS v2 Backend
FastAPI service exposing /tts endpoint
"""

from fastapi import FastAPI, HTTPException
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import FileResponse, JSONResponse
from pydantic import BaseModel
import os
import hashlib
import asyncio
import logging
from pathlib import Path

logging.basicConfig(level=logging.INFO)
logger = logging.getLogger(__name__)

app = FastAPI(title="Persian TTS API", version="1.0.0")

app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_methods=["*"],
    allow_headers=["*"],
)

# Cache directory
CACHE_DIR = Path("/opt/persian-tts/audio_cache")
CACHE_DIR.mkdir(exist_ok=True)

# TTS instance — loaded once at startup
tts_engine = None

@app.on_event("startup")
async def load_model():
    global tts_engine
    logger.info("Loading XTTS v2 model...")
    try:
        from TTS.api import TTS
        tts_engine = TTS("tts_models/multilingual/multi-dataset/xtts_v2", gpu=False)
        logger.info("Model loaded successfully.")
    except Exception as e:
        logger.error(f"Failed to load model: {e}")
        raise


class TTSRequest(BaseModel):
    text: str
    language: str = "fa"
    speed: float = 1.0


@app.get("/health")
async def health():
    return {"status": "ok", "model": "xtts_v2", "language": "fa"}


@app.post("/tts")
async def synthesize(request: TTSRequest):
    if not tts_engine:
        raise HTTPException(status_code=503, detail="Model not loaded")

    text = request.text.strip()
    if not text:
        raise HTTPException(status_code=400, detail="Text is empty")
    if len(text) > 1000:
        raise HTTPException(status_code=400, detail="Text too long (max 1000 chars)")

    # Cache key
    cache_key = hashlib.md5(f"{text}_{request.language}_{request.speed}".encode()).hexdigest()
    cache_path = CACHE_DIR / f"{cache_key}.wav"

    if not cache_path.exists():
        try:
            loop = asyncio.get_event_loop()
            await loop.run_in_executor(
                None,
                lambda: tts_engine.tts_to_file(
                    text=text,
                    language=request.language,
                    file_path=str(cache_path),
                    speaker_wav=None,
                )
            )
        except Exception as e:
            logger.error(f"TTS error: {e}")
            raise HTTPException(status_code=500, detail=f"TTS failed: {str(e)}")

    return FileResponse(
        str(cache_path),
        media_type="audio/wav",
        headers={"Content-Disposition": "inline; filename=speech.wav"}
    )


@app.get("/")
async def root():
    return {"message": "Persian TTS API is running", "docs": "/docs"}
