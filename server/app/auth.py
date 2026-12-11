"""Admin login: password hashing and signed session cookies."""

import base64
import hashlib
import hmac
import secrets
import time

from . import config

COOKIE = "vinilium_session"
SESSION_DAYS = 30
_ITERATIONS = 240_000


def hash_password(password: str, salt: str | None = None, iterations: int = _ITERATIONS) -> str:
    salt = salt or secrets.token_hex(16)
    digest = hashlib.pbkdf2_hmac("sha256", password.encode(), salt.encode(), iterations)
    return f"pbkdf2_sha256${iterations}${salt}${digest.hex()}"


def verify_password(password: str, stored: str) -> bool:
    try:
        algo, iterations, salt, _ = stored.split("$")
    except ValueError:
        return False
    if algo != "pbkdf2_sha256":
        return False
    return hmac.compare_digest(hash_password(password, salt, int(iterations)), stored)


def check_credentials(username: str, password: str) -> bool:
    if not config.admin_configured():
        return False
    user_ok = hmac.compare_digest(username.encode(), config.ADMIN_USER.encode())
    if config.ADMIN_PASSWORD_HASH:
        pass_ok = verify_password(password, config.ADMIN_PASSWORD_HASH)
    else:
        pass_ok = hmac.compare_digest(password.encode(), config.ADMIN_PASSWORD.encode())
    return user_ok and pass_ok


def _sign(payload: str) -> str:
    # The credentials are part of the key, so changing the login or password
    # signs everyone out.
    key = (config.SECRET_KEY + "|" + config.ADMIN_USER + "|" + config.ADMIN_PASSWORD_HASH + config.ADMIN_PASSWORD).encode()
    return hmac.new(key, payload.encode(), hashlib.sha256).hexdigest()


def make_session() -> str:
    expires = int(time.time()) + SESSION_DAYS * 86400
    payload = f"{config.ADMIN_USER}|{expires}"
    raw = f"{payload}|{_sign(payload)}"
    return base64.urlsafe_b64encode(raw.encode()).decode()


def session_valid(token: str | None) -> bool:
    if not token or not config.admin_configured():
        return False
    try:
        raw = base64.urlsafe_b64decode(token.encode()).decode()
        user, expires, sig = raw.rsplit("|", 2)
        payload = f"{user}|{expires}"
    except Exception:
        return False
    if not hmac.compare_digest(sig, _sign(payload)):
        return False
    return user == config.ADMIN_USER and int(expires) > time.time()


if __name__ == "__main__":
    # Used by install.sh:  python -m app.auth  (reads the password from stdin)
    import sys

    print(hash_password(sys.stdin.readline().rstrip("\n")))
