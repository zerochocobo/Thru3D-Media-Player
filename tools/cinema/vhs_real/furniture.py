"""Wood furniture, the lamp, flask and plant."""
import math

import numpy as np
from mathutils import Matrix, Vector

from kit import (Item, Mat, PI, PRINTS, Shape, bumps, fillet, grid, lathe, lengths, merge, mitred, rbox, roll_out, rounded_rect, slab,
                 smooth_path, smooth_profile, srgb, tube)
from table_items import grime, plastic

WALNUT = [(0.0, srgb('2c190f')), (.30, srgb('472c1b')), (.62, srgb('62412a')), (1.0, srgb('7d5839'))]
DARK = [(0.0, srgb('1c0f09')), (.35, srgb('2e1a0f')), (.62, srgb('432818')), (1.0, srgb('573620'))]


def wood(m, along='x', tones=WALNUT, leaf=.17, across='y', seed=0.0, depth='z', scale=1.0, cathedral=.5):
    """Plain-sliced veneer: arches where the knife ran near the heart, straight grain either
    side, open pores. Leaves are book-matched across `across`. Returns colour, height."""
    axes = dict(zip('xyz', m.xyz()))
    a, c, d = axes[along], axes[across], axes[depth]
    if leaf:
        t = m.math('PINGPONG', m.add(c, seed * .013 + leaf * 40), leaf)
        sheet = m.math('FLOOR', m.math('DIVIDE', m.add(c, seed * .013 + leaf * 40), leaf * 2))
    else:
        t, sheet = m.add(m.add(c, .03), m.mul(d, .8)), 0.0           # solid board: the rings lean through its thickness
    a2 = m.add(a, m.mul(sheet, .031))
    p = m.join(m.mul(a2, .22), t, d)
    sway = m.mul(m.sub(m.noise(.055, 3, .5, vec=p, seed=seed), .5), .034)
    heart = (leaf or .10) * cathedral
    y = m.add(m.sub(t, heart), sway)
    slope = m.add(m.mul(a2, .045), m.add(.030, m.mul(m.sub(m.noise(.09, 2, vec=m.join(m.mul(a2, .30), 0, d), seed=seed + 2), .5), .055)))
    r = m.hyp(y, m.mul(slope, 1.0))
    r = m.add(r, m.mul(m.sub(m.noise(.006, 3, .6, vec=p, seed=seed + 5), .5), .0011))
    ring = m.noise(.0026 * scale, 3, .62, vec=m.join(r, 0, 0), seed=seed + 1)
    late = m.math('FRACT', m.mul(r, 1 / (.0031 * scale)))
    late = m.mul(late, late)
    fine = m.noise(.0011, 3, .7, vec=m.join(m.mul(a2, .035), t, d), seed=seed + 3)
    broad = m.noise(.045, 2, vec=m.join(m.mul(a2, .25), t, d), seed=seed + 4)
    tone = m.add(m.add(m.mul(ring, .50), m.mul(m.sub(1.0, late), .10)), m.add(m.mul(fine, .26), m.mul(broad, .36)))
    colour = m.ramp(m.line(tone, .38, .86), tones)
    # Pores: hair-fine dashes a few millimetres long, thickest in the early wood.
    dash = m.noise(.00042, 1, .5, vec=m.join(m.mul(a2, .045), t, d), seed=seed + 6)
    pore = m.step(m.add(dash, m.mul(ring, -.10)), .605, .655)
    colour = m.mix(colour, tuple(v * .28 for v in tones[0][1]), m.mul(pore, .72))
    height = m.sub(m.mul(fine, .25), m.mul(pore, .5))
    return colour, height, dict(pore=pore, leafline=m.step(m.min(t, m.sub(leaf or 1, t)), .00035, .0), a=a2, t=t)


def lacquer(m, colour, height, rough=.22, seed=0.0, wear=.5, relief=.00004, normal=None, dust=.35, edge_tone=None, spill=None):
    """Old satin varnish: fine wiping scratches, dull patches, edges worn to pale wood."""
    marks = m.scratches(.035, .006, seed, amount=.45)
    film = m.noise(.085, 4, .62, seed=seed + 7)
    prints = m.step(m.noise(.014, 4, .6, seed=seed + 8), .54, .70)
    r = m.add(rough, m.line(film, .3, .7, -.05, .10))
    r = m.add(m.add(r, m.mul(prints, .05)), m.mul(marks, .12))
    if edge_tone:
        rub = m.mul(m.edges(.0022, .02, .30), m.step(m.noise(.02, 4, .65, seed=seed + 9), .42, .62))
        colour = m.mix(colour, edge_tone, m.mul(rub, wear))
        r = m.add(r, m.mul(rub, .15))
    dirt = m.mul(m.hollow(.006, .25, .85), .9)
    colour = m.mix(colour, (.05, .042, .033), m.mul(dirt, dust))
    n = m.bump(height, relief, normal)
    n = m.bump(m.noise(.028, 2, seed=seed + 10), .00012, n)
    n = m.bump(marks, .000012, n, invert=True)
    return colour, r, n


