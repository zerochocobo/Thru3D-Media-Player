"""The television's front: moulded frame, louvred grilles, rotary knobs, push keys, tuner
glass and aerials. Local origin is the foot of each group on the front panel; local axes
are Blender's, so the viewer looks along +y and the front faces -y."""
import math

import numpy as np
from mathutils import Matrix

from kit import Item, Mat, PI, PRINTS, Shape, dish, fillet, grid, key, lathe, merge, mitred, plate, rbox, rounded_rect, slab
from table_items import grime, plastic

PANEL = -.008            # front face of the cabinet, Godot z
UP = Matrix.Rotation(PI / 2, 4, 'X')      # lay out in x,y with +z towards the viewer
BLACK = (.0135, .0132, .0135)


def stand(shape):
    """From a drawing board (x right, y up, z towards you) to the front of the set."""
    return shape.moved(UP)


def screen_print(m, name, size, dx=0.0, dy=0.0, strength=1.0, seed=0.0):
    art = m.sheet(PRINTS / (name + '.png'), size, 'xz', (dx, dy), extend='EXTEND').outputs[0]
    lum = m.node('RGBToBW', {0: art}).outputs[0]
    kept = m.mul(m.step(lum, .06, .45), m.step(m.noise(.0012, 4, .7, seed=seed), .16, .34))
    return art, m.mul(kept, strength)


def spun(name, tone=(.62, .60, .57), rough=.24, seed=0.0, centre=(0, 0), painted=None):
    """Turned aluminium: rings about the axis, bright where the edge was cut."""
    m = Mat(name)
    x, y, z = m.xyz()
    r = m.hyp(m.sub(x, centre[0]), m.sub(z, centre[1]))
    turn = m.noise(.00022, 5, .8, vec=m.join(r, 0, 0), seed=seed)
    broad = m.noise(.0025, 2, .6, vec=m.join(r, 0, 0), seed=seed + 1)
    c = m.mix(tone, tuple(v * .72 for v in tone), m.step(m.add(m.mul(turn, .7), m.mul(broad, .3)), .35, .68))
    haze = m.noise(.012, 4, .62, seed=seed + 2)
    c = m.mix(c, tuple(v * .62 for v in tone), m.mul(m.step(haze, .50, .76), .45))
    marks = m.scratches(.012, .012, seed, amount=.5)
    rr = m.add(m.add(rough, m.line(turn, .3, .7, -.05, .08)), m.add(m.mul(marks, .15), m.mul(m.step(haze, .45, .75), .16)))
    metal = 1.0
    n = m.bump(turn, .00002, m.rounded(.00025))
    if painted:
        n, c, rr, metal = painted(m, n, c, rr)
    dirt = m.mul(m.hollow(.0025, .25, .8), .8)
    c = m.mix(c, (.03, .026, .02), dirt)
    m.done(c, m.max(rr, m.mul(dirt, .7)), metal=m.mul(metal, m.sub(1.0, dirt)), normal=n)
    return m.m


def fluted(radius, z0, z1, flutes, depth, n_per=8, crown=.0012, taper=.0006):
    """Knob skirt with rounded grip flutes, softened towards both ends."""
    n = flutes * n_per
    zs = np.r_[np.linspace(z0, z0 + .0016, 5), np.linspace(z0 + .003, z1 - .003, 6), z1 - crown + crown * np.sin(np.linspace(0, PI / 2, 7))]
    rows = []
    for k, z in enumerate(zs):
        t = (z - z0) / (z1 - z0)
        shoulder = crown * (1 - math.sqrt(max(0, 1 - (max(0, z - (z1 - crown)) / crown) ** 2)))
        fade = min(1, max(0, (z - z0 - .0012) / .0014)) * min(1, max(0, (z1 - .0011 - z) / .0016))
        row = []
        for i in range(n):
            a = 2 * PI * i / n
            wave = .5 - .5 * math.cos(a * flutes)
            cut = depth * fade * (wave ** .7)
            row.append(((radius - taper * t - shoulder - cut) * math.cos(a), (radius - taper * t - shoulder - cut) * math.sin(a), z))
        rows.append(row)
    verts = [p for r in rows for p in r]
    faces = [(j * n + i, j * n + (i + 1) % n, (j + 1) * n + (i + 1) % n, (j + 1) * n + i) for j in range(len(rows) - 1) for i in range(n)]
    faces.append(tuple(range((len(rows) - 1) * n, len(rows) * n)))
    return Shape(verts, faces)


