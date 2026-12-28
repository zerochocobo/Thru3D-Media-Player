"""Settles the chairs' covers over their stuffing, so folds and puckers are formed instead of drawn.

Each cushion of lounge_seat.py starts as its smooth drawn form. The cover is cut a little larger
than that form, held along its sewn lines and pushed out by the stuffing; the surplus gathers by
itself into the puckers along a seam and the slack folds of a used seat. Deterministic.

python tools/cinema/seat_cloth.py <style>      (needs numba and SciPy; runs outside Blender)
"""
import math
import sys

import numpy as np
from numba import njit

SPACING = 0.0032


@njit(cache=True, fastmath=True)
def _normals(x, n):
    h, w = x.shape[:2]
    for j in range(h):
        a, b = max(0, j - 1), min(h - 1, j + 1)
        for i in range(w):
            c, d = max(0, i - 1), min(w - 1, i + 1)
            ux, uy, uz = x[j, d, 0] - x[j, c, 0], x[j, d, 1] - x[j, c, 1], x[j, d, 2] - x[j, c, 2]
            vx, vy, vz = x[b, i, 0] - x[a, i, 0], x[b, i, 1] - x[a, i, 1], x[b, i, 2] - x[a, i, 2]
            p, q, r = uy * vz - uz * vy, uz * vx - ux * vz, ux * vy - uy * vx
            s = 1.0 / max(1e-12, math.sqrt(p * p + q * q + r * r))
            n[j, i, 0], n[j, i, 1], n[j, i, 2] = p * s, q * s, r * s


@njit(cache=True, fastmath=True)
def _spring(x, free, rest, dj, di, stiff, only_short):
    h, w = x.shape[:2]
    for j in range(h):
        l = j + dj
        if l >= h: break
        for i in range(w):
            k = i + di
            if k < 0 or k >= w: continue
            a, b = free[j, i], free[l, k]
            total = a + b
            if total <= 0: continue
            dx, dy, dz = x[l, k, 0] - x[j, i, 0], x[l, k, 1] - x[j, i, 1], x[l, k, 2] - x[j, i, 2]
            length = math.sqrt(dx * dx + dy * dy + dz * dz) + 1e-12
            off = length - rest[j, i]
            if only_short and off > 0: continue
            s = stiff * off / length / total
            x[j, i, 0] += a * s * dx; x[j, i, 1] += a * s * dy; x[j, i, 2] += a * s * dz
            x[l, k, 0] -= b * s * dx; x[l, k, 1] -= b * s * dy; x[l, k, 2] -= b * s * dz


@njit(cache=True, fastmath=True)
def _settle(x, base, up, free, rests, sign, press, sink, lift, hug, shear, bend, steps):
    h, w = x.shape[:2]
    v = np.zeros_like(x); n = np.zeros_like(x); old = np.zeros_like(x)
    for step in range(steps):
        _normals(x, n)
        fade = 1.0 if step < steps * 3 // 4 else 0.5
        for j in range(h):
            for i in range(w):
                for c in range(3):
                    old[j, i, c] = x[j, i, c]
                    v[j, i, c] = v[j, i, c] * 0.93 + sign * press[j, i] * n[j, i, c] * fade
                    x[j, i, c] += v[j, i, c] * free[j, i]
        for _ in range(3):
            _spring(x, free, rests[0], 0, 1, 1.0, False)
            _spring(x, free, rests[1], 1, 0, 1.0, False)
            _spring(x, free, rests[2], 1, 1, shear, False)
            _spring(x, free, rests[3], 1, -1, shear, False)
            _spring(x, free, rests[4], 0, 3, bend, True)
            _spring(x, free, rests[5], 3, 0, bend, True)
        for j in range(h):
            for i in range(w):
                d = 0.0
                for c in range(3): d += (x[j, i, c] - base[j, i, c]) * up[j, i, c]
                push = 0.0
                if d < -sink[j, i]: push = (-sink[j, i] - d) * 0.35
                elif d > lift[j, i]: push = (lift[j, i] - d) * 0.35
                else: push = -hug * d
                g = free[j, i]
                for c in range(3):
                    x[j, i, c] += push * up[j, i, c] * g
                    x[j, i, c] = base[j, i, c] * (1 - g) + x[j, i, c] * g if g < 0.999 else x[j, i, c]
                    v[j, i, c] = x[j, i, c] - old[j, i, c]
    return x


