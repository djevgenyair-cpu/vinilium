import asyncio
import mimetypes
import shutil
import uuid
from contextlib import asynccontextmanager
from pathlib import Path
from typing import Annotated

from fastapi import Depends, FastAPI, File, Form, HTTPException, Request, UploadFile
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import FileResponse, HTMLResponse, RedirectResponse
from fastapi.security import HTTPBasic, HTTPBasicCredentials
from pydantic import BaseModel

from . import auth, config, db
from .metadata import extract_cover, natural_key, read_track_info
from .sides import split_sides


@asynccontextmanager
async def lifespan(_app):
    db.init()
    _fill_track_artists()
    yield


def _fill_track_artists() -> None:
    """Reads the artist of tracks uploaded before track artists were stored."""
    with db.connect() as conn:
        rows = conn.execute(
            "SELECT t.id, t.file, a.artist AS album_artist FROM tracks t JOIN albums a ON a.id = t.album_id"
            " WHERE t.artist IS NULL"
        ).fetchall()
        for r in rows:
            path = config.MEDIA_DIR / r["file"]
            artist = read_track_info(path, "").track_artist if path.is_file() else ""
            conn.execute("UPDATE tracks SET artist = ? WHERE id = ?", (artist or r["album_artist"] or "", r["id"]))


app = FastAPI(title="VINILIUM server", version="0.1.0", lifespan=lifespan)
app.add_middleware(CORSMiddleware, allow_origins=["*"], allow_methods=["GET"], allow_headers=["*"])

STATIC_DIR = Path(__file__).parent / "static"
_basic = HTTPBasic(realm="VINILIUM admin", auto_error=False)
CHUNK = 1024 * 1024


# --------------------------------------------------------------------------- auth

def is_admin(request: Request, creds: HTTPBasicCredentials | None) -> bool:
    if auth.session_valid(request.cookies.get(auth.COOKIE)):
        return True
    # HTTP Basic still works for scripts and curl.
    return creds is not None and auth.check_credentials(creds.username, creds.password)


def require_admin(request: Request, creds: Annotated[HTTPBasicCredentials | None, Depends(_basic)]) -> None:
    if not config.admin_configured():
        raise HTTPException(503, "Admin login is not configured (VINILIUM_ADMIN_USER / VINILIUM_ADMIN_PASSWORD)")
    if not is_admin(request, creds):
        raise HTTPException(401, "Login required")


Admin = Annotated[None, Depends(require_admin)]


# --------------------------------------------------------------------------- serialization

def _album_summary(row, track_count: int, duration_ms: int) -> dict:
    return {
        "id": row["id"],
        "title": row["title"],
        "artist": row["artist"],
        "year": row["year"],
        "created_at": row["created_at"],
        "enabled": bool(row["enabled"]),
        "cover_url": f"/api/albums/{row['id']}/cover" if row["cover_file"] else None,
        "track_count": track_count,
        "duration_ms": duration_ms,
    }


def _album_detail(conn, album_id: int, public: bool = False) -> dict:
    row = conn.execute("SELECT * FROM albums WHERE id = ?", (album_id,)).fetchone()
    if row is None or (public and not row["enabled"]):
        raise HTTPException(404, "Album not found")
    tracks = conn.execute(
        "SELECT * FROM tracks WHERE album_id = ? ORDER BY side, position", (album_id,)
    ).fetchall()
    sides = {}
    for side in ("A", "B"):
        items = [
            {
                "id": t["id"],
                "position": t["position"],
                "title": t["title"],
                "artist": t["artist"] or row["artist"],
                "duration_ms": t["duration_ms"],
                "size_bytes": t["size_bytes"],
                "ext": Path(t["file"]).suffix.lstrip("."),
                "audio_url": f"/api/tracks/{t['id']}/audio",
            }
            for t in tracks
            if t["side"] == side
        ]
        sides[side] = {"duration_ms": sum(t["duration_ms"] for t in items), "tracks": items}
    total = sum(s["duration_ms"] for s in sides.values())
    data = _album_summary(row, len(tracks), total)
    data["sides"] = sides
    return data


# --------------------------------------------------------------------------- public API

@app.get("/api/health")
def health():
    return {"ok": True}


def _list_albums(limit: int, offset: int, include_disabled: bool) -> dict:
    limit = max(1, min(limit, 500))
    where = "" if include_disabled else "WHERE a.enabled = 1"
    with db.connect() as conn:
        rows = conn.execute(
            f"""
            SELECT a.*, COUNT(t.id) AS track_count, COALESCE(SUM(t.duration_ms), 0) AS duration_ms
            FROM albums a LEFT JOIN tracks t ON t.album_id = a.id
            {where}
            GROUP BY a.id ORDER BY a.created_at DESC, a.id DESC LIMIT ? OFFSET ?
            """,
            (limit, max(0, offset)),
        ).fetchall()
        total = conn.execute(f"SELECT COUNT(*) FROM albums a {where}").fetchone()[0]
    return {
        "total": total,
        "albums": [_album_summary(r, r["track_count"], r["duration_ms"]) for r in rows],
    }


