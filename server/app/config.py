import os
from pathlib import Path

DATA_DIR = Path(os.environ.get("VINILIUM_DATA_DIR", "./data")).resolve()
MEDIA_DIR = DATA_DIR / "media"
DB_PATH = DATA_DIR / "vinilium.db"

# Password for the admin page and upload API (HTTP Basic, any username).
ADMIN_PASSWORD = os.environ.get("VINILIUM_ADMIN_PASSWORD", "")

AUDIO_EXTENSIONS = {".mp3", ".flac", ".m4a", ".aac", ".ogg", ".opus", ".wav"}
IMAGE_EXTENSIONS = {".jpg", ".jpeg", ".png", ".webp"}
