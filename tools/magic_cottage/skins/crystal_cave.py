"""Basalt promontory under a calcite overhang, looking down an underground lake.
The lit shore is baked here. The flooded galleries are built in concepts/crystal_cave.gd.
"""
import math
import random
import sys
from pathlib import Path

import bmesh
import bpy
from mathutils import Quaternion, Vector, noise

sys.path.append(str(Path(__file__).resolve().parents[1]))
from skin_kit import *  # noqa: F401,F403

rng = random.Random(17)
begin((0.002, 0.003, 0.006))

# The rock carries no texture: three close tones laid in strata, the baked light and the modelled
# relief are its whole look, so nothing changes direction where the shell bulges.
rock_mats = [material("Cave rock dark", (0.20, 0.21, 0.26)), material("Cave rock mid", (0.26, 0.28, 0.33)), material("Cave rock pale", (0.32, 0.34, 0.40))]
rock_mat = rock_mats[1]
floor_mat = material("Cave floor", (0.26, 0.28, 0.32))

drip_mat = material("Dripstone", (0.44, 0.44, 0.46))

shroom_mat = material("Mushroom glow", (0.30, 1.0, 0.75), glow=2.0)
stem_mat = material("Mushroom stem", (0.70, 0.78, 0.74))
fur_mat = material("Grey fur", (0.50, 0.46, 0.42))
fur_edge_mat = material("Grey fur edge", (0.26, 0.23, 0.21))
cream_mat = material("Cream fur", (0.82, 0.76, 0.64))
cream_edge_mat = material("Cream fur edge", (0.46, 0.40, 0.32))
blanket_mat = material("Woven blanket", (0.70, 0.30, 0.22))
throw_mat = material("Woven throw", (0.24, 0.42, 0.46))

iron_mat = material("Camp iron", (0.12, 0.12, 0.14))

lamp_mat = material("Lantern flame", (1.0, 0.70, 0.30), glow=3.0)

COLOURS = {"Amethyst": (0.62, 0.35, 1.0), "Aqua": (0.25, 0.85, 1.0)}
# Six tones of each colour, from the deep root (0) to the pale glowing core (5).
TONES = 6
crystal_mats = {name: [material("%s tone %d" % (name, tone), tuple(c * (0.25 + 0.15 * tone) for c in colour), glow=0.4 + 0.3 * tone)
                       for tone in range(TONES)] for name, colour in COLOURS.items()}
KEY = Vector((-0.35, -0.55, 0.76)).normalized()


# --- Helpers ----------------------------------------------------------------------------------------
def n(p, scale=1.0, offset=0.0):
    return noise.noise(Vector(p) * scale + Vector((offset, offset * 1.31, offset * 0.71)))


def ease(lo, hi, x):
    t = max(0.0, min(1.0, (x - lo) / (hi - lo)))
    return t * t * (3 - 2 * t)


class Soup:
    def __init__(self):
        self.verts, self.faces = [], []

    def add(self, verts, faces):
        start = len(self.verts)
        self.verts += [tuple(v) for v in verts]
        self.faces += [tuple(i + start for i in f) for f in faces]

    def build(self, name, mat):
        return mesh(name, self.verts, self.faces, mat) if self.faces else None


def faceted(obj):
    """Cut every face into triangles: the pack judges which way a face looks by its corner
    normals, and a bent quad can be turned away while half of it shows."""
    bm = bmesh.new()
    bm.from_mesh(obj.data)
    bmesh.ops.triangulate(bm, faces=bm.faces[:])
    bm.to_mesh(obj.data)
    bm.free()
    return obj


def stratum(c):
    """Which of the three rock tones a face takes: warped beds with pockets of the others."""
    bed = math.sin(c.z * 1.7 + 2.8 * n(c, 0.30, 30) + c.x * 0.3) * 0.6 + n(c, 0.55, 31) * 0.7
    return 0 if bed < -0.22 else 1 if bed < 0.28 else 2