def coffee_table():
    it = Item('table', (0, 0, .985))
    W, D, top = 1.04, .51, .3865
    m = Mat('TableTop')
    c, h, g = wood(m, 'x', WALNUT, .17, 'y', 1.3)
    x, y, z = m.xyz()
    c = m.mix(c, (.03, .015, .008), m.mul(g['leafline'], .6))
    # Rings left by glasses, a cloudy heat mark, and dust that settled behind the pack.
    ring = 0.0
    for i, (cx, cy, r, w) in enumerate(((.225, -.105, .036, .0016), (.262, -.128, .0355, .0013), (-.02, .165, .031, .0015))):
        wob = m.mul(m.sub(m.noise(.025, 3, seed=i + 20), .5), .0012)
        d = m.abs(m.sub(m.add(m.hyp(m.sub(x, cx), m.sub(y, cy)), wob), r))
        one = m.mul(m.step(d, w, w * .3), m.step(m.noise(.018, 3, seed=i + 30), .42, .66))
        ring = m.max(ring, one) if i else one
    c = m.mix(c, m.mix(c, (.40, .31, .22), .10), ring)
    c, r, n = lacquer(m, c, h, .20, 1, .5, .00003, m.rounded(.0004), .3)
    r = m.add(r, m.mul(ring, .10))
    m.done(c, r, normal=n)
    lip = Mat('TableLip')
    c, h, g = wood(lip, 'x', WALNUT, 0, 'y', 4.0, 'z', .8, 2.4)
    c, r, n = lacquer(lip, c, h, .24, 5, .8, .00005, lip.rounded(.0006), .3, srgb('b98a5c'))
    lip.done(c, r, normal=n)
    lipy = Mat('TableLipY')
    c, h, g = wood(lipy, 'y', WALNUT, 0, 'x', 6.0, 'z', .8, 2.4)
    c, r, n = lacquer(lipy, c, h, .24, 6, .8, .00005, lipy.rounded(.0006), .3, srgb('b98a5c'))
    lipy.done(c, r, normal=n)
    # Veneered panel inside a solid moulding with mitred corners.
    L = .034
    it.add('panel', slab(rounded_rect(W - 2 * L - .0004, D - 2 * L - .0004, .0005, 1), top - .022, top - .00015, .0003, 0, 1), m.m)
    prof = fillet([(L, top), (.0, top, .009), (.0, top - .040, .013), (L, top - .040)], 10)

    def moulding(half_long, half_wide, sx):
        verts, faces = [], []
        k = len(prof)
        steps = 40
        for i in range(steps + 1):
            t = i / steps * 2 - 1
            for d, zz in prof:
                run = half_long - d
                verts.append((t * run, -half_wide + d, zz))
        for i in range(steps):
            for j in range(k - 1):
                faces.append((i * k + j, (i + 1) * k + j, (i + 1) * k + j + 1, i * k + j + 1))
        return Shape(verts, [f[::-1] for f in faces])
    def round_corner(s):
        out = []
        R = .022
        for x_, y_, z_ in s.v:
            ax, ay = W / 2 - R, D / 2 - R
            if abs(x_) > ax and abs(y_) > ay:
                dx, dy = abs(x_) - ax, abs(y_) - ay
                q = max(dx, dy)
                l = math.hypot(dx, dy)
                x2, y2 = ax + dx * q / l, ay + dy * q / l
                out.append((math.copysign(x2, x_), math.copysign(y2, y_), z_))
            else:
                out.append((x_, y_, z_))
        return Shape(out, s.f)
    long_ = moulding(W / 2, D / 2, 1)
    short = moulding(D / 2, W / 2, 1)
    it.add('lip_front', round_corner(long_), lip.m)
    it.add('lip_back', round_corner(long_.at(rz=PI)), lip.m)
    it.add('lip_right', round_corner(short.at(rz=PI / 2)), lipy.m)
    it.add('lip_left', round_corner(short.at(rz=-PI / 2)), lipy.m)
    dark = Mat('TableFrame')
    c, h, g = wood(dark, 'x', DARK, 0, 'z', 9.0, 'y', 1.3)
    c, r, n = lacquer(dark, c, h, .32, 9, .7, .00006, dark.rounded(.001), .5, srgb('6e4a2f'))
    dark.done(c, r, normal=n)
    it.add('apron', rbox((.900, .400, .050), .003, 3, (0, 0, top - .040 - .022)), dark.m)
    it.add('shelf', rbox((.861, .342, .022), .005, 3, (0, 0, .125)), dark.m)
    legm = Mat('TableLeg')
    c, h, g = wood(legm, 'z', DARK, 0, 'x', 11.0, 'y', 1.3)
    c, r, n = lacquer(legm, c, h, .30, 11, .8, .00006, legm.rounded(.001), .5, srgb('6e4a2f'))
    legm.done(c, r, normal=n)
    for sx in (-1, 1):
        for sy in (-1, 1):
            it.add('leg%d%d' % (sx, sy), lathe([(0, .004), (.0135, .004), (.0145, .010), (.0215, .300), (.023, top - .04)], 48).at(sx * .43, sy * .182), legm.m)
    # Shipping: the top's grid is close enough for the shadows of the things standing on it.
    # Its rim meets it point for point and runs round the corners in ten steps.
    nx, ny, R = 44, 20, .022
    it.light(grid(lambda u, v: ((u - .5) * (W - 2 * R), (v - .5) * (D - 2 * R), top), nx, ny), 1.0, 40)
    it.light(mitred(W, D, R, [(.0040, top - .0365), (0, top - .0285), (0, top - .0095), (.0028, top - .0026), (.0100, top), (R, top)], nx, ny, 10), 1.0, 60)
    under = rbox((.900, .400, .050), 0, 1, (0, 0, top - .062))
    it.light(Shape(under.v, side_faces(under)[1]), .30, 40)
    it.light(rbox((.861, .342, .022), .004, 1, (0, 0, .125)), .35, 50)
    it.light(merge([lathe([(.0135, .004), (.0147, .012), (.0186, .160), (.0215, .300), (.023, top - .04)], 14).at(sx * .43, sy * .182) for sx in (-1, 1) for sy in (-1, 1)]), .35, 60)
    it.aim = (0, .39, 1.12)
    return it


def oak_board(name, along, across, depth, seed, tones=WALNUT, leaf=0, rough=.26, edge='a97c52', wear=.7):
    m = Mat(name)
    c, h, g = wood(m, along, tones, leaf, across, seed, depth, 1.0, .5 if leaf else 1.6)
    if leaf:
        c = m.mix(c, (.03, .015, .008), m.mul(g['leafline'], .5))
    c, r, n = lacquer(m, c, h, rough, seed, wear, .00005, m.rounded(.0009), .45, srgb(edge))
    return m.done(c, r, normal=n)