def smooth_noise(shape, size, seed):
    """Noise in about -1..1 whose features are `size` grid cells wide."""
    from scipy.ndimage import gaussian_filter
    field = gaussian_filter(np.random.default_rng(seed).standard_normal(shape), size * .42, mode="reflect")
    return field / (field.std() * 1.8)


def settle(base, hold, ease_u, ease_v, sign=1.0, press=2.0e-5, sink=.003, lift=.014, hug=.012, shear=.35, bend=.06, steps=380, seed=1, line=None):
    """`base` (V, U, 3); `hold` 0..1 pins the sewn lines; `ease_*` is surplus cloth as a fraction."""
    base = np.ascontiguousarray(base, dtype=np.float64)
    shape = base.shape[:2]
    full = lambda a: np.ascontiguousarray(np.broadcast_to(np.asarray(a, dtype=np.float64), shape))
    hold, ease_u, ease_v = full(hold).copy(), full(ease_u), full(ease_v)
    up = np.zeros_like(base); _normals(base, up); up *= sign
    # Where a rounded corner folds to a line there is no cloth to move.
    du, dv = np.gradient(base, axis=1), np.gradient(base, axis=0)
    area = np.linalg.norm(np.cross(du, dv), axis=-1)
    from scipy.ndimage import binary_dilation
    thin = binary_dilation(area < .05 * np.median(area), iterations=2)
    hold[thin] = 1
    hold[:2] = hold[-2:] = 1; hold[:, :2] = hold[:, -2:] = 1

    def rest(dj, di, ease):
        r = np.zeros(shape)
        a = base[:shape[0] - dj, max(0, -di):shape[1] - max(0, di)]
        b = base[dj:, max(0, di):shape[1] + min(0, di)]
        e = ease[:shape[0] - dj, max(0, -di):shape[1] - max(0, di)]
        r[:shape[0] - dj, max(0, -di):shape[1] - max(0, di)] = np.linalg.norm(b - a, axis=-1) * (1 + e)
        return r
    mean = (ease_u + ease_v) / 2
    rests = np.stack([rest(0, 1, ease_u), rest(1, 0, ease_v), rest(1, 1, mean), rest(1, -1, mean), rest(0, 3, ease_u * .6), rest(3, 0, ease_v * .6)])
    x = base + up * (smooth_noise(shape, 4, seed) * .00035 + smooth_noise(shape, 9, seed + 1) * .0005)[..., None]
    free = 1 - hold
    x = np.where(free[..., None] <= 0, base, x)
    x = _settle(np.ascontiguousarray(x), base, up, free, rests, float(sign), full(press), full(sink), full(lift), hug, shear, bend, steps)
    # Hide is thick: nothing in it turns sharper than a few millimetres.
    from scipy.ndimage import gaussian_filter
    moved = x - base
    moved = np.stack([gaussian_filter(moved[..., c], .8, mode="nearest") for c in range(3)], -1)
    # The thread holds a line, not a row of grid points: a slanted seam would run in steps.
    if line is not None: moved *= (1 - np.exp(-(np.asarray(line) / .0062) ** 2))[..., None]
    return base + moved


