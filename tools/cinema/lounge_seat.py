"""VIP lounge chair for the three public halls: shape, upholstery and material maps
all come from the same parametric surfaces, so the light mesh, its normals, the
seams and the colour line up exactly without a high-to-low projection.

Blender axes (Z up, metres); origin on the floor under the seat centre line; the
chair faces +Y. Each chair carries the shared console on its -X side.

    maps = lounge_seat.paint("grand")            # numpy only
    obj  = lounge_seat.build("Seat", lod=0)      # inside Blender
    python tools/cinema/lounge_seat.py grand out # texture preview without Blender
"""
import math
import os
import sys

import numpy as np

PITCH = 0.90
SIZE = 2048
SHARP_ANGLE = math.radians(62)
UV_NAME = "UVMap"
PAD = 16                      # texels of overscan around every chart; small mip levels reach this far
RECLINE = math.radians(14.0)
CONSOLE_X = -0.45
HERE = os.path.dirname(os.path.abspath(__file__))
# Unit vector towards the house lights above and slightly ahead of a chair. The
# relief of seams and creases is lit from here in the colour map.
HOUSE = np.array([0.0, 0.42, 0.91])

SMOOTH = lambda e0, e1, x: (lambda t: t * t * (3 - 2 * t))(np.clip((x - e0) / (e1 - e0), 0, 1))


def lin(code):
    c = np.array([int(code[i:i + 2], 16) for i in (0, 2, 4)]) / 255.0
    return np.where(c <= 0.04045, c / 12.92, ((c + 0.055) / 1.055) ** 2.4)


# Each hall keeps its own character. "cover" is the seating fabric, "trim" the
# leather around it, "wood" tints the veneer scan, "metal" the bright work.
STYLES = {
    # Wine mohair, which the user asked to keep, with charcoal leather, smoked walnut and satin
    # nickel. With brown leather it looked retro, and so did cognac in the small hall.
    "grand": dict(cover="velvet", colour=lin("421319"), trim=lin("1d1c1c"), thread=lin("6d343a"), welt=lin("330e13"),
                  wood=lin("302822"), metal=lin("70706f"), layout="channels", cheek="wood", wing=.018),
    # Graphite leather, crossways automotive channels, satin aluminium.
    "scope": dict(cover="leather", colour=lin("28303a"), trim=lin("1f252d"), thread=lin("5f7488"), welt=lin("4b5968"),
                  wood=lin("2b3138"), metal=lin("6a7178"), layout="ribs", cheek="ribbed", wing=.034, hide=.472),
    # Champagne grey leather, diamond quilting, smoked oak and pale bronze.
    "studio": dict(cover="leather", colour=lin("433d37"), trim=lin("272422"), thread=lin("796e63"), welt=lin("38332e"),
                   wood=lin("393127"), metal=lin("857a69"), layout="diamonds", cheek="wood", wing=.012),
    # The cassette room: a worn oxblood club chair with teak and old gold.
    "vhs": dict(cover="leather", colour=lin("4a1c15"), trim=lin("2d1712"), thread=lin("85583f"), welt=lin("35120e"),
                wood=lin("5a4030"), metal=lin("7c6540"), layout="channels", cheek="wood", wing=.022),
}


# --------------------------------------------------------------------------
# Surfaces

def edge(s, half, r0, r1, rise):
    """Position and height along a cushion's profile: flat with a rounded end each side.
    `s` runs -1..1 by arc length; returns (position, 0..1 height)."""
    a0, a1 = 0.25 * math.pi * (r0 + rise), 0.25 * math.pi * (r1 + rise)
    flat = 2 * half - r0 - r1
    d = (s + 1) * 0.5 * (a0 + flat + a1)
    t0 = np.clip(1 - d / a0, 0, 1) * math.pi / 2
    t1 = np.clip((d - a0 - flat) / a1, 0, 1) * math.pi / 2
    x = -half + r0 - r0 * np.sin(t0) + np.clip(d - a0, 0, flat) + r1 * np.sin(t1)
    return x, np.cos(t0) * np.cos(t1)


def _turn(s, half, r0, r1, rise):
    """The same profile as `edge`, taken apart: where the rounded end starts, its signed
    radius, and the angle turned into it (0 on the flat, a right angle at the rim)."""
    a0, a1 = 0.25 * math.pi * (r0 + rise), 0.25 * math.pi * (r1 + rise)
    flat = 2 * half - r0 - r1
    d = (s + 1) * 0.5 * (a0 + flat + a1)
    t0 = np.clip(1 - d / a0, 0, 1) * math.pi / 2
    t1 = np.clip((d - a0 - flat) / a1, 0, 1) * math.pi / 2
    return -half + r0 + np.clip(d - a0, 0, flat), np.where(t0 > 0, -r0, r1), t0 + t1


def pillow(u, v, half, rise, r, corner, shape=None, crown=0.0, dome=0.0, boxed=False):
    """A stuffed panel on the plane: returns (x, y, h). `half` = (W, H); `r` =
    edge radii (left, right, low, high); `corner` = plan radii (low, high)."""
    w, l = half
    if boxed:
        x, hx = edge(2 * u - 1, w, r[0], r[1], rise)
        y, hy = edge(2 * v - 1, l, r[2], r[3], rise)
        lift = 1 - np.minimum(1, np.hypot(1 - hx, 1 - hy))
    else:
        # Both edges turn together at a corner, like stuffing under hide. Rounding each on
        # its own leaves a flat flap of cover sticking out where they meet.
        x, rx, tx = _turn(2 * u - 1, w, r[0], r[1], rise)
        y, ry, ty = _turn(2 * v - 1, l, r[2], r[3], rise)
        both = np.maximum(np.hypot(tx, ty), 1e-9)
        bend = np.minimum(both, math.pi / 2)
        x, y = x + rx * np.sin(bend) * tx / both, y + ry * np.sin(bend) * ty / both
        lift = np.cos(bend)
    low, high = corner
    over = np.where(y > 0, np.maximum(0, y - (l - high)), np.maximum(0, -y - (l - low)))
    rad = np.where(y > 0, high, low)
    x = x * (w - rad + np.sqrt(np.maximum(0, rad ** 2 - np.minimum(over, rad) ** 2))) / w
    h = rise * lift
    if dome: h = h + dome * lift * (1 - (x / w) ** 2) * (1 - (y / l) ** 2)
    if shape is not None: h = h + shape(x, y) * np.minimum(1, lift * 1.6)
    if crown: y = y - crown * (x / w) ** 2 * SMOOTH(0, l, y)
    return x, y, h


def stack(x, y, z):
    return np.stack(np.broadcast_arrays(x, y, z), axis=-1).astype(np.float64)


def frame(origin, up, normal):
    o, d, n = (np.array(k, dtype=float) for k in (origin, up, normal))
    return lambda x, y, h: np.array([1.0, 0, 0]) * np.asarray(x)[..., None] + o + d * np.asarray(y)[..., None] + n * np.asarray(h)[..., None]


UP = (0.0, -math.sin(RECLINE), math.cos(RECLINE))
OUT = (0.0, math.cos(RECLINE), math.sin(RECLINE))
BACK_AT, HEAD_AT = 0.211, 0.541     # middles of the back cushion and headrest along it
BACK_BASE = (0.0, -0.148, 0.430)     # where the back's plane meets the cushion


def on_back(along):
    return tuple(BACK_BASE[i] + UP[i] * along for i in range(3))


def creases(x, step, depth):
    """Stuffed tubes meeting in narrow valleys, their floor as wide as a folded hide allows."""
    return depth * ((np.sin(np.pi * x / step) ** 2 + .0045) ** .25 - 1)


CUSHION_SEAM = 0.196
BACK_SEAM = 0.190
CHANNEL = 2 * BACK_SEAM / 5
RIB = 0.0685
DIAMOND = 0.128


def quilting(layout, x, y, half, depth):
    """Relief of the central panel; returns (relief, distance to nearest stitch line)."""
    if layout == "channels":
        k = x + half
        d = np.abs((k + CHANNEL / 2) % CHANNEL - CHANNEL / 2)
        return creases(k, CHANNEL, depth), d
    if layout == "ribs":
        d = np.abs((y + RIB / 2) % RIB - RIB / 2)
        return creases(y, RIB, depth), d
    p, q = (x + y * 0.72), (x - y * 0.72)
    d = np.minimum(np.abs((p + DIAMOND / 2) % DIAMOND - DIAMOND / 2), np.abs((q + DIAMOND / 2) % DIAMOND - DIAMOND / 2)) * 0.81
    # A round floor to the valleys: a sharp one turns to steps on any grid that crosses it at a slant.
    a, b = (np.sqrt(np.sin(np.pi * t / DIAMOND) ** 2 + .012) for t in (p, q))
    puff = np.sqrt(a * b)
    return depth * 1.25 * (puff - 1), d


def along_quilting(layout, x, y):
    """Distance along whichever quilting line is nearest, counted from elsewhere on every line:
    puckers that sat level on all of them made the channels look like twisted rope."""
    if layout == "channels": return y + .173 * np.floor((x + BACK_SEAM) / CHANNEL + .5)
    if layout == "ribs": return x + .173 * np.floor(y / RIB + .5)
    off = lambda t: np.abs((t + DIAMOND / 2) % DIAMOND - DIAMOND / 2)
    return np.where(off(x + y * .72) < off(x - y * .72), x * .72 - y, x * .72 + y) * .81


def cushion_shape(layout):
    def shape(x, y):
        h = -0.013 * np.exp(-((y + 0.05) / 0.15) ** 2 - (x / 0.15) ** 2)      # where people sit
        h = h + 0.014 * SMOOTH(CUSHION_SEAM - 0.004, CUSHION_SEAM + 0.040, np.abs(x))   # bolsters
        return h - 0.006 * np.exp(-((np.abs(x) - CUSHION_SEAM) / 0.009) ** 2)
    return shape


def back_shape(layout):
    def shape(x, y):
        inside = SMOOTH(BACK_SEAM + 0.004, BACK_SEAM - 0.006, np.abs(x))
        h = 0.020 * np.exp(-((y + 0.060) / 0.085) ** 2) * inside              # lumbar support
        h = h + 0.030 * SMOOTH(BACK_SEAM - 0.002, BACK_SEAM + 0.055, np.abs(x)) * SMOOTH(0.21, 0.02, y)
        h = h - 0.007 * np.exp(-((np.abs(x) - BACK_SEAM) / 0.009) ** 2)
        return h + quilting(layout, x, y, BACK_SEAM, 0.011)[0] * inside
    return shape


