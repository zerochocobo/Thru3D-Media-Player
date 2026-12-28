"""The things on the coffee table: cassette, remote, enamel mug, cork coaster, ashtray,
soft pack of tissues. Dense models with real finishes, and their light counterparts."""
import math

import numpy as np
from mathutils import Matrix

from kit import (Item, Mat, MM, PI, PRINTS, Shape, bumps, dish, fillet, glass, grid, inset, lathe, merge, plate, rbox,
                 rounded_rect, slab, smooth_path, srgb, tube)

TOP = .3868      # table top, Godot metres


def grime(m, colour, rough, amount=.5, size=.06, seed=0.0, tone=(.10, .088, .072)):
    """Dust settled in recesses, and a dull film handled away in patches."""
    dust = m.mul(m.hollow(.004, .30, .85), m.step(m.noise(.006, 3, seed=seed + 3), .30, .62))
    # Used, not neglected: from the armchair nothing here may look dirty.
    colour = m.mix(colour, tone, m.mul(dust, amount * .55))
    film = m.noise(size, 4, .6, seed=seed)
    return colour, m.max(m.add(rough, m.line(film, .3, .7, -.07, .09)), m.mul(dust, .55))


def plastic(name, colour, rough=.48, texture=.00002, size=.00045, wear=.6, seed=0.0, scuff=(.16, .155, .15), dust=.5, rounding=.0004,
            relief=None):
    """Moulded ABS: spark-eroded skin, polished where hands go, pale at rubbed edges."""
    m = Mat(name)
    base = m.mix(colour, tuple(c * 1.35 + .003 for c in colour), m.step(m.noise(.05, 3, seed=seed), .35, .75))
    n = m.rounded(rounding)
    if relief:
        n = m.bump(relief(m), .00025, n)
    skin = m.noise(size, 2, .6, seed=seed)
    worn = m.step(m.noise(.028, 3, .6, seed=seed + 5), .52, .68)      # skin rubbed smooth
    n = m.bump(skin, texture, n, m.line(worn, 0, 1, 1, .35))
    marks = m.scratches(.018, .012, seed, amount=.42)
    rub = m.mul(m.edges(.0006, .03, .30), m.step(m.noise(.009, 4, .65, seed=seed + 9), .42, .60))
    base = m.mix(base, scuff, m.math('MAXIMUM', m.mul(rub, wear), m.mul(marks, .16 * wear)))
    r = m.sub(rough, m.mul(worn, .13))
    r = m.add(r, m.mul(marks, .15))
    base, r = grime(m, base, r, dust, seed=seed)
    return m.done(base, r, normal=n)


# --------------------------------------------------------------------------

def label_paper(name, picture, size, axes='xy', centre=(0, 0), flip=(1, 1), seed=0.0, dirt=.35):
    m = Mat(name)
    art = m.sheet(PRINTS / picture, size, axes, centre, flip=flip, extend='EXTEND').outputs[0]
    x, y, z = m.xyz()
    q = dict(x=x, y=y, z=z)
    rim = m.max(m.math('DIVIDE', m.abs(m.sub(q[axes[0]], centre[0])), size[0] / 2), m.math('DIVIDE', m.abs(m.sub(q[axes[1]], centre[1])), size[1] / 2))
    old = m.mul(m.step(m.add(rim, m.mul(m.noise(.012, 3, seed=seed), .25)), .98, 1.16), .55)
    art = m.mix(art, (.80, .66, .43), old, 'MULTIPLY')
    smear = m.step(m.noise(.022, 4, .62, seed=seed + 2), .50, .76)
    art = m.mix(art, (.62, .55, .45), m.mul(smear, dirt), 'MULTIPLY')
    crease = m.step(m.abs(m.sub(m.noise(.034, 1.5, seed=seed + 7), .5)), .0, .012, 1, 0)
    n = m.bump(m.add(m.mul(m.noise(.0007, 3, .6, seed=seed), .3), m.mul(crease, -.5)), .00006)
    n = m.bump(m.noise(.017, 2, seed=seed + 4), .0005, n)
    return m.done(art, m.line(m.noise(.02, 3, seed=seed), .3, .7, .62, .78), normal=n)