def console():
    """The visible faces of the television bench: boards, reeded doors, brass pulls."""
    it = Item('console', (0, 0, 0))
    long_, side = oak_board('BenchTop', 'x', 'y', 'z', 21), oak_board('BenchStile', 'z', 'x', 'y', 23)
    front = -.098                                   # Blender y of the boards' front edge
    it.add('bottom', rbox((1.70, .84, .050), .009, 5, (0, .322, .085)), long_)
    # The top like the coffee table's: a veneered panel inside a solid moulding with mitred corners.
    TW, TD, L, middle, top = 1.70, .84, .034, .322, .560
    lip = moved(mitred(TW, TD, .010, fillet([(L, top - .050), (0, top - .050, .009), (0, top, .014), (L, top)], 10), 40, 20, 10), 0, middle)
    it.add('lip', lengths(lip, 1, 3), long_, 60)
    it.add('lipy', lengths(lip, 0, 2), oak_board('BenchTopY', 'y', 'x', 'z', 33), 60)
    it.add('panel', slab(rounded_rect(TW - 2 * L - .0004, TD - 2 * L - .0004, .0005, 1, (0, middle)), top - .030, top - .00015, .0003, 0, 1),
           oak_board('BenchPanel', 'x', 'y', 'z', 35, WALNUT, .17, .22))
    it.add('shelf', rbox((.855, .82, .038), .004, 3, (0, .334, .304)), oak_board('BenchShelf', 'x', 'y', 'z', 25, DARK))
    rail = oak_board('DoorRail', 'x', 'z', 'y', 27)
    reed = oak_board('DoorReed', 'z', 'x', 'y', 29, [(q, tuple(v * .82 for v in c)) for q, c in WALNUT])
    x0, y0 = .617, .3085
    w, h, face = .311, .392, -.0775
    st = .034
    for s in (-1, 1):
        c = s * x0
        it.add('stiles%d' % s, merge([rbox((st, .021, h), .0022, 3, (c + q * (w - st) / 2, face + .0105, y0)) for q in (-1, 1)]), side)
        it.add('rails%d' % s, merge([rbox((w - 2 * st - .0003, .021, st), .0022, 3, (c, face + .0105, y0 + q * (h - st) / 2)) for q in (-1, 1)]), rail)
        n = 17
        pw = (w - 2 * st) / n
        rods = []
        for i in range(n):
            prof = [(pw * .47 * math.cos(a), -pw * .40 * math.sin(a)) for a in np.linspace(PI, 0, 15)]
            body = Shape([(px, py, z) for z in (-(h - 2 * st) / 2, (h - 2 * st) / 2) for px, py in prof],
                         [(k, k + 1, 15 + k + 1, 15 + k) for k in range(14)])
            rods.append(body.at(c + (i - (n - 1) / 2) * pw, face + .0112, y0))
        it.add('reeds%d' % s, merge(rods), reed, 60)
        it.add('gap%d' % s, rbox((w - 2 * st, .004, h - 2 * st), 0, 1, (c, face + .0135, y0)), shadow())

    def flat(x0_, x1_, y0_, y1_, z, n, k, weight, twin):
        it.light(grid(lambda u, v: (x0_ + (x1_ - x0_) * u, y0_ + (y1_ - y0_) * v, z), n, k), weight, 40, twin=twin)
    # Front edge of the lower board with its rounded arrises.
    y = .085
    prof = fillet([(front + .118, y + .025), (front, y + .025, .009), (front, y - .025, .009), (front + .012, y - .025)], 2)
    it.light(grid_from_profile(prof, -.85, .85, 26), .8, 50)
    # The top: its moulding on the three sides that show, the panel in front of the set and beside it.
    # What lies in the dark under the set has fewer texels.
    nx, ny = 26, 12
    rim = mitred(TW, TD, .010, [(.010, top - .050), (.0010, top - .0460), (0, top - .0400), (0, top - .0140), (.0019, top - .0070), (.0070, top - .0019), (.0140, top), (L, top)], nx, ny, 3)
    it.light(lengths(moved(rim, 0, middle), 0, 2, 3), 1.0, 60)
    px, py = [np.linspace(-TW / 2 + L, TW / 2 - L, nx + 1), np.linspace(middle - TD / 2 + L, middle + TD / 2 - L, ny + 1)]
    for a, b, i, j, weight, twin in ((0, nx, 0, 2, 1.0, None), (0, nx, 2, 5, .45, None), (0, 2, 5, ny, .6, (px[nx - 2] - px[0], 0, 0))):
        flat(px[a], px[b], py[i], py[j], top, b - a, j - i, weight, twin)
    prof = fillet([(-.050, .323), (-.076, .323, .004), (-.076, .285, .004), (-.070, .285)], 2)
    it.light(grid_from_profile(prof, -.4275, .4275, 14), .7, 50)
    # One door's picture serves both.
    door = grid(lambda u, v: (-x0 + (u - .5) * w, face - .0002, y0 + (v - .5) * h), 6, 7)
    it.light(door, 1.0, 40, twin=(2 * x0, 0, 0))
    for s in (-1, 1):
        edge = rbox((w, .019, h), .002, 1, (s * x0, face + .0100, y0))
        keep = [f for f in edge.f if abs(normal(edge, f)[1]) < .5]
        it.light(Shape(edge.v, keep), .25, 50, twin=None)
    it.apart = ('pulls',)
    it.aim = (-.55, .32, .08)
    return it


def moved(frame, x, y):
    out = frame.at(x, y, 0)
    out.sides = frame.sides
    return out


def pulls():
    """One turned brass pull, used on both doors. A thing of its own, or its foot would be printed on the other door."""
    it = Item('pulls', (-.4785, 0, 0))
    at = lambda s: s.moved(Matrix.Rotation(PI / 2, 4, 'X')).at(0, -.0775, .3285)
    it.add('pull', at(lathe(PULL, 72)), bpy_material('Brass') or brass_material('Brass', 31), 60)
    it.light(at(lathe([PULL[k] for k in range(1, len(PULL), 5)] + [PULL[-1]], 18)), 1.0, 70, twin=(.957, 0, 0))
    return it


def normal(shape, face):
    a, b, c = (Vector(shape.v[i]) for i in face[:3])
    return (b - a).cross(c - a).normalized()


def grid_from_profile(prof, x0, x1, n):
    """A profile of (y, z) points run along x; faces point away from the wood."""
    k = len(prof)
    verts = [(x0 + (x1 - x0) * i / n, y, z) for i in range(n + 1) for y, z in prof]
    return Shape(verts, [(i * k + j, i * k + j + 1, (i + 1) * k + j + 1, (i + 1) * k + j) for i in range(n) for j in range(k - 1)])


def shadow(name='Shadow'):
    m = Mat(name)
    return m.done((.006, .004, .003), .85)


def brass_material(name, seed, tone=(.56, .37, .145), rough=.24):
    m = Mat(name)
    tarnish = m.step(m.add(m.noise(.011, 4, .64, seed=seed), m.mul(m.hollow(.004, .3, .9), .35)), .46, .84)
    c = m.mix(tone, (.13, .080, .032), m.mul(tarnish, .8))
    marks = m.scratches(.010, .012, seed, amount=.5)
    r = m.add(m.add(rough, m.mul(tarnish, .24)), m.mul(marks, .12))
    dirt = m.mul(m.hollow(.0025, .25, .75), .8)
    c = m.mix(c, (.028, .02, .012), dirt)
    m.done(c, m.max(r, m.mul(dirt, .7)), metal=m.sub(1.0, dirt), normal=m.bump(m.noise(.006, 2, seed=seed), .00005, m.rounded(.0003)))
    return m.m


PULL = fillet([(0, .0002), (.0165, .0002), (.0165, .0016, .0008), (.0075, .0026, .003), (.0052, .0080, .004), (.0068, .0132, .004), (.0132, .0170, .004), (.0140, .0205, .003), (.0100, .0236, .004), (0, .0242)], 6)


