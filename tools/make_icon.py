"""Draws the VINILIUM app icon (a vinyl record) and writes it for Android and iOS.

Run from the repository root:  python tools/make_icon.py
"""

import json
import math
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter

ROOT = Path(__file__).resolve().parent.parent
APP = ROOT / "app"
SIZE = 1024
SS = 3  # supersampling for smooth edges

BG_TOP = (52, 36, 26)
BG_BOTTOM = (20, 18, 16)
ACCENT = (224, 164, 88)


def draw_record(size: int, rounded: bool) -> Image.Image:
    s = size * SS
    c = s / 2
    img = Image.new("RGBA", (s, s), (0, 0, 0, 0))

    # Background: warm dark gradient.
    bg = Image.new("RGBA", (s, s))
    bd = ImageDraw.Draw(bg)
    for y in range(s):
        t = y / (s - 1)
        bd.line([(0, y), (s, y)], fill=tuple(int(a + (b - a) * t) for a, b in zip(BG_TOP, BG_BOTTOM)) + (255,))
    mask = Image.new("L", (s, s), 0)
    md = ImageDraw.Draw(mask)
    if rounded:
        md.rounded_rectangle([0, 0, s - 1, s - 1], radius=int(s * 0.22), fill=255)
    else:
        md.rectangle([0, 0, s, s], fill=255)
    img.paste(bg, (0, 0), mask)

    r = s * 0.40
    # Shadow under the disc.
    shadow = Image.new("RGBA", (s, s), (0, 0, 0, 0))
    ImageDraw.Draw(shadow).ellipse([c - r, c - r + s * 0.02, c + r, c + r + s * 0.02], fill=(0, 0, 0, 150))
    img.alpha_composite(shadow.filter(ImageFilter.GaussianBlur(s * 0.025)))

    d = ImageDraw.Draw(img)
    d.ellipse([c - r, c - r, c + r, c + r], fill=(12, 12, 14, 255))

    # Grooves.
    label_r = r * 0.36
    groove_from = label_r * 1.18
    i = 0
    rr = groove_from
    while rr < r * 0.96:
        alpha = 34 if i % 4 == 0 else 16
        w = max(1, int(SS * 1.2))
        d.ellipse([c - rr, c - rr, c + rr, c + rr], outline=(255, 255, 255, alpha), width=w)
        rr += s * 0.0075
        i += 1
    # Gaps between tracks.
    for f in (0.45, 0.68, 0.86):
        rr = groove_from + (r * 0.96 - groove_from) * f
        d.ellipse([c - rr, c - rr, c + rr, c + rr], outline=(0, 0, 0, 255), width=int(SS * 3))

    # Light reflection: two soft wedges.
    sheen = Image.new("RGBA", (s, s), (0, 0, 0, 0))
    sd = ImageDraw.Draw(sheen)
    for start in (-60, 120):
        sd.pieslice([c - r, c - r, c + r, c + r], start, start + 28, fill=(255, 255, 255, 46))
    sheen = sheen.filter(ImageFilter.GaussianBlur(s * 0.02))
    disc_mask = Image.new("L", (s, s), 0)
    ImageDraw.Draw(disc_mask).ellipse([c - r, c - r, c + r, c + r], fill=255)
    ImageDraw.Draw(disc_mask).ellipse([c - label_r * 1.1, c - label_r * 1.1, c + label_r * 1.1, c + label_r * 1.1], fill=0)
    clipped = Image.new("RGBA", (s, s), (0, 0, 0, 0))
    clipped.paste(sheen, (0, 0), disc_mask)
    img.alpha_composite(clipped)

    # Label with a subtle ring and a spindle hole.
    d = ImageDraw.Draw(img)
    d.ellipse([c - label_r, c - label_r, c + label_r, c + label_r], fill=ACCENT + (255,))
    ring = label_r * 0.78
    d.ellipse([c - ring, c - ring, c + ring, c + ring], outline=(150, 96, 40, 255), width=int(SS * 3))
    hole = label_r * 0.11
    d.ellipse([c - hole, c - hole, c + hole, c + hole], fill=BG_BOTTOM + (255,))

    return img.resize((size, size), Image.LANCZOS)


def main() -> None:
    master_round = draw_record(SIZE, rounded=True)
    master_square = draw_record(SIZE, rounded=False).convert("RGB")  # iOS: opaque, the system rounds it

    android = {"mdpi": 48, "hdpi": 72, "xhdpi": 96, "xxhdpi": 144, "xxxhdpi": 192}
    for density, px in android.items():
        out = APP / f"android/app/src/main/res/mipmap-{density}/ic_launcher.png"
        master_round.resize((px, px), Image.LANCZOS).save(out)

    ios_dir = APP / "ios/Runner/Assets.xcassets/AppIcon.appiconset"
    contents = json.loads((ios_dir / "Contents.json").read_text())
    for entry in contents["images"]:
        base = float(entry["size"].split("x")[0])
        scale = int(entry["scale"].rstrip("x"))
        px = int(round(base * scale))
        master_square.resize((px, px), Image.LANCZOS).save(ios_dir / entry["filename"])

    print("Icons written")


if __name__ == "__main__":
    main()
