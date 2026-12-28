"""The small fittings that hold a room together: brass lines, wall battens, the rug's border,
lamp hardware, door lock, light switch and the feet under the television."""
import math

import numpy as np
from mathutils import Matrix, Vector

from kit import Item, Mat, PI, Shape, fillet, grid, lathe, merge, mitred, plate, rbox, rounded_rect, slab, srgb, tube
from controls import spun
from furniture import DARK, bpy_material, brass_material, normal, oak_board
from table_items import plastic

RUG = (0, 1.82, 2.50, 2.75)            # centre x, z and size
BAND = .172
RUG_HIGH = .0092                       # its field lies .7 mm lower (shell() in build_vhs_room.py)


def brass():
    return bpy_material('Brass') or brass_material('Brass', 31)


def side(shape, *keep):
    """Only the faces of a box whose normals point along one of `keep`."""
    keep = [Vector(k) for k in keep]
    return Shape(shape.v, [f for f in shape.f if max(normal(shape, f).dot(k) for k in keep) > .6])


def run_x(length, y, z, w, h, out):
    """A bead along x: face towards `out` (+1 is Blender +y) plus its top, split for the light."""
    n = max(2, round(length / .22))
    front = [(y - out * w / 2, z + h / 2), (y + out * w / 2, z + h / 2), (y + out * w / 2, z - h / 2)]
    pts = [(-length / 2 + length * i / n, a, b) for i in range(n + 1) for a, b in front]
    f = [(i * 3 + j, i * 3 + j + 1, (i + 1) * 3 + j + 1, (i + 1) * 3 + j) for i in range(n) for j in range(2)]
    return Shape(pts, f if out < 0 else [q[::-1] for q in f])


def lines(wall, front, rear):
    """Brass bead in the dado rail and the battens below it, on all four walls."""
    it = Item('lines', (0, 0, 0))
    # Old gold paint: real metal this thin would break up into sparks at three millimetres a texel.
    gilt = Mat('DadoLine')
    m = gilt.done((.235, .150, .062), .77)
    umber = oak_board('Batten', 'z', 'x', 'y', 61, DARK, edge='6e4a2f', wear=.4)
    umbery = oak_board('BattenY', 'z', 'y', 'x', 62, DARK, edge='6e4a2f', wear=.4)
    middle, depth = -(front + rear) / 2, rear - front
    for s, z in ((-1, front), (1, rear)):                   # s is Godot z's sign
        y = -z + s * .0505                                  # Blender y just in front of the rail
        bead = run_x(wall * 2, y, .850, .005, .004, s)
        it.add('bead%d' % s, bead, m, 30)
        it.light(bead, .32, 30)
        xs = [i * .167 for i in range(-10, 11)]
        one = side(rbox((.008, .014, .716), .0012, 1, (xs[0], -z + s * .006, .46)), (0, s, 0), (1, 0, 0), (-1, 0, 0))
        one = split_z(xs[0], -z + s * .006, .008, .014, .102, .818, 'y', s)
        it.add('batten%d' % s, merge([one.at(x - xs[0]) for x in xs]), umber, 40)
        it.light(one, .28, 40, twin=[(x - xs[0], 0, 0) for x in xs[1:]])
    for s in (-1, 1):
        x = s * (wall - .066)
        bead = run_x(depth, 0, 0, .005, .004, 1).moved(Matrix.Rotation(PI / 2 if s > 0 else -PI / 2, 4, 'Z'))
        bead = bead.at(x, middle, .850)
        # The bead's outer face must look into the room.
        it.add('beadside%d' % s, bead, m, 30)
        it.light(bead, .32, 30)
        ys = [middle + i * .166 for i in range(-11, 12)]
        ys = [y for y in ys if -rear + .02 < y < -front - .02]
        one = split_z(s * (wall - .006), ys[0], .014, .008, .102, .818, 'x', -s)
        it.add('battenside%d' % s, merge([one.at(0, y - ys[0]) for y in ys]), umbery, 40)
        it.light(one, .28, 40, twin=[(0, y - ys[0], 0) for y in ys[1:]])
    return it