def side_table():
    it = Item('sidetable', (1.34, 0, -.334))
    W, D, top = .810, .600, .677
    m = Mat('SideTop')
    c, h, g = wood(m, 'x', WALNUT, .15, 'y', 41)
    c = m.mix(c, (.03, .015, .008), m.mul(g['leafline'], .5))
    c, r, n = lacquer(m, c, h, .22, 42, .8, .00005, m.rounded(.0010), .4, srgb('a97c52'))
    dust = m.mul(m.step(m.noise(.05, 5, .62, seed=43), .42, .72), .08)
    m.done(m.mix(c, (.26, .23, .19), dust), m.add(r, m.mul(dust, .9)), normal=n)
    # A veneered panel inside a solid moulding with mitred corners, as on the coffee table.
    L, R = .030, .020
    rim = mitred(W, D, R, fillet([(L, top - .036), (0, top - .036, .011), (0, top, .007), (L, top)], 8), 30, 22, 16)
    it.add('edge', lengths(rim, 1, 3), oak_board('SideLip', 'x', 'z', 'y', 44, WALNUT, edge='a97c52'), 60)
    it.add('edgey', lengths(rim, 0, 2), oak_board('SideLipY', 'y', 'z', 'x', 46, WALNUT, edge='a97c52'), 60)
    it.add('top', slab(rounded_rect(W - 2 * L - .0004, D - 2 * L - .0004, .0005, 1), top - .022, top - .00015, .0003, 0, 1), m.m)
    dark = oak_board('SideApron', 'x', 'z', 'y', 45, DARK, edge='6e4a2f')
    it.add('apron', rbox((.709, .482, .070), .003, 3, (0, 0, top - .036 - .035)), dark)
    leg = oak_board('SideLeg', 'z', 'x', 'y', 47, DARK, edge='6e4a2f')
    brass = bpy_material('Brass') or brass_material('Brass', 31)
    lo = []
    for sx in (-1, 1):
        for sy in (-1, 1):
            p = (sx * .321, sy * .201)
            it.add('leg%d%d' % (sx, sy), lathe(fillet([(0, .036), (.0215, .036), (.0215, .040, .002), (.0232, .30), (.0345, .60, .01), (.0345, .612), (0, .612)], 4), 48).at(*p), leg, 50)
            it.add('cup%d%d' % (sx, sy), lathe(fillet([(0, .0015), (.0190, .0015, .001), (.0225, .0375, .001), (.0215, .0385), (0, .0385)], 4), 48).at(*p), brass, 50)
            lo.append(lathe([(.0190, .0015), (.0225, .037), (.0216, .040), (.0232, .30), (.0345, .605)], 12).at(*p))
    nx, ny = 14, 10
    it.light(grid(lambda u, v: ((u - .5) * (W - 2 * R), (v - .5) * (D - 2 * R), top), nx, ny), 1.0, 40)
    it.light(mitred(W, D, R, [(.0110, top - .036), (.0030, top - .0330), (0, top - .0250), (0, top - .0070), (.0021, top - .0021), (.0070, top), (R, top)], nx, ny, 8), 1.0, 60)
    it.light(Shape(*side_faces(rbox((.709, .482, .070), 0, 1, (0, 0, top - .071)))), .45, 40)
    it.light(merge(lo), .30, 60)
    it.aim = (1.30, .68, -.12)
    return it


def bpy_material(name):
    import bpy
    return bpy.data.materials.get(name)


def side_faces(shape):
    return shape.v, [f for f in shape.f if abs(normal(shape, f)[2]) < .5]


# --------------------------------------------------------------------------

def lamp():
    """Thrown stoneware body, reactive blue-green glaze over iron, on a turned foot."""
    it = Item('lamp', (1.254, .677, -.279))
    m = Mat('LampGlaze')
    x, y, z = m.xyz()
    ang = m.math('ARCTAN2', y, x)
    round_ = m.join(m.mul(m.math('COSINE', ang), .09), m.mul(m.math('SINE', ang), .09), m.mul(z, .30))
    # Second glaze poured over the shoulder; it ran down in tongues and pooled in a bead.
    way = m.join(m.mul(m.math('COSINE', ang), .09), m.mul(m.math('SINE', ang), .09), 0)
    run = lambda size, k: m.math('POWER', m.cells(size, vec=m.warp(shift=(k, k * .7, 0), vec=way)), 1.7)       # round below, cusped between
    tongues = m.add(m.math('SMOOTH_MIN', m.add(m.mul(run(.062, .031), .145), .050), m.add(m.mul(run(.040, .017), .090), .080), .004), m.mul(m.noise(.10, 1, vec=way, seed=51), .045))
    over = m.sub(z, tongues)
    pour = m.step(over, -.0006, .0012)
    bead = m.mul(m.step(over, -.0008, .0014), m.step(over, .0075, .0022))
    streak = m.noise(.0042, 4, .66, vec=round_, seed=52)
    under = m.mix(srgb('1b100a'), srgb('4a2813'), m.step(m.add(streak, m.mul(m.sub(m.noise(.0012, 3, .7, seed=53), .5), .3)), .36, .70))
    over_c = m.ramp(m.add(m.mul(streak, .8), m.mul(m.noise(.02, 3, seed=54), .3)), [(.30, srgb('173a3a')), (.48, srgb('2f6462')), (.64, srgb('6b968a')), (.80, srgb('b9bfa4'))])
    over_c = m.mix(over_c, srgb('0e2c30'), m.mul(bead, .75))
    c = m.mix(under, over_c, pour)
    lip = m.edges(.004, .02, .2)
    c = m.mix(c, srgb('8a5a30'), m.mul(lip, .6))
    craze = m.step(m.cells(.0060, 'DISTANCE_TO_EDGE'), .035, .010)
    c = m.mix(c, tuple(v * .5 for v in srgb('2f6462')), m.mul(m.mul(craze, pour), .35))
    c, r = grime(m, c, .07, .5, .03, 55)
    r = m.min(r, .5)
    # Glaze levels itself: what the potter's fingers left shows only as slow, broad swells.
    n = m.bump(m.noise(.030, 2, seed=56), .00035, None)
    n = m.bump(m.add(pour, m.mul(bead, .8)), .0010, n)
    n = m.bump(m.step(m.cells(.009, vec=m.warp(shift=(.2, .3, 0))), .04, .0), .00015, n, invert=True)
    m.done(c, r, normal=n)
    belly = smooth_profile([(.0610, .0352), (.0735, .0470), (.0880, .0700), (.0962, .0970), (.0966, .1230), (.0900, .1520), (.0757, .1810), (.0570, .2080), (.0402, .2310), (.0305, .2490), (.0284, .2610)], .0010, 40)
    mouth = fillet([(.0284, .2610), (.0290, .2660, .002), (.0332, .2708, .003), (.0290, .2752, .0024), (.012, .2752)], 9)
    body = fillet([(.050, .0335), (.0590, .0337, .0012), belly[0]], 5)[:-1] + belly + mouth[1:]
    wob = lambda rr, h, a: (rr * (1 + .006 * math.sin(2 * a + h * 9) + .004 * math.sin(3 * a + 1)), h)
    it.add('body', lathe(body, 200, wob), m.m, 80)
    foot = oak_board('LampFoot', 'x', 'y', 'z', 57, DARK, edge='7a5233')
    turned = fillet([(0, .0012), (.084, .0012, .002), (.0855, .009, .004), (.080, .0135, .003), (.0775, .0165, .002), (.0725, .0225, .004), (.063, .0275, .004), (.063, .0305, .001), (0, .0305)], 6)
    it.add('foot', lathe(turned, 160), foot, 50)
    brass = bpy_material('Brass') or brass_material('Brass', 31)
    ring = fillet([(0, .0300), (.0555, .0300, .0008), (.0555, .0345, .0008), (0, .0345)], 4)
    it.add('collar', lathe(ring, 120), brass, 50)
    neck = fillet([(0, .272), (.0215, .272, .001), (.0215, .2775, .001), (.0125, .2815, .003), (.0125, .300, .002), (.0165, .302, .001), (.0165, .345, .001), (0, .345)], 5)
    it.add('neck', lathe(neck, 96), brass, 50)
    it.add('stem', lathe([(0, .34), (.0055, .34), (.0055, .507), (0, .507)], 24), brass, 50)
    # Pull chain: a string of tiny balls with a bell at the end.
    beads = merge([lathe([(.0016 * math.sin(q), -.0016 * math.cos(q)) for q in np.linspace(0, PI, 7)], 10).at(.052, -.047, .345 - .0036 * i) for i in range(24)])
    it.add('chain', beads, brass, 60)
    it.add('bell', lathe(fillet([(0, .2400), (.0055, .2400, .001), (.0046, .249, .003), (.0020, .2600), (0, .2600)], 5), 32).at(.052, -.047), brass, 60)
    lo = [(.0842, .0012), (.0855, .0050), (.0850, .0100), (.0800, .0136), (.0772, .0168), (.0728, .0222), (.0640, .0270), (.0630, .0300), (.0555, .0300), (.0555, .0344)]
    it.light(lathe(lo, 48), .8, 60, relief=.5)
    # Rows closest where the outline bends most, so neither the edge nor a highlight shows a corner.
    way = np.r_[0, np.cumsum([math.dist(a, b) for a, b in zip(belly, belly[1:])])]
    turn = np.unwrap([math.atan2(b[1] - a[1], b[0] - a[0]) for a, b in zip(belly, belly[1:])])
    pace = np.r_[0, np.cumsum(np.abs(np.diff(np.r_[turn[0], turn])) + .012 * np.diff(way) / .001)]
    pick = [(float(np.interp(p, pace, [q[0] for q in belly])), float(np.interp(p, pace, [q[1] for q in belly]))) for p in np.linspace(0, pace[-1], 14)]
    it.light(lathe([(.0555, .0338)] + pick + [(.0295, .2668), (.0326, .2705), (.0300, .2748), (.0215, .2765)], 60), 1.0, 80, relief=.6)
    it.light(lathe([(.0215, .2765), (.0125, .2815), (.0125, .300), (.0165, .302), (.0165, .345), (.0055, .345), (.0055, .507)], 16), .5, 50)
    it.light(tube([(.052, -.047, .345), (.052, -.047, .260)], .0013, 4, caps=False), .5, 80)
    it.light(lathe([(0, .240), (.0055, .2404), (.0045, .249), (.0013, .260)], 10).at(.052, -.047), .8, 60)
    it.aim = (1.254, .80, -.279)
    return it


