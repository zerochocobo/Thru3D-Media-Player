"""Original cut-pile cinema carpets, tileable: thousands of leaning tufts and a quiet pattern a
shade away from the ground, one design per hall.
python tools/cinema/weave_carpet.py
Writes sample/textures/carpet_color.jpg (big screen) and <hall>/carpet_color.jpg for the others.
Each hall dyes its own (FINISH_TINTS)."""
import json
from pathlib import Path

import numpy as np
from PIL import Image
from scipy.ndimage import gaussian_filter
from scipy.spatial import cKDTree

TEXTURES = Path(__file__).resolve().parent / "sample" / "textures"
SIZE, TILE, TUFT = 1024, 0.80, .0021


def smooth(rng, cells):
    field = gaussian_filter(rng.standard_normal((SIZE, SIZE)), cells, mode="wrap")
    return field / field.std()


def soft_step(a, b, t):
    t = np.clip((t - a) / (b - a), 0, 1)
    return t * t * (3 - 2 * t)


def sweep(x, y):
    """Long interlocking waves, as woven for big foyers."""
    out = np.zeros_like(x)
    for k, (phase, width) in enumerate([(0.0, .070), (.28, .030), (.61, .046)]):
        line = (y - phase - .085 * np.sin(2 * np.pi * (x + phase)) - .030 * np.sin(4 * np.pi * x + 6 * phase)) % 1
        out = np.maximum(out, 1 - soft_step(width / 2 - .004, width / 2 + .004, np.abs(line - .5)))
    return out


def striae(x, y):
    """Broken fine stripes towards the screen."""
    rng = np.random.default_rng(3)
    n = 40
    column = np.floor(x * n).astype(int) % n
    start, length, tone = rng.random(n), rng.uniform(.25, .75, n), rng.choice([0, .45, .8, 1], n)
    run = (y - start[column]) % 1
    edge = np.abs(x * n % 1 - .5)
    return tone[column] * (run < length[column]) * (1 - soft_step(.34, .42, edge))


def trellis(x, y):
    """A wide diamond lattice with a small stud where it crosses."""
    p, q = (2 * (x + y)) % 1, (2 * (x - y)) % 1
    p, q = np.minimum(p, 1 - p), np.minimum(q, 1 - q)
    line = 1 - soft_step(.016, .026, np.minimum(p, q))
    return np.maximum(line * .75, 1 - soft_step(.055, .068, p + q))


def weave(pattern, contrast, seed):
    rng = np.random.default_rng(seed)
    grid = (np.arange(SIZE) + .5) / SIZE
    x, y = np.meshgrid(grid, grid)
    # Tufts stand in rows but none stands straight.
    n = int(TILE / TUFT)
    gx, gy = np.meshgrid(np.arange(n), np.arange(n))
    points = np.stack([(gx + .5 * (gy % 2)).ravel(), gy.ravel()], -1) + rng.normal(0, .26, (n * n, 2))
    points = points / n % 1
    tone = (1 + rng.normal(0, .15, n * n)) * (1 + contrast * pattern(points[:, 0], points[:, 1]))
    tiled = np.concatenate([points + (i, j) for i in (-1, 0, 1) for j in (-1, 0, 1)])
    keep = ((tiled > -.01) & (tiled < 1.01)).all(1)
    lean = np.stack([smooth(rng, 60), smooth(rng, 60)], -1) * .00055
    d, k = cKDTree(tiled[keep]).query(np.stack([x, y], -1).reshape(-1, 2) + lean.reshape(-1, 2), k=2, workers=4)
    which = np.tile(np.arange(n * n), 9)[keep][k]
    # Cut ends are matt and nearly level; only a little shade gathers between them.
    gap = (d[:, 1] - d[:, 0]) * n
    value = tone[which[:, 0]] * (.80 + .20 * np.clip(gap / .5, 0, 1))
    value = value.reshape(SIZE, SIZE) * (1 + .10 * rng.standard_normal((SIZE, SIZE)).clip(-2, 2))
    value = gaussian_filter(value, .62, mode="wrap")
    # Footsteps and the vacuum leave the pile lying one way here, the other way there.
    trodden = np.tanh(smooth(rng, 62) * 1.3) * .07 + smooth(rng, 150) * .035
    return value * (1 + trodden)


if __name__ == "__main__":
    info = TEXTURES / "sources.json"
    data = json.loads(info.read_text())
    target = np.array(data["carpet"]["target_linear_rgb"])
    for hall, pattern, contrast, seed in (("", sweep, .15, 21), ("scope", striae, .22, 22), ("studio", trellis, .19, 23)):
        value = weave(pattern, contrast, seed)
        linear = np.clip(value / value.mean(), 0, 6)[..., None] * target
        srgb = np.where(linear <= .0031308, linear * 12.92, 1.055 * np.maximum(linear, 1e-9) ** (1 / 2.4) - .055)
        folder = TEXTURES / hall
        folder.mkdir(exist_ok=True)
        Image.fromarray((np.clip(srgb, 0, 1) * 255 + .5).astype(np.uint8)).save(folder / "carpet_color.jpg", quality=93, subsampling=0)
        print("carpet", hall or "grand", srgb.mean((0, 1)).round(3))
    data["carpet"] = {"source": "tools/cinema/weave_carpet.py", "license": "Original work", "tile_metres": TILE, "target_linear_rgb": target.tolist()}
    info.write_text(json.dumps(data, indent=2) + "\n")