def _covers(L, style):
    """For each cushion: distance to its sewn lines, surplus cloth across and along, and stuffing."""
    s = L.STYLES[style]
    layout = s["layout"]
    leather = dict(press=5e-6, hug=.0006, bend=.30, lift=.009)
    # Mohair is thicker and softer than hide: fewer, rounder folds.
    kind = leather if s["cover"] == "leather" else dict(press=7e-6, hug=.0006, bend=.55, lift=.009)
    full = 1.0 if s["cover"] == "leather" else .55

    def patchy(shape, seed):
        """A cover puckers in some places and lies smooth in others."""
        return .22 + 1.05 * (smooth_noise(shape, 22, seed) * .8 + .35).clip(0, 1.25)

    def cushion(x, y, u, v):
        side = np.abs(np.abs(x) - L.CUSHION_SEAM)
        line = np.minimum(side, np.where(np.abs(x) < L.CUSHION_SEAM, np.abs(y - .205), 9))
        near = np.exp(-line / .020) * patchy(x.shape, 31) * full
        used = smooth_noise(x.shape, 46, 5).clip(0, 1.5) * np.exp(-((y - .03) / .16) ** 2)
        return line, .003 + .040 * near, .003 + .047 * near + .015 * used, kind

    def back(x, y, u, v):
        side = np.abs(np.abs(x) - L.BACK_SEAM)
        _, d = L.quilting(layout, x, y, L.BACK_SEAM, .01)
        line = np.minimum(side, np.where(np.abs(x) < L.BACK_SEAM, d, 9))
        near = np.exp(-line / .020) * patchy(x.shape, 32) * full
        patches = smooth_noise(x.shape, 34, 21).clip(0, 1.4)
        across, along = {"channels": (.006, .014 + .055 * near), "ribs": (.007 + .020 * near + .016 * patches, .003 + .05 * near),
                         "diamonds": (.010 + .03 * near, .012 + .045 * near)}[layout]
        return line, across, along, kind

    def head(x, y, u, v):
        line = np.abs(np.abs(x) - .198 - .045 * (y / .11))
        if style == "studio": line = np.minimum(line, np.where(np.abs(x) < .2, np.abs(y - .012), 9))
        # Stretched tight over the foam: it only gathers right at the seams. Surplus across its width
        # would stand up in even ridges from top to bottom, like corrugated iron.
        near = np.exp(-line / .013) * patchy(x.shape, 33) * full
        slack = smooth_noise(x.shape, 40, 9).clip(0, 1.5) * full
        return line, -.006 + .008 * near, -.002 + .030 * near + .004 * slack, kind

    def legrest(x, y, u, v):
        near = np.exp(-np.abs(y) / .022) * patchy(x.shape, 34)
        return np.abs(y), .004 + .020 * near, .004 + .01 * near, leather

    def pad(x, y, u, v):
        if style == "vhs":
            turned = np.hypot(L._turn(2 * u - 1, L.ARM_HALF[0], L.ARM_R[0], L.ARM_R[1], L.ARM_RISE)[2],
                              L._turn(2 * v - 1, L.ARM_HALF[1], L.ARM_R[2], L.ARM_R[3], L.ARM_RISE)[2])
            line = np.abs((math.pi / 2 - turned) * .090 - .020)
        else: line = np.abs(L.pad_seam(u, v)[0])
        near = np.exp(-line / .020) * patchy(x.shape, 35)
        slack = smooth_noise(x.shape, 34, 13).clip(0, 1.5)
        return line, .003 + .020 * near, .003 + .022 * near + .006 * slack, leather

    def shell(x, y, u, v):
        line = np.abs(L.shell_panel(-x, y))
        line = np.minimum(line, np.where((np.abs(x) < .22) & (y < .29) & (y > -.3), np.abs(y - .085), 9))
        near = np.exp(-line / .018) * patchy(x.shape, 36)
        # The surround is stretched over its frame; only the soft panel gives.
        line = np.where(L.shell_panel(-x, y) > .003, 0, line)
        return line, .003 + .030 * near, .003 + .034 * near, leather
    return {"cushion": cushion, "back": back, "head": head, "legrest": legrest, "pad": pad, "shell": shell}


def _calm(base, settled, line, spread=.022, sigma=.017):
    """Keeps the folds at the seams and irons the open middle, where a wide flat span would
    otherwise buckle into a row of equal ridges. The bulge of the stuffing stays."""
    from scipy.ndimage import gaussian_filter1d
    moved = settled - base
    near = np.exp(-(line / spread) ** 2)[..., None]
    even = moved
    for axis in (0, 1): even = gaussian_filter1d(even, sigma / SPACING, axis=axis, mode="nearest")
    return (base + near * moved + (1 - near) * even).astype(np.float32)