# --------------------------------------------------------------------------

def flask():
    """Lithographed tin flask with a plated neck, screw cup and bakelite handle."""
    it = Item('flask', (1.562, .677, -.181), math.radians(-24))
    R = .082
    tin = Mat('FlaskTin')
    x, y, z = tin.xyz()
    ang = tin.math('ARCTAN2', x, tin.mul(y, -1))         # the front of the flask is the middle of the sheet
    u = tin.math('FRACT', tin.math('MULTIPLY_ADD', ang, 1 / (2 * PI), .75))       # one of its two sprays
    v = tin.line(z, .034, .270)
    art = tin.image(PRINTS / 'flask.png', tin.join(u, v), extend='EXTEND').outputs[0]
    dots = tin.noise(.0006, 2, .6, seed=61)
    c = tin.mix(art, tin.mix(art, (.9, .8, .6), .06), tin.step(dots, .5, .7))
    sun = tin.step(tin.noise(.09, 2, seed=62), .35, .7)
    c = tin.mix(c, (.62, .48, .30), tin.mul(sun, .12))
    marks = tin.scratches(.028, .008, 63, amount=.5)
    rub = tin.mul(tin.edges(.0012, .03, .25), tin.step(tin.noise(.007, 4, .68, seed=64), .40, .55))
    chip = tin.step(tin.add(tin.noise(.0055, 4, .66, seed=65), tin.mul(tin.step(tin.abs(tin.sub(z, .152)), .10, .122), .10)), .735, .765)
    bare = tin.max(tin.max(rub, chip), tin.mul(marks, .55))
    c = tin.mix(c, tin.mix((.34, .33, .31), (.16, .070, .030), tin.step(tin.noise(.003, 4, .7, seed=66), .45, .65)), bare)
    r = tin.add(tin.add(.16, tin.line(tin.noise(.03, 4, .6, seed=67), .3, .7, -.03, .12)), tin.mul(bare, .25))
    n = tin.bump(tin.noise(.03, 2, seed=68), .0012)
    n = tin.bump(chip, .00008, n, invert=True)
    c, r = grime(tin, c, r, .7, .04, 69)
    tin.done(c, r, metal=tin.mul(bare, .7), normal=n)
    seam = lambda rr, h, a: (rr + (.0007 * math.exp(-((a - PI / 2) / .03) ** 2) if .036 < h < .268 else 0) - .0016 * math.exp(-(((a - 5.15) % (2 * PI)) / .16) ** 2 - ((h - .12) / .016) ** 2)
                             - .0010 * math.exp(-(((a - 4.05) % (2 * PI)) / .10) ** 2 - ((h - .215) / .011) ** 2), h)
    it.add('wall', lathe([(R - .0004, .0335)] + [(R, h) for h in np.linspace(.0345, .2695, 90)] + [(R - .0004, .2705)], 260, seam), tin.m, 80)
    plate_ = spun_z('FlaskPlate', (.62, .60, .56), .13, 70)
    enamel = plastic('FlaskCup', (.60, .52, .38), .22, .000006, .0009, .5, 71, (.55, .5, .42), .8, .0008)
    dark = plastic('FlaskHandle', (.030, .017, .011), .20, .000006, .0008, .7, 73, (.12, .07, .045), .7, .0010)
    base = fillet([(0, .0010), (.066, .0010, .002), (.074, .0004, .001), (.0835, .0060, .004), (.0838, .0330, .002), (R - .0006, .0345)], 6)
    it.add('base', lathe(base, 200), plate_, 50)
    neck = fillet([(R - .0006, .2695), (.0835, .2712, .001), (.0835, .2760, .001), (.0815, .2772), (.0800, .290, .01), (.0640, .3130, .012), (.0555, .3200, .003), (.0555, .3260, .001), (.0530, .3275)], 7)
    it.add('neck', lathe(neck, 200), plate_, 50)
    cup = fillet([(.0530, .3262), (.0535, .3275, .0004), (.0500, .3680, .008), (.0430, .3725, .003), (.030, .3728, .002), (.028, .3712), (0, .3710)], 7)
    ribs = lambda rr, h, a: (rr - (.0006 * (.5 + .5 * math.cos(a * 48)) if .333 < h < .347 else 0), h)
    dense = []
    for (r0, h0), (r1, h1) in zip(cup, cup[1:]):
        k = max(1, int(abs(h1 - h0) / .0018))
        dense += [(r0 + (r1 - r0) * q / k, h0 + (h1 - h0) * q / k) for q in range(k)]
    it.add('cup', lathe(dense + [cup[-1]], 384, ribs), enamel, 60)
    strap = smooth_path([(R - .001, 0, .112), (R + .014, 0, .110), (R + .042, 0, .126), (R + .052, 0, .165), (R + .050, 0, .210), (R + .038, 0, .243), (R + .014, 0, .256), (R - .001, 0, .254)], 12)
    ring = [(p[0], p[1]) for p in rounded_rect(.023, .0105, .0048, 6)]
    from table_items import oriented
    it.add('handle', oriented(tube(strap, 1.0, section=ring, up=(0, 1, 0))), dark, 60)
    bands = merge([rbox((.004, .030, .026), .0015, 3, (R + .0012, 0, h)) for h in (.111, .255)])
    it.add('lugs', bands, plate_, 50)
    rivets = merge([lathe([(.0030, 0), (.0028, .0010), (.0016, .0018), (0, .0020)], 20).moved(Matrix.Rotation(PI / 2, 4, 'Y')).at(R + .003, sy * .0095, h) for h in (.111, .255) for sy in (-1, 1)])
    it.add('rivets', rivets, plate_, 60)

    lo = [(.074, .0006), (.0832, .0050), (.0838, .0325), (R, .0345), (R, .10), (R, .18), (R, .2690), (.0835, .2716), (.0835, .2758), (.0805, .285), (.0720, .3030), (.0575, .3185), (.0550, .3265), (.0535, .3275), (.0512, .3560), (.0480, .3690), (.0420, .3724), (.030, .3727), (0, .3711)]
    it.light(lathe(lo, 48, start=PI / 2), 1.0, 46)
    lop = strap[::4] + [strap[-1]]
    it.light(oriented(tube(lop, 1.0, section=rounded_rect(.023, .0105, .0040, 1), up=(0, 1, 0), caps=False)), .8, 60)
    it.light(merge([rbox((.004, .030, .026), .0012, 1, (R + .0012, 0, h)) for h in (.111, .255)]), .8, 50)
    it.aim = (1.562, .86, -.181)
    return it


