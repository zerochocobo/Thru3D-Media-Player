"""Surface textures for the scholar's-studio skin: square grey floor bricks, thin grey brick
courses, lacquered timber and the ink landscape of the hanging scroll.
Writes build/magic-cottage-design/skins/scholar_studio/*.jpg for pack_workshop.gd."""
import os
from pathlib import Path

import numpy as np

try:
    from PIL import Image, ImageDraw, ImageFont
except ImportError:
    # Blender's Python has no Pillow; the room builder imports only CJK_FONT from this file.
    Image = ImageDraw = ImageFont = None

ROOT = Path(__file__).resolve().parents[3]
OUT = ROOT / "build/magic-cottage-design/skins/scholar_studio"
WOOD = ROOT / "app/godot/environments/private_beach/wood_table_001_diff_2k.jpg"
# The one font behind every written character of this skin: the name board, the couplet and the
# long scroll (as glyph outlines in the room's mesh, see scholar_studio.py) and the inscription on
# the painted scroll. Name a font file in COTTAGE_CJK_FONT. The fallback, STKaiti, is a commercial
# font and is here for prototypes only: a shipped build must be baked with an openly licensed
# (SIL OFL) font, because its outlines travel inside the app. Without a font file the boards and
# scrolls are simply left blank.
CJK_FONT = Path(os.environ.get("COTTAGE_CJK_FONT") or "C:/Windows/Fonts/STKAITI.TTF")
SIZE = 1024
# The room projects textures at 0.9 tiles a metre: one tile is 1.111 m.
PER_METRE = SIZE * 0.9
rng = np.random.default_rng(1644)
Y, X = np.mgrid[0:SIZE, 0:SIZE].astype(np.float32)


def save(name, rgb):
    OUT.mkdir(parents=True, exist_ok=True)
    Image.fromarray((np.clip(rgb, 0, 1) * 255).round().astype(np.uint8)).save(OUT / name, quality=92)


def cloud(along, across=None, size=SIZE):
    """Seamless noise in 0..1 from filtered white noise; the filter may be longer one way."""
    across = along if across is None else across
    fx, fy = np.meshgrid(np.fft.fftfreq(size), np.fft.fftfreq(size))
    kernel = np.exp(-2 * np.pi ** 2 * ((along * fx) ** 2 + (across * fy) ** 2))
    field = np.fft.ifft2(np.fft.fft2(rng.standard_normal((size, size))) * kernel).real
    return np.clip(0.5 + field / field.std() * 0.2, 0, 1).astype(np.float32)


