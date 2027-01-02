"""Takes the mould-like dots out of the cloth walls of a finished house-light map.

Rays that slip through the gaps between wall panels leave dark and light dots in the bake. The dot filter in
light_atlas.py only knows single dots on an even surround; where they stand close together they stayed, and
in the headset two corners of the Grand hall looked mouldy (2027-01-01). This works on the flat faces of the cloth
panels alone, read from the model, and mends a face with good light of the same face. Shadow lines, lamps and
everything that is not wall cloth are left alone. light_atlas.py runs it on every install.

python tools/cinema/clean_wall_specks.py <cinema.glb> <cinema_light.jpg> [--out file] [--dry]
"""
import argparse
import collections
import json
import struct

import numpy as np
from PIL import Image, ImageDraw
from scipy import ndimage as nd

CLOTH = 'HallFabric'        # and HallFabricDeep
GREY = np.array([.30, .59, .11], np.float32)
NARROW = 14                 # texels; the sides of the panels and the slats between them
DOT, SPAN = 40, 9           # the largest thing that still counts as a dot
LIGHT = 6                   # a light dot is never larger than this
LAMP, POOL = 'Sconce', 1.8  # cloth within this many metres of a wall lamp shows its pool of light and is not touched
PLAIN = .18                 # this far off its surround a dot on a narrow side is seen from the seats


def triangles(path):
    """Of the wall cloth: corners on the light map (n, 3, 2), in metres (n, 3, 3), and normals. And the wall lamps."""
    data = open(path, 'rb').read()
    length = struct.unpack('<I', data[12:16])[0]
    tree = json.loads(data[20:20 + length]); body = 28 + length

    def read(index, width, kind):
        a = tree['accessors'][index]; view = tree['bufferViews'][a['bufferView']]; size = np.dtype(kind).itemsize * width
        start = body + view.get('byteOffset', 0) + a.get('byteOffset', 0); stride = view.get('byteStride', size)
        raw = np.frombuffer(data, np.uint8, stride * (a['count'] - 1) + size, start)
        rows = np.lib.stride_tricks.as_strided(raw, (a['count'], size), (stride, 1))
        return np.ascontiguousarray(rows).view(kind).reshape(a['count'], width)

    corners, places, normals, lamps = [], [], [], [np.zeros((0, 3), np.float32)]
    for mesh in tree['meshes']:
        for part in mesh['primitives']:
            name = tree['materials'][part['material']]['name'] if 'material' in part else ''
            if name.startswith(LAMP): lamps.append(read(part['attributes']['POSITION'], 3, '<f4'))
            if not name.startswith(CLOTH): continue
            if 'TEXCOORD_1' not in part['attributes']: continue
            order = read(part['indices'], 1, {5123: '<u2', 5125: '<u4'}[tree['accessors'][part['indices']]['componentType']]).ravel().astype(int)
            at = read(part['attributes']['POSITION'], 3, '<f4')[order].reshape(-1, 3, 3)
            normal = np.cross(at[:, 1] - at[:, 0], at[:, 2] - at[:, 0]); size = np.linalg.norm(normal, axis=1)
            solid = size > 1e-8
            corners.append(read(part['attributes']['TEXCOORD_1'], 2, '<f4')[order].reshape(-1, 3, 2)[solid]); places.append(at[solid]); normals.append((normal / np.maximum(size, 1e-9)[:, None])[solid])
    return np.concatenate(corners), np.concatenate(places), np.concatenate(normals), np.concatenate(lamps)


def faces(corners, normals):
    """Triangles that share a corner on the map and face the same way are one flat face."""
    parent = list(range(len(corners)))

    def top(i):
        while parent[i] != i: parent[i] = parent[parent[i]]; i = parent[i]
        return i

    seen = {}
    for i, (corner, normal) in enumerate(zip(np.round(corners, 5), np.round(normals, 2) + 0.)):
        for point in corner:
            key = (*point, *normal); other = seen.setdefault(key, i)
            if other != i: parent[top(i)] = top(other)
    groups = collections.defaultdict(list)
    for i in range(len(corners)): groups[top(i)].append(i)
    return list(groups.values())


def dots(odd, largest=DOT):
    """Keeps the small marks of a mask and counts them; a long or large one is a line or a shadow."""
    label, count = nd.label(odd, np.ones((3, 3)))
    if not count: return odd, 0
    size = np.bincount(label.ravel()); small = np.zeros(count + 1, bool)
    for i, box in enumerate(nd.find_objects(label), 1):
        small[i] = size[i] <= largest and max(box[0].stop - box[0].start, box[1].stop - box[1].start) <= SPAN
    return small[label], int(small.sum())


def mend(colour, inside, gone, sigma):
    weight = (inside & ~gone).astype(np.float32); total = nd.gaussian_filter(weight, sigma)
    for c in range(3):
        new = nd.gaussian_filter(colour[..., c] * weight, sigma) / np.maximum(total, 1e-6)
        colour[..., c] = np.where(gone & (total > 1e-3), new, colour[..., c])