@app.get("/api/albums")
def list_albums(limit: int = 50, offset: int = 0):
    """Records shown in the app: newest first, disabled ones left out."""
    return _list_albums(limit, offset, include_disabled=False)


@app.get("/api/albums/{album_id}")
def get_album(album_id: int):
    with db.connect() as conn:
        return _album_detail(conn, album_id, public=True)


@app.get("/api/albums/{album_id}/cover")
def get_cover(album_id: int):
    with db.connect() as conn:
        row = conn.execute("SELECT cover_file FROM albums WHERE id = ?", (album_id,)).fetchone()
    if row is None or not row["cover_file"]:
        raise HTTPException(404, "No cover")
    path = config.MEDIA_DIR / row["cover_file"]
    if not path.is_file():
        raise HTTPException(404, "No cover")
    return FileResponse(path, headers={"Cache-Control": "public, max-age=86400"})


@app.get("/api/tracks/{track_id}/audio")
def get_audio(track_id: int):
    """Streams the audio file. Supports HTTP Range so the player can seek."""
    with db.connect() as conn:
        row = conn.execute(
            "SELECT t.file FROM tracks t JOIN albums a ON a.id = t.album_id WHERE t.id = ? AND a.enabled = 1",
            (track_id,),
        ).fetchone()
    if row is None:
        raise HTTPException(404, "Track not found")
    path = config.MEDIA_DIR / row["file"]
    if not path.is_file():
        raise HTTPException(404, "File missing")
    media_type = mimetypes.guess_type(path.name)[0] or "application/octet-stream"
    return FileResponse(path, media_type=media_type)


# --------------------------------------------------------------------------- admin

@app.get("/", include_in_schema=False)
@app.get("/admin", include_in_schema=False)
def admin_page(request: Request, creds: Annotated[HTTPBasicCredentials | None, Depends(_basic)]):
    if not is_admin(request, creds):
        return RedirectResponse("/login", status_code=303)
    return HTMLResponse((STATIC_DIR / "admin.html").read_text(encoding="utf-8"))


def _login_page(error: str = "", username: str = "") -> HTMLResponse:
    html = (STATIC_DIR / "login.html").read_text(encoding="utf-8")
    error_html = f'<p class="error">{_escape(error)}</p>' if error else ""
    html = html.replace("{{error}}", error_html).replace("{{username}}", _escape(username))
    return HTMLResponse(html, status_code=401 if error else 200)


def _escape(text: str) -> str:
    return (
        text.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;").replace('"', "&quot;").replace("'", "&#39;")
    )


@app.get("/login", include_in_schema=False)
def login_form(request: Request):
    if auth.session_valid(request.cookies.get(auth.COOKIE)):
        return RedirectResponse("/admin", status_code=303)
    if not config.admin_configured():
        return _login_page("Логин и пароль администратора не заданы на сервере.")
    return _login_page()


@app.post("/login", include_in_schema=False)
async def login(username: Annotated[str, Form()] = "", password: Annotated[str, Form()] = ""):
    if not auth.check_credentials(username, password):
        await asyncio.sleep(1)  # slows down password guessing
        return _login_page("Неверный логин или пароль", username)
    response = RedirectResponse("/admin", status_code=303)
    response.set_cookie(
        auth.COOKIE,
        auth.make_session(),
        max_age=auth.SESSION_DAYS * 86400,
        httponly=True,
        samesite="strict",
        secure=config.SECURE_COOKIES,
    )
    return response


@app.post("/logout", include_in_schema=False)
def logout():
    response = RedirectResponse("/login", status_code=303)
    response.delete_cookie(auth.COOKIE)
    return response


async def _save_upload(upload: UploadFile, dest: Path) -> int:
    size = 0
    with dest.open("wb") as out:
        while chunk := await upload.read(CHUNK):
            out.write(chunk)
            size += len(chunk)
    return size


async def _save_tracks(album_dir: Path, uploads: list[UploadFile]) -> list[tuple]:
    """Save audio uploads under unique names; return them in album order."""
    saved = []
    for upload in uploads:
        ext = Path(upload.filename).suffix.lower()
        dest = album_dir / f"{uuid.uuid4().hex[:12]}{ext}"
        size = await _save_upload(upload, dest)
        info = read_track_info(dest, fallback_title=Path(upload.filename).stem)
        saved.append((upload.filename, dest, size, info))
    # Order: disc + track number from tags when every file has one, else file name.
    if all(s[3].track_no for s in saved):
        saved.sort(key=lambda s: (s[3].disc_no or 1, s[3].track_no, natural_key(s[0])))
    else:
        saved.sort(key=lambda s: natural_key(s[0]))
    return saved


