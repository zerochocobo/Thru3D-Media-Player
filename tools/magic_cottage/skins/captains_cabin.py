"""Captain's stern gallery. Fan-shaped rail, cambered deck beams and canted chart desk.
The sunset, coastal shipping and wake are built into the view by concepts/captains_cabin.gd.
"""

import math
import random
import sys
from pathlib import Path

import bpy
from mathutils import Matrix, Vector

sys.path.append(str(Path(__file__).resolve().parents[1]))
from skin_kit import *  # noqa: F401,F403

TAU = math.tau
TO_X = Matrix.Rotation(math.pi / 2, 3, "Y")
TO_Y = Matrix.Rotation(-math.pi / 2, 3, "X")
TO_BACK = Matrix.Rotation(math.pi / 2, 3, "X")
UP = Matrix.Identity(3)
rng = random.Random(5)

REAR, FRONT = -3.54, 5.22
HALF, DECK_HEAD = 5.92, 5.53
SUNSET = (1.0, 0.66, 0.36)
LANTERN = (1.0, 0.56, 0.20)

begin((0.02, 0.012, 0.01))

hull_mat = material("Hull planking", (0.50, 0.34, 0.20))
head_mat = material("Deck head", (0.42, 0.29, 0.17))
frame_mat = material("Ship frame", (0.30, 0.19, 0.10))
deck_mat = material("Deck planking", (0.62, 0.48, 0.30))
cloth_mat = material("Rhumb chart", (0.60, 0.56, 0.44))
stern_mat = material("Stern paint", (0.10, 0.18, 0.34))
gilt_mat = material("Gilt carving", (0.85, 0.62, 0.20))
panel_mat = material("Bulkhead panel", (0.44, 0.28, 0.14))
bolster_mat = material("Bolster cloth", (0.42, 0.30, 0.12))
field_mat = material("Panel field", (0.46, 0.58, 0.52))
oak_mat = material("Cabin oak", (0.44, 0.28, 0.14))
cushion_mat = material("Crimson cushion", (0.50, 0.07, 0.08))
horn_mat = material("Lantern horn", (1.0, 0.62, 0.24), glow=3.0)
brass_mat = material("Cabin brass", (0.74, 0.54, 0.20))
strap_mat = material("Strap iron", (0.06, 0.06, 0.06))
rope_mat = material("Hemp rope", (0.62, 0.50, 0.30))
paper_mat = material("Chart paper", (0.80, 0.72, 0.52))
bottle_mat = material("Bottle glass", (0.05, 0.16, 0.08))
pewter_mat = material("Pewter", (0.50, 0.51, 0.53))
books = [material("Log book %d" % i, c) for i, c in enumerate([(0.34, 0.10, 0.07), (0.10, 0.18, 0.12), (0.30, 0.22, 0.10), (0.12, 0.13, 0.24)])]


