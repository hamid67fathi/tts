#!/bin/bash
# ============================================================
# Persian TTS — Full Deploy Script
# Run as root on Ubuntu 20.04+ / 22.04+
# Usage: bash deploy.sh
# ============================================================

set -e
RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; NC='\033[0m'
log()  { echo -e "${GREEN}[✓]${NC} $1"; }
warn() { echo -e "${YELLOW}[!]${NC} $1"; }
err()  { echo -e "${RED}[✗]${NC} $1"; exit 1; }

echo ""
echo "======================================"
echo "  Persian TTS Deploy — XTTS v2"
echo "======================================"
echo ""

# ── STEP 1: System audit
log "System audit..."
uname -a
free -h | grep Mem
df -h / | tail -1
GPU=$(nvidia-smi --query-gpu=name --format=csv,noheader 2>/dev/null | head -1 || echo "")
if [ -n "$GPU" ]; then
  log "GPU detected: $GPU"
  USE_GPU=true
else
  warn "No GPU detected — using CPU mode (slower synthesis)"
  USE_GPU=false
fi

# ── STEP 2: System deps
log "Installing system dependencies..."
apt-get update -qq
apt-get install -y -qq \
  python3 python3-pip python3-venv git curl wget \
  espeak-ng libsndfile1 ffmpeg nginx supervisor \
  build-essential libssl-dev libffi-dev python3-dev 2>&1 | tail -5

# ── STEP 3: Project dir & venv
log "Setting up project directory..."
mkdir -p /opt/persian-tts
cd /opt/persian-tts
python3 -m venv venv
source venv/bin/activate
pip install --upgrade pip --quiet

# ── STEP 4: Python deps
# NOTE: versions are pinned for compatibility with TTS 0.22.0:
#   - torch < 2.6 (2.6 flips torch.load weights_only=True and breaks XTTS checkpoint loading)
#   - transformers < 4.41 (newer releases removed BeamSearchScorer used by XTTS stream_generator)
log "Installing PyTorch (2.5.1 — pinned for TTS 0.22.0)..."
if [ "$USE_GPU" = true ]; then
  pip install "torch==2.5.1" "torchaudio==2.5.1" --index-url https://download.pytorch.org/whl/cu118 --quiet
else
  pip install "torch==2.5.1" "torchaudio==2.5.1" --index-url https://download.pytorch.org/whl/cpu --quiet
fi

log "Installing TTS and API dependencies..."
pip install "TTS==0.22.0" --quiet
pip install "transformers==4.40.2" --quiet
pip install fastapi uvicorn python-multipart aiofiles --quiet

# ── STEP 5: Download XTTS v2 model
log "Downloading XTTS v2 model (this may take 5-10 minutes)..."
python3 - <<'EOF'
from TTS.api import TTS
import os
os.environ["COQUI_TOS_AGREED"] = "1"
tts = TTS("tts_models/multilingual/multi-dataset/xtts_v2", gpu=False)
print("Model loaded OK")
EOF

# ── STEP 6: Quick TTS test
log "Running TTS smoke test..."
python3 - <<'EOF'
import os
os.environ["COQUI_TOS_AGREED"] = "1"
from TTS.api import TTS
tts = TTS("tts_models/multilingual/multi-dataset/xtts_v2", gpu=False)
tts.tts_to_file(
    text="سلام! سیستم تبدیل متن به گفتار آماده است.",
    language="fa",
    file_path="/opt/persian-tts/test_output.wav"
)
print("Test audio saved to /opt/persian-tts/test_output.wav")
EOF
ls -lh /opt/persian-tts/test_output.wav || err "TTS test failed!"

# ── STEP 7: Write FastAPI app
log "Writing FastAPI service..."
cat > /opt/persian-tts/app.py << 'PYEOF'
from fastapi import FastAPI, HTTPException
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import FileResponse
from pydantic import BaseModel
import os, hashlib, asyncio, logging
from pathlib import Path

logging.basicConfig(level=logging.INFO)
logger = logging.getLogger(__name__)
os.environ["COQUI_TOS_AGREED"] = "1"

app = FastAPI(title="Persian TTS API", version="1.0.0")
app.add_middleware(CORSMiddleware, allow_origins=["*"], allow_methods=["*"], allow_headers=["*"])

CACHE_DIR = Path("/opt/persian-tts/audio_cache")
CACHE_DIR.mkdir(exist_ok=True)
tts_engine = None

