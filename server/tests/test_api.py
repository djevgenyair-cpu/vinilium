import importlib
import io
import shutil
import subprocess
import wave

import pytest
from fastapi.testclient import TestClient

from app.sides import split_sides

PASSWORD = "secret"


def make_wav(seconds: float = 1.0) -> bytes:
    buf = io.BytesIO()
    with wave.open(buf, "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(8000)
        w.writeframes(b"\x00\x00" * int(8000 * seconds))
    return buf.getvalue()


@pytest.fixture()
def client(tmp_path, monkeypatch):
    monkeypatch.setenv("VINILIUM_DATA_DIR", str(tmp_path))
    monkeypatch.setenv("VINILIUM_ADMIN_USER", "admin")
    monkeypatch.setenv("VINILIUM_ADMIN_PASSWORD", PASSWORD)
    monkeypatch.delenv("VINILIUM_ADMIN_PASSWORD_HASH", raising=False)
    from app import config, db, main

    importlib.reload(config)
    importlib.reload(db)
    importlib.reload(main)
    with TestClient(main.app) as c:
        yield c


AUTH = ("admin", PASSWORD)


def upload(client, names, **form):
    files = [("files", (n, make_wav(), "audio/wav")) for n in names]
    return client.post("/api/admin/albums", files=files, data=form, auth=AUTH)


@pytest.mark.parametrize("n,a,b", [(0, 0, 0), (1, 1, 0), (2, 1, 1), (9, 5, 4), (10, 5, 5)])
def test_split_sides(n, a, b):
    side_a, side_b = split_sides(list(range(n)))
    assert (len(side_a), len(side_b)) == (a, b)
    assert side_a + side_b == list(range(n))


def test_upload_requires_password(client):
    r = client.post("/api/admin/albums", files=[("files", ("1.wav", make_wav(), "audio/wav"))])
    assert r.status_code == 401
    r = client.post(
        "/api/admin/albums", files=[("files", ("1.wav", make_wav(), "audio/wav"))], auth=("x", "wrong")
    )
    assert r.status_code == 401


def test_upload_splits_and_orders_by_filename(client):
    names = ["10 ten.wav", "2 two.wav", "1 one.wav", "3 three.wav", "4.wav", "5.wav", "6.wav", "7.wav", "8.wav"]
    r = upload(client, names, title="Test LP", artist="Band", year="1977")
    assert r.status_code == 201, r.text
    album = r.json()
    assert album["title"] == "Test LP" and album["artist"] == "Band" and album["year"] == 1977
    a = [t["title"] for t in album["sides"]["A"]["tracks"]]
    b = [t["title"] for t in album["sides"]["B"]["tracks"]]
    assert a == ["1 one", "2 two", "3 three", "4", "5"]
    assert b == ["6", "7", "8", "10 ten"]
    assert album["sides"]["A"]["duration_ms"] == 5000


def test_list_latest_first(client):
    upload(client, ["1.wav"], title="Old")
    upload(client, ["1.wav"], title="New")
    albums = client.get("/api/albums").json()["albums"]
    assert [a["title"] for a in albums] == ["New", "Old"]


def test_cover_from_files_and_audio_range(client):
    files = [
        ("files", ("1.wav", make_wav(), "audio/wav")),
        ("files", ("cover.jpg", b"\xff\xd8fakejpeg", "image/jpeg")),
    ]
    album = client.post("/api/admin/albums", files=files, data={"title": "C"}, auth=AUTH).json()
    assert album["cover_url"]
    assert client.get(album["cover_url"]).content == b"\xff\xd8fakejpeg"

    url = album["sides"]["A"]["tracks"][0]["audio_url"]
    full = client.get(url)
    assert full.status_code == 200
    part = client.get(url, headers={"Range": "bytes=100-199"})
    assert part.status_code == 206
    assert part.content == full.content[100:200]


def test_rearrange_sides_and_delete(client):
    album = upload(client, ["1.wav", "2.wav", "3.wav", "4.wav"], title="R").json()
    a = [t["id"] for t in album["sides"]["A"]["tracks"]]
    b = [t["id"] for t in album["sides"]["B"]["tracks"]]
    r = client.patch(f"/api/admin/albums/{album['id']}", json={"side_a": a + b[:1], "side_b": b[1:]}, auth=AUTH)
    assert r.status_code == 200
    assert len(r.json()["sides"]["A"]["tracks"]) == 3

    bad = client.patch(f"/api/admin/albums/{album['id']}", json={"side_a": a, "side_b": []}, auth=AUTH)
    assert bad.status_code == 400

    assert client.delete(f"/api/admin/albums/{album['id']}", auth=AUTH).status_code == 204
    assert client.get(f"/api/albums/{album['id']}").status_code == 404


def test_rejects_upload_without_audio(client):
    r = client.post("/api/admin/albums", files=[("files", ("a.txt", b"x", "text/plain"))], auth=AUTH)
    assert r.status_code == 400
    assert client.get("/api/albums").json()["total"] == 0


@pytest.mark.skipif(shutil.which("ffmpeg") is None, reason="ffmpeg not installed")
def test_tags_and_embedded_cover_from_mp3(client, tmp_path):
    png = tmp_path / "c.png"
    subprocess.run(["ffmpeg", "-loglevel", "error", "-f", "lavfi", "-i", "color=red:s=8x8", "-frames:v", "1", str(png)], check=True)
    files = []
    for n in (2, 1):
        out = tmp_path / f"t{n}.mp3"
        subprocess.run(
            ["ffmpeg", "-loglevel", "error", "-f", "lavfi", "-i", "anullsrc=r=44100:cl=mono", "-i", str(png),
             "-t", "1", "-map", "0:a", "-map", "1:v", "-c:v", "png", "-id3v2_version", "3",
             "-metadata", f"title=Song {n}", "-metadata", "artist=Tagged", "-metadata", "album=From Tags",
             "-metadata", f"track={n}", "-metadata", "date=1999", str(out)],
            check=True,
        )
        # Upload with misleading file names: order must come from track tags.
        files.append(("files", (f"z{3 - n}.mp3", out.read_bytes(), "audio/mpeg")))
    album = client.post("/api/admin/albums", files=files, auth=AUTH).json()
    assert album["title"] == "From Tags" and album["artist"] == "Tagged" and album["year"] == 1999
    assert album["sides"]["A"]["tracks"][0]["artist"] == "Tagged"
    assert [t["title"] for t in album["sides"]["A"]["tracks"]] == ["Song 1"]
    assert album["cover_url"] and client.get(album["cover_url"]).content.startswith(b"\x89PNG")


def test_add_tracks_resplits(client):
    album = upload(client, ["1.wav", "2.wav", "3.wav"], title="Grow").json()
    files = [("files", (n, make_wav(), "audio/wav")) for n in ["5.wav", "4.wav"]]
    r = client.post(f"/api/admin/albums/{album['id']}/tracks", files=files, auth=AUTH)
    assert r.status_code == 200, r.text
    sides = r.json()["sides"]
    assert [t["title"] for t in sides["A"]["tracks"]] == ["1", "2", "3"]
    assert [t["title"] for t in sides["B"]["tracks"]] == ["4", "5"]


def test_login_page_flow(client):
    r = client.get("/admin", follow_redirects=False)
    assert r.status_code == 303 and r.headers["location"] == "/login"

    r = client.post("/login", data={"username": "admin", "password": "nope"}, follow_redirects=False)
    assert r.status_code == 401
    assert "Неверный логин или пароль" in r.text
    r = client.post("/login", data={"username": "root", "password": PASSWORD}, follow_redirects=False)
    assert r.status_code == 401

    r = client.post("/login", data={"username": "admin", "password": PASSWORD}, follow_redirects=False)
    assert r.status_code == 303 and r.headers["location"] == "/admin"
    assert client.get("/admin").status_code == 200
    # The session cookie also unlocks the upload API.
    r = client.post("/api/admin/albums", files=[("files", ("1.wav", make_wav(), "audio/wav"))])
    assert r.status_code == 201

    client.post("/logout")
    client.cookies.clear()
    assert client.get("/admin", follow_redirects=False).status_code == 303


def test_forged_cookie_rejected(client):
    import base64
    import time

    raw = f"admin|{int(time.time()) + 999}|deadbeef"
    client.cookies.set("vinilium_session", base64.urlsafe_b64encode(raw.encode()).decode())
    assert client.get("/admin", follow_redirects=False).status_code == 303


def test_password_hash(client, monkeypatch):
    from app import auth, config

    stored = auth.hash_password("s3cret")
    assert auth.verify_password("s3cret", stored)
    assert not auth.verify_password("other", stored)
    monkeypatch.setattr(config, "ADMIN_PASSWORD", "")
    monkeypatch.setattr(config, "ADMIN_PASSWORD_HASH", stored)
    assert client.get("/admin", auth=("admin", "s3cret")).status_code == 200
    assert client.post("/login", data={"username": "admin", "password": PASSWORD}).status_code == 401


def test_disable_hides_from_app_but_not_admin(client):
    album = upload(client, ["1.wav", "2.wav"], title="Hidden").json()
    aid = album["id"]
    audio = album["sides"]["A"]["tracks"][0]["audio_url"]
    r = client.patch(f"/api/admin/albums/{aid}", json={"enabled": False}, auth=AUTH)
    assert r.status_code == 200 and r.json()["enabled"] is False

    assert client.get("/api/albums").json()["total"] == 0
    assert client.get(f"/api/albums/{aid}").status_code == 404
    assert client.get(audio).status_code == 404
    admin = client.get("/api/admin/albums", auth=AUTH).json()
    assert [a["title"] for a in admin["albums"]] == ["Hidden"] and admin["albums"][0]["enabled"] is False
    assert client.get("/api/admin/albums", auth=("x", "y")).status_code == 401

    client.patch(f"/api/admin/albums/{aid}", json={"enabled": True}, auth=AUTH)
    assert client.get("/api/albums").json()["total"] == 1
    assert client.get(audio).status_code == 200


def test_rename_album_and_tracks(client):
    album = upload(client, ["1.wav"], title="Old", artist="Band", year="1990").json()
    aid = album["id"]
    r = client.patch(f"/api/admin/albums/{aid}", json={"title": " New ", "artist": "Other", "year": None}, auth=AUTH)
    data = r.json()
    assert (data["title"], data["artist"], data["year"]) == ("New", "Other", None)
    assert client.patch(f"/api/admin/albums/{aid}", json={"title": "  "}, auth=AUTH).status_code == 400

    tid = data["sides"]["A"]["tracks"][0]["id"]
    r = client.patch(f"/api/admin/tracks/{tid}", json={"title": "Song", "artist": "Guest"}, auth=AUTH)
    t = r.json()["sides"]["A"]["tracks"][0]
    assert (t["title"], t["artist"]) == ("Song", "Guest")


def test_track_artist_falls_back_to_album_artist(client):
    album = upload(client, ["1.wav"], title="T", artist="Album Band").json()
    assert album["sides"]["A"]["tracks"][0]["artist"] == "Album Band"


def test_old_database_is_migrated(tmp_path, monkeypatch):
    import sqlite3

    db_path = tmp_path / "vinilium.db"
    conn = sqlite3.connect(db_path)
    conn.executescript(
        """
        CREATE TABLE albums (id INTEGER PRIMARY KEY AUTOINCREMENT, title TEXT NOT NULL, artist TEXT NOT NULL DEFAULT '',
            year INTEGER, cover_file TEXT, created_at TEXT NOT NULL DEFAULT '2026-01-01');
        CREATE TABLE tracks (id INTEGER PRIMARY KEY AUTOINCREMENT, album_id INTEGER NOT NULL, side TEXT NOT NULL,
            position INTEGER NOT NULL, title TEXT NOT NULL, duration_ms INTEGER NOT NULL DEFAULT 0,
            file TEXT NOT NULL, size_bytes INTEGER NOT NULL DEFAULT 0);
        INSERT INTO albums (title, artist) VALUES ('Legacy', 'Old Band');
        INSERT INTO tracks (album_id, side, position, title, file) VALUES (1, 'A', 1, 'x', '1/missing.mp3');
        """
    )
    conn.commit()
    conn.close()
    monkeypatch.setenv("VINILIUM_DATA_DIR", str(tmp_path))
    monkeypatch.setenv("VINILIUM_ADMIN_PASSWORD", PASSWORD)
    from app import config, db, main

    importlib.reload(config)
    importlib.reload(db)
    importlib.reload(main)
    with TestClient(main.app) as c:
        album = c.get("/api/albums/1").json()
        assert album["enabled"] is True
        assert album["sides"]["A"]["tracks"][0]["artist"] == "Old Band"