class Soup:
    """Small solids of one material gathered into a single mesh."""

    BOX = [(0, 1, 3, 2), (4, 6, 7, 5), (0, 4, 5, 1), (2, 3, 7, 6), (0, 2, 6, 4), (1, 5, 7, 3)]

    def __init__(self, mat):
        self.mat, self.verts, self.faces, self.smooth = mat, [], [], []

    def add(self, verts, faces, smooth=False):
        base = len(self.verts)
        self.verts += [tuple(v) for v in verts]
        self.faces += [tuple(base + i for i in f) for f in faces]
        self.smooth += [smooth] * len(faces)

    def box(self, at, size, turn=None):
        half = [s / 2 for s in size]
        pts = [Vector(((2 * i - 1) * half[0], (2 * j - 1) * half[1], (2 * k - 1) * half[2])) for i in (0, 1) for j in (0, 1) for k in (0, 1)]
        if turn:
            pts = [turn @ p for p in pts]
        mirrored = turn is not None and turn.determinant() < 0
        self.add([p + Vector(at) for p in pts], [tuple(reversed(f)) for f in self.BOX] if mirrored else self.BOX)

    def strut(self, a, b, width, depth, parts=1):
        """A squared timber between two points, cut into lengths so baked light can change along
        it. Width lies across the timber's run, depth along world Y where the run allows."""
        a, b = Vector(a), Vector(b)
        step = (b - a) / parts
        turn = step.to_track_quat("Z", "Y").to_matrix()
        for k in range(parts):
            self.box(a + step * (k + 0.5), (width, depth, step.length), turn)

    def rail(self, a, b, width, height, parts=1):
        """A level bar between two points: width across its run, height up, cut into lengths."""
        a, b = Vector(a), Vector(b)
        step = (b - a) / parts
        turn = Matrix.Rotation(math.atan2(step.y, step.x), 3, "Z")
        for k in range(parts):
            self.box(a + step * (k + 0.5), (step.length, width, height), turn)

    def rod(self, a, b, radius, sides=8, tip=None):
        a, b = Vector(a), Vector(b)
        axis = (b - a).normalized()
        side = axis.orthogonal().normalized()
        other = axis.cross(side)
        ring = lambda c, r: [c + (side * math.cos(i * TAU / sides) + other * math.sin(i * TAU / sides)) * r for i in range(sides)]
        self.add(
            ring(a, radius) + ring(b, radius if tip is None else tip), [(i, (i + 1) % sides, sides + (i + 1) % sides, sides + i) for i in range(sides)], True
        )
        self.add(ring(a, radius), [tuple(reversed(range(sides)))])
        self.add(ring(b, radius if tip is None else tip), [tuple(range(sides))])

    def run(self, points, radius, sides=6):
        for a, b in zip(points, points[1:]):
            self.rod(a, b, radius, sides)

    def spin(self, at, profile, sides=12, turn=UP):
        """Lathe an upward (radius, height) profile about Z, then turn the axis and place it."""
        at = Vector(at)
        verts = [at + turn @ Vector((r * math.cos(i * TAU / sides), r * math.sin(i * TAU / sides), z)) for r, z in profile for i in range(sides)]
        faces = [
            (row * sides + i, row * sides + (i + 1) % sides, (row + 1) * sides + (i + 1) % sides, (row + 1) * sides + i)
            for row in range(len(profile) - 1)
            for i in range(sides)
        ]
        self.add(verts, faces, sides > 4)
        self.add(verts[:sides], [tuple(reversed(range(sides)))])
        self.add(verts[-sides:], [tuple(range(sides))])

    def ball(self, at, radius, sides=10, rings=6):
        self.spin(at, [(max(radius * math.sin(math.pi * k / rings), 0.001), -radius * math.cos(math.pi * k / rings)) for k in range(rings + 1)], sides)

    def hoop(self, at, major, minor, turn=UP, sides=16, around=5):
        at = Vector(at)
        verts = [
            at
            + turn
            @ Vector(
                (
                    (major + minor * math.cos(j * TAU / around)) * math.cos(i * TAU / sides),
                    (major + minor * math.cos(j * TAU / around)) * math.sin(i * TAU / sides),
                    minor * math.sin(j * TAU / around),
                )
            )
            for i in range(sides)
            for j in range(around)
        ]
        faces = [
            (i * around + j, ((i + 1) % sides) * around + j, ((i + 1) % sides) * around + (j + 1) % around, i * around + (j + 1) % around)
            for i in range(sides)
            for j in range(around)
        ]
        self.add(verts, faces, True)

    def stud(self, at, radius, normal):
        """A carved boss or nail head: a low pyramid standing on a surface."""
        at, normal = Vector(at), Vector(normal).normalized()
        side = normal.orthogonal().normalized()
        other = normal.cross(side)
        verts = [at + side * radius, at + other * radius, at - side * radius, at - other * radius, at + normal * radius * 0.8]
        self.add(verts, [(0, 1, 4), (1, 2, 4), (2, 3, 4), (3, 0, 4)])

    def build(self):
        if not self.faces:
            return
        obj = mesh(self.mat.name + " parts", self.verts, self.faces, self.mat)
        for poly, smooth in zip(obj.data.polygons, self.smooth):
            poly.use_smooth = smooth


bank = {}


def soup(mat):
    return bank.setdefault(mat.name, Soup(mat))


def room(name):
    """Close the meshes of the collection in hand and open the next."""
    for gathered in bank.values():
        gathered.build()
    bank.clear()
    if name:
        collection(name)


def facing(gathered, verts, faces, wants):
    """Add faces to a soup, each wound to look along its wanted direction."""
    for corners, want in zip(faces, wants):
        a, b, c = (Vector(verts[i]) for i in corners[:3])
        order = corners if (b - a).cross(c - b).dot(want) > 0 else tuple(reversed(corners))
        gathered.add([verts[i] for i in order], [tuple(range(len(order)))])


