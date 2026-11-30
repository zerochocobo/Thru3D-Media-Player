"""Surface textures for the desert tent skin, all drawn here.
Writes build/magic-cottage-design/skins/desert_tent/*.jpg for pack_workshop.gd.

Walls are box-projected with V running up from the floor, so wall art is drawn upright and
flipped before saving."""
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

ROOT = Path(__file__).resolve().parents[3]
OUT = ROOT / "build/magic-cottage-design/skins/desert_tent"
SIZE = 1024
BIG = SIZE * 2
RED, INDIGO, SAFFRON, CREAM, GOLD, WINE = (168, 40, 30), (44, 54, 128), (226, 158, 44), (226, 208, 170), (214, 170, 70), (112, 22, 30)
WOOL, NAVY = (204, 182, 142), (30, 38, 94)


def save(name, rgb):
    OUT.mkdir(parents=True, exist_ok=True)
    Image.fromarray((np.clip(rgb, 0, 1) * 255).round().astype(np.uint8)).save(OUT / name, quality=90)


def soft(noise, radius):
    return np.asarray(Image.fromarray((noise * 255).astype(np.uint8)).filter(ImageFilter.GaussianBlur(radius)), np.float32) / 255


def weave(rng, strength=0.16):
    """Warp and weft: fine crossed threads with slubs along both."""
    y, x = np.mgrid[0:SIZE, 0:SIZE]
    threads = 0.5 + 0.25 * np.sin(x * np.pi / 2) + 0.25 * np.sin(y * np.pi / 2)
    slub = soft(rng.random((SIZE, SIZE)), (9, 0.7)) + soft(rng.random((SIZE, SIZE)), (0.7, 9)) - 1.0
    return 1 + (threads - 0.5) * strength + slub * strength * 2.2


def shrink(image):
    return np.asarray(image.resize((SIZE, SIZE), Image.Resampling.LANCZOS), np.float32) / 255


def diamond(draw, cx, cy, rx, ry, fill, outline=None, width=0):
    draw.polygon([(cx, cy - ry), (cx + rx, cy), (cx, cy + ry), (cx - rx, cy)], fill=fill, outline=outline, width=width)


def stripes(rng):
    """Roof cloth: a broad madder band with indigo and saffron guard stripes, then a broad band of
    undyed wool with one indigo pinstripe."""
    bands = [(RED, 0.15), (CREAM, 0.02), (INDIGO, 0.055), (CREAM, 0.02), (SAFFRON, 0.09), (CREAM, 0.02), (INDIGO, 0.055), (CREAM, 0.02), (RED, 0.15),
             (WOOL, 0.20), (INDIGO, 0.02), (WOOL, 0.20)]
    image = Image.new("RGB", (BIG, BIG))
    draw = ImageDraw.Draw(image)
    at = 0.0
    for colour, share in bands:
        draw.rectangle([0, round(at * BIG), BIG, round((at + share) * BIG)], fill=colour)
        at += share
    # A row of small lozenges rides the saffron band.
    for i in range(16):
        diamond(draw, (i + 0.5) * BIG / 16, 0.29 * BIG, BIG / 50, BIG / 34, WINE)
    cloth = shrink(image) * weave(rng)[..., None]
    shade = soft(rng.random((SIZE, SIZE)), 60)
    save("stripes.jpg", cloth * (0.9 + 0.25 * shade[..., None]))


def wall_cloth(rng):
    """Hanging panel: plain deep indigo with one madder border band. The tile repeats every 1.11 m
    up the wall, so the band falls at dado height and again under the head of the panel."""
    image = Image.new("RGB", (BIG, BIG), NAVY)
    draw = ImageDraw.Draw(image)
    s = BIG / 100
    top = 10 * s
    draw.rectangle([0, top, BIG, top + 20 * s], fill=RED)
    for offset, colour in ((0, CREAM), (1.0, SAFFRON), (18.0, SAFFRON), (19.0, CREAM)):
        draw.rectangle([0, top + offset * s, BIG, top + (offset + 1.0) * s], fill=colour)
    for i in range(10):
        cx = (i + 0.5) * 10 * s
        diamond(draw, cx, top + 10 * s, 3.9 * s, 6.4 * s, GOLD)
        diamond(draw, cx, top + 10 * s, 2.5 * s, 4.2 * s, INDIGO)
        diamond(draw, cx, top + 10 * s, 0.9 * s, 1.6 * s, CREAM)
        diamond(draw, i * 10 * s, top + 10 * s, 1.0 * s, 1.7 * s, SAFFRON)
    cloth = shrink(image) * weave(rng, 0.10)[..., None]
    save("wallcloth.jpg", cloth[::-1])


