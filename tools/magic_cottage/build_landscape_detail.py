"""Generate repeatable, seamless scalar fields for the outdoor material. No input art."""
from pathlib import Path
import numpy as np
from PIL import Image
from scipy.ndimage import map_coordinates

path = Path(__file__).resolve().parents[2] / "app/godot/environments/magic_cottage/vistas"
n = 2048
rng = np.random.default_rng(731913)
y, x = np.indices((n, n), dtype="f") / n

def field(w, h, u=x, v=y):
    knots = rng.standard_normal((h, w), dtype=np.float32)
    return map_coordinates(knots, (v*h, u*w), order=3, mode="grid-wrap")

def detail(scale, u=x, v=y, squish=1):
    return sum(.68**i * field(scale << i, (scale*squish) << i, u, v) for i in range(6))

def byte(a):
    return np.clip(127.5 + 43 * (a-a.mean()) / a.std(), 0, 255).astype("uint8")

# A warped cirrus sheet, a field of ridged strata with eroded edges and a canopy
# of irregular sunlit clusters. The last two carry directional relief as well.
u = x + .017 * detail(4)
v = y + .012 * detail(4, y, x)
cloud = detail(4, u, v, 2) + .25 * detail(16, u, v, 3)
height = -abs(detail(6, u, v, 2)) + .39*detail(21, u, y)
stone = .15*height + np.roll(height, 2, axis=0) - np.roll(height, -1, axis=1)
buds = np.maximum(-.65, detail(15, u, v) - .61 * abs(field(132, 98, u, v)))
leaf = .44*buds + buds - np.roll(buds, (3, 4), axis=(0, 1))
path.mkdir(exist_ok=True)
Image.fromarray(np.stack([byte(f) for f in (cloud, stone, leaf)], axis=-1)).save(path / "relief.png")