def panel(origin, across, rise, out, mat):
    """One field of framed panelling: a recessed border round a raised centre that stands a few
    millimetres clear of it, so the bake shades the border toward the centre."""
    origin, steps = Vector(origin), (0.0, 0.2, 0.8, 1.0)
    grid = [origin + across * u + rise * v for v in steps for u in steps]
    ring = [(j * 4 + i, j * 4 + i + 1, j * 4 + i + 5, j * 4 + i + 4) for j in range(3) for i in range(3) if (i, j) != (1, 1)]
    facing(soup(mat), grid, ring, [out] * 8)
    centre = origin + across * 0.5 + rise * 0.5
    low = [origin + across * u + rise * v + out * 0.004 for u, v in ((0.19, 0.19), (0.81, 0.19), (0.81, 0.81), (0.19, 0.81))]
    high = [p + out * 0.020 + (centre - p) * 0.06 for p in low]
    sides = [(k, (k + 1) % 4, 4 + (k + 1) % 4, 4 + k) for k in range(4)]
    facing(soup(mat), low + high, [(4, 5, 6, 7)] + sides, [out] + [(low[k] + low[(k + 1) % 4]) / 2 - centre for k in range(4)])


def joinery(corner, along, out, stiles, tiers, frame, field, proud=0.04, stile=0.08, rail=0.08):
    """Framed panelling on a wall. `stiles` are distances along the wall from `corner`, `tiers`
    the (low, high) heights of each row of fields. Rails stop just short of the stiles and the
    fields just short of both, leaving dark joints for the baked light to find."""
    corner, along, out, up = Vector(corner), Vector(along), Vector(out), Vector((0, 0, 1))
    turn = Matrix((along, out, up)).transposed()
    wood = soup(frame)
    low, high = tiers[0][0] - rail, tiers[-1][1] + rail
    storeys = max(2, round((high - low) / 0.5))
    for a in stiles:
        for k in range(storeys):
            wood.box(corner + along * a + out * (proud / 2) + up * (low + (high - low) * (k + 0.5) / storeys), (stile, proud, (high - low) / storeys), turn)
    rails = [(low, tiers[0][0])] + [(a[1], b[0]) for a, b in zip(tiers, tiers[1:])] + [(tiers[-1][1], high)]
    for a0, a1 in zip(stiles, stiles[1:]):
        left, right = a0 + stile / 2 + 0.004, a1 - stile / 2 - 0.004
        for z0, z1 in rails:
            wood.box(corner + along * ((left + right) / 2) + out * (proud * 0.42) + up * ((z0 + z1) / 2), (right - left, proud * 0.84, z1 - z0), turn)
        for z0, z1 in tiers:
            panel(corner + along * (left + 0.004) + up * (z0 + 0.004) + out * 0.006, along * (right - left - 0.008), up * (z1 - z0 - 0.008), out, field)


def quilt(origin, across, rise, out, cells, puff, mat, button):
    """A buttoned cushion face: it swells between buttons set on a square grid."""
    origin, nu, nv = Vector(origin), cells[0] * 2, cells[1] * 2
    swell = lambda i, j: puff * math.sqrt(abs(math.sin(math.pi * i / 2) * math.sin(math.pi * j / 2)))
    pts = [origin + across * (i / nu) + rise * (j / nv) + out * swell(i, j) for j in range(nv + 1) for i in range(nu + 1)]
    at = lambda i, j: j * (nu + 1) + i
    faces = []
    for j in range(nv):
        for i in range(nu):
            # Each little square is split through its swollen corner, so the creases stay straight.
            if (i + j) % 2:
                faces += [(at(i, j), at(i + 1, j), at(i, j + 1)), (at(i + 1, j), at(i + 1, j + 1), at(i, j + 1))]
            else:
                faces += [(at(i, j), at(i + 1, j), at(i + 1, j + 1)), (at(i, j), at(i + 1, j + 1), at(i, j + 1))]
    facing(soup(mat), pts, faces, [out] * len(faces))
    for j in range(2, nv, 2):
        for i in range(2, nu, 2):
            soup(button).stud(pts[at(i, j)], 0.016, out)


