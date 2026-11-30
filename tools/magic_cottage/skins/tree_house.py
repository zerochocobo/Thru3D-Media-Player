"""Tree house skin of the attic: a room high in a giant tree, in a summer forest at dusk.

A living trunk stands in the rear starboard corner and sends one bough over the sitter's shoulder
to carry the ridge, and a second along the rear wall. Crooked branch rafters hold a shingle roof,
hipped at the rear. The walls are uneven planks with leaves showing through the gaps, the front is
one wide opening with a branch-and-rope railing onto the canopy, and the seat is a split-log bench
under sheepskins. Run through bake_skin.py.
"""
import math
import random
import sys
from pathlib import Path

import bmesh
from mathutils import Vector, noise

sys.path.append(str(Path(__file__).resolve().parents[1]))
from skin_kit import *  # noqa: F401,F403

rng = random.Random(41)
X, Y, Z = Vector((1, 0, 0)), Vector((0, 1, 0)), Vector((0, 0, 1))
begin((0.004, 0.008, 0.006))

bark_mat = material("Bark", (0.30, 0.22, 0.15))
branch_mat = material("Branch", (0.42, 0.31, 0.20))
rope_mat = material("Rope", (0.62, 0.50, 0.30))
plank_mats = [material("Plank honey", (0.72, 0.50, 0.24)), material("Plank amber", (0.60, 0.38, 0.17)), material("Plank weathered", (0.50, 0.42, 0.30))]
shingle_mats = [material("Shingle pale", (0.56, 0.44, 0.28)), material("Shingle brown", (0.42, 0.30, 0.18)), material("Shingle moss", (0.38, 0.38, 0.20))]
hip_mats = [material("Hip shingle pale", (0.56, 0.44, 0.28)), material("Hip shingle brown", (0.42, 0.30, 0.18))]
roof_dark_mat = material("Roof dark", (0.05, 0.04, 0.03))
floor_mats = [material("Floor board honey", (0.66, 0.46, 0.24)), material("Floor board amber", (0.54, 0.36, 0.18)), material("Floor board pale", (0.70, 0.56, 0.34))]
subfloor_mat = material("Subfloor", (0.04, 0.03, 0.02))
mat_mat = material("Grass mat", (0.62, 0.62, 0.30))
braid_mat = material("Mat braid", (0.42, 0.44, 0.18))
dusk_mat = material("Leaf dusk", (0.03, 0.10, 0.07), glow=0.4)
glint_mat = material("Leaf glint", (0.10, 0.26, 0.10), glow=0.4)
leaf_mat = material("Leaf light", (0.26, 0.46, 0.14))
gap_leaf_mats = [material("Gap leaf bright", (0.22, 0.50, 0.16), glow=0.6), material("Gap leaf mid", (0.10, 0.30, 0.10), glow=0.5), material("Gap leaf deep", (0.04, 0.15, 0.07), glow=0.4)]
sky_mats = [material("Dusk glimpse amber", (0.80, 0.50, 0.18), glow=0.8), material("Dusk glimpse teal", (0.12, 0.34, 0.36), glow=0.6)]
firefly_mat = material("Firefly glow", (1.0, 0.82, 0.30), glow=2.0)
jar_mat = material("Jar glass", (0.55, 0.42, 0.12), glow=1.0)
bulb_mat = material("String bulb", (1.0, 0.70, 0.30), glow=2.0)
iron_mat = material("Stove iron", (0.09, 0.09, 0.10))
ember_mat = material("Stove ember", (1.0, 0.45, 0.10), glow=3.0)
kettle_mat = material("Enamel kettle", (0.30, 0.52, 0.56), 0.3, 0.4)
brass_mat = material("Brass", (0.78, 0.58, 0.24), 0.3, 0.8)
stone_mat = material("Hearth stone", (0.40, 0.39, 0.36))
fleece_mat = material("Sheepskin", (0.86, 0.80, 0.66))
fleece_hem_mat = material("Sheepskin hem", (0.50, 0.42, 0.30))
pelt_mat = material("Dark pelt", (0.36, 0.26, 0.18))
pelt_hem_mat = material("Dark pelt hem", (0.18, 0.12, 0.08))
patch_mats = [material("Patch madder", (0.66, 0.20, 0.14)), material("Patch mustard", (0.80, 0.58, 0.16)),
              material("Patch moss", (0.32, 0.44, 0.18)), material("Patch indigo", (0.20, 0.30, 0.46))]
nest_mat = material("Nest", (0.40, 0.30, 0.18))
egg_mat = material("Egg", (0.62, 0.78, 0.80))
acorn_mat = material("Acorn", (0.56, 0.40, 0.18))
basket_mat = material("Basket", (0.66, 0.52, 0.28))
depth_mat = material("Hatch depth", (0.02, 0.07, 0.06), glow=0.3)


# --- Modelling helpers ---------------------------------------------------------------------------
def outward(obj):
    """Wind every closed piece of a mesh outward."""
    bm = bmesh.new()
    bm.from_mesh(obj.data)
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    bm.to_mesh(obj.data)
    bm.free()
    return obj


def rounded(obj):
    for poly in obj.data.polygons:
        poly.use_smooth = True
    return obj


class Soup:
    """Many small closed pieces gathered into one mesh."""

    def __init__(self):
        self.verts, self.faces = [], []

    def add(self, verts, faces):
        start = len(self.verts)
        self.verts += [tuple(v) for v in verts]
        self.faces += [tuple(i + start for i in f) for f in faces]

    def build(self, name, mat, closed=True):
        if not self.faces:
            return None
        obj = mesh(name, self.verts, self.faces, mat)
        return outward(obj) if closed else obj


def spline(points, steps):
    """Catmull-Rom through control points of any width (a radius can ride along)."""
    pts = [Vector(p) for p in points]
    out = []
    for i in range(len(pts) - 1):
        p0, p1, p2, p3 = pts[max(i - 1, 0)], pts[i], pts[i + 1], pts[min(i + 2, len(pts) - 1)]
        for s in range(steps):
            t = s / steps
            out.append(0.5 * (2 * p1 + (p2 - p0) * t + (2 * p0 - 5 * p1 + 4 * p2 - p3) * t * t + (3 * p1 - p0 - 3 * p2 + p3) * t ** 3))
    return out + [pts[-1]]