def knob(name, x, y, r, art, turn, tone=False, seed=0):
    it = Item(name, (x, y, PANEL))
    # Nine tenths of the first drawing: the dials used to touch each other and the bead below them.
    size = .1206
    R = r + (.0184 if r > .03 else .0149)
    # Printed escutcheon: a shallow pressed dish of black lacquered metal with a cut rim.
    e = Mat(name + 'Plate')
    pr, kept = screen_print(e, art, (size, size), seed=seed)
    skin = e.noise(.0005, 2, .6, seed=seed)
    c = e.mix((.014, .0138, .0145), (.022, .021, .021), e.step(e.noise(.02, 3, seed=seed), .4, .7))
    cut = e.edges(.0004, .03, .2)
    c = e.mix(c, (.10, .096, .090), e.mul(cut, e.step(e.noise(.006, 3, seed=seed + 1), .25, .4)))
    c = e.mix(c, e.tint(pr, .85), kept)
    c, rr = grime(e, c, .42, .7, .02, seed)
    e.done(c, rr, normal=e.bump(skin, .000015, e.rounded(.0003)))
    low = r > .03
    disc = lathe([(R, 0), (R, .0018), (R - .0005, .0024), (R - .0016, .0024), (R - .0024, .0017), (r + .003, .0017), (r + .0024, .0010), (0, .0010)], 160)
    if not low:
        disc = lathe([(R, 0), (R, .0014), (R - .0005, .0019), (R - .0014, .0019), (R - .0020, .0013), (0, .0013)], 128)
    it.add('plate', stand(disc), e.m, 50)
    body = Mat(name + 'Body')
    skin = body.noise(.0004, 2, .6, seed=seed + 2)
    rub = body.mul(body.edges(.0009, .03, .35), body.step(body.noise(.012, 4, .62, seed=seed + 3), .36, .60))
    c = body.mix((.0125, .0122, .0125), (.085, .078, .070), body.mul(rub, .55))
    c, rr = grime(body, c, body.sub(.34, body.mul(rub, .10)), .9, .015, seed + 4)
    body.done(c, rr, normal=body.bump(skin, .000012, body.rounded(.0003)))
    h = .0215 if low else .0175
    flutes = 40 if low else 30
    # A plain flange at the panel, then the grip.
    flange = lathe([(r, .0028), (r, .0052), (r - .0006, .0060), (r - .0032, .0062), (0, .0062)], 144)
    it.add('flange', stand(flange), body.m, 50)
    grip = fluted(r - .0032, .0058, h, flutes, .0014 if low else .0011).at(rz=turn)
    it.add('grip', stand(grip), body.m, 60)
    cap_r = r - .0072 if low else r - .0060
    a = turn + PI / 2
    ux, uz = math.cos(a), math.sin(a)

    def index(m, n, c, rr):
        # A groove milled across the cap and filled with paint, a little chipped.
        x_, y_, z_ = m.xyz()
        along = m.add(m.mul(x_, ux), m.mul(z_, uz))
        across = m.abs(m.sub(m.mul(x_, uz), m.mul(z_, ux)))
        w = .0011 if low else .0009
        slot = m.mul(m.step(across, w, w * .72), m.step(along, cap_r * .30, cap_r * .34))
        paint = m.mul(slot, m.step(m.noise(.0011, 4, .7, seed=seed + 6), .27, .36))
        n = m.bump(slot, .0005, n, invert=True)
        c = m.mix(c, (.03, .028, .026), slot)
        c = m.mix(c, (.80, .74, .60) if low else (.78, .20, .05), paint)
        return n, c, m.lerp(rr, .55, slot), m.sub(1.0, slot)
    cap = spun(name + 'Cap', seed=seed + 7, painted=index)
    top = h + .0004
    prof = [(cap_r, h - .0012), (cap_r, top), (cap_r - .0007, top + .0009), (cap_r - .0022, top + .0010), (cap_r - .0030, top + .0004), (cap_r * .5, top + .0001), (0, top)]
    it.add('cap', stand(lathe(prof, 144)), cap, 40)
    # Set screw in the skirt, facing up and to the right where a hand would find it.
    steel = spun(name + 'Screw', (.30, .30, .31), .3, seed + 8)
    b = turn + .6
    screw = slab([(.0021 * math.cos(q), .0021 * math.sin(q)) for q in np.linspace(0, 2 * PI, 28, False)], -.001, .0004, .0003, 0, 2)
    slotted = rbox((.0040, .0006, .0008), .0001, 1, (0, 0, .0004))
    place = Matrix.Rotation(b, 4, 'Z') @ Matrix.Translation((r - .0042, 0, .0125)) @ Matrix.Rotation(PI / 2, 4, 'Y')
    it.add('screw', stand(screw.moved(place)), steel, 50)
    pit = Mat(name + 'Slot')
    pit.done((.006, .006, .006), .7)
    it.add('slot', stand(slotted.moved(place)), pit.m, 50)

    n = 56 if low else 44
    it.light(stand(lathe([(R, 0), (R, .0020), (R - .0012, .0024), (R - .0024, .0017), (r + .001, .0017)] if low else [(R, 0), (R, .0016), (R - .001, .0019), (R - .002, .0013), (r + .0005, .0013)], n)), 1.0, 50)
    it.light(stand(lathe([(r, .0016), (r, .0054), (r - .0030, .0062), (r - .0034, h - .0010), (r - .0046, h + .0001), (cap_r + .0002, h + .0002), (cap_r - .0002, top + .0009), (cap_r - .0022, top + .0010), (cap_r - .0031, top + .00035)], n)), 1.15, 40)
    # The face of the cap keeps its own normals: shared with the steep rim beside it they would lean, and
    # the reflection would change along a ring in the middle of a flat disc.
    it.light(stand(lathe([(cap_r - .0031, top + .00035), (cap_r * .5, top + .0001), (0, top)], n)), 1.15, 40)
    it.aim = (x, y, 0)
    return it