def rock_sheet(name, verts, quads, toward):
    """A displaced rock surface as triangles in the three tones, wound toward toward(centre)."""
    soups = [Soup() for _ in rock_mats]
    for quad in quads:
        p = [Vector(verts[i]) for i in quad]
        split = ((0, 1, 2), (0, 2, 3)) if (p[0] - p[2]).length < (p[1] - p[3]).length else ((0, 1, 3), (1, 2, 3))
        tone = stratum((p[0] + p[1] + p[2] + p[3]) / 4)
        for tri in split:
            soups[tone].add([p[i] for i in tri], [(0, 1, 2)])
    for soup, mat in zip(soups, rock_mats):
        obj = soup.build(name, mat)
        if obj:
            face(obj, toward)


def boulder(name, at, radii, mat=None, detail=2, rough=0.22):
    """A loose rock: a faceted ball pushed about by noise."""
    bpy.ops.mesh.primitive_ico_sphere_add(subdivisions=detail, radius=1, location=at)
    obj = bpy.context.object
    obj.name = name
    obj.data.materials.append(mat or rng.choice(rock_mats))
    seed = rng.random() * 40
    for v in obj.data.vertices:
        p = v.co.normalized()
        k = 1 + rough * n(p, 1.5, seed) + rough * 0.4 * n(p, 4.0, seed)
        v.co = Vector((p.x * radii[0], p.y * radii[1], p.z * radii[2])) * k
    return obj


def rock_block(name, at, size, mat, cuts=3, rough=0.03, soften=0.22):
    """Hewn stone: a block with rounded shoulders and a pitted face."""
    bpy.ops.mesh.primitive_cube_add(size=1, location=at)
    obj = bpy.context.object
    obj.name = name
    obj.data.materials.append(mat)
    bm = bmesh.new()
    bm.from_mesh(obj.data)
    bmesh.ops.subdivide_edges(bm, edges=bm.edges[:], cuts=cuts, use_grid_fill=True)
    seed = rng.random() * 40
    for v in bm.verts:
        p = v.co.copy()
        ball = p.normalized() * 0.62
        p = p.lerp(ball, soften * min(1.0, p.length * 1.6))
        out = Vector((p.x * size[0], p.y * size[1], p.z * size[2]))
        v.co = out + p.normalized() * rough * n(out + Vector(at), 2.4, seed)
    bmesh.ops.triangulate(bm, faces=bm.faces[:])
    bm.to_mesh(obj.data)
    bm.free()
    return obj


def pillar(name, a, b, radius, mat, sides=7, rings=5, wander=0.05, tip=False):
    """Dripstone from a to b; radius(f) gives its girth along the way."""
    a, b = Vector(a), Vector(b)
    axis = (b - a).normalized()
    u = axis.orthogonal().normalized()
    v = axis.cross(u)
    seed = rng.random() * 40
    verts = []
    for i in range(rings + 1):
        f = i / rings
        c = a.lerp(b, f) + (u * n((f * 3, 0, 0), 1, seed) + v * n((0, f * 3, 0), 1, seed)) * wander * math.sin(math.pi * f)
        for k in range(sides):
            ang = k * math.tau / sides + i * 0.3
            d = u * math.cos(ang) + v * math.sin(ang)
            verts.append(c + d * max(radius(f), 0.004) * (1 + 0.22 * n(c + d * 0.2, 5.0, seed)))
    faces = [(i * sides + k, i * sides + (k + 1) % sides, (i + 1) * sides + (k + 1) % sides, (i + 1) * sides + k)
             for i in range(rings) for k in range(sides)]
    if tip:
        verts.append(b + axis * radius(1.0) * 2)
        faces += [(rings * sides + k, rings * sides + (k + 1) % sides, len(verts) - 1) for k in range(sides)]
    return faceted(mesh(name, verts, faces, mat))


def spike(name, base, tip, radius, mat, wander=0.04):
    return pillar(name, base, tip, lambda f: radius * (1 - f) ** 0.8 + 0.01, mat, 6, 4, wander, True)