def limb(name, controls, mat, sides=8, steps=4, lumps=0.08, twist=0.12):
    """A branch: a lumpy, slightly twisting tube through (x, y, z, radius) control points."""
    pts = spline(controls, steps) if len(controls) > 2 else [Vector(p) for p in controls]
    centres, radii = [Vector(p[:3]) for p in pts], [p[3] for p in pts]
    count = len(centres)
    side = (centres[1] - centres[0]).normalized().orthogonal().normalized()
    verts = []
    for i, c in enumerate(centres):
        along = (centres[min(i + 1, count - 1)] - centres[max(i - 1, 0)]).normalized()
        side = (side - along * side.dot(along)).normalized()
        other = along.cross(side)
        for k in range(sides):
            a = k * math.tau / sides + twist * i
            d = side * math.cos(a) + other * math.sin(a)
            verts.append(c + d * radii[i] * (1 + lumps * noise.noise((c + d * radii[i]) * 2.6)))
    faces = [(i * sides + k, i * sides + (k + 1) % sides, (i + 1) * sides + (k + 1) % sides, (i + 1) * sides + k)
             for i in range(count - 1) for k in range(sides)]
    faces += [tuple(reversed(range(sides))), tuple(range((count - 1) * sides, count * sides))]
    # Faceted and cut into triangles: the pack judges which way a face looks by its corner
    # normals, and smoothed or bent quads on so coarse a tube disagree with what is seen.
    obj = mesh(name, verts, faces, mat)
    bm = bmesh.new()
    bm.from_mesh(obj.data)
    bmesh.ops.triangulate(bm, faces=bm.faces[:])
    bm.to_mesh(obj.data)
    bm.free()
    return obj


def board(soup, origin, across, inward, up, width, length, thick=0.035, lean=0.0, bow=0.010, slant=0.0, wobble=0.006):
    """A hand-sawn board: a bent box from origin, `width` along across and `length` along up,
    its face at origin and its back `thick` away from inward. Edges wander and the end is cut askew."""
    origin, across, inward, up = Vector(origin), Vector(across), Vector(inward), Vector(up)
    rows = max(1, round(length / 0.5))
    seed = rng.random() * 60
    verts = []
    for j in range(rows + 1):
        f = j / rows
        for e in (0, 1):
            run = length * f + (slant * e if j == rows else 0)
            shift = e * width + lean * length * f + wobble * noise.noise(Vector((seed + e * 3.1, f * length * 1.5, 0)))
            base = origin + across * shift + up * run + inward * (bow * noise.noise(Vector((seed, f * length * 0.8, 5))))
            verts += [base, base - inward * thick]
    faces = []
    for j in range(rows):
        a, b = j * 4, j * 4 + 4
        faces += [(a, a + 2, b + 2, b), (a + 1, b + 1, b + 3, a + 3), (a, b, b + 1, a + 1), (a + 2, a + 3, b + 3, b + 2)]
    faces += [(0, 1, 3, 2), (rows * 4, rows * 4 + 2, rows * 4 + 3, rows * 4 + 1)]
    soup.add(verts, faces)


def build_all(soups, mats, label):
    for soup, mat in zip(soups, mats):
        soup.build(label, mat)


def plank_wall(start, across, inward, span, top, openings=(), widths=(0.13, 0.33), margin=0.06):
    """Upright planks of differing widths and heights along a wall, with gaps between them.
    openings are (u, z) contours in wall coordinates that the planks stop short of."""
    soups = [Soup() for _ in plank_mats]
    start, across = Vector(start), Vector(across)
    u = 0.0
    while u < span - 0.05:
        width = min(rng.uniform(*widths), span - u)
        blocked = []
        for contour in openings:
            hit = [z for cu, z in contour if u - margin <= cu <= u + width + margin]
            if hit:
                blocked.append((min(hit) - 0.02, max(hit) + 0.02))
        height = top(u + width / 2)
        pieces, low = [], 0.0
        for z0, z1 in sorted(blocked):
            if z0 - low > 0.06:
                pieces.append((low, z0, False))
            low = max(low, z1)
        if height - low > 0.06:
            pieces.append((low, height, True))
        for z0, z1, free in pieces:
            board(rng.choice(soups), start + across * u + Z * z0, across, inward, Z, width, z1 - z0,
                  lean=rng.uniform(-0.006, 0.006), slant=rng.uniform(-0.07, 0.07) if free else 0)
        u += width + (rng.uniform(0.05, 0.09) if rng.random() < 0.12 else rng.uniform(0.004, 0.02))
    build_all(soups, plank_mats, "Wall plank")


def blob(centre, radius, wobbles, count=48):
    """A crooked round contour in (x, z)."""
    out = []
    for i in range(count):
        t = i * math.tau / count
        r = radius * (1 + sum(amp * math.sin(k * t + phase) for k, amp, phase in wobbles))
        out.append((centre[0] + r * math.cos(t), centre[1] + r * math.sin(t)))
    return out