def lantern(at, drop):
    """A six-sided horn lantern hung by a chain from a deck beam."""
    at = Vector(at)
    metal = soup(brass_mat)
    metal.rod(at + Vector((0, 0, 0.42)), at + Vector((0, 0, 0.42 + drop)), 0.008, 4)
    metal.hoop(at + Vector((0, 0, 0.40)), 0.03, 0.007, TO_Y, 8, 4)
    metal.spin(at, [(0.13, 0.26), (0.15, 0.28), (0.05, 0.36), (0.035, 0.39)], 6)
    metal.spin(at, [(0.06, -0.05), (0.14, -0.02), (0.14, 0.0)], 6)
    soup(horn_mat).spin(at, [(0.115, 0.0), (0.115, 0.26)], 6)
    for k in range(6):
        a = k * TAU / 6
        metal.rod(at + Vector((0.125 * math.cos(a), 0.125 * math.sin(a), 0)), at + Vector((0.125 * math.cos(a), 0.125 * math.sin(a), 0.27)), 0.011, 4)
    for z in (0.09, 0.18):
        metal.hoop(at + Vector((0, 0, z)), 0.122, 0.006, UP, 6, 4)
    for dx, dy in ((0.45, 0), (-0.45, 0), (0, 0.45), (0, -0.45)):
        glow("Lantern light", at + Vector((dx, dy, 0.10)), 9, LANTERN, 0.1)


def breadth(y):
    return 4.74 + (y - REAR) * (HALF - 4.74) / (FRONT - REAR)


def stern(x):
    return FRONT + 2.37 * (1 - (x / HALF) ** 2)


def station(t, y, upper=False):
    if upper:
        return (t * breadth(y), y, DECK_HEAD + 0.39 * (1 - t * t))
    return (t * breadth(y), y, 0)


def deck(upper):
    # Taper both the deck and the overhead from the curved transom toward the bow.
    across, along = 32, 28
    verts = []
    faces = []
    for j in range(along + 1):
        for i in range(across + 1):
            t = i * 2 / across - 1
            if j <= 22:
                pt = station(t, REAR + (FRONT - REAR) * j / 22, upper)
            else:
                x, _, z = station(t, FRONT, upper)
                pt = (x, FRONT + (stern(x) - FRONT) * (j - 22) / 6, z)
            verts.append(pt)
            if i and j:
                u = len(verts) - 1
                faces.append((u - across - 2, u - across - 1, u, u - 1))
    face(mesh("Deck", verts, faces, head_mat if upper else deck_mat), lambda _: EYE)


room("Fabric | stern gallery")
deck(False)
deck(True)
wood, paint, gilt = soup(frame_mat), soup(stern_mat), soup(gilt_mat)
for y in (-3.39, -1.16, 1.24, 3.71, 5.22):
    for j in range(6):
        t = j / 3 - 1
        u, v = Vector(station(t, y, True)), Vector(station(t + 1 / 3, y, True))
        wood.strut(u - Vector((0, 0, 0.183)), v - Vector((0, 0, 0.183)), 0.38, 0.24)
        paint.strut(u - Vector((0, 0, 0.36)), v - Vector((0, 0, 0.36)), 0.063, 0.26)
    for s in (-1, 1):
        width = breadth(y)
        wood.box((s * width, y, 2.74), (0.28, 0.29, 5.5))
        wood.strut((s * width, y, 3.51), (s * max(4.11, width - 1.51), y, 5.39), 0.234, 0.235)
        for z, h, w in ((0.31, 0.56, 0.365), (0.614, 0.06, 0.415), (3.38, 0.16, 0.39), (5.04, 0.30, 0.41)):
            paint.box((s * width, y, z), (w, w, h))
            gilt.box((s * width, y, z + h * 0.5), (w + 0.006, w + 0.006, 0.032))
for s in (-1, 1):
    # The ship opens to both quarters. The inner sheer strake rises at the sides.
    sheet("Side return", (s * 4.74, REAR, 0), (s * (breadth(0.05) - 4.74), 0.05 - REAR, 0), (0, 0, 5.59), hull_mat, 0.40)
    for z, thick, material_part in (
        (0.13, 0.26, paint),
        (0.747, 0.112, wood),
        (0.824, 0.037, gilt),
        (3.86, 0.28, paint),
        (4.00, 0.065, gilt),
        (5.24, 0.32, wood),
    ):
        material_part.rail((s * 4.74, REAR, z), (s * HALF, FRONT, z), 0.22, thick, 6)
    for i in range(11):
        y = 0.22 + i * 0.46
        wood.rod((s * breadth(y), y, 0.23), (s * breadth(y), y, 0.72), 0.043, 7)
    a = (s * breadth(0.03), 0.03, 4.0)
    sheet("Quarter fascia", a, (s * (HALF - breadth(0.03)), FRONT - 0.03, 0), (0, 0, 1.54), hull_mat, 0.43)