def _audio_only(files: list[UploadFile]) -> list[UploadFile]:
    audio = [f for f in files if Path(f.filename or "").suffix.lower() in config.AUDIO_EXTENSIONS]
    if not audio:
        raise HTTPException(400, "No audio files (mp3, flac, m4a, aac, ogg, opus, wav)")
    return audio


@app.post("/api/admin/albums", status_code=201)
async def create_album(
    _: Admin,
    files: Annotated[list[UploadFile], File(description="Audio files of the album")],
    cover: Annotated[UploadFile | None, File()] = None,
    title: Annotated[str, Form()] = "",
    artist: Annotated[str, Form()] = "",
    year: Annotated[str, Form()] = "",
):
    audio = _audio_only(files)
    images = [f for f in files if Path(f.filename or "").suffix.lower() in config.IMAGE_EXTENSIONS]
    if cover is not None and not cover.filename:
        cover = None
    if cover is None and images:
        # A cover.jpg / folder.jpg dropped together with the tracks.
        preferred = [i for i in images if Path(i.filename).stem.lower() in {"cover", "folder", "front"}]
        cover = (preferred or images)[0]

    with db.connect() as conn:
        album_id = conn.execute("INSERT INTO albums (title) VALUES ('')").lastrowid
    album_dir = config.MEDIA_DIR / str(album_id)
    album_dir.mkdir(parents=True, exist_ok=True)

    try:
        saved = await _save_tracks(album_dir, audio)

        first = saved[0][3]
        album_title = title.strip() or first.album or Path(album_dir).name
        album_artist = artist.strip() or first.artist
        album_year = int(year) if year.strip().isdigit() else first.year

        cover_file = None
        if cover is not None:
            ext = Path(cover.filename).suffix.lower()
            if ext not in config.IMAGE_EXTENSIONS:
                raise HTTPException(400, "Cover must be jpg, png or webp")
            await _save_upload(cover, album_dir / f"cover{ext}")
            cover_file = f"{album_id}/cover{ext}"
        else:
            for _, path, _, _ in saved:
                embedded = extract_cover(path)
                if embedded:
                    data, ext = embedded
                    (album_dir / f"cover{ext}").write_bytes(data)
                    cover_file = f"{album_id}/cover{ext}"
                    break

        side_a, side_b = split_sides(saved)
        rows = []
        for side, items in (("A", side_a), ("B", side_b)):
            for pos, (_, path, size, info) in enumerate(items, start=1):
                rows.append(
                    (album_id, side, pos, info.title, info.track_artist, info.duration_ms, f"{album_id}/{path.name}", size)
                )

        with db.connect() as conn:
            conn.execute(
                "UPDATE albums SET title = ?, artist = ?, year = ?, cover_file = ? WHERE id = ?",
                (album_title, album_artist, album_year, cover_file, album_id),
            )
            conn.executemany(
                "INSERT INTO tracks (album_id, side, position, title, artist, duration_ms, file, size_bytes)"
                " VALUES (?, ?, ?, ?, ?, ?, ?, ?)",
                rows,
            )
            return _album_detail(conn, album_id)
    except Exception:
        with db.connect() as conn:
            conn.execute("DELETE FROM albums WHERE id = ?", (album_id,))
        shutil.rmtree(album_dir, ignore_errors=True)
        raise


@app.post("/api/admin/albums/{album_id}/tracks")
async def add_tracks(
    album_id: int,
    _: Admin,
    files: Annotated[list[UploadFile], File(description="Audio files to add to the album")],
):
    """Add tracks to the end of an album, then split it into sides again."""
    audio = _audio_only(files)
    with db.connect() as conn:
        if conn.execute("SELECT 1 FROM albums WHERE id = ?", (album_id,)).fetchone() is None:
            raise HTTPException(404, "Album not found")
        existing = [r["id"] for r in conn.execute(
            "SELECT id FROM tracks WHERE album_id = ? ORDER BY side, position", (album_id,)
        )]
    album_dir = config.MEDIA_DIR / str(album_id)
    album_dir.mkdir(parents=True, exist_ok=True)
    saved = await _save_tracks(album_dir, audio)
    try:
        with db.connect() as conn:
            new_ids = [
                conn.execute(
                    "INSERT INTO tracks (album_id, side, position, title, artist, duration_ms, file, size_bytes)"
                    " VALUES (?, 'B', 0, ?, ?, ?, ?, ?)",
                    (album_id, info.title, info.track_artist, info.duration_ms, f"{album_id}/{path.name}", size),
                ).lastrowid
                for _, path, size, info in saved
            ]
            side_a, side_b = split_sides(existing + new_ids)
            for side, ids in (("A", side_a), ("B", side_b)):
                for pos, track_id in enumerate(ids, start=1):
                    conn.execute("UPDATE tracks SET side = ?, position = ? WHERE id = ?", (side, pos, track_id))
            return _album_detail(conn, album_id)
    except Exception:
        for _, path, _, _ in saved:
            path.unlink(missing_ok=True)
        raise


