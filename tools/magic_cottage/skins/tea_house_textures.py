"""Surface textures for the tea house skin: tatami facing, dark timber, sand plaster and an indigo
wave cloth. Writes build/magic-cottage-design/skins/tea_house/*.jpg for pack_workshop.gd."""
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parents[3]
OUT = ROOT / "build/magic-cottage-design/skins/tea_house"
SIZE = 1024


def save(name, rgb):
    OUT.mkdir(parents=True, exist_ok=True)
    Image.fromarray((np.clip(rgb, 0, 1) * 255).round().astype(np.uint8)).save(OUT / name, quality=90)


def soft(noise, radius):
    """Gaussian-blurred noise that still tiles (the blur runs in the frequency domain, in floats,
    so a stretched result has no banding). radius is one number or (across, down) in pixels."""
    rx, ry = radius if isinstance(radius, tuple) else (radius, radius)
    fx, fy = np.fft.fftfreq(SIZE)[None, :], np.fft.fftfreq(SIZE)[:, None]
    kernel = np.exp(-2 * np.pi ** 2 * ((rx * fx) ** 2 + (ry * fy) ** 2))
    return np.real(np.fft.ifft2(np.fft.fft2(noise) * kernel)).astype(np.float32)


def stretch(field):
    return (field - field.min()) / (field.max() - field.min())


def tatami(rng):
    """Rush facing: the rushes run along the room (image rows), bound by paired warp threads
    every few centimetres. Each rush has its own straw-to-green shade."""
    y, x = np.mgrid[0:SIZE, 0:SIZE]
    rush = 8
    strand = rng.random(SIZE // rush)[(x // rush) % (SIZE // rush)]
    round_over = 0.5 + 0.5 * np.cos((x % rush) / rush * 2 * np.pi)
    streak = stretch(soft(rng.random((SIZE, SIZE)), (1.0, 40)))
    tone = 0.66 + (strand - 0.5) * 0.16 - round_over * 0.13 + (streak - 0.5) * 0.14
    warp = SIZE // 16
    over = (y + (x // rush % 2) * (warp // 2)) % warp
    tone = np.where(over < 5, tone * 0.86, tone)
    green = stretch(soft(rng.random((SIZE, SIZE)), (3, 80)))
    rgb = tone[..., None] * (np.array([1.0, 0.97, 0.78]) + (green[..., None] - 0.5) * np.array([-0.10, 0.04, -0.04]))
    return rgb


def timber(rng):
    """Dark-stained cedar with a straight upright grain, near neutral so the stain colour decides."""
    grain = stretch(soft(rng.random((SIZE, SIZE)), (0.8, 34)))
    figure = stretch(soft(rng.random((SIZE, SIZE)), (7, 90)))
    y, x = np.mgrid[0:SIZE, 0:SIZE]
    rings = 0.5 + 0.5 * np.sin((x / SIZE * 34 + figure * 5) * 2 * np.pi)
    tone = 0.60 + (grain - 0.5) * 0.30 + (rings - 0.5) * 0.12
    return tone[..., None] * np.array([1.0, 0.96, 0.90])


def plaster(rng):
    """Sand plaster with fine grit and chopped straw trowelled into it."""
    grit = rng.random((SIZE, SIZE))
    cloud = stretch(soft(rng.random((SIZE, SIZE)), 50))
    sand = stretch(soft(rng.random((SIZE, SIZE)), 1.4))
    tone = 0.70 + (grit - 0.5) * 0.10 + (cloud - 0.5) * 0.06 + (sand - 0.5) * 0.14
    straw = Image.new("L", (SIZE, SIZE), 0)
    pen = ImageDraw.Draw(straw)
    for _ in range(900):
        cx, cy, length, turn = rng.uniform(0, SIZE), rng.uniform(0, SIZE), rng.uniform(5, 16), rng.uniform(0, np.pi)
        pen.line([(cx, cy), (cx + np.cos(turn) * length, cy + np.sin(turn) * length)], fill=int(rng.uniform(90, 200)), width=1)
    tone = tone + np.asarray(straw, np.float32) / 255 * 0.16
    return tone[..., None] * np.array([1.0, 0.98, 0.93])


def waves(rng):
    """Seigaiha, the overlapping wave scales of indigo cloth: pale rings on a mid ground. The
    json's tint turns it blue."""
    scale = 2
    big = SIZE * scale
    cloth = Image.new("L", (big, big), 112)
    pen = ImageDraw.Draw(cloth)
    radius = big / 20
    rows = 40
    step = big / rows
    for row in range(-2, rows + 3):
        cy = row * step
        shift = radius if row % 2 else 0
        for col in range(-1, 12):
            cx = col * 2 * radius + shift
            pen.ellipse([cx - radius, cy - radius, cx + radius, cy + radius], fill=112)
            for k, share in enumerate((1.0, 0.72, 0.44)):
                r = radius * share
                pen.ellipse([cx - r, cy - r, cx + r, cy + r], outline=228 if k == 0 else 190, width=int(3 * scale))
    tone = np.asarray(cloth.resize((SIZE, SIZE), Image.Resampling.LANCZOS), np.float32) / 255
    weave = stretch(soft(rng.random((SIZE, SIZE)), 0.8))
    tone = tone * (0.90 + (weave - 0.5) * 0.30)
    return np.repeat(tone[..., None], 3, axis=2)


if __name__ == "__main__":
    rng = np.random.default_rng(41)
    save("tatami.jpg", tatami(rng))
    save("timber.jpg", timber(rng))
    save("plaster.jpg", plaster(rng))
    save("waves.jpg", waves(rng))
    print("SKIN TEXTURES", sorted(p.name for p in OUT.glob("*.jpg")))