# A projecting stern, with a rolled rail, turned balusters and a gilded frieze.
for j in range(25):
    x = (j / 12 - 1) * HALF
    y = stern(x)
    if j % 6 == 0 and j != 12:
        paint.box((x, y, 2.89), (0.226, 0.209, 5.78))
        for z in (0.247, 3.12, 3.26):
            gilt.box((x, y, z), (0.295, 0.272, 0.066))
    else:
        wood.spin((x, y, 0.122), [(0.05, 0), (0.056, 0.078), (0.031, 0.14), (0.052, 0.38), (0.043, 0.54)], 7)
    if j == 0:
        continue
    old = x - HALF / 12
    for z, w, h, m in (
        (0.076, 0.142, 0.16, paint),
        (0.63, 0.126, 0.065, paint),
        (0.69, 0.19, 0.068, wood),
        (0.734, 0.18, 0.022, gilt),
        (3.24, 0.24, 0.25, paint),
        (3.094, 0.25, 0.045, gilt),
        (3.53, 0.28, 0.083, wood),
        (3.64, 0.22, 0.029, gilt),
        (5.49, 0.29, 0.36, wood),
    ):
        m.rail((old, stern(old), z), (x, y, z), w, h)
    sheet("Curved transom", (old, stern(old), 3.33), (x - old, y - stern(old), 0), (0, 0, 2.63), hull_mat, 0.54)
    gilt.stud(((old + x) / 2, (stern(old) + y) / 2 - 0.14, 3.24), 0.071, (0, -1, 0))

# Brass-rimmed quarter lights at the back of the cabin.
for s in (-1, 1):
    turn = Matrix.Rotation(-s * math.atan(0.134), 3, "Z") @ TO_X
    at = Vector((s * (breadth(-2.18) - 0.077), -2.18, 1.94))
    soup(brass_mat).hoop(at, 0.54, 0.052, turn, 24, 6)
    soup(field_mat).spin(at, [(0.535, -0.025), (0.535, 0.025)], 24, turn)
    for j in range(12):
        p = at + turn @ Vector((0.54 * math.sin(j * TAU / 12), 0.54 * math.cos(j * TAU / 12), -0.042 * s))
        gilt.stud(p, 0.024, (-s, 0, 0))

sheet("Aft lining", (-4.76, REAR, 0), (9.52, 0, 0), (0, 0, 6.0), hull_mat, 0.40)
TIERS = [(0.26, 0.92), (1.10, 3.20)]
joinery((0, REAR, 0), (1, 0, 0), (0, 1, 0), [-4.50, -3.56], TIERS, frame_mat, panel_mat)
joinery((0, REAR, 0), (1, 0, 0), (0, 1, 0), [-2.24 + k * 6.74 / 6 for k in range(7)], TIERS, frame_mat, panel_mat)
joinery((0, REAR, 0), (1, 0, 0), (0, 1, 0), [-3.56, -2.24], [(2.42, 3.20)], frame_mat, panel_mat)
wood = soup(oak_mat)
wood.rail((-4.5, REAR + 0.03, 0.085), (4.5, REAR + 0.03, 0.085), 0.06, 0.17, 12)
wood.rail((-4.45, REAR + 0.035, 1.01), (-3.60, REAR + 0.035, 1.01), 0.07, 0.05, 2)
wood.rail((-2.20, REAR + 0.035, 1.01), (4.45, REAR + 0.035, 1.01), 0.07, 0.05, 10)
wood.rail((-4.3, REAR + 0.045, 3.34), (4.3, REAR + 0.045, 3.34), 0.09, 0.10, 12)
# The door stands in a moulded case under a small cornice, its six panels set back from it.
for x in (-3.46, -2.34):
    wood.strut((x, REAR + 0.03, 0.0), (x, REAR + 0.03, 2.16), 0.10, 0.06, 5)
