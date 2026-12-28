"""The finest surface texture of the things within reach, tiled over the baked maps.

near_grain.png: 512 pixels over 10.24 cm. RG is the slope of finished leather's pebble, BA the
slope of a short pile or fine cast plastic. 0.5 is flat; the shader scales the rest.
python tools/cinema/near_grain.py
"""
import os

import numpy as np
from PIL import Image
from scipy.ndimage import gaussian_filter
from scipy.spatial import cKDTree

SIZE, METRES = 512, .1024
HERE = os.path.dirname(os.path.abspath(__file__))


def pebble(rng, cell, squash=1.0):
    """Domed cells between fine creases, wrapping at the edges."""
    n = int((METRES / cell) ** 2)
    # Relaxed scatter: hide has no two pores on top of each other, and no grid either.
    points = rng.random((n, 2))
    for _ in range(3):
        tiled = np.concatenate([points + (i, j) for i in (-1, 0, 1) for j in (-1, 0, 1)])
        d, k = cKDTree(tiled).query(points, k=7)
        away = points[:, None] - tiled[k[:, 1:]]
        points = (points + (away / np.maximum(d[:, 1:, None], 1e-6) * np.maximum(0, 1.05 * cell / METRES - d[:, 1:, None])).mean(1) * .8) % 1
    tiled = np.concatenate([points + (i, j) for i in (-1, 0, 1) for j in (-1, 0, 1)])
    g = (np.arange(SIZE) + .5) / SIZE
    x, y = np.meshgrid(g, g)
    d, _ = cKDTree(tiled * (1, squash)).query(np.stack([x.ravel(), y.ravel() * squash], -1), k=2)
    gap = ((d[:, 1] - d[:, 0]) / (cell / METRES)).reshape(SIZE, SIZE)
    return 1 - np.exp(-(gap / .16) ** 1.3)


def soft(rng, cells):
    field = gaussian_filter(rng.standard_normal((SIZE, SIZE)), cells, mode="wrap")
    return field / field.std()


def slope(height):
    """Rise over run of a height in metres."""
    step = METRES / SIZE
    return (np.roll(height, -1, 1) - np.roll(height, 1, 1)) / (2 * step), (np.roll(height, -1, 0) - np.roll(height, 1, 0)) / (2 * step)


if __name__ == "__main__":
    rng = np.random.default_rng(41)
    depth = 1 + .35 * soft(rng, 34).clip(-1.5, 1.5)
    leather = pebble(rng, .00125) * .000055 * depth + pebble(rng, .0034) * .000045 + soft(rng, 1.1) * .0000028
    leather = gaussian_filter(leather, .7, mode="wrap")
    streak = gaussian_filter(rng.standard_normal((SIZE, SIZE)), (2.6, .75), mode="wrap")
    pile = streak / streak.std() * .000030 + soft(rng, 2.2) * .000030 + soft(rng, 7) * .000040
    channels = [*slope(leather), *slope(pile)]
    print("slopes", [round(float(np.percentile(np.abs(c), 98)), 3) for c in channels])
    image = np.stack([np.clip(c / .5, -1, 1) * .5 + .5 for c in channels], -1)
    out = os.path.join(HERE, "..", "..", "app", "godot", "environments", "cinema_materials", "near_grain.png")
    Image.fromarray((image * 255 + .5).astype(np.uint8), "RGBA").save(out)
