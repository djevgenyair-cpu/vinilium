"""Read tags, duration and embedded cover art from audio files."""

import re
from dataclasses import dataclass
from pathlib import Path

import mutagen


@dataclass
class TrackInfo:
    title: str
    artist: str  # album artist (falls back to the track artist)
    track_artist: str
    album: str
    year: int | None
    track_no: int | None
    disc_no: int | None
    duration_ms: int


def _first(tags, *keys) -> str:
    if not tags:
        return ""
    for key in keys:
        try:
            value = tags.get(key)
        except (KeyError, ValueError):
            value = None
        if value is None:
            continue
        if isinstance(value, list):
            value = value[0] if value else None
        if value is None:
            continue
        text = getattr(value, "text", None)
        if text is not None:
            value = text[0] if isinstance(text, list) and text else text
        if isinstance(value, tuple):  # MP4 trkn: (n, total)
            value = value[0]
        value = str(value).strip()
        if value:
            return value
    return ""


def _int_prefix(value: str) -> int | None:
    m = re.match(r"\s*(\d+)", value or "")
    return int(m.group(1)) if m else None


def read_track_info(path: Path, fallback_title: str) -> TrackInfo:
    try:
        f = mutagen.File(path)
    except Exception:
        f = None
    tags = f.tags if f is not None else None
    duration = 0
    if f is not None and getattr(f, "info", None) is not None:
        duration = int(round((getattr(f.info, "length", 0) or 0) * 1000))
    title = _first(tags, "TIT2", "title", "TITLE", "\xa9nam") or fallback_title
    artist = _first(tags, "TPE2", "TPE1", "albumartist", "artist", "ARTIST", "aART", "\xa9ART")
    track_artist = _first(tags, "TPE1", "artist", "ARTIST", "\xa9ART") or artist
    album = _first(tags, "TALB", "album", "ALBUM", "\xa9alb")
    year = _int_prefix(_first(tags, "TDRC", "TYER", "date", "DATE", "\xa9day"))
    track_no = _int_prefix(_first(tags, "TRCK", "tracknumber", "TRACKNUMBER", "trkn"))
    disc_no = _int_prefix(_first(tags, "TPOS", "discnumber", "DISCNUMBER", "disk"))
    return TrackInfo(title, artist, track_artist, album, year, track_no, disc_no, duration)


def extract_cover(path: Path) -> tuple[bytes, str] | None:
    """Return (image bytes, extension) of the embedded cover, if any."""
    try:
        f = mutagen.File(path)
    except Exception:
        return None
    if f is None:
        return None
    # FLAC
    pictures = getattr(f, "pictures", None)
    if pictures:
        pic = next((p for p in pictures if p.type == 3), pictures[0])
        return pic.data, _ext_for_mime(pic.mime)
    tags = f.tags
    if not tags:
        return None
    # ID3 (mp3)
    if hasattr(tags, "getall"):
        apics = tags.getall("APIC")
        if apics:
            pic = next((p for p in apics if p.type == 3), apics[0])
            return pic.data, _ext_for_mime(pic.mime)
    # MP4 (m4a)
    try:
        covr = tags.get("covr")
    except Exception:
        covr = None
    if covr:
        img = covr[0]
        fmt = getattr(img, "imageformat", None)
        return bytes(img), ".png" if fmt == 14 else ".jpg"
    return None


def _ext_for_mime(mime: str) -> str:
    mime = (mime or "").lower()
    if "png" in mime:
        return ".png"
    if "webp" in mime:
        return ".webp"
    return ".jpg"


def natural_key(name: str):
    return [int(t) if t.isdigit() else t.lower() for t in re.split(r"(\d+)", name)]
