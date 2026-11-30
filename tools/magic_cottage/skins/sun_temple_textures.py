"""Surface textures for the sun temple skin, all drawn here.
Writes build/magic-cottage-design/skins/sun_temple/*.jpg for pack_workshop.gd.

Walls are box-projected with V running up from the floor and one tile 1.11 m tall, so the painted
register is drawn upright and flipped before saving; the builder hangs it between 1.11 m and 2.22 m.
The figures, cartouche and signs are invented for this room and copy no real inscription."""
import math
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

ROOT = Path(__file__).resolve().parents[3]
OUT = ROOT / "build/magic-cottage-design/skins/sun_temple"
SIZE = 1024
BIG = SIZE * 2
U = BIG / 100
SAND, OCHRE, TURQ, RED, BLUE, DARK, WHITE, SKIN = (216, 186, 132), (204, 140, 40), (36, 150, 148), (170, 56, 34), (34, 58, 132), (56, 34, 24), (238, 228, 204), (164, 76, 42)


def save(name, rgb):
    OUT.mkdir(parents=True, exist_ok=True)
    Image.fromarray((np.clip(rgb, 0, 1) * 255).round().astype(np.uint8)).save(OUT / name, quality=90)


def soft(noise, radius):
    return np.asarray(Image.fromarray((noise * 255).astype(np.uint8)).filter(ImageFilter.GaussianBlur(radius)), np.float32) / 255


def cloud(rng, radius):
    """Smooth noise over the full 0..1 range; radius is the feature size in pixels (x, y)."""
    rx, ry = radius if isinstance(radius, tuple) else (radius, radius)
    coarse = rng.random((max(2, round(SIZE / ry / 2)), max(2, round(SIZE / rx / 2)))).astype(np.float32)
    field = np.asarray(Image.fromarray(coarse, "F").resize((SIZE, SIZE), Image.Resampling.BICUBIC), np.float32)
    low, high = np.percentile(field, (1, 99))
    return np.clip((field - low) / (high - low), 0, 1)


def shrink(image):
    return np.asarray(image.resize((SIZE, SIZE), Image.Resampling.LANCZOS), np.float32) / 255


def grain(rng):
    """Sandstone: fine grit, soft blotches and faint bedding lines."""
    grit = rng.random((SIZE, SIZE))
    blotch = cloud(rng, 45)
    bedding = cloud(rng, (120, 2.5))
    return 1 + (grit - 0.5) * 0.10 + (blotch - 0.5) * 0.14 + (bedding - 0.5) * 0.08


def px(points):
    return [(x * U, y * U) for x, y in points]


def limb(draw, points, width, fill):
    draw.line(px(points), fill=fill, width=round(width * U), joint="curve")
    for x, y in points:
        r = width * U / 2
        draw.ellipse([x * U - r, y * U - r, x * U + r, y * U + r], fill=fill)


