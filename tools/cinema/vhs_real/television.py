"""The set itself: moulded front with the picture frame and louvred speakers, and the aerials."""
import math

import numpy as np
from mathutils import Matrix, Vector

from kit import Item, Mat, PI, PRINTS, Shape, fillet, grid, inset, lathe, merge, mitred, plate, rbox, rounded_rect, slab
from controls import PANEL, spun, stand
from table_items import grime, plastic

W, H, CY = 1.392, .970, 1.102
SCREEN = (0, 1.12 - CY)                    # centre of the picture on the panel
OPEN = (1.024, .774, .030)                 # hole in the mask, corner radius
LIP = .0385                                # how far the frame stands out of the panel
GRILLE = (.603, 1.165 - CY, .121, .683)


def sweep_ring(outer, profile):
    """Profile (inwards, up) swept round a closed anticlockwise outline."""
    m = len(outer)
    verts, faces = [], []
    for d, z in profile:
        verts += [(x, y, z) for x, y in (inset(outer, d) if d else outer)]
    for j in range(len(profile) - 1):
        faces += [(j * m + i, j * m + (i + 1) % m, (j + 1) * m + (i + 1) % m, (j + 1) * m + i) for i in range(m)]
    # Laid out as four lengths, cut in the middle of the corners.
    corner = sorted(range(m), key=lambda i: -(abs(outer[i][0]) + abs(outer[i][1])))
    cuts = []
    for i in corner:
        if all((outer[i][0] > 0, outer[i][1] > 0) != (outer[c][0] > 0, outer[c][1] > 0) for c in cuts):
            cuts.append(i)
    leg, u, table = 0, 0.0, []
    first = cuts[0]
    for k in range(m):
        i = (first + k) % m
        if k and i in cuts:
            leg, u = leg + 1, 0.0
        step = math.dist(outer[i], outer[(i + 1) % m])
        table.append((i, u + leg * 50, u + step + leg * 50))
        u += step
    span = {i: (a, b) for i, a, b in table}
    v = [0.0]
    for a, b in zip(profile, profile[1:]):
        v.append(v[-1] + math.dist(a, b))
    uv = [[(span[i][0], v[j]), (span[i][1], v[j]), (span[i][1], v[j + 1]), (span[i][0], v[j + 1])] for j in range(len(profile) - 1) for i in range(m)]
    return Shape(verts, faces, uv)


def frame_profile(dense=True):
    n = 7 if dense else 2
    return fillet([(0, 0), (.0004, .0110, .0012), (.0016, LIP, .0065), (.0085, LIP + .0008, .0040), (.0240, .0040, .003), (.0240, -.004)], n)


