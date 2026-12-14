"""Finish the staged Cycles light maps before Godot compresses them for VR.

Run only on the builders' untouched output. Reinstalling from the same bake
never filters a previously installed map. The sharp tiling scans, seat maps
and mesh UVs are deliberately left alone.
"""
import shutil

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


def install_light_maps(staging, destination):
    # High quality ASTC on the broad house washes. Trade unused resolution in
    # the mostly black off maps for endpoint precision without exceeding the
    # original 2048² + 2048² + 1024² ETC2 allocation, including mips.
    vhs = destination.name == 'vhs_cinema'
    for name, limit in [('cinema_light.jpg', 1920 if vhs else 1792),
                        ('cinema_light_off.jpg', 1280),
                        ('cinema_screen_light.jpg', 960 if vhs else 1024)]:
        src, dst = staging / name, destination / name
        image = bpy.data.images.load(str(src), check_existing=False)
        try:
            image.colorspace_settings.name = 'Non-Color'
            width, height = image.size
            if width <= 4:
                shutil.copyfile(src, dst)
                continue
            rgba = np.empty((height, width, 4), dtype=np.float32)
            image.pixels.foreach_get(rgba.ravel())
            rgba[:, :, :3] = _smooth(rgba[:, :, :3], 4 if vhs else 2)
            image.pixels.foreach_set(rgba.ravel())
            if width > limit:
                image.scale(limit, limit)
            image.filepath_raw = str(dst)
            image.file_format = 'JPEG'
            image.save(quality=99)
        finally:
            bpy.data.images.remove(image)
        print('Installed cinema light map', dst, flush=True)