def cassette(place, yaw):
    it = Item('cassette', place, yaw)
    L, D, H = .1874, .1029, .0250
    lid = .0338                      # the flap begins here
    mould = lambda m: m.math('SUBTRACT', 1.0, m.sheet(PRINTS / 'cassette_mould.png', (L, D), data=True).outputs[0])
    shell = plastic('TapeShell', (.0125, .0125, .0135), .50, .000022, .0005, seed=1, relief=mould)
    smooth = plastic('TapeLid', (.0105, .0105, .0115), .30, .000004, .0011, seed=2, wear=.8)
    x0, x1, y0, y1 = .0408, .0796, -.0232, .0178         # window
    lab = (.0774, .0464)
    label_y = -.0030

    it.add('bottom', slab(rounded_rect(L, D - .001, .0011, 4, (0, -.0005)), 0, .0118, .00015, .0006), shell)
    back = [(q[0], q[1]) for q in rounded_rect(L, lid + D / 2, .0011, 4, (0, (lid - D / 2) / 2))]
    windows = [rounded_rect(x1 - x0, y1 - y0, .0012, 4, (s * (x0 + x1) / 2, (y0 + y1) / 2)) for s in (-1, 1)]
    it.add('top', plate(back, [rounded_rect(*lab, .0012, 4, (0, label_y))] + windows, .0121, H), shell, 30)
    it.add('bed', slab(rounded_rect(lab[0] + .001, lab[1] + .001, .0012, 4, (0, label_y)), H - .004, H - .00035), shell)
    # Finger ribs beside each window, and grips on both ends.
    ribs = []
    for s in (-1, 1):
        for i in range(15):
            ribs.append(rbox((.0068, .00055, .0009), .0002, 2, (s * .0866, -.0200 + i * .00265, H)))
        for i in range(12):
            ribs.append(rbox((.0009, .0008, .0095), .0002, 2, (s * L / 2, -.0455 + i * .00205, .0182)))
    it.add('ribs', merge(ribs), shell)
    # The lid turns over the front edge.
    side = fillet([(D / 2 - .0002, .0016), (D / 2 - .0002, H, .0032), (lid + .0003, H), (lid + .0003, H - .0013), (D / 2 - .0028, H - .0013), (D / 2 - .0028, .0016)], 8)
    m3 = Matrix(((0, 0, 1, 0), (1, 0, 0, 0), (0, 1, 0, 0), (0, 0, 0, 1)))
    it.add('lid', slab(side, -.0922, .0922, .0003, .0003, 2).moved(m3), smooth)
    it.add('cheeks', merge([rbox((.0010, D / 2 - lid - .0006, H - .0016), .0003, 2, (s * .0930, (lid + D / 2) / 2, (H + .0010) / 2)) for s in (-1, 1)]), smooth)

    # Inside: dark well, reels, wound tape.
    well = Mat('TapeWell')
    well = well.done((.004, .004, .0045), .6)
    it.add('well', slab(rounded_rect(L - .012, .060, .002, 2, (0, -.002)), .0036, .0044), well)
    walls = Shape([], [])
    for s in (-1, 1):
        cx, cy = s * (x0 + x1) / 2, (y0 + y1) / 2
        o = rounded_rect(x1 - x0 + .0012, y1 - y0 + .0012, .0016, 4, (cx, cy))
        walls += slab(o, .0125, .0236, 0, 0, caps=(False, False)).moved(Matrix.Identity(4))
    it.add('walls', Shape(walls.v, [f[::-1] for f in walls.f]), well)
    tape = Mat('WoundTape')
    x, y, z = tape.xyz()
    r = tape.hyp(tape.sub(tape.abs(x), .046), y)
    turns = tape.noise(.00022, 4, .75, vec=tape.join(r, 0, 0))
    bands = tape.noise(.0021, 2, .6, vec=tape.join(r, 0, 5))
    tape.done(tape.mix((.012, .0085, .0068), (.040, .030, .025), tape.step(tape.add(turns, tape.mul(bands, .4)), .52, .92)),
              tape.line(turns, .3, .7, .20, .38), normal=tape.bump(turns, .00004))
    hub = plastic('ReelHub', (.62, .61, .57), .42, .00001, seed=3, wear=0, dust=.35)
    milk = plastic('ReelFlange', (.25, .25, .245), .34, .000006, seed=4, wear=0, dust=.3)
    for s, full in ((-1, .0418), (1, .0215)):
        c = s * .046
        it.add('flange%d' % s, lathe([(0, .0060), (.0445, .0060), (.0445, .0068), (0, .0068)], 160).at(c), milk)
        it.add('pack%d' % s, lathe([(.0128, .0070), (full, .0070), (full, .0180), (full - .0001, .0181), (.0128, .0181)], 200).at(c), tape.m)
        ring = [(.0101, .0050)] + [(.0101, .0197), (.0104, .0200), (.0127, .0200), (.0131, .0196), (.0131, .0070)]
        it.add('hub%d' % s, lathe(ring[::-1], 128).at(c), hub)
        teeth = merge([rbox((.0032, .0016, .0130), .0003, 2, (.0089, 0, .0130)).at(rz=2 * PI * i / 6 + .3 * s) for i in range(6)])
        it.add('teeth%d' % s, teeth.at(c), hub)
        spokes = merge([rbox((.0300, .0011, .0006), .0002, 2, (.0285, 0, .0193)).at(rz=2 * PI * i / 3 + .5 + .4 * s) for i in range(3)])
        it.add('spokes%d' % s, spokes.at(c), milk)
        it.add('pin%d' % s, lathe([(0, .0045), (.0098, .0045)], 48).at(c), well)
    pane = glass('TapeWindow', (.93, .95, .95), .03)
    it.glass = pane
    film = Mat('TapeWindowSkin')
    fine = film.scratches(.013, .010, 7, amount=.62)
    print_ = film.step(film.noise(.011, 4, .6, seed=8), .54, .74)
    film.done((.35, .34, .32), film.add(film.line(print_, 0, 1, .10, .22), film.mul(fine, .2)),
              normal=film.bump(film.add(fine, film.mul(film.noise(.03, 1), 3)), .00003))
    it.skin = film.m
    for s, o in zip((-1, 1), windows):
        it.add('pane%d' % s, slab(inset(o, .00012), H - .0014, H - .00018, .0003, 0, 2), pane, pane=True)

    # Labels.
    def paper(u, v):
        px, py = (u - .5) * .0762, (v - .5) * .0452
        lift = .0021 * max(0, (u - .86) / .14) ** 2 * max(0, (.16 - v) / .16) ** 1.4 + .0007 * max(0, (.05 - u) / .05) * max(0, (v - .9) / .1)
        return px + .0002, py + label_y - .0001, H - .00020 + lift + .00006 * math.sin(u * 17) * math.sin(v * 9)
    it.add('face', grid(paper, 60, 40), label_paper('TapeFace', 'cassette_face.png', (.0762, .0452), centre=(.0002, label_y - .0001), seed=11), None)
    turn = math.radians(.55)
    spine = lambda u, v: ((u - .5) * .147 * math.cos(turn), -D / 2 - .00012 - .00005 * math.sin(u * 23), .0125 + (v - .5) * .019 + (u - .5) * .147 * math.sin(turn))
    it.add('spine', grid(spine, 60, 6), label_paper('TapeSpine', 'cassette_spine.png', (.147, .019), 'xz', (0, .0125), seed=15), None)

    # Shipping mesh.
    body = slab(rounded_rect(L, D, .0014, 2), .0004, H, .0008, 0, 1, (False, True))
    it.light(body, smooth=50)
    return it


