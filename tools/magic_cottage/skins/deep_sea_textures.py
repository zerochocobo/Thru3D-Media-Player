"""Surface textures for the deep-sea skin: riveted plate, mahogany, chevron parquet and damask.
Writes build/magic-cottage-design/skins/deep_sea/*.jpg for pack_workshop.gd."""
from pathlib import Path

import numpy as np
from PIL import Image

ROOT = Path(__file__).resolve().parents[3]
OUT = ROOT / "build/magic-cottage-design/skins/deep_sea"
WOOD = ROOT / "app/godot/environments/private_beach/wood_table_001_diff_2k.jpg"
SIZE = 1024
rng = np.random.default_rng(23)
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


def relief(height, strength):
    """Shade a height map as if lit from the upper left."""
    dx = np.roll(height, -1, 1) - np.roll(height, 1, 1)
    dy = np.roll(height, -1, 0) - np.roll(height, 1, 0)
    return 1 - strength * (dx + dy)


def plate():
    """Painted iron plates, two to the tile each way, butted on a lap strip and riveted along it."""
    cell = SIZE // 2
    ex, ey = X % cell, Y % cell
    height = np.zeros((SIZE, SIZE), np.float32)
    strap = np.zeros((SIZE, SIZE), np.float32)
    pitch = cell / 6
    for near, far in ((ex, ey), (ey, ex)):
        off = np.minimum(near, cell - near)
        strap = np.maximum(strap, np.clip((40 - off) / 3, 0, 1))
        d = np.hypot(off - 20, far % pitch - pitch / 2)
        height += np.sqrt(np.clip(1 - (d / 14.0) ** 2, 0, 1)) * 8.0
    height += strap * 3.0
    paint = 0.60 + (cloud(90) - 0.5) * 0.16 + (cloud(2, 30, np.pi / 2) - 0.5) * 0.14 + (cloud(1.2) - 0.5) * 0.08
    groove = np.clip(1 - np.minimum(np.minimum(ex, cell - ex), np.minimum(ey, cell - ey)) / 5.0, 0, 1)
    shade = paint * (0.90 + 0.36 * strap) * (1 - 0.75 * groove) * relief(height, 0.20)
    save("rock.jpg", shade[..., None] * np.array([0.98, 1.0, 1.0]))


def mahogany():
    with Image.open(WOOD) as im:
        scan = np.asarray(im.convert("L").resize((SIZE, SIZE), Image.Resampling.LANCZOS), np.float32) / 255
    lum = np.clip(0.58 + (scan - scan.mean()) / scan.std() * 0.15, 0.12, 1)
    save("oak.jpg", lum[..., None] * np.array([1.0, 0.90, 0.84]))


def parquet():
    """Chevron parquet: blocks a quarter tile long, laid point to point."""
    half, width = SIZE // 4, SIZE // 16
    xm = X % (2 * half)
    rising = xm < half
    slant = Y + np.where(rising, half - xm, xm - half)
    course = (slant // width).astype(int) % 16
    column = (X // half).astype(int) % 4
    tone = rng.uniform(0.66, 1.16, (16, 4)).astype(np.float32)[course, column]
    grain = np.where(rising, cloud(40, 1.3, -np.pi / 4), cloud(40, 1.3, np.pi / 4))
    seam = np.minimum(np.minimum(slant % width, width - slant % width) * 0.7071, np.minimum(X % half, half - X % half))
    wood = (0.64 + (grain - 0.5) * 0.20 + (cloud(50) - 0.5) * 0.06) * tone
    wood *= 0.30 + 0.70 * np.clip((seam - 0.6) / 1.8, 0, 1)
    save("floor.jpg", wood[..., None] * np.array([1.0, 0.94, 0.86]))


def damask():
    """A half-drop damask: a slender palmette in each ogee, two tones of whatever the tint is."""
    cell = SIZE // 4
    u, v = X / cell % 1, Y / (cell * 2) % 1
    best = np.full((SIZE, SIZE), 9.0, np.float32)
    px, py = np.zeros_like(best), np.zeros_like(best)
    for cx, cy in ((0, 0), (1, 0), (0, 1), (1, 1), (0.5, 0.5)):
        dx, dy = u - cx, v - cy
        d = np.abs(dx) + np.abs(dy)
        closer = d < best
        best, px, py = np.where(closer, d, best), np.where(closer, dx, px), np.where(closer, dy, py)
    # The ogee's sides bow in and out, so the cells read as pointed ovals rather than diamonds.
    bowed = best + 0.035 * np.cos(4 * np.pi * py)
    figure = (bowed > 0.455) & (bowed < 0.485)
    r, a = np.hypot(px * 1.9, py), np.arctan2(px * 1.9, -py)
    figure |= (r < 0.30 * (0.22 + 0.78 * np.abs(np.cos(3.5 * a)) ** 2.2)) & (r > 0.045)
    figure |= np.hypot(px * 1.9, py) < 0.026
    figure |= (np.abs(r - 0.36) < 0.012) & (np.abs(np.sin(7 * a)) > 0.45)
    fx, fy = np.fft.fftfreq(SIZE)[None, :], np.fft.fftfreq(SIZE)[:, None]
    soft = np.fft.ifft2(np.fft.fft2(figure.astype(np.float32)) * np.exp(-2 * np.pi ** 2 * 1.3 ** 2 * (fx ** 2 + fy ** 2))).real
    weave = 0.025 * np.sin(X * np.pi / 2) * np.sin(Y * np.pi / 2) + (cloud(1.0) - 0.5) * 0.08 + (cloud(40) - 0.5) * 0.08
    cloth = 0.44 + 0.36 * soft + weave
    save("fabric.jpg", cloth[..., None] * np.array([1.0, 1.0, 1.0]))


if __name__ == "__main__":
    plate()
    mahogany()
    parquet()
    damask()
    print("SKIN TEXTURES", sorted(p.name for p in OUT.glob("*.jpg")))