def spun_z(name, tone, rough, seed):
    """Plated sheet, turned about the upright axis."""
    m = Mat(name)
    x, y, z = m.xyz()
    line = m.noise(.0005, 4, .75, vec=m.join(m.mul(x, .02), m.mul(y, .02), z), seed=seed)
    haze = m.step(m.noise(.014, 4, .62, seed=seed + 1), .48, .76)
    pits = m.step(m.cells(.0045, vec=m.warp(shift=(.1, .2, .3))), .10, .03)
    pits = m.mul(pits, m.step(m.noise(.03, 2, seed=seed + 2), .48, .62))
    c = m.mix(tone, tuple(v * .55 for v in tone), m.mul(haze, .5))
    c = m.mix(c, (.12, .055, .025), pits)
    dirt = m.mul(m.hollow(.003, .25, .8), .85)
    c = m.mix(c, (.03, .024, .018), dirt)
    r = m.add(m.add(rough, m.line(line, .3, .7, -.03, .06)), m.add(m.mul(haze, .16), m.mul(m.scratches(.014, .012, seed, amount=.5), .14)))
    m.done(c, m.max(r, m.mul(m.max(dirt, pits), .6)), metal=m.sub(1.0, m.max(dirt, pits)), normal=m.bump(m.noise(.02, 2, seed=seed + 4), .0003, m.rounded(.0004)))
    return m.m


# --------------------------------------------------------------------------