def figure(draw, cx, base, pose):
    """A striding figure in profile, facing right, feet on the base line, about 72 units tall."""
    for hip, foot in ((cx - 2.0, cx - 6.5), (cx + 1.5, cx + 5.5)):
        draw.polygon(px([(hip - 2.2, base - 34), (hip + 2.2, base - 34), (foot + 1.8, base - 1.5), (foot - 1.8, base - 1.5)]), fill=SKIN)
        draw.polygon(px([(foot - 2.0, base - 2.2), (foot + 6.0, base - 2.2), (foot + 6.8, base), (foot - 2.0, base)]), fill=SKIN)
    draw.polygon(px([(cx - 5.0, base - 41), (cx + 5.0, base - 41), (cx + 9.5, base - 26), (cx - 6.0, base - 26)]), fill=WHITE)
    draw.polygon(px([(cx + 1.0, base - 41), (cx + 5.0, base - 41), (cx + 9.5, base - 26), (cx + 5.5, base - 26)]), fill=OCHRE)
    draw.rectangle([(cx - 5.2) * U, (base - 42.4) * U, (cx + 5.2) * U, (base - 40.4) * U], fill=TURQ)
    draw.polygon(px([(cx - 9.0, base - 59), (cx + 9.0, base - 59), (cx + 4.6, base - 41), (cx - 4.6, base - 41)]), fill=SKIN)
    draw.pieslice([(cx - 8.5) * U, (base - 65) * U, (cx + 8.5) * U, (base - 52) * U], 0, 180, fill=TURQ)
    draw.arc([(cx - 6.5) * U, (base - 63.5) * U, (cx + 6.5) * U, (base - 54.5) * U], 0, 180, fill=OCHRE, width=round(0.8 * U))
    draw.rectangle([(cx - 1.6) * U, (base - 63) * U, (cx + 1.8) * U, (base - 58) * U], fill=SKIN)
    draw.ellipse([(cx - 6.2) * U, (base - 73.5) * U, (cx + 3.6) * U, (base - 60.5) * U], fill=DARK)
    draw.polygon(px([(cx - 6.2, base - 67), (cx - 1.0, base - 67), (cx - 1.6, base - 56.5), (cx - 6.6, base - 56.5)]), fill=DARK)
    draw.ellipse([(cx - 1.4) * U, (base - 71.5) * U, (cx + 5.4) * U, (base - 62.0) * U], fill=SKIN)
    draw.polygon(px([(cx + 4.6, base - 67.5), (cx + 6.6, base - 65.6), (cx + 4.6, base - 64.6)]), fill=SKIN)
    draw.ellipse([(cx + 1.6) * U, (base - 68.6) * U, (cx + 3.8) * U, (base - 67.2) * U], fill=DARK)
    draw.rectangle([(cx - 6.4) * U, (base - 70.4) * U, (cx + 4.2) * U, (base - 69.2) * U], fill=OCHRE)
    if pose == "offering":
        limb(draw, [(cx - 7.6, base - 57), (cx - 10.0, base - 47), (cx - 9.0, base - 39)], 3.0, SKIN)
        limb(draw, [(cx + 7.6, base - 57), (cx + 13.0, base - 48), (cx + 19.0, base - 52)], 3.0, SKIN)
        draw.pieslice([(cx + 15.0) * U, (base - 60.5) * U, (cx + 25.0) * U, (base - 50.5) * U], 0, 180, fill=TURQ)
        draw.ellipse([(cx + 18.2) * U, (base - 59.5) * U, (cx + 21.8) * U, (base - 55.5) * U], fill=RED)
        draw.polygon(px([(cx - 1.5, base - 73), (cx + 1.0, base - 73), (cx + 0.6, base - 82), (cx - 2.4, base - 80)]), fill=OCHRE)
    else:
        limb(draw, [(cx + 7.6, base - 57), (cx + 15.0, base - 60), (cx + 18.5, base - 69)], 3.0, SKIN)
        limb(draw, [(cx - 7.6, base - 57), (cx - 11.5, base - 50), (cx - 12.5, base - 44)], 3.0, SKIN)
        draw.line(px([(cx - 13.0, base - 78), (cx - 13.0, base)]), fill=OCHRE, width=round(1.3 * U))
        draw.polygon(px([(cx - 16.0, base - 78), (cx - 10.0, base - 78), (cx - 13.0, base - 84)]), fill=TURQ)
        draw.ellipse([(cx - 4.4) * U, (base - 83.5) * U, (cx + 3.0) * U, (base - 76.0) * U], fill=RED, outline=OCHRE, width=round(0.8 * U))


def sign(draw, kind, cx, cy, colour):
    """One invented sign, about five units across."""
    box = lambda rx, ry: [(cx - rx) * U, (cy - ry) * U, (cx + rx) * U, (cy + ry) * U]
    w = round(0.75 * U)
    if kind == 0:
        draw.ellipse(box(2.3, 2.3), outline=colour, width=w)
        draw.ellipse(box(0.7, 0.7), fill=colour)
    elif kind == 1:
        draw.line(px([(cx - 2.8 + i * 0.93, cy + (0.9 if i % 2 else -0.9)) for i in range(7)]), fill=colour, width=w)
    elif kind == 2:
        draw.polygon(px([(cx - 2.8, cy), (cx, cy - 1.6), (cx + 2.8, cy), (cx, cy + 1.6)]), outline=colour, width=w)
        draw.ellipse(box(0.8, 0.8), fill=colour)
    elif kind == 3:
        draw.polygon(px([(cx - 0.3, cy + 2.6), (cx - 1.5, cy - 0.5), (cx + 0.3, cy - 2.7), (cx + 1.5, cy - 0.2), (cx + 0.5, cy + 2.6)]), fill=colour)
    elif kind == 4:
        draw.line(px([(cx - 2.2, cy + 2.0), (cx - 2.2, cy - 2.0), (cx + 2.2, cy - 2.0), (cx + 2.2, cy + 2.0), (cx - 0.6, cy + 2.0), (cx - 0.6, cy - 0.3)]), fill=colour, width=w)
    elif kind == 5:
        draw.ellipse([(cx - 2.6) * U, (cy - 1.0) * U, (cx + 1.6) * U, (cy + 1.6) * U], fill=colour)
        draw.ellipse([(cx + 0.6) * U, (cy - 2.6) * U, (cx + 2.6) * U, (cy - 0.8) * U], fill=colour)
        draw.line(px([(cx - 0.4, cy + 1.2), (cx - 0.4, cy + 2.8), (cx + 0.8, cy + 2.8)]), fill=colour, width=w)
    elif kind == 6:
        draw.pieslice(box(2.5, 2.5), 180, 360, fill=colour)
    elif kind == 7:
        draw.line(px([(cx, cy - 0.4), (cx, cy + 2.7)]), fill=colour, width=w)
        draw.line(px([(cx - 1.6, cy + 1.0), (cx + 1.6, cy + 1.0)]), fill=colour, width=w)
        draw.polygon(px([(cx - 1.6, cy - 2.7), (cx + 1.6, cy - 2.7), (cx, cy - 0.3)]), outline=colour, width=w)
    elif kind == 8:
        draw.polygon(px([(cx - 2.4, cy + 2.0), (cx + 2.4, cy + 2.0), (cx, cy - 2.4)]), fill=colour)
    elif kind == 9:
        for dx in (-1.4, 0.0, 1.4):
            draw.line(px([(cx + dx, cy - 2.2), (cx + dx, cy + 2.2)]), fill=colour, width=w)
    elif kind == 10:
        draw.arc(box(2.4, 2.4), 200, 320, fill=colour, width=w)
        draw.ellipse([(cx + 1.2) * U, (cy - 2.6) * U, (cx + 2.6) * U, (cy - 1.2) * U], fill=colour)
    else:
        draw.pieslice(box(2.6, 2.2), 0, 180, outline=colour, width=w)
        draw.line(px([(cx - 2.6, cy), (cx + 2.6, cy)]), fill=colour, width=w)