def split_z(x, y, w, d, z0, z1, axis, out):
    """Three visible sides of an upright strip standing on a wall; `out` points into the room."""
    a, b = w / 2, d / 2
    if axis == 'y':
        prof = [(-a, -out * b), (-a, out * (b - .001)), (-a + .001, out * b), (a - .001, out * b), (a, out * (b - .001)), (a, -out * b)]
        flip = out > 0
    else:
        prof = [(-out * a, -b), (out * (a - .001), -b), (out * a, -b + .001), (out * a, b - .001), (out * (a - .001), b), (-out * a, b)]
        flip = out < 0
    n, k = 4, len(prof)
    v = [(x + px, y + py, z0 + (z1 - z0) * i / n) for i in range(n + 1) for px, py in prof]
    f = [(i * k + j, i * k + j + 1, (i + 1) * k + j + 1, (i + 1) * k + j) for i in range(n) for j in range(k - 1)]
    return Shape(v, [q[::-1] for q in f] if flip else f)


def rug():
    """Flat-woven border: overcast edge, wine band with a stepped diamond that turns the corners whole,
    tobacco guard lines."""
    cx, cz, w, d = RUG
    it = Item('rug', (cx, 0, cz))
    m = Mat('RugBorder')
    x, y, _ = m.xyz()
    a = m.sub(w / 2, m.abs(x))
    b = m.sub(d / 2, m.abs(y))
    q = m.min(a, b)                                                     # distance in from the edge
    side_ = m.step(m.sub(a, b), -.0004, .0004)                          # 1 along the two short ends
    # Counted from the middle of one corner figure to the next, so each side holds a whole number.
    centre = .096
    count = [(size - 2 * centre) / round((size - 2 * centre) / .104) for size in (w, d)]
    along = m.lerp(m.sub(b, centre), m.sub(a, centre), side_)
    unit = m.lerp(count[1], count[0], side_)
    snap = lambda v, s: m.mul(m.math('FLOOR', m.add(m.math('DIVIDE', v, s), .5)), s)
    knot = .0052
    q2, a2 = snap(q, knot), snap(along, knot)
    wool = m.noise(.0032, 3, .7, vec=m.join(x, y, 0), seed=71)
    dye = m.noise(.045, 3, .55, vec=m.join(m.mul(x, .3), y, 0), seed=72)
    dark, fig, tobacco, bone = srgb('21150f'), srgb('4a1a22'), srgb('8a6536'), srgb('b09a72')
    s = m.math('PINGPONG', a2, m.mul(unit, .5))                         # distance to the nearest figure's middle
    diamond = m.add(m.abs(m.sub(q2, centre)), m.mul(s, .92))
    c = m.mix(fig, tobacco, m.step(diamond, .0335, .0330))
    c = m.mix(c, dark, m.step(diamond, .0235, .0230))
    c = m.mix(c, bone, m.step(diamond, .0125, .0120))
    guard = m.max(m.step(m.abs(m.sub(q2, .040)), .0052, .0047), m.step(m.abs(m.sub(q2, .152)), .0052, .0047))
    c = m.mix(c, tobacco, guard)
    c = m.mix(m.tint(c, .80), m.tint(c, 1.14), m.step(m.add(m.mul(wool, .7), m.mul(dye, .3)), .34, .66))
    tuft = m.mul(m.abs(m.math('SINE', m.mul(x, PI / knot))), m.abs(m.math('SINE', m.mul(y, PI / knot))))
    # The edge is whipped with thick wool yarn, turn beside turn across the border.
    bound = m.step(q, .0172, .0166)
    turn = m.line(m.math('PINGPONG', m.add(along, m.mul(q, .35)), .0055), 0, .0055)
    strand = m.noise(.0016, 2, .6, vec=m.join(m.mul(x, .5), m.mul(y, .5), 0), seed=74)
    whip = m.mix(srgb('2f1015'), srgb('5b2129'), m.add(m.mul(turn, .75), m.mul(strand, .25)))
    c = m.mix(m.mix(c, dark, m.step(q, .0200, .0186)), whip, bound)
    high = m.lerp(m.add(m.mul(tuft, .5), wool), m.mul(m.math('SQRT', turn), .9), bound)
    n = m.bump(high, .0022)
    m.done(c, .95, normal=n, pile=.90)
    hi = RUG_HIGH
    CORNER = .012
    it.add('border', mitred(w, d, CORNER, fillet([(0, 0), (0, hi, .0048), (BAND, hi)], 6), 1, 1, 8), m.m, None)
    n = 10
    for sy in (-1, 1):
        y0, y1 = sorted((sy * (d / 2 - CORNER), sy * (d / 2 - BAND)))
        it.light(grid(lambda u, v: ((u - .5) * (w - 2 * CORNER), y0 + (y1 - y0) * v, hi), n * 2, 2), .85, 40)
    for sx in (-1, 1):
        x0, x1 = sorted((sx * (w / 2 - CORNER), sx * (w / 2 - BAND)))
        it.light(grid(lambda u, v: (x0 + (x1 - x0) * u, (v - .5) * (d - 2 * BAND), hi), 2, n * 2), .85, 40)
    # The rounded, whipped edge stands off the floor.
    it.light(mitred(w, d, CORNER, [(0, .0004), (0, .0046), (.0015, .0079), (.0048, hi), (CORNER, hi)], n * 2, n * 2, 3), .85, 70)
    it.aim = (.9, .02, 1.0)
    return it


