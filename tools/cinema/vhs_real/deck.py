"""The cassette recorder, the boxes of tapes under it, and the wall clock."""
import math

import numpy as np
from mathutils import Matrix, Vector

from kit import Item, Mat, MM, PRINTS, Shape, dish, grid, key, lathe, merge, only, plate, rbox, rounded_rect, slab, srgb
from controls import fluted, key_metal, screen_print, spun, stand
from prints_data import TAPES
from table_items import grime, plastic

FACE = .1587             # front of the recorder, Godot z
DECK_Y = .414
W, H, D = .553, .161, .301
LIFT = .0105             # height of its rubber feet


def recorder():
    it = Item('recorder', (0, DECK_Y, FACE))
    # Pressed steel lid with a vinyl skin, folded over the sides.
    lid = Mat('DeckLid')
    skin = lid.cells(.0011, 'SMOOTH_F1', smooth=.6)
    c = lid.mix((.030, .029, .028), (.046, .044, .042), lid.step(lid.noise(.05, 4, .6, seed=1), .35, .7))
    c = lid.mix(c, (.20, .19, .18), lid.mul(lid.edges(.0010, .04, .3), lid.step(lid.noise(.02, 4, .6, seed=2), .52, .62)))
    dust = lid.mul(lid.step(lid.noise(.05, 6, .62, seed=3), .30, .80), .22)
    c = lid.mix(c, (.20, .18, .155), dust)
    lid.done(c, lid.add(.46, lid.mul(dust, .5)), normal=lid.bump(skin, .00006, lid.rounded(.0009)))
    top = H / 2
    it.add('lid', rbox((W, D - .012, H - .008), .0022, 4, (0, D / 2 + .010, .004)), lid.m)
    slots = merge([rbox((.0030, .062, .004), .0012, 2, (-.232 + .0092 * i, .11, top - .0010)) for i in range(22)])
    pit = Mat('DeckPit')
    pit.done((.0035, .0035, .0035), .75)
    it.add('vents', slots, pit.m)
    # Moulded front: a gloss field round the loading slot and window, a satin key bed below.
    f = Mat('DeckFace')
    pr, kept = screen_print(f, 'deck', (W, H), seed=11)
    x, y, z = f.xyz()
    low = f.step(z, -.0215, -.0225)
    tone = f.mix((.0105, .0102, .0108), (.024, .0235, .023), low)
    c = f.mix(tone, f.tint(pr, .85), kept)
    rub = f.mul(f.edges(.0008, .03, .3), f.step(f.noise(.012, 4, .65, seed=12), .48, .62))
    c = f.mix(c, (.11, .105, .10), f.mul(rub, .7))
    prints_ = f.step(f.noise(.016, 5, .64, seed=13), .54, .74)
    marks = f.scratches(.03, .008, 14, amount=.42)
    r = f.lerp(f.add(.13, f.add(f.mul(prints_, .14), f.mul(marks, .12))), .44, low)
    c, r = grime(f, c, r, .8, .05, 15)
    n = f.bump(f.mul(f.noise(.0006, 2, seed=16), low), .00002, f.rounded(.0005))
    f.done(c, r, normal=f.bump(f.noise(.06, 1), .00025, n))
    small = [((-.336 + .059 * i) * .7, -.046) for i in range(4)]
    big = [((-.045 + .041 * i) * .7, -.048) for i in range(9)]
    flap = (-.1218, .035, .2090, .0450)
    window = (.1148, .031, .1260, .0450)
    holes = [rounded_rect(.0270, .0250, .0016, 4, p) for p in small] + [rounded_rect(.0238, .0284, .0016, 4, p) for p in big]
    holes += [rounded_rect(flap[2], flap[3], .0030, 5, flap[:2]), rounded_rect(window[2], window[3], .0026, 5, window[:2])]
    it.add('face', stand(plate(rounded_rect(W + .001, H + .001, .0052, 8), holes, -.0060, 0)), f.m, 30)
    it.add('back', stand(slab(rounded_rect(W - .004, H - .004, .004, 3), -.0110, -.0100)), pit.m)
    it.add('groove', stand(merge([rbox((W - .012, .0009, .0009), .0002, 1, (0, -.0220, .0))])), pit.m)
    # Loading flap: hinged at the top, pushed in a hair and not quite straight.
    door = plastic('DeckFlap', (.0125, .012, .0125), .26, .000006, .0008, .9, 21)
    s = slab(rounded_rect(flap[2] - .0014, flap[3] - .0016, .0024, 5), -.0040, -.0008, .0010, 0, 3)
    it.add('flap', stand(s.at(0, 0, 0, math.radians(2.1), 0, math.radians(.10)).at(flap[0], flap[1], -.0004)), door)
    rib = merge([rbox((flap[2] - .028, .0011, .0012), .0004, 3, (flap[0], flap[1] - .0135 + k * .0034, -.0012)) for k in range(3)])
    it.add('ribs', stand(rib), door)
    arrow = slab([(-.0052, .0024), (.0052, .0024), (0, -.0030)][::-1], -.002, .0002, .0002, 0, 1).at(flap[0], flap[1] + .0098, -.0006)
    white = Mat('DeckArrow')
    white.done((.55, .52, .46), .5)
    it.add('arrow', stand(arrow), white.m)
    # Smoked counter window, flush. The digits float just in front of it.
    smoke = Mat('DeckWindow')
    film = smoke.step(smoke.noise(.015, 4, .62, seed=31), .52, .74)
    smoke.done((.0060, .0072, .0074), smoke.add(.05, smoke.add(smoke.mul(film, .10), smoke.mul(smoke.scratches(.018, .008, 32, amount=.45), .12))),
               normal=smoke.bump(smoke.noise(.05, 1), .0002, smoke.rounded(.0005)))
    it.add('window', stand(slab(rounded_rect(window[2] - .0007, window[3] - .0007, .0023, 5, window[:2]), -.004, .0002, .0006, 0, 3)), smoke.m)
    frames = merge([rbox((.0172, .0082, .0010), .0004, 2, (.0014, .004 + .011 * i, .0002)) for i in range(5)])
    it.add('lamps', stand(frames), smoke.m)
    rng = np.random.default_rng(17)
    satin = [key_metal('DeckKey%d' % i, 40 + i, (.46, .45, .43)) for i in range(3)]
    red = plastic('DeckRec', (.34, .032, .018), .34, .000006, .0005, .5, 49, (.45, .2, .15))
    for i, p in enumerate(big):
        h = .0062 + rng.uniform(-.0002, .0002)
        s = key(.0222, .0268, .0014, -.008, h, .0011, .00014, 12, 4, 5).at(p[0], p[1], 0, rng.uniform(-.008, .008), rng.uniform(-.008, .008))
        it.add('key%d' % i, stand(s), red if i == 4 else satin[i % 3], 60)
    dark = plastic('DeckSmall', (.030, .029, .029), .40, .00001, .0004, .8, 51)
    for i, p in enumerate(small):
        s = dish(rounded_rect(.0254, .0234, .0014, 5), -.008, .0046, .0010, .0002, None, 10, 4).at(p[0], p[1], 0, rng.uniform(-.006, .006))
        it.add('small%d' % i, stand(s), dark, 60)
    # Tracking wheel.
    kx, ky, r = .2359, -.005, .0330
    body = plastic('DeckWheel', (.0135, .013, .0135), .36, .000012, .0004, .9, 61)
    it.add('wheel', stand(fluted(r, .0008, .0165, 44, .0011).at(rz=.2).at(kx, ky)), body, 60)

    def index(m, n, c, rr):
        x_, y_, z_ = m.xyz()
        u, v = m.sub(x_, kx), m.sub(z_, ky)
        a = math.radians(74)
        along = m.add(m.mul(u, math.cos(a)), m.mul(v, math.sin(a)))
        across = m.abs(m.sub(m.mul(u, math.sin(a)), m.mul(v, math.cos(a))))
        slot = m.mul(m.step(across, .00095, .0007), m.step(along, .013, .014))
        n = m.bump(slot, .0005, n, invert=True)
        return n, m.mix(c, (.78, .20, .05), slot), m.lerp(rr, .5, slot), m.sub(1.0, slot)
    cap = spun('DeckCap', (.30, .295, .285), .26, 63, (kx, ky), index)
    prof = [(.0280, .0150), (.0280, .0168), (.0274, .0175), (.0262, .0175), (.0254, .0170), (.012, .0167), (0, .0167)]
    it.add('cap', stand(lathe(prof, 144).at(kx, ky)), cap, 40)
    # Four rubber feet in pressed cups; the shelf is this far below.
    foot = plastic('DeckFoot', (.016, .0155, .015), .7, .00004, .0006, .3, 71)
    sole = -H / 2 - LIFT
    one = lathe([(0, sole), (.0135, sole), (.0148, sole + .0010), (.0165, sole + .0072), (.0190, sole + .0078), (.0195, -H / 2 + .002)], 48)
    it.add('feet', merge([one.at(sx * .222, y) for sx in (-1, 1) for y in (.030, .262)]), foot, 50)

    it.light(stand(grid(lambda u, v: ((u - .5) * (W + .001), (v - .5) * (H + .001), 0), 14, 5)), 1.0, 40)
    it.light(only(rbox((W, .060, H - .003), .0022, 1, (0, .0302, .0)), (0, 0, 1), (1, 0, 0), (-1, 0, 0)), .55, 40)
    for p in big:
        it.light(stand(key(.0222, .0268, .0014, .0, .0062, .0011, .0, 1, 1, 1, p)), 1.0, 35, relief=.35)
    it.light(lathe([(.0148, sole + .0004), (.0165, sole + .0072), (.0194, sole + .0080), (.0195, -H / 2 + .0045)], 14).at(-.222, .030), .5, 60,
             twin=[(.444, 0, 0), (0, .232, 0), (.444, .232, 0)])
    for p in small:
        it.light(stand(slab(rounded_rect(.0254, .0234, .0012, 1, p), .0, .0043, .0010, 0, 1, (False, True))), 1.0, 35)
    it.light(stand(lathe([(r, .0), (r - .0002, .0150), (r - .0016, .0164), (.0282, .0164), (.0277, .0174), (.0254, .0170)], 48).at(kx, ky)), 1.0, 40)
    it.light(stand(lathe([(.0254, .0170), (.012, .0167), (0, .0167)], 48).at(kx, ky)), 1.0, 40)
    it.aim = (.05, DECK_Y, FACE)
    return it