def front():
    it = Item('front', (0, CY, PANEL))
    m = Mat('SetFront')
    x, y, z = m.xyz()
    grain = m.cells(.0017, 'SMOOTH_F1', vec=m.warp((1, 1, .8)), smooth=.55)
    fine = m.noise(.0007, 2, .6, seed=2)
    c = m.mix((.0155, .0148, .0145), (.026, .0245, .0235), m.step(m.noise(.07, 4, .6, seed=1), .36, .7))
    rub = m.mul(m.edges(.0014, .02, .28), m.step(m.noise(.022, 4, .66, seed=3), .46, .62))
    c = m.mix(c, (.12, .112, .10), m.mul(rub, .7))
    marks = m.scratches(.035, .01, 4, amount=.38)
    c = m.mix(c, (.075, .07, .065), m.mul(marks, .4))
    c, r = grime(m, c, m.sub(.47, m.mul(rub, .08)), 1.0, .07, 5)
    n = m.bump(m.add(m.mul(grain, 1.0), m.mul(fine, .3)), .00006, m.rounded(.0009))
    m.done(c, r, normal=n)
    gx, gy, gw, gh = GRILLE
    outer = rounded_rect(W, H, .013, 10)
    frame = rounded_rect(OPEN[0] + .048, OPEN[1] + .048, OPEN[2] + .024, 12, SCREEN)
    holes = [inset(frame, .003)] + [rounded_rect(gw, gh, .006, 6, (s * gx, gy)) for s in (-1, 1)]
    it.add('panel', stand(plate(inset(outer, .0054), holes, -.012, 0)), m.m, 30)
    edge = fillet([(0, -.022), (0, 0, .0045), (.0055, 0)], 8)
    it.add('edge', stand(sweep_ring(outer, edge)), m.m, 50)
    # A thin plated bead lies in a groove just inside the edge.
    bead = fillet([(.0080, -.001), (.0080, .0024, .0008), (.0118, .0024, .0008), (.0118, -.001)], 5)
    gold = Mat('SetBead')
    gold.done((.50, .43, .30), .34, metal=1.0)
    it.add('bead', stand(mitred(W, H, .013, bead, 1, 1, 10)), gold.m, 50)
    mask = plastic('SetMask', (.0085, .0083, .0088), .30, .000008, .0007, .7, 8, (.10, .095, .09), .8, .0008)
    it.add('mask', stand(sweep_ring(frame, frame_profile())), mask, 50)
    pit = Mat('SetPit')
    pit.done((.0030, .0030, .0032), .8)
    # Louvres over black cloth, joined by three stiles behind.
    louvre = plastic('Louvre', (.015, .0145, .0142), .50, .000018, .0006, 0, 9, (.13, .12, .11), 1.0, .0004)
    # Bars broad enough to stay lines from across the room; light falls on their upper halves.
    pitch, bars = .0096, []
    count = int((gh - .008) / pitch)
    for i in range(count):
        yy = gy + (i - (count - 1) / 2) * pitch
        bars.append(rbox((gw - .0025, .0062, .0052), .0020, 4, (0, 0, 0)).at(0, yy, -.0024, .16))
    left = merge(bars)
    lip = fillet([(0, -.012), (0, .0022, .0012), (.0034, .0022, .0012), (.0034, -.012)], 5)
    around = rounded_rect(gw + .0044, gh + .0044, .0075, 8, (0, gy))
    cloth = Mat('SpeakerCloth')
    u, w_, v = cloth.xyz()
    weave = cloth.mul(cloth.math('SINE', cloth.mul(u, 2 * PI / .0011)), cloth.math('SINE', cloth.mul(v, 2 * PI / .0011)))
    cloth.done(cloth.mix((.004, .004, .004), (.018, .017, .016), cloth.step(weave, -.2, .8)), .95)
    for s in (-1, 1):
        it.add('louvres%d' % s, stand(left.at(s * gx)), louvre, 50)
        it.add('lip%d' % s, stand(sweep_ring([(x + s * gx, y) for x, y in around], lip)), louvre, 50)
        it.add('stiles%d' % s, stand(merge([rbox((.0030, gh - .004, .003), .0006, 1, (s * gx + q * .030, gy, -.0068)) for q in (-1, 0, 1)])), louvre, 50)
        it.add('cloth%d' % s, stand(slab(rounded_rect(gw + .002, gh + .002, .004, 2, (s * gx, gy)), -.0112, -.0105)), cloth.m)
    badge = Mat('SetBadge')
    art = badge.sheet(PRINTS / 'badge.png', (.160, .014), 'xz', (0, .4555), data=True, extend='EXTEND').outputs[0]
    c = badge.mix((.017, .0162, .0158), (.52, .48, .40), badge.mul(art, badge.step(badge.noise(.0011, 4, .7), .14, .34)))
    badge.done(c, .45, normal=badge.bump(badge.cells(.0017, 'SMOOTH_F1', vec=badge.warp((1, 1, .8)), smooth=.55), .00006))
    it.add('badge', stand(slab(rounded_rect(.158, .012, .001, 2, (0, .4555)), -.0002, .00006)), badge.m)

    # Shipping: panel strips round the hole, the swept mask, one grille used on both sides.
    # Nine degrees a step round the corners: the dark glass shows their outline against its own sheen.
    fr = rounded_rect(OPEN[0] + .048, OPEN[1] + .048, OPEN[2] + .024, 10, SCREEN)
    x1, y1 = (OPEN[0] + .048) / 2, (OPEN[1] + .048) / 2
    top, low = SCREEN[1] + y1, SCREEN[1] - y1
    a = W / 2 - .004

    b = H / 2 - .004
    g0, g1 = gx - gw / 2 - .0022, gx + gw / 2 + .0022
    v0, v1 = gy - gh / 2 - .0022, gy + gh / 2 + .0022
    def ruled(stops):
        out = [stops[0]]
        for p, q in zip(stops, stops[1:]):
            out += np.linspace(p, q, max(1, round((q - p) / .055)) + 1)[1:].tolist()
        return np.array(out)
    # One ruling for all strips, so that where two of them meet they carry the same light.
    xs, ys = ruled([-a, -g1, -g0, .012 - x1, x1 - .012, g0, g1, a]), ruled([-b, low + .012, v0, v1, top - .012, b])

    def patch(x0, x1_, y0, y1_):
        us, vs = [k[(k > lo - 1e-6) & (k < hi + 1e-6)] for k, lo, hi in ((xs, x0, x1_), (ys, y0, y1_))]
        it.light(stand(grid(lambda u, v: (u, v, 0), us, vs)), 1.0, 40)
    patch(-a, a, top - .012, b)
    patch(-a, a, -b, low + .012)
    for s in (-1, 1):
        patch(*sorted((s * g1, s * a)), low + .012, top - .012)
        patch(*sorted((s * (x1 - .012), s * g0)), low + .012, top - .012)
        patch(*sorted((s * g0, s * g1)), v1, top - .012)
        patch(*sorted((s * g0, s * g1)), low + .012, v0)
    # The rounded edge and the bead are shapes of their own. As a line of two texels on a flat front they
    # broke up into dashes; now each has the texels for its width, though few along its length.
    # The bead's face is flat to its edges: rounded over half a millimetre they catch the lamp as a row of dots.
    it.light(stand(mitred(W, H, .013, [(0, -.022), (0, -.0045), (.0013, -.0013), (.0045, 0)], 8, 5, 3, .5, 1.6)), 1.0, 60, relief=.1)
    it.light(stand(mitred(W, H, .013, [(.0080, -.0003), (.0083, .0016), (.0115, .0016), (.0118, -.0003)], 8, 5, 3, .35, 3.0)), 1.0, 20, relief=.02, even=6)
    it.light(stand(sweep_ring(refine(fr, .07), frame_profile(False))), .9, 46)
    face = grid(lambda u, v: (-gx + (u - .5) * (gw + .0044), gy + (v - .5) * (gh + .0044), .0016), 2, 12)
    it.light(stand(face), 1.0, 40, twin=(2 * gx, 0, 0), relief=.25)
    it.apart = ('screws',)
    it.aim = (-.45, .85, 0)
    return it