def deck_mesh(L):
    """The console's board: strips round its rolled edge, then a flat field up to both cup holes."""
    from scipy.spatial import Delaunay
    mid, half = (L.DECK_REAR + L.DECK_FRONT) / 2, (L.DECK_FRONT - L.DECK_REAR) / 2

    def ring(inset):
        out = []
        for sx, sy in ((1, 1), (-1, 1), (-1, -1), (1, -1)):
            r, n = (L.DECK_CORNER, 8) if sy > 0 else (.020, 3)
            for i in (range(n + 1) if sx * sy > 0 else range(n, -1, -1)):
                a = math.pi / 2 * i / n
                out.append((sx * (L.DECK_HALF - r + (r - inset) * math.cos(a)), mid + sy * (half - r + (r - inset) * math.sin(a))))
        return out
    rings = [ring(inset) for inset in (0, .0009, .0024, L.DECK_ROLL)]
    n = len(rings[0])
    points = [q for each in rings for q in each]
    faces = [(k * n + i, k * n + (i + 1) % n, (k + 1) * n + (i + 1) % n, (k + 1) * n + i) for k in range(3) for i in range(n)]
    faces = [f for a, b, c, d in faces for f in ((a, b, c), (a, c, d))]
    field = list(range(3 * n, 4 * n))
    # The hole's own edge lies in the dark under the metal flange. A second ring just outside it
    # keeps that dark from spreading over the board.
    for side in (-1, 1):
        for radius in (L.CUP_HOLE, .0545):
            field += range(len(points), len(points) + 48)
            points += [(side * L.CUP_X + radius * math.cos(a), L.CUP_Y + radius * math.sin(a)) for a in np.arange(48) * math.pi / 24]
    points, field = np.array(points), np.array(field)
    flat = field[Delaunay(points[field]).simplices]
    middle = points[flat].mean(1)
    keep = np.ones(len(flat), bool)
    for side in (-1, 1): keep &= np.hypot(middle[:, 0] - side * L.CUP_X, middle[:, 1] - L.CUP_Y) > L.CUP_HOLE * math.cos(math.pi / 48) - 1e-6
    faces = np.array(faces + [tuple(f) for f in flat[keep]])
    a, b, c = (points[faces[:, k]] for k in range(3))
    area = (b[:, 0] - a[:, 0]) * (c[:, 1] - a[:, 1]) - (b[:, 1] - a[:, 1]) * (c[:, 0] - a[:, 0])
    faces = np.where((area > 0)[:, None], faces, faces[:, ::-1])
    return points, faces[np.abs(area) > 1e-10]


def drape(L, style):
    """Settles every cover of this style; unchanged ones come from the last run."""
    import hashlib
    import os
    path = L.cloth_path(style)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    old = dict(np.load(path)) if os.path.exists(path) else {}
    with open(__file__, "rb") as f: source = f.read()
    result, jobs = {}, []
    covers = _covers(L, style)
    for chart in L.charts(style):
        if chart.key not in covers: continue
        nu, nv = int(chart.size[0] / SPACING), int(chart.size[1] / SPACING)
        u, v = np.meshgrid(np.linspace(0, 1, nu), np.linspace(0, 1, nv))
        base = chart.drawn(u, v)
        along = np.linalg.norm(np.diff(base, axis=1, append=base[:, -1:]), axis=-1), np.linalg.norm(np.diff(base, axis=0, append=base[-1:]), axis=-1)
        sx, sy = np.cumsum(along[0], axis=1), np.cumsum(along[1], axis=0)
        x, y = L.chart_plane(chart, u, v, base, sx - sx[:, [nu // 2]], sy - sy[nv // 2])
        line, eu, ev, kind = covers[chart.key](x, y, u, v)
        sign = L._outward(chart)
        stamp = hashlib.sha1(source + base.tobytes() + np.asarray(line).tobytes()).hexdigest()
        if str(old.get("_" + chart.key)) == stamp: result[chart.key] = old[chart.key]
        else:
            result[chart.key] = settle(base, np.exp(-(line / .0034) ** 2), eu, ev, sign=sign, seed=17, line=line, **kind).astype(np.float32)
            if chart.key == "head": result[chart.key] = _calm(base, result[chart.key], line)
            # A rib's folds start at its seams and die away on the crest; left alone they met there in a zigzag.
            if chart.key == "back" and L.STYLES[style]["layout"] == "ribs": result[chart.key] = _calm(base, result[chart.key], line, spread=.015, sigma=.012)
        result["_" + chart.key] = np.array(stamp)
    if style != "vhs": result["deck_points"], result["deck_faces"] = deck_mesh(L)
    np.savez_compressed(path, **result)


if __name__ == "__main__":
    import os
    sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
    import lounge_seat
    drape(lounge_seat, sys.argv[1])