def relief(rng):
    """One painted register: two figures, a cartouche and columns of signs between banded borders."""
    image = Image.new("RGB", (BIG, BIG), SAND)
    draw = ImageDraw.Draw(image)
    for top in (0.0, 92.5):
        draw.rectangle([0, top * U, BIG, (top + 7.5) * U], fill=WHITE)
        for k in range(20):
            colour = (RED, TURQ, OCHRE, BLUE)[k % 4]
            draw.rectangle([(k * 5 + 0.5) * U, (top + 1.2) * U, (k * 5 + 4.5) * U, (top + 6.3) * U], fill=colour)
        draw.line([(0, (top + 0.4) * U), (BIG, (top + 0.4) * U)], fill=DARK, width=round(0.5 * U))
        draw.line([(0, (top + 7.1) * U), (BIG, (top + 7.1) * U)], fill=DARK, width=round(0.5 * U))
    figure(draw, 25, 91, "offering")
    figure(draw, 76, 91, "praise")
    # A cartouche of invented signs, with two short columns under it.
    draw.rounded_rectangle([44 * U, 13 * U, 56 * U, 51 * U], radius=5.5 * U, outline=RED, width=round(1.0 * U))
    draw.line(px([(42.5, 52.6), (57.5, 52.6)]), fill=RED, width=round(1.2 * U))
    palette = (OCHRE, TURQ, RED, BLUE)
    for k in range(5):
        sign(draw, int(rng.integers(12)), 50, 18.6 + k * 6.8, palette[k % 4])
    for col, x in enumerate((46.3, 53.7)):
        for k in range(5):
            sign(draw, int(rng.integers(12)), x, 59 + k * 6.6, palette[(k + col) % 4])
    for col, x in enumerate((5.5, 94.5)):
        for k in range(12):
            sign(draw, int(rng.integers(12)), x, 13.5 + k * 6.6, palette[(k + col * 2) % 4])
        draw.line(px([(x + (4.0 if col == 0 else -4.0), 9.5), (x + (4.0 if col == 0 else -4.0), 90.5)]), fill=DARK, width=round(0.35 * U))
    paint = shrink(image)
    # Sunk relief: every painted shape catches light on its lower edge and shade under its upper one.
    ground = np.array(SAND, np.float32) / 255
    cut = soft(np.clip(np.abs(paint - ground).sum(axis=2) * 4, 0, 1), 1.2)
    emboss = np.roll(cut, 3, axis=0) - np.roll(cut, -3, axis=0)
    wear = cloud(rng, 14)
    paint = paint + (ground - paint) * (0.06 + 0.30 * wear)[..., None] * cut[..., None]
    stone = paint * grain(rng)[..., None] * (1 - 0.30 * emboss[..., None])
    # One block joint down the tile edge.
    stone[:, :3] *= 0.62
    stone[:, 3:6] *= 1.10
    save("relief.jpg", stone[::-1])