def refine(loop, step):
    """Split long runs of an outline so light can change along them."""
    out = []
    for i, p in enumerate(loop):
        q = loop[(i + 1) % len(loop)]
        n = max(1, round(math.dist(p, q) / step))
        out += [(p[0] + (q[0] - p[0]) * k / n, p[1] + (q[1] - p[1]) * k / n) for k in range(n)]
    return out


def aerials():
    """Two telescopic rods on a moulded base, set at slightly different lengths."""
    it = Item('aerials', (0, 1.600, -.475))
    base = plastic('AerialBase', (.014, .0135, .0135), .42, .00002, .0006, .8, 21)
    chrome = spun('AerialRod', (.60, .59, .57), .14, 22)
    for s, a, b, reach in ((-1, math.radians(23), .16, .56), (1, math.radians(27), .12, .50)):
        x = s * .62
        it.add('foot%d' % s, lathe(fillet([(0, 0), (.036, 0, .002), (.034, .022, .008), (.017, .032, .006), (.013, .044, .004), (0, .045)], 6), 72).at(x), base, 60)
        d = Vector((s * math.sin(a), -math.sin(b) * -1 * .3, math.cos(a))).normalized()
        o = Vector((x, 0, .036))
        u = d.to_track_quat('Z', 'Y').to_matrix().to_4x4()
        rods, at = [], 0.0
        for r, length in ((.0036, .16), (.0029, .15), (.0022, reach - .31 - .02)):
            rods.append(lathe([(0, at), (r, at), (r, at + length - .001), (r - .0004, at + length), (0, at + length)], 28))
            at += length
        rods.append(lathe([(math.sin(q) * .0050, at + .004 - math.cos(q) * .0050) for q in np.linspace(0, PI, 14)], 28))
        rods.append(lathe(fillet([(0, -.010), (.0062, -.010, .002), (.0062, .012, .002), (0, .012)], 4), 28))
        it.add('rod%d' % s, merge(rods).moved(Matrix.Translation(o) @ u), chrome, 50)
        it.light(lathe([(.036, 0), (.0345, .020), (.017, .032), (.013, .045), (0, .045)], 16).at(x), .8, 60)
        low = []
        at = 0.0
        for r, length in ((.0036, .16), (.0029, .15), (.0022, reach - .33)):
            low.append(lathe([(r, at), (r, at + length)], 6))
            at += length
        low.append(lathe([(0, at - .001), (.0050, at + .004), (0, at + .009)], 6))
        it.light(merge(low).moved(Matrix.Translation(o) @ u), .8, 80)
    it.aim = (.62, 1.75, -.475)
    return it


ITEMS = dict(front=front, aerials=aerials)