def frames(art_x, art_y):
    """Slim brass slips inside the two picture frames."""
    it = Item('frames', (0, 0, 0))
    m = brass()
    parts = [rbox((.006, .007, .930), .0012, 2, (-art_x + s * .322, .873, art_y)) for s in (-1, 1)]
    parts += [rbox((.640, .007, .006), .0012, 2, (-art_x, .873, art_y + s * .461)) for s in (-1, 1)]
    for k, p in enumerate(parts):
        for s in (0, 1):
            it.add('slip%d%d' % (k, s), p.at(2 * art_x * s), m, 40)
    low = [rbox((.006, .007, .930), 0, 1, (-art_x + s * .322, .873, art_y)) for s in (-1, 1)]
    low += [rbox((.640, .007, .006), 0, 1, (-art_x, .873, art_y + s * .461)) for s in (-1, 1)]
    for p in low:
        it.light(side(p, (0, -1, 0)), .5, 30, twin=(2 * art_x, 0, 0))
        inner = Vector((-art_x, .873, art_y)) - sum((Vector(v) for v in p.v), Vector()) / len(p.v)
        axis = Vector((math.copysign(1, inner.x), 0, 0)) if abs(inner.x) > abs(inner.z) else Vector((0, 0, math.copysign(1, inner.z)))
        it.light(side(p, axis), .3, 30, twin=(2 * art_x, 0, 0))
    return it


def pelmet(wall, a, b):
    """Brass line under the curtain pelmet, and the light switch by the door."""
    it = Item('pelmet', (0, 0, 0))
    length, mid = b - a + .10, -(a + b) / 2
    bar = side(rbox((.004, length, .006), 0, 1, (wall - .154, mid, 2.115)), (-1, 0, 0))
    it.add('line', bar, brass(), 30)
    it.light(bar, .3, 30)
    return it


def switch(wall, z):
    it = Item('switch', (-wall, 1.18, z), reach=.003)
    turn = Matrix.Rotation(PI / 2, 4, 'Z') @ Matrix.Rotation(PI / 2, 4, 'X')   # board x -> along the wall, z -> into the room
    ivory = plastic('SwitchPlate', srgb('cfc09c'), .34, .000006, .0007, .5, 111, srgb('a8946a'), 1.0, .0010)
    rocker = plastic('SwitchRocker', srgb('d8ccaa'), .28, .000004, .0007, .6, 113, srgb('9d8a62'), .9, .0008)
    pit = Mat('SwitchPit')
    pit.done((.02, .017, .013), .8)
    o = rounded_rect(.076, .118, .006, 8)
    hole = rounded_rect(.0335, .0560, .0016, 4)
    it.add('plate', slab(o, 0, .0062, .0030, 0, 6, (True, False)).moved(turn), ivory, 60)
    it.add('front', plate([(x * .9999, y * .9999) for x, y in rounded_rect(.070, .112, .003, 8)], [hole], .003, .0062).moved(turn), ivory, 40)
    it.add('pit', slab(hole, .0005, .0010).moved(turn), pit.m)
    tilt = math.radians(5)
    key = slab(rounded_rect(.0322, .0547, .0012, 4), -.006, .0034, .0009, 0, 3).at(0, 0, .0052, tilt)
    it.add('rocker', key.moved(turn), rocker, 50)
    for s in (-1, 1):
        head = slab([(.0031 * math.cos(q), .0031 * math.sin(q)) for q in np.linspace(0, 2 * PI, 32, False)], .004, .0070, .0006, 0, 3).at(0, s * .0438)
        it.add('screw%d' % s, head.moved(turn), spun('SwitchScrew%d' % s, (.50, .47, .40), .3, 115), 50)
        it.add('slot%d' % s, rbox((.0052, .0008, .0008), .0001, 1).at(0, s * .0438, .0069, 0, 0, .3 + s * .5).moved(turn), pit.m)
    it.light(slab(rounded_rect(.076, .118, .006, 2), 0, .0062, .0026, 0, 1, (False, True)).moved(turn), 1.0, 60)
    it.light(slab(rounded_rect(.0322, .0547, .0012, 1), .0, .0034, .0008, 0, 1, (False, True)).at(0, 0, .0052, tilt).moved(turn), 1.0, 50)
    it.aim = (-wall, 1.18, z)
    return it


