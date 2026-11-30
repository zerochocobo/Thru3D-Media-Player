"""Deep-sea skin of the attic: a Victorian observation saloon on the sea floor.

Iron girders with brass flanges carry a groined vault of green painted plates over mahogany
wainscot and oxblood damask. The forward bulkhead holds one great round-cornered window in a
bolted brass frame and two portholes; gas sconces burn warm against the cold light of the water.
A buttoned leather chesterfield seats the sitter, a chart cabinet with globe and diving helmet
stands to port, a mahogany sideboard carries the planter and jug to starboard, and an engine-order
telegraph stands where the attic has its hearth. Run through bake_skin.py.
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
TO_PORT = Matrix.Rotation(-math.pi / 2, 3, "Y")
UP = Matrix.Identity(3)
rng = random.Random(7)

# The vault springs from the side walls at SPRING and is cut by a shallow cross arch in each bay.
SPRING, RISE, CROWN, SAG = 2.35, 1.75, 4.05, 0.40
GIRDERS = [-2.30, -0.525, 1.25, 3.025, 4.80]
BAY = GIRDERS[1] - GIRDERS[0]
DADO = 1.0

begin((0.002, 0.010, 0.012))

plate_mat = material("Vault plate", (0.14, 0.30, 0.22))
bulkhead_mat = material("Bulkhead plate", (0.12, 0.30, 0.32))
iron_mat = material("Painted iron", (0.07, 0.11, 0.10))
brass_mat = material("Saloon brass", (0.72, 0.50, 0.18))
copper_mat = material("Steam copper", (0.62, 0.30, 0.16))
mahogany_mat = material("Mahogany", (0.40, 0.18, 0.10))
damask_mat = material("Oxblood damask", (0.46, 0.09, 0.08))
parquet_mat = material("Parquet", (0.55, 0.38, 0.22))
carpet_mat = material("Saloon carpet", (0.08, 0.26, 0.28))
border_mat = material("Carpet border", (0.55, 0.40, 0.14))
leather_mat = material("Cognac leather", (0.42, 0.18, 0.07))
flame_mat = material("Gas mantle", (1.0, 0.70, 0.32), glow=3.0)
dial_mat = material("Dial face", (0.86, 0.80, 0.62))
ink_mat = material("Dial ink", (0.05, 0.04, 0.03))
specimen_mat = material("Specimen spirit", (0.30, 0.85, 0.45), glow=1.2)
globe_mat = material("Globe ocean", (0.16, 0.34, 0.40))
land_mat = material("Globe land", (0.62, 0.52, 0.30))
parchment_mat = material("Sea chart", (0.74, 0.64, 0.44))
glass_mat = material("Port glass", (0.03, 0.07, 0.08))
shadow_mat = material("Panel shadow", (0.05, 0.02, 0.015))
books = [material("Book cloth %d" % i, c) for i, c in enumerate([(0.36, 0.08, 0.07), (0.07, 0.20, 0.16), (0.10, 0.13, 0.28), (0.42, 0.30, 0.12)])]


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

    def post(self, at, size, parts=5):
        """A tall box cut into storeys so baked light can change along it."""
        for k in range(parts):
            self.box((at[0], at[1], at[2] + size[2] * ((k + 0.5) / parts - 0.5)), (size[0], size[1], size[2] / parts))

    def rail(self, a, b, width, height, parts=6):
        """A straight bar between two points on the same level, cut into lengths."""
        a, b = Vector(a), Vector(b)
        along = (b - a) / parts
        turn = Matrix.Rotation(math.atan2(along.y, along.x), 3, "Z")
        for k in range(parts):
            self.box(a + along * (k + 0.5), (along.length, width, height), turn)

    def rod(self, a, b, radius, sides=8, tip=None):
        a, b = Vector(a), Vector(b)
        axis = (b - a).normalized()
        side = axis.orthogonal().normalized()
        other = axis.cross(side)
        ring = lambda c, r: [c + (side * math.cos(i * TAU / sides) + other * math.sin(i * TAU / sides)) * r for i in range(sides)]
        self.add(ring(a, radius) + ring(b, radius if tip is None else tip),
                 [(i, (i + 1) % sides, sides + (i + 1) % sides, sides + i) for i in range(sides)], True)
        self.add(ring(a, radius), [tuple(reversed(range(sides)))])
        self.add(ring(b, radius if tip is None else tip), [tuple(range(sides))])

    def run(self, points, radius, sides=6):
        for a, b in zip(points, points[1:]):
            self.rod(a, b, radius, sides)

    def spin(self, at, profile, sides=12, turn=UP):
        """Lathe an upward (radius, height) profile about Z, then turn the axis and place it."""
        at = Vector(at)
        verts = [at + turn @ Vector((r * math.cos(i * TAU / sides), r * math.sin(i * TAU / sides), z)) for r, z in profile for i in range(sides)]
        faces = [(row * sides + i, row * sides + (i + 1) % sides, (row + 1) * sides + (i + 1) % sides, (row + 1) * sides + i)
                 for row in range(len(profile) - 1) for i in range(sides)]
        self.add(verts, faces, True)
        self.add(verts[:sides], [tuple(reversed(range(sides)))])
        self.add(verts[-sides:], [tuple(range(sides))])

    def ball(self, at, radius, sides=10, rings=6, squash=1.0):
        profile = [(max(radius * math.sin(math.pi * k / rings), 0.001), -radius * squash * math.cos(math.pi * k / rings)) for k in range(rings + 1)]
        self.spin(at, profile, sides)

    def hoop(self, at, major, minor, turn=UP, sides=20, around=6):
        at = Vector(at)
        verts = [at + turn @ Vector(((major + minor * math.cos(j * TAU / around)) * math.cos(i * TAU / sides),
                                     (major + minor * math.cos(j * TAU / around)) * math.sin(i * TAU / sides), minor * math.sin(j * TAU / around)))
                 for i in range(sides) for j in range(around)]
        faces = [(i * around + j, ((i + 1) % sides) * around + j, ((i + 1) % sides) * around + (j + 1) % around, i * around + (j + 1) % around)
                 for i in range(sides) for j in range(around)]
        self.add(verts, faces, True)

    def stud(self, at, radius, normal):
        """A rivet head: a low pyramid standing on a surface."""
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


def z_long(x):
    return SPRING + RISE * math.sqrt(max(0.0, 1 - (x / HALF) ** 2))


def z_vault(x, y):
    v = (((min(max(y, REAR), FRONT) - REAR) / BAY) % 1.0) * 2 - 1
    return min(z_long(x), CROWN - SAG * v * v)


def gauge(at, radius, turn, needle):
    """A brass-cased dial facing along the turned Z axis."""
    at = Vector(at)
    soup(brass_mat).spin(at, [(radius, 0), (radius, 0.05), (radius * 0.88, 0.065)], 16, turn)
    soup(dial_mat).spin(at, [(radius * 0.86, 0.05), (radius * 0.86, 0.068)], 16, turn)
    tip = at + turn @ Vector((math.cos(needle) * radius * 0.7, math.sin(needle) * radius * 0.7, 0.074))
    soup(ink_mat).rod(at + turn @ Vector((0, 0, 0.074)), tip, 0.008, 4)
    for k in range(8):
        a = math.radians(-40 + k * 37)
        soup(ink_mat).box(at + turn @ Vector((math.cos(a) * radius * 0.72, math.sin(a) * radius * 0.72, 0.07)), (radius * 0.07,) * 3, turn)


def valve(at, radius, turn, stem=0.12, mat=None):
    """A hand wheel on a stem; the wheel faces along the turned Z axis."""
    mat = mat or brass_mat
    at = Vector(at)
    hub = at + turn @ Vector((0, 0, stem))
    soup(copper_mat).rod(at, hub, 0.022, 6)
    soup(mat).hoop(hub, radius, radius * 0.14, turn, 16, 5)
    soup(mat).spin(hub - turn @ Vector((0, 0, 0.02)), [(radius * 0.22, 0), (radius * 0.22, 0.04)], 8, turn)
    for k in range(4):
        a = k * math.pi / 2 + 0.4
        soup(mat).rod(hub, hub + turn @ Vector((math.cos(a) * radius, math.sin(a) * radius, 0)), radius * 0.09, 5)


def sconce(at, out):
    """A gas bracket: a swan-neck arm from the wall, a brass cup and a glowing mantle."""
    at, out = Vector(at), Vector(out)
    soup(brass_mat).spin(at, [(0.075, 0), (0.075, 0.015), (0.03, 0.03)], 10, out.to_track_quat("Z", "Y").to_matrix())
    elbow = at + out * 0.24
    soup(brass_mat).run([at, at + out * 0.12 + Vector((0, 0, -0.07)), elbow + Vector((0, 0, -0.05)), elbow + Vector((0, 0, 0.05))], 0.014, 6)
    soup(brass_mat).spin(elbow + Vector((0, 0, 0.05)), [(0.02, 0), (0.075, 0.03), (0.08, 0.06)], 10)
    soup(flame_mat).ball(elbow + Vector((0, 0, 0.17)), 0.085, 10, 6, 1.25)
    glow("Gas light", elbow + out * 0.22 + Vector((0, 0, 0.26)), 42, (1.0, 0.62, 0.28), 0.12)


def grow(contour, by):
    """Offset a closed counter-clockwise (x, z) contour outward."""
    count, out = len(contour), []
    for i, (x, z) in enumerate(contour):
        ax, az = contour[i - 1]
        bx, bz = contour[(i + 1) % count]
        tx, tz = bx - ax, bz - az
        size = math.hypot(tx, tz)
        out.append((x + tz / size * by, z - tx / size * by))
    return out


def band(name, inner, outer, y, mat):
    """A flat ring between two contours on the forward bulkhead, facing the room."""
    count = len(inner)
    verts = [(x, y, z) for x, z in inner] + [(x, y, z) for x, z in outer]
    faces = [(i, (i + 1) % count, count + (i + 1) % count, count + i) for i in range(count)]
    return face(mesh(name, verts, faces, mat), lambda c: (c.x, c.y - 5, c.z))


def rim(name, contour, y_from, y_to, mat):
    """The outer edge of a raised frame: a sleeve facing away from the opening."""
    count = len(contour)
    cx, cz = sum(p[0] for p in contour) / count, sum(p[1] for p in contour) / count
    verts = [(x, y, z) for y in (y_from, y_to) for x, z in contour]
    faces = [(i, (i + 1) % count, count + (i + 1) % count, count + i) for i in range(count)]
    return face(mesh(name, verts, faces, mat), lambda c: (cx + (c.x - cx) * 3, c.y, cz + (c.z - cz) * 3))


# --- Vault, girders and side walls ------------------------------------------------------------
room("Fabric | deep sea vault")
across = [-HALF * math.cos(math.pi * i / 30) for i in range(31)]
along = [REAR - 0.1] + [REAR + BAY * k / 8 for k in range(33)] + [FRONT + 0.1]
verts = [(x, y, z_vault(x, y)) for y in along for x in across]
faces = [(j * 31 + i, j * 31 + i + 1, (j + 1) * 31 + i + 1, (j + 1) * 31 + i) for j in range(len(along) - 1) for i in range(30)]
face_axis(mesh("Vault plating", verts, faces, plate_mat), 1.5)

profile = []
for i in range(41):
    t = math.pi * i / 40
    profile.append((-HALF * math.cos(t), min(SPRING + RISE * math.sin(t), CROWN - SAG)))


def inward(points, depth):
    """Lower a girder outline square to itself, toward the middle of the saloon."""
    out = []
    for i, (x, z) in enumerate(points):
        ax, az = points[max(i - 1, 0)]
        bx, bz = points[min(i + 1, len(points) - 1)]
        tx, tz = bx - ax, bz - az
        size = math.hypot(tx, tz)
        out.append((x + tz / size * depth, z - tx / size * depth))
    return out


def girder(y, low, high, width, mat, name):
    """Three sides of a box section following the vault across the saloon."""
    top, bottom, count = inward(profile, low), inward(profile, high), len(profile)
    verts = [(x, y + s * width / 2, z) for row in (top, bottom) for s in (-1, 1) for x, z in row]
    at = lambda row, side, i: (row * 2 + side) * count + i
    faces = []
    for i in range(count - 1):
        faces.append((at(1, 0, i), at(1, 0, i + 1), at(1, 1, i + 1), at(1, 1, i)))
        for side in (0, 1):
            faces.append((at(0, side, i), at(0, side, i + 1), at(1, side, i + 1), at(1, side, i)))
    rib = mesh(name, verts, faces, mat)
    for poly in rib.data.polygons:
        toward = Vector((0, poly.center.y, 1.5)) - poly.center if abs(poly.normal.y) < 0.5 else Vector((0, poly.center.y - y, 0))
        if poly.normal.dot(toward) < 0:
            poly.flip()


for y in (GIRDERS[0] + 0.09, GIRDERS[1], GIRDERS[2], GIRDERS[3]):
    girder(y, -0.02, 0.22, 0.16, iron_mat, "Vault girder")
    girder(y, 0.22, 0.26, 0.22, brass_mat, "Girder flange")
    flange = inward(profile, 0.262)
    for i in range(1, 40):
        for s in (-1, 1):
            soup(iron_mat).stud((flange[i][0], y + s * 0.07, flange[i][1]), 0.022, (-flange[i][0], 0, 1.0 - flange[i][1]))

for sign in (-1, 1):
    x = sign * HALF
    span = (0, FRONT - REAR + 0.2, 0)
    sheet("Wainscot backing", (x, REAR - 0.1, 0), span, (0, 0, DADO), shadow_mat, 0.6, (0, 1, 1))
    sheet("Damask wall", (x, REAR - 0.1, DADO), span, (0, 0, SPRING + 0.02 - DADO), damask_mat, 0.35, (0, 1, 1))
    wood, metal = soup(mahogany_mat), soup(brass_mat)
    wood.rail((x - sign * 0.02, REAR, 0.08), (x - sign * 0.02, FRONT, 0.08), 0.04, 0.16, 10)
    wood.rail((x - sign * 0.025, REAR, DADO + 0.03), (x - sign * 0.025, FRONT, DADO + 0.03), 0.05, 0.07, 10)
    wood.rail((x - sign * 0.05, REAR, SPRING - 0.02), (x - sign * 0.05, FRONT, SPRING - 0.02), 0.10, 0.12, 10)
    metal.rail((x - sign * 0.105, REAR, SPRING - 0.06), (x - sign * 0.105, FRONT, SPRING - 0.06), 0.012, 0.03, 10)
    # A copper main runs the length of the saloon above the dado on brass saddles.
    soup(copper_mat).run([(x - sign * 0.07, REAR + k * (FRONT - REAR) / 8, DADO + 0.17) for k in range(9)], 0.03, 8)
    for k in range(16):
        metal.spin((x - sign * 0.07, REAR + 0.25 + k * 0.445 - 0.03, DADO + 0.17), [(0.042, 0), (0.042, 0.06)], 8, TO_Y)
    for y0, y1 in zip(GIRDERS, GIRDERS[1:]):
        # Three framed panels in the wainscot between the iron pilasters.
        joinery((x, 0, 0), (0, 1, 0), (-sign, 0, 0), [y0 + 0.17 + k * (y1 - y0 - 0.34) / 3 for k in range(4)], [(0.25, 0.90)], mahogany_mat, mahogany_mat)
        # A gilt fillet frames the damask of each bay.
        for z in (DADO + 0.30, SPRING - 0.22):
            metal.rail((x - sign * 0.008, y0 + 0.24, z), (x - sign * 0.008, y1 - 0.24, z), 0.012, 0.025, 4)
        for y in (y0 + 0.24, y1 - 0.24):
            metal.post((x - sign * 0.008, y, (DADO + 0.30 + SPRING - 0.22) / 2), (0.012, 0.025, SPRING - 0.52 - DADO), 3)
    for y in GIRDERS:
        iron = soup(iron_mat)
        iron.post((x - sign * 0.10, y, SPRING / 2), (0.20, 0.24, SPRING), 6)
        metal.box((x - sign * 0.11, y, 0.09), (0.23, 0.29, 0.18))
        metal.box((x - sign * 0.125, y, SPRING - 0.06), (0.27, 0.31, 0.14))
        metal.box((x - sign * 0.105, y, DADO + 0.03), (0.215, 0.265, 0.05))
        for k in range(10):
            for s in (-1, 1):
                metal.stud((x - sign * 0.20, y + s * 0.085, 0.30 + k * 0.21), 0.016, (-sign, 0, 0))
    # No bracket on the starboard pilaster beside the planter and the jug: the table lamp stands there.
    for y in GIRDERS[1:4] if sign < 0 else GIRDERS[1:3]:
        sconce((x - sign * 0.20, y, 1.92), (-sign, 0, 0))

room("Fabric | deep sea floor")
sheet("Parquet", (-4.7, REAR - 0.2, 0), (9.4, 0, 0), (0, FRONT - REAR + 0.4, 0), parquet_mat, 0.5, (0, 1, 3))
sheet("Saloon carpet", (-1.95, -2.24, 0.012), (3.9, 0, 0), (0, 6.6, 0), carpet_mat, 0.5, (0, 1, 3))
for sign in (-1, 1):
    soup(border_mat).rail((sign * 1.95, -2.24, 0.014), (sign * 1.95, 4.36, 0.014), 0.10, 0.008, 12)
    soup(border_mat).rail((sign * 1.72, -2.01, 0.015), (sign * 1.72, 4.13, 0.015), 0.03, 0.008, 12)
for y in (-2.24, 4.36):
    soup(border_mat).rail((-2.0, y, 0.014), (2.0, y, 0.014), 0.10, 0.008, 8)
for y in (-2.01, 4.13):
    soup(border_mat).rail((-1.735, y, 0.015), (1.735, y, 0.015), 0.03, 0.008, 8)

# --- Forward bulkhead: the great window and two portholes -------------------------------------
room("Fabric | deep sea bulkheads")
WINDOW_Z, WINDOW_A, WINDOW_B = 1.78, 2.60, 1.62
window = []
for i in range(72):
    t = i * TAU / 72
    c, s = math.cos(t), math.sin(t)
    window.append((WINDOW_A * math.copysign(abs(c) ** 0.5, c), WINDOW_Z + WINDOW_B * math.copysign(abs(s) ** 0.5, s)))
PORT_Z, PORT_R = 1.99, 0.50
front = slab("Forward bulkhead", FRONT, FRONT + 0.16, bulkhead_mat)
cut(front, prism("Window cut", window, FRONT - 0.5, FRONT + 0.7, bulkhead_mat))
for sign in (-1, 1):
    cut(front, cylinder_cutter((sign * 3.5, FRONT, PORT_Z), PORT_R))
# The frame steps out twice: a broad bolted flange and a heavy bead round the glass.
flange, bead = grow(window, 0.24), grow(window, 0.08)
band("Window flange", bead, flange, FRONT - 0.05, brass_mat)
rim("Window flange edge", flange, FRONT - 0.05, FRONT, brass_mat)
band("Window bead", window, bead, FRONT - 0.11, brass_mat)
rim("Window bead edge", bead, FRONT - 0.11, FRONT - 0.05, brass_mat)
sleeve("Window reveal", window, FRONT - 0.11, FRONT + 0.17, iron_mat)
for x, z in grow(window, 0.16)[::2]:
    soup(iron_mat).spin((x, FRONT - 0.05, z), [(0.036, 0), (0.036, 0.022), (0.02, 0.034)], 6, TO_BACK)
for sign in (-1, 1):
    cx = sign * 3.5
    circle = [(cx + PORT_R * math.cos(i * TAU / 40), PORT_Z + PORT_R * math.sin(i * TAU / 40)) for i in range(40)]
    band("Porthole flange", circle, grow(circle, 0.13), FRONT - 0.06, brass_mat)
    rim("Porthole flange edge", grow(circle, 0.13), FRONT - 0.06, FRONT, brass_mat)
    sleeve("Porthole reveal", circle, FRONT - 0.06, FRONT + 0.37, iron_mat)
    for x, z in grow(circle, 0.065)[::4]:
        soup(iron_mat).spin((x, FRONT - 0.06, z), [(0.028, 0), (0.028, 0.02), (0.015, 0.03)], 6, TO_BACK)
    # A dog latch and hinge lugs on the porthole, a depth gauge above it, a flood valve below.
    soup(brass_mat).box((cx + sign * 0.66, FRONT - 0.07, PORT_Z), (0.10, 0.06, 0.16))
    soup(brass_mat).box((cx - sign * 0.66, FRONT - 0.07, PORT_Z + 0.22), (0.08, 0.06, 0.10))
    soup(brass_mat).box((cx - sign * 0.66, FRONT - 0.07, PORT_Z - 0.22), (0.08, 0.06, 0.10))
    gauge((cx, FRONT, 2.90), 0.15, TO_BACK, 0.6 + sign)
    soup(copper_mat).run([(cx, FRONT - 0.05, 0.0), (cx, FRONT - 0.05, PORT_Z - PORT_R - 0.16)], 0.035, 8)
    soup(brass_mat).spin((cx, FRONT - 0.05, 0.66), [(0.055, 0), (0.055, 0.05)], 8)
    soup(brass_mat).spin((cx, FRONT - 0.05, 1.22), [(0.055, 0), (0.055, 0.05)], 8)
    valve((cx, FRONT - 0.08, 0.95), 0.13, TO_BACK)
    # Risers between the window and the portholes carry the vault's water ballast.
    for x, mat in ((sign * 2.86, copper_mat), (sign * 4.26, copper_mat)):
        soup(mat).run([(x, FRONT - 0.06, k * 0.6) for k in range(7)], 0.04, 8)
        for z in (0.5, 1.6, 2.7):
            soup(brass_mat).spin((x, FRONT - 0.06, z), [(0.06, 0), (0.06, 0.05)], 8)

sheet("Aft wainscot backing", (-4.7, REAR, 0), (9.4, 0, 0), (0, 0, DADO), shadow_mat, 0.6, (0, 1, 1))
sheet("Aft bulkhead", (-4.7, REAR, DADO), (9.4, 0, 0), (0, 0, 3.4), bulkhead_mat, 0.4, (0, 1, 1))
soup(mahogany_mat).rail((-4.5, REAR + 0.025, DADO + 0.03), (4.5, REAR + 0.025, DADO + 0.03), 0.05, 0.07, 12)
soup(mahogany_mat).rail((-4.5, REAR + 0.02, 0.08), (4.5, REAR + 0.02, 0.08), 0.04, 0.16, 12)
joinery((0, REAR, 0), (1, 0, 0), (0, 1, 0), [-4.50, -3.56], [(0.25, 0.90)], mahogany_mat, mahogany_mat)
joinery((0, REAR, 0), (1, 0, 0), (0, 1, 0), [-2.24 + k * 6.74 / 8 for k in range(9)], [(0.25, 0.90)], mahogany_mat, mahogany_mat)
# A watertight door behind the sitter's left shoulder.
block("Door coaming", (-2.9, REAR + 0.03, 1.04), (1.16, 0.06, 2.08), brass_mat, 0.02)
block("Watertight door", (-2.9, REAR + 0.06, 1.06), (0.94, 0.06, 1.88), iron_mat, 0.03)
for k in range(9):
    for x in (-3.31, -2.49):
        soup(brass_mat).stud((x, REAR + 0.09, 0.22 + k * 0.21), 0.02, (0, 1, 0))
for x in (-3.2, -3.0, -2.8, -2.6):
    for z in (0.18, 1.94):
        soup(brass_mat).stud((x, REAR + 0.09, z), 0.02, (0, 1, 0))
valve((-2.9, REAR + 0.09, 1.15), 0.20, TO_Y, 0.10)
for z in (0.55, 1.65):
    soup(brass_mat).box((-3.40, REAR + 0.08, z), (0.16, 0.05, 0.09))
    soup(iron_mat).box((-2.42, REAR + 0.10, z), (0.05, 0.05, 0.20))
# The ship's clock over the chesterfield and a board of gauges to starboard.
soup(brass_mat).hoop((0, REAR + 0.04, 2.18), 0.42, 0.05, TO_Y, 28, 6)
soup(dial_mat).spin((0, REAR, 2.18), [(0.385, 0.0), (0.385, 0.03), (0.30, 0.031), (0.15, 0.032), (0.002, 0.033)], 28, TO_Y)
for k in range(12):
    a = k * TAU / 12
    soup(ink_mat).box((0.33 * math.sin(a), REAR + 0.034, 2.18 + 0.33 * math.cos(a)), (0.03, 0.01, 0.07), Matrix.Rotation(-a, 3, "Y"))
soup(ink_mat).rod((0, REAR + 0.04, 2.18), (0.19, REAR + 0.04, 2.30), 0.014, 4)
soup(ink_mat).rod((0, REAR + 0.045, 2.18), (-0.10, REAR + 0.045, 2.47), 0.010, 4)
soup(brass_mat).spin((0, REAR + 0.03, 2.18), [(0.04, 0), (0.04, 0.03)], 8, TO_Y)
block("Gauge board", (2.9, REAR + 0.025, 1.78), (1.30, 0.05, 0.62), mahogany_mat, 0.012)
for k in range(3):
    x = 2.48 + k * 0.42
    gauge((x, REAR + 0.05, 1.82), 0.16, TO_Y, 0.4 + k * 1.1)
    soup(copper_mat).run([(x, REAR + 0.05, DADO + 0.07), (x, REAR + 0.05, 1.50)], 0.022, 6)
    valve((x, REAR + 0.05, 1.28), 0.07, TO_Y, 0.07)
for x in (-1.75, 1.75):
    sconce((x, REAR, 1.98), (0, 1, 0))

# --- Port side: the chart cabinet, a pipe manifold and the library ---------------------------
room("West wall | deep sea chart cabinet")
for k in range(4):
    y = 1.84 + k * 0.68
    block("Chart cabinet", (-4.14, y, 0.53), (0.70, 0.66, 0.94), mahogany_mat, 0.012)
    for row in range(5):
        z = 0.20 + row * 0.165
        soup(mahogany_mat).box((-3.782, y, z), (0.02, 0.60, 0.14))
        for s in (-1, 1):
            soup(brass_mat).spin((-3.772, y + s * 0.17, z), [(0.012, 0), (0.012, 0.02), (0.022, 0.03), (0.018, 0.04)], 6, TO_X)
block("Chart cabinet plinth", (-4.14, 2.86, 0.035), (0.66, 2.70, 0.07), iron_mat)
block("Chart cabinet top", (-4.12, 2.86, 1.02), (0.78, 2.80, 0.045), mahogany_mat, 0.012)
TOP = 1.043
# The globe in its brass meridian.
lathe("Globe stand", (-4.08, 2.16, TOP), [(0.17, 0), (0.17, 0.02), (0.05, 0.05), (0.03, 0.10), (0.045, 0.13), (0.02, 0.16)], brass_mat, 16)
soup(globe_mat).ball((-4.08, 2.16, TOP + 0.45), 0.27, 16, 10)
for a, b, size in [(0.5, 0.3, 0.11), (1.2, -0.2, 0.09), (5.6, 0.5, 0.12), (4.9, -0.1, 0.08), (2.6, 0.4, 0.10), (3.4, -0.5, 0.07)]:
    centre = Vector((math.cos(a) * math.cos(b), math.sin(a) * math.cos(b), math.sin(b)))
    soup(land_mat).spin(Vector((-4.08, 2.16, TOP + 0.45)) + centre * 0.262, [(size, 0), (size * 0.6, 0.012)], 7, centre.to_track_quat("Z", "Y").to_matrix())
soup(brass_mat).hoop((-4.08, 2.16, TOP + 0.45), 0.30, 0.012, TO_Y @ Matrix.Rotation(0.5, 3, "Y"), 28, 5)
soup(brass_mat).hoop((-4.08, 2.16, TOP + 0.16), 0.30, 0.012, UP, 28, 5)
for a in (0.5, 0.5 + math.pi):
    soup(brass_mat).rod((-4.08 + 0.30 * math.cos(a), 2.16 + 0.30 * math.sin(a), TOP + 0.16), (-4.08 + 0.10 * math.cos(a), 2.16 + 0.10 * math.sin(a), TOP + 0.02), 0.012, 5)
# The diving helmet on its corselet.
helm = Vector((-4.06, 3.02, TOP))
lathe("Helmet corselet", helm, [(0.25, 0), (0.26, 0.03), (0.24, 0.08), (0.17, 0.15), (0.16, 0.19), (0.17, 0.20)], copper_mat, 16)
soup(copper_mat).ball(helm + Vector((0, 0, 0.36)), 0.20, 14, 8)
for turn, at in ((TO_X, (0.17, 0, 0.36)), (TO_Y, (0, 0.17, 0.37)), (TO_BACK, (0, -0.17, 0.37)), (UP, (0.03, 0, 0.53))):
    soup(brass_mat).spin(helm + Vector(at), [(0.085, 0), (0.085, 0.05), (0.07, 0.055)], 10, turn)
    soup(glass_mat).spin(helm + Vector(at), [(0.068, 0.05), (0.068, 0.058)], 10, turn)
for k in range(8):
    a = k * TAU / 8
    soup(brass_mat).stud(helm + Vector((0.22 * math.cos(a), 0.22 * math.sin(a), 0.105)), 0.022, (math.cos(a), math.sin(a), 1.5))
# Specimens in spirit.
for y, r, h in ((3.62, 0.075, 0.30), (3.84, 0.06, 0.22), (4.03, 0.085, 0.36)):
    soup(specimen_mat).spin((-4.10, y, TOP), [(r, 0), (r, h)], 10)
    soup(brass_mat).spin((-4.10, y, TOP + h), [(r + 0.008, 0), (r + 0.008, 0.03), (r * 0.4, 0.045)], 10)
glow("Specimen glow", (-3.85, 3.83, TOP + 0.25), 5, (0.35, 1.0, 0.55), 0.1)
# A framed chart of soundings above the cabinet, lit by its own picture lamp.
block("Chart frame", (-4.46, 2.86, 1.80), (0.05, 1.56, 0.86), mahogany_mat, 0.012)
block("Sea chart", (-4.43, 2.86, 1.80), (0.012, 1.40, 0.70), parchment_mat)
for k in range(7):
    soup(ink_mat).box((-4.42, 2.26 + k * 0.2, 1.80), (0.004, 0.006, 0.70))
for k in range(4):
    soup(ink_mat).box((-4.42, 2.86, 1.52 + k * 0.187), (0.004, 1.40, 0.006))
soup(globe_mat).spin((-4.425, 2.55, 1.86), [(0.20, 0), (0.20, 0.004)], 9, TO_X)
soup(globe_mat).spin((-4.425, 3.22, 1.70), [(0.13, 0), (0.13, 0.004)], 7, TO_X)

# Three risers with their valves and gauges between the second pair of pilasters.
for k in range(3):
    y = -0.02 + k * 0.38
    soup(copper_mat).run([(-4.38, y, z * 0.47) for z in range(6)], 0.045, 8)
    for z in (0.35, 1.02, 2.10):
        soup(brass_mat).spin((-4.38, y, z), [(0.07, 0), (0.07, 0.05)], 8)
    valve((-4.34, y, 1.36 + 0.02 * k), 0.12, TO_X)
    gauge((-4.44, y, 1.78), 0.13, TO_X, 0.7 + k * 0.9)
# The library fills the bay beside the sitter.
for z in (0.05, 0.50, 0.90, 1.30, 1.70, 2.12):
    block("Bookcase shelf", (-4.30, -1.42, z), (0.40, 1.44, 0.04), mahogany_mat)
for y in (-2.14, -0.70):
    soup(mahogany_mat).post((-4.30, y, 1.07), (0.40, 0.05, 2.14), 5)
soup(mahogany_mat).box((-4.27, -1.42, 2.18), (0.46, 1.54, 0.08))
for z in (0.07, 0.52, 0.92, 1.32, 1.72):
    y = -2.10
    while y < -0.80:
        thick, tall = rng.uniform(0.035, 0.075), rng.uniform(0.24, 0.34)
        soup(rng.choice(books)).box((-4.24 - rng.uniform(0, 0.03), y + thick / 2, z + tall / 2), (0.24, thick - 0.004, tall))
        y += thick

# --- Starboard: the sideboard under the planter and the jug -----------------------------------
room("East wall | herbalist sideboard")
adopt_planter()
for k in range(3):
    y = 2.76 + k * 0.68
    block("Sideboard", (4.12, y, 0.61), (0.72, 0.66, 0.95), mahogany_mat, 0.012)
    soup(mahogany_mat).box((3.752, y, 0.50), (0.02, 0.58, 0.62))
    soup(mahogany_mat).box((3.742, y, 0.50), (0.02, 0.42, 0.46))
    soup(mahogany_mat).box((3.752, y, 0.96), (0.02, 0.58, 0.17))
    soup(brass_mat).spin((3.742, y, 0.96), [(0.012, 0), (0.012, 0.02), (0.026, 0.035), (0.02, 0.045)], 8, TO_PORT)
    soup(brass_mat).spin((3.732, y + 0.17, 0.52), [(0.012, 0), (0.012, 0.02), (0.022, 0.03)], 6, TO_PORT)
for y in (2.50, 3.44, 4.38):
    for x in (3.84, 4.38):
        lathe("Sideboard foot", (x, y, 0), [(0.035, 0), (0.06, 0.03), (0.06, 0.08), (0.04, 0.14)], mahogany_mat, 10)
block("Sideboard top", (4.10, 3.44, BENCH - 0.022), (0.80, 2.14, 0.045), mahogany_mat, 0.012)
# A low brass gallery rail guards the back and ends of the top.
soup(brass_mat).run([(4.14, 2.42, BENCH + 0.07), (4.44, 2.42, BENCH + 0.07), (4.44, 4.46, BENCH + 0.07), (4.14, 4.46, BENCH + 0.07)], 0.01, 5)
for at in [(4.14, 2.42), (4.44, 2.42), (4.44, 2.93), (4.44, 3.44), (4.44, 3.95), (4.44, 4.46), (4.14, 4.46)]:
    soup(brass_mat).rod((at[0], at[1], BENCH), (at[0], at[1], BENCH + 0.07), 0.008, 5)
# A table gas lamp and a specimen under the lamp.
lathe("Table lamp", (4.14, 2.62, BENCH), [(0.085, 0), (0.085, 0.015), (0.03, 0.04), (0.022, 0.12), (0.05, 0.15), (0.055, 0.19), (0.03, 0.21)], brass_mat, 12)
soup(flame_mat).spin((4.14, 2.62, BENCH + 0.21), [(0.03, 0), (0.06, 0.06), (0.06, 0.14), (0.035, 0.24)], 10)
glow("Table lamp light", (3.90, 2.62, BENCH + 0.42), 12, (1.0, 0.62, 0.28), 0.1)
soup(specimen_mat).spin((4.22, 4.28, BENCH), [(0.06, 0), (0.06, 0.24)], 10)
soup(brass_mat).spin((4.22, 4.28, BENCH + 0.24), [(0.068, 0), (0.068, 0.03), (0.025, 0.045)], 10)
# The fathometer on the wall of the aft bay, with its feed pipes.
gauge((4.44, -1.40, 1.80), 0.30, TO_PORT, 2.2)
for y in (-1.62, -1.18):
    soup(copper_mat).run([(4.42, y, z * 0.5) for z in range(4)], 0.035, 8)
    soup(brass_mat).spin((4.42, y, 1.1), [(0.055, 0), (0.055, 0.05)], 8)
valve((4.38, -1.62, 1.30), 0.10, TO_PORT)

# --- Where the hearth stood: the engine-order telegraph ---------------------------------------
room("Kettle")
STAND = Vector((3.96, 0.94, 0))
lathe("Telegraph pedestal", STAND, [(0.21, 0), (0.21, 0.04), (0.14, 0.08), (0.08, 0.15), (0.06, 0.52), (0.09, 0.57), (0.06, 0.63), (0.07, 0.92), (0.13, 0.99)], brass_mat, 20)
HEAD = STAND + Vector((0, 0, 1.25))
drum = soup(brass_mat)
drum.spin(HEAD - Vector((0.12, 0, 0)), [(0.25, 0), (0.28, 0.02), (0.28, 0.22), (0.25, 0.24)], 24, TO_X)
for sign in (-1, 1):
    turn = TO_X if sign > 0 else TO_PORT
    soup(dial_mat).spin(HEAD + Vector((sign * 0.12, 0, 0)), [(0.235, 0.0), (0.235, 0.008)], 24, turn)
    for k in range(10):
        a = math.radians(-162 + k * 36)
        soup(ink_mat).box(HEAD + Vector((sign * 0.13, 0.235 * 0.82 * math.sin(a), 0.235 * 0.82 * math.cos(a))), (0.006, 0.018, 0.08), Matrix.Rotation(a, 3, "X"))
    # Order lever with its turned grip, and the answering pointer.
    lever = Vector((sign * 0.155, -0.36 * math.sin(0.7), 0.36 * math.cos(0.7)))
    drum.rod(HEAD + Vector((sign * 0.155, 0, 0)), HEAD + lever, 0.016, 6)
    soup(mahogany_mat).spin(HEAD + lever + Vector((sign * 0.01, 0, 0)), [(0.02, 0), (0.028, 0.03), (0.022, 0.09), (0.012, 0.10)], 8, turn)
    soup(ink_mat).rod(HEAD + Vector((sign * 0.135, 0, 0)), HEAD + Vector((sign * 0.135, 0.19 * math.sin(1.9), 0.19 * math.cos(1.9))), 0.012, 4)
    drum.spin(HEAD + Vector((sign * 0.125, 0, 0)), [(0.05, 0), (0.05, 0.035), (0.03, 0.045)], 10, turn)
glow("Telegraph dial light", (3.50, 0.94, 1.45), 4, (1.0, 0.75, 0.45), 0.1)

# --- The sitter's chesterfield: rolled arms, a deep-buttoned back, brass nail heads ------------
room("South wall | deep sea chesterfield")
for x in (-1.36, 1.36):
    for y in (-2.20, -1.56):
        lathe("Chesterfield foot", (x, y, 0), [(0.03, 0), (0.055, 0.02), (0.055, 0.06), (0.04, 0.09)], mahogany_mat, 10)
block("Chesterfield base", (0, -1.83, 0.19), (2.38, 0.90, 0.22), leather_mat, 0.03)
for x in (-0.78, 0, 0.78):
    block("Seat cushion", (x, -1.76, 0.375), (0.77, 0.75, 0.15), leather_mat, 0.045)
block("Chesterfield back", (0, -2.19, 0.60), (2.96, 0.18, 0.66), leather_mat, 0.03)
tufts = soup(leather_mat)
ARM_FRONT = -1.475
for sign in (-1, 1):
    # The arms stop short of the seat front, clear of the crystal ball's stand.
    block("Chesterfield arm", (sign * 1.335, -1.875, 0.39), (0.29, 0.80, 0.62), leather_mat, 0.03)
    tufts.rod((sign * 1.33, -2.27, 0.70), (sign * 1.33, ARM_FRONT, 0.70), 0.165, 14)
    soup(mahogany_mat).spin((sign * 1.33, ARM_FRONT, 0.70), [(0.05, 0), (0.05, 0.012), (0.02, 0.02)], 10, TO_BACK)
    for k in range(12):
        a = k * TAU / 12
        soup(brass_mat).stud((sign * 1.33 + 0.13 * math.cos(a), ARM_FRONT, 0.70 + 0.13 * math.sin(a)), 0.014, (0, 1, 0))
tufts.rod((-1.48, -2.17, 0.98), (1.48, -2.17, 0.98), 0.135, 14)
PITCH_X, PITCH_Z = 0.26, 0.25


def tufted(u, v):
    x, z = -1.17 + 2.34 * u, 0.45 + 0.50 * v
    a, b = x / PITCH_X, (z - 0.45) / PITCH_Z
    return (x, -2.10 + 0.065 * math.sqrt(abs(math.sin(math.pi * (a + b)) * math.sin(math.pi * (a - b)))), z)


verts = [tufted(i / 36, j / 8) for j in range(9) for i in range(37)]
faces = [(j * 37 + i, j * 37 + i + 1, (j + 1) * 37 + i + 1, (j + 1) * 37 + i) for j in range(8) for i in range(36)]
face(mesh("Buttoned back", verts, faces, leather_mat), lambda c: EYE)
for m in range(-10, 11):
    for n in range(-10, 11):
        x, z = PITCH_X * (m + n) / 2, 0.45 + PITCH_Z * (m - n) / 2
        if abs(x) < 1.15 and 0.5 < z < 0.92:
            soup(brass_mat).stud((x, -2.10, z), 0.016, (0, 1, 0))
for k in range(39):
    soup(brass_mat).stud((-1.14 + k * 0.06, -1.38, 0.105), 0.012, (0, 1, 0))

# --- Light for the bake ------------------------------------------------------------------------
room(None)
# The water's light comes in level through the great window and falls off down the carpet.
window_light("Sea light", (0, FRONT - 0.3, WINDOW_Z), (4.6, 2.8), 210, (0.22, 0.80, 0.72), (math.radians(-84), 0, 0))
for sign in (-1, 1):
    glow("Porthole light", (sign * 3.5, FRONT - 0.4, PORT_Z), 22, (0.22, 0.80, 0.72), 0.3)

finish("deep_sea")
