import os
import secrets
from pathlib import Path

DATA_DIR = Path(os.environ.get("VINILIUM_DATA_DIR", "./data")).resolve()
MEDIA_DIR = DATA_DIR / "media"
DB_PATH = DATA_DIR / "vinilium.db"

# Admin login. The installer stores a password hash; a plain password also
# works (handy for Docker and local runs).
ADMIN_USER = os.environ.get("VINILIUM_ADMIN_USER", "admin")
ADMIN_PASSWORD_HASH = os.environ.get("VINILIUM_ADMIN_PASSWORD_HASH", "")
ADMIN_PASSWORD = os.environ.get("VINILIUM_ADMIN_PASSWORD", "")

# Signs login cookies. Without it, a random key is used and everyone has to
# log in again after a restart.
SECRET_KEY = os.environ.get("VINILIUM_SECRET_KEY") or secrets.token_hex(32)

# Set to 1 when the server is behind HTTPS, so the login cookie is HTTPS-only.
SECURE_COOKIES = os.environ.get("VINILIUM_SECURE_COOKIES", "0") == "1"

AUDIO_EXTENSIONS = {".mp3", ".flac", ".m4a", ".aac", ".ogg", ".opus", ".wav"}
IMAGE_EXTENSIONS = {".jpg", ".jpeg", ".png", ".webp"}


def admin_configured() -> bool:
    return bool(ADMIN_USER and (ADMIN_PASSWORD_HASH or ADMIN_PASSWORD))