def frame(name, contour, y, radius, mat=None):
    """A branch bent round an opening, in two halves that meet at the top and bottom."""
    count = len(contour)
    low = min(range(count), key=lambda i: contour[i][1])
    order = [contour[(low + i) % count] for i in range(count + 1)]
    half = count // 2
    for part in (order[:half + 2], order[half:]):
        picks = part[::max(1, len(part) // 9)] + [part[-1]]
        limb(name, [(x, y, z, radius * rng.uniform(0.85, 1.15)) for x, z in picks], mat or branch_mat, 7, 3)


def leaf_spray(name, at, size, mat, count=7):
    """A cluster of leaves: small rhombs at all angles, drawn from both sides."""
    verts, faces = [], []
    for _ in range(count):
        c = Vector(at) + Vector((rng.uniform(-1, 1), rng.uniform(-1, 1), rng.uniform(-1, 1))) * size
        a = Vector((rng.uniform(-1, 1), rng.uniform(-1, 1), rng.uniform(-1, 1))).normalized()
        b = a.orthogonal().normalized()
        n = len(verts)
        verts += [c - a * size * 0.55, c + b * size * 0.22, c + a * size * 0.55, c - b * size * 0.22]
        faces += [(n, n + 1, n + 2, n + 3), (n + 3, n + 2, n + 1, n)]
    return mesh(name, verts, faces, mat)


def bead(name, at, radii, mat):
    """A small faceted bead: bulbs, fireflies, eggs."""
    x, y, z = at
    rx, ry, rz = radii
    verts = [(x, y, z - rz)] + [(x + rx * math.cos(k * math.tau / 5), y + ry * math.sin(k * math.tau / 5), z) for k in range(5)] + [(x, y, z + rz)]
    faces = [(0, 1 + (k + 1) % 5, 1 + k) for k in range(5)] + [(6, 1 + k, 1 + (k + 1) % 5) for k in range(5)]
    return mesh(name, verts, faces, mat)


def jar(at, hang=None):
    """A firefly jar; with a hang point it dangles from a cord."""
    x, y, z = at
    lathe("Jar glass", at, [(0.0, 0.0), (0.07, 0.0), (0.085, 0.02), (0.085, 0.16), (0.06, 0.19), (0.06, 0.21)], jar_mat, 10)
    lathe("Jar lid", (x, y, z + 0.205), [(0.066, 0.0), (0.066, 0.03), (0.0, 0.03)], iron_mat, 10)
    for k in range(5):
        a = rng.uniform(0, math.tau)
        bead("Firefly", (x + 0.088 * math.cos(a), y + 0.088 * math.sin(a), z + rng.uniform(0.03, 0.15)), (0.014, 0.014, 0.014), firefly_mat)
    if hang:
        line("Jar cord", [(x, y, z + 0.23), hang], 0.006, rope_mat)
    glow("Jar light", (x, y, z + 0.1), 13, (1.0, 0.76, 0.30), 0.09)


def cushion(at, radii, turn, mats):
    """A patchwork cushion: a squashed ball whose panels are sewn from different cloths."""
    lon, lat = 12, 6
    groups = [Soup() for _ in mats]
    def point(i, j):
        a, b = i * math.tau / lon, -math.pi / 2 + j * math.pi / lat
        p = Vector((radii[0] * math.cos(b) * math.cos(a), radii[1] * math.cos(b) * math.sin(a), radii[2] * math.sin(b)))
        p.rotate(turn)
        return p + Vector(at)
    for i in range(lon):
        for j in range(lat):
            patch = (i * 4 // lon + (j * 2 // lat) * 3) % len(mats)
            groups[patch].add([point(i, j), point(i + 1, j), point(i + 1, j + 1), point(i, j + 1)], [(0, 1, 2, 3)])
    for group, mat in zip(groups, mats):
        obj = group.build("Patchwork cushion", mat, closed=False)
        if obj:
            rounded(obj)


# --- The roof: side slopes to a wandering ridge, hipped behind the sitter -------------------------
EAVE_X, HIP_Y, HIP_RISE = 4.62, -2.44, 1.2


def ridge_x(y):
    return 0.10 + 0.22 * math.sin(0.7 * y + 0.4)


def ridge_z(y):
    return 5.16 - 0.07 * math.sin(0.9 * y + 1.0)


def eave_z(side, y):
    return 2.62 + 0.09 * math.sin(1.3 * y + side * 1.1)


def roof_point(side, t, y):
    ex, rx = side * EAVE_X, ridge_x(y)
    x = ex + (rx - ex) * t
    z = eave_z(side, y) + (ridge_z(y) - eave_z(side, y)) * t - 0.13 * math.sin(math.pi * t) + 0.02 * noise.noise(Vector((x * 0.9, y * 0.9, 0)))
    return Vector((x, y, z))


def roof_z(x, y):
    side = 1 if x >= ridge_x(y) else -1
    return roof_point(side, (side * EAVE_X - x) / (side * EAVE_X - ridge_x(y)), y).z


def hip_z(y):
    return 2.62 + (y - HIP_Y) * HIP_RISE


collection("Fabric | tree house roof")
COURSES = 15
slope = [Soup() for _ in shingle_mats]
for side in (-1, 1):
    for k in range(COURSES):
        y = -2.55
        while y < 5.06:
            wide = rng.uniform(0.20, 0.36)
            t0, t1 = k / COURSES - 0.3 / COURSES + rng.uniform(-0.012, 0.012), (k + 1) / COURSES
            drop = Vector((0, 0, -0.05))
            rng.choice(slope).add([roof_point(side, t0, y) + drop, roof_point(side, t0, y + wide) + drop,
                                   roof_point(side, t1, y + wide), roof_point(side, t1, y)], [(0, 1, 2, 3)])
            y += wide - 0.008
for soup, mat in zip(slope, shingle_mats):
    face_axis(soup.build("Roof shingle", mat, closed=False), 1.2)
hip = [Soup() for _ in hip_mats]
for k in range(10):
    y0, y1 = HIP_Y + k * 0.24 - 0.07, HIP_Y + (k + 1) * 0.24
    x = -4.7
    while x < 4.7:
        wide = rng.uniform(0.20, 0.36)
        if hip_z(y0) < roof_z(max(-4.5, min(4.5, x + wide / 2)), y1) + 0.35:
            lift = rng.uniform(-0.012, 0.012)
            rng.choice(hip).add([(x, y0 + lift, hip_z(y0) - 0.05), (x + wide, y0 + lift, hip_z(y0) - 0.05),
                                 (x + wide, y1, hip_z(y1)), (x, y1, hip_z(y1))], [(0, 1, 2, 3)])
        x += wide - 0.008
for soup, mat in zip(hip, hip_mats):
    face(soup.build("Hip shingle", mat, closed=False), lambda c: (0, 1.0, 1.0))
# Night-dark boarding outside the shingles, so no chink shows the sky.
stations = [-2.6 + i * 0.7 for i in range(12)]
for side in (-1, 1):
    verts = [tuple(roof_point(side, t / 6 * 1.02 - 0.02, y) + Vector((0, 0, 0.05))) for y in stations for t in range(7)]
    faces = [(r * 7 + i, r * 7 + i + 1, (r + 1) * 7 + i + 1, (r + 1) * 7 + i) for r in range(11) for i in range(6)]
    face_axis(mesh("Roof boarding", verts, faces, roof_dark_mat), 1.2)
sheet("Hip boarding", (-4.8, HIP_Y - 0.12, hip_z(HIP_Y - 0.12) + 0.04), (9.6, 0, 0), (0, 2.6, 2.6 * HIP_RISE), roof_dark_mat, 0.8, (0, 1.0, 1.0))

# --- The living tree: trunk, ridge bough, rear bough, rafters -------------------------------------
collection("Fabric | tree house boughs")
limb("Trunk", [(3.85, -1.68, -0.4, 0.92), (3.80, -1.65, 0.12, 0.80), (3.72, -1.60, 0.9, 0.70), (3.78, -1.62, 1.8, 0.66),
               (3.70, -1.55, 2.8, 0.62), (3.75, -1.60, 3.9, 0.60)], bark_mat, 18, 4, 0.10, 0.06)
bough = [(3.75, -1.6, 2.3, 0.42), (3.0, -1.45, 3.0, 0.36), (2.0, -1.32, 3.55, 0.31), (1.1, -1.15, 3.85, 0.29),
         (0.5, -0.6, 4.3, 0.28), (0.25, 0.4, 4.68, 0.27)]
bough += [(ridge_x(y), y, ridge_z(y) - 0.31, r) for y, r in ((1.6, 0.26), (2.8, 0.25), (4.0, 0.24), (5.1, 0.23))]
limb("Ridge bough", bough, bark_mat, 12, 4, 0.09, 0.08)
limb("Rear bough", [(3.7, -1.7, 1.9, 0.30), (2.6, -2.02, 2.35, 0.21), (0.8, -2.10, 2.60, 0.17), (-1.2, -2.08, 2.55, 0.15),
                    (-3.0, -2.0, 2.70, 0.13), (-4.5, -1.7, 2.85, 0.11)], bark_mat, 10, 4, 0.09, 0.08)
for at in ((1.5, -2.0, 2.78), (-0.6, -2.0, 2.74), (-2.4, -1.95, 2.84), (2.4, -1.25, 3.2), (-3.7, -1.85, 2.95)):
    limb("Twig", [(at[0], at[1] - 0.05, at[2] - 0.18, 0.025), (at[0] + 0.04, at[1] + 0.06, at[2] - 0.02, 0.012)], branch_mat, 5, 1)
    leaf_spray("Bough leaves", at, 0.20, leaf_mat, 9)
RAFTERS = [-1.55, -0.35, 0.85, 2.05, 3.25, 4.45]
for y in RAFTERS:
    for side in (-1, 1):
        crook = rng.uniform(-0.12, 0.12)
        path = [(*(roof_point(side, t, y + crook * math.sin(math.pi * t)) - Vector((0, 0, 0.12))), 0.075 - 0.025 * t) for t in (-0.02, 0.3, 0.62, 0.95)]
        limb("Rafter branch", path, branch_mat, 7, 3)
        limb("Wall post", [(side * 4.37, y + 0.02, -0.05, 0.085), (side * 4.35, y + crook * 0.4, 1.3, 0.075),
                           (side * 4.38, y, eave_z(side, y) + 0.05, 0.07)], branch_mat, 7, 3)
for side in (-1, 1):
    limb("Hip rafter", [(side * 4.4, -2.25, 2.55, 0.08), (side * 2.6, -1.35, 3.55, 0.07), (side * 0.9, -0.55, 4.55, 0.06)], branch_mat, 7, 3)
    limb("Corner post", [(side * 4.36, 4.72, -0.05, 0.10), (side * 4.33, 4.70, 1.4, 0.09), (side * 4.37, 4.72, 2.75, 0.08)], branch_mat, 7, 3)
limb("Corner post", [(-4.36, -2.22, -0.05, 0.10), (-4.32, -2.20, 1.4, 0.09), (-4.36, -2.22, 2.7, 0.08)], branch_mat, 7, 3)

# --- Floor: uneven boards along the room, a woven mat, the ladder hatch ----------------------------
collection("Fabric | tree house floor")
block("Subfloor", (0, (REAR + FRONT) / 2, -0.08), (9.4, FRONT - REAR + 0.6, 0.10), subfloor_mat)
boards = [Soup() for _ in floor_mats]
x = -4.56
while x < 4.56:
    wide = rng.uniform(0.17, 0.33)
    y = REAR - 0.12 - rng.uniform(0, 1.5)
    while y < FRONT + 0.1:
        length = rng.uniform(2.2, 4.2)
        level = -rng.uniform(0.0, 0.012)
        y0, y1 = max(y, REAR - 0.12), min(y + length, FRONT + 0.12)
        rows = max(1, round((y1 - y0) / 0.55))
        verts = []
        for j in range(rows + 1):
            yy = y0 + (y1 - y0) * j / rows
            for e in (0, 1):
                xx = x + e * wide
                verts.append((xx + 0.004 * noise.noise(Vector((xx * 7, yy, 0))), yy, level + 0.003 * noise.noise(Vector((xx, yy * 1.4, 3)))))
        if y1 > y0 + 0.05:
            rng.choice(boards).add(verts, [(j * 2, j * 2 + 1, j * 2 + 3, j * 2 + 2) for j in range(rows)])
        y += length + 0.006
    x += wide + rng.uniform(0.004, 0.012)
for soup, mat in zip(boards, floor_mats):
    face(soup.build("Floor board", mat, closed=False), lambda c: (c.x, c.y, 3))
# The mat: rush coiled outward from the middle, each turn its own shade of straw.
MAT = (0.0, 0.85)
coil = [Soup(), Soup()]
TURNS, SPOKES = 9, 36
def mat_point(k, i):
    a = i * math.tau / SPOKES
    f = k / TURNS * (1 + 0.035 * math.sin(3 * a + 1) + 0.02 * math.sin(5 * a))
    return (MAT[0] + 1.50 * f * math.cos(a), MAT[1] + 1.08 * f * math.sin(a), 0.012 + 0.006 * (k % 2))
for k in range(TURNS):
    for i in range(SPOKES):
        quad = [mat_point(k, i), mat_point(k + 1, i), mat_point(k + 1, i + 1), mat_point(k, i + 1)]
        coil[k % 2].add(quad, [(0, 1, 2, 3)] if k else [(1, 2, 3)])
for soup, mat in zip(coil, (mat_mat, braid_mat)):
    face(soup.build("Grass mat", mat, closed=False), lambda c: (c.x, c.y, 3))
line("Mat braid", [mat_point(TURNS, i)[:2] + (0.013,) for i in range(SPOKES)], 0.012, braid_mat, loop=True)
# Port side: the hatch down to the forest floor with its lid thrown back and a rope ladder.
HATCH = (-3.86, -0.28)
sheet("Hatch depth", (HATCH[0] - 0.38, HATCH[1] - 0.38, 0.012), (0.76, 0, 0), (0, 0.76, 0), depth_mat, 0.4, (HATCH[0], HATCH[1], 3))
for a, b in (((-0.42, -0.4), (0.42, -0.4)), ((0.4, -0.42), (0.4, 0.42)), ((0.42, 0.4), (-0.42, 0.4)), ((-0.4, 0.42), (-0.4, -0.42))):
    limb("Hatch rim", [(HATCH[0] + a[0], HATCH[1] + a[1], 0.04, 0.05), (HATCH[0] + b[0], HATCH[1] + b[1], 0.045, 0.045)], branch_mat, 6, 1)
lid = [Soup() for _ in plank_mats]
for k in range(4):
    board(rng.choice(lid), (-4.33, -0.66 + k * 0.2, 0.05), Y, X, Vector((-0.06, 0, 1)).normalized(), 0.19, 0.80, 0.03)
build_all(lid, plank_mats, "Hatch lid")
limb("Ladder peg", [(-4.42, -0.28, 1.12, 0.045), (-4.14, -0.28, 1.18, 0.035)], branch_mat, 6, 1)
for dy in (-0.2, 0.2):
    line("Ladder rope", [(-4.18, HATCH[1] + dy * 0.3, 1.18), (-4.02, HATCH[1] + dy, 0.75), (-3.92, HATCH[1] + dy, 0.35), (-3.86, HATCH[1] + dy, 0.0)], 0.014, rope_mat)
for x, z in ((-4.02, 0.75), (-3.92, 0.35)):
    limb("Ladder rung", [(x, HATCH[1] - 0.27, z, 0.022), (x, HATCH[1] + 0.27, z, 0.02)], branch_mat, 5, 1)

# --- Walls: leaf-dark behind, planks in front ----------------------------------------------------
collection("Fabric | tree house walls")
centre = []
for i in range(240):
    t = i * math.tau / 240
    c, s = math.cos(t), math.sin(t)
    n, b = (2.3, 2.16) if s >= 0 else (7.0, 2.08)
    lopsided = 0.035 * max(s, 0) * math.sin(t + 0.9) + 0.012 * math.sin(3 * t + 0.7) + 0.010 * math.sin(7 * t + 2.1)
    r = (abs(c / 2.52) ** n + abs(s / b) ** n) ** (-1 / n) * (1 + lopsided)
    centre.append((r * c, 2.25 + r * s))
assert all(-2.66 < x < 2.66 and 0.095 < z < 4.555 for x, z in centre), "centre opening leaves its pane"
for i in range(240):
    (x0, z0), (x1, z1) = centre[i], centre[(i + 1) % 240]
    for fx, fz in ((2.25, 0.475), (-2.25, 0.475), (2.25, 3.025), (-2.25, 3.025)):
        assert (x1 - x0) * (fz - z0) - (z1 - z0) * (fx - x0) > 0, "centre opening cuts into the film"
rounds = {side: blob((side * 3.5, 1.95), 0.50, ((2, 0.07, 1.0 + side), (5, 0.04, 0.3))) for side in (-1, 1)}
gable = [(-4.75, -0.3), (4.75, -0.3), (4.75, 2.9)] + [(x, roof_z(x, 4.9) + 0.3) for x in (4.6, 3.0, 1.5, 0.3, -1.2, -3.0, -4.6)] + [(-4.75, 2.9)]
front = slab("Front leaf wall", FRONT + 0.07, FRONT + 0.175, dusk_mat, 0.6, gable, (-4.8, 4.8), (-0.3, 5.7))
cut(front, prism("Opening cut", centre, FRONT - 0.5, FRONT + 0.7, dusk_mat))
sleeve("Opening reveal", centre, FRONT + 0.01, FRONT + 0.168, plank_mats[1])
frame("Opening frame", centre, FRONT + 0.115, 0.10)
for side in (-1, 1):
    cut(front, prism("Window cut", rounds[side], FRONT - 0.5, FRONT + 0.7, dusk_mat))
    sleeve("Window reveal", rounds[side], FRONT + 0.01, 5.17, plank_mats[1])
    frame("Window frame", rounds[side], FRONT + 0.07, 0.065)
    limb("Window bar", [(side * 3.5 - 0.02, FRONT + 0.05, 1.42, 0.022), (side * 3.5 + 0.05, FRONT + 0.05, 2.0, 0.02), (side * 3.5, FRONT + 0.05, 2.5, 0.018)], branch_mat, 5, 2)
to_u = lambda contour: [(x + 4.5, z) for x, z in contour]
plank_wall((-4.5, FRONT, 0), X, -Y, 9.0, lambda u: roof_z(u - 4.5, FRONT) + 0.12, [to_u(centre), to_u(rounds[-1]), to_u(rounds[1])], (0.09, 0.19), 0.035)
# Side and rear walls: a leaf-dark sheet, lighter sprays of leaves against it, planks before both.
def wall_leaves(at, along):
    """A spray of leaves flat against the leaf-dark sheet behind a wall, seen through its gaps."""
    verts, faces = [], []
    for _ in range(4):
        c = at + along * rng.uniform(-0.3, 0.3) + Z * rng.uniform(-0.22, 0.22)
        size, a = rng.uniform(0.16, 0.30), rng.uniform(0, math.pi)
        p, q = (along * math.cos(a) + Z * math.sin(a)) * size, (Z * math.cos(a) - along * math.sin(a)) * size * 0.4
        start = len(verts)
        verts += [tuple(c + p), tuple(c + q), tuple(c - p), tuple(c - q)]
        faces.append((start, start + 1, start + 2, start + 3))
    face(mesh("Leaf spray", verts, faces, glint_mat), lambda c: (0, 1.2, c.z))


def leaf_gap(start, along, inward, rects):
    """A place where planks have broken away: through it a patch of dusk sky, amber low and teal
    above, half hidden by leaves in three greens. rects are (u0, u1, z0, z1) along the wall;
    returns them as contours for plank_wall to stop at."""
    start, along, inward = Vector(start), Vector(along), Vector(inward)
    contours = []
    for u0, u1, z0, z1 in rects:
        steps = max(2, round((u1 - u0) / 0.04))
        contours.append([(u0 + (u1 - u0) * i / steps, z) for i in range(steps + 1) for z in (z0, z1)])
        back = start - inward * 0.082
        mid = z0 + (z1 - z0) * 0.45
        for mat, low, high in ((sky_mats[0], z0 - 0.1, mid), (sky_mats[1], mid, z1 + 0.1)):
            corners = [back + along * (u0 - 0.1) + Z * low, back + along * (u1 + 0.1) + Z * low, back + along * (u1 + 0.1) + Z * high, back + along * (u0 - 0.1) + Z * high]
            face(mesh("Dusk glimpse", [tuple(c) for c in corners], [(0, 1, 2, 3)], mat), lambda c: (0, 1.2, c.z))
        leaves = [Soup() for _ in gap_leaf_mats]
        for k in range(round((u1 - u0) * (z1 - z0) * 70) + 6):
            depth = rng.uniform(0.045, 0.072)
            c = start - inward * depth + along * rng.uniform(u0 - 0.06, u1 + 0.06) + Z * rng.uniform(z0 - 0.05, z1 + 0.05)
            size, a = rng.uniform(0.07, 0.15), rng.uniform(0, math.pi)
            tip, side = (along * math.cos(a) + Z * math.sin(a)) * size, (Z * math.cos(a) - along * math.sin(a)) * size * 0.42
            # The nearer a leaf hangs to the planks, the more of the room's light it catches.
            tone = 0 if depth < 0.053 else 1 if depth < 0.063 else 2
            leaves[tone].add([c + tip, c + side, c - tip, c - side], [(0, 1, 2, 3)])
        for soup, mat in zip(leaves, gap_leaf_mats):
            obj = soup.build("Gap leaves", mat, closed=False)
            if obj:
                face(obj, lambda c: (0, 1.2, c.z))
    return contours


GAPS = {-1: [(2.45, 2.63, 1.00, 2.50), (2.63, 2.82, 1.30, 2.25), (6.02, 6.25, 1.50, 2.75)],
        1: [(2.05, 2.25, 0.90, 2.40), (2.25, 2.42, 1.25, 2.05), (3.58, 3.80, 1.55, 2.60)]}
DOOR = (-2.85, 1.02, 0.92)
door_round = blob(DOOR[:2], DOOR[2] + 0.02, ((3, 0.012, 0.5),))
for side in (-1, 1):
    sheet("Leaf wall", (side * 4.5, REAR - 0.1, -0.1), (0, FRONT - REAR + 0.3, 0), (0, 0, 3.3), dusk_mat, 1.2, (0, 1, 1.5))
    for k in range(22):
        at = Vector((side * 4.47, rng.uniform(REAR, FRONT), rng.uniform(2.2, 3.1) if k % 3 else rng.uniform(0.3, 2.2)))
        wall_leaves(at, Y)
    broken = leaf_gap((side * 4.41, REAR, 0), Y, (-side, 0, 0), GAPS[side])
    plank_wall((side * 4.41, REAR, 0), Y, (-side, 0, 0), FRONT - REAR, lambda u: rng.uniform(2.38, 2.95), broken, margin=0.01)
sheet("Leaf wall", (-4.6, REAR - 0.07, -0.1), (9.2, 0, 0), (0, 0, 3.4), dusk_mat, 1.2, (0, 1, 1.5))
for k in range(22):
    wall_leaves(Vector((rng.uniform(-4.3, 3.0), REAR - 0.05, rng.uniform(2.2, 3.2) if k % 3 else rng.uniform(0.3, 2.2))), X)
plank_wall((-4.5, REAR, 0), X, Y, 9.0, lambda u: rng.uniform(2.38, 2.95), [to_u(door_round)])
# The round door behind the sitter's left shoulder.
door = [Soup() for _ in plank_mats]
x = DOOR[0] - DOOR[2]
while x < DOOR[0] + DOOR[2] - 0.03:
    wide = min(rng.uniform(0.16, 0.26), DOOR[0] + DOOR[2] - x)
    reach = max(math.sqrt(max(DOOR[2] ** 2 - (x - DOOR[0]) ** 2, 0)), math.sqrt(max(DOOR[2] ** 2 - (x + wide - DOOR[0]) ** 2, 0)))
    if reach > 0.08:
        board(rng.choice(door), (x, REAR - 0.02, DOOR[1] - reach), X, Y, Z, wide - 0.008, reach * 2, 0.03, bow=0.004)
    x += wide
build_all(door, plank_mats, "Round door")
frame("Door frame", door_round, REAR + 0.02, 0.075)
for z, lean in ((DOOR[1] + 0.42, 0.05), (DOOR[1] - 0.40, -0.04)):
    half = math.sqrt(DOOR[2] ** 2 - (z - DOOR[1]) ** 2) - 0.06
    limb("Door ledge", [(DOOR[0] - half, REAR + 0.02, z - lean, 0.04), (DOOR[0], REAR + 0.03, z, 0.045), (DOOR[0] + half, REAR + 0.02, z + lean, 0.04)], branch_mat, 6, 2)
ring("Door ring", (DOOR[0] + 0.55, REAR + 0.06, DOOR[1]), 0.07, 0.012, iron_mat)

# --- The railing across the opening: branch posts, a crooked top rail, slack rope ------------------
collection("Fabric | tree house railing")
RAIL_Y = FRONT + 0.09
posts = [-2.42, -1.25, -0.05, 1.18, 2.42]
for x in posts:
    limb("Rail post", [(x + 0.02, RAIL_Y, 0.05, 0.05), (x - 0.02, RAIL_Y, 0.55, 0.045), (x + 0.01, RAIL_Y, 1.02, 0.04)], branch_mat, 6, 2)
limb("Top rail", [(-2.55, RAIL_Y, 0.93, 0.045), (-1.25, RAIL_Y, 0.99, 0.05), (-0.05, RAIL_Y, 0.94, 0.045), (1.18, RAIL_Y, 1.0, 0.05), (2.55, RAIL_Y, 0.95, 0.045)], branch_mat, 7, 4)
for a, b in zip(posts, posts[1:]):
    for z, sag in ((0.68, 0.10), (0.38, 0.08)):
        line("Rail rope", [(a + (b - a) * i / 8, RAIL_Y, z - sag * math.sin(math.pi * i / 8)) for i in range(9)], 0.016, rope_mat)
for x in posts:
    for z in (0.69, 0.39, 0.95):
        line("Rope lashing", [(x + 0.055 * math.cos(a), RAIL_Y + 0.055 * math.sin(a), z + 0.012 * math.sin(2 * a)) for a in [i * math.tau / 8 for i in range(8)]], 0.014, rope_mat, loop=True)

# --- Lamps: firefly jars and a string of lights along the eaves ------------------------------------
collection("Fabric | tree house lamps")
jar((0.35, 1.05, 3.62), (0.33, 1.05, 4.45))
jar((-0.05, 3.2, 3.74), (-0.02, 3.2, 4.6))
jar((-1.9, -1.98, 1.92), (-1.9, -2.06, 2.42))
jar((1.85, -1.95, 2.02), (1.85, -2.05, 2.36))
jar((-3.9, 1.95, 2.30), (-3.9, 2.05, 2.86))
jar((-3.85, 3.6, 2.42), (-3.85, 3.25, 3.0))
jar((3.85, 2.1, 2.40), (3.85, 2.05, 3.0))
strings = []
for side in (-1, 1):
    stops = [REAR + 0.12] + RAFTERS + [FRONT - 0.1]
    for a, b in zip(stops, stops[1:]):
        strings.append([(side * 4.22, a + (b - a) * i / 6, eave_z(side, a) + 0.02 - 0.16 * math.sin(math.pi * i / 6)) for i in range(7)])
strings.append([(-4.2 + 8.4 * i / 20, REAR + 0.14, 2.52 - 0.10 * abs(math.sin(math.pi * i / 5))) for i in range(21) if -4.2 + 8.4 * i / 20 < 3.0])
for n, path in enumerate(strings):
    line("Light string", path, 0.006, iron_mat)
    for k, p in enumerate(path[1:-1]):
        bead("String bulb", (p[0], p[1], p[2] - 0.035), (0.026, 0.026, 0.034), bulb_mat)
        if k % 2 == 0:
            glow("String light", (p[0] * 0.97, p[1] + 0.03, p[2] - 0.05), 3.2, (1.0, 0.68, 0.32), 0.04)

# --- Port side: shelves of finds and the telescope --------------------------------------------------
collection("West wall | tree house shelves")
shelf = [Soup() for _ in plank_mats]
for z, y0, length in ((1.22, 0.95, 2.5), (1.86, 1.25, 2.0)):
    board(shelf[0], (-4.40, y0, z), X, Z, Y, 0.34, length, 0.04, bow=0.0, slant=0.08)
    for y in (y0 + 0.25, y0 + length - 0.3):
        limb("Shelf bracket", [(-4.38, y, z - 0.42, 0.03), (-4.30, y, z - 0.22, 0.028), (-4.10, y, z - 0.045, 0.026)], branch_mat, 6, 2)
build_all(shelf, plank_mats, "Shelf board")


def nest(at, eggs=3):
    lathe("Bird nest", at, [(0.0, 0.015), (0.09, 0.0), (0.15, 0.04), (0.17, 0.09), (0.14, 0.10), (0.10, 0.055), (0.0, 0.045)], nest_mat, 11)
    for k in range(eggs):
        a = k * math.tau / max(eggs, 1) + 0.4
        bead("Egg", (at[0] + 0.04 * math.cos(a), at[1] + 0.04 * math.sin(a), at[2] + 0.075), (0.028, 0.028, 0.036), egg_mat)


def acorn(at, size=1.0):
    lathe("Acorn cup", at, [(0.0, 0.0), (0.03 * size, 0.0), (0.05 * size, 0.03 * size), (0.055 * size, 0.06 * size), (0.04 * size, 0.055 * size), (0.0, 0.02 * size)], acorn_mat, 8)


nest((-4.20, 1.25, 1.22))
nest((-4.22, 2.9, 1.86), 2)
nest((-4.18, 1.55, 1.86), 0)
for k in range(5):
    acorn((-4.22 + 0.05 * (k % 2), 1.68 + k * 0.13, 1.22), 1.0 + 0.3 * (k % 3))
jar((-4.20, 2.55, 1.22))
jar((-4.22, 2.15, 1.86))
oval("Pine cone", (-4.2, 3.12, 1.275), (0.05, 0.05, 0.075), nest_mat)
oval("Pine cone", (-4.26, 3.26, 1.26), (0.045, 0.07, 0.045), nest_mat)
lathe("Fern pot", (-4.2, 2.92, 1.22), [(0.0, 0.0), (0.07, 0.0), (0.095, 0.14), (0.085, 0.14), (0.0, 0.12)], stone_mat, 10)
leaf_spray("Fern", (-4.2, 2.92, 1.48), 0.16, leaf_mat, 10)
# The telescope on its branch tripod, trained on the port window.
APEX = Vector((-3.72, 3.95, 1.22))
for foot in ((-3.3, 3.7), (-4.1, 3.62), (-3.75, 4.42)):
    limb("Tripod leg", [(*APEX, 0.03), (foot[0], foot[1], 0.0, 0.035)], branch_mat, 6, 1)
aim = Vector((0.12, 0.86, 0.36)).normalized()
scope = lathe("Telescope", APEX - aim * 0.42 + Z * 0.06, [(0.0, 0.0), (0.032, 0.0), (0.032, 0.34), (0.042, 0.34), (0.042, 0.70), (0.055, 0.70), (0.055, 0.92), (0.0, 0.92)], brass_mat, 12)
scope.rotation_euler = aim.to_track_quat("Z", "Y").to_euler()
# Firewood and a basket under the port window.
for k, (y, z, r) in enumerate(((4.30, 0.10, 0.10), (4.52, 0.09, 0.09), (4.41, 0.27, 0.10))):
    limb("Firewood", [(-3.15, y, z, r), (-2.62 + 0.04 * k, y + 0.02, z, r * 0.95)], bark_mat, 7, 1)

# --- Starboard: the plank shelf-bench under the planter and the jug ----------------------------------
collection("East wall | herbalist shelf")
adopt_planter()
top = [Soup() for _ in plank_mats]
board(top[0], (4.42, 1.62, BENCH), -X, Z, Y, 0.37, 2.95, 0.055, bow=0.0, slant=0.10, wobble=0.012)
board(top[1], (4.04, 1.74, BENCH), -X, Z, Y, 0.34, 2.78, 0.055, bow=0.0, slant=-0.08, wobble=0.012)
board(top[2], (4.40, 1.72, 0.46), -X, Z, Y, 0.60, 2.75, 0.04, bow=0.0, slant=0.06, wobble=0.012)
build_all(top, plank_mats, "Bench plank")
for y in (1.82, 3.05, 4.36):
    for x, lean in ((4.30, 0.0), (3.80, 0.04)):
        limb("Bench leg", [(x + lean, y, -0.02, 0.055), (x - lean, y + 0.03, 0.55, 0.05), (x, y, BENCH - 0.05, 0.05)], branch_mat, 7, 2)
lathe("Bench basket", (4.08, 2.25, 0.46), [(0.0, 0.0), (0.16, 0.0), (0.21, 0.20), (0.19, 0.20), (0.15, 0.03), (0.0, 0.03)], basket_mat, 12)
lathe("Bench basket", (4.05, 3.9, 0.46), [(0.0, 0.0), (0.19, 0.0), (0.24, 0.26), (0.22, 0.26), (0.17, 0.03), (0.0, 0.03)], basket_mat, 12)
for k in range(6):
    acorn((4.0 + 0.07 * (k % 3), 2.2 + 0.06 * (k // 3), 0.50), 1.4)
lathe("Clay pot", (4.12, 3.2, 0.46), [(0.0, 0.0), (0.09, 0.0), (0.13, 0.18), (0.11, 0.18), (0.0, 0.16)], stone_mat, 10)
jar((4.18, 2.05, BENCH))
nest((4.12, 2.45, BENCH), 1)
acorn((3.90, 2.2, BENCH), 1.5)
acorn((3.96, 2.33, BENCH), 1.2)

# --- Where the hearth stood: a pot-belly stove with a kettle -----------------------------------------
collection("Kettle")
STOVE = (3.96, 0.94)
lathe("Stove slab", (*STOVE, 0), [(0.0, 0.0), (0.46, 0.0), (0.50, 0.025), (0.45, 0.05), (0.0, 0.05)], stone_mat, 9).rotation_euler = (0, 0, 0.3)
lathe("Stove", (*STOVE, 0), [(0.0, 0.14), (0.20, 0.14), (0.28, 0.24), (0.31, 0.40), (0.28, 0.58), (0.20, 0.68), (0.23, 0.70), (0.23, 0.73), (0.0, 0.73)], iron_mat, 16)
for a in (0.5, 2.6, 4.7):
    limb("Stove leg", [(STOVE[0] + 0.19 * math.cos(a), STOVE[1] + 0.19 * math.sin(a), 0.22, 0.03), (STOVE[0] + 0.27 * math.cos(a), STOVE[1] + 0.27 * math.sin(a), 0.05, 0.022)], iron_mat, 6, 1, 0)
toward = Vector((-0.94, -0.34, 0)).normalized()
oval("Stove ember", (STOVE[0] + toward.x * 0.285, STOVE[1] + toward.y * 0.285, 0.40), (0.05, 0.12, 0.10), ember_mat).rotation_euler = (0, 0, math.atan2(toward.y, toward.x))
ring("Stove door", (STOVE[0] + toward.x * 0.30, STOVE[1] + toward.y * 0.30, 0.40), 0.12, 0.018, iron_mat, (0, math.pi / 2, math.atan2(toward.y, toward.x)))
limb("Stove flue", [(4.20, 1.0, 0.55, 0.065), (4.30, 1.02, 0.95, 0.065), (4.28, 1.0, 1.7, 0.062), (4.34, 1.05, 2.3, 0.06), (4.6, 1.1, 2.55, 0.06)], iron_mat, 9, 3, 0.02, 0)
# The kettle stands side-on to the sitter: a squat enamel body, a lid with a knob, a swan-neck
# spout to port and a tall bail handle over the top.
KETTLE = Vector((STOVE[0], STOVE[1], 0.735))
pour = Vector((-0.57, 0.82, 0))
lathe("Kettle", KETTLE, [(0.0, 0.0), (0.13, 0.0), (0.175, 0.03), (0.185, 0.09), (0.165, 0.15), (0.11, 0.185), (0.085, 0.19), (0.0, 0.19)], kettle_mat, 14)
lathe("Kettle lid", KETTLE + Z * 0.19, [(0.0, 0.0), (0.09, 0.0), (0.085, 0.015), (0.04, 0.035), (0.012, 0.04), (0.012, 0.055), (0.028, 0.06), (0.028, 0.08), (0.0, 0.085)], iron_mat, 12)
limb("Kettle spout", [(*(KETTLE + pour * 0.15 + Z * 0.05), 0.04), (*(KETTLE + pour * 0.25 + Z * 0.07), 0.032), (*(KETTLE + pour * 0.30 + Z * 0.15), 0.026),
                      (*(KETTLE + pour * 0.33 + Z * 0.23), 0.022), (*(KETTLE + pour * 0.39 + Z * 0.26), 0.018)], kettle_mat, 7, 3, 0)
limb("Kettle handle", [(*(KETTLE + pour * (0.15 * math.cos(a)) + Z * (0.17 + 0.20 * math.sin(a))), 0.016) for a in [i * math.pi / 6 for i in range(7)]], iron_mat, 6, 2, 0)
for k, (x, y, z, r) in enumerate(((4.12, 0.18, 0.09, 0.09), (4.14, 0.38, 0.08, 0.08), (4.13, 0.28, 0.24, 0.085), (4.10, -0.05, 0.08, 0.08))):
    limb("Stove log", [(x - 0.28, y + 0.03 * k, z, r), (x + 0.26, y, z, r * 0.92)], bark_mat, 7, 1)

# --- The seat: a split-log bench with sheepskins and patchwork cushions ------------------------------
collection("South wall | log bench")
# It stops short of the crystal ball's stands by the sitter's right hand.
section = [(-1.42, 0.405), (-1.54, 0.33), (-1.66, 0.25), (-1.82, 0.215), (-1.98, 0.24), (-2.12, 0.31), (-2.22, 0.405)]
xs = [-1.28 + 2.56 * i / 8 for i in range(9)]
verts = []
for x in xs:
    for k, (y, z) in enumerate(section):
        flat = k in (0, len(section) - 1)
        verts.append((x, y + 0.02 * noise.noise(Vector((x * 1.3, k, 0))), z + (0 if flat else 0.02 * noise.noise(Vector((x * 1.5, k * 2.0, 7))))))
count = len(section)
faces = [(r * count + k, r * count + (k + 1) % count, (r + 1) * count + (k + 1) % count, (r + 1) * count + k) for r in range(8) for k in range(count)]
faces += [tuple(range(count)), tuple(range(8 * count, 9 * count))]
outward(mesh("Split log seat", verts, faces, plank_mats[0]))
for x in (-0.88, 0.88):
    lathe("Log round", (x, -1.80, 0), [(0.0, 0.0), (0.25, 0.0), (0.24, 0.12), (0.25, 0.25), (0.0, 0.25)], bark_mat, 12)
for side in (-1, 1):
    limb("Back post", [(side * 1.26, -2.14, -0.02, 0.075), (side * 1.30, -2.18, 0.7, 0.065), (side * 1.27, -2.23, 1.32, 0.055)], branch_mat, 7, 2)
    limb("Arm post", [(side * 1.22, -1.48, -0.02, 0.06), (side * 1.21, -1.47, 0.66, 0.05)], branch_mat, 7, 1)
    limb("Arm", [(side * 1.28, -2.2, 0.70, 0.045), (side * 1.21, -1.8, 0.66, 0.05), (side * 1.22, -1.43, 0.68, 0.045)], branch_mat, 7, 2)
for z, r, bend in ((0.66, 0.065, 0.02), (0.90, 0.06, -0.03), (1.14, 0.065, 0.025)):
    limb("Back rail", [(-1.36, -2.20, z + bend, r * 0.9), (-0.5, -2.19, z - bend, r), (0.5, -2.20, z + bend * 0.5, r), (1.36, -2.20, z - bend, r * 0.9)], branch_mat, 7, 3)
# Sheepskins: one from the front edge over the seat and up the back, a darker one beside it.
def pelt(name, path, centre, half, thick, mat, hem_mat, seed, across=18, steps=24):
    """A fleece laid along a (y, z) path over the seat and the back: a thick pad that swells from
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
            side = 2 * i / across - 1
            x = centre + reach * side * (1 + 0.05 * noise.noise(Vector((i * 1.1, j * 0.9, seed))))
            swell = math.sqrt(max(0.0, 1 - side ** 4)) * math.sqrt(max(0.0, 1 - (2 * f - 1) ** 6))
            h = swell * (thick + 0.018 * noise.noise(Vector((x * 13, j * 1.9, seed))) + 0.010 * noise.noise(Vector((x * 31, j * 4.3, seed))))
            verts.append((x, here.x + out.x * h, here.y + out.y * h))
    body, hem = Soup(), Soup()
    for j in range(steps):
        for i in range(across):
            quad = [verts[j * (across + 1) + i], verts[j * (across + 1) + i + 1], verts[(j + 1) * (across + 1) + i + 1], verts[(j + 1) * (across + 1) + i]]
            (hem if i in (0, across - 1) or j in (0, steps - 1) else body).add(quad, [(0, 1, 2, 3)])
    # The seat's own pieces are drawn from both sides and never turned, so fleece can be smooth.
    rounded(body.build(name, mat, closed=False))
    rounded(hem.build(name + " hem", hem_mat, closed=False))


pelt("Sheepskin", [(-1.37, 0.16), (-1.385, 0.36), (-1.46, 0.415), (-1.64, 0.42), (-1.86, 0.415), (-2.04, 0.43), (-2.115, 0.60),
                   (-2.125, 0.82), (-2.125, 1.04), (-2.14, 1.19), (-2.24, 1.21), (-2.28, 1.08)], 0.05, 0.60, 0.06, fleece_mat, fleece_hem_mat, 3.0)
pelt("Dark pelt", [(-1.38, 0.28), (-1.44, 0.41), (-1.62, 0.415), (-1.86, 0.41), (-2.05, 0.43), (-2.115, 0.62), (-2.125, 0.84), (-2.17, 0.95)],
     -0.84, 0.34, 0.045, pelt_mat, pelt_hem_mat, 9.0, 12, 16)
cushion((-0.98, -1.97, 0.70), (0.24, 0.10, 0.21), Vector((1, 0, 0)).rotation_difference(Vector((1, -0.25, 0.1))), patch_mats)
cushion((0.98, -1.98, 0.64), (0.23, 0.10, 0.20), Vector((1, 0, 0)).rotation_difference(Vector((1, 0.3, -0.1))), patch_mats[::-1])
cushion((0.70, -1.66, 0.52), (0.21, 0.21, 0.075), Vector((1, 0, 0)).rotation_difference(Vector((1, 0.4, 0))), patch_mats[1:] + patch_mats[:1])

# --- Light for the bake -------------------------------------------------------------------------------
window_light("Dusk light", (0, FRONT - 0.2, 2.2), (4.6, 3.6), 150, (1.0, 0.66, 0.34))
for side in (-1, 1):
    glow("Window dusk", (side * 3.5, FRONT - 0.3, 1.95), 22, (0.50, 0.85, 0.62), 0.3)
glow("Stove glow", (STOVE[0] + toward.x * 0.55, STOVE[1] + toward.y * 0.55, 0.42), 26, (1.0, 0.42, 0.14), 0.12)
glow("Hatch dusk", (HATCH[0], HATCH[1], 0.25), 4, (0.35, 0.75, 0.60), 0.2)

finish("tree_house")