def along(colour, inside, free, lines):
    """Each line along axis 1 against its own level, so a shadow that runs with the edge stays.
    Dark marks only. Counts the ones that stand out plainly."""
    grey = colour @ GREY; filled = np.where(inside, grey, np.nan); marks = 0
    for y in lines:
        xs = np.flatnonzero(inside[y])
        if len(xs) < 16: continue
        row = filled[y, xs]; level = nd.gaussian_filter1d(nd.percentile_filter(row, 60, size=21, mode='nearest'), 2, mode='nearest')
        steep = 2.5 * np.abs(np.gradient(level)); odd = level - row > .07 * level + 1.5 + steep
        odd &= free[y, xs]
        label, count = nd.label(odd); size = np.bincount(label) if count else np.zeros(1, int)
        size[0] = 0; odd = (size[label] > 0) & (size[label] <= SPAN)
        if not odd.any(): continue
        plain = odd & (level - row > PLAIN * level + 3 + steep); marks += len(np.unique(label[plain]))
        good = ~nd.binary_dilation(odd)
        if good.sum() < 4: continue
        for c in range(3): colour[y, xs, c] = np.where(good, colour[y, xs, c], np.interp(xs, xs[good], colour[y, xs[good], c]))
    return marks


def clean(values, corners, places, normals, lamps):
    """values: (H, W, 3) float 0..255. Returns the new map, the mended faces and where texels may have changed."""
    size = np.array([values.shape[1], values.shape[0]]); out = values.copy(); groups = faces(corners, normals); shapes = []
    taken = Image.new('L', tuple(int(v) for v in size)); pen = ImageDraw.Draw(taken)
    for group in groups:
        points = corners[group] * size - .5
        for t in points: pen.polygon([tuple(p) for p in t], fill=1)
        shapes.append((points, places[group]))
    taken = np.asarray(taken) > 0; touched = np.zeros(taken.shape, bool); mended = []
    for points, place in shapes:
        low = np.maximum(np.floor(points.min((0, 1))).astype(int) - 3, 0); high = np.minimum(np.ceil(points.max((0, 1))).astype(int) + 4, size)
        mask = Image.new('L', tuple(int(v) for v in high - low)); pen = ImageDraw.Draw(mask)
        for t in points: pen.polygon([tuple(p - low) for p in t], fill=1)
        own = np.asarray(mask) > 0; ys, xs = np.nonzero(own)
        if len(ys) < 40: continue
        window = (slice(low[1], high[1]), slice(low[0], high[0]))
        # Filtered sampling reads a texel or two past the face: what nobody else owns there goes with it.
        inside = own | (nd.binary_dilation(own, iterations=2) & ~taken[window])
        before = out[window]; colour = before.copy(); grey = colour @ GREY
        if grey[own].mean() < 6: continue
        # A flat face lies evenly on the map, so three numbers a side tell where each texel is in the hall.
        flat = np.c_[points.reshape(-1, 2), np.ones(points.size // 2)]; fit = np.linalg.lstsq(flat, place.reshape(-1, 3), rcond=None)[0]
        gy, gx = np.mgrid[low[1]:high[1], low[0]:high[0]]; spot = np.stack([gx, gy, np.ones_like(gx)], -1) @ fit
        free = np.ones(own.shape, bool)
        for lamp in lamps: free &= np.linalg.norm(spot - lamp, axis=2) > POOL
        upright = np.ptp(ys) > np.ptp(xs); turn = (lambda a: a.swapaxes(0, 1)) if upright else (lambda a: a)
        short = min(np.ptp(ys), np.ptp(xs)) + 1
        if short < NARROW:
            view = turn(colour); marks = along(view, turn(inside), turn(free), range(view.shape[0]))
            if marks < 4: continue
        else:
            marks = 0
            for _ in range(2):
                grey = colour @ GREY; k = own.astype(np.float32)
                blur = lambda v, s: nd.gaussian_filter(v * k, s) / np.maximum(nd.gaussian_filter(k, s), 1e-3)
                level = blur(nd.percentile_filter(np.where(own, grey, blur(grey, 4)), 55, size=13), 2)
                # Across the edge of a lamp's light the level itself moves; that is no dot.
                steep = 2.5 * np.hypot(*np.gradient(level))
                limit = .07 * level + 1.5 + steep
                odd, count = dots(own & (level - grey > limit)); light, _ = dots(own & (grey - level > limit), LIGHT)
                odd = (odd | light) & free
                marks = max(marks, count)
                if marks < 5: break
                mend(colour, own, nd.binary_dilation(odd, np.ones((3, 3))) & own & free, 2.)
            if marks < 5: continue
            # The rim, where dots run together with the shadow of the gap.
            for flip in (False, True):
                view, shape, open_ = (colour.swapaxes(0, 1), inside.T, free.T) if flip else (colour, inside, free)
                rows = np.flatnonzero(shape.any(1)); along(view, shape, open_, [*rows[:6], *rows[-6:]])
        colour[~inside] = before[~inside]; changed = np.abs(colour - before).max(2) > .5
        out[window] = colour; touched[window] |= changed
        mended.append((marks, int(changed.sum()), *(int(v) for v in (*low, *high))))
    return out, mended, touched


def main():
    parser = argparse.ArgumentParser(); parser.add_argument('model'); parser.add_argument('map'); parser.add_argument('--out'); parser.add_argument('--dry', action='store_true')
    args = parser.parse_args(); image = Image.open(args.map); values = np.asarray(image.convert('RGB')).astype(np.float32)
    new, mended, touched = clean(values, *triangles(args.model))
    print('Wall specks: %d faces mended, %d texels (%.3f%%)' % (len(mended), touched.sum(), touched.mean() * 100), flush=True)
    for face in sorted(mended, reverse=True)[:12]: print('  dots %d texels %d at %d,%d-%d,%d' % face)
    if args.dry or not mended: return
    Image.fromarray(np.clip(new + .5, 0, 255).astype(np.uint8)).save(args.out or args.map, 'JPEG', quality=99, subsampling=0, optimize=True)


if __name__ == '__main__': main()
