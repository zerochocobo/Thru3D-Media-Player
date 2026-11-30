"""Surface textures for the tree house skin, all drawn here.
Writes build/magic-cottage-design/skins/tree_house/*.jpg for pack_workshop.gd:
bark for the living boughs, planks with the grain running up the walls and along the floor,
shingles with the grain running down the roof slope, and a rush weave for the mat and cushions."""
from pathlib import Path

import numpy as np
from PIL import Image

ROOT = Path(__file__).resolve().parents[3]
OUT = ROOT / "build/magic-cottage-design/skins/tree_house"
SIZE = 1024


def save(name, rgb):
    OUT.mkdir(parents=True, exist_ok=True)
    Image.fromarray((np.clip(rgb, 0, 1) * 255).round().astype(np.uint8)).save(OUT / name, quality=88)


def soft(field, radius):
    """Gaussian blur through the spectrum: it wraps at the edges, so the texture tiles.
    A (rx, ry) radius smears along one axis for grain."""
    rx, ry = radius if isinstance(radius, tuple) else (radius, radius)
    fy, fx = np.fft.fftfreq(field.shape[0])[:, None], np.fft.fftfreq(field.shape[1])[None, :]
    kernel = np.exp(-2 * np.pi ** 2 * ((fx * rx) ** 2 + (fy * ry) ** 2))
    return np.fft.ifft2(np.fft.fft2(field) * kernel).real.astype(np.float32)


def spread(field):
    return (field - field.min()) / (field.max() - field.min())


def planks(rng):
    """Sawn timber: long grain along V with darker growth lines, a few knots and weather stains."""
    grain = spread(soft(rng.random((SIZE, SIZE)), (1.1, 34)))
    fine = spread(soft(rng.random((SIZE, SIZE)), (0.6, 9)))
    stain = spread(soft(rng.random((SIZE, SIZE)), (30, 90)))
    lines = 0.5 + 0.5 * np.sin(grain * 38)
    wood = 0.60 + (grain - 0.5) * 0.30 + (fine - 0.5) * 0.16 - lines ** 6 * 0.14 + (stain - 0.5) * 0.22
    y, x = np.mgrid[0:SIZE, 0:SIZE]
    for _ in range(7):
        cx, cy, size = rng.integers(0, SIZE), rng.integers(0, SIZE), rng.uniform(9, 20)
        dx = np.minimum(abs(x - cx), SIZE - abs(x - cx))
        dy = np.minimum(abs(y - cy), SIZE - abs(y - cy)) * 0.45
        knot = np.exp(-(dx * dx + dy * dy) / (2 * size * size))
        wood = wood * (1 - 0.55 * knot) + 0.10 * np.sin(np.hypot(dx, dy) * 0.9) * knot
    return wood[..., None] * np.array([1.03, 1.0, 0.94])


def bark(rng):
    """Deeply furrowed plates, a little taller than wide, with moss in the sheltered cracks."""
    cells = spread(soft(rng.random((SIZE, SIZE)), (5, 15)))
    ridge = 1 - np.abs(cells - 0.5) * 2
    furrow = np.clip((ridge - 0.80) * 6, 0, 1)
    rough = spread(soft(rng.random((SIZE, SIZE)), (1.2, 3)))
    patch = spread(soft(rng.random((SIZE, SIZE)), 46))
    tone = 0.58 + (rough - 0.5) * 0.30 + (patch - 0.5) * 0.24 - furrow * 0.36
    rgb = tone[..., None] * np.array([1.04, 1.0, 0.93])
    moss = np.clip((patch - 0.60) * 4, 0, 1) * (0.4 + 0.6 * furrow) * 0.55
    return rgb * (1 - moss[..., None]) + moss[..., None] * np.array([0.40, 0.58, 0.24])


def weave(rng):
    """Plaited rush: strands pass over and under each other in a two-by-two basket pattern."""
    y, x = np.mgrid[0:SIZE, 0:SIZE]
    cell = 32
    over = ((x // cell + y // cell) % 2).astype(np.float32)
    across = 0.5 + 0.5 * np.cos((y % cell) / cell * 2 * np.pi)
    along = 0.5 + 0.5 * np.cos((x % cell) / cell * 2 * np.pi)
    strand = np.where(over > 0, 1 - across * 0.55, 1 - along * 0.55)
    fibre = np.where(over > 0, spread(soft(rng.random((SIZE, SIZE)), (5, 0.5))), spread(soft(rng.random((SIZE, SIZE)), (0.5, 5))))
    tone = 0.36 + strand * 0.40 + (fibre - 0.5) * 0.22
    return tone[..., None] * np.array([1.02, 1.0, 0.95])


def tree_house():
    rng = np.random.default_rng(23)
    timber = planks(rng)
    save("planks.jpg", timber)
    weathered = np.rot90(planks(rng)).copy()
    grey = weathered.mean(axis=2, keepdims=True)
    save("shingle.jpg", weathered * 0.6 + grey * 0.4)
    save("bark.jpg", bark(rng))
    save("weave.jpg", weave(rng))


if __name__ == "__main__":
    tree_house()
    print("SKIN TEXTURES", sorted(p.name for p in OUT.glob("*.jpg")))