def floor_bricks():
    """Square "gold bricks" laid on the diagonal, 0.39 m a side, rubbed smooth, with hairline
    joints. Eight bricks fill the tile, each of its own tone, so the pattern does not read as a
    repeat."""
    pitch = SIZE / 2
    a, b = (X + Y) / pitch, (X - Y) / pitch
    i, j = np.floor(a).astype(int), np.floor(b).astype(int)
    brick = (i % 2) + 2 * (j % 2) + 4 * ((i // 2 + j // 2) % 2)
    tone = np.array([0.975, 1.02, 1.00, 0.96, 1.035, 0.985, 1.01, 0.97], np.float32)[brick]
    warm = np.array([0.0, 0.012, -0.008, 0.016, 0.004, -0.012, 0.010, -0.004], np.float32)[brick]
    edge = np.minimum(np.minimum(a % 1, 1 - a % 1), np.minimum(b % 1, 1 - b % 1)) * pitch / np.sqrt(2)
    joint = np.clip((edge - 0.5) / 1.5, 0, 1)
    worn = np.clip(edge / 22, 0, 1)
    body = 0.71 + (cloud(90) - 0.5) * 0.06 + (cloud(9) - 0.5) * 0.05 + (cloud(1.2) - 0.5) * 0.045
    lum = body * tone * (0.94 + 0.06 * worn) * (0.36 + 0.64 * joint)
    save("floor.jpg", lum[..., None] * (np.array([1.0, 0.985, 0.96]) + warm[..., None] * np.array([1.0, 0.0, -1.0])))


def brick_courses():
    """Thin grey bricks in running bond, sixteen courses to the tile, pointed with pale lime."""
    courses, per_row = 16, 4
    high, long = SIZE / courses, SIZE / per_row
    row = (Y // high).astype(int)
    shift = np.where(row % 2 == 0, 0.0, long / 2)
    along = (X + shift) % SIZE
    brick = (along // long).astype(int) + row * per_row
    tone = rng.uniform(0.84, 1.12, courses * per_row + per_row).astype(np.float32)[brick]
    edge = np.minimum(np.minimum(Y % high, high - Y % high), np.minimum(along % long, long - along % long))
    joint = np.clip((edge - 1.2) / 1.6, 0, 1)
    body = (0.56 + (cloud(40, 14) - 0.5) * 0.14 + (cloud(1.5) - 0.5) * 0.08) * tone
    lum = body * joint + 0.80 * (1 - joint)
    save("wall.jpg", lum[..., None] * np.array([0.97, 0.99, 1.0]))


def timber():
    """Close-grained hardwood from the project's own table scan, evened out so the tint decides."""
    with Image.open(WOOD) as im:
        scan = np.asarray(im.convert("L").resize((SIZE, SIZE), Image.Resampling.LANCZOS), np.float32) / 255
    lum = np.clip(0.66 + (scan - scan.mean()) / scan.std() * 0.085, 0.2, 1)
    save("oak.jpg", lum[..., None] * np.array([1.0, 0.95, 0.88]))


def skyline(width, base, swing, knots):
    """A ridge line: row of the crest for every column, from a few random knots."""
    at = np.linspace(0, width - 1, knots)
    coarse = np.interp(np.arange(width), at, rng.uniform(-1, 1, knots))
    fine = np.interp(np.arange(width), np.linspace(0, width - 1, knots * 5), rng.uniform(-1, 1, knots * 5))
    line = (coarse + 0.22 * fine).astype(np.float32)
    kernel = np.ones(9, np.float32) / 9
    return base + swing * np.convolve(np.pad(line, 4, mode="edge"), kernel, mode="valid")


def landscape(width, height):
    """An ink-wash hanging scroll: peaks dissolving into mist, pines on a spur, a thatched pavilion
    over water, an inscription and a seal. Returned upright, as it should be seen."""
    rows = np.arange(height, dtype=np.float32)[:, None]
    streak = np.asarray(Image.fromarray((cloud(3, 26)[:height, :width] * 255).astype(np.uint8)), np.float32) / 255
    blot = cloud(18)[:height, :width]
    ink = np.zeros((height, width), np.float32)
    # Each range is darkest at its crest and washes out downward into the mist of the next valley.
    for base, swing, knots, strength, fade in ((0.20, 0.06, 4, 0.20, 0.16), (0.34, 0.15, 5, 0.42, 0.20), (0.50, 0.09, 7, 0.50, 0.14),
                                                (0.70, 0.07, 9, 0.78, 0.15), (0.90, 0.035, 11, 0.92, 0.30)):
        crest = skyline(width, base * height, swing * height, knots)[None, :]
        below = rows - crest
        wash = strength * np.exp(-np.clip(below, 0, None) / (fade * height)) * (below > 0)
        wash *= 0.84 + 0.26 * streak + 0.5 * (blot - 0.5)
        rim = strength * 0.9 * np.exp(-(below / 2.2) ** 2)
        ink = 1 - (1 - ink) * (1 - np.clip(np.maximum(wash, rim), 0, 1))
    art = Image.fromarray((ink * 255).astype(np.uint8))
    pen = ImageDraw.Draw(art)
    # Pines stand on the middle spur: a leaning trunk and flat tiers of needles.
    for x, foot, tall in ((0.22, 0.705, 0.13), (0.30, 0.715, 0.10), (0.16, 0.72, 0.085), (0.74, 0.70, 0.11)):
        px, py, th = x * width, foot * height, tall * height
        pen.line([(px, py), (px + th * 0.12, py - th)], fill=235, width=3)
        for k in range(5):
            cy = py - th * (0.42 + 0.14 * k)
            half = th * (0.34 - 0.05 * k)
            pen.ellipse([px + th * 0.07 - half, cy - 4, px + th * 0.09 + half, cy + 3], fill=225)
    # A thatched pavilion by the water at the foot of the near slope.
    hx, hy = 0.60 * width, 0.865 * height
    pen.polygon([(hx - 34, hy - 26), (hx, hy - 46), (hx + 34, hy - 26)], fill=215)
    for dx in (-24, -8, 8, 24):
        pen.line([(hx + dx, hy - 26), (hx + dx, hy)], fill=215, width=2)
    pen.line([(hx - 30, hy), (hx + 30, hy)], fill=215, width=2)
    ink = np.asarray(art, np.float32) / 255
    silk = np.array([0.86, 0.80, 0.66]) * (0.94 + 0.10 * cloud(60)[:height, :width, None] + 0.04 * (cloud(1.0)[:height, :width, None] - 0.5))
    picture = silk * (1 - ink[..., None]) + np.array([0.09, 0.10, 0.11]) * ink[..., None]
    sheet = Image.fromarray((np.clip(picture, 0, 1) * 255).astype(np.uint8))
    pen = ImageDraw.Draw(sheet)
    if CJK_FONT.exists():
        # The inscription runs down the upper right corner; a vermilion seal closes it.
        font = ImageFont.truetype(str(CJK_FONT), 30)
        for column, line in enumerate(("空山新雨後", "天氣晚來秋")):
            for k, glyph in enumerate(line):
                pen.text((width - 52 - column * 36, 30 + k * 34), glyph, font=font, fill=(22, 22, 24))
    pen.rectangle([width - 88, 214, width - 56, 246], fill=(170, 40, 30))
    pen.line([(width - 80, 222), (width - 64, 222), (width - 64, 238), (width - 80, 238), (width - 80, 230), (width - 70, 230)], fill=(232, 205, 180), width=2)
    return np.asarray(sheet, np.float32) / 255


def scroll():
    """The landscape as the room's box projection needs it. It hangs on the rear wall centred on
    x = 0 between z 1.28 and 2.20: image row 0 lies at the bottom of a tile (z 1.111), columns run
    along +X (the viewer's left), and the tile wraps at x = 0."""
    half, low, high = 0.36, 1.28, 2.20
    width, height = round(2 * half * PER_METRE), round((high - low) * PER_METRE)
    art = landscape(width, height)
    x = np.where(X < SIZE / 2, X, X - SIZE) / PER_METRE
    z = 1.0 / 0.9 + Y / PER_METRE
    col = np.clip(((half - x) / (2 * half) * width).astype(int), 0, width - 1)
    row = np.clip(((high - z) / (high - low) * height).astype(int), 0, height - 1)
    inside = (np.abs(x) <= half) & (z >= low) & (z <= high)
    silk = np.array([0.86, 0.80, 0.66])
    save("fabric.jpg", np.where(inside[..., None], art[row, col], silk))


if __name__ == "__main__":
    floor_bricks()
    brick_courses()
    timber()
    scroll()
    print("SKIN TEXTURES", [name for name in ("fabric.jpg", "floor.jpg", "oak.jpg", "wall.jpg") if (OUT / name).exists()])