class Crystals:
    """Hexagonal crystals with pointed ends, drawn unlit. Each is banded along its length from a
    deep root to a pale core at the tip, every facet a tone lighter or darker by the way it faces,
    and each of its six edges is a thin bevel two tones brighter: glowing glass, not flat colour.
    The light a cluster gives is a lamp of its colour among the crystals."""

    def __init__(self):
        self.soups = {name: [Soup() for _ in range(TONES)] for name in COLOURS}

    def one(self, colour, base, axis, length, radius):
        axis = Vector(axis).normalized()
        u = axis.orthogonal().normalized()
        u.rotate(Quaternion(axis, rng.uniform(0, 1.0)))
        v = axis.cross(u)
        base = Vector(base) - axis * 0.12
        body = 0.12 + length * (1 - rng.uniform(0.16, 0.3))
        tip = base + axis * (0.12 + length) + (u * rng.uniform(-0.3, 0.3) + v * rng.uniform(-0.3, 0.3)) * radius

        def girdle(f):
            out = []
            for k in range(6):
                for turn in (-0.11, 0.11):
                    a = k * math.tau / 6 + turn
                    out.append(base + axis * body * f + (u * math.cos(a) + v * math.sin(a)) * radius * (1 - 0.12 * f))
            return out
        levels = [girdle(f) for f in (0.0, 0.3, 0.62, 1.0)]
        for k in range(12):
            j = (k + 1) % 12
            bevel = k % 2 == 0
            bands = [([levels[b][k], levels[b][j], levels[b + 1][j], levels[b + 1][k]], b) for b in range(3)]
            bands.append(([levels[3][k], levels[3][j], tip], 3))
            for corners, band in bands:
                normal = (corners[1] - corners[0]).cross(corners[2] - corners[0]).normalized()
                lit = normal.dot(KEY)
                tone = band + (2 if bevel or lit > 0.3 else 1 if lit > -0.2 else 0)
                self.soups[colour][min(TONES - 1, tone)].add(corners, [tuple(range(len(corners)))])

    def flush(self, label):
        """Build what has gathered into the current collection."""
        for colour, soups in self.soups.items():
            for soup, mat in zip(soups, crystal_mats[colour]):
                obj = soup.build(label, mat)
                if obj:
                    # The lamp sits among the crystals; they must not swallow its light.
                    obj.visible_shadow = False
        self.soups = {name: [Soup() for _ in range(TONES)] for name in COLOURS}


def mushrooms(at, count, spread=0.25, big=0.09):
    for _ in range(count):
        x, y = at[0] + rng.uniform(-spread, spread), at[1] + rng.uniform(-spread, spread)
        z = at[2]
        h, r = rng.uniform(0.08, 0.26), rng.uniform(0.045, big)
        lathe("Mushroom stem", (x, y, z - 0.02), [(0.0, 0.0), (0.018, 0.0), (0.013, h + 0.02), (0.0, h + 0.02)], stem_mat, 5)
        lathe("Mushroom cap", (x, y, z + h), [(r * 0.3, -0.005), (r, -0.01), (r * 0.86, r * 0.3), (r * 0.45, r * 0.52), (0.0, r * 0.58)], shroom_mat, 7)
    glow("Mushroom glow", (at[0], at[1], at[2] + 0.3), 1.5 + count * 0.3, (0.35, 1.0, 0.75), 0.1)


# The basalt bench sits on a promontory jutting into the lake. A fracture along the
# shore exposes the darker underlying beds. Ripples come within a metre of the plants.
collection("Fabric | littoral shelf")
def shore(x):
    return 4.96 + .62 * math.sin(x * 1.24 + .6) + .42 * math.sin(x * 2.27) + .11 * math.sin(x * 4.1)


def paving_point(i, j):
    x = i * .3 - 6.
    y = -4.5 + (shore(x) + 4.5) * j / 32
    q = Vector((x, y, 0))
    return Vector((x + n(q, 2, 28) * .1, y + n(q, 2, 23) * .11, .017 * n(q, .75, 25) - .12 * ease(28, 32, j)))


def flat_grid(name, nu, nv, point, mat):
    verts = [point(i, j) for j in range(nv + 1) for i in range(nu + 1)]
    faces = [(q, q+1, q+nu+2, q+nu+1) for j in range(nv) for i in range(nu) for q in [j * (nu+1) + i]]
    faceted(mesh(name, verts, faces, mat))


flat_grid("Worn basalt", 40, 32, paving_point, floor_mat)
for i in range(40):
    a, b = paving_point(i, 32), paving_point(i + 1, 32)
    for j, (extension, dz) in enumerate([(.07, -.13), (.12, -.29), (.02, -.50), (.05, -1.13)]):
        c = paving_point(i, 32) + Vector((0, extension, dz))
        d = paving_point(i+1, 32) + Vector((0, extension, dz))
        face(mesh("Wet edge", [a,b,d,c], [(0,1,2,3)], rock_mats[(j+1)%3]), lambda p:(p.x, p.y + 1, 0))
        a,b = c,d

