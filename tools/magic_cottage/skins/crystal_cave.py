"""Crystal cave skin of the attic: a natural cavern lit by its own crystals.

One bumpy rock shell is walls and ceiling at once, with stalactites, stalagmites, rock shelves and
a flowstone column. Great clusters of faceted crystals in amethyst, aqua and rose stand where the
sitter looks (beside the mouth, on both walls, hanging from a dome in the roof ahead) and each
washes the dark stone near it in its colour. The front wall is the ragged cave mouth behind a thin
waterfall; a shallow pool lies in an alcove on the port side, a rock ledge carries the planter and
the jug, and the seat is a carved stone bench under thick furs. Run through bake_skin.py.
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
path_mat = material("Worn path", (0.40, 0.42, 0.46))
drip_mat = material("Dripstone", (0.44, 0.44, 0.46))
water_mat = material("Pool water", (0.05, 0.30, 0.32), glow=0.6)
shroom_mat = material("Mushroom glow", (0.30, 1.0, 0.75), glow=2.0)
stem_mat = material("Mushroom stem", (0.70, 0.78, 0.74))
fur_mat = material("Grey fur", (0.50, 0.46, 0.42))
fur_edge_mat = material("Grey fur edge", (0.26, 0.23, 0.21))
cream_mat = material("Cream fur", (0.82, 0.76, 0.64))
cream_edge_mat = material("Cream fur edge", (0.46, 0.40, 0.32))
blanket_mat = material("Woven blanket", (0.70, 0.30, 0.22))
throw_mat = material("Woven throw", (0.24, 0.42, 0.46))
wood_mat = material("Crate wood", (0.46, 0.32, 0.20))
iron_mat = material("Camp iron", (0.12, 0.12, 0.14))
rope_mat = material("Camp rope", (0.60, 0.50, 0.32))
lamp_mat = material("Lantern flame", (1.0, 0.70, 0.30), glow=3.0)
brass_mat = material("Lantern brass", (0.74, 0.56, 0.26), 0.3, 0.8)
COLOURS = {"Amethyst": (0.62, 0.35, 1.0), "Aqua": (0.25, 0.85, 1.0), "Rose": (1.0, 0.40, 0.62)}
# Six tones of each colour, from the deep root (0) to the pale glowing core (5).
TONES = 6
crystal_mats = {name: [material("%s tone %d" % (name, tone), tuple(c * (0.25 + 0.15 * tone) for c in colour), glow=0.4 + 0.3 * tone)
                       for tone in range(TONES)] for name, colour in COLOURS.items()}
KEY = Vector((-0.35, -0.55, 0.76)).normalized()
BALLS = ((1.66, -1.15), (1.50, -1.08))


# --- Helpers ----------------------------------------------------------------------------------------
def n(p, scale=1.0, offset=0.0):
    return noise.noise(Vector(p) * scale + Vector((offset, offset * 1.31, offset * 0.71)))


def ease(lo, hi, x):
    t = max(0.0, min(1.0, (x - lo) / (hi - lo)))
    return t * t * (3 - 2 * t)


def relief(p):
    """Layered bulges and folds of the rock, 0 … 1."""
    soft = 0.5 + 0.5 * (0.55 * n(p, 0.42, 1) + 0.30 * n(p, 1.05, 2) + 0.15 * n(p, 2.5, 3))
    fold = (1 - abs(n(p, 0.6, 4))) ** 2
    return max(0.0, min(1.0, (0.62 * soft + 0.38 * fold - 0.22) / 0.5))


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


def kept_clear(p):
    """Where no crystal may reach: the space the film moves through, the air over the planter,
    and the crystal ball's two stands by the sitter's right hand."""
    if abs(p.x) < 3.34 and p.y > -1.05 and p.z < 3.4:
        return True
    if math.hypot(p.x - 4.05, p.y - 3.64) < 0.5 and p.z < 2.5:
        return True
    return p.z < 1.35 and any(math.hypot(p.x - bx, p.y - by) < 0.4 for bx, by in BALLS)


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

    def cluster(self, colour, at, toward, size, count=6, energy=None):
        at, toward = Vector(at), Vector(toward).normalized()
        while kept_clear(at + toward * size * 1.05):
            size *= 0.9
        self.one(colour, at, toward, size, size * (0.15 if size < 1.2 else 0.12))
        made = tries = 0
        while made < count and tries < count * 8:
            tries += 1
            lean = (toward + Vector((rng.uniform(-1, 1), rng.uniform(-1, 1), rng.uniform(-1, 1))).normalized() * rng.uniform(0.3, 0.95)).normalized()
            off = lean - toward * lean.dot(toward)
            length = size * rng.uniform(0.25, 0.78)
            if kept_clear(at + off * size * 0.25 + lean * length * 1.05):
                continue
            self.one(colour, at + off * size * 0.25, lean, length, length * rng.uniform(0.13, 0.19))
            made += 1
        glow(colour + " glow", at + toward * min(size * 0.4, 0.6), (energy or 30) * size * 0.55, COLOURS[colour], 0.12)
        return size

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
        z = floor_z(x, y) if len(at) < 3 else at[2]
        h, r = rng.uniform(0.08, 0.26), rng.uniform(0.045, big)
        lathe("Mushroom stem", (x, y, z - 0.02), [(0.0, 0.0), (0.018, 0.0), (0.013, h + 0.02), (0.0, h + 0.02)], stem_mat, 5)
        lathe("Mushroom cap", (x, y, z + h), [(r * 0.3, -0.005), (r, -0.01), (r * 0.86, r * 0.3), (r * 0.45, r * 0.52), (0.0, r * 0.58)], shroom_mat, 7)
    glow("Mushroom glow", (at[0], at[1], (floor_z(at[0], at[1]) if len(at) < 3 else at[2]) + 0.3), 1.5 + count * 0.3, (0.35, 1.0, 0.75), 0.1)


# --- The shell: a vault displaced into bulges and folds ---------------------------------------------
SPRING, CROWN = 1.0, 4.0
POOL = (-3.95, 1.45, 0.48, 0.95)
DOME = (0.2, 2.7)


def swell(x, z, y):
    """How far the rock may push into the room from the smooth vault at this place."""
    reach = 1.0 if z < 3.4 else 1.15
    low = 1 - ease(1.35, 2.0, z)
    if x > 0:
        # The starboard foot stays put for the ledge; the wall stands back behind the planter.
        reach += (0.06 - reach) * low
        reach += (min(reach, 0.2) - reach) * ease(2.0, 2.5, y) * (1 - ease(2.4, 3.0, z))
    else:
        reach += (min(reach, 0.55) - reach) * low
        # The alcove of the pool.
        reach += (0.12 - reach) * ease(-0.1, 0.5, y) * (1 - ease(2.6, 3.2, y)) * (1 - ease(1.6, 2.4, z))
    # A dome in the roof ahead of the sitter, where the great hanging cluster grows.
    reach += (0.1 - reach) * (1 - ease(0.8, 1.7, math.hypot(x - DOME[0], y - DOME[1]))) * ease(3.2, 3.8, z)
    return reach


collection("Fabric | cave shell")
outline = [(HALF, -0.3 + 1.3 * i / 8, -1.0, 0.0) for i in range(8)]
ARC = 86
for i in range(ARC + 1):
    t = math.pi * i / ARC
    nx, nz = -math.cos(t) / HALF, -math.sin(t) / CROWN
    size = math.hypot(nx, nz)
    outline.append((HALF * math.cos(t), SPRING + CROWN * math.sin(t), nx / size, nz / size))
outline += [(-HALF, 1.0 - 1.3 * (i + 1) / 8, 1.0, 0.0) for i in range(8)]
stations = [-2.85 + i * 0.175 for i in range(48)]
vault = []
for y in stations:
    for x, z, nx, nz in outline:
        reach = swell(x, z, y)
        # Big bulges and folds, and over them a finer chipping so the bare rock has a surface.
        d = reach * relief((x, y, z)) + min(reach, 0.5) * 0.11 * (n((x, y, z), 3.6, 40) + 0.6 * n((x, y, z), 7.5, 41))
        d = max(d, 0.0)
        px, pz = x + nx * d, z + nz * d
        # Nothing may reach into the space the film can move through.
        while y > -1.1 and abs(px) < 3.34 and pz < 3.42 and d > 0.001:
            d *= 0.85
            px, pz = x + nx * d, z + nz * d
        # The rows are shaken along the cave so the facets do not line up in courses.
        vault.append(Vector((px, y + 0.07 * n((x, y, z), 2.9, 45), pz)))
count = len(outline)
quads = [(r * count + i, r * count + i + 1, (r + 1) * count + i + 1, (r + 1) * count + i) for r in range(len(stations) - 1) for i in range(count - 1)]
rock_sheet("Cave vault", vault, quads, lambda c: (0, c.y, 1.7))


def ceiling(x, y):
    return min((p for p in vault if p.z > 2.4), key=lambda p: (p.x - x) ** 2 + (p.y - y) ** 2).z


def wall_point(side, y, z):
    return min((p for p in vault if p.x * side > 2.0 and p.z < 3.4), key=lambda p: (p.y - y) ** 2 + (p.z - z) ** 2).copy()


# The rear wall bulges above and beside the seat and stands back behind it, up past the head of
# a sitter whose seat floats (the player lifts it up to 0.6 m): the overhang starts above 2.3 m.
cols, rows = 50, 30
verts = []
for j in range(rows + 1):
    for i in range(cols + 1):
        x, z = -4.8 + 9.6 * i / cols, -0.3 + 5.7 * j / rows
        seat = (1 - ease(1.5, 2.1, abs(x))) * (1 - ease(2.3, 2.9, z))
        reach = (0.12 + 0.55 * ease(1.3, 2.3, z) + 0.25 * ease(2.6, 3.8, abs(x))) * (1 - seat)
        chip = 0.04 * (1 - seat) * (n((x, 0, z), 3.6, 42) + 0.6 * n((x, 0, z), 7.5, 43))
        shake = 0.035 * (0 < i < cols) * (0 < j < rows)
        verts.append((x + shake * n((x, 1, z), 2.9, 46), REAR - 0.02 + max(0.0, reach * relief((x, REAR - 3.0, z)) + chip), z + shake * n((x, 2, z), 2.9, 47)))
quads = [(j * (cols + 1) + i, j * (cols + 1) + i + 1, (j + 1) * (cols + 1) + i + 1, (j + 1) * (cols + 1) + i) for j in range(rows) for i in range(cols)]
rock_sheet("Cave rear wall", verts, quads, lambda c: (c.x, c.y + 1.0, c.z))


# The front wall: rings of rock around the mouth. The mouth is ragged all the way round, with
# teeth of rock along the top, the sides and the sill, as far as the film and its pane allow.
def reach_to(c, s, x0, x1, z0, z1, mid=2.25):
    hits = []
    if c > 1e-6:
        hits.append(x1 / c)
    if c < -1e-6:
        hits.append(x0 / c)
    if s > 1e-6:
        hits.append((z1 - mid) / s)
    if s < -1e-6:
        hits.append((z0 - mid) / s)
    return min(hits)


SPOKES = 288
mouth = []
for i in range(SPOKES):
    t = i * math.tau / SPOKES
    c, s = math.cos(t), math.sin(t)
    inner = reach_to(c, s, -2.25, 2.25, 0.475, 3.025) + 0.07
    outer = reach_to(c, s, -2.66, 2.66, 0.095, 4.555) - 0.03
    # Position along the rim in metres, so the teeth are the same size on every side.
    rim = (inner * c, inner * s)
    open_ = 0.72 + 0.45 * n((rim[0] * 0.9, rim[1] * 0.9, 0), 1.0, 6) + 0.35 * n((rim[0] * 2.6, rim[1] * 2.6, 0), 1.0, 7)
    along = rim[0] if abs(s) > abs(c) * 0.75 else rim[1]
    tooth = max(0.0, math.sin(along * (6.5 if s > 0.3 else 9.0) + 2.5 * n((rim[0], rim[1], 3), 0.7, 9))) ** 2
    open_ -= (0.70 if s > 0.3 else 0.85) * tooth
    open_ = max(0.03, min(0.97, open_))
    r = inner + (outer - inner) * open_
    mouth.append((r * c, 2.25 + r * s))
for i in range(SPOKES):
    (x0, z0), (x1, z1) = mouth[i], mouth[(i + 1) % SPOKES]
    assert max(abs(x0), abs(x1)) < 2.66 and 0.095 < min(z0, z1) and max(z0, z1) < 4.555, "the mouth leaves its pane"
    for f in (0.0, 0.2, 0.4, 0.6, 0.8):
        x, z = x0 + (x1 - x0) * f, z0 + (z1 - z0) * f
        assert not (abs(x) < 2.25 and 0.475 < z < 3.025), "the mouth cuts into the film"
RINGS = 7
verts = []
for k in range(RINGS + 1):
    for i in range(SPOKES):
        t = i * math.tau / SPOKES
        c, s = math.cos(t), math.sin(t)
        x, z = mouth[i]
        if k == 0:
            verts.append((x, FRONT + 0.165, z))
            continue
        lip = 0.05 + 0.06 * (0.5 + 0.5 * n((c * 4, s * 4, 2), 1.0, 8))
        x1, z1 = x + c * lip, z + s * lip
        far = reach_to(c, s, -4.95, 4.95, -0.5, 5.7)
        f = ((k - 1) / (RINGS - 1)) ** 1.15
        px, pz = x1 + (far * c - x1) * f, z1 + (2.25 + far * s - z1) * f
        back = 0.0 if k == 1 else (0.20 * relief((px, FRONT + 3.0, pz)) + 0.03 * (1 + n((px, 0, pz), 4.0, 44))) * math.sin(math.pi * min(1.0, f * 1.2)) ** 0.5
        verts.append((px, FRONT + back, pz))
quads = [(k * SPOKES + i, k * SPOKES + (i + 1) % SPOKES, (k + 1) * SPOKES + (i + 1) % SPOKES, (k + 1) * SPOKES + i) for k in range(RINGS) for i in range(SPOKES)]
rock_sheet("Cave mouth wall", verts, quads, lambda c: (0, 0.5, 2.25))
# Loose rock stands in the mouth itself, between the wall and the view: boulders on the sill,
# stalagmites up both sides and dripstone from the top, all outside the film's rectangle.
MOUTH_Y = FRONT + 0.085
for x in (-2.05, -1.35, -0.75, 0.1, 0.85, 1.5, 2.1):
    boulder("Sill boulder", (x + rng.uniform(-0.1, 0.1), MOUTH_Y, 0.16 + rng.uniform(0, 0.06)), (rng.uniform(0.2, 0.34), 0.062, rng.uniform(0.12, 0.17)), None, 2, 0.16)
for x, top in ((-2.44, 1.75), (-2.52, 0.95), (2.42, 1.35), (2.50, 2.2), (2.56, 0.8), (-2.56, 2.5)):
    spike("Mouth stalagmite", (x, MOUTH_Y, 0.05), (x + rng.uniform(-0.02, 0.02), MOUTH_Y, top), 0.062, drip_mat, 0.01)
for x, low in ((-1.7, 3.25), (-0.9, 3.6), (-0.2, 3.15), (0.7, 3.5), (1.3, 3.2), (1.95, 3.7)):
    spike("Mouth stalactite", (x, MOUTH_Y, 4.56), (x + rng.uniform(-0.03, 0.03), MOUTH_Y, low), 0.062, drip_mat, 0.01)


# --- Floor: worn rock, rubble at the walls, a smooth path, the pool ---------------------------------
def pool_q(x, y):
    a = math.atan2(y - POOL[1], x - POOL[0])
    k = 1 + 0.10 * math.sin(3 * a + 0.6) + 0.06 * math.sin(5 * a + 2.0)
    return ((x - POOL[0]) / (POOL[2] * k)) ** 2 + ((y - POOL[1]) / (POOL[3] * k)) ** 2


def floor_z(x, y):
    edge = ease(3.45, 4.5, abs(x))
    rear = (1 - ease(-2.6, -2.0, y)) * ease(1.8, 2.8, abs(x))
    h = 0.34 * max(edge, rear * 0.7) * (0.45 + 0.55 * (0.5 + 0.5 * n((x, y, 0), 0.8, 9))) + 0.010 * n((x, y, 0), 1.7, 5)
    wet = 1 - ease(0.75, 1.4, pool_q(x, y))
    return h * (1 - wet) - 0.16 * wet


collection("Fabric | cave floor")
cols, rows = 40, 34
verts = [(-4.8 + 9.6 * i / cols, -2.9 + 8.2 * j / rows) for j in range(rows + 1) for i in range(cols + 1)]
verts = [(x, y, floor_z(x, y)) for x, y in verts]
faces = [(j * (cols + 1) + i, j * (cols + 1) + i + 1, (j + 1) * (cols + 1) + i + 1, (j + 1) * (cols + 1) + i) for j in range(rows) for i in range(cols)]
face(faceted(mesh("Cave floor", verts, faces, floor_mat)), lambda c: (c.x, c.y, 3))
# The path, worn smooth from the mouth to the seat.
ys = [-1.25 + i * 0.3 for i in range(21)]
verts = []
for y in ys:
    mid = 0.38 * math.sin(y * 0.85 + 0.5)
    half = 0.36 + 0.12 * n((0, y, 0), 0.9, 12)
    for i in range(5):
        x = mid + half * (i / 2 - 1) * (1 + 0.06 * n((i, y, 0), 2.0, 13))
        verts.append((x, y, 0.022 if 0 < i < 4 else 0.012))
faces = [(r * 5 + i, r * 5 + i + 1, (r + 1) * 5 + i + 1, (r + 1) * 5 + i) for r in range(len(ys) - 1) for i in range(4)]
face(mesh("Worn path", verts, faces, path_mat), lambda c: (c.x, c.y, 3))
shore = []
for i in range(28):
    a = i * math.tau / 28
    k = 1.12 * (1 + 0.10 * math.sin(3 * a + 0.6) + 0.06 * math.sin(5 * a + 2.0))
    shore.append((POOL[0] + POOL[2] * k * math.cos(a), POOL[1] + POOL[3] * k * math.sin(a), -0.05))
mesh("Pool water", [(POOL[0], POOL[1], -0.05)] + shore, [(0, 1 + i, 1 + (i + 1) % 28) for i in range(28)], water_mat)
for i in range(9):
    a = rng.uniform(-1.9, 1.9)
    x, y = min(-3.55, POOL[0] + POOL[2] * 1.3 * math.cos(a)), POOL[1] + POOL[3] * 1.22 * math.sin(a)
    boulder("Pool stone", (x, y, floor_z(x, y) + 0.02), (rng.uniform(0.08, 0.17), rng.uniform(0.08, 0.17), rng.uniform(0.05, 0.10)), None, 1)

# --- Dripstone ------------------------------------------------------------------------------------------
collection("Fabric | cave dripstone")


def free_spot(x, y):
    """Whether a stalagmite may stand here: off the film's space, the pool, the ledge, the camp,
    the great clusters and the crystal ball."""
    if abs(x) < 3.42 and y > -1.05:
        return False
    if pool_q(x, y) < 2.2 or math.hypot(x - 3.96, y - 0.94) < 0.9 or any(math.hypot(x - bx, y - by) < 0.7 for bx, by in BALLS):
        return False
    if x > 3.2 and y > 2.0 or x < -3.2 and y > 3.6:
        return False
    if abs(x) < 2.3 and y < -1.0:
        return False
    return not (x < -2.6 and y < -1.0)


for _ in range(70):
    x, y = rng.uniform(-4.1, 4.1), rng.uniform(-2.1, 4.65)
    if math.hypot(x - DOME[0], y - DOME[1]) < 1.3:
        continue
    top = ceiling(x, y)
    length = rng.uniform(0.35, 1.4)
    floor_limit = 3.42 if abs(x) < 3.35 and y > -1.05 else 2.35 if abs(x) < 2.0 else 2.55 if math.hypot(x - 4.05, y - 3.64) < 0.8 else 1.9
    length = min(length, top - floor_limit)
    if length > 0.22:
        lean = Vector((rng.uniform(-0.06, 0.06), rng.uniform(-0.06, 0.06), -length))
        spike("Stalactite", (x, y, top + 0.2), Vector((x, y, top)) + lean, 0.06 + 0.09 * length, drip_mat)
placed = 0
while placed < 12:
    x, y = rng.uniform(-4.25, 4.25), rng.uniform(-2.15, 4.6)
    if free_spot(x, y):
        h = rng.uniform(0.3, 1.1)
        spike("Stalagmite", (x, y, floor_z(x, y) - 0.1), (x + rng.uniform(-0.05, 0.05), y + rng.uniform(-0.05, 0.05), floor_z(x, y) + h), 0.09 + 0.10 * h, drip_mat)
        placed += 1
# A flowstone column where a stalactite met its stalagmite, port of the sitter.
COLUMN = (-3.82, -0.45)
pillar("Flowstone column", (*COLUMN, -0.1), (COLUMN[0] + 0.1, COLUMN[1], ceiling(*COLUMN) + 0.3),
       lambda f: 0.16 + 0.26 * abs(2 * f - 1) ** 1.6 + 0.04 * math.sin(f * 23), drip_mat, 9, 12, 0.07)
for k in range(3):
    lathe("Flowstone skirt", (COLUMN[0], COLUMN[1], 0.02 + k * 0.16), [(0.0, 0.0), (0.50 - k * 0.09, 0.0), (0.44 - k * 0.09, 0.10), (0.30 - k * 0.06, 0.17), (0.0, 0.18)], drip_mat, 9).rotation_euler = (0, 0, k * 0.5)
# Rock shelves on the port wall.
rock_block("Rock shelf", (-4.18, 3.3, 1.22), (0.78, 1.0, 0.20), rock_mats[2], 3, 0.04, 0.3)
rock_block("Rock shelf", (-4.22, 2.9, 2.02), (0.62, 0.9, 0.17), rock_mats[1], 3, 0.04, 0.3)
boulder("Boulder", (-4.2, 4.6, 0.25), (0.40, 0.30, 0.40))
boulder("Boulder", (3.95, -2.0, 0.25), (0.50, 0.40, 0.36))
boulder("Boulder", (-4.05, -0.95, 0.18), (0.36, 0.30, 0.26))
boulder("Boulder", (3.85, -0.35, 0.16), (0.32, 0.38, 0.26))

# --- Crystals: the room's lamps ----------------------------------------------------------------------------
collection("Fabric | cave crystals")
crystals = Crystals()
# The great clusters stand where the sitter looks without turning: beside the mouth on both
# sides, over the pool on the port wall, and hanging from the dome in the roof ahead.
crystals.cluster("Amethyst", (-3.78, 4.15, 0.15), (0.14, -0.10, 1.0), 2.0, 13, 34)
crystals.cluster("Aqua", wall_point(-1, 1.5, 0.95) + Vector((0.05, 0, 0)), (1.0, 0.0, 1.05), 1.7, 12, 34)
dome = ceiling(*DOME)
crystals.cluster("Rose", (DOME[0], DOME[1], dome + 0.1), (0.03, -0.08, -1.0), min(1.6, dome - 3.45), 14, 44)
crystals.cluster("Aqua", (-3.65, 4.4, ceiling(-3.65, 4.4) + 0.05), (0.0, -0.45, -0.85), 0.9, 8, 26)
crystals.cluster("Rose", (3.65, 4.3, ceiling(3.65, 4.3) + 0.05), (0.0, -0.45, -0.85), 0.9, 8, 26)
# Lesser clusters behind and beside the sitter.
crystals.cluster("Rose", (3.9, -1.55, 0.3), (-0.2, 0.15, 1.0), 1.15, 9, 18)
crystals.cluster("Amethyst", (2.7, REAR + 0.3, 2.0), (-0.15, 1.0, 0.25), 0.70, 7, 16)
crystals.cluster("Aqua", (-2.9, REAR + 0.3, 2.25), (0.2, 1.0, 0.1), 0.75, 7, 16)
crystals.cluster("Amethyst", wall_point(-1, -1.5, 2.6), (1.0, 0.2, -0.1), 0.70, 7, 16)
crystals.cluster("Rose", (-4.15, 3.2, 1.32), (0.4, -0.1, 1.0), 0.40, 5, 14)
crystals.cluster("Aqua", (-4.2, 2.9, 2.10), (0.5, 0.2, 1.0), 0.34, 5, 14)
crystals.flush("Crystal")
for at, many in (((-3.3, 4.62), 6), ((3.75, -0.95), 5), ((-3.6, -2.05), 5), ((-3.45, 0.35), 5), ((-3.5, 2.55), 4), ((2.9, -2.1), 4), ((-4.15, 3.6, 1.33), 3)):
    mushrooms(at, many)

# --- Port rear: the prospector's camp ------------------------------------------------------------------------
collection("West wall | prospector's camp")


def crate(at, size, turn):
    x, y, z = at
    body = block("Crate", (x, y, z + size[2] / 2), size, wood_mat, 0.012)
    body.rotation_euler = (0, 0, turn)
    for k in (-1, 1):
        band = block("Crate band", (x, y, z + size[2] / 2 + k * size[2] * 0.3), (size[0] + 0.02, size[1] + 0.02, 0.06), iron_mat)
        band.rotation_euler = (0, 0, turn)


crate((-3.45, -1.78, floor_z(-3.45, -1.78)), (0.78, 0.58, 0.50), 0.2)
crate((-2.78, -1.98, 0.0), (0.56, 0.44, 0.38), -0.25)
camp = Crystals()
for colour, x, y, z in (("Aqua", -3.52, -1.74, 0.50), ("Rose", -3.30, -1.84, 0.50), ("Amethyst", -3.62, -1.92, 0.50), ("Amethyst", -2.78, -1.98, 0.38), ("Aqua", -2.90, -1.92, 0.38)):
    camp.cluster(colour, (x, y, z + floor_z(x, y)), (rng.uniform(-0.3, 0.3), rng.uniform(-0.3, 0.3), 1.0), rng.uniform(0.2, 0.3), 3, 8)
camp.flush("Raw crystal")
# The pick leans on the wall; a coil of rope lies on the floor beside the crates.
head = Vector((-4.12, -1.25, 1.05))
line("Pick handle", [(-3.85, -1.05, floor_z(-3.85, -1.05)), tuple(head)], 0.022, wood_mat)
line("Pick head", [tuple(head + Vector((0.0, -0.30, -0.10))), tuple(head + Vector((0.0, -0.15, 0.02))), tuple(head + Vector((0, 0, 0.04))), tuple(head + Vector((0.0, 0.15, 0.02))), tuple(head + Vector((0.0, 0.30, -0.10)))], 0.024, iron_mat)
for k in range(4):
    r = 0.20 - 0.012 * k
    line("Rope coil", [(-3.0 + r * math.cos(a), -1.35 + r * math.sin(a), 0.03 + 0.035 * k) for a in [i * math.tau / 12 for i in range(12)]], 0.02, rope_mat, loop=True)
# The lantern stands on a flat stone by the sitter's left hand.
LAMP = (-2.05, -1.72)
boulder("Lantern stone", (*LAMP, 0.17), (0.34, 0.30, 0.25), rock_mat, 2, 0.12)
LZ = 0.40
lathe("Lantern base", (*LAMP, LZ), [(0.0, 0.0), (0.075, 0.0), (0.075, 0.025), (0.05, 0.04), (0.0, 0.04)], brass_mat, 10)
lathe("Lantern flame", (*LAMP, LZ + 0.04), [(0.0, 0.0), (0.045, 0.0), (0.058, 0.07), (0.045, 0.16), (0.0, 0.16)], lamp_mat, 8)
lathe("Lantern cap", (*LAMP, LZ + 0.20), [(0.0, 0.0), (0.065, 0.0), (0.04, 0.05), (0.015, 0.07), (0.0, 0.07)], brass_mat, 10)
for k in range(4):
    a = k * math.tau / 4 + 0.4
    line("Lantern cage", [(LAMP[0] + 0.062 * math.cos(a), LAMP[1] + 0.062 * math.sin(a), LZ + 0.03), (LAMP[0] + 0.062 * math.cos(a), LAMP[1] + 0.062 * math.sin(a), LZ + 0.21)], 0.005, iron_mat)
line("Lantern handle", [(LAMP[0] + 0.07 * math.cos(a), LAMP[1], LZ + 0.22 + 0.10 * math.sin(a)) for a in [i * math.pi / 6 for i in range(7)]], 0.005, iron_mat)
glow("Lantern light", (LAMP[0] + 0.1, LAMP[1] + 0.2, LZ + 0.3), 7, (1.0, 0.62, 0.28), 0.06)

# --- Starboard: the rock ledge under the planter and the jug ---------------------------------------------------
collection("East wall | herbalist ledge")
adopt_planter()
edge = [(4.52, 2.18), (4.25, 2.14), (3.95, 2.22)]
edge += [(3.64 + 0.13 * n((0, y, 0), 1.9, 20), y) for y in [2.42 + 0.2 * i for i in range(11)]]
edge += [(3.92, 4.60), (4.25, 4.68), (4.52, 4.66)]
verts = [(4.2, 3.4, BENCH)] + [((x + 4.2) / 2, (y + 3.4) / 2, BENCH) for x, y in edge] + [(x, y, BENCH) for x, y in edge]
count = len(edge)
faces = [(0, 1 + i + 1, 1 + i) for i in range(count - 1)]
faces += [(1 + i, 1 + i + 1, 1 + count + i + 1, 1 + count + i) for i in range(count - 1)]
# Below the flat top the ledge runs down to the floor like a buttress of the wall.
for level, (z, out) in enumerate(((1.02, -0.07), (0.72, -0.02), (0.36, 0.05), (-0.08, 0.12))):
    for i, (x, y) in enumerate(edge):
        push = (out + 0.10 * n((x, y, z), 1.6, 21)) * (1 if 0 < i < count - 1 else 0)
        dy = (y - 3.4) / 1.3 * push * 0.5
        verts.append((max(3.40, x - push), y + dy, z))
    base = 1 + count * (level + 1)
    faces += [(base + i, base + i + 1, base + count + i + 1, base + count + i) for i in range(count - 1)]
ledge = faceted(mesh("Rock ledge", verts, faces, rock_mats[2]))
face(ledge, lambda c: (c.x - 3.0, c.y, c.z + (5.0 if c.z > BENCH - 0.01 else 0.0)))
# Boulders shoulder out from under the flat top, so the ledge is a heap of rock and not a block.
for y, x, rx, ry, rz in ((2.52, 4.00, 0.50, 0.46, 0.50), (3.12, 4.04, 0.52, 0.42, 0.52), (3.72, 3.98, 0.48, 0.44, 0.50), (4.3, 4.03, 0.50, 0.42, 0.48)):
    boulder("Ledge boulder", (x, y, 0.50), (rx, ry, rz), None, 2, 0.15)
boulder("Ledge foot", (3.62, 2.35, 0.2), (0.26, 0.34, 0.30))
boulder("Ledge foot", (3.60, 4.45, 0.16), (0.24, 0.30, 0.26))
boulder("Ledge foot", (3.52, 3.3, 0.10), (0.16, 0.22, 0.16), None, 1)
spike("Ledge stalagmite", (3.62, 1.95, 0.0), (3.60, 1.93, 0.85), 0.16, drip_mat)
ledge_crystals = Crystals()
# The starboard great cluster grows from the far end of the ledge, beside the mouth.
ledge_crystals.cluster("Aqua", (4.12, 4.50, BENCH - 0.05), (-0.16, 0.02, 1.0), 1.6, 11, 34)
ledge_crystals.cluster("Amethyst", (4.25, 2.40, BENCH), (-0.15, -0.1, 1.0), 0.26, 3, 10)
ledge_crystals.flush("Ledge crystal")
mushrooms((3.52, 2.9, 0.12), 3, 0.12, 0.06)

# --- Where the hearth stood: a great crystal on a rock plinth ---------------------------------------------------
collection("Kettle")
boulder("Crystal plinth", (3.96, 0.94, 0.2), (0.50, 0.52, 0.42), rock_mat, 2, 0.16)
great = Crystals()
great.cluster("Amethyst", (3.96, 0.94, 0.50), (-0.08, 0.05, 1.0), 2.0, 13, 30)
great.flush("Great crystal")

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

# --- Light for the bake -------------------------------------------------------------------------------------------
# The moon only rims the rock about the mouth; the crystals light the cave.
window_light("Moonlight", (0, FRONT - 0.3, 2.3), (4.2, 3.2), 16, (0.55, 0.68, 1.0))
glow("Pool glimmer", (POOL[0], POOL[1], 0.2), 4, (0.25, 0.9, 0.85), 0.3)

finish("crystal_cave")