@app.get("/api/admin/albums")
def admin_list_albums(_: Admin, limit: int = 500, offset: int = 0):
    """All records, including disabled ones."""
    return _list_albums(limit, offset, include_disabled=True)


@app.get("/api/admin/albums/{album_id}")
def admin_get_album(album_id: int, _: Admin):
    with db.connect() as conn:
        return _album_detail(conn, album_id)


class AlbumUpdate(BaseModel):
    title: str | None = None
    artist: str | None = None
    year: int | None = None
    # False hides the record from the app without deleting it.
    enabled: bool | None = None
    # Optional new layout: track ids in play order for each side.
    side_a: list[int] | None = None
    side_b: list[int] | None = None


@app.patch("/api/admin/albums/{album_id}")
def update_album(album_id: int, body: AlbumUpdate, _: Admin):
    with db.connect() as conn:
        if conn.execute("SELECT 1 FROM albums WHERE id = ?", (album_id,)).fetchone() is None:
            raise HTTPException(404, "Album not found")
        if body.title is not None and not body.title.strip():
            raise HTTPException(400, "Title cannot be empty")
        for field in ("title", "artist"):
            value = getattr(body, field)
            if value is not None:
                conn.execute(f"UPDATE albums SET {field} = ? WHERE id = ?", (value.strip(), album_id))
        if "year" in body.model_fields_set:
            conn.execute("UPDATE albums SET year = ? WHERE id = ?", (body.year, album_id))
        if body.enabled is not None:
            conn.execute("UPDATE albums SET enabled = ? WHERE id = ?", (int(body.enabled), album_id))
        if body.side_a is not None or body.side_b is not None:
            existing = {r[0] for r in conn.execute("SELECT id FROM tracks WHERE album_id = ?", (album_id,))}
            a, b = body.side_a or [], body.side_b or []
            if sorted(a + b) != sorted(existing):
                raise HTTPException(400, "side_a + side_b must list every track of the album exactly once")
            for side, ids in (("A", a), ("B", b)):
                for pos, track_id in enumerate(ids, start=1):
                    conn.execute("UPDATE tracks SET side = ?, position = ? WHERE id = ?", (side, pos, track_id))
        return _album_detail(conn, album_id)


class TrackUpdate(BaseModel):
    title: str | None = None
    artist: str | None = None


@app.patch("/api/admin/tracks/{track_id}")
def update_track(track_id: int, body: TrackUpdate, _: Admin):
    with db.connect() as conn:
        row = conn.execute("SELECT album_id FROM tracks WHERE id = ?", (track_id,)).fetchone()
        if row is None:
            raise HTTPException(404, "Track not found")
        if body.title is not None:
            if not body.title.strip():
                raise HTTPException(400, "Title cannot be empty")
            conn.execute("UPDATE tracks SET title = ? WHERE id = ?", (body.title.strip(), track_id))
        if body.artist is not None:
            conn.execute("UPDATE tracks SET artist = ? WHERE id = ?", (body.artist.strip(), track_id))
        return _album_detail(conn, row["album_id"])


@app.put("/api/admin/albums/{album_id}/cover")
async def replace_cover(album_id: int, cover: Annotated[UploadFile, File()], _: Admin):
    ext = Path(cover.filename or "").suffix.lower()
    if ext not in config.IMAGE_EXTENSIONS:
        raise HTTPException(400, "Cover must be jpg, png or webp")
    with db.connect() as conn:
        row = conn.execute("SELECT cover_file FROM albums WHERE id = ?", (album_id,)).fetchone()
        if row is None:
            raise HTTPException(404, "Album not found")
        if row["cover_file"]:
            (config.MEDIA_DIR / row["cover_file"]).unlink(missing_ok=True)
        album_dir = config.MEDIA_DIR / str(album_id)
        album_dir.mkdir(parents=True, exist_ok=True)
        await _save_upload(cover, album_dir / f"cover{ext}")
        conn.execute("UPDATE albums SET cover_file = ? WHERE id = ?", (f"{album_id}/cover{ext}", album_id))
        return _album_detail(conn, album_id)


@app.delete("/api/admin/albums/{album_id}", status_code=204)
def delete_album(album_id: int, _: Admin):
    with db.connect() as conn:
        deleted = conn.execute("DELETE FROM albums WHERE id = ?", (album_id,)).rowcount
    if not deleted:
        raise HTTPException(404, "Album not found")
    shutil.rmtree(config.MEDIA_DIR / str(album_id), ignore_errors=True)
