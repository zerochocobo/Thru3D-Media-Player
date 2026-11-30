"""Surface textures for the captain's-cabin skin: hull strakes, deck planks, oak and a painted
chequer floorcloth. Writes build/magic-cottage-design/skins/captains_cabin/*.jpg for pack_workshop.gd."""
from pathlib import Path

import numpy as np
from PIL import Image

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
    kernel = np.exp(-2 * np.pi ** 2 * ((along * fu) ** 2 + (across * fv) ** 2))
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


def floorcloth():
    """Painted canvas in a diamond chequer of cream and bottle green, scuffed where it is walked on."""
    pitch = SIZE // 4
    a, b = (X + Y) / pitch, (X - Y) / pitch
    dark = ((np.floor(a) + np.floor(b)) % 2) > 0.5
    line = np.minimum(np.minimum(a % 1, 1 - a % 1), np.minimum(b % 1, 1 - b % 1)) * pitch
    wear = 0.80 + 0.36 * cloud(60) + (cloud(1.0) - 0.5) * 0.10 + 0.03 * np.sin(X * np.pi / 3) * np.sin(Y * np.pi / 3)
    cream, green = np.array([0.74, 0.68, 0.52]), np.array([0.17, 0.27, 0.23])
    paint = np.where(dark[..., None], green, cream) * wear[..., None]
    # A fine line is ruled just inside every cream square.
    ruled = (~dark) & (np.abs(line - 14) < 1.6)
    paint = np.where(ruled[..., None], paint * 0.55 + green * 0.45, paint)
    save("fabric.jpg", paint)


if __name__ == "__main__":
    hull()
    deck()
    oak()
    floorcloth()
    print("SKIN TEXTURES", sorted(p.name for p in OUT.glob("*.jpg")))