wood.rail((-3.53, REAR + 0.035, 2.225), (-2.27, REAR + 0.035, 2.225), 0.07, 0.12, 3)
wood.rail((-3.58, REAR + 0.045, 2.305), (-2.22, REAR + 0.045, 2.305), 0.09, 0.035, 3)
joinery((0, REAR + 0.002, 0), (1, 0, 0), (0, 1, 0), [-3.365, -2.90, -2.435], [(0.22, 0.80), (0.96, 1.52), (1.68, 2.06)], oak_mat, panel_mat, 0.03, 0.08, 0.08)
brass = soup(brass_mat)
brass.spin((-2.53, REAR + 0.035, 1.03), [(0.018, 0), (0.018, 0.03), (0.035, 0.05), (0.03, 0.07)], 8, TO_Y)
for z in (0.45, 1.65):
    brass.box((-3.385, REAR + 0.045, z), (0.035, 0.03, 0.14))

# A boxed compass rose in relief over the settle.
for radius in (0.72, 0.91):
    brass.hoop((0, REAR + 0.105, 2.02), radius, 0.023, TO_Y, 32, 5)
for j in range(16):
    a = math.pi * j / 8
    turn = Matrix.Rotation(a, 3, "Y")
    root = Vector((0, REAR + 0.112, 2.02))
    tip = root + turn @ Vector((0, 0, 0.85 if j % 2 == 0 else 0.54))
    for s in (-1, 1):
        points = (root + Vector((0, 0.11, 0)), root + turn @ Vector((s * 0.094, 0, 0.28)), tip)
        facing(gilt if s > 0 else paint, points, [(0, 1, 2)], [Vector((0, 1, 0))])

# A hanging shelf of logs and almanacs to starboard of the chart.
for z in (1.50, 1.86):
    block("Book shelf", (2.75, REAR + 0.12, z), (1.10, 0.24, 0.03), oak_mat)
for x in (2.20, 3.30):
    block("Book shelf end", (x, REAR + 0.12, 1.76), (0.03, 0.24, 0.60), oak_mat)
for z in (1.515, 1.875):
    x = 2.24
    while x < 3.22:
        thick, tall = rng.uniform(0.035, 0.08), rng.uniform(0.20, 0.30)
        soup(rng.choice(books)).box((x + thick / 2, REAR + 0.11, z + tall / 2), (thick - 0.004, 0.18, tall))
        x += thick
    brass.rod((2.21, REAR + 0.235, z + 0.09), (3.29, REAR + 0.235, z + 0.09), 0.006, 4)


lantern((-4.199, 2.93, 2.388), 2.85)
lantern((4.28, -1.16, 2.52), 2.73)
lantern((-0.3, -3.13, 3.01), 2.15)

# A navigation desk whose working face rises toward the stern. The paper spans
# one 1/.9 metre UV tile, allowing the whole chart to share the former rug slot.
room("West wall | chart desk")
brass, wood = soup(brass_mat), soup(oak_mat)
TABLE = 0.844
block("Chart desk", (-4.80, 2.76, TABLE - 0.047), (1.894, 2.39, 0.094), oak_mat, 0.021)
block("Apron", (-4.80, 2.76, TABLE - 0.17), (1.79, 2.24, 0.16), stern_mat)
for y in (1.76, 3.76):
    for x in (-5.56, -4.05):
        wood.spin((x, y, 0), [(0.087, 0), (0.097, 0.076), (0.067, 0.32), (0.093, 0.50), (0.083, 0.71)], 10)
    wood.rail((-5.56, y, 0.206), (-4.05, y, 0.206), 0.093, 0.092)
    brass.stud((-3.889, y, TABLE - 0.17), 0.047, (1, 0, 0))
wood.rail((-4.8, 1.76, 0.206), (-4.8, 3.76, 0.206), 0.07, 0.10)


def drawing(x, y):
    return Vector((x, y, TABLE + 0.053 + (-x - 4.445) * 0.52 + (y - 2.222) * 0.206))


u, v = (-1 / 0.9, 0, 0.52 / 0.9), (0, 1 / 0.9, 0.206 / 0.9)
sheet("Survey", drawing(-4 / 0.9, 2 / 0.9), u, v, cloth_mat, 0.173)
sheet("Board", drawing(-4 / 0.9, 2 / 0.9) - Vector((0, 0, 0.018)), u, v, panel_mat, 0.39)
for y in (2 / 0.9, 3 / 0.9):
    a, b = drawing(-4 / 0.9, y), drawing(-5 / 0.9, y)
    wood.strut(a, b, 0.036, 0.046)
    for p in (a, b):
        wood.box((p.x, p.y, (p.z + TABLE) * 0.5), (0.045, 0.039, p.z - TABLE))
        brass.ball(p, 0.033, 7, 4)
