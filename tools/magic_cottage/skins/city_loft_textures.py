"""Surface textures for the city loft skin: board-formed concrete, pale oak boards, a patterned
rug and a boucle weave. Writes build/magic-cottage-design/skins/city_loft/*.jpg for pack_workshop.gd."""
from pathlib import Path

import numpy as np
from PIL import Image

ROOT = Path(__file__).resolve().parents[3]
OUT = ROOT / "build/magic-cottage-design/skins/city_loft"
SIZE = 1024


def save(name, rgb):
    OUT.mkdir(parents=True, exist_ok=True)
    Image.fromarray((np.clip(rgb, 0, 1) * 255).round().astype(np.uint8)).save(OUT / name, quality=90)


def soft(noise, radius):
    """Gaussian-blurred noise that still tiles (the blur runs in the frequency domain, in floats,
    so a stretched result has no banding). radius is one number or (across, down) in pixels."""
    rx, ry = radius if isinstance(radius, tuple) else (radius, radius)
    fx, fy = np.fft.fftfreq(SIZE)[None, :], np.fft.fftfreq(SIZE)[:, None]
    kernel = np.exp(-2 * np.pi ** 2 * ((rx * fx) ** 2 + (ry * fy) ** 2))
    return np.real(np.fft.ifft2(np.fft.fft2(noise) * kernel)).astype(np.float32)


def stretch(field):
    return (field - field.min()) / (field.max() - field.min())


def concrete(rng):
    """Concrete cast against boards: eight courses a tile with a fine fin between them, faint
    grain along the boards, shallow tie holes; even in tone at room scale."""
    y, x = np.mgrid[0:SIZE, 0:SIZE]
    course = SIZE // 8
    row = y // course
    cloud = stretch(soft(rng.random((SIZE, SIZE)), 60))
    grain = stretch(soft(rng.random((SIZE, SIZE)), (26, 0.8)))
    fine = rng.random((SIZE, SIZE))
    board = rng.random(8)[row % 8]
    tone = 0.70 + (cloud - 0.5) * 0.025 + (grain - 0.5) * 0.11 + (board - 0.5) * 0.075 + (fine - 0.5) * 0.045
    edge = y % course
    tone = np.where(edge < 2, tone * 0.70, np.where(edge < 4, tone * 1.06, tone))
    for cx in (SIZE // 4, 3 * SIZE // 4):
        for cy in (course * 2, course * 6):
            d = np.hypot(x - cx, y - cy - course // 2)
            tone = np.where(d < 8, tone * (0.62 + 0.047 * d), tone)
    return tone[..., None] * np.array([1.0, 1.0, 0.99])


def boards(rng):
    """Pale oak floorboards running along the room: eight boards a tile, each its own shade,
    long grain, staggered butt joints."""
    y, x = np.mgrid[0:SIZE, 0:SIZE]
    width = SIZE // 8
    plank = x // width
    shade = (rng.random(8) - 0.5)[plank]
    grain = stretch(soft(rng.random((SIZE, SIZE)), (0.9, 30)))
    figure = stretch(soft(rng.random((SIZE, SIZE)), (5, 60)))
    tone = 0.70 + shade * 0.16 + (grain - 0.5) * 0.26 + (figure - 0.5) * 0.14
    tone = np.where(x % width < 2, tone * 0.55, tone)
    joint = rng.integers(0, SIZE, 8)[plank]
    tone = np.where(np.abs(y - joint) < 1.5, tone * 0.55, tone)
    warm = np.array([1.0, 0.95, 0.86])
    return tone[..., None] * warm


def rug(rng):
    """A flat-woven rug: one striped ribbon wandering in quarter turns over a cream ground.
    Every cell of 0.28 m holds two quarter circles about opposite corners, and every ribbon crosses
    a cell edge at its middle with the same stripes either way, so the pattern runs unbroken across
    cells and across the texture's own edges in both directions."""
    y, x = np.mgrid[0:SIZE, 0:SIZE]
    cells = 4
    cell = SIZE // cells
    fx, fy = (x % cell + 0.5) / cell, (y % cell + 0.5) / cell
    turned = (rng.random((cells, cells)) < 0.5)[(y // cell) % cells, (x // cell) % cells]
    fx = np.where(turned, 1 - fx, fx)
    # Distance from the ribbon's centre line: arcs of radius half a cell about two opposite corners.
    off = np.minimum(np.abs(np.hypot(fx, fy) - 0.5), np.abs(np.hypot(1 - fx, 1 - fy) - 0.5))
    cream = np.array([0.86, 0.82, 0.73])
    rust, teal, mustard = np.array([0.72, 0.42, 0.26]), np.array([0.36, 0.52, 0.53]), np.array([0.82, 0.68, 0.38])
    rgb = np.empty((SIZE, SIZE, 3), np.float32)
    rgb[:] = cream
    rgb[off < 0.185] = teal
    rgb[off < 0.135] = cream
    rgb[off < 0.105] = rust
    rgb[off < 0.030] = mustard
    weave = 0.5 + 0.5 * np.sin(x * np.pi / 4) * np.sin(y * np.pi / 4)
    nubs = stretch(soft(rng.random((SIZE, SIZE)), 1.6))
    return rgb * (0.96 + (weave[..., None] - 0.5) * 0.10 + (nubs[..., None] - 0.5) * 0.20)


def boucle(rng):
    """A nubby upholstery weave, near neutral so the tint decides the colour."""
    y, x = np.mgrid[0:SIZE, 0:SIZE]
    weave = 0.5 + 0.25 * np.sin(x * np.pi / 4) * np.sin(y * np.pi / 4) + 0.25 * np.sin((x + y) * np.pi / 8)
    nubs = stretch(soft(rng.random((SIZE, SIZE)), 2.2))
    slub = stretch(soft(rng.random((SIZE, SIZE)), (18, 1.2)))
    tone = 0.74 + (weave - 0.5) * 0.12 + (nubs - 0.5) * 0.22 + (slub - 0.5) * 0.08
    return np.repeat(tone[..., None], 3, axis=2)


if __name__ == "__main__":
    rng = np.random.default_rng(29)
    save("concrete.jpg", concrete(rng))
    save("boards.jpg", boards(rng))
    save("rug.jpg", rug(rng))
    save("boucle.jpg", boucle(rng))
    print("SKIN TEXTURES", sorted(p.name for p in OUT.glob("*.jpg")))
