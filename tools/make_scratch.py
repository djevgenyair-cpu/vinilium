"""Generates app/assets/scratch.wav: a short, loopable vinyl friction noise
played under the music while the record is being scratched.

Run from the repository root:  python tools/make_scratch.py
"""

import math
import random
import struct
import wave
from pathlib import Path

RATE = 44100
SECONDS = 0.8
OUT = Path(__file__).resolve().parent.parent / "app/assets/scratch.wav"


def biquad_bandpass(samples, f0, q):
    w0 = 2 * math.pi * f0 / RATE
    alpha = math.sin(w0) / (2 * q)
    b0, b1, b2 = alpha, 0.0, -alpha
    a0, a1, a2 = 1 + alpha, -2 * math.cos(w0), 1 - alpha
    x1 = x2 = y1 = y2 = 0.0
    out = []
    for x in samples:
        y = (b0 * x + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2) / a0
        x2, x1, y2, y1 = x1, x, y1, y
        out.append(y)
    return out


def main() -> None:
    random.seed(7)
    n = int(RATE * SECONDS)
    noise = [random.uniform(-1, 1) for _ in range(n)]
    # Friction hiss in the mid range plus a lower "grain" layer.
    hiss = biquad_bandpass(noise, 2600, 0.9)
    grain = biquad_bandpass(noise, 700, 1.4)
    sig = []
    for i in range(n):
        t = i / RATE
        wobble = 0.75 + 0.25 * math.sin(2 * math.pi * 13 * t)  # groove texture
        s = (0.8 * hiss[i] + 0.6 * grain[i]) * wobble
        if random.random() < 0.0012:  # occasional dust crackle
            s += random.choice((-1, 1)) * 0.9
        sig.append(s)
    # Crossfade the ends so the loop has no click.
    fade = int(RATE * 0.05)
    for i in range(fade):
        k = i / fade
        sig[i] = sig[i] * k + sig[n - fade + i] * (1 - k)
    sig = sig[: n - fade]
    peak = max(abs(s) for s in sig) or 1
    with wave.open(str(OUT), "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(RATE)
        w.writeframes(b"".join(struct.pack("<h", int(s / peak * 0.7 * 32767)) for s in sig))
    print(f"Wrote {OUT}")


if __name__ == "__main__":
    main()