for x in (-4 / 0.9, -5 / 0.9):
    a, b = drawing(x, 2 / 0.9), drawing(x, 3 / 0.9)
    soup(paper_mat).rod(a, b, 0.035, 10)
    brass.rod(a - 0.01 * (b - a), a + 0.029 * (b - a), 0.038, 9)
    brass.rod(b - 0.03 * (b - a), b + 0.01 * (b - a), 0.038, 9)
# The sextant lies on its legs: frame, limb, index arm and telescope.
pivot = Vector((-4.00, 2.94, TABLE + 0.035))
limb = [pivot + Vector((0.30 * math.cos(a), 0.30 * math.sin(a), 0)) for a in (math.radians(d) for d in range(150, 211, 12))]
brass.run(limb, 0.009, 5)
brass.run([limb[0], pivot, limb[-1]], 0.008, 5)
brass.rod(pivot, limb[2] + (limb[2] - pivot) * 0.06, 0.007, 5)
brass.rod(pivot + Vector((-0.06, 0.07, 0.03)), pivot + Vector((-0.24, 0.10, 0.03)), 0.014, 6)
brass.box(pivot + Vector((-0.02, 0, 0.03)), (0.03, 0.05, 0.05))
soup(oak_mat).rod(pivot + Vector((-0.12, -0.03, -0.02)), pivot + Vector((-0.22, -0.05, -0.02)), 0.015, 6)

for i in range(3):
    soup(books[i]).box((-4.19, 1.944, TABLE + 0.031 + 0.063 * i), (0.42, 0.51, 0.061), Matrix.Rotation(0.127 * i, 3, "Z"))
for i in range(3):
    y = 3.49 + i * 0.099
    soup(paper_mat).rod((-4.83, y, TABLE + 0.045), (-3.99, y, TABLE + 0.045), 0.042, 9)
    soup(cushion_mat).rod((-4.55, y, TABLE + 0.045), (-4.50, y, TABLE + 0.045), 0.045, 9)
glow("Lamp cast", (-4.32, 2.6, 1.77), 22, LANTERN, 0.28)

# The ratlines run to the outer rail and splay at the foot.
room("Fabric | starboard tackle")
rope, wood, metal = soup(rope_mat), soup(oak_mat), soup(brass_mat)


def line_at(t, i):
    return Vector((5.37 - 0.85 * t, 1.63 + (i - 1) * (0.67 - 0.35 * t), 0.77 + 4.61 * t))


for i in range(3):
    a, b = line_at(0, i), line_at(1, i)
    rope.rod(a, b, 0.033, 8)
    metal.spin(a, [(0.075, 0), (0.074, 0.125), (0.043, 0.19)], 9)
for j in range(1, 15):
    t = j / 15
    rope.rod(line_at(t, 0), line_at(t, 2), 0.021, 6)
    for i in range(3):
        rope.rod(line_at(t - 0.006, i), line_at(t + 0.006, i), 0.042, 6)
wood.rail((4.52, 0.68, 5.39), (4.52, 2.26, 5.39), 0.125, 0.165)
for k in range(5):
    rope.hoop((4.63, 0.9, 0.045 + 0.062 * k), 0.437 - 0.016 * k, 0.035, UP, 19, 5)
for x, y in ((4.59, -0.54), (-4.46, 0.63)):
    wood.spin((x, y, 0), [(0.365, 0), (0.425, 0.22), (0.44, 0.45), (0.413, 0.67), (0.368, 0.90)], 14)
    for r, z in ((0.402, 0.106), (0.448, 0.45), (0.402, 0.806)):
        soup(strap_mat).spin((x, y, z), [(r, 0), (r, 0.058)], 14)
    wood.spin((x, y, 0.91), [(0.331, 0), (0.331, 0.016)], 14)

room("East wall | herbalist locker")
adopt_planter()
for j in range(3):
    y = 2.97 + j * 0.59
    block("Locker", (4.17, y, 0.53), (0.61, 0.578, 1.055), oak_mat, 0.011)
    soup(stern_mat).box((3.853, y, 0.54), (0.024, 0.50, 0.90))
    soup(oak_mat).box((3.838, y, 0.54), (0.012, 0.41, 0.81))
    soup(brass_mat).hoop((3.823, y + 0.153, 0.64), 0.056, 0.008, TO_X, 10, 4)
    soup(brass_mat).box((3.829, y + 0.153, 0.694), (0.023, 0.048, 0.051))