# --------------------------------------------------------------------------

def key_metal(name, seed, tone=(.50, .49, .47)):
    """Satin plated plastic, rubbed to a shine on the crown and worn through on the corners."""
    m = Mat(name)
    x, y, z = m.xyz()
    # Brushed one way, from side to side, evenly over the whole cap.
    drag = m.noise(.0009, 3, .6, vec=m.warp((.03, 1, 1)), seed=seed)
    c = m.mix(tone, tuple(v * .74 for v in tone), m.step(drag, .30, .70))
    m.done(c, m.add(.30, m.line(drag, .3, .7, -.02, .03)), metal=1.0, normal=m.bump(drag, .000004))
    return m.m


CROSS = ((-.6765, -.467), (.6765, .467), (-.6765, .467), (.6765, -.467))


def screws():
    """The six cross-head screws of the front: two heads, each used three times. Printed on their own
    at five texels to the millimetre, since a recess is only a millimetre wide."""
    it = Item('screws', (0, 1.102, PANEL))
    steel = Mat('ScrewSteel')
    x, y, z = steel.xyz()
    haze = steel.noise(.002, 3, .6, seed=83)
    pit = steel.step(y, -.00075, -.00035)                       # y points into the set: down in the recess
    c = steel.mix((.36, .355, .35), (.27, .265, .26), steel.step(haze, .35, .7))
    c = steel.mix(c, (.020, .018, .016), pit)
    steel.done(c, steel.lerp(.34, .8, pit), metal=steel.sub(1.0, pit))
    strip = [(-.513, .67 - 1.102), (.513, .67 - 1.102)]          # these stand on the strip, 4 mm proud
    r = .0038

    def head(turn):
        def at(u, v):
            q, a = r * u, 2 * PI * v
            px, py = q * math.cos(a - turn), q * math.sin(a - turn)
            arm = min(max(abs(px) / .0024, abs(py) / .00062), max(abs(py) / .0024, abs(px) / .00062))
            deep = min(1, max(0, (1.22 - arm) / .44))
            z_ = .0014 * math.sqrt(max(0, 1 - (u * .96) ** 2.6)) - .0013 * deep * deep * (3 - 2 * deep)
            return q * math.cos(a), q * math.sin(a), z_
        return grid(at, 60, 180)
    low = lathe([(r, -.0002), (r * .985, .0005), (r * .80, .0011), (r * .45, .00135), (0, .0014)], 12)
    for k, turn in enumerate((.35, 1.15)):
        home = CROSS[k]
        it.add('head%d' % k, stand(head(turn).at(*home)), steel.m, None)
        twin = [(CROSS[k + 2][0] - home[0], 0, CROSS[k + 2][1] - home[1]), (strip[k][0] - home[0], -.0040, strip[k][1] - home[1])]
        it.light(stand(low.at(*home)), 1.0, 60, twin=twin)
    it.aim = (-.6765, .635, 0)
    return it