@app.on_event("startup")
async def load_model():
    global tts_engine
    logger.info("Loading XTTS v2...")
    from TTS.api import TTS
    tts_engine = TTS("tts_models/multilingual/multi-dataset/xtts_v2", gpu=False)
    logger.info("Model ready.")

class TTSRequest(BaseModel):
    text: str
    language: str = "fa"

@app.get("/health")
async def health():
    return {"status": "ok", "model": "xtts_v2"}

@app.post("/tts")
async def synthesize(req: TTSRequest):
    if not tts_engine:
        raise HTTPException(503, "Model not loaded")
    text = req.text.strip()
    if not text:
        raise HTTPException(400, "Empty text")
    if len(text) > 1000:
        raise HTTPException(400, "Text too long")
    key = hashlib.md5(f"{text}_{req.language}".encode()).hexdigest()
    path = CACHE_DIR / f"{key}.wav"
    if not path.exists():
        loop = asyncio.get_event_loop()
        await loop.run_in_executor(None, lambda: tts_engine.tts_to_file(
            text=text, language=req.language, file_path=str(path)
        ))
    return FileResponse(str(path), media_type="audio/wav")

@app.get("/")
async def root():
    return {"message": "Persian TTS API running"}
PYEOF

# ── STEP 8: Supervisor config
log "Configuring supervisor..."
mkdir -p /var/log/supervisor
cat > /etc/supervisor/conf.d/persian-tts.conf << 'SUPEOF'
[program:persian-tts]
command=/opt/persian-tts/venv/bin/uvicorn app:app --host 127.0.0.1 --port 8000 --workers 1
directory=/opt/persian-tts
user=root
autostart=true
autorestart=true
stopasgroup=true
killasgroup=true
stderr_logfile=/var/log/supervisor/persian-tts.log
stdout_logfile=/var/log/supervisor/persian-tts.log
environment=HOME="/root",USER="root",COQUI_TOS_AGREED="1"
startretries=3
startsecs=40
SUPEOF

# ── STEP 9: Nginx config
log "Configuring Nginx..."
cat > /etc/nginx/sites-available/persian-tts << 'NGEOF'
server {
    listen 80;
    server_name _;
    root /var/www/persian-tts;
    index index.html;

    location / {
        try_files $uri $uri/ /index.html;
    }

    location /api/ {
        proxy_pass http://127.0.0.1:8000/;
        proxy_http_version 1.1;
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_read_timeout 180s;
        proxy_connect_timeout 10s;
    }
}
NGEOF

ln -sf /etc/nginx/sites-available/persian-tts /etc/nginx/sites-enabled/persian-tts
rm -f /etc/nginx/sites-enabled/default
nginx -t || err "Nginx config invalid!"

# ── STEP 10: Web UI
log "Deploying web UI..."
mkdir -p /var/www/persian-tts
# (Cursor will copy web/index.html here)

# ── STEP 11: Start services
log "Starting services..."
systemctl enable supervisor
systemctl restart supervisor
sleep 3
supervisorctl reread
supervisorctl update
supervisorctl start persian-tts || warn "Supervisor start queued (model loading takes ~40s)"

systemctl restart nginx
systemctl enable nginx

# ── STEP 12: Final check
log "Waiting for service startup (45 seconds)..."
sleep 45

HTTP_CODE=$(curl -s -o /dev/null -w "%{http_code}" http://localhost:8000/health 2>/dev/null || echo "000")
if [ "$HTTP_CODE" = "200" ]; then
  log "API is UP — http://localhost:8000/health ✓"
else
  warn "API not responding yet. Check: journalctl -f & supervisorctl status persian-tts"
  warn "Logs: tail -f /var/log/supervisor/persian-tts.log"
fi

NGINX_CODE=$(curl -s -o /dev/null -w "%{http_code}" http://localhost/ 2>/dev/null || echo "000")
if [ "$NGINX_CODE" = "200" ]; then
  log "Web UI is UP — http://$(curl -s ifconfig.me 2>/dev/null || echo 'YOUR_SERVER_IP')/"
fi

echo ""
echo "======================================"
echo "  Deploy Complete!"
echo "======================================"
echo ""
echo "  Web UI:  http://YOUR_SERVER_IP/"
echo "  API:     http://YOUR_SERVER_IP/api/health"
echo "  Logs:    tail -f /var/log/supervisor/persian-tts.log"
echo ""
