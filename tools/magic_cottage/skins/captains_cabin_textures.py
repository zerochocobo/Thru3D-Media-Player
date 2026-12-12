"""Curved stern gallery finishes and the captain's hand-inked sea chart."""

from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parents[3]
OUT = ROOT / "build/magic-cottage-design/skins/captains_cabin"
WOOD = ROOT / "app/godot/environments/private_beach/wood_table_001_diff_2k.jpg"
SIZE = 1024
rng = np.random.default_rng(41)
Y, X = np.mgrid[0:SIZE, 0:SIZE].astype(np.float32)


def save(name, rgb):
    OUT.mkdir(parents=True, exist_ok=True)
    Image.fromarray((np.clip(rgb, 0, 1) * 255).round().astype(np.uint8)).save(OUT / name, quality=90)


def cloud(along, across=None, angle=0.0):
    """Seamless noise in 0..1, smoothed by a Gaussian that may be longer one way than the other."""
    across = along if across is None else across
    fx, fy = np.meshgrid(np.fft.fftfreq(SIZE), np.fft.fftfreq(SIZE))
    fu, fv = fx * np.cos(angle) + fy * np.sin(angle), -fx * np.sin(angle) + fy * np.cos(angle)
    kernel = np.exp(-2 * np.pi**2 * ((along * fu) ** 2 + (across * fv) ** 2))
    field = np.fft.ifft2(np.fft.fft2(rng.standard_normal((SIZE, SIZE))) * kernel).real
    return np.clip(0.5 + field / field.std() * 0.2, 0, 1).astype(np.float32)


def planks(count, seam, run, cross):
    """Boards running along `run` (pixel coordinate), `count` of them across the tile, with butt
    joints, a dark seam between neighbours and a pair of treenails beside each butt."""
    width = SIZE / count
    row = (cross // width).astype(int) % count
    tone = rng.uniform(0.80, 1.14, count).astype(np.float32)[row]
    butt = rng.uniform(0, SIZE, count).astype(np.float32)[row]
    gap = np.abs((run - butt + SIZE / 2) % SIZE - SIZE / 2)
    edge = np.minimum(cross % width, width - cross % width)
    joint = np.minimum(np.clip((edge - seam * 0.3) / seam, 0, 1), np.clip((gap - 0.5) / 2.0, 0, 1))
    worn = np.clip(edge / (seam * 5), 0, 1)
    nails = np.hypot(gap - 22, np.abs(cross % width - width / 2) - width * 0.24)
    wood = tone * (0.86 + 0.14 * worn) * joint
    return wood * (0.55 + 0.45 * np.clip((nails - 4.5) / 2.5, 0, 1))


def hull():
    """Strakes of the ship's side, six to the tile, running fore and aft (texture U)."""
    grain = cloud(46, 1.2, 0.0)
    wood = (0.66 + (grain - 0.5) * 0.30 + (cloud(70) - 0.5) * 0.12) * planks(6, 4.0, X, Y)
    save("wall.jpg", wood[..., None] * np.array([1.0, 0.95, 0.88]))


def deck():
    """Deck planks, eight to the tile, running fore and aft (texture V), payed with pitch."""
    grain = cloud(46, 1.2, np.pi / 2)
    wood = (0.68 + (grain - 0.5) * 0.26 + (cloud(70) - 0.5) * 0.12) * planks(8, 5.0, Y, X)
    save("floor.jpg", wood[..., None] * np.array([1.0, 0.96, 0.90]))


def oak():
    with Image.open(WOOD) as im:
        scan = np.asarray(im.convert("L").resize((SIZE, SIZE), Image.Resampling.LANCZOS), np.float32) / 255
    lum = np.clip(0.60 + (scan - scan.mean()) / scan.std() * 0.13, 0.15, 1)
    save("oak.jpg", lum[..., None] * np.array([1.0, 0.93, 0.84]))


def chart():
    """A rhumb chart on vellum. The tilted drawing board spans one world-UV tile."""
    paper = Image.new("RGB", (SIZE, SIZE), (225, 204, 157))
    pen = ImageDraw.Draw(paper)
    for x in range(55, 990, 65):
        pen.line((x, 38, x, 986), (159, 146, 104), 1)
        pen.line((38, x, 986, x), (159, 146, 104), 1)
    # Soundings and tinted shorelines of a fictitious archipelago.
    for x, y, rx, ry in ((261, 185, 190, 97), (746, 542, 142, 288), (554, 766, 48, 103), (246, 660, 74, 116), (439, 236, 83, 38), (499, 828, 20, 32)):
        coast = []
        for a in np.arange(0, np.pi * 2, 0.064):
            r = 1 + 0.18 * np.sin(5 * a) + 0.075 * np.cos(8 * a) + rng.uniform(-0.10, 0.13)
            coast.append((x + rx * r * np.sin(a), y + ry * r * np.cos(a)))
        pen.polygon(coast, (119, 143, 119), (54, 80, 76), 4)
        pen.line([(x + 0.86 * (u - x), y + 0.86 * (v - y)) for u, v in coast], (170, 172, 131), 5)
        for _ in range(15):
            px, py = x + rng.uniform(-0.5, 0.5) * rx, y + rng.uniform(-0.42, 0.42) * ry
            pen.line((px - 9, py + 6, px, py - 8, px + 9, py + 6), (78, 105, 92), 3)
    for x, y, r in ((373, 458, 135), (815, 161, 72)):
        for k in range(16):
            a = k * np.pi / 8
            pen.line((x, y, x + 860 * np.cos(a), y + 860 * np.sin(a)), (148, 102, 70), 2)
        for radius in (r * 0.68, r * 0.84, r):
            pen.ellipse((x - radius, y - radius, x + radius, y + radius), outline=(82, 62, 44), width=3)
        for k in range(16):
            a = k * np.pi / 8
            reach = r * (1 if k % 4 == 0 else 0.62 if k % 2 == 0 else 0.44)
            tip = (x + reach * np.cos(a), y + reach * np.sin(a))
            for side, colour in ((-1, (137, 54, 42)), (1, (60, 71, 71))):
                pen.polygon([(x, y), tip, (x + side * r * 0.085 * np.sin(a), y - side * r * 0.085 * np.cos(a))], colour)
    for inset in (25, 36):
        pen.rectangle((inset, inset, SIZE - inset, SIZE - inset), outline=(107, 69, 45), width=4)
    for i in range(12):
        pen.rectangle((92 + i * 28, 904, 120 + i * 28, 920), fill=(78, 61, 45) if i % 2 else (243, 221, 177))
    wear = 0.96 + 0.14 * cloud(39) + 0.11 * (cloud(1.2) - 0.5)
    save("fabric.jpg", np.asarray(paper, np.float32) / 255 * wear[..., None])


if __name__ == "__main__":
    hull()
    deck()
    oak()
    chart()
    print("SKIN TEXTURES", sorted(p.name for p in OUT.glob("*.jpg")))