def strip():
    """Everything in the long recess under the picture."""
    it = Item('strip', (0, .67, PANEL))
    W, H = 1.051, .061
    bed = Mat('StripBed')
    pr, kept = screen_print(bed, 'strip', (W, H), seed=51)
    skin = bed.noise(.0006, 2, .6, seed=52)
    c = bed.mix((.0125, .0122, .0128), (.020, .019, .019), bed.step(bed.noise(.03, 3, seed=53), .4, .7))
    c = bed.mix(c, bed.tint(pr, .85), kept)
    c, r = grime(bed, c, .46, .9, .03, 54)
    bed.done(c, r, normal=bed.bump(skin, .00002, bed.rounded(.0004)))
    keys = [(.329 + .032 * i, .0015) for i in range(6)]
    presets = [(-.462 + .025 * i, .0) for i in range(4)]
    holes = [rounded_rect(.0272, .0282, .0018, 4, k) for k in keys] + [rounded_rect(.0202, .0190, .0016, 4, k) for k in presets]
    holes += [rounded_rect(.1735, .0360, .0030, 5, (-.244, .0015)), rounded_rect(.3660, .0425, .0024, 5, (.108, .002))]
    it.add('bed', stand(plate(rounded_rect(W, H, .004, 6), holes, -.004, .0040)), bed.m, 30)
    trim = Mat('StripTrim')
    trim.done((.42, .41, .39), .36, metal=1.0)
    TW, TH = W + .0068, H + .0068
    it.add('trim', stand(mitred(TW, TH, .0075, fillet([(0, 0), (0, .0056, .0007), (.0030, .0056, .0007), (.0030, 0)], 4), 1, 1, 8)), trim.m, 50)
    pit = Mat('StripPit')
    pit.done((.0035, .0035, .0035), .7)
    it.add('pit', stand(slab(rounded_rect(W - .002, H - .002, .003, 2), -.0072, -.0070)), pit.m)
    rng = np.random.default_rng(9)
    for i, (kx, ky) in enumerate(keys):
        down = i == 2                                           # the picture input is latched in
        tall = .0066 if down else .0122
        s = key(.0258, .0268, .0016, -.006, tall + rng.uniform(-.0002, .0002), .0012, .00016, 12, 4, 5)
        s = s.at(kx + rng.uniform(-.0001, .0001), ky, 0, rng.uniform(-.008, .008), rng.uniform(-.01, .01))
        it.add('key%d' % i, stand(s), key_metal('ChromeKey%d' % i, 60 + i), 60)
        if i == 0:
            lamp = Mat('PowerDot')
            lamp.done((.45, .04, .012), .25)
            it.add('dot', stand(lathe([(.0021, tall - .001), (.0021, tall + .0001), (.0016, tall + .0005), (0, tall + .0006)], 28).at(kx, ky + .0070)), lamp.m)
    for i, ((kx, ky), tone) in enumerate(zip(presets, ((.36, .030, .018), (.55, .34, .035), (.035, .20, .085), (.030, .085, .26)))):
        s = dish(rounded_rect(.0188, .0176, .0016, 5), -.006, .0085, .0011, .0008, None, 10, 4).at(kx, ky, 0, rng.uniform(-.01, .01), rng.uniform(-.01, .01))
        it.add('preset%d' % i, stand(s), plastic('Preset%d' % i, tone, .34, .000006, .0005, .5, 70 + i, tuple(v * .5 + .3 for v in tone)), 60)
    door = plastic('StripDoor', (.016, .0155, .0155), .42, .00002, .0005, .8, 75)
    it.add('door', stand(slab(rounded_rect(.1720, .0345, .0026, 5, (-.244, .0015)), -.004, .0046, .0009, 0, 3)), door)
    ribs = merge([rbox((.0260, .0008, .0010), .0003, 2, (-.244, -.0133 + i * .0016, .0048)) for i in range(4)])
    it.add('grip', stand(ribs), door)
    hinge = merge([rbox((.150, .0007, .0004), .0002, 1, (-.244, .0170, .0046))])
    it.add('hinge', stand(hinge), pit.m)
    # Tuner: print behind glass, lit from nowhere, with a needle that is a separate lamp.
    dial_ = Mat('TunerGlass')
    art = dial_.sheet(PRINTS / 'tuner.png', (.362, .039), 'xz', (.108, .002), extend='EXTEND').outputs[0]
    film = dial_.step(dial_.noise(.016, 4, .62, seed=81), .50, .74)
    dust = dial_.step(dial_.noise(.0007, 2, seed=82), .70, .78)
    c = dial_.mix(dial_.tint(art, .95), (.10, .095, .085), dial_.mul(dust, .3))
    dial_.done(c, dial_.add(.05, dial_.add(dial_.mul(film, .09), dial_.mul(dial_.scratches(.02, .008, 3, amount=.4), .12))),
               normal=dial_.bump(dial_.noise(.05, 1), .0002, dial_.rounded(.0005)))
    it.add('glass', stand(slab(rounded_rect(.3640, .0405, .0020, 5, (.108, .002)), -.002, .0058, .0012, 0, 4)), dial_.m, 40)

    # Shipping: three lengths of strip, then the raised parts.
    cuts = (-W / 2, -.155, .300, W / 2)
    for a, b in zip(cuts, cuts[1:]):
        n = max(3, round((b - a) / .035))
        it.light(stand(grid(lambda u, v, a=a, b=b: (a + (b - a) * u, (v - .5) * H, .0042), n, 3)), 1.0, 40)
    # The bright rim and the edge of the glass are cut out as shapes, or they would break up into dots.
    it.light(stand(mitred(TW, TH, .0075, [(0, .0000), (.0002, .0050), (.0008, .0056), (.0026, .0056), (.0034, .0040)], 8, 1, 3, .4, 1.6)), 1.0, 70, relief=.02, even=6)
    it.light(stand(slab(rounded_rect(.3640, .0405, .0020, 2, (.108, .002)), .0040, .0058, .0010, 0, 1, (False, True))), 1.0, 35, relief=.3)
    for i, (kx, ky) in enumerate(keys):
        it.light(stand(key(.0258, .0268, .0016, .004, .0066 if i == 2 else .0122, .0012, .0, 1, 1, 1, (kx, ky))), 1.1, 35, relief=.35)
    for kx, ky in presets:
        it.light(stand(slab(rounded_rect(.0188, .0176, .0016, 1, (kx, ky)), .004, .0081, .0011, 0, 1, (False, True))), 1.0, 35)
    it.apart = ('screws',)
    it.aim = (.40, .67, 0)
    return it


ITEMS = dict(strip=strip, screws=screws,
             volume=lambda: knob('volume', -.603, .758, .0330, 'dial_volume', math.radians(38), seed=90),
             tone=lambda: knob('tone', -.603, .6665, .0176, 'dial_tone', math.radians(-20), seed=92),
             channel=lambda: knob('channel', .603, .758, .0330, 'dial_channel', math.radians(-83), seed=94),
             tune=lambda: knob('tune', .603, .6665, .0176, 'dial_tune', math.radians(12), seed=96))