block("Locker top", (4.16, 3.56, BENCH - 0.037), (0.696, 1.845, 0.074), oak_mat, 0.014)
lathe("Rum bottle", (4.24, 4.30, BENCH), [(0.055, 0), (0.06, 0.02), (0.06, 0.14), (0.02, 0.21), (0.017, 0.29), (0.023, 0.30), (0.0, 0.30)], bottle_mat, 10)
lathe("Pewter can", (4.06, 4.36, BENCH), [(0.045, 0), (0.04, 0.10), (0.044, 0.11), (0.0, 0.10)], pewter_mat, 10)
soup(pewter_mat).hoop((4.06, 4.41, BENCH + 0.055), 0.03, 0.006, TO_X, 8, 4)

# --- The sitter's settle: a long sea chest with a panelled back and crimson cushions -------------
room("South wall | captain's cabin settle")
block("Settle chest", (0, -1.82, 0.17), (2.38, 0.90, 0.30), oak_mat, 0.012)
block("Settle back", (0, -2.22, 0.71), (2.92, 0.10, 0.78), oak_mat, 0.012)
block("Settle crest", (0, -2.21, 1.125), (2.98, 0.13, 0.06), oak_mat, 0.015)
for sign in (-1, 1):
    # The ends stop short of the chest front, clear of the crystal ball's stand.
    block("Settle end", (sign * 1.33, -1.875, 0.37), (0.26, 0.80, 0.70), oak_mat, 0.012)
    soup(gilt_mat).spin((sign * 1.33, -1.475, 0.60), [(0.055, 0), (0.04, 0.012), (0.015, 0.02)], 8, TO_BACK)
    # Rope beckets on the chest front, as on any sea chest.
    soup(oak_mat).box((sign * 0.92, -1.352, 0.22), (0.22, 0.03, 0.06))
    soup(rope_mat).hoop((sign * 0.92, -1.335, 0.15), 0.07, 0.016, TO_Y, 12, 5)
    soup(strap_mat).box((sign * 0.50, -1.352, 0.17), (0.05, 0.03, 0.29))
    # A bolster lies at each end of the seat.
    soup(bolster_mat).rod((sign * 1.08, -2.02, 0.555), (sign * 1.08, -1.43, 0.555), 0.10, 10)
    soup(gilt_mat).spin((sign * 1.08, -1.43, 0.555), [(0.035, 0), (0.03, 0.02), (0.012, 0.035)], 8, TO_BACK)
    for y in (-1.86, -1.60):
        soup(cushion_mat).hoop((sign * 1.08, y, 0.555), 0.10, 0.012, TO_Y, 10, 4)
soup(brass_mat).box((0, -1.352, 0.24), (0.09, 0.03, 0.11))
for x in (-0.79, 0.0, 0.79):
    block("Settle seat cushion", (x, -1.80, 0.37), (0.77, 0.80, 0.09), cushion_mat, 0.02)
    quilt((x - 0.385, -2.20, 0.42), Vector((0.77, 0, 0)), Vector((0, 0.80, 0)), Vector((0, 0, 1)), (3, 3), 0.04, cushion_mat, gilt_mat)
    block("Settle back cushion", (x, -2.12, 0.72), (0.77, 0.09, 0.50), cushion_mat, 0.02)
    quilt((x - 0.385, -2.07, 0.47), Vector((0.77, 0, 0)), Vector((0, 0, 0.50)), Vector((0, 1, 0)), (3, 2), 0.045, cushion_mat, gilt_mat)
    # Gold piping along the front of every cushion.
    soup(gilt_mat).rail((x - 0.375, -1.395, 0.42), (x + 0.375, -1.395, 0.42), 0.03, 0.03, 2)


room(None)
window_light("Wake", (0, 5.16, 2.15), (9.74, 2.88), 358, SUNSET)
window_light("Quarter light", (5.12, 2.44, 2.25), (5.02, 2.85), 180, (0.57, 0.76, 0.98), (0, math.pi / 2, 0))
window_light("Port light", (-5.20, 2.83, 2.07), (3.34, 2.78), 154, SUNSET, (0, -math.pi / 2, 0))
glow("Bounce", (0, -0.73, 2.75), 93, (1, 0.56, 0.33), 1.25)
finish("captains_cabin")