def head_shape(wing):
    # A hollow for the head between two soft wings; the top edge rolls forward. The wings rise without
    # a bend at either end of the slope: on smooth hide a bend draws an upright stripe of light.
    def shape(x, y):
        t = np.clip((np.abs(x) - 0.045) / 0.21, 0, 1)
        return wing * t ** 3 * (t * (6 * t - 15) + 10) - 0.007 * np.exp(-(x / 0.10) ** 2 - ((y + 0.01) / 0.055) ** 2) \
            + 0.010 * np.exp(-((y - 0.062) / 0.040) ** 2)
    return shape


def outline(half, back, front, rb, rf, n=64):
    """Rounded plan of the console, anticlockwise from the middle of the rear."""
    pts = []
    for cx, cy, r, a0 in [(half - rb, back + rb, rb, -90), (half - rf, front - rf, rf, 0),
                          (-half + rf, front - rf, rf, 90), (-half + rb, back + rb, rb, 180)]:
        for i in range(n + 1):
            a = math.radians(a0 + 90 * i / n)
            pts.append((cx + r * math.cos(a), cy + r * math.sin(a)))
    pts = [(0.0, back)] + pts + [(0.0, back)]
    p = np.array(pts)
    d = np.concatenate([[0], np.cumsum(np.linalg.norm(np.diff(p, axis=0), axis=1))])
    keep = np.concatenate([[True], np.diff(d) > 1e-9])
    return p[keep], d[keep]


CONSOLE_HALF = 0.137
CONSOLE_REAR, CONSOLE_FRONT = -0.355, 0.345
CONSOLE_TOP = 0.602
_PLAN, _PLAN_D = outline(CONSOLE_HALF, CONSOLE_REAR, CONSOLE_FRONT, 0.022, 0.052)
CONSOLE_GIRTH = _PLAN_D[-1]


def round_console(u, inset):
    d = (np.asarray(u) % 1.0) * CONSOLE_GIRTH
    d = np.where(np.asarray(u) >= 1.0, CONSOLE_GIRTH, d)
    x, y = np.interp(d, _PLAN_D, _PLAN[:, 0]), np.interp(d, _PLAN_D, _PLAN[:, 1])
    # Shrinking towards the spine is an even inset for this rounded plan.
    sx = (CONSOLE_HALF - inset) / CONSOLE_HALF
    my, hy = (CONSOLE_REAR + CONSOLE_FRONT) / 2, (CONSOLE_FRONT - CONSOLE_REAR) / 2
    return x * sx, my + (y - my) * (hy - inset) / hy


CUP_X, CUP_Y = 0.0625, 0.252
# The bright collar is painted and bevelled on the deck. The modelled hole starts
# inside its dark lining, where the corners of a 16-sided opening cannot show.
CUP_HOLE = 0.0462
# Spun metal insert: rolled flange lying on the deck, throat, wall, turned-in floor. (radius, height)
CUP = [(.0530, -.0012), (.0529, .0010), (.0521, .0029), (.0504, .0041), (.0482, .0043), (.0461, .0033), (.0446, .0014), (.0437, -.0018),
       (.0430, -.0100), (.0418, -.0560), (.0402, -.0660), (.0350, -.0700), (.0, -.0705)]
_CUP_V = np.concatenate([[0], np.cumsum(np.hypot(*np.diff(np.array(CUP), axis=0).T))])
_CUP_L = _CUP_V[-1]
_CUP_V = _CUP_V / _CUP_L
DECK_HALF, DECK_REAR, DECK_FRONT, DECK_RISE = 0.1300, -0.348, 0.338, 0.0065
DECK_CORNER, DECK_ROLL = 0.045, 0.0060


def _deck_inset(x, y):
    """Distance in from the deck's rounded outline."""
    mid, half = (DECK_REAR + DECK_FRONT) / 2, (DECK_FRONT - DECK_REAR) / 2
    r = np.where(np.asarray(y) > mid, DECK_CORNER, .020)
    a, b = np.abs(x) - DECK_HALF + r, np.abs(np.asarray(y) - mid) - half + r
    return r - np.hypot(np.maximum(a, 0), np.maximum(b, 0)) - np.minimum(np.maximum(a, b), 0)


def _deck_height(x, y):
    d = np.clip(_deck_inset(x, y), 0, DECK_ROLL)
    return stack(x, y, CONSOLE_TOP + DECK_RISE - DECK_ROLL + np.sqrt(np.maximum(0, DECK_ROLL ** 2 - (DECK_ROLL - d) ** 2)))
PAD_X, PAD_FRONT = 0.0705, 0.158
# Arm pads: plan half size, edge radii, rise, and how round their two ends are in plan.
PAD_HALF, PAD_R, PAD_RISE, PAD_NOSE = (0.0605, (PAD_FRONT - CONSOLE_REAR - 0.006) / 2), (0.024, 0.024, 0.034, 0.030), 0.050, (0.050, 0.056)


def pad_seam(u, v):
    """The arm pad's top panel is sewn to its boxing all the way round: signed distance to that
    seam (negative on top) and distance along it."""
    x, _, tx = _turn(2 * np.asarray(u) - 1, PAD_HALF[0], PAD_R[0], PAD_R[1], PAD_RISE)
    y, _, ty = _turn(2 * np.asarray(v) - 1, PAD_HALF[1], PAD_R[2], PAD_R[3], PAD_RISE)
    turned, reach = np.hypot(tx, ty), .037
    flat_x, low, high = PAD_HALF[0] - PAD_R[0], -PAD_HALF[1] + PAD_R[2], PAD_HALF[1] - PAD_R[3]
    inside = np.minimum(flat_x - np.abs(x), np.minimum(y - low, high - y))
    signed = np.where(turned > 0, turned * reach, -inside) - .34 * reach
    side = np.where(y > 0, 1.0, -1.0)
    return signed, side * (np.abs(y) + np.arctan2(ty, np.maximum(tx, 1e-9)) * .055 * (ty > 0) + np.maximum(0, flat_x - np.abs(x)))


_CLOTH = {}


def cloth_path(style):
    return os.path.join(HERE, "..", "..", "build", "cinema-seat", "cloth-%s.npz" % style)


def settled(style):
    """The covers seat_cloth.py has draped for this style: {chart key: (V, U, 3) positions}."""
    path = cloth_path(style)
    if not os.path.exists(path): return {}
    stamp = os.path.getmtime(path)
    if _CLOTH.get(style, (None,))[0] != stamp:
        with np.load(path) as data: _CLOTH[style] = (stamp, {k: data[k].astype(np.float64) for k in data.files if not k.startswith("_")})
    return _CLOTH[style][1]


def _surface(grid):
    """Smooth lookup (Catmull-Rom) over a regular grid of positions."""
    h, w = grid.shape[:2]

    def where(u, v):
        u, v = np.broadcast_arrays(np.asarray(u, dtype=np.float64), np.asarray(v, dtype=np.float64))
        x, y = np.clip(u, 0, 1) * (w - 1), np.clip(v, 0, 1) * (h - 1)
        i, j = np.minimum(np.floor(x).astype(int), w - 2), np.minimum(np.floor(y).astype(int), h - 2)
        a, b = (x - i)[..., None], (y - j)[..., None]
        k = lambda s: (((-.5 * s + 1) * s - .5) * s, (1.5 * s - 2.5) * s * s + 1, ((-1.5 * s + 2) * s + .5) * s, (.5 * s - .5) * s * s)
        ka, kb = k(a), k(b)
        out = 0
        for m in range(4):
            row = grid[np.clip(j + m - 1, 0, h - 1)[..., None], np.clip(i[..., None] + np.arange(4) - 1, 0, w - 1)]
            out = out + kb[m] * sum(ka[q] * row[..., q, :] for q in range(4))
        return out
    return where