# --------------------------------------------------------------------------

def remote_keys():
    keys = [(-14.4, 69.6, 10.6, 6.4, 'red'), (0, 69.6, 10.6, 6.4, 'dark'), (14.4, 69.6, 10.6, 6.4, 'dark')]
    keys += [((i % 3 - 1) * 14.4, 53.4 - (i // 3) * 10.8, 10.8, 7.0, 'pale') for i in range(12)]
    keys += [(s * 14.4, -8.5, 10.8, 27.0, 'rock') for s in (-1, 1)]
    keys += [(0, 2.4, 10.6, 5.8, 'dark'), (0, -12.2, 10.6, 5.8, 'dark')]
    keys += [(x, -38.4, 10.8, 6.8, 'dark') for x in (-14.4, 0, 14.4)]
    keys += [(x, -51.2, 10.8, 6.8, 'dark') for x in (-14.4, 0, 14.4)]
    return keys


def remote(place, yaw):
    it = Item('remote', place, yaw)
    W, D, H = .0570, .1780, .0196
    body = plastic('RemoteBody', (.017, .0165, .0165), .52, .00003, .0006, seed=21)
    outline = rounded_rect(W, D, .0075, 10)
    it.add('under', slab(outline, .0004, .0098, .0002, .0050, 8), body)
    it.add('over', slab(outline, .0101, H, .0022, .0002, 6), body)
    # Face: dark anodised aluminium, brushed along its length, bright where the edge was cut.
    face = Mat('RemoteFace')
    brush = face.noise(.0012, 5, .7, vec=face.warp((11, .10, 1)))
    ink = face.sheet(PRINTS / 'remote_face.png', (.050, .170), extend='EXTEND').outputs[0]
    lum = face.node('RGBToBW', {0: ink}).outputs[0]
    kept = face.mul(face.step(lum, .10, .5), face.step(face.noise(.0009, 4, .7, seed=3), .24, .40))

    metal = face.mix((.040, .038, .037), (.085, .080, .076), face.step(brush, .30, .72))
    metal = face.mix(metal, (.16, .15, .14), face.mul(face.scratches(.02, .008, 5, amount=.42), .5))

    x, y, z = face.xyz()
    colour = face.mix(metal, face.tint(ink, .82), kept)
    colour, rough = grime(face, colour, face.line(brush, .3, .7, .34, .46), .55, .03, 4)
    face.done(colour, rough, metal=face.mul(face.sub(1.0, kept), face.sub(1.0, face.mul(face.hollow(.004, .3, .85), .7))),
              normal=face.bump(brush, .00002, face.rounded(.0003)))
    keys = remote_keys()
    gap = .00045
    holes = [rounded_rect(w * MM + 2 * gap, h * MM + 2 * gap, .0014, 5, (x * MM, y * MM)) for x, y, w, h, _ in keys]
    holes.append([(.0028 * .5 * math.cos(a), .0790 + .0028 * .5 * math.sin(a)) for a in np.linspace(0, 2 * PI, 24, False)])
    it.add('face', plate(rounded_rect(.050, .170, .0042, 8), holes, H - .0006, H + .00028), face.m, 30)
    pit = Mat('RemotePit')
    pit.done((.004, .004, .004), .7)
    it.add('pit', slab(rounded_rect(.049, .168, .004, 4), H - .0002, H + .00002), pit.m)

    def cap(name, colour, ink, rough, seed, gloss=.0):
        m = Mat(name)
        art = m.sheet(PRINTS / 'remote_caps.png', (.050, .170), data=True, extend='EXTEND').outputs[0]
        worn = m.mul(m.step(m.noise(.0007, 4, .7, seed=seed), .22, .40), m.step(m.noise(.016, 1, .5, seed=seed + 8), .24, .36, .45, 1))
        x, y, z = m.xyz()
        # The favourite keys have lost part of their figures.
        art = m.mul(art, worn)
        old = m.mix(colour, tuple(c * .72 for c in colour), m.step(m.noise(.012, 3, seed=seed + 1), .40, .75))
        c = m.mix(old, ink, m.mul(art, .92))
        top = m.step(z, H + .0011, H + .0018)
        finger = m.mul(top, m.step(m.noise(.010, 3, .6, seed=seed + 2), .36, .62))
        c, r = grime(m, c, m.sub(rough, m.mul(finger, .16)), .75, .01, seed)
        n = m.bump(m.noise(.0004, 2, seed=seed), .000012, m.rounded(.00035))
        return m.done(c, r, normal=n)
    kinds = dict(red=cap('KeyRed', (.42, .030, .018), (.85, .82, .76), .42, 31), dark=cap('KeyDark', (.026, .026, .028), (.78, .76, .70), .44, 33),
                 pale=cap('KeyPale', (.50, .465, .385), (.020, .020, .022), .46, 35), rock=cap('KeyRock', (.032, .032, .035), (.78, .76, .70), .44, 37))
    rng = np.random.default_rng(6)
    for i, (x, y, w, h, kind) in enumerate(keys):
        o = rounded_rect(w * MM, h * MM, .0012, 5)
        tall = H + .0024 + rng.uniform(-.00012, .00012)
        s = dish(o, H - .001, tall, .0007, .00050 if kind != 'rock' else .0011, 'y' if kind == 'rock' else None, 12)
        s = s.at(x * MM, y * MM, 0, rng.uniform(-.006, .006), rng.uniform(-.008, .008))
        it.add('key%d' % i, s, kinds[kind], 60)
    # Infra-red window wrapped over the nose, and a lamp.
    lens = Mat('InfraRed')
    lens.done((.030, .0035, .004), .10, normal=lens.bump(lens.noise(.01, 2), .00006, lens.rounded(.0006)), coat=.6)
    it.add('lens', rbox((.0340, .0050, .0078), .0016, 5, (0, D / 2 - .0014, .0136)), lens.m)
    led = Mat('RemoteLamp')
    led.done((.20, .012, .010), .12)
    it.add('led', lathe([(.0013, H - .001), (.0013, H + .0004), (.0010, H + .0009), (.0005, H + .0012), (0, H + .00125)], 32).at(0, .0790), led.m)

    # Shipping mesh: body, then each cap standing on the face.
    lo = rounded_rect(W, D, .0075, 4)
    it.light(slab(lo, .0008, H + .0002, .0022, .0045, 2, (False, True)), smooth=60)
    for x, y, w, h, kind in keys:
        o = rounded_rect(w * MM, h * MM, .0012, 1, (x * MM, y * MM))
        top = slab(o, H, H + .0023 if kind != 'rock' else H + .0021, .0007, 0, 1, (False, True))
        it.light(top, smooth=70)
    it.light(rbox((.0340, .0050, .0078), .0012, 1, (0, D / 2 - .0014, .0136)), .7, 60)
    return it


# --------------------------------------------------------------------------

def mug_radius(z):
    """Outer wall of the mug: slightly flared, turned under at the foot."""
    return .0408 + .0042 * (z / .083)


def mug(place, yaw):
    it = Item('mug', place, yaw)
    H, T = .083, .0016
    e = Mat('Enamel')
    x, y, z = e.xyz()
    ang = e.math('ARCTAN2', y, x)
    around = e.join(e.mul(e.math('COSINE', ang), .045), e.mul(e.math('SINE', ang), .045), 0)
    # Cobalt rim, dipped by hand: the edge of the blue wanders and thins.
    edge = e.add(e.mul(e.sub(e.noise(.020, 3, .55, vec=around), .5), .0052), H - .0052)
    blue = e.step(e.sub(z, edge), -.0005, .0004)
    thin = e.step(e.sub(z, edge), .0036, .0004)
    white = e.mix((.84, .845, .81), (.80, .80, .755), e.step(e.noise(.045, 4, .6, seed=2), .42, .74))
    cobalt = e.mix((.010, .022, .135), (.045, .085, .30), e.mul(thin, .75))
    colour = e.mix(white, cobalt, blue)
    # Chips: glass broken away to blackened steel, rust creeping under the edge.
    chips = 0.0
    for i, (a, h, r) in enumerate(((-1.05, H + .0004, .0052), (.62, H, .0034), (2.4, H, .0040))):
        c = (.0445 * math.cos(a) * (1 if h > .04 else .93), .0445 * math.sin(a) * (1 if h > .04 else .93), h)
        d = e.node('VectorMath', {0: e.p, 1: c}, operation='DISTANCE').outputs['Value']
        d = e.add(d, e.mul(e.sub(e.noise(.0028, 3, .6, seed=i), .5), .0036))
        one = e.sub(1.0, e.math('DIVIDE', d, r))
        chips = e.max(chips, one) if i else one
    bare = e.step(chips, .02, .06)
    halo = e.mul(e.step(chips, -.42, .02), e.sub(1.0, bare))
    rust = e.mix((.028, .020, .018), (.17, .058, .018), e.step(e.noise(.0011, 4, .7), .42, .62))
    colour = e.mix(colour, (.33, .15, .05), e.mul(halo, .25))
    colour = e.mix(colour, rust, bare)
    colour, dirt = grime(e, colour, .06, .12, .03, 3)
    rough = e.lerp(e.min(dirt, .22), .78, bare)
    n = e.bump(e.noise(.009, 2, seed=1), .00016)                       # run of the glass
    n = e.bump(e.noise(.0012, 1, seed=4), .000006, n)
    n = e.bump(e.sub(1.0, e.step(chips, -.05, .07)), .00045, n)
    n = e.bump(e.mul(e.noise(.0007, 4, .7), bare), .00022, n)
    enamel = e.done(colour, rough, normal=n)
    # Wall: foot, side, rolled bead, inside down to the bottom.
    rim = .0019
    out = [(0, .0012), (.0330, .0010), (.0348, .0002), (.0362, .0002), (.0385, .0011), (.0400, .0032), (mug_radius(.006), .0060)]
    out += [(mug_radius(k), k) for k in np.linspace(.010, H - .0025, 40)]
    top = mug_radius(H) - .0004
    out += [(top + rim * math.cos(a), H - .0005 + rim * math.sin(a)) for a in np.linspace(-.9, PI + .55, 18)]
    out += [(mug_radius(k) - T, k) for k in np.linspace(H - .0030, .010, 30)] + [(.0385 - T, .0045), (.0340, .0028), (0, .0026)]
    dents = lambda r, h, a: (r + (.00030 * math.sin(2 * a + .4) + .0005 * float(bumps(math.cos(a) * 2, math.sin(a) * 2, h * 20, 1.0, 3))) * min(1, r / .03), h)
    it.add('wall', lathe(out, 220, dents), enamel, 80)
    # Handle: a strap with curled edges, brazed on at both ends.
    path = smooth_path([(mug_radius(.066) + .0003, 0, .0668), (.0545, 0, .0685), (.0665, 0, .0640), (.0710, 0, .0520), (.0675, 0, .0385), (.0565, 0, .0255), (mug_radius(.017) + .0006, 0, .0165)], 14)
    half, thick = .0068, .0011
    ring = [(q[0] / 1.0, q[1]) for q in fillet([(-half, -thick), (half, -thick), (half + .0004, thick * 1.9), (half - .0011, thick * 1.9), (half - .0017, thick * .7), (-half + .0017, thick * .7), (-half + .0011, thick * 1.9), (-half - .0004, thick * 1.9)], 3, True)]
    flare = lambda t: 1.0 + .28 * (max(0, 1 - t * 7) ** 2 + max(0, 1 - (1 - t) * 7) ** 2)
    s = tube(path, flare, section=ring, up=(0, 1, 0))
    it.add('handle', oriented(s), enamel, 70)
    pads = [slab([(.0092 * math.cos(a), .0060 * math.sin(a)) for a in np.linspace(0, 2 * PI, 40, False)], -.0006, .0010, .0009, 0, 4).at(ry=PI / 2).at(mug_radius(h) + .0002, 0, h) for h in (.0665, .0172)]
    it.add('pads', merge(pads), enamel, 80)
    # Coffee, going cold: a skin of oil, a tide line, bubbles against the wall.
    level = .0590
    k = Mat('Coffee')
    x, y, z = k.xyz()
    r = k.hyp(x, y)
    brew = k.mix((.0135, .0050, .0018), (.032, .0135, .0050), k.step(k.noise(.022, 3, .55, distort=.6), .42, .72))
    brew = k.mix(brew, (.115, .058, .026), k.mul(k.step(r, .0365, .0412), k.step(k.noise(.004, 3, .6), .34, .60)))
    k.done(brew, k.line(k.noise(.013, 2), .35, .65, .045, .11), normal=k.bump(k.noise(.018, 1), .00010), ior=1.34)
    inner = mug_radius(level) - T
    it.add('coffee', lathe([(inner + .0002, level + .0011), (inner - .0004, level + .0006), (inner - .0014, level + .0002), (inner - .003, level), (0, level)][::1], 160), k.m, 80)
    foam = Mat('Bubbles')
    foam.done((.20, .115, .060), .10, coat=.5)
    rng = np.random.default_rng(12)
    beads = []
    for i in range(46):
        a = rng.normal(2.2, .55) if i < 34 else rng.uniform(0, 2 * PI)
        size = rng.uniform(.0004, .0013)
        d = inner - .0010 - abs(rng.normal(0, .0016))
        beads.append(lathe([(math.cos(t) * size, math.sin(t) * size) for t in np.linspace(-.2, PI / 2, 6)], 14).at(d * math.cos(a), d * math.sin(a), level))
    it.add('foam', merge(beads), foam.m, 80)
    stain = Mat('CoffeeLine')
    x, y, z = stain.xyz()
    a = stain.math('ARCTAN2', y, x)
    ragged = stain.add(.0635, stain.mul(stain.sub(stain.noise(.012, 4, .6), .5), .0060))
    d = stain.sub(z, ragged)
    band = stain.max(stain.mul(stain.step(d, .0006, -.0002), stain.step(d, -.0075, -.0006, .10, .35)), stain.step(stain.abs(d), .0006, .0001, 0, .55))
    stain.done(stain.mix((.80, .78, .70), (.30, .16, .07), band), .12, normal=stain.bump(band, .00003))
    it.add('line', lathe([(mug_radius(k_) - T - .00006, k_) for k_ in np.linspace(.0755, level, 16)], 220, dents), stain.m, 80)

    # Shipping mesh.
    lo = [(.0335, .0004), (.0372, .0006), (.0402, .0036), (mug_radius(.010), .010), (mug_radius(.030), .030), (mug_radius(.055), .055), (mug_radius(.0735), .0735),
          (mug_radius(H) - .0002, H - .0024), (top + rim, H - .0004), (top + rim * .45, H + .0012), (top - rim * .5, H + .0011), (top - rim, H - .0010),
          (mug_radius(.077) - T, .077), (mug_radius(.068) - T, .068), (inner + .0001, level + .0012)]
    it.light(lathe(lo, 48), smooth=80)
    it.light(lathe([(inner + .0001, level + .0008), (inner * .72, level), (inner * .36, level), (0, level)], 48), smooth=80)
    lop = smooth_path([p for p in path[::14]] + [path[-1]], 3)
    ring = [(-half - .0003, thick * 1.8), (-half - .0003, -thick), (half + .0003, -thick), (half + .0003, thick * 1.8), (0, thick * .75)]
    it.light(oriented(tube(lop, flare, section=ring, up=(0, 1, 0), caps=False)), smooth=70)
    return it


def oriented(shape):
    """Turn every face outwards from the middle of its own ring (for closed sweeps)."""
    import bmesh
    bm = bmesh.new()
    vs = [bm.verts.new(v) for v in shape.v]
    for f in shape.f:
        try:
            bm.faces.new([vs[i] for i in f])
        except ValueError:
            pass
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    bm.verts.index_update()
    out = Shape([v.co[:] for v in bm.verts], [tuple(v.index for v in f.verts) for f in bm.faces])
    bm.free()
    return out


def coaster(place, yaw):
    it = Item('coaster', place, yaw)
    R, H = .0525, .0052
    m = Mat('Cork')
    x, y, z = m.xyz()
    # Granules of every size, torn rather than cut, pressed together with dark binder.
    torn = m.node('VectorMath', {0: m.p, 1: m.tint(m.node('TexNoise', {'Vector': m.p, 'Scale': 700, 'Detail': 3}).outputs[1], .0026)}, operation='ADD').outputs[0]
    torn = m.warp((1, 1, .8), vec=torn)
    grey = lambda size: m.node('RGBToBW', {0: m.cells(size, output='Color', vec=torn)}).outputs[0]
    which = m.step(m.noise(.0032, 1, seed=9), .47, .53)
    tone = m.lerp(grey(.0031), grey(.0016), which)
    tone = m.add(m.mul(tone, .74), m.mul(m.noise(.0009, 4, .72, seed=2), .34))
    c = m.ramp(tone, [(0.0, srgb('4a2c17')), (.16, srgb('6b4524')), (.40, srgb('946639')), (.72, srgb('b1834f')), (1.0, srgb('c39a68'))])
    joint = m.lerp(m.cells(.0031, 'DISTANCE_TO_EDGE', vec=torn), m.cells(.0016, 'DISTANCE_TO_EDGE', vec=torn), which)
    c = m.mix(c, srgb('4a2f1a'), m.mul(m.step(joint, .085, .0), m.step(m.noise(.002, 3, seed=4), .36, .66, .05, .75)))
    pits = m.step(m.noise(.0011, 3, .7, seed=3), .36, .29)
    c = m.mix(c, srgb('26160b'), m.mul(pits, .85))
    r = m.hyp(m.sub(x, .006), m.add(y, .004))
    wob = m.mul(m.sub(m.noise(.02, 3), .5), .0016)
    ring = m.step(m.abs(m.sub(m.add(r, wob), .0375)), .0013, .0003)
    ring = m.mul(ring, m.step(m.noise(.03, 2, seed=5), .34, .56))
    r2 = m.hyp(m.add(x, .009), m.sub(y, .007))
    ring2 = m.mul(m.step(m.abs(m.sub(m.add(r2, wob), .0368)), .0010, .0002), m.step(m.noise(.026, 2, seed=8), .46, .60))
    c = m.mix(c, srgb('2c1509'), m.math('MAXIMUM', m.mul(ring, .68), m.mul(ring2, .5)))
    c = m.mix(c, srgb('57391f'), m.mul(m.step(m.noise(.03, 4, .6, seed=6), .5, .75), .35))
    h = m.add(m.mul(pits, -1.2), m.add(m.mul(m.step(joint, .0, .10), .30), m.mul(tone, .5)))
    m.done(c, .86, normal=m.bump(h, .00022, m.rounded(.0005)))
    pts = [(0, 0), (R - .0006, 0), (R, .0006), (R + .0001, H * .5), (R, H - .0008), (R - .0008, H)] + [(q, H) for q in np.linspace(R - .003, 0, 40)]
    def crumb(r, h, a):
        k = float(bumps(math.cos(a) * r, math.sin(a) * r, h, .0016, 5))
        rim = max(0, (r - R + .0022) / .0022)
        return r - .0006 * max(0, k - .25) * rim * 3, h + (.00010 * k if h > .001 else 0) - .0009 * max(0, k - .45) * rim
    it.add('disc', lathe(pts, 420, crumb), m.m, 60)
    it.light(lathe([(R - .0002, 0), (R, .0006), (R, H - .0007), (R - .0007, H), (R * .78, H), (.036, H)], 44), smooth=60)
    return it


# --------------------------------------------------------------------------

RESTS = (.45, .45 + 2 * PI / 3, .45 + 4 * PI / 3)


def ash_profile(dense=True):
    """Thick thrown dish: foot, belly, broad rounded lip, slope down to a flat floor."""
    pts = [(.0520, .0030), (.0535, .0006), (.0560, .0000), (.0585, .0006), (.0615, .0040, .002), (.0730, .0130, .008), (.0800, .0270, .012), (.0800, .0365, .0055),
           (.0735, .0398, .006), (.0655, .0370, .006), (.0590, .0230, .010), (.0530, .0125, .009), (.0420, .0098, .010), (0, .0094)]
    return fillet(pts, 8 if dense else 2)


def ash_form(r, h, a):
    """Three thumb-pressed rests and the slight irregularity of a hand-thrown rim."""
    lip = max(0.0, min(1.0, (r - .052) / .012)) * max(0.0, min(1.0, (h - .012) / .012))
    drop = 0.0
    for c in RESTS:
        d = math.sin(a - c) * r
        if math.cos(a - c) > 0:
            bed = .0262 + d * d / .0118 + .10 * max(0, r - .066)
            k = .0022
            t = max(0.0, k - abs(h - bed)) / k
            low = min(h, bed) - t * t * k * .25
            drop = max(drop, h - low)
    wave = .0007 * math.sin(2 * a + .8) + .0004 * math.sin(5 * a + 2)
    return r * (1 + .006 * math.sin(2 * a + 1.1) + .003 * math.sin(3 * a)), h - drop * lip + wave * lip


def ashtray(place, yaw):
    it = Item('ashtray', place, yaw)
    m = Mat('Glaze')
    x, y, z = m.xyz()
    ang = m.math('ARCTAN2', y, x)
    # Tenmoku: near-black where it pools, breaking to rust on every edge.
    flow = m.noise(.016, 5, .62, vec=m.warp((1, 1, .35)))
    edge = m.edges(.0045, .010, .16)
    speck = m.noise(.0011, 3, .65, seed=2)
    pool = m.step(m.add(m.mul(m.sub(flow, .5), .30), m.mul(m.sub(speck, .5), .5)), -.16, .26)
    deep, amber, rust = srgb('130c08'), srgb('3a2013'), srgb('6f381b')
    c = m.mix(deep, amber, pool)
    lip = m.max(edge, m.mul(m.step(z, .0340, .0392), .70))
    hare = m.noise(.0022, 4, .65, vec=m.warp((1, 1, .12)), seed=5)
    c = m.mix(c, rust, m.mul(lip, m.step(hare, .30, .70)))
    c = m.mix(c, srgb('9c7443'), m.mul(m.mul(lip, m.step(hare, .62, .82)), .45))
    # Bare stoneware below the glaze line.
    line = m.add(.0052, m.mul(m.sub(m.noise(.012, 3, .6, vec=m.join(m.mul(m.math('COSINE', ang), .06), m.mul(m.math('SINE', ang), .06), 0)), .5), .0050))
    clay = m.step(m.sub(z, line), .0002, -.0002)
    body = m.mix(srgb('8d6a49'), srgb('a98762'), m.noise(.002, 4, .7, seed=6))
    c = m.mix(c, body, clay)
    # Washed clean. Only the rests have lost a little of their gloss.
    rubbed = 0.0
    for i, a in enumerate(RESTS):
        d = m.node('VectorMath', {0: m.p, 1: (.0640 * math.cos(a), .0640 * math.sin(a), .0265)}, operation='DISTANCE').outputs['Value']
        one = m.step(m.add(d, m.mul(m.sub(m.noise(.004, 3, seed=i), .5), .006)), .0085, .0025)
        rubbed = m.max(rubbed, one) if i else one
    rough = m.lerp(m.line(m.noise(.02, 3, seed=14), .35, .65, .05, .13), .85, clay)
    rough = m.add(rough, m.mul(rubbed, .12))
    n = m.bump(m.noise(.010, 2, seed=15), .00035)
    n = m.bump(m.math('SINE', m.mul(z, 2 * PI / .0042)), .00005, n, .6)              # throwing rings
    n = m.bump(m.step(m.cells(.0058, vec=m.warp(shift=(.2, .3, 0))), .045, .0), .00010, n, invert=True)   # pinholes
    n = m.bump(m.mul(m.noise(.0009, 4, .75, seed=16), clay), .00025, n)
    m.done(c, rough, normal=n)
    it.add('dish', lathe(ash_profile(), 360, ash_form), m.m, 80)
    lo = [q for q in ash_profile(False)]
    it.light(lathe([p for p in lo[2:]], 72, ash_form), smooth=80)
    return it


ITEMS = dict(cassette=lambda: cassette((-.150, TOP, .900), math.radians(-5)),
             remote=lambda: remote((.150, TOP, 1.025), math.radians(7)),
             coaster=lambda: coaster((.352, TOP, .945), .8),
             mug=lambda: mug((.349, TOP + .0053, .942), math.radians(24)),
             ashtray=lambda: ashtray((-.020, TOP, 1.085), .3))