def plant():
    """Aspidistra: the leathery parlour plant of every old lounge, in a clay pot."""
    it = Item('plant', (-1.431, 0, -.07), reach=.008)
    clay = Mat('Clay')
    x, y, z = clay.xyz()
    c = clay.mix(srgb('9a4f31'), srgb('b96944'), clay.step(clay.noise(.05, 5, .6, seed=81), .34, .68))
    c = clay.mix(c, srgb('7a3a24'), clay.mul(clay.step(clay.noise(.09, 3, seed=82), .5, .8), .6))
    salt = clay.step(clay.add(clay.noise(.024, 6, .70, seed=83), clay.mul(clay.step(clay.abs(clay.sub(z, .10)), .10, .0), .14)), .56, .76)
    c = clay.mix(c, srgb('d2bfa8'), clay.mul(salt, .20))
    damp = clay.step(clay.add(z, clay.mul(clay.sub(clay.noise(.05, 3, seed=84), .5), .10)), .085, .035)
    c = clay.mix(c, clay.mix(c, srgb('5d4a36'), .7), damp)
    c, r = grime(clay, c, .86, .7, .05, 85)
    n = clay.bump(clay.math('SINE', clay.mul(clay.add(z, clay.mul(clay.noise(.05, 2), .004)), 2 * PI / .0034)), .00010, clay.rounded(.0012))
    clay.done(c, r, normal=clay.bump(clay.noise(.0014, 4, .7, seed=86), .00022, n))
    pot = fillet([(.110, .0085), (.134, .0085, .004), (.196, .315, .003), (.204, .318, .003), (.212, .330, .006), (.220, .386, .006), (.212, .394, .004), (.200, .392, .003), (.193, .350), (.189, .345)], 5)
    nick = lambda rr, h, a: (rr, h - .006 * max(0, 1 - abs(((a - 4.4) % (2 * PI)) / .05 - 1)) * (h > .384))
    it.add('pot', lathe(pot, 240, nick), clay.m, 50)
    # The pot stands down in its saucer, inside a rim two fingers high.
    dish_ = fillet([(0, .001), (.158, .001, .005), (.1880, .0400, .004), (.1905, .0430, .003), (.1845, .0445, .003), (.1780, .0400, .004), (.1530, .0090, .008), (0, .0082)], 6)
    it.add('saucer', lathe(dish_, 200), clay.m, 50)
    soil = Mat('Soil')
    crumb = soil.noise(.007, 6, .74, seed=87)
    bits = soil.step(soil.cells(.013, vec=soil.warp(shift=(.4, .1, 0))), .13, .10)
    sc = soil.mix(srgb('1d140e'), srgb('4b3727'), soil.step(crumb, .32, .72))
    sc = soil.mix(sc, srgb('8d8374'), soil.mul(bits, .5))
    soil.done(sc, .95, normal=soil.bump(crumb, .004))
    bed = grid(lambda u, v: (.194 * u * math.cos(2 * PI * v), .194 * u * math.sin(2 * PI * v), .352 + .010 * float(bumps(.2 * u * math.cos(2 * PI * v), .2 * u * math.sin(2 * PI * v), 0, .05, 6)) + .008 * (1 - u)), 40, 140)
    it.add('soil', bed, soil.m, None)

    rng = np.random.default_rng(1987)
    leafm = leaf_material('Leaf', False)
    back = leaf_material('LeafBack', True)
    high_front, high_back, low_front, low_back, stems, low_stems = [], [], [], [], [], []
    n = 19
    for i in range(n):
        outer = i % 3
        a = 2 * PI * i / n * 1.0 + rng.uniform(-.16, .16) + (.5 if outer == 1 else 0)
        root = (.052 + .040 * outer / 2 + rng.uniform(-.01, .01))
        length = rng.uniform(.38, .50) * (1.08 - .10 * outer)
        stalk = rng.uniform(.13, .20) * (1.25 - .22 * outer)
        width = rng.uniform(.040, .053)
        lean = math.radians(14 + 13 * outer + rng.uniform(-5, 6))
        droop = math.radians(rng.uniform(66, 104) + 16 * outer)
        twist = rng.uniform(-.5, .5)
        fold = rng.uniform(.25, .55)
        sway = rng.uniform(-.35, .35)
        rng.uniform(0, 1)                 # skipped on purpose: keeps the leaves drawn after it as they are
        base = Vector((root * math.cos(a), root * math.sin(a), .345))
        out = Vector((math.cos(a), math.sin(a), 0))
        side0 = Vector((-out.y, out.x, 0))
        # Centre line by integrating its slope.
        path, dirs = [base], []
        steps = 60
        total = stalk + length
        for k in range(steps):
            s = (k + .5) / steps * total
            t = max(0, (s - stalk * .5) / (total - stalk * .5))
            pitch = lean + droop * t ** 1.7
            yaw = sway * t
            d = (out * math.cos(yaw) + side0 * math.sin(yaw)) * math.sin(pitch) + Vector((0, 0, math.cos(pitch)))
            path.append(path[-1] + d * (total / steps))
            dirs.append(d)
        dirs.append(dirs[-1])

        def point(t):
            f = min(max(t, 0), 1) * steps
            k = min(int(f), steps - 1)
            return path[k].lerp(path[k + 1], f - k), dirs[k].lerp(dirs[k + 1], f - k).normalized()
        t0 = stalk / total
        ripple = rng.uniform(0, 6)

        def blade(u, v, lift=0.0, t0=t0, width=width, fold=fold, twist=twist, ripple=ripple, length=length, point=point, seed=i):
            # u across -1..1, v along 0..1
            p, d = point(t0 + (1 - t0) * v)
            side = d.cross(Vector((0, 0, 1)))
            side = side.normalized() if side.length > 1e-3 else side0
            up = side.cross(d).normalized()
            roll = twist * v
            s2 = side * math.cos(roll) + up * math.sin(roll)
            u2 = up * math.cos(roll) - side * math.sin(roll)
            w = width * (math.sin(PI * min(1, v) ** .72) ** .78) + .0024 * (1 - v)
            q = w * u
            bend = fold * abs(u) ** 1.5 * w * .75
            wave = .0035 * math.sin(v * 17 + ripple + (1.7 if u > 0 else 0)) * abs(u) ** 2 * math.sin(PI * v)
            return p + s2 * q + u2 * (bend + wave + lift)
        nu, nv = 24, 64
        uv = [[(col / nu, row / nv) for col, row in ((c0, r0), (c0 + 1, r0), (c0 + 1, r0 + 1), (c0, r0 + 1))] for r0 in range(nv) for c0 in range(nu)]
        uv = [[((p[0] + i), p[1]) for p in q] for q in uv]
        f = grid(lambda u, v: blade(u * 2 - 1, v, .0004), nu, nv)
        up_first = normal(f, f.f[len(f.f) // 3])
        f.uv = uv
        b = grid(lambda u, v: blade(u * 2 - 1, v, -.0004), nu, nv)
        b = Shape(b.v, [q[::-1] for q in b.f], [q[::-1] for q in uv])
        mu, mv = 4, 9
        lf = grid(lambda u, v: blade(u * 2 - 1, v), mu, mv)
        lf = roll_out(lf, mu)
        lb = Shape(lf.v, [q[::-1] for q in lf.f], [q[::-1] for q in lf.uv])
        if up_first.z < 0:                 # grid ran the other way: swap the faces
            f, b = Shape(f.v, [q[::-1] for q in f.f], [q[::-1] for q in f.uv]), Shape(b.v, [q[::-1] for q in b.f], [q[::-1] for q in b.uv])
            lf, lb = lb, lf
        high_front.append(f); high_back.append(b); low_front.append(lf); low_back.append(lb)
        line = [point(t0 * k / 8)[0] for k in range(9)]
        stems.append(tube(line, lambda t: .0042 - .0012 * t, 12, caps=False))
        low_stems.append(tube(line[::4], lambda t: .0042 - .0012 * t, 5, caps=False))
    it.add('blades', merge(high_front), leafm, None)
    it.add('backs', merge(high_back), back, None)
    stalkm = Mat('Stalk')
    sx, sy, sz = stalkm.xyz()
    stalkm.done(stalkm.mix(srgb('6b5a34'), srgb('41602c'), stalkm.step(sz, .37, .47)), .45, normal=stalkm.bump(stalkm.noise(.002, 2), .0002))
    it.add('stalks', merge(stems), stalkm.m, 80)
    it.light(lathe([(.134, .0092), (.165, .165), (.196, .315), (.206, .320), (.213, .335), (.2195, .384), (.212, .394), (.200, .392), (.192, .352)], 56), .75, 50)
    it.light(lathe([(.1570, .0015), (.1615, .0060), (.1872, .0390), (.1895, .0432), (.1845, .0443), (.1785, .0405), (.1570, .0140), (.1500, .0094), (.130, .0085)], 56), .7, 60)
    it.light(lathe([(.192, .354), (.10, .358), (0, .361)], 20), .5, 60)
    it.light(merge(low_front), 1.0, 180, thin=.15, relief=.3)
    it.light(merge(low_back), .5, 180, thin=.15, relief=.3)
    it.light(merge(low_stems), .5, 180)
    it.aim = (-1.35, .72, .0)
    return it


def leaf_material(name, under):
    m = Mat(name)
    uv = m.node('TexCoord').outputs['UV']
    u, v, _ = m.xyz(uv)
    leaf = m.math('FLOOR', u)
    q = m.sub(m.math('FRACT', u), .5)
    d = m.abs(q)
    p = m.join(m.mul(q, .10), m.mul(v, .45), leaf)
    mine = m.node('TexWhiteNoise', {'W': leaf}, noise_dimensions='1D').outputs[0]
    # Parallel veins sweep from the stalk to the tip.
    vein = m.math('SINE', m.add(m.mul(d, 2 * PI * 30), m.mul(m.noise(.05, 2, vec=p), 5)))
    fine = m.math('SINE', m.mul(d, 2 * PI * 105))
    mid = m.step(d, .022, .008)
    blotch = m.noise(.035, 4, .6, vec=p, seed=91)
    deep, mid_c, pale = srgb('223d1b'), srgb('3a5e2a'), srgb('66843f')
    c = m.mix(deep, mid_c, m.step(m.add(blotch, m.mul(m.sub(mine, .5), .3)), .32, .72))
    c = m.mix(c, pale, m.mul(m.step(vein, .3, 1.0), .22))
    c = m.mix(c, srgb('7c8a4c'), m.mul(mid, .55))
    if under:
        c = m.mix(c, srgb('5f7a48'), .55)
    # Browned tips and nibbled, papery margins on the older leaves.
    old = m.step(mine, .25, .9)
    tip = m.step(m.add(v, m.mul(m.sub(m.noise(.02, 4, .65, vec=p, seed=92), .5), .16)), m.lerp(1.02, .90, old), m.lerp(1.05, .95, old))
    rim = m.step(m.add(d, m.mul(m.sub(m.noise(.03, 4, .65, vec=p, seed=93), .5), .12)), .478, .515)
    dry = m.max(tip, m.mul(rim, old))
    yellow = m.step(m.add(v, m.mul(m.noise(.03, 3, vec=p, seed=94), .12)), m.lerp(1.0, .86, old), m.lerp(1.1, 1.02, old))
    c = m.mix(c, srgb('8d8a3a'), m.mul(yellow, .7))
    c = m.mix(c, m.mix(srgb('6b4a28'), srgb('a98955'), m.noise(.006, 3, .7, vec=p)), dry)
    spots = m.step(m.cells(.024, vec=p), .075, .055)
    c = m.mix(c, srgb('5b4a26'), m.mul(m.mul(spots, old), .8))
    dust = m.step(m.noise(.05, 5, .62, vec=p, seed=95), .42, .76)
    c = m.mix(c, srgb('8f8b78'), m.mul(dust, .10 if under else .18))
    r = m.add(m.add(.56 if under else .50, m.mul(dust, .10)), m.mul(dry, .4))
    n = m.bump(m.add(m.mul(vein, .5), m.mul(fine, .14)), .00022)
    n = m.bump(mid, .0012, n, invert=not under)
    n = m.bump(m.noise(.03, 3, vec=p, seed=96), .0025, n)
    return m.done(c, m.min(r, .9), normal=n, through=.12)


# --------------------------------------------------------------------------

CLOCK_Y = 2.083
# Length, tail, width at the pin and at the tip, height above the dial's back; drawn pointing at twelve.
HANDS = ((.096, .024, .0105, .0070, .0850), (.146, .030, .0078, .0046, .0905), (.156, .048, .0026, .0014, .0955))


def clock():
    """Station-style wall clock: varnished rim, printed dial, painted hands, domed centre cap."""
    it = Item('clock', (0, CLOCK_Y, -.942))
    from controls import stand
    rim = Mat('ClockRim')
    x, y, z = rim.xyz()
    c, h, g = wood(rim, 'x', DARK, 0, 'z', 101, 'y', 1.2)
    c, r, n = lacquer(rim, c, h, .20, 102, .6, .00005, rim.rounded(.0008), .4, srgb('7a5233'))
    rim.done(c, r, normal=n)
    prof = fillet([(.205, .0), (.212, .004, .003), (.214, .050, .016), (.204, .0860, .014), (.193, .0880, .003), (.1905, .0800, .003), (.1895, .0700)], 8)
    it.add('rim', stand(lathe(prof, 200)), rim.m, 50)
    brass = bpy_material('Brass') or brass_material('Brass', 31)
    it.add('bezel', stand(lathe(fillet([(.1930, .078), (.1930, .0885, .0014), (.1885, .0900, .0014), (.1850, .0860, .001), (.1845, .0720)], 5), 200)), brass, 50)
    face = Mat('ClockFace')
    art = face.sheet(PRINTS / 'clock.png', (.400, .400), 'xz', data=True, extend='EXTEND').outputs[0]
    x, y, z = face.xyz()
    rr = face.hyp(x, z)
    cream = face.mix((.66, .60, .47), (.56, .485, .345), face.step(face.add(rr, face.mul(face.sub(face.noise(.05, 4, .6, seed=103), .5), .07)), .10, .185))
    cream = face.mix(cream, (.42, .33, .21), face.mul(face.step(rr, .176, .1855), .55))
    foxing = face.step(face.noise(.009, 3, .6, seed=104), .70, .80)
    cream = face.mix(cream, (.45, .34, .21), face.mul(foxing, .35))
    ink = face.mul(art, face.step(face.noise(.0011, 3, .7, seed=105), .16, .30))
    face.done(face.mix(cream, (.018, .016, .016), ink), .66)
    it.add('face', stand(lathe([(.1890, .0760), (0, .0760)], 128)), face.m, 50)
    it.add('cap', stand(lathe(fillet([(.0098, .078), (.0098, .0980, .0015), (.0078, .1005, .003), (0, .1014)], 5), 64)), brass, 60)
    it.light(stand(lathe([(.2115, .002), (.214, .046), (.2095, .076), (.2000, .0865), (.1930, .0884), (.1885, .0898), (.1850, .0855), (.1846, .0760)], 72)), .55, 60)
    it.light(stand(grid(lambda u, v: (.1848 * u * math.cos(2 * PI * v), .1848 * u * math.sin(2 * PI * v), .0760), 4, 72)), 1.0, 60, even=120)
    it.light(stand(lathe([(.0098, .078), (.0097, .0985), (.0066, .1008), (0, .1014)], 14)), .8, 60)
    it.aim = (0, CLOCK_Y, -.85)
    return it


def hands():
    """The three hands, all pointing at twelve. The player turns them, so their maps must not depend on the angle."""
    it = Item('hands', (0, CLOCK_Y, -.942), reach=.0015)
    from controls import stand
    black = plastic('ClockHand', (.016, .015, .015), .34, .000004, .0008, .3, 106)
    red = plastic('ClockSecond', (.42, .030, .012), .32, .000004, .0008, .3, 108)
    for k, (length, tail, w0, w1, z) in enumerate(HANDS):
        outline = [(-w0 * .40, -tail), (w0 * .40, -tail), (w0 / 2, 0), (w1 / 2, length - w1 * .4), (0, length), (-w1 / 2, length - w1 * .4), (-w0 / 2, 0)]
        s = slab(outline, z, z + .0012, .0003, 0, 2, (True, True))
        if k == 2:
            disc = [(.0075 * math.cos(q), -.036 + .0075 * math.sin(q)) for q in np.linspace(0, 2 * PI, 32, False)]
            s = s + slab(disc, z - .0001, z + .0012, .0003, 0, 2)
        it.add('hand%d' % k, stand(s), red if k == 2 else black, 50)
        flat = Shape([(x, y, z + .0012) for x, y in outline], [(0, 1, 2, 6), (6, 2, 3, 5), (5, 3, 4)])
        if k == 2:
            flat = flat + Shape([(.0075 * math.cos(q), -.036 + .0075 * math.sin(q), z + .0013) for q in np.linspace(0, 2 * PI, 24, False)], [tuple(range(24))])
        it.light(stand(flat), 1.0, 180, hand=k + 1)
    it.aim = (0, CLOCK_Y, -.85)
    return it


ITEMS = dict(table=coffee_table, console=console, pulls=pulls, sidetable=side_table, lamp=lamp, flask=flask, plant=plant, clock=clock, hands=hands)