# Overhanging rib behind the seat, turning down over the left bank.
def rib_point(a, j):
    w = (a - 5.) / 43. * math.pi
    profile = [(6.7, 3.3, -.91), (6.1, 3.49, .1), (6.3, 3.30, 1.42), (6.93, 3.68, 2.51),
               (6.22, 3.18, 3.05), (6.86, 3.79, 4.69), (6.13, 3.8, 5.98), (5.2, 3.55, 6.43),
               (3.32, 2.76, 6.91), (.75, 1.8, 7.61)]
    m = min(j // 3, len(profile)-2)
    rx, ry, z = Vector(profile[m]).lerp(Vector(profile[m+1]), (j/3 - m))
    p = Vector((rx*math.cos(w), -ry*math.sin(w) + (1.5 if w<1 else 3.15) * abs(math.cos(w))**3, z))
    return p + Vector((.57*n(p, .76, 1), .54*n(p, .71, 2), .43*n(p, .67, 3)))


verts = [rib_point(i,j) for j in range(28) for i in range(61)]
rock_sheet("Folded basalt", verts, [(k,k+1,k+62,k+61) for k in range(len(verts)-61) if k % 61 != 60], lambda p: EYE)
for i in range(17):
    x, y = rng.uniform(-5.9,-4.99), rng.uniform(-1.9,5.6)
    boulder("Scree", (x,y,rng.uniform(-.11,.5)), (rng.uniform(.49,.94), rng.uniform(.72,1.49), rng.uniform(.46,1.71)))
# A calcite canopy with deep hollows and tapered flowstone.
for x,y,z,w,h,d in [(-4.6,.84,7.1,3.6,5.1,1.61),(-2.,-1.71,7.2,3.94,3.68,1.84),
                    (-5.34,4.56,6.76,3.51,3.08,1.5), (2.3,-1.81,7.62,3.3,4.02,2.03)]:
    boulder("Flowstone", (x,y,z), (w,h,d), rock_mats[0], 3, .135)
    for i in range(15):
        px, py = x + rng.uniform(-w*.68,w*.68), y + rng.uniform(-h*.54,h*.54)
        low = 3.81 if px < -4.45 or py > 5.39 else 5.04
        spike("Pendant", (px,py,z), (px+.06,py-.02,rng.uniform(low,5.76)), rng.uniform(.15,.42), rng.choice(rock_mats))

# Crystals grow out of a single fault. Sideways fans and the bright root fragments
# repeat the same axis at smaller scales. The backlit far outcrop continues the vein.
def geode(colour, base, length, axis, count, power):
    cluster = Crystals()
    p = Vector(base)
    boulder("Crystal root", p - Vector((0,0,.15*length)), (.25*length,.37*length,.25*length), rock_mats[1], 2)
    cluster.one(colour, p, axis, length, .112 * length)
    for i in range(count):
        f = (i + .3) / count
        a = 2.4 * i
        off = Vector((math.sin(a)*.46, math.cos(a), .0))
        q = p + off * (.23*length) - Vector((0,0,.018*length))
        lean = Vector(axis) + off * (.31 + .65*f)
        scale = length * (1. - .8*f) * rng.uniform(.56,.85)
        cluster.one(colour, q, lean, scale, rng.uniform(.108,.18) * scale)
    cluster.flush("Quartz")
    glow("Refraction", p + Vector(axis) * (.37*length), power, COLOURS[colour], .32 * length)


for x,y,z,l,a,count,power,kind in [
        (-5.01,3.23,.74,3.36,(.076,.23,1.),10,113,"Aqua"),
        (-4.52,1.71,.56,1.10,(.16,-.34,1.),5,44,"Aqua"),
        (-4.68,.87,.08,.60,(.16,-.34,1.),5,16,"Amethyst"),
        (-3.79,6.54,-.06,2.10,(.36,.12,1.),7,78,"Aqua"),
        (-3.63,5.76,-.06,1.27,(.21,.14,1.),5,24,"Aqua"),
        (-3.3,-2.94,.28,1.92,(.18,.18,1.),7,41,"Amethyst"),
        (3.86,-2.21,.56,2.35,(.39,-.21,1.),9,68,"Amethyst"),
        (4.55,-.46,.08,.86,(.1,.36,1.),6,21,"Amethyst"),
        (5.28,4.42,-.03,1.37,(.16,.34,1.),7,42,"Aqua")]:
    geode(kind, (x,y,z), l, a, count, power)
for x,y in [(-4.28,.17), (-4.21,1.35), (-4.16,3.86), (4.44,.13), (4.49,1.83)]:
    mushrooms((x,y,0.), 5, .19)
for i in range(55):
    x = rng.uniform(-5.2,5.1)
    y = shore(x) - rng.uniform(.08,.35)
    boulder("Slate", (x,y,-.162), (rng.uniform(.08,.31), rng.uniform(.15,.28), .165), detail=1)
# Wet rocks merge into the near island across the bank.
for x,y,z,w in [(-3.65,6.71,-.38,1.14),(-3.63,5.93,-.37,.59),(-5.22,5.34,-.18,1.15),(5.91,4.08,-.21,1.55)]:
    boulder("Wet crag", (x,y,z), (w,w*1.35,w*.5), detail=2)

collection("East wall | herbalist apothecary stone")
adopt_planter()
# A polished ledge left when the cave was hollowed, with a pale vein just below its lip.
block("Polished basalt", (4.276,3.48,BENCH-.067), (.90,2.12,.134), rock_mats[2], .025)
block("Calcite line", (4.28,3.48,.989), (.902,2.09,.026), drip_mat, .007)
for i in range(4):
    w = .80 - .08 * math.sin(i*.85)
    rock_block("Broken bed", (4.43,3.49,.126 + i*.24), (w+.13,2.16-i*.04,.305), rock_mats[i%3], 5,.023,.085)
boulder("Root", (5.11,3.53,.11), (.87,1.62,1.03), rock_mats[1], 2)

# The explorer has left a survey lamp and field notebook on a low stone step.
collection("Kettle")
rock_block("Stone", (4.56,1.14,.3), (1.26,1.48,.7), rock_mats[1], 5, .04)
block("Lamp stand", (4.49,1.14,.656), (1.11,1.32,.086), drip_mat, .023)
for x,y,z,size in [(4.23,1.44,.699,1.), (4.61,.97,.699,.72)]:
    def spin(label, profile, mat):
        return lathe(label, (x,y,z), [(r*size,h*size) for r,h in profile], mat, 10)
    spin("Copper", [(.16,0.), (.158,.035), (.09,.083),(.11,.129)], iron_mat)
    bulb = spin("Lamp", [(.09,.1), (.106,.14), (.089,.37), (.071,.41)], lamp_mat)
    bulb.visible_shadow = False
    spin("Vent", [(.118,.35), (.12,.38), (.045,.44), (.042,.49), (.0,.49)], iron_mat)
    for s in [-1,1]:
        beam("Guard", (x+s*.09*size,y,z+.063*size), (x+s*.10*size,y,z+.38*size), .012,.019,iron_mat)
    glow("Lamplight", (x,y,z+.231*size), 17*size, (1.,.42,.13), .17)
for i in range(2):
    block("Journal", (4.18,.85,.73+i*.07), (.35,.47,.064), blanket_mat if i else throw_mat, .008).rotation_euler.z = .52*i


# --- The seat: a carved stone bench piled with furs and blankets --------------------------------------------------
# It stops short of the crystal ball's stands by the sitter's right hand.
collection("South wall | stone bench")
rock_block("Bench seat", (0, -1.85, 0.19), (2.62, 0.86, 0.42), rock_mats[2], 4, 0.02, 0.16)
rock_block("Bench back", (0, -2.17, 0.70), (2.62, 0.22, 0.84), rock_mats[1], 4, 0.025, 0.2)
for side in (-1, 1):
    boulder("Bench arm", (side * 1.18, -1.92, 0.50), (0.17, 0.36, 0.22), rock_mats[1], 2, 0.12)


def pelt(name, path, centre, half, thick, mat, edge_mat, seed, across=18, steps=24):
    """A fur laid along a (y, z) path over the seat and the back: a thick pad that swells from
    its hem to a rounded middle, tufted all over, with a darker hem where the underside shows."""
    lengths = [0.0]
    for a, b in zip(path, path[1:]):
        lengths.append(lengths[-1] + math.hypot(b[0] - a[0], b[1] - a[1]))

    def along(f):
        want = f * lengths[-1]
        k = max(i for i in range(len(path) - 1) if lengths[i] <= want + 1e-9)
        t = (want - lengths[k]) / (lengths[k + 1] - lengths[k])
        return Vector((path[k][0] + (path[k + 1][0] - path[k][0]) * t, path[k][1] + (path[k + 1][1] - path[k][1]) * t))

    verts = []
    for j in range(steps + 1):
        f = j / steps
        here = along(f)
        run = (along(min(1.0, f + 0.04)) - along(max(0.0, f - 0.04))).normalized()
        out = Vector((run.y, -run.x))
        # A hide is widest across the shoulders and haunches and narrow at the neck.
        reach = half * (0.66 + 0.34 * math.sin(math.pi * f) ** 0.5) * (1 + 0.16 * math.sin(f * math.pi * 3 + seed))
        for i in range(across + 1):
            s = 2 * i / across - 1
            x = centre + reach * s * (1 + 0.05 * n((i * 1.1, j * 0.9, seed)))
            swell_ = math.sqrt(max(0.0, 1 - s ** 4)) * math.sqrt(max(0.0, 1 - (2 * f - 1) ** 6))
            h = swell_ * (thick + 0.016 * n((x * 13, j * 1.9, seed)) + 0.010 * n((x * 31, j * 4.3, seed)))
            verts.append((x, here.x + out.x * h, here.y + out.y * h))
    body, hem = Soup(), Soup()
    for j in range(steps):
        for i in range(across):
            quad = [verts[j * (across + 1) + i], verts[j * (across + 1) + i + 1], verts[(j + 1) * (across + 1) + i + 1], verts[(j + 1) * (across + 1) + i]]
            (hem if i in (0, across - 1) or j in (0, steps - 1) else body).add(quad, [(0, 1, 2, 3)])
    # The seat's own pieces are drawn from both sides and never turned, so fur can be smooth.
    for obj in (body.build(name, mat), hem.build(name + " hem", edge_mat)):
        for poly in obj.data.polygons:
            poly.use_smooth = True


over = [(-1.40, 0.14), (-1.41, 0.34), (-1.47, 0.415), (-1.66, 0.42), (-1.88, 0.42), (-2.03, 0.43), (-2.065, 0.62), (-2.07, 0.84), (-2.07, 1.04), (-2.10, 1.14), (-2.21, 1.15), (-2.28, 1.02)]
pelt("Grey fur", over, 0.05, 0.62, 0.055, fur_mat, fur_edge_mat, 3.0)
pelt("Cream fur", over[1:10], -0.84, 0.36, 0.05, cream_mat, cream_edge_mat, 8.0, 14, 22)
pelt("Woven blanket", over[4:], 0.90, 0.30, 0.022, blanket_mat, blanket_mat, 5.0, 10, 14)
rock_block("Folded throw", (0.90, -1.72, 0.475), (0.46, 0.50, 0.11), throw_mat, 2, 0.008, 0.3)
rock_block("Folded throw", (0.92, -1.73, 0.57), (0.40, 0.44, 0.08), blanket_mat, 2, 0.008, 0.3)


# The off-axis skylight reflects off the pool and lights just the high facets of the roof.
window_light("Moon shaft", (4.62, 6.98, 5.31), (5.12, 5.54), 978, (.49,.85,1.), (math.radians(-61), math.radians(29), 0))
window_light("Pool bounce", (.36, 5.31, .38), (5.1,1.73), 142, (.16,.78,1.), (math.radians(-114),0,0))
window_light("Cool penumbra", (1.,.26,4.87), (5.1,5.2), 73, (.52,.66,1.), (0,0,0))
glow("Lamplight", (.35,-1.32,1.84), 21, (1.,.66,.44), .53)
glow("Quartz", (-3.8,2.61,2.74), 48, (.33,.73,1.), .44)
glow("Pool glint", (4.97,3.62,2.37), 47, (.40,.76,1.), .33)
finish("crystal_cave")