# --------------------------------------------------------------------------

STACKS = ((-.300, 3), (-.100, 4), (.100, 2), (.300, 3))


def tapes():
    """Cardboard sleeves and clamshells on the lower shelf."""
    it = Item('tapes', (0, .1112, .0705))
    rng = np.random.default_rng(23)
    w, h, d = .1935, .0345, .115
    k = 0
    for x, count in STACKS:
        for i in range(count):
            paper, band, hand, _ = TAPES[k]
            wide = 195 * MM
            m = Mat('Sleeve%d' % k)
            px, py, pz = m.xyz()
            u = m.math('MULTIPLY_ADD', px, 1 / wide, .5)
            v = m.add(m.mul(pz, 1 / (36 * MM * len(TAPES))), 1 - (k + .5) / len(TAPES))
            v = m.math('MAXIMUM', m.math('MINIMUM', v, 1 - (k + .02) / len(TAPES)), 1 - (k + .98) / len(TAPES))
            art = m.image(PRINTS / 'tapes.png', m.join(u, v), extend='EXTEND').outputs[0]
            geo = m.node('NewGeometry').outputs['Normal']
            ny = m.node('SeparateXYZ', {0: geo}).outputs[1]
            front = m.step(ny, -.5, -.7)
            base = srgb('%02x%02x%02x' % tuple(int(c * (.96 if hand else 1.0)) for c in (paper if not hand else (62, 58, 54))))
            c = m.mix(base, art, front)
            c = m.mix(c, (.80, .66, .43), .16, 'MULTIPLY')
            worn = m.mul(m.edges(.0016, .02, .28), m.step(m.noise(.010, 4, .68, seed=k), .36, .60))
            c = m.mix(c, (.52, .47, .40), m.mul(worn, .85))
            scuffs = m.mul(m.scratches(.02, .02, k, amount=.5), .35)
            c = m.mix(c, (.55, .50, .44), scuffs)
            smear = m.step(m.noise(.03, 4, .62, seed=k + 20), .5, .76)
            c = m.mix(c, (.55, .48, .38), m.mul(smear, .3), 'MULTIPLY')
            c, r = grime(m, c, .40 if not hand else .58, .6, .03, k + 40)
            n = m.bump(m.noise(.024, 2, seed=k + 60), .0007, m.rounded(.0009))
            n = m.bump(m.noise(.0012, 3, .6, seed=k), .00003, n)
            m.done(c, r, normal=n)
            z0 = i * .0362
            turn = rng.uniform(-.022, .022) * (i > 0)
            back = rng.uniform(0, .009) * (1 if i else .4)
            s = rbox((w, d, h), .0011 if hand else .0024, 4, (0, d / 2, h / 2)).at(rz=turn).at(x + rng.uniform(-.0012, .0012), back, z0)
            # Picture coordinates follow the box, not the shelf.
            obj = it.add('box%d' % k, Shape([(p[0] - x, p[1], p[2] - z0 - h / 2) for p in s.v], s.f), m.m, 50)
            obj.matrix_world = it.matrix @ Matrix.Translation((x, 0, z0 + h / 2))
            top = i == count - 1
            low = rbox((w, d, h), .0014, 1, (0, d / 2, h / 2)).at(rz=turn).at(x, back, z0)
            keep = [f for f in low.f if facing(low, f)[1] < .9 and facing(low, f)[2] > -.6 and (top or facing(low, f)[2] < .9)]
            lid = [f for f in keep if facing(low, f)[2] > .9]
            it.light(Shape(low.v, [f for f in keep if f not in lid]), 1.0, 60)
            if lid:
                it.light(Shape(low.v, lid), .55, 60)
            k += 1
    it.aim = (.0, .19, .07)
    return it


def facing(shape, face):
    a, b, c = (Vector(shape.v[i]) for i in face[:3])
    return (b - a).cross(c - a).normalized()


ITEMS = dict(recorder=recorder, tapes=tapes)