def lock(x, z):
    """Brass escutcheon, turned knob and two hinge barrels. `z` is the door's face (it looks towards -z)."""
    it = Item('lock', (x - .386, .945, z), reach=.003)
    m = brass()
    face = Matrix(((-1, 0, 0, 0), (0, 0, 1, 0), (0, 1, 0, 0), (0, 0, 0, 1)))    # board z -> into the room, y up
    back = slab(rounded_rect(.062, .178, .014, 10), 0, .0036, .0016, 0, 4)
    it.add('plate', back.moved(face), m, 50)
    prof = fillet([(0, .003), (.0230, .003), (.0230, .0075, .002), (.0115, .0110, .003), (.0105, .034, .006), (.0215, .042, .008), (.0292, .056, .010), (.0262, .070, .010), (.014, .0762, .010), (0, .0768)], 8)
    it.add('knob', lathe(prof, 96).at(0, .023).moved(face), m, 60)
    pit = Mat('KeyHole')
    pit.done((.004, .003, .003), .8)
    hole = lathe([(0, .0037), (.0042, .0037)][::-1], 24).at(0, -.045) + rbox((.0034, .013, .0004), 0, 1, (0, -.052, .0037))
    it.add('hole', hole.moved(face), pit.m)
    for sy in (-1, 1):
        s = slab([(.0030 * math.cos(q), .0030 * math.sin(q)) for q in np.linspace(0, 2 * PI, 28, False)], .002, .0046, .0006, 0, 3).at(0, sy * .078)
        it.add('screw%d' % sy, s.moved(face), m, 50)
    hinge = merge([lathe(fillet([(0, 0), (.0085, 0, .001), (.0085, .0354, .001), (0, .0354)], 3), 32).at(.853, .028, h + .0372 * k) for h in (-.732, .810) for k in range(3)])
    it.add('hinge', hinge.at(0, .0, 0), m, 50)
    it.light(slab(rounded_rect(.062, .178, .014, 3), 0, .0036, .0014, 0, 1, (False, True)).moved(face), .8, 50)
    it.light(lathe([(.0230, .0036), (.0228, .0070), (.0115, .0110), (.0105, .032), (.0200, .0405), (.0285, .052), (.0283, .062), (.0215, .0725), (.0100, .0764), (0, .0768)], 24).at(0, .023).moved(face), .8, 70)
    it.light(lathe([(0, 0), (.0085, .0005), (.0085, .1115), (0, .112)], 10).at(.853, .028, -.732), .4, 60, twin=(0, 0, 1.542))
    it.aim = (x - .386, .945, z)
    return it


def feet():
    """Dark blocks that lift the television off the bench."""
    it = Item('feet', (0, 0, 0))
    m = oak_board('SetFoot', 'x', 'z', 'y', 65, DARK, edge='6e4a2f')
    b = rbox((.165, .369, .046), .003, 3, (-.497, .241, .5825))
    for s in (0, 1):
        it.add('foot%d' % s, b.at(.994 * s), m)
    # Its corners stand clear of the bench and the set: a buried corner takes no light and blackens the whole face.
    low = side(rbox((.165, .369, .0420), 0, 1, (-.497, .241, .5823)), (0, -1, 0), (1, 0, 0), (-1, 0, 0))
    it.light(low, .4, 30, twin=(.994, 0, 0))
    # Moulded cooling louvres in either flank of the case.
    ribs = plastic('SetVent', (.012, .0115, .011), .5, .00003, .0008, .6, 117)
    for s in (-1, 1):
        rows = [split_z(s * .7055, .31 - .012 * i, .004, .0062, 1.10, 1.29, 'x', s) for i in range(17)]
        it.add('vent%d' % s, merge(rows), ribs, 40)
        it.light(rows[0], .5, 40, twin=[(0, -.012 * i, 0) for i in range(1, 17)])
    return it