def ashlar(rng):
    """Big dressed blocks: two courses per tile, joints broken from course to course."""
    tone = grain(rng)
    half = SIZE // 2
    for course in range(2):
        shift = 0 if course == 0 else half
        rows = slice(course * half, (course + 1) * half)
        tone[rows] *= 0.96 + 0.08 * rng.random()
        tone[course * half:course * half + 4] *= 0.55
        tone[course * half + 4:course * half + 8] *= 1.10
        cols = [(shift + d) % SIZE for d in range(4)]
        tone[rows][:, cols] *= 0.55
        tone[rows][:, [(shift + 4 + d) % SIZE for d in range(3)]] *= 1.10
    # Chisel pocks.
    pocks = soft((rng.random((SIZE, SIZE)) > 0.9985).astype(np.float32), 1.6) * 9
    tone *= 1 - np.clip(pocks, 0, 0.3)
    save("ashlar.jpg", (0.76 * tone)[..., None] * np.array([1.0, 0.87, 0.64]))


def frieze(rng):
    """The band under the ceiling: a row of pointed knot-leaves standing on coloured lines, plain
    banding above. Only its lower half shows on the side walls, under the architraves."""
    image = Image.new("RGB", (BIG, BIG), SAND)
    draw = ImageDraw.Draw(image)
    draw.rectangle([0, 6 * U, BIG, 44 * U], fill=WHITE)
    for top, tall, colour in ((6, 2.2, DARK), (12, 5, BLUE), (20, 3, OCHRE), (26, 5, RED), (34, 3, OCHRE), (40, 2.2, DARK)):
        draw.rectangle([0, top * U, BIG, (top + tall) * U], fill=colour)
    draw.rectangle([0, 46 * U, BIG, 95 * U], fill=WHITE)
    for k in range(8):
        cx = (k + 0.5) * 12.5
        colour = (BLUE, RED, TURQ, RED)[k % 4]
        draw.polygon(px([(cx - 3.2, 90), (cx - 4.6, 74), (cx - 3.0, 62), (cx, 49), (cx + 3.0, 62), (cx + 4.6, 74), (cx + 3.2, 90)]), fill=colour)
        draw.polygon(px([(cx - 1.1, 86), (cx - 1.6, 74), (cx, 58), (cx + 1.6, 74), (cx + 1.1, 86)]), fill=WHITE)
        draw.ellipse([(cx - 3.0) * U, (80.5) * U, (cx + 3.0) * U, (86.5) * U], fill=OCHRE, outline=DARK, width=round(0.4 * U))
        draw.rectangle([(cx - 4.2) * U, 88.5 * U, (cx + 4.2) * U, 91 * U], fill=OCHRE)
    for top, tall, colour in ((44.6, 1.6, DARK), (91, 2.2, DARK), (93.2, 3.0, RED), (96.2, 1.4, DARK)):
        draw.rectangle([0, top * U, BIG, (top + tall) * U], fill=colour)
    paint = shrink(image)
    ground = np.array(SAND, np.float32) / 255
    wear = cloud(rng, 16)
    paint = paint + (ground - paint) * (0.08 + 0.26 * wear)[..., None]
    save("frieze.jpg", (paint * grain(rng)[..., None])[::-1])


def ceiling(rng):
    """Deep blue slabs sown with gold five-pointed stars in staggered rows."""
    image = Image.new("RGB", (BIG, BIG), (32, 52, 132))
    draw = ImageDraw.Draw(image)
    for row in range(4):
        for col in range(4):
            cx, cy = (col * 25 + (18.75 if row % 2 else 6.25)) * U, (row * 25 + 12.5) * U
            points = []
            for k in range(10):
                r = (6.6 if k % 2 == 0 else 2.2) * U
                a = -math.pi / 2 + k * math.pi / 5
                points.append((cx + r * math.cos(a), cy + r * math.sin(a)))
            draw.polygon(points, fill=(236, 190, 78))
            draw.ellipse([cx - 1.0 * U, cy - 1.0 * U, cx + 1.0 * U, cy + 1.0 * U], fill=(176, 84, 40))
    paint = shrink(image)
    wear = cloud(rng, 30)
    grit = rng.random((SIZE, SIZE))
    paint *= (0.86 + 0.22 * wear + 0.08 * (grit - 0.5))[..., None]
    # The slab joint runs along one tile edge.
    paint[:, :4] *= 0.5
    save("ceiling.jpg", paint)


if __name__ == "__main__":
    rng = np.random.default_rng(23)
    relief(rng)
    ashlar(rng)
    frieze(rng)
    ceiling(rng)
    print("SKIN TEXTURES", sorted(p.name for p in OUT.glob("*.jpg")))
