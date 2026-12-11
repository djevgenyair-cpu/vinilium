import sqlite3
from contextlib import contextmanager

from . import config

SCHEMA = """
CREATE TABLE IF NOT EXISTS albums (
    id          INTEGER PRIMARY KEY AUTOINCREMENT,
    title       TEXT NOT NULL,
    artist      TEXT NOT NULL DEFAULT '',
    year        INTEGER,
    cover_file  TEXT,
    created_at  TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now'))
);
CREATE TABLE IF NOT EXISTS tracks (
    id          INTEGER PRIMARY KEY AUTOINCREMENT,
    album_id    INTEGER NOT NULL REFERENCES albums(id) ON DELETE CASCADE,
    side        TEXT NOT NULL CHECK (side IN ('A', 'B')),
    position    INTEGER NOT NULL,
    title       TEXT NOT NULL,
    duration_ms INTEGER NOT NULL DEFAULT 0,
    file        TEXT NOT NULL,
    size_bytes  INTEGER NOT NULL DEFAULT 0
);
CREATE INDEX IF NOT EXISTS idx_tracks_album ON tracks(album_id, side, position);
CREATE INDEX IF NOT EXISTS idx_albums_created ON albums(created_at DESC);
"""


def init() -> None:
    config.DATA_DIR.mkdir(parents=True, exist_ok=True)
    config.MEDIA_DIR.mkdir(parents=True, exist_ok=True)
    with connect() as conn:
        conn.executescript(SCHEMA)
        _migrate(conn)


def _columns(conn, table: str) -> set[str]:
    return {r["name"] for r in conn.execute(f"PRAGMA table_info({table})")}


def _migrate(conn) -> None:
    """Adds columns introduced after the first release to existing databases."""
    if "enabled" not in _columns(conn, "albums"):
        conn.execute("ALTER TABLE albums ADD COLUMN enabled INTEGER NOT NULL DEFAULT 1")
    if "artist" not in _columns(conn, "tracks"):
        # NULL = not read yet; filled from the file tags on startup.
        conn.execute("ALTER TABLE tracks ADD COLUMN artist TEXT")


@contextmanager
def connect():
    conn = sqlite3.connect(config.DB_PATH)
    conn.row_factory = sqlite3.Row
    conn.execute("PRAGMA foreign_keys = ON")
    try:
        yield conn
        conn.commit()
    finally:
        conn.close()
