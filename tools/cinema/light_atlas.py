"""Finish the staged Cycles light maps before Godot compresses them for VR.

Run only on the builders' untouched output. Reinstalling from the same bake
never filters a previously installed map. The sharp tiling scans, seat maps
and mesh UVs are deliberately left alone.
"""
import shutil
import subprocess
import time
from pathlib import Path

import bpy
import numpy as np


def _smooth(values, radius):
    # Separable edge-aware à trous filter in perceptual space. Attenuate
    # speckles in bounces without averaging across chart borders, timber
    # shadow lines, or the brightly lit edges of the folded acoustic panels.
    for step in (1, 2, 4):
        if step > radius:
            break
        for axis in (0, 1):
            total = values * 2
            weight = np.full(values.shape[:2], 2., dtype=np.float32)
            for offset in (-step, step):
                other = np.roll(values, offset, axis=axis)
                diff = np.max(np.abs(values - other), axis=2)
                # Less tolerance in the dark, where a few codes can separate
                # an aisle light or screen reflection from a black recess.
                width = (.020 + .11 * np.maximum(values, other).max(axis=2)) / step ** .4
                w = 1. / (1. + (diff / width) ** 4)
                edge = slice(0, step) if offset > 0 else slice(-step, None)
                w.swapaxes(0, axis)[edge] = 0
                total += other * w[:, :, None]
                weight += w
            values = total / weight[:, :, None]
    return values


def _without_specks(values):
    """Single rays that found a crack leave dark dots on an even wall. Only a dot with an even
    surround goes; anything with a neighbour of its own kind is a line or an edge and stays."""
    reach, block = 2, 256
    offsets = [(j, i) for j in range(-reach, reach + 1) for i in range(-reach, reach + 1)]
    values = np.array(values, dtype=np.float32)
    grey = np.pad(values @ np.array([.30, .59, .11], np.float32), reach, mode='edge')
    full = np.pad(values, ((reach, reach), (reach, reach), (0, 0)), mode='edge')
    h, w = values.shape[:2]
    count = 0
    for top in range(0, h, block):
        rows = min(block, h - top)
        near = np.stack([grey[top + reach + j:top + reach + j + rows, reach + i:reach + i + w] for j, i in offsets])
        own = near[len(offsets) // 2].copy()
        ranked = np.sort(near, axis=0)
        low, middle, high = ranked[5], ranked[12], ranked[19]
        even = .10 * middle + .010
        alike = (np.abs(near - middle) > even).sum(0)
        ys, xs = np.nonzero((np.abs(own - middle) > even) & (alike <= 4) & (high - low < even))
        if len(ys):
            around = np.stack([full[top + reach + j + ys, reach + i + xs] for j, i in offsets])
            values[top + ys, xs] = np.median(around, axis=0)
        count += len(ys)
    print('Specks taken out of the light map:', count, flush=True)
    return values


def place(source, target):
    """Copies a finished file into the app. Another program reading the old one can hold it for
    a moment, and that must not cost a whole bake."""
    for attempt in range(40):
        try:
            shutil.copyfile(source, target)
            return
        except OSError:
            if attempt == 39: raise
            time.sleep(3)


# What the walls a film lights hand on to floors and corners the bake's few bounces leave black, in
# units of the screen map. It is let in only as far as the house light gets, so the gaps between
# slats and the undersides of folds stay dark; an even share of it turned them into printed board.
FILM_GLOW = {'grand_cinema': .045, 'scope_cinema': .09, 'studio_cinema': .09}


def _add_film_glow(screen, house, glow):
    """Both maps (H, W, 3) in 0..1 sRGB; the house map may be larger."""
    decode = lambda v: np.where(v <= .04045, v / 12.92, ((v + .055) / 1.055) ** 2.4)
    encode = lambda v: np.where(v <= .0031308, v * 12.92, 1.055 * np.maximum(v, 1e-9) ** (1 / 2.4) - .055)
    step = house.shape[0] // screen.shape[0]
    h, w = screen.shape[:2]
    lit = decode(house[:h * step, :w * step]).reshape(h, step, w, step, 3).mean((1, 3)) @ np.array([.30, .59, .11])
    usual = float(np.median(lit[lit > .01]))
    # Past the usual level it keeps rising a little, so the sides of a folded panel stay apart.
    reached = .10 + .90 * np.clip(lit / usual, 0, 1.6) ** .75
    return encode(np.clip(decode(screen) + (glow * reached)[..., None], 0, 1)).astype(np.float32)


def install_light_maps(staging, destination, only=()):
    # High quality ASTC on the broad house washes. Trade unused resolution in
    # the mostly black off maps for endpoint precision without exceeding the
    # original 2048² + 2048² + 1024² ETC2 allocation, including mips.
    vhs = destination.name == 'vhs_cinema'
    grand = destination.name == 'grand_cinema'    # ten times the wall; it keeps its 4K bake
    for name, limit in [('cinema_light.jpg', 4096 if grand else 1920 if vhs else 1792),
                        ('cinema_light_off.jpg', 4096 if grand else 1280),
                        ('cinema_screen_light.jpg', 2048 if grand else 960 if vhs else 1024)]:
        if only and name not in only: continue
        src, dst = staging / name, destination / name
        image = bpy.data.images.load(str(src), check_existing=False)
        try:
            image.colorspace_settings.name = 'Non-Color'
            width, height = image.size
            if width <= 4:
                place(src, dst)
                continue
            rgba = np.empty((height, width, 4), dtype=np.float32)
            image.pixels.foreach_get(rgba.ravel())
            rgba[:, :, :3] = _smooth(_without_specks(rgba[:, :, :3]), 4 if vhs or grand else 2)
            if name == 'cinema_light.jpg':
                house = rgba[:, :, :3].copy()
                glow = staging / 'cinema_glow_light.jpg'   # lamps that must not brighten a film are left out of it
                if grand and not only and glow.exists():
                    lit = bpy.data.images.load(str(glow), check_existing=False); lit.colorspace_settings.name = 'Non-Color'
                    values = np.empty((lit.size[1], lit.size[0], 4), dtype=np.float32); lit.pixels.foreach_get(values.ravel())
                    house = _smooth(_without_specks(values[:, :, :3]), 4); bpy.data.images.remove(lit)
            if name == 'cinema_screen_light.jpg' and destination.name in FILM_GLOW:
                rgba[:, :, :3] = _add_film_glow(rgba[:, :, :3], house, FILM_GLOW[destination.name])
            image.pixels.foreach_set(rgba.ravel())
            if width > limit:
                image.scale(limit, limit)
            ready = staging / ('installed_' + name)
            image.filepath_raw = str(ready)
            image.file_format = 'JPEG'
            image.save(quality=99)
            if grand and name == 'cinema_light.jpg':
                # Dots too close together for _without_specks, on the wall cloth of two corners.
                subprocess.run([shutil.which('python') or shutil.which('python3'), str(Path(__file__).with_name('clean_wall_specks.py')),
                                str(staging / 'cinema.glb'), str(ready)], check=True)
            place(ready, dst)
        finally:
            bpy.data.images.remove(image)
        print('Installed cinema light map', dst, flush=True)