def carpet(rng):
    """Knotted rug field: a lozenge medallion per tile with quarter medallions at the corners and
    small guls on the edges, so it repeats in both directions and reads the same from any side."""
    image = Image.new("RGB", (BIG, BIG), (150, 30, 28))
    draw = ImageDraw.Draw(image)
    s = BIG / 100
    for k in range(-1, 12):
        for m in range(-1, 12):
            if (k + m) % 2 == 0:
                diamond(draw, k * 10 * s, m * 10 * s, 1.1 * s, 1.1 * s, (196, 120, 50))
    for cx, cy in ((0, 0), (100, 0), (0, 100), (100, 100)):
        diamond(draw, cx * s, cy * s, 30 * s, 30 * s, INDIGO, CREAM, 14)
        diamond(draw, cx * s, cy * s, 21 * s, 21 * s, SAFFRON)
        diamond(draw, cx * s, cy * s, 14 * s, 14 * s, (150, 30, 28), CREAM, 8)
        diamond(draw, cx * s, cy * s, 6 * s, 6 * s, INDIGO)
    diamond(draw, 50 * s, 50 * s, 36 * s, 36 * s, CREAM)
    diamond(draw, 50 * s, 50 * s, 34 * s, 34 * s, INDIGO)
    diamond(draw, 50 * s, 50 * s, 27 * s, 27 * s, GOLD)
    diamond(draw, 50 * s, 50 * s, 25 * s, 25 * s, (128, 24, 30))
    for angle in range(8):
        a = angle * np.pi / 4
        diamond(draw, (50 + 15 * np.cos(a)) * s, (50 + 15 * np.sin(a)) * s, 3.2 * s, 3.2 * s, CREAM)
        diamond(draw, (50 + 15 * np.cos(a)) * s, (50 + 15 * np.sin(a)) * s, 1.8 * s, 1.8 * s, INDIGO)
    diamond(draw, 50 * s, 50 * s, 9 * s, 9 * s, SAFFRON, CREAM, 8)
    diamond(draw, 50 * s, 50 * s, 4 * s, 4 * s, (150, 30, 28))
    for cx, cy in ((50, 0), (50, 100), (0, 50), (100, 50)):
        for r, colour in ((8.5, CREAM), (7.3, (128, 24, 30)), (4.6, SAFFRON), (2.4, INDIGO)):
            draw.regular_polygon((cx * s, cy * s, r * s), 8, fill=colour)
    pile = shrink(image)
    knots = 0.5 + 0.5 * np.sin(np.mgrid[0:SIZE, 0:SIZE][0] * np.pi / 1.5)
    grain = soft(rng.random((SIZE, SIZE)), 1.2)
    wear = soft(rng.random((SIZE, SIZE)), 70)
    save("carpet.jpg", pile * (0.86 + 0.10 * knots + 0.20 * (grain - 0.5) + 0.22 * (wear - 0.5))[..., None])


def sand(rng):
    """Wind-rippled sand, pale enough for the lantern and the moon to colour it."""
    y, x = np.mgrid[0:SIZE, 0:SIZE] / SIZE
    warp = soft(rng.random((SIZE, SIZE)), 55)
    # Whole numbers of ripples so the tile repeats.
    ripples = 0.5 + 0.5 * np.sin((y * 14 + np.sin(x * 2 * np.pi) * 0.35 + (warp - 0.5) * 2.4) * 2 * np.pi)
    grain = rng.random((SIZE, SIZE))
    tone = 0.74 + 0.14 * ripples ** 1.6 + 0.10 * (grain - 0.5) + 0.20 * (soft(rng.random((SIZE, SIZE)), 90) - 0.5)
    save("sand.jpg", tone[..., None] * np.array([1.0, 0.86, 0.64]))


if __name__ == "__main__":
    rng = np.random.default_rng(7)
    stripes(rng)
    wall_cloth(rng)
    carpet(rng)
    sand(rng)
    print("SKIN TEXTURES", sorted(p.name for p in OUT.glob("*.jpg")))