def _calm(moved, reach):
    """The settled cover without its fine folds, for meshes too coarse to hold them."""
    kernel = np.ones(reach) / reach
    for axis in (0, 1):
        for _ in range(2):
            moved = np.apply_along_axis(lambda line: np.convolve(np.pad(line, reach // 2, mode="edge"), kernel, "valid"), axis, moved)
    return moved


class Chart:
    def __init__(self, key, where, size, lods, paint, weight=1.0, copies=((0.0, 0.0),), ends=True, closed=False, mirrored=()):
        self.key, self.where, self.size, self.lods = key, where, size, lods
        self.drawn, self.calm = where, where        # before settling; settled without fine folds
        self.paint, self.weight, self.copies = paint, weight, copies
        self.ends, self.closed = ends, closed      # `ends`: part of the row-end console
        self.mirrored = mirrored        # which copies of the fine mesh are drawn left for right
        self.split = None               # which way a square of the fine mesh is cut


def finer(marks, size, step, around=(), closest=.0025):
    """The same grid lines, none further apart than `step` metres, close together at seams."""
    lines = sorted(set(round(float(np.clip(m, 0, 1)), 6) for m in marks))
    for at in around: lines += [round(at + d / size, 6) for d in (-.0095, -.0045, .0045, .0095)]
    lines = sorted(q for q in set(lines) if 0 <= q <= 1)
    lines = [q for i, q in enumerate(lines) if i == 0 or q - lines[i - 1] > closest / size or q == 1]
    out = []
    for a, b in zip(lines, lines[1:]):
        n = max(1, math.ceil((b - a) * size / step - .05))
        out += [round(a + (b - a) * i / n, 6) for i in range(n)]
    return out + [lines[-1]]


def far(us, vs, across, along):
    """Grid lines of a chair some rows away: the near chair's own lines closest to those asked for.
    Both chairs then share their points, light included, and reach the same edges, so changing one
    for the other shows nothing. Lines that stopped short of the edge left the headrests open."""
    snap = lambda lines, wanted: sorted({min(lines, key=lambda q: abs(q - w)) for w in wanted})
    return snap(us, across), snap(vs, along)


def even(n, *extra):
    return sorted(set([round(i / n, 6) for i in range(n + 1)] + [round(e, 6) for e in extra]))


def _solve(fn, target):
    """Parameter where a monotonic profile reaches a position."""
    a, b = 0.0, 1.0
    for _ in range(40):
        m = (a + b) / 2
        a, b = (m, b) if fn(m) < target else (a, m)
    return round((a + b) / 2, 6)


def charts(style):
    layout = STYLES[style]["layout"]
    out = []

    # Seat cushion: long waterfall front edge.
    seat = frame((0, 0.108, 0.372), (0, 0.9986, 0.052), (0, -0.052, 0.9986))
    c_half, c_rise, c_r = (0.302, 0.286), 0.098, (0.042, 0.042, 0.05, 0.085)
    cushion = lambda u, v: seat(*pillow(u, v, c_half, c_rise, c_r, (0.03, 0.05), cushion_shape(layout), dome=0.012))
    cu = lambda x: _solve(lambda s: float(edge(2 * s - 1, c_half[0], c_r[0], c_r[1], c_rise)[0]), x)
    cv = lambda y: _solve(lambda s: float(edge(2 * s - 1, c_half[1], c_r[2], c_r[3], c_rise)[0]), y)
    us = [0, .06, .115, cu(-.232), cu(-CUSHION_SEAM), cu(-.185), cu(-.12), .5, cu(.12), cu(.185), cu(CUSHION_SEAM), cu(.232), .885, .94, 1]
    vs = [0, .10, .2, .33, .46, .58, .68, .76, .82, .87, .92, .96, 1]
    out.append(Chart("cushion", cushion, (0.74, 0.72), {0: (us, vs), 1: far(us, vs, [0, .115, .25, .75, .885, 1], [0, .1, .2, .82, .92, .96, 1]),
                                                   2: (finer(us, .74, .019, [cu(-CUSHION_SEAM), cu(CUSHION_SEAM)]), finer(vs, .72, .020, [cv(.205)]))}, _paint_cushion, 1.05, ends=False))

    # Folded leg rest, two stuffed rolls below the cushion.
    rest = frame((0, 0.330, 0.222), (0, 0.06, 0.9982), (0, 0.9982, -0.06))
    roll = lambda x, y: creases(y + 0.132, 0.132, 0.010)
    out.append(Chart("legrest", lambda u, v: rest(*pillow(u, v, (0.290, 0.132), 0.036, (.03, .03, .03, .03), (.03, .03), roll)),
                     (0.64, 0.32), {0: ([0, .07, .3, .7, .93, 1], [0, .1, .28, .5, .72, .9, 1]), 1: ([0, .07, .93, 1], [0, .1, .9, 1]),
                                   2: (finer([0, .07, .3, .7, .93, 1], .64, .034), finer([0, .1, .28, .5, .72, .9, 1], .32, .026, [.5]))}, _paint_plain, .7, ends=False))

    # No column of points down its middle: baked light there would print a dark wedge.
    # The cushion's boxed front runs on down behind the leg rest. Without it the chair
    # is an open shell to anyone looking up from the rows below.
    # It stands well back: level with the leg rest it was a bare board over a slot.
    apron = frame((0, 0.292, 0.338), (0, 0.0, 1.0), (0, 1.0, 0.0))
    out.append(Chart("apron", lambda u, v: apron(*pillow(u, v, (0.300, 0.062), 0.060, (.02, .02, .02, .02), (.015, .015))),
                     (0.68, 0.20), {0: ([0, .06, .94, 1], [0, .25, .75, 1]), 1: ([0, .06, .94, 1], [0, 1])}, _paint_apron, .45, ends=False))

    # Back cushion and headrest.
    b_half, b_rise, b_r = (0.300, 0.220), 0.080, (0.05, 0.05, 0.04, 0.055)
    place = frame(on_back(BACK_AT), UP, OUT)
    back = lambda u, v: place(*pillow(u, v, b_half, b_rise, b_r, (0.03, 0.05), back_shape(layout)))
    bu = lambda x: _solve(lambda s: float(edge(2 * s - 1, b_half[0], b_r[0], b_r[1], b_rise)[0]), x)
    if layout == "channels":
        inner = [bu(-BACK_SEAM + k * CHANNEL / 2) for k in range(0, 11)]
        vs = [0, .07, .15, .27, .40, .54, .68, .8, .88, .95, 1]
        seams_u, seams_v = [bu(-BACK_SEAM + k * CHANNEL) for k in range(6)], []
    else:
        inner = [bu(x) for x in (-BACK_SEAM, -.15, -.075, 0, .075, .15, BACK_SEAM)]
        by = lambda y: _solve(lambda s: float(edge(2 * s - 1, b_half[1], b_r[2], b_r[3], b_rise)[0]), y)
        vs = [0, .07] + [by(k * RIB / 2) for k in range(-5, 6)] + [.94, 1]
        seams_u, seams_v = [bu(-BACK_SEAM), bu(BACK_SEAM)], [by(k * RIB) for k in range(-2, 3)] if layout == "ribs" else []
    us = [0, .045, .095, bu(-.235)] + inner + [bu(.235), .905, .955, 1]
    # Lines where the rounded corners turn, or their outline is three straight cuts.
    turn = [1 - math.sin(math.radians(q)) for q in (4, 16, 28, 40, 51, 62, 73, 82)]
    corner_u = [bu(s * (b_half[0] - .05 * t)) for t in turn for s in (-1, 1)]
    corner_v = [_solve(lambda s, t=t: float(edge(2 * s - 1, b_half[1], b_r[2], b_r[3], b_rise)[0]), b_half[1] - .05 * t) for t in turn]
    fine = finer(us + corner_u + [bu(-.214), bu(.214)], .78, .021, seams_u, closest=.0008), finer(vs + corner_v, .56, .021, seams_v, closest=.0008)
    if layout == "diamonds":
        # Lines of the grid meet on the sewn diagonals, or every valley would run in steps.
        dx, dy = DIAMOND / 8, DIAMOND / 8 / .72
        side = [BACK_SEAM + d for d in (-.0095, -.0045, 0, .0045, .0095, .024, .045)]
        fine = sorted({0, 1} | set(corner_u) | {bu(k * dx) for k in range(-11, 12)} | {bu(s * x) for x in side for s in (-1, 1)}), \
            sorted({0, .01, .02, .03, .04, .055, 1} | set(corner_v) | {by(k * dy) for k in range(-9, 10)})
    out.append(Chart("back", back, (0.78, 0.56), {0: (us, vs), 1: far(us, vs, [0, .095, .5, .905, 1], [0, .15, .4, .85, 1]),
                                             2: fine}, _paint_back, 1.15, ends=False))
    if layout == "diamonds":
        off = lambda t: np.abs((t + DIAMOND / 2) % DIAMOND - DIAMOND / 2)
        out[-1].split = lambda x, y: (np.abs(x) < BACK_SEAM) & (off(x + y * .72) < off(x - y * .72))

    h_half, h_rise, h_r = (0.290, 0.110), 0.088, (0.07, 0.07, 0.048, 0.056)
    turn = math.radians(6.0)
    h_up = (0, -math.sin(RECLINE - turn), math.cos(RECLINE - turn))
    h_out = (0, math.cos(RECLINE - turn), math.sin(RECLINE - turn))
    # A little proud of the shell, so the two rolled edges never cross in slivers.
    head_place = frame(tuple(a + .008 * b for a, b in zip(on_back(HEAD_AT), h_out)), h_up, h_out)
    def head(u, v):
        x, y, h = pillow(u, v, h_half, h_rise, h_r, (0.046, 0.075), head_shape(STYLES[style]["wing"]), crown=0.016, dome=0.008)
        # It tips forward off the shell, so the upper edge tucks back until it meets the rim.
        return head_place(x, y, h - .011 * SMOOTH(.0, .09, y) * (1 - SMOOTH(.0, .03, h)))
    # Rows follow the corner arcs, or the silhouette turns in visible facets.
    hy = lambda at: _solve(lambda s: float(edge(2 * s - 1, h_half[1], h_r[2], h_r[3], h_rise)[0]), at)
    turns = [hy(-h_half[1] + .046 * (1 - math.sin(math.radians(a)))) for a in (72, 48, 20)]
    turns += [hy(at) for at in (-.030, .004)] + [hy(h_half[1] - .075 * (1 - math.sin(math.radians(a)))) for a in (0, 22, 42, 59, 73)]
    round_ = [hy(-h_half[1] + .046 * (1 - math.sin(math.radians(a)))) for a in range(0, 82, 9)] + [hy(h_half[1] - .075 * (1 - math.sin(math.radians(a)))) for a in range(0, 86, 7)]
    out.append(Chart("head", head, (0.78, 0.38), {0: ([0, .05, .1, .16, .24, .33, .42, .5, .58, .67, .76, .84, .9, .95, 1],
                                                     [0] + turns + [1]),
                                                 2: (finer(even(16, .05, .1, .9, .95), .78, .021, [.5 - .198 / .72, .5 + .198 / .72]), finer([0] + turns + round_ + [1], .38, .019, closest=.0008)),
                                                 1: far([0, .05, .16, .5, .84, .95, 1], [0] + turns + [1], [0, .05, .16, .5, .84, .95, 1], [0, .145, .24, .60, .79, .926, 1])}, _paint_head, 1.15, ends=False))

    # Shell behind the cushions, seen from the row above.
    s_half, s_r = (0.322, 0.413), (0.05, 0.05, 0.04, 0.05)
    shell_place = frame(on_back(0.250), UP, tuple(-k for k in OUT))
    belly = lambda x, y: 0.010 * (1 - (x / 0.322) ** 2)
    shell = lambda u, v: shell_place(*pillow(1 - np.asarray(u), v, s_half, 0.060, s_r, (0.03, 0.105), belly, crown=0.014, boxed=True))
    # Shell and rim share one outline: sample both where the outline bends, so the
    # two halves meet in the same points instead of leaving slits between chords.
    s_rim = (.016,) * 4
    across = [-.217, 0, .217]
    upward = [.02, .16, .308, .345, .376, .398, .4095]
    spot = lambda half, r0, r1, rise, at: _solve(lambda s: float(edge(2 * s - 1, half, r0, r1, rise)[0]), at)
    s_us = [spot(s_half[0], .05, .05, .060, x) for x in (-.313, -.295, -.27) + tuple(across) + (.27, .295, .313)]
    s_vs = [spot(s_half[1], .04, .05, .060, y) for y in [-.36, -.2] + upward]
    # Beside the viewer that outline is a hand's breadth away: a line every nine degrees round it.
    turns = [.105 * (1 - math.sin(math.radians(a))) for a in range(0, 82, 9)]
    sides, tops = [q for t in turns for q in (t - s_half[0], s_half[0] - t)], [s_half[1] - t for t in turns]
    def filled(marks, step=.056):
        marks = sorted(marks); marks = [m for i, m in enumerate(marks) if i == 0 or m - marks[i - 1] > .0008]
        return [a + (b - a) * i / n for a, b in zip(marks, marks[1:]) for n in [max(1, math.ceil((b - a) / step - .05))] for i in range(n)] + marks[-1:]
    # One list for both: the top edge is crowned, and a chord of one across two of the other left a
    # crack of a millimetre and a half that broke into black dashes.
    x_fine, y_fine = filled(sides + across), filled(tops + [-.36, -.2, .02, .16, .285])
    out.append(Chart("shell", shell, (0.76, 0.92), {0: ([0] + s_us + [1], [0] + s_vs + [1]),
                                                   1: ([0, s_us[1], s_us[2], s_us[4], s_us[6], s_us[7], 1], [0, s_vs[0], s_vs[4], s_vs[5], s_vs[6], s_vs[7], 1]),
                                                   2: ([0] + [spot(s_half[0], .05, .05, .060, x) for x in x_fine] + [1], [0] + [spot(s_half[1], .04, .05, .060, y) for y in y_fine] + [1])}, _paint_shell, 1.1, ends=False))
    rim_place = frame(on_back(0.250), UP, OUT)
    rim = lambda u, v: rim_place(*pillow(u, v, s_half, 0.016, s_rim, (0.03, 0.105), crown=0.014, boxed=True))
    r_us = [spot(s_half[0], .016, .016, .016, x) for x in [-.311] + across + [.311]]
    r_vs = [spot(s_half[1], .016, .016, .016, y) for y in [-.2] + upward]
    out.append(Chart("rim", rim, (0.66, 0.84), {0: ([0] + r_us + [1], r_vs + [1]),
                                               1: ([0, r_us[0], r_us[2], r_us[4], 1], [r_vs[0], r_vs[3], r_vs[4], r_vs[5], r_vs[6], 1]),
                                               2: ([0] + [spot(s_half[0], .016, .016, .016, x) for x in x_fine] + [1], [0] + [spot(s_half[1], .016, .016, .016, y) for y in y_fine] + [1])}, _paint_trim, .42, ends=False))
    # Upholstered box closing the chair behind and below. It leans in to meet the shell, or
    # anyone standing behind looks down into an open slot.
    tail = frame((0, -0.247, 0.242), (0, 0.17, 0.9854), (0, -0.9854, 0.17))
    out.append(Chart("tail", lambda u, v: tail(*pillow(1 - np.asarray(u), v, (0.312, 0.170), 0.030, (.02,) * 4, (.02, .02))),
                     (0.66, 0.38), {0: ([0, .05, .5, .95, 1], [0, .1, .9, 1]), 1: ([0, .05, .95, 1], [0, 1])}, _paint_plain, .45, ends=False))

    # Console body: loop around the plan, rolled top edge.
    # The club chair's soft arm swallows its box, which must stop short of the roll's bulge.
    peak = CONSOLE_TOP - (.045 if style == "vhs" else 0.0)

    def body(u, v):
        t = np.asarray(v)
        z = 0.066 + (peak - 0.066) * np.minimum(1, t / 0.94)
        bend = np.clip((t - 0.94) / 0.06, 0, 1) * math.pi / 2
        z = z - 0.010 * (1 - np.sin(bend)) * (t > 0.0) + 0.0
        inset = 0.004 * SMOOTH(0.12, 0.0, t) + 0.010 * (1 - np.cos(bend))
        x, y = round_console(u, inset)
        lean = 0.030 * SMOOTH(0.25, 0.345, y) * (1 - np.minimum(1, t / 0.94))   # toe space
        return stack(x, y - lean, z)
    corner = lambda x, y: round(float(_PLAN_D[np.argmin(np.hypot(_PLAN[:, 0] - x, _PLAN[:, 1] - y))]) / CONSOLE_GIRTH, 6)
    c, r = CONSOLE_HALF, 0.052
    k = r * (1 - math.sqrt(.5))
    # Counted from the rear centre: rear corners stay single, the front ones get an arc.
    loop = [0, corner(c - .006, CONSOLE_REAR + .006), corner(c, .0), corner(c, CONSOLE_FRONT - r), corner(c - k, CONSOLE_FRONT - k), corner(c - r, CONSOLE_FRONT)]
    loop = loop + [round(1 - q, 6) for q in reversed(loop)]
    out.append(Chart("body", body, (CONSOLE_GIRTH, 0.55), {0: (loop, [0, .12, .5] + ([.72, .855] if style == "vhs" else []) + [.94, 1]), 1: ([0] + [loop[k] for k in (1, 3, 4, 5)] + [1 - loop[k] for k in (5, 4, 3, 1)] + [1], [0, .94, 1]),
                                                         2: (sorted(set(loop + [corner(c - r + r * math.sin(math.radians(q)), CONSOLE_FRONT - r + r * math.cos(math.radians(q))) for q in range(9, 90, 9)] + [round(1 - corner(c - r + r * math.sin(math.radians(q)), CONSOLE_FRONT - r + r * math.cos(math.radians(q))), 6) for q in range(9, 90, 9)])), [0, .06, .12, .3, .5, .7, .855, .94, .955, .97, .985, 1])},
                     _paint_body, .9, ((CONSOLE_X, 0),), closed=True))

    if style == "vhs":
        # A club chair's arms: one broad roll each, no cup holders.
        a_mid = (CONSOLE_FRONT + CONSOLE_REAR) / 2
        arm = frame((0, a_mid, CONSOLE_TOP - .072), (0, 1, 0), (0, 0, 1))
        swell = lambda x, y: .012 * (1 - (x / ARM_HALF[0]) ** 2)
        out.append(Chart("pad", lambda u, v: arm(*pillow(u, v, ARM_HALF, ARM_RISE, ARM_R, (.03, .052), swell)),
                         (.46, .94), {0: ([.02, .07, .15, .25, .38, .5, .62, .75, .85, .93, .98], [.01, .04, .08, .13, .3, .44, .58, .70, .80, .87, .92, .96, .99]),
                                      1: ([0, .25, .5, .75, 1], [0, .12, .88, 1]),
                                      2: (finer([0, .02, .07, .15, .25, .38, .5, .62, .75, .85, .93, .98, 1], .46, .020), finer([0, .01, .04, .08, .13, .3, .44, .58, .70, .80, .87, .92, .96, .99, 1], .94, .024))}, _paint_arm, .95, ((CONSOLE_X, 0),)))
        out.append(_foot_chart(loop))
        return out

    # Two padded arms over the console, one for each neighbour.
    p_half, p_r = PAD_HALF, PAD_R
    p_mid = (PAD_FRONT + CONSOLE_REAR + 0.006) / 2
    pad = frame((0, p_mid, CONSOLE_TOP - 0.004), (0, 1, 0), (0, 0, 1))
    soft = lambda x, y: 0.004 * (1 - (x / 0.0605) ** 2)
    # Rows on the corner arcs, so the rounded ends keep a round outline.
    p_at = lambda y: _solve(lambda s: float(edge(2 * s - 1, p_half[1], p_r[2], p_r[3], PAD_RISE)[0]), y)
    p_rows = [p_at(-p_half[1] + PAD_NOSE[0] * (1 - math.sin(math.radians(q)))) for q in range(81, -1, -9)] \
        + [p_at(p_half[1] - PAD_NOSE[1] * (1 - math.sin(math.radians(q)))) for q in range(0, 82, 9)]
    out.append(Chart("pad", lambda u, v: pad(*pillow(u, v, p_half, PAD_RISE, p_r, PAD_NOSE, soft)),
                     (0.20, 0.60), {0: ([0, .14, .28, .5, .72, .86, 1], [0, .05, .1, .3, .6, .88, .93, .97, 1]), 1: ([0, .28, .72, 1], [0, .05, .1, .3, .93, 1]),
                                    2: (even(16, .02, .05, .95, .98), finer([0, 1] + p_rows, .60, .024, closest=.0006))},
                     _paint_pad, 1.5, ((CONSOLE_X - PAD_X, 0), (CONSOLE_X + PAD_X, 0)), mirrored=(False, True)))
    # Lacquered board with rolled edges and two holes, its own triangulation.
    deck_w, deck_y0, deck_y1 = DECK_HALF, DECK_REAR, DECK_FRONT
    deck = lambda u, v: _deck_height(-deck_w + 2 * deck_w * np.asarray(u), deck_y0 + (deck_y1 - deck_y0) * np.asarray(v))
    out.append(Chart("deck", deck, (2 * deck_w, deck_y1 - deck_y0), {0: "deck", 1: "plate", 2: "fine"}, _paint_deck, 1.4, ((CONSOLE_X, 0),)))

    def cup(u, v):
        a = 2 * math.pi * np.asarray(u)
        r_, z = np.interp(v, _CUP_V, [q[0] for q in CUP]), np.interp(v, _CUP_V, [q[1] for q in CUP])
        return stack(r_ * np.cos(a), r_ * np.sin(a), CONSOLE_TOP + DECK_RISE + z)
    rings = [round(float(q), 6) for q in _CUP_V]
    out.append(Chart("cup", cup, (0.31, float(_CUP_L)), {0: (even(12), [rings[k] for k in (0, 3, 7, 9, 11, 12)]), 1: None, 2: (even(48), rings)}, _paint_cup, 1.0,
                     ((CONSOLE_X - CUP_X, CUP_Y), (CONSOLE_X + CUP_X, CUP_Y)), closed=True))

    out.append(_foot_chart(loop))
    return out


def cover(parts, style):
    """Puts the draped covers on the drawn cushions."""
    cloth = settled(style)
    assert cloth, "Run lounge_seat.py for %s first: it drapes the covers" % style
    for chart in parts:
        if chart.key not in cloth: continue
        grid = cloth[chart.key]
        u, v = np.meshgrid(np.linspace(0, 1, grid.shape[1]), np.linspace(0, 1, grid.shape[0]))
        chart.where = _surface(grid)
        base = chart.drawn(u, v)
        chart.calm = _surface(base + _calm(grid - base, 9))
    return parts


def _foot_chart(loop):
    """Recessed plinth under the console."""
    def foot(u, v):
        x, y = round_console(u, 0.030)
        return stack(x, y - 0.030 * SMOOTH(0.20, 0.315, y), 0.068 * np.asarray(v))
    return Chart("foot", foot, (1.3, 0.07), {0: ([loop[1], loop[3], loop[5], 1 - loop[5], 1 - loop[3], 1 - loop[1], 1 + loop[1]], [0, 1]), 1: None},
                 _paint_foot, .35, ((CONSOLE_X, 0),), closed=True)


# --------------------------------------------------------------------------
# Upholstery and finishes

_NOISE = {}


def _noise(seed, scale, shape=(512, 512)):
    """Tiling smooth noise in -1..1 with features `scale` cells wide."""
    key = (seed, scale, shape)
    if key not in _NOISE:
        rng = np.random.default_rng(seed)
        spectrum = np.fft.rfft2(rng.standard_normal(shape))
        fy, fx = np.fft.fftfreq(shape[0])[:, None], np.fft.rfftfreq(shape[1])[None]
        spectrum *= np.exp(-2 * (math.pi * scale) ** 2 * (fx ** 2 + fy ** 2) * .18)
        field = np.fft.irfft2(spectrum, shape)
        _NOISE[key] = (field / (field.std() * 2.2)).astype(np.float32)
    return _NOISE[key]


def sample(field, x, y):
    """Bilinear wrap lookup in cell units."""
    h, w = field.shape[:2]
    x, y = np.asarray(x) % w, np.asarray(y) % h
    x0, y0 = np.floor(x).astype(int), np.floor(y).astype(int)
    fx, fy = x - x0, y - y0
    if field.ndim == 3: fx, fy = fx[..., None], fy[..., None]
    x0, y0 = x0 % w, y0 % h
    x1, y1 = (x0 + 1) % w, (y0 + 1) % h
    return (field[y0, x0] * (1 - fx) + field[y0, x1] * fx) * (1 - fy) + (field[y1, x0] * (1 - fx) + field[y1, x1] * fx) * fy


def noise(x, y, size, seed=1):
    """Smooth noise with features about `size` metres across."""
    return sample(_noise(seed, 4.0), np.asarray(x) / size * 4.0, np.asarray(y) / size * 4.0)


# Metal owes its brightness to reflections. The maps hold this much of its colour, so that chairs
# drawn without them have dark fittings, not white ones; the near-field shader takes it back out.
METAL_SHARE = .4


class Paint:
    """Accumulates relief (metres), colour and finish for one chart."""

    def __init__(self, style, x, y, p):
        self.s = STYLES[style]
        self.style, self.x, self.y, self.p = style, x, y, p
        # Metres along the hide itself. Grain laid out in plan smears over every rolled edge.
        self.over, self.up = x, y
        self.h = np.zeros_like(x)
        self.rgb = np.ones(x.shape + (3,)) * self.s["colour"]
        self.shade = np.ones_like(x)
        # 0 = deep pile, .4 = matt, 1 = polished metal (see cinema_lounge_seat.gdshader).
        self.finish = np.zeros_like(x)
        self.gather = 1.0       # how much of the drawn puckering is still wanted

    def cover(self, mask=1.0):
        """The hall's seating material."""
        self.velvet(mask) if self.s["cover"] == "velvet" else self.leather(self.s["colour"], mask)

    def mix(self, rgb, mask):
        m = np.broadcast_to(mask, self.x.shape)[..., None]
        self.rgb = self.rgb * (1 - m) + rgb * m

    def velvet(self, mask=1.0):
        x, y = self.over, self.up
        pile = noise(x * 1.0, y * .35, .0022, 4) * .05
        # Brushed nap: broad strokes with soft ends, where hands and coats have turned the pile.
        nap = np.tanh(noise(x * .8 + .04 * noise(x, y, .2, 9), y * .45, .095, 5) * 1.8) * .085 + noise(x, y, .27, 6) * .08
        self.mix(self.s["colour"] * (1 + pile + nap)[..., None], mask)
        self.finish = self.finish * (1 - mask) + 0.04 * mask
        self.h = self.h + noise(x, y, .004, 7) * .00006 * mask

    def leather(self, rgb, mask=1.0):
        """Finished hide. The pebble itself tiles in the shader; here are its slower changes."""
        x, y = self.over, self.up
        cells = np.abs(noise(x, y, .0046, 11)) + .6 * np.abs(noise(x, y, .0029, 12))
        grain = SMOOTH(.0, .30, cells)
        tone = 1 + .040 * noise(x, y, .16, 13) + .035 * noise(x, y, .045, 14) + .03 * noise(x, y, .012, 17)
        self.mix(rgb * (tone * (.95 + .05 * grain))[..., None], mask)
        self.h = self.h + (grain * .00002 + noise(x, y, .024, 15) * .00010) * mask
        self.finish = self.finish * (1 - mask) + (self.s.get("hide", .505) + .018 * noise(x, y, .09, 16) + .010 * noise(x, y, .02, 18)) * mask

    def wood(self, along, across, mask=1.0):
        image = _wood()
        n = image.shape[0]
        rgb = sample(image, np.asarray(along) / .75 * n, np.asarray(across) / .75 * n)
        luma = rgb @ np.array([.2126, .7152, .0722])
        luma = luma / luma.mean()
        # A pale veneer shows its figure less, so more of it is needed.
        rgb = self.s["wood"] * ((.10 + .90 * luma[..., None] ** 1.7) if self.style == "studio" else (.35 + .65 * luma[..., None] ** 1.25))
        self.mix(rgb, mask)
        self.finish = self.finish * (1 - mask) + (.735 + .015 * np.clip(luma - 1, -1, 1)) * mask

    def metal(self, along, mask, rgb=None):
        brushed = 1 + .10 * noise(along / 30, self.p[..., 2] * 1.0 + self.x, .0025, 21)
        self.mix((self.s["metal"] if rgb is None else rgb) * METAL_SHARE * brushed[..., None], mask)
        self.finish = self.finish * (1 - mask) + .97 * mask

    def flat(self, rgb, finish, mask=1.0):
        self.mix(np.asarray(rgb), mask)
        self.finish = self.finish * (1 - mask) + finish * mask

    def pucker(self, d, along, strength=1.0, mask=1.0, seed=31):
        """Tension wrinkles running away from a stitched line."""
        total, strength = 0, strength * self.gather
        for i, (reach, amount) in enumerate([(.008, .00060), (.019, .00150), (.044, .00210)]):
            wave = noise(np.asarray(along), np.asarray(d) * .18, reach * .95, seed + i)
            total = total + amount * np.exp(-d / reach) * wave
        self.h = self.h + total * strength * (1 - np.exp(-d / .0015)) * mask

    def seam(self, signed, along, mask=1.0, piping=False, stitches=(.0065,), depth=.0022):
        """A sewn joint at signed distance 0, with optional welt and top stitching."""
        d = np.abs(signed)
        self.h = self.h - depth * np.exp(-(d / .0026) ** 2) * mask
        self.shade = self.shade * (1 - .50 * np.exp(-(d / .0022) ** 2) * mask)
        if piping:
            r = .0042
            bead = np.sqrt(np.maximum(0, r * r - d * d))
            self.h = self.h + bead * .85 * mask + depth * np.exp(-(d / .0026) ** 2) * mask
            groove = np.exp(-((d - r - .0005) / .0009) ** 2)
            self.shade = self.shade * (1 + .75 * np.exp(-(d / .0022) ** 2) * mask) * (1 - .45 * groove * mask)
            self.mix(self.s["welt"], SMOOTH(r + .0002, r - .0004, d) * mask)
            # Welts are cut from the chair's own cover.
            finish = .10 if self.s["cover"] == "velvet" else self.s.get("hide", .49) - .01
            self.finish = np.where((d < r) & (np.broadcast_to(mask, d.shape) > .5), finish, self.finish)
        for offset in stitches:
            self.stitch(signed - offset, along, mask)
            if len(stitches) > 1 or not piping: self.stitch(signed + offset, along, mask)

    def stitch(self, signed, along, mask=1.0):
        pitch, length = .0060, .0040
        run = np.abs((np.asarray(along) + pitch / 2) % pitch - pitch / 2)
        thread = SMOOTH(.0009, .0004, np.abs(signed)) * SMOOTH(length / 2 + .0004, length / 2 - .0004, run) * mask
        self.h = self.h - .0007 * np.exp(-(signed / .0016) ** 2) * mask + .0008 * thread
        self.shade = self.shade * (1 - .30 * np.exp(-(signed / .0017) ** 2) * mask * (1 - thread))
        self.mix(self.s["thread"], thread * .75)


_WOOD = None


def _wood():
    global _WOOD
    if _WOOD is None:
        from PIL import Image
        image = np.asarray(Image.open(os.path.join(HERE, "textures", "wood_walnut.jpg")).convert("RGB"), dtype=np.float64) / 255
        _WOOD = np.where(image <= .04045, image / 12.92, ((image + .055) / 1.055) ** 2.4)
    return _WOOD


def _paint_cushion(k):
    x, y = k.x, k.y
    side = np.abs(x) - CUSHION_SEAM
    k.cover()
    # Long shallow folds across the seat, settled by use.
    fold = noise(x, y, .07, 43) * .0010
    k.h = k.h + fold * SMOOTH(0, .05, -side) * SMOOTH(.32, .16, y)
    k.pucker(np.abs(side), y, .65)
    k.seam(side, y, piping=True)
    front = y - .205
    k.pucker(np.abs(front), x, 1.1, side < -.004, 51)
    k.seam(front, x, side < -.005)


def _paint_plain(k):
    k.leather(k.s["trim"])
    k.h = k.h + noise(k.x, k.y, .06, 44) * .0008
    if k.key == "legrest":
        k.pucker(np.abs(k.y), k.x, 1.3)
        k.seam(k.y, k.x, stitches=())
    else:
        k.seam(np.abs(k.x) - .27, k.y)
        k.seam(k.y - .14, k.x)


def _paint_apron(k):
    # Mostly seen as the gap between cushion and leg rest.
    k.leather(k.s["trim"])
    k.shade = k.shade * .5
    k.finish = np.full_like(k.finish, .32)


def _paint_back(k):
    x, y = k.x, k.y
    side = np.abs(x) - BACK_SEAM
    inside = SMOOTH(.003, -.003, side)
    k.cover()
    _, d = quilting(k.s["layout"], x, y, BACK_SEAM, .01)
    along = along_quilting(k.s["layout"], x, y)
    k.pucker(d, along, 1.15, inside)
    k.shade = k.shade * (1 - .34 * np.exp(-(d / .0036) ** 2) * inside)
    if k.s["layout"] == "diamonds": k.stitch(d - .0004, along, inside * .8)
    k.pucker(np.abs(side), y, .7, 1.0, 61)
    k.seam(side, y, piping=True)


def _paint_head(k):
    x, y = k.x, k.y
    k.cover()
    wing = np.abs(x) - .198 - .045 * (y / .11)
    k.pucker(np.abs(wing), y, 1.2)
    k.seam(wing, y)
    k.h = k.h + noise(x, y, .06, 46) * .0008
    if k.style == "studio":
        d = np.abs(y - .012)
        k.pucker(d, x, 1.0, wing < 0, 71)
        k.seam(y - .012, x, wing < 0)


def shell_panel(x, y):
    """Signed distance to the seam of the cover panel let into the shell's leather surround."""
    panel = np.maximum(np.maximum(np.abs(x) - .222, y - .295), -(y + .30))
    corner = np.hypot(np.maximum(0, np.abs(x) - .162), np.maximum(0, y - .235)) - .060
    return np.where((np.abs(x) > .162) & (y > .235), corner, panel)


def _paint_shell(k):
    x, y = -k.x, k.y
    panel = shell_panel(x, y)
    k.leather(k.s["trim"])
    k.cover(SMOOTH(.001, -.001, panel))
    k.pucker(np.abs(panel), x + y, .9)
    k.seam(panel, x + y, piping=True)
    split = y - .085
    k.pucker(np.abs(split), x, .8, panel < -.004, 81)
    k.seam(split, x, panel < -.005)
    # The surround is sewn to the front cover just over the edge.
    k.seam(panel - .056, x + y, stitches=(.0055,))
    # Slim bright bar set into the lower band.
    bar = np.maximum(np.abs(x) - .036, np.abs(y - .055) - .0032)
    k.metal(x, SMOOTH(.0006, -.0006, bar))
    k.shade = k.shade * (1 - .45 * np.exp(-(np.maximum(0, bar) / .0022) ** 2) * (bar > 0))


def _paint_trim(k):
    k.leather(k.s["trim"])
    # Behind the cushions the shell is only lined: dull cloth in the dark.
    inner = np.minimum(.322 - np.abs(k.p[..., 0]), .413 - (k.p - np.array(on_back(.250))) @ np.array(UP))
    lining = SMOOTH(.030, .038, inner)
    k.mix(k.s["trim"] * .45, lining)
    # Not quite cloth to the shader: pile would light up at the grazing angle this is seen from.
    k.finish = k.finish * (1 - lining) + .385 * lining


def _paint_body(k):
    """Veneered cheeks framed in leather, bright strip under the deck."""
    a, z = k.x, k.p[..., 2]
    if k.style == "vhs": return _paint_scroll(k, a, z)
    k.leather(k.s["trim"])
    half = CONSOLE_GIRTH / 2
    # Distance along the loop to the middle of either long side.
    along = np.abs(np.abs(a) - half * .52)
    cheek = np.maximum(along - .232, np.maximum(.120 - z, z - .492))
    if k.s["cheek"] == "wood":
        k.wood(a, z, SMOOTH(.0008, -.0008, cheek))
    else:
        # Fine horizontal reeds in satin graphite.
        k.flat(k.s["wood"], .675, SMOOTH(.0008, -.0008, cheek))
        reed = np.abs(np.sin(np.pi * z / .012))
        k.h = k.h + .0016 * reed ** .6 * SMOOTH(.0, -.004, cheek)
        k.shade = k.shade * (1 - .55 * np.exp(-(reed / .22) ** 2) * SMOOTH(.0, -.004, cheek))
    k.shade = k.shade * (1 - .75 * np.exp(-(cheek / .0020) ** 2))
    k.h = k.h - .0025 * np.exp(-(cheek / .0025) ** 2)
    k.pucker(np.abs(z - .553), a, .5)
    k.seam(z - .553, a, stitches=())
    k.seam(z - .098, a, stitches=())
    # Seat control inset near the front of both cheeks: two satin keys and a socket in a black bezel.
    front = half * .52 + .135
    dx, dz = np.abs(np.abs(a) - front), np.abs(z - .440)
    rounded = lambda w, h, r, cx=0.0: np.hypot(np.maximum(0, np.abs(np.abs(a) - front - cx) - w + r), np.maximum(0, dz - h + r)) - r
    plate = rounded(.040, .0165, .005)
    k.flat(lin("16171a"), .50, SMOOTH(.0006, -.0006, plate))
    k.h = k.h + .0016 * SMOOTH(.0006, -.0010, plate)
    k.shade = k.shade * (1 - .5 * np.exp(-(np.maximum(0, plate) / .0016) ** 2) * (plate > 0))
    for cx in (-.022, .000):
        key = rounded(.0088, .0088, .0088, cx)
        k.metal(a, SMOOTH(.0005, -.0005, key), k.s["metal"] * .7)
        k.h = k.h - .0010 * np.exp(-(key / .0007) ** 2)
        k.shade = k.shade * (1 - .6 * np.exp(-(key / .0008) ** 2))
    socket = rounded(.0048, .0018, .0018, .024)
    k.flat((.003, .003, .004), .42, SMOOTH(.0005, -.0005, socket))


def _paint_pad(k):
    x, y = k.x, k.y
    k.leather(k.s["trim"] * 1.25)
    k.h = k.h + noise(x, y, .05, 49) * .0007
    signed, along = pad_seam(k.u, k.v)
    # Measure the seam round the ends of this very pad, or its stitches crowd together there.
    tx = _turn(2 * k.u - 1, PAD_HALF[0], PAD_R[0], PAD_R[1], PAD_RISE)[2]
    flat_y, _, ty = _turn(2 * k.v - 1, PAD_HALF[1], PAD_R[2], PAD_R[3], PAD_RISE)
    angle = np.arctan2(ty, np.maximum(tx, 1e-9))
    bins = np.linspace(0, math.pi / 2, 46)
    for end in (flat_y > 0, flat_y <= 0):
        near = end & (np.abs(signed) < .0016) & (x > 0) & (ty > 0) & (tx > 0)
        if near.sum() < 60: continue
        slot = np.clip(np.digitize(angle[near], bins) - 1, 0, 44)
        count = np.bincount(slot, minlength=45)
        have = count > 0
        middle = np.stack([np.bincount(slot, k.p[near][:, i], minlength=45)[have] / count[have] for i in range(3)], -1)
        run = np.concatenate([[0], np.cumsum(np.linalg.norm(np.diff(middle, axis=0), axis=-1))])
        at = ((bins[:-1] + bins[1:]) / 2)[have]
        real = np.interp(angle, at, run) + np.maximum(0, angle - at[-1]) * run[-1] / (at[-1] - at[0])
        along = np.where(end & (ty > 0), np.sign(along) * (np.abs(along) - angle * .055 + real), along)
    k.pucker(np.abs(signed), along, .8)
    k.seam(signed, along, stitches=(.0055,))


def _paint_scroll(k, a, z):
    """The armchair's sides: plain hide, with a facing panel set in brass nails."""
    k.cover()
    k.h = k.h + noise(a, z, .11, 45) * .0014
    panel = np.maximum(np.abs(a) - .094, np.maximum(z - .500, .105 - z))
    k.pucker(np.abs(panel), a + z, .7)
    k.seam(panel, a + z, stitches=(), depth=.0030)
    line = panel + .013
    pitch, r = .0215, .0052
    along = np.where(np.abs(a) - .094 > z - .500, z, a)
    head = np.hypot((along + pitch / 2) % pitch - pitch / 2, line)
    k.metal(a, SMOOTH(r, r - .0012, head) * (z > .11))
    k.h = k.h + np.sqrt(np.maximum(0, r * r - head * head)) * .6
    k.shade = k.shade * (1 - .45 * np.exp(-(np.maximum(0, head - r) / .0016) ** 2) * (head > r))
    k.seam(z - .098, a, stitches=())
    k.shade = k.shade * (1 - .35 * SMOOTH(.16, .07, z))


# The club chair's arm roll: plan half size, rise and edge radii.
ARM_HALF = (CONSOLE_HALF + .014, (CONSOLE_FRONT - CONSOLE_REAR) / 2 + .016)
ARM_RISE, ARM_R = .096, (.085, .085, .06, .09)


def _paint_arm(k):
    x, y = k.x, k.y
    k.cover()
    k.h = k.h + noise(x, y, .07, 49) * .0012 + noise(x, y * .6, .030, 50) * .0006
    # One welt round the foot of the roll. Measured along the hide: the plan squeezes the
    # rolled side to nothing and would draw the cord as a flat strap.
    turned = np.hypot(_turn(2 * k.u - 1, ARM_HALF[0], ARM_R[0], ARM_R[1], ARM_RISE)[2],
                      _turn(2 * k.v - 1, ARM_HALF[1], ARM_R[2], ARM_R[3], ARM_RISE)[2])
    d = (math.pi / 2 - turned) * .090 - .020
    k.pucker(np.abs(d), k.up + k.over, 1.1)
    k.seam(d, k.up + k.over, piping=True, stitches=())
    # Hands have polished the front of the arms.
    worn = np.exp(-((y - .25) / .11) ** 2 - (x / .09) ** 2)
    k.rgb = k.rgb * (1 + .22 * worn)[..., None]


def _paint_deck(k):
    """Lacquered board: straight veneer, a rolled edge, and the marks of cups and hands."""
    x, y = k.p[..., 0], k.p[..., 1]
    # Laid over the straight grain of the scan; elsewhere a knot ends square right beside a cup.
    if k.s["cheek"] == "wood": k.wood(y + .012 * noise(x, y, .3, 90), x + .19)
    else:
        k.flat(lin("202327"), .70)
        k.rgb = k.rgb * (1 + .05 * noise(y, x, .010, 91))[..., None]
    smear = .035 * noise(x, y, .055, 92) + .03 * np.clip(noise(x, y, .018, 93), 0, 1)
    wipe = .02 * noise(x * .15, y, .004, 94)
    # Above .70 the near-field shader takes a board's slope from the mesh alone.
    k.finish = np.clip(.76 - smear - wipe, .715, .80)
    for side in (-1, 1):
        r = np.hypot(x - side * CUP_X, y - CUP_Y)
        k.shade = k.shade * (1 - .22 * np.exp(-(np.maximum(0, r - .0530) / .0016) ** 2))
        # From a distance the well is only drawn.
        k.metal(x, SMOOTH(.0530, .0520, r))
        k.flat((.004, .004, .0042), .42, SMOOTH(.0450, .0438, r))
    # Nobody dusts right up to the arm pads.
    k.shade = k.shade * (1 - .45 * SMOOTH(PAD_FRONT + .045, PAD_FRONT - .050, y))


def _paint_cup(k):
    """Satin insert; the wall darkens downwards and drinks have left their ring on the floor."""
    r = np.hypot(k.p[..., 0], k.p[..., 1])
    along = np.arctan2(k.p[..., 1], k.p[..., 0]) * .045
    metal = k.s["metal"] * (.62 if k.s["cheek"] == "wood" else .8)
    k.metal(along * 0 + r * 30, np.ones_like(r), metal)
    depth = CONSOLE_TOP + DECK_RISE - k.p[..., 2]
    k.finish = .962 + .010 * noise(along, depth, .02, 95)
    # The far wall is what shows from a few seats away. Lit all the way down it read as a lid.
    k.shade = k.shade * (1 - .60 * SMOOTH(.0015, .032, depth))
    # A dark liner under the metal ring, as in most cinemas. A few seats away only its top shows.
    k.flat((.012, .012, .0125), .46, SMOOTH(.0015, .0040, depth))
    floor = SMOOTH(.0385, .0365, r) * SMOOTH(.060, .066, depth)
    k.flat((.012, .012, .0125), .46, floor)
    k.shade = k.shade * (1 - floor * .35 * np.exp(-((r - .029) / .0014) ** 2))
    k.h = k.h + floor * .0004 * np.tanh(3 * np.sin(r / .0032 * math.pi))


def _paint_foot(k):
    k.flat((.005, .005, .0055), .5)
    k.shade = k.shade * SMOOTH(-.4, .8, k.v)


# --------------------------------------------------------------------------
# Atlas

_ATLAS = {}


def layout(parts, size=SIZE):
    """Shelf packing by physical size; returns {key: (x, y, w, h, turned)} in texels."""
    def pack(scale, order):
        items = []
        for c in parts:
            w, h = c.size[0] * c.weight * scale, c.size[1] * c.weight * scale
            jitter, lying = order[c.key]
            turned = (w > h) != lying
            if turned: w, h = h, w
            items.append((math.ceil(h), math.ceil(w), c.key, turned))
        items.sort(key=lambda i: -math.log(i[0]) - order[i[2]][0] * .6)
        # Greedy skyline: each block lands on the lowest shelf wide enough for it.
        sky = [(0, 0, size)]
        rects = {}
        for h, w, key, turned in items:
            fw, fh = w + 2 * PAD, h + 2 * PAD
            best = None
            for i in range(len(sky)):
                x = sky[i][0]
                if x + fw > size: break
                y, j, room = 0, i, fw
                while room > 0:
                    y = max(y, sky[j][1]); room -= sky[j][2]; j += 1
                if y + fh <= size and (best is None or y < best[0]): best = (y, x, i)
            if best is None: return None
            y, x, _ = best
            rects[key] = (x + PAD, y + PAD, w, h, turned)
            fresh = []
            for sx, sy, sw in sky:
                a, b = max(sx, x), min(sx + sw, x + fw)
                if a >= b: fresh.append((sx, sy, sw)); continue
                if sx < a: fresh.append((sx, sy, a - sx))
                if b < sx + sw: fresh.append((b, sy, sx + sw - b))
            fresh.append((x, y + fh, fw)); fresh.sort()
            sky = fresh
        return rects
    key = tuple((c.key, c.size, c.weight) for c in parts) + (size,)
    if key in _ATLAS: return _ATLAS[key]
    # Shuffle order and orientation; keep whatever fits at the largest scale.
    rng, best, found = np.random.default_rng(5), 0.0, None
    area = sum((c.size[0] * c.weight) * (c.size[1] * c.weight) for c in parts)
    for attempt in range(500):
        order = {c.key: (rng.normal(0, .45) if attempt else 0, rng.random() < (.35 if attempt else 0)) for c in parts}
        scale = max(best * 1.004, 300.0)
        while (rects := pack(scale, order)):
            best, found = scale, rects
            scale *= 1.012
    _ATLAS[key] = found, best
    return _ATLAS[key]


def _normals(p, inner=None):
    du, dv = np.gradient(p, axis=1), np.gradient(p, axis=0)
    n = np.cross(du, dv)
    return n / np.maximum(np.linalg.norm(n, axis=-1, keepdims=True), 1e-12)


def _outward(chart):
    """+1 when d/du x d/dv points away from the stuffing."""
    e = 1e-3
    u, v = np.array([[.5, .5 + e], [.5, .5 + e]]), np.array([[.5, .5], [.5 + e, .5 + e]])
    p = chart.where(u, v)
    n = np.cross(p[0, 1] - p[0, 0], p[1, 0] - p[0, 0])
    want = {"cushion": (0, 0, 1), "legrest": (0, 1, 0), "apron": (0, 1, 0), "back": (0, 1, 0), "head": (0, 1, 0), "shell": (0, -1, 0), "rim": (0, 1, 0),
            "tail": (0, -1, 0), "body": (0, 1, 0), "pad": (0, 0, 1), "deck": (0, 0, 1), "foot": (0, 1, 0)}.get(chart.key)
    if chart.key == "cup":       # at u = .5 the well's wall faces +X
        p = chart.where(np.array([[.5, .5 + e], [.5, .5 + e]]), np.array([[.5, .5], [.5 + e, .5 + e]]))
        n, want = np.cross(p[0, 1] - p[0, 0], p[1, 0] - p[0, 0]), (1, 0, 0)
    return 1.0 if float(np.dot(n, want)) >= 0 else -1.0


def paint(style, size=SIZE, only=None):
    """Returns linear colour (H,W,3), object-space normal (H,W,3, Blender axes),
    finish (H,W) and the atlas rectangles. Row 0 is the bottom of UV space."""
    import seat_cloth
    seat_cloth.drape(sys.modules[__name__], style)
    parts = cover(charts(style), style)
    rects, scale = layout(parts, size)
    colour = np.zeros((size, size, 3)); normal = np.zeros((size, size, 3)); finish = np.full((size, size), .4)
    normal[..., 2] = 1
    from scipy.ndimage import gaussian_filter
    for chart in parts:
        if only and chart.key not in only: continue
        x0, y0, w, h, turned = rects[chart.key]
        nu, nv = (h, w) if turned else (w, h)
        iu, iv = np.arange(-PAD, nu + PAD), np.arange(-PAD, nv + PAD)
        u, v = np.meshgrid((iu + .5) / nu, (iv + .5) / nv)
        if not chart.closed: u = np.clip(u, 0, 1)
        v = np.clip(v, 0, 1)
        p = chart.where(u, v)
        # Local surface metres, centred: seams and grain are laid out in these.
        inside = (slice(PAD, -PAD), slice(PAD, -PAD))
        # Sewn lines and grain belong to the cover, so they are laid out before it settles.
        flat = chart.drawn(u, v)
        lu = np.linalg.norm(np.diff(flat, axis=1, append=flat[:, -1:]), axis=-1)
        lv = np.linalg.norm(np.diff(flat, axis=0, append=flat[-1:]), axis=-1)
        sx, sy = np.cumsum(lu, axis=1) - lu, np.cumsum(lv, axis=0) - lv
        sx = sx - np.take_along_axis(sx, np.full((sx.shape[0], 1), sx.shape[1] // 2), 1)
        sy = sy - sy[sy.shape[0] // 2]
        x, y = chart_plane(chart, u, v, flat, sx, sy)
        k = Paint(style, x, y, p)
        k.over, k.up = sx, sy
        k.v, k.u, k.key = v, u, chart.key
        draped = chart.where is not chart.drawn
        if draped: k.gather = .22
        chart.paint(k)
        sign = _outward(chart)
        base = _normals(p) * sign
        # Past the rim of a rounded corner the surface shrinks to a line and has no normal of
        # its own, yet the last triangles still read these texels.
        # The first pixels before the rim mix both sides of it, so they are replaced as well.
        from scipy.ndimage import binary_dilation, distance_transform_edt
        area = np.linalg.norm(np.cross(np.gradient(p, axis=1), np.gradient(p, axis=0)), axis=-1)
        thin = area < .04 * np.median(area)
        if chart.key == "shell":
            # Outside its rounded corners the shell lies flat on its own plane, facing the wrong way.
            thin |= np.abs((p - np.array(on_back(.250))) @ np.array(OUT)) < 1e-6
        # Clamped overscan has no area either, but it borrows from the rim further down.
        keep = np.zeros_like(thin); keep[inside] = thin[inside]
        if not chart.closed: keep[PAD] = keep[-PAD - 1] = False; keep[:, PAD] = keep[:, -PAD - 1] = False
        thin = binary_dilation(keep, iterations=3)
        n = _normals(p + base * k.h[..., None]) * sign
        # Nothing may borrow from where there is no normal to be had: the overscan, and those stretches of
        # the outermost row that point elsewhere than the cover next to them. They came out as black
        # and white crumbs along the top of the shell.
        inward = tuple(np.clip(np.arange(s), PAD + 3, s - PAD - 4)[(slice(None), None) if a == 0 else (None, slice(None))] for a, s in enumerate(thin.shape))
        outer = np.ones_like(thin); outer[PAD + 3:-PAD - 3, PAD + 3:-PAD - 3] = False
        thin |= (base * base[inward]).sum(-1) < .85
        thin |= outer & ((n * base[inward]).sum(-1) < .85)
        outside = np.ones_like(thin); outside[inside] = False
        thin = np.linalg.norm(base, axis=-1) < .5 if chart.closed else thin | outside
        nearest = tuple(distance_transform_edt(thin, return_distances=False, return_indices=True)) if thin.any() else None
        if nearest: n, base = n[nearest], base[nearest]
        for field in (n, base):
            field[:PAD] = field[PAD]; field[-PAD:] = field[-PAD - 1]
            if not chart.closed:
                field[:, :PAD] = field[:, PAD:PAD + 1]; field[:, -PAD:] = field[:, -PAD - 1:-PAD]
        texel = 1 / (scale * chart.weight)
        soft = np.stack([gaussian_filter(base[..., i], .020 / texel, mode="nearest") for i in range(3)], -1)
        soft /= np.maximum(np.linalg.norm(soft, axis=-1, keepdims=True), 1e-9)
        # Relief lit by the house lights, relative to the smooth form the vertex light carries.
        lit = lambda q: .42 + .58 * np.clip(q @ HOUSE * .5 + .5, 0, 1) ** 1.6
        ratio = np.clip((lit(n) / lit(soft)) ** RELIT, .45, 1.6)
        # Hollows gather shadow: relief below its own surroundings.
        full = k.h + (0 if chart.key not in RELIEF else RELIEF[chart.key](style, x, y))
        if draped: full = full + np.sum((p - flat) * base, axis=-1)
        for reach, deep in ((.0040, .0026), (.0130, .0085)):
            hollow = gaussian_filter(full, reach / texel, mode="nearest") - full
            ratio *= np.exp(-np.clip(hollow, -.10 * deep, 1.8 * deep) / deep)
        rgb = np.clip(k.rgb, 0, 1) * (k.shade * ratio)[..., None]
        blocks = [rgb, n, k.finish]
        if turned: blocks = [np.swapaxes(b, 0, 1) for b in blocks]
        ys, xs = slice(y0 - PAD, y0 - PAD + blocks[0].shape[0]), slice(x0 - PAD, x0 - PAD + blocks[0].shape[1])
        colour[ys, xs], normal[ys, xs], finish[ys, xs] = blocks
    # Fill the gaps from the nearest chart so distant mip levels never blend in black.
    from scipy.ndimage import distance_transform_edt
    empty = np.ones((size, size), bool)
    for x0, y0, w, h, _ in rects.values(): empty[max(0, y0 - PAD):y0 + h + PAD, max(0, x0 - PAD):x0 + w + PAD] = False
    near = distance_transform_edt(empty, return_distances=False, return_indices=True)
    colour, normal, finish = colour[tuple(near)], normal[tuple(near)], finish[tuple(near)]
    normal /= np.maximum(np.linalg.norm(normal, axis=-1, keepdims=True), 1e-9)
    return np.clip(colour, 0, 1), normal, np.clip(finish, 0, 1), rects


# How much of the lamps' play on the relief is drawn into the colour. The chairs within reach
# work it out per pixel (cinema_near_field.gdshader); the rest read this.
RELIT = .55

# Macro relief that already shapes the mesh but still deserves contact shadow.
RELIEF = {"back": lambda style, x, y: back_shape(STYLES[style]["layout"])(x, y), "cushion": lambda style, x, y: cushion_shape(None)(x, y)}


def chart_plane(chart, u, v, p, sx, sy):
    """Coordinates the tailoring is drawn in. Cushions use their plan position so
    piping meets the modelled valleys; loops use distance along the surface."""
    if chart.key == "cushion": return p[..., 0], p[..., 1] - .108
    if chart.key in ("back", "head"):
        base = np.array(on_back(BACK_AT if chart.key == "back" else HEAD_AT))
        return p[..., 0], (p - base) @ np.array(UP)
    if chart.key == "shell": return p[..., 0], (p - np.array(on_back(.250))) @ np.array(UP)
    if chart.key == "body": return (u - .5) * CONSOLE_GIRTH, p[..., 2]
    return sx, sy


def raw_mesh(style="grand", lod=0, end=False, size=SIZE):
    """(vertices, faces, uv per face corner, finish-independent). `end` = row-end console only."""
    parts = cover(charts(style), style)
    rects, _ = layout(parts, size)
    verts, faces, uvs = [], [], []
    turned_over = _TURNED[(style, lod, end)] = []

    def uv(key, u, v):
        x, y, w, h, turned = rects[key]
        a, b = (v, u) if turned else (u, v)
        return (x + a * w) / size, (y + b * h) / size

    for chart in parts:
        if end and not chart.ends: continue
        grid = chart.lods.get(lod, chart.lods[0])
        if grid is None: continue
        flip = _outward(chart) < 0
        for index, (dx, dy) in enumerate(chart.copies):
            shift = np.array([dx - (CONSOLE_X if end else 0.0), dy, 0.0])
            # Two arm pads side by side must not show the same creases.
            mirror = lod == 2 and index < len(chart.mirrored) and chart.mirrored[index]
            sense = np.array([-1.0 if mirror else 1.0, 1.0, 1.0])
            start = len(verts)
            surface = chart.where if lod == 2 else chart.calm
            if isinstance(grid, str):
                if grid == "fine":
                    cloth = settled(style)
                    pts = [((x + DECK_HALF) / (2 * DECK_HALF), (y - DECK_REAR) / (DECK_FRONT - DECK_REAR)) for x, y in cloth["deck_points"]]
                    quads = [tuple(int(q) for q in f) for f in cloth["deck_faces"]]
                else: pts, quads = _deck_cells(chart) if grid == "deck" else _deck_plate()
                # The boards' edge is rounded in the mesh up close; from afar they lie flat on the console.
                lift = {"fine": 0, "deck": DECK_RISE, "plate": DECK_RISE}[grid]
                verts += [tuple(np.asarray(chart.where(a, b)) * (1, 1, 0 if lift else 1) + (0, 0, CONSOLE_TOP + lift if lift else 0) + shift) for a, b in pts]
                loops = list(quads)
                params = list(pts)
                if grid == "plate":
                    for a, b in ((2, 4), (4, 8), (8, 9), (9, 7), (7, 3)):
                        first = len(params)
                        for k in (a, b):
                            params.append(pts[k]); verts.append(tuple(np.array(verts[start + k]) - (0, 0, DECK_RISE + .008)))
                        loops.append((b, a, first, first + 1))
                if grid == "deck":
                    # An edge down to the console, or the red cushion behind shows through the slit.
                    border = 1e-4, 1 - 1e-4
                    for q in quads:
                        for a, b in zip(q, q[1:] + q[:1]):
                            (ua, va), (ub, vb) = pts[a], pts[b]
                            along = any(m < border[0] and n < border[0] or m > border[1] and n > border[1] for m, n in ((ua, ub), (va, vb)))
                            # The rounded front corners run from the front edge to the sides.
                            corner = min(va, vb) > .80 and max(va, vb) > .93 and max(abs(ua - .5), abs(ub - .5)) > .40
                            if not (along or corner and _outer(pts[a]) and _outer(pts[b])): continue
                            first = len(params)
                            for k in (a, b):
                                params.append(pts[k]); verts.append(tuple(np.array(verts[start + k]) - (0, 0, DECK_RISE + .008)))
                            loops.append((b, a, first, first + 1))
            else:
                us, vs = grid
                params = [(a, b) for b in vs for a in us]
                pairs = np.array(params, dtype=np.float64)
                verts += [tuple(q) for q in np.asarray(surface(pairs[:, 0], pairs[:, 1])) * sense + shift]
                n = len(us)
                loops = [(j * n + i, j * n + i + 1, (j + 1) * n + i + 1, (j + 1) * n + i) for j in range(len(vs) - 1) for i in range(n - 1)]
                if lod == 2 and chart.split:
                    x, y = chart_plane(chart, None, None, chart.drawn(pairs[:, 0], pairs[:, 1]), None, None)
                    falling = [chart.split(np.mean(x[list(q)]), np.mean(y[list(q)])) for q in loops]
                    loops = [t for q, f in zip(loops, falling) for t in (((q[0], q[1], q[3]), (q[1], q[2], q[3])) if f else ((q[0], q[1], q[2]), (q[0], q[2], q[3])))]
            # How finely this part is drawn, for the shader's grain; ten more where it is mirrored.
            turned_over += [chart.weight + (10 if mirror else 0)] * (len(verts) - start)
            for loop in loops:
                if flip != mirror: loop = tuple(reversed(loop))
                faces.append(tuple(start + i for i in loop))
                uvs.append([uv(chart.key, *params[i]) for i in loop])
    return verts, faces, uvs


_TURNED = {}


def _deck_plate():
    """The board without its wells, on the outline of the pierced one. It turns dark where the pads begin."""
    w, l = 2 * DECK_HALF, DECK_FRONT - DECK_REAR
    a, b, c = .040 * .2929 / w, .040 * .2929 / l, (CUP_Y - .088 - DECK_REAR) / l
    return [(0, 0), (1, 0), (1, c), (0, c), (1, 1 - b), (1 - a, 1 - b), (a, 1 - b), (0, 1 - b), (1 - a, 1), (a, 1)], \
        [(0, 1, 2, 3), (3, 2, 5, 6), (3, 6, 7), (2, 4, 5), (6, 5, 8, 9), (4, 8, 5), (7, 6, 9)]


def _outer(p):
    """Whether a point of the coarse deck lies on its outline, rounded front corners included."""
    x, y = (.5 - abs(p[0] - .5)) * 2 * DECK_HALF, (1 - p[1]) * (DECK_FRONT - DECK_REAR)
    return min(x, y) < 1e-4 or x < .020 and y < .020


def _deck_cells(chart):
    """Deck around two round wells; the rear, under the pads, is one quad."""
    w, y0, y1 = DECK_HALF, DECK_REAR, DECK_FRONT
    to = lambda x, y: ((x + w) / (2 * w), (y - y0) / (y1 - y0))
    pts, quads = [], []
    split = CUP_Y - .088
    round_ = .040
    base = len(pts)
    pts += [to(-w, y0), to(w, y0), to(w, split), to(0, split), to(-w, split)]
    quads += [(0, 1, 2, 3), (0, 3, 4)]
    n = 16
    for side in (-1, 1):
        x0, x1 = (-w, 0.0) if side < 0 else (0.0, w)
        ring, rim = [], []
        for i in range(n):
            a = 2 * math.pi * i / n
            c, s = math.cos(a), math.sin(a)
            hole = (side * CUP_X + CUP_HOLE * c, CUP_Y + CUP_HOLE * s)
            # March to the cell border along the same direction.
            tx = ((x1 if c > 0 else x0) - side * CUP_X) / c if abs(c) > 1e-6 else 1e9
            ty = ((y1 if s > 0 else split) - CUP_Y) / s if abs(s) > 1e-6 else 1e9
            t = min(tx, ty)
            bx, by = side * CUP_X + c * t, CUP_Y + s * t
            ring.append((bx, by)); rim.append(hole)
        # Snap the nearest samples to the cell corners, rounding the outer front one.
        for cx, cy in ((x0, split), (x1, split), (x0, y1), (x1, y1)):
            i = min(range(n), key=lambda q: math.dist(ring[q], (cx, cy)))
            ring[i] = (cx, cy)
            if cy == y1 and abs(cx) > 1e-6: ring[i] = (cx - math.copysign(round_ * .2929, cx), cy - round_ * .2929)
        start = len(pts)
        pts += [to(*q) for q in ring] + [to(*q) for q in rim]
        quads += [(start + i, start + (i + 1) % n, start + n + (i + 1) % n, start + n + i) for i in range(n)]
    return pts, quads


def triangles(style="grand", lod=0, end=False):
    return sum(len(f) - 2 for f in raw_mesh(style, lod, end)[1])


# --------------------------------------------------------------------------
# Blender side

def mesh(name, style, lod=0, end=False):
    import bpy
    verts, faces, uvs = raw_mesh(style, lod, end)
    data = bpy.data.meshes.new(name)
    data.from_pydata(verts, [], faces)
    if lod == 2: data.attributes.new("Mirrored", "FLOAT", "POINT").data.foreach_set("value", np.array(_TURNED[(style, lod, end)], dtype=np.float32))
    layer = data.uv_layers.new(name=UV_NAME)
    layer.data.foreach_set("uv", np.array([c for f in uvs for c in f], dtype=np.float32).ravel())
    data.polygons.foreach_set("use_smooth", [True] * len(faces))
    data.set_sharp_from_angle(angle=SHARP_ANGLE)
    data.update()
    return data


def build(name, style, lod=0, end=False):
    import bpy
    obj = bpy.data.objects.new(name, mesh(name, style, lod, end))
    bpy.context.scene.collection.objects.link(obj)
    # Hide the stepping low-poly smooth shading shows at grazing light.
    obj.cycles.shadow_terminator_geometry_offset = 0.6
    obj.cycles.shadow_terminator_offset = 0.1
    return obj


def encode(linear):
    return np.where(linear <= .0031308, linear * 12.92, 1.055 * np.maximum(linear, 1e-9) ** (1 / 2.4) - .055)


def save(folder, colour, normal, finish):
    """Colour as sRGB, normals in Godot's axes with the finish in alpha. Images start at the top."""
    from PIL import Image
    os.makedirs(folder, exist_ok=True)
    Image.fromarray((encode(colour)[::-1] * 255 + .5).clip(0, 255).astype(np.uint8)).save(os.path.join(folder, "seat_color.png"))
    godot = np.stack([normal[..., 0], normal[..., 2], -normal[..., 1]], -1)
    rgba = np.concatenate([godot * .5 + .5, finish[..., None]], -1)
    Image.fromarray((rgba[::-1] * 255 + .5).clip(0, 255).astype(np.uint8), "RGBA").save(os.path.join(folder, "seat_normal.png"))


if __name__ == "__main__" and "bpy" not in sys.modules:
    style, folder = sys.argv[1], sys.argv[2]
    result = paint(style)
    save(folder, *result[:3])
    used = sum(r[2] * r[3] for r in result[3].values()) / SIZE ** 2
    print(style, "near", triangles(style, 0), "+", triangles(style, 0, True), "far", triangles(style, 1), "atlas %.0f%%" % (used * 100),
          "px/m %.0f" % layout(charts(style))[1])