def pendant():
    """Bronzed gallery and stem of the ceiling lamp."""
    it = Item('pendant', (0, 0, 1.635), reach=.005)
    # Bronze lacquer, not bare metal: a hand's breadth from the glowing bowl a mirror shows the lit
    # ceiling in hard patches, which look like bites out of its edge.
    m = plastic('PendantBronze', (.070, .043, .022), .46, .00001, .0009, .35, 131, scuff=(.12, .08, .045), dust=.2)
    n = 128
    # It ends in a rolled edge just clear of the ceiling.
    rose = [(0, 2.378), (.046, 2.378, .004), (.060, 2.392, .02), (.100, 2.4085, .006), (.1075, 2.4110, .002), (.1085, 2.4150, .002), (.1060, 2.4186)]
    it.add('rose', lathe(fillet(rose, 6), n), m, 60)
    it.add('stem', lathe([(.0135, 2.266), (.0135, 2.382)], 48), m, 60)
    it.add('collar', lathe(fillet([(.0135, 2.300), (.020, 2.300, .002), (.020, 2.312, .002), (.0135, 2.312)], 4), 64), m, 60)
    gallery = fillet([(.262, 2.2030), (.2840, 2.2010, .002), (.2850, 2.2080, .002), (.2790, 2.2100, .001), (.2860, 2.2120, .002), (.2855, 2.2200, .003), (.274, 2.2230, .004), (.180, 2.2450, .05), (.070, 2.2620, .02), (.050, 2.2770, .006), (.0135, 2.2790)], 6)
    it.add('gallery', lathe(gallery, 200), m, 50)
    # Turned things under a bright ceiling: the light round each ring is evened out.
    it.light(lathe([(.010, 2.3782), (.0445, 2.3790), (.0530, 2.3870), (.0660, 2.3950), (.099, 2.4082), (.1070, 2.4108), (.1086, 2.4150), (.1060, 2.4186)], 36), .45, 60, even=80, relief=.3)
    it.light(lathe([(.0135, 2.274), (.0135, 2.382)], 12), .35, 60, even=80)
    it.light(lathe([(.2640, 2.2026), (.2825, 2.2010), (.2850, 2.2060), (.2856, 2.2140), (.2838, 2.2205), (.274, 2.2232), (.180, 2.2440), (.070, 2.2618), (.050, 2.2765), (.0135, 2.2792)], 48), .45, 60, even=80, relief=.3)
    it.aim = (0, 2.2, 1.635)
    return it


def shade():
    """Rolled brass rims of the pleated shade."""
    it = Item('shade', (1.254, 0, -.279))
    m = brass()
    for y, r in ((1.016, .2145), (1.300, .1375)):
        sec = lambda k, n: [(r + .0045 * math.cos(q), y + .0045 * math.sin(q)) for q in np.linspace(-PI, PI, n)]
        it.add('rim%d' % (y * 10), lathe(sec(0, 17), 160), m, 80)
        it.light(lathe(sec(0, 7), 40), .45, 80)
    spider = merge([tube([(.0055 * math.cos(q), .0055 * math.sin(q), 1.187), (.136 * math.cos(q), .136 * math.sin(q), 1.292)], .0020, 10) for q in (.3, .3 + 2 * PI / 3, .3 + 4 * PI / 3)])
    it.add('spider', spider, m, 60)
    it.light(merge([tube([(.0055 * math.cos(q), .0055 * math.sin(q), 1.187), (.136 * math.cos(q), .136 * math.sin(q), 1.292)], .0020, 4, caps=False) for q in (.3, .3 + 2 * PI / 3, .3 + 4 * PI / 3)]), .3, 80)
    return it


WALL, FRONT, REAR = 1.84, -.95, 3.35         # as in build_vhs_room.py
ITEMS = dict(lines=lambda: lines(WALL, FRONT, REAR), rug=rug, frames=lambda: frames(1.39, 1.78), pelmet=lambda: pelmet(WALL, .42, 2.02),
             switch=lambda: switch(WALL, 2.72), lock=lambda: lock(-1.17, REAR - .081), feet=feet, pendant=pendant, shade=shade)
