"""Captain's-cabin skin of the attic: the great cabin at the stern of an 18th-century ship.

The side walls are the timber hull leaning inward under its tumblehome, with heavy frames and
hanging knees carrying cambered deck beams. The forward wall of the room is the ship's stern: a
band of small-paned windows canted outward between gilded pilasters, with a quarter-gallery light
on either side, all open to the sunset. A cushioned chest settle seats the sitter; a chart table,
sea chests, a peg rail with cutlass and tricorn stand to port; a housed cannon and the locker
under the planter and jug to starboard. Run through bake_skin.py.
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
rng = random.Random(5)

DECK_HEAD, CAMBER, BEAM_DEPTH = 3.60, 0.14, 0.26
FRAMES = [REAR + 0.45 + k * 0.9 for k in range(8)]
SILL, HEAD = 0.42, 3.10
STERN_HALF = 2.58
SUNSET = (1.0, 0.66, 0.36)
LANTERN = (1.0, 0.56, 0.20)

begin((0.02, 0.012, 0.01))

hull_mat = material("Hull planking", (0.50, 0.34, 0.20))
head_mat = material("Deck head", (0.42, 0.29, 0.17))
frame_mat = material("Ship frame", (0.30, 0.19, 0.10))
deck_mat = material("Deck planking", (0.62, 0.48, 0.30))
cloth_mat = material("Painted floorcloth", (0.60, 0.56, 0.44))
edge_mat = material("Floorcloth border", (0.08, 0.14, 0.12))
stern_mat = material("Stern paint", (0.10, 0.18, 0.34))
gilt_mat = material("Gilt carving", (0.85, 0.62, 0.20))
panel_mat = material("Bulkhead panel", (0.44, 0.28, 0.14))
shadow_mat = material("Panel shadow", (0.05, 0.03, 0.02))
bolster_mat = material("Bolster cloth", (0.42, 0.30, 0.12))
cloak_mat = material("Boat cloak", (0.07, 0.09, 0.16))
canvas_mat = material("Cot canvas", (0.62, 0.56, 0.42))
blanket_mat = material("Cot blanket", (0.12, 0.17, 0.32))
lanyard_mat = material("Cot lanyard", (0.34, 0.27, 0.16))
field_mat = material("Panel field", (0.46, 0.58, 0.52))
sash_mat = material("Sash bars", (0.12, 0.08, 0.05))
oak_mat = material("Cabin oak", (0.44, 0.28, 0.14))
cushion_mat = material("Crimson cushion", (0.50, 0.07, 0.08))
horn_mat = material("Lantern horn", (1.0, 0.62, 0.24), glow=3.0)
brass_mat = material("Cabin brass", (0.74, 0.54, 0.20))
gun_mat = material("Gun iron", (0.07, 0.07, 0.08))
strap_mat = material("Strap iron", (0.06, 0.06, 0.06))
carriage_mat = material("Carriage paint", (0.50, 0.13, 0.07))
rope_mat = material("Hemp rope", (0.62, 0.50, 0.30))
paper_mat = material("Chart paper", (0.80, 0.72, 0.52))
ink_mat = material("Chart ink", (0.16, 0.10, 0.06))
felt_mat = material("Tricorn felt", (0.03, 0.03, 0.04))
steel_mat = material("Blade steel", (0.62, 0.64, 0.66))
bottle_mat = material("Bottle glass", (0.05, 0.16, 0.08))
pewter_mat = material("Pewter", (0.50, 0.51, 0.53))
candle_mat = material("Tallow candle", (0.86, 0.80, 0.62))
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
        self.add(verts, faces, sides > 4)
        self.add(verts[:sides], [tuple(reversed(range(sides)))])
        self.add(verts[-sides:], [tuple(range(sides))])

    def ball(self, at, radius, sides=10, rings=6):
        self.spin(at, [(max(radius * math.sin(math.pi * k / rings), 0.001), -radius * math.cos(math.pi * k / rings)) for k in range(rings + 1)], sides)

    def hoop(self, at, major, minor, turn=UP, sides=16, around=5):
        at = Vector(at)
        verts = [at + turn @ Vector(((major + minor * math.cos(j * TAU / around)) * math.cos(i * TAU / sides),
                                     (major + minor * math.cos(j * TAU / around)) * math.sin(i * TAU / sides), minor * math.sin(j * TAU / around)))
                 for i in range(sides) for j in range(around)]
        faces = [(i * around + j, ((i + 1) % sides) * around + j, ((i + 1) % sides) * around + (j + 1) % around, i * around + (j + 1) % around)
                 for i in range(sides) for j in range(around)]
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


def hull(z):
    """Half breadth of the cabin at a height: the sides fall inward as they rise."""
    return HALF - 0.5 * (max(z, 0.0) / DECK_HEAD) ** 1.8


def overhead(x):
    """Underside of the deck planking: the deck is cambered to shed water."""
    return DECK_HEAD + CAMBER * (1 - (x / 4.0) ** 2)


def cant(z):
    """Where the stern lights stand along Y at a height: they rake aft toward the top."""
    return FRONT + 0.05 + 0.095 * (z - SILL) / (HEAD - SILL)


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


def solid(obj):
    """Wind a closed piece outward whichever way its contour ran."""
    bpy.ops.object.select_all(action="DESELECT")
    bpy.context.view_layer.objects.active = obj
    obj.select_set(True)
    bpy.ops.object.mode_set(mode="EDIT")
    bpy.ops.mesh.select_all(action="SELECT")
    bpy.ops.mesh.normals_make_consistent(inside=False)
    bpy.ops.object.mode_set(mode="OBJECT")
    obj.select_set(False)
    return obj


def plate(name, contour, x_from, x_to, mat):
    """A flat piece lying against the hull: a (y, z) contour with a little thickness in X."""
    count = len(contour)
    verts = [(x, y, z) for x in (x_from, x_to) for y, z in contour]
    faces = [tuple(range(count)), tuple(reversed(range(count, count * 2)))]
    faces.extend((i, count + i, count + (i + 1) % count, (i + 1) % count) for i in range(count))
    return solid(mesh(name, verts, faces, mat))


def ribbon(name, outer, inner, y, width, mat):
    """A timber following a curve across the ship: the face toward the cabin and both sides,
    in one piece so no length of it hides another from the baked light."""
    count = len(outer)
    verts = [(x, y + s * width / 2, z) for row in (outer, inner) for s in (-1, 1) for x, z in row]
    at = lambda row, side, i: (row * 2 + side) * count + i
    faces = []
    for i in range(count - 1):
        faces.append((at(1, 0, i), at(1, 0, i + 1), at(1, 1, i + 1), at(1, 1, i)))
        for side in (0, 1):
            faces.append((at(0, side, i), at(0, side, i + 1), at(1, side, i + 1), at(1, side, i)))
    obj = mesh(name, verts, faces, mat)
    for poly in obj.data.polygons:
        toward = Vector((0, poly.center.y, 1.5)) - poly.center if abs(poly.normal.y) < 0.5 else Vector((0, poly.center.y - y, 0))
        if poly.normal.dot(toward) < 0:
            poly.flip()
    return obj


def chest(at, size, straps):
    """A sea chest: its long side along Y, iron straps over the lid and rope beckets at the ends."""
    x, y, z = at
    block("Sea chest", (x, y, z + size[2] * 0.42), (size[0], size[1], size[2] * 0.84), oak_mat, 0.012)
    block("Sea chest lid", (x, y, z + size[2] * 0.92), (size[0] + 0.03, size[1] + 0.03, size[2] * 0.16), oak_mat, 0.02)
    for s in straps:
        soup(strap_mat).box((x, y + s, z + size[2] * 0.5), (size[0] + 0.02, 0.05, size[2] + 0.012))
    for end in (-1, 1):
        soup(oak_mat).box((x, y + end * (size[1] / 2 + 0.02), z + size[2] * 0.55), (0.22, 0.04, 0.07))
        soup(rope_mat).hoop((x, y + end * (size[1] / 2 + 0.045), z + size[2] * 0.42), 0.075, 0.014, TO_Y, 12, 5)


# --- Hull sides, frames, knees and deck beams ---------------------------------------------------
room("Fabric | captain's cabin hull")
stations = [REAR - 0.1 + k * (FRONT - REAR + 0.3) / 18 for k in range(19)]
for sign in (-1, 1):
    sweep("Hull planking", [(sign * hull(k * DECK_HEAD / 9 * 1.03), k * DECK_HEAD / 9 * 1.03) for k in range(10)], stations, hull_mat)
sweep("Deck head", [(-4.3 + k * 8.6 / 14, overhead(-4.3 + k * 8.6 / 14)) for k in range(15)], stations, head_mat, 1.0)
timber = soup(frame_mat)
for y in FRAMES:
    for sign in (-1, 1):
        # A frame climbs the side; a hanging knee ties it to the beam overhead.
        heights = [k * 3.5 / 9 for k in range(10)]
        ribbon("Ship frame", [(sign * hull(z), z) for z in heights], [(sign * (hull(z) - 0.15), z) for z in heights], y, 0.17, frame_mat)
        post = lambda z: sign * (hull(z) - 0.145)
        corner, arm, foot = (post(3.38), 3.40), (sign * 3.34, overhead(3.34) - BEAM_DEPTH + 0.02), (post(2.50), 2.50)
        curve = []
        for k in range(1, 6):
            t = k / 6
            cx, cz = corner[0] - sign * 0.16, corner[1] - 0.20
            curve.append(((1 - t) ** 2 * arm[0] + 2 * t * (1 - t) * cx + t * t * foot[0], (1 - t) ** 2 * (arm[1] - 0.10) + 2 * t * (1 - t) * cz + t * t * foot[1]))
        solid(prism("Hanging knee", [corner, arm, (arm[0], arm[1] - 0.10)] + curve + [foot], y - 0.07, y + 0.07, frame_mat))
        soup(strap_mat).stud((sign * 3.52, y - 0.072, 3.30), 0.02, (0, -1, 0))
        soup(strap_mat).stud((post(2.75) - sign * 0.06, y - 0.072, 2.80), 0.02, (0, -1, 0))
    spans = [-4.1 + k * 8.2 / 12 for k in range(13)]
    ribbon("Deck beam", [(x, overhead(x) + 0.02) for x in spans], [(x, overhead(x) - BEAM_DEPTH) for x in spans], y, 0.20, frame_mat)
for sign in (-1, 1):
    # The clamp under the beam ends, a thick strake at the waterway, and the spirketting between.
    timber.rail((sign * (hull(3.28) - 0.09), REAR, 3.28), (sign * (hull(3.28) - 0.09), FRONT, 3.28), 0.10, 0.20, 12)
    timber.rail((sign * (hull(0.10) - 0.05), REAR, 0.10), (sign * (hull(0.10) - 0.05), FRONT, 0.10), 0.10, 0.20, 12)
    timber.rail((sign * 2.72, REAR, overhead(2.72) - 0.08), (sign * 2.72, FRONT, overhead(2.72) - 0.08), 0.14, 0.16, 12)

room("Fabric | captain's cabin deck")
sheet("Deck planking", (-4.7, REAR - 0.2, 0), (9.4, 0, 0), (0, FRONT - REAR + 0.4, 0), deck_mat, 0.5, (0, 1, 3))
sheet("Painted floorcloth", (-1.94, -1.11, 0.012), (3.88, 0, 0), (0, 5.55, 0), cloth_mat, 0.5, (0, 1, 3))
for sign in (-1, 1):
    soup(edge_mat).rail((sign * 1.94, -1.16, 0.014), (sign * 1.94, 4.49, 0.014), 0.10, 0.008, 12)
for y in (-1.11, 4.44):
    soup(edge_mat).rail((-1.99, y, 0.014), (1.99, y, 0.014), 0.10, 0.008, 8)

# --- The stern: a band of lights between pilasters, and the quarter lights ----------------------
room("Fabric | captain's cabin stern")
stern = slab("Stern transom", FRONT, FRONT + 0.17, stern_mat)
cut(stern, prism("Stern lights cut", [(-STERN_HALF, SILL), (STERN_HALF, SILL), (STERN_HALF, HEAD), (-STERN_HALF, HEAD)], FRONT - 0.5, FRONT + 0.7, stern_mat))
sleeve("Stern lights reveal", [(-STERN_HALF, SILL), (STERN_HALF, SILL), (STERN_HALF, HEAD), (-STERN_HALF, HEAD)], FRONT, FRONT + 0.17, sash_mat)
QUARTER_Z, QUARTER_W, QUARTER_SPRING = 1.12, 0.40, 2.22
bars, gilt, paint = soup(sash_mat), soup(gilt_mat), soup(stern_mat)
for sign in (-1, 1):
    cx = sign * 3.5
    arch = [(cx - QUARTER_W, QUARTER_Z), (cx + QUARTER_W, QUARTER_Z)] + [(cx + QUARTER_W * math.cos(k * math.pi / 14), QUARTER_SPRING + QUARTER_W * math.sin(k * math.pi / 14)) for k in range(15)]
    cut(stern, prism("Quarter light cut", arch, FRONT - 0.5, FRONT + 0.7, stern_mat))
    sleeve("Quarter light reveal", arch, FRONT, FRONT + 0.37, sash_mat)
    # Sash bars, a gilt architrave and a keystone.
    for dx in (-QUARTER_W / 3, QUARTER_W / 3):
        bars.strut((cx + dx, FRONT + 0.04, QUARTER_Z), (cx + dx, FRONT + 0.04, QUARTER_SPRING + QUARTER_W * 0.94), 0.028, 0.028)
    for k in range(1, 5):
        z = QUARTER_Z + k * 0.275
        bars.strut((cx - QUARTER_W, FRONT + 0.04, z), (cx + QUARTER_W, FRONT + 0.04, z), 0.028, 0.028)
    outer = [(cx - QUARTER_W - 0.07, QUARTER_Z - 0.07), (cx + QUARTER_W + 0.07, QUARTER_Z - 0.07)] + \
            [(cx + (QUARTER_W + 0.07) * math.cos(k * math.pi / 14), QUARTER_SPRING + (QUARTER_W + 0.07) * math.sin(k * math.pi / 14)) for k in range(15)]
    for a, b in zip(outer, outer[1:] + outer[:1]):
        gilt.strut((a[0], FRONT - 0.02, a[1]), (b[0], FRONT - 0.02, b[1]), 0.06, 0.05)
    gilt.box((cx, FRONT - 0.035, QUARTER_SPRING + QUARTER_W + 0.10), (0.12, 0.07, 0.16))
    gilt.box((cx, FRONT - 0.03, QUARTER_Z - 0.13), (QUARTER_W * 2 + 0.30, 0.08, 0.06))
# Sash bars across the whole band: three panes to a bay, nine tiers.
BAY = STERN_HALF * 2 / 5
for k in range(16):
    x = -STERN_HALF + k * BAY / 3
    if k % 3:
        bars.strut((x, cant(SILL), SILL), (x, cant(HEAD), HEAD), 0.026, 0.026)
for k in range(1, 9):
    z = SILL + k * (HEAD - SILL) / 9
    bars.strut((-STERN_HALF, cant(z), z), (STERN_HALF, cant(z), z), 0.026, 0.026)
# Carved pilasters stand between the bays and at the ends, raked with the lights.
for k in range(6):
    x = -STERN_HALF + k * BAY
    lean = lambda z: cant(z) - 0.055
    soup(oak_mat).strut((x, lean(SILL - 0.10), SILL - 0.10), (x, lean(HEAD + 0.06), HEAD + 0.06), 0.17, 0.11, 6)
    gilt.box((x, lean(HEAD - 0.02) - 0.01, HEAD - 0.02), (0.25, 0.14, 0.11))
    gilt.box((x, lean(HEAD - 0.12) - 0.005, HEAD - 0.12), (0.20, 0.12, 0.05))
    gilt.box((x, lean(SILL + 0.05) - 0.01, SILL + 0.05), (0.24, 0.14, 0.13))
    for j in range(5):
        z = SILL + 0.50 + j * 0.44
        gilt.stud((x, lean(z) - 0.055, z), 0.055, (0, -1, 0))
        gilt.box((x, lean(z + 0.22) - 0.05, z + 0.22), (0.035, 0.02, 0.24))
    # A shallow carved arch heads every bay.
    if k < 5:
        x0, x1 = x + 0.085, x + BAY - 0.085
        rise = [(x0 + (x1 - x0) * j / 8, HEAD - 0.26 + 0.20 * math.sin(math.pi * j / 8)) for j in range(9)]
        solid(prism("Light head", [(x1, HEAD + 0.02), (x0, HEAD + 0.02)] + rise, cant(HEAD) - 0.085, cant(HEAD) - 0.045, stern_mat))
        for a, b in zip(rise, rise[1:]):
            gilt.strut((a[0], cant(HEAD) - 0.09, a[1] + 0.012), (b[0], cant(HEAD) - 0.09, b[1] + 0.012), 0.03, 0.02)
# The sill rail and the carved frieze above the lights.
gilt.strut((-2.80, FRONT - 0.03, SILL - 0.05), (2.80, FRONT - 0.03, SILL - 0.05), 0.07, 0.07, 10)
soup(oak_mat).strut((-2.84, FRONT - 0.035, SILL - 0.13), (2.84, FRONT - 0.035, SILL - 0.13), 0.10, 0.08, 10)
soup(oak_mat).strut((-2.84, FRONT - 0.02, HEAD + 0.15), (2.84, FRONT - 0.02, HEAD + 0.15), 0.20, 0.05, 10)
gilt.strut((-2.84, FRONT - 0.04, HEAD + 0.265), (2.84, FRONT - 0.04, HEAD + 0.265), 0.035, 0.05, 10)
gilt.strut((-2.84, FRONT - 0.04, HEAD + 0.045), (2.84, FRONT - 0.04, HEAD + 0.045), 0.03, 0.04, 10)
for k in range(21):
    x = -2.60 + k * 0.26
    gilt.spin((x, FRONT - 0.045, HEAD + 0.155), [(0.055, 0), (0.04, 0.02), (0.015, 0.03)], 8, TO_BACK)
    if k < 20:
        gilt.stud((x + 0.13, FRONT - 0.045, HEAD + 0.155), 0.025, (0, -1, 0))
# Raised panels in the transom under the lights, and gilt beading on the wing panels.
for k in range(8):
    x = -2.275 + k * 0.65
    paint.box((x, FRONT - 0.012, 0.16), (0.56, 0.024, 0.20))
for sign in (-1, 1):
    paint.box((sign * 3.5, FRONT - 0.012, 0.52), (0.90, 0.024, 0.70))
    for z in (0.15, 0.89):
        gilt.strut((sign * 3.03, FRONT - 0.028, z), (sign * 3.97, FRONT - 0.028, z), 0.02, 0.012)
    for x in (sign * 3.03, sign * 3.97):
        gilt.strut((x, FRONT - 0.028, 0.15), (x, FRONT - 0.028, 0.89), 0.02, 0.012)

# --- The forward bulkhead behind the sitter: framed oak panelling, a cased door, a chart --------
sheet("Bulkhead backing", (-4.7, REAR, 0), (9.4, 0, 0), (0, 0, 3.9), shadow_mat, 0.6, (0, 1, 1))
TIERS = [(0.26, 0.92), (1.10, 2.52), (2.68, 3.20)]
joinery((0, REAR, 0), (1, 0, 0), (0, 1, 0), [-4.50, -3.56], TIERS, frame_mat, panel_mat)
joinery((0, REAR, 0), (1, 0, 0), (0, 1, 0), [-2.24 + k * 6.74 / 8 for k in range(9)], TIERS, frame_mat, panel_mat)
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
# A chart of the ocean in a gilt frame over the settle.
block("Chart frame", (0, REAR + 0.065, 2.12), (1.56, 0.05, 1.04), gilt_mat, 0.012)
block("Wall chart", (0, REAR + 0.095, 2.12), (1.40, 0.012, 0.88), paper_mat)
for k in range(6):
    soup(ink_mat).box((-0.5 + k * 0.2, REAR + 0.103, 2.12), (0.005, 0.004, 0.88))
for k in range(4):
    soup(ink_mat).box((0, REAR + 0.103, 1.82 + k * 0.2), (1.40, 0.004, 0.005))
for a in range(8):
    t = a * math.pi / 8
    soup(ink_mat).box((0.38, REAR + 0.104, 2.30), (0.30, 0.004, 0.004), Matrix.Rotation(t, 3, "Y"))
soup(field_mat).spin((-0.30, REAR + 0.098, 2.02), [(0.24, 0), (0.24, 0.004)], 7, TO_Y)
soup(field_mat).spin((0.05, REAR + 0.098, 2.36), [(0.13, 0), (0.13, 0.004)], 5, TO_Y)
# Candle sconces either side of it.
for x in (-1.15, 1.15):
    brass.spin((x, REAR + 0.04, 1.95), [(0.07, 0), (0.07, 0.012), (0.02, 0.03)], 8, TO_Y)
    brass.run([(x, REAR + 0.04, 1.95), (x, REAR + 0.14, 1.90), (x, REAR + 0.14, 1.98)], 0.01, 5)
    brass.spin((x, REAR + 0.14, 1.98), [(0.02, 0), (0.05, 0.02), (0.05, 0.03)], 8)
    soup(candle_mat).spin((x, REAR + 0.14, 2.01), [(0.016, 0), (0.016, 0.13)], 6)
    soup(horn_mat).spin((x, REAR + 0.14, 2.14), [(0.006, 0), (0.016, 0.02), (0.004, 0.06)], 6)
    glow("Sconce light", (x, REAR + 0.42, 2.26), 12, LANTERN, 0.08)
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

lantern((0, FRAMES[0], 2.62), 0.52)
for sign in (-1, 1):
    lantern((sign * 3.62, FRAMES[4], 2.38), 0.60)
    lantern((sign * 3.62, FRAMES[1] if sign > 0 else FRAMES[0], 2.38), 0.60)

# --- Port side: the chart table, the peg rail, sea chests and stores ----------------------------
room("West wall | captain's cabin chart table")
TABLE = 0.80
brass = soup(brass_mat)
block("Chart table top", (-3.87, 2.60, TABLE - 0.025), (0.96, 1.90, 0.05), oak_mat, 0.012)
block("Chart table apron", (-3.87, 2.60, TABLE - 0.12), (0.84, 1.76, 0.14), oak_mat)
for y in (1.80, 3.40):
    for x in (-4.24, -3.50):
        lathe("Chart table leg", (x, y, 0), [(0.045, 0), (0.045, 0.06), (0.03, 0.10), (0.04, 0.30), (0.028, 0.36), (0.04, 0.58), (0.045, 0.62), (0.045, 0.68)], oak_mat, 8)
    soup(oak_mat).strut((-4.24, y, 0.14), (-3.50, y, 0.14), 0.04, 0.04)
soup(oak_mat).strut((-3.87, 1.80, 0.14), (-3.87, 3.40, 0.14), 0.04, 0.04, 3)
for y in (2.15, 3.05):
    soup(oak_mat).box((-3.445, y, TABLE - 0.12), (0.012, 0.70, 0.10))
    brass.hoop((-3.432, y, TABLE - 0.135), 0.03, 0.006, TO_X, 8, 4)
# The chart in use, pinned under dividers, with rolled charts, a sextant, ink and a candle.
soup(paper_mat).box((-3.84, 2.55, TABLE + 0.003), (0.74, 1.08, 0.006), Matrix.Rotation(0.06, 3, "Z"))
for k in range(5):
    soup(ink_mat).box((-3.84, 2.15 + k * 0.2, TABLE + 0.0075), (0.70, 0.004, 0.003), Matrix.Rotation(0.06, 3, "Z"))
for k in range(4):
    soup(ink_mat).box((-4.08 + k * 0.16, 2.55, TABLE + 0.0075), (0.004, 1.02, 0.003), Matrix.Rotation(0.06, 3, "Z"))
for a in range(6):
    soup(ink_mat).box((-3.74, 2.72, TABLE + 0.008), (0.26, 0.004, 0.003), Matrix.Rotation(a * math.pi / 6, 3, "Z"))
for at, turn, length in (((-4.16, 3.34, TABLE + 0.035), 0.15, 0.62), ((-4.08, 3.40, TABLE + 0.035), -0.1, 0.70), ((-4.12, 3.37, TABLE + 0.095), 0.02, 0.56)):
    way = Vector((math.cos(turn), math.sin(turn), 0)) * length / 2
    soup(paper_mat).rod(Vector(at) - way, Vector(at) + way, 0.035, 8)
    soup(cushion_mat).rod(Vector(at) - way * 0.12, Vector(at) + way * 0.12, 0.037, 8)
apex = Vector((-3.72, 2.30, TABLE + 0.19))
brass.rod(apex, (-3.78, 2.24, TABLE + 0.006), 0.007, 4, 0.002)
brass.rod(apex, (-3.66, 2.36, TABLE + 0.006), 0.007, 4, 0.002)
brass.ball(apex, 0.014, 6, 4)
# The sextant lies on its legs: frame, limb, index arm and telescope.
pivot = Vector((-3.62, 2.94, TABLE + 0.035))
limb = [pivot + Vector((0.30 * math.cos(a), 0.30 * math.sin(a), 0)) for a in (math.radians(d) for d in range(150, 211, 12))]
brass.run(limb, 0.009, 5)
brass.run([limb[0], pivot, limb[-1]], 0.008, 5)
brass.rod(pivot, limb[2] + (limb[2] - pivot) * 0.06, 0.007, 5)
brass.rod(pivot + Vector((-0.06, 0.07, 0.03)), pivot + Vector((-0.24, 0.10, 0.03)), 0.014, 6)
brass.box(pivot + Vector((-0.02, 0, 0.03)), (0.03, 0.05, 0.05))
soup(oak_mat).rod(pivot + Vector((-0.12, -0.03, -0.02)), pivot + Vector((-0.22, -0.05, -0.02)), 0.015, 6)
soup(strap_mat).spin((-3.58, 1.86, TABLE), [(0.04, 0), (0.045, 0.03), (0.025, 0.05)], 8)
soup(paper_mat).box((-3.58, 1.88, TABLE + 0.16), (0.012, 0.03, 0.26), Matrix.Rotation(0.5, 3, "X"))
brass.spin((-4.12, 1.90, TABLE), [(0.07, 0), (0.07, 0.012), (0.018, 0.03), (0.016, 0.10), (0.04, 0.12), (0.03, 0.13)], 10)
soup(candle_mat).spin((-4.12, 1.90, TABLE + 0.13), [(0.016, 0), (0.016, 0.15)], 6)
soup(horn_mat).spin((-4.12, 1.90, TABLE + 0.28), [(0.006, 0), (0.018, 0.02), (0.004, 0.07)], 6)
glow("Chart candle light", (-3.90, 1.98, TABLE + 0.50), 10, LANTERN, 0.06)
# The captain's hat lies on the far end of the chart: a round crown in a brim cocked up on three sides.
hat = Vector((-4.04, 2.56, TABLE + 0.008))
soup(felt_mat).spin(hat, [(0.21, 0.0), (0.21, 0.014)], 12)
soup(felt_mat).spin(hat, [(0.10, 0.0), (0.095, 0.075), (0.06, 0.105), (0.01, 0.112)], 10)
gilt = soup(gilt_mat)
for k in range(3):
    cock = Matrix.Rotation(math.radians(100 + 120 * k), 3, "Z") @ Matrix.Rotation(math.radians(-24), 3, "Y")
    spot = hat + Matrix.Rotation(math.radians(100 + 120 * k), 3, "Z") @ Vector((0.155, 0, 0.075))
    soup(felt_mat).box(spot, (0.03, 0.34, 0.14), cock)
    gilt.box(spot + cock @ Vector((0, 0, 0.075)), (0.036, 0.34, 0.024), cock)
gilt.stud(hat + Vector((-0.03, 0.115, 0.07)), 0.03, (-0.2, 1, 0.4))
# The peg rail on the frames: a boat cloak and the cutlass hang from it.
RAIL_Z = 1.96
rail_x = -(hull(RAIL_Z) - 0.165)
soup(oak_mat).rail((rail_x, FRAMES[3], RAIL_Z), (rail_x, FRAMES[4], RAIL_Z), 0.03, 0.11, 2)
for k in range(3):
    y = FRAMES[3] + 0.20 + k * 0.25
    soup(oak_mat).rod((rail_x, y, RAIL_Z), (rail_x + 0.10, y, RAIL_Z + 0.025), 0.013, 6)
peg = Vector((rail_x + 0.13, FRAMES[3] + 0.26, RAIL_Z + 0.02))
flat = Matrix.Diagonal((0.42, 1.0, 1.0))
soup(cloak_mat).spin(peg, [(0.25, -1.02), (0.23, -0.70), (0.19, -0.42), (0.15, -0.20), (0.07, -0.05), (0.03, 0.0)], 9, flat)
soup(cushion_mat).spin(peg + Vector((0.01, 0, -0.16)), [(0.155, 0.0), (0.10, 0.10), (0.06, 0.15)], 9, flat)
gilt.stud(peg + Vector((0.065, 0.0, -0.17)), 0.022, (1, 0, 0))
# The cutlass hangs hilt up, its blade a shallow curve.
hilt = Vector((rail_x + 0.045, FRAMES[3] + 0.70, RAIL_Z - 0.06))
back, edge = [], []
for k in range(9):
    t = k / 8
    a = math.radians(-100 + 22 * t)
    along = Vector((0, math.cos(a), math.sin(a)))
    centre = hilt + Vector((0, -0.04 + 0.72 * t * math.cos(math.radians(-96)) + 0.10 * t * t, 0.72 * t * math.sin(math.radians(-96))))
    width = 0.034 * (1 - t ** 3 * 0.9) + 0.004
    normal = Vector((0, -along.z, along.y))
    back.append(centre + normal * width)
    edge.append(centre - normal * width)
plate("Cutlass blade", [(p.y, p.z) for p in back] + [(p.y, p.z) for p in reversed(edge)], hilt.x - 0.004, hilt.x + 0.004, steel_mat)
brass.rod(hilt + Vector((0, -0.045, 0.0)), hilt + Vector((0, -0.03, 0.14)), 0.016, 6)
brass.spin(hilt + Vector((0, -0.045, -0.01)), [(0.055, 0), (0.06, 0.012), (0.02, 0.02)], 8)
brass.run([hilt + Vector((0, 0.01, 0.0)), hilt + Vector((0, 0.05, 0.07)), hilt + Vector((0, -0.01, 0.145)), hilt + Vector((0, -0.03, 0.14))], 0.008, 5)
# Sea chests by the bulkhead, a coil of line on the nearer one, a keg beside them.
chest((-3.98, -1.62, 0.02), (0.62, 1.10, 0.50), (-0.36, 0.36))
chest((-4.02, -0.52, 0.02), (0.50, 0.80, 0.40), (-0.24, 0.24))
for k in range(4):
    soup(rope_mat).hoop((-3.98, -1.62, 0.555 + k * 0.045), 0.19 - 0.012 * k, 0.026, Matrix.Rotation(0.4 * k, 3, "Z"), 14, 5)
# The captain's cot is slung fore and aft from two beams by its clews, a blanket and pillow in it.
COT_X, COT_Z = -3.80, 0.95
block("Cot bottom", (COT_X, 0, COT_Z), (0.68, 1.74, 0.04), oak_mat)
for sign in (-1, 1):
    soup(canvas_mat).rail((COT_X + sign * 0.345, -0.86, COT_Z + 0.15), (COT_X + sign * 0.345, 0.86, COT_Z + 0.15), 0.03, 0.30, 4)
    soup(canvas_mat).rail((COT_X - 0.325, sign * 0.885, COT_Z + 0.15), (COT_X + 0.325, sign * 0.885, COT_Z + 0.15), 0.03, 0.30, 2)
    ring = Vector((COT_X, sign * 0.93, 2.02))
    for k in range(5):
        soup(lanyard_mat).rod((COT_X + (k - 2) * 0.155, sign * 0.885, COT_Z + 0.30), ring, 0.011, 4)
    soup(strap_mat).hoop(ring, 0.04, 0.012, TO_Y, 8, 4)
    hook = FRAMES[3] if sign > 0 else FRAMES[1]
    soup(lanyard_mat).rod(ring, (COT_X, hook, overhead(COT_X) - BEAM_DEPTH), 0.018, 5)
block("Cot blanket", (COT_X, -0.14, COT_Z + 0.10), (0.61, 1.36, 0.15), blanket_mat, 0.04)
block("Cot pillow", (COT_X, 0.66, COT_Z + 0.13), (0.50, 0.30, 0.12), canvas_mat, 0.045)
soup(cushion_mat).rail((COT_X - 0.31, -0.50, COT_Z + 0.18), (COT_X + 0.31, -0.50, COT_Z + 0.18), 0.10, 0.006, 2)
lathe("Water keg", (-3.92, 0.52, 0), [(0.17, 0), (0.205, 0.10), (0.225, 0.24), (0.225, 0.32), (0.205, 0.46), (0.17, 0.56), (0.15, 0.56), (0.15, 0.53)], oak_mat, 14)
for z, r in ((0.06, 0.196), (0.19, 0.224), (0.37, 0.224), (0.50, 0.196)):
    soup(strap_mat).spin((-3.92, 0.52, z), [(r, -0.02), (r, 0.02)], 14)

# --- Starboard: the locker under the planter and the jug -----------------------------------------
room("East wall | herbalist locker")
adopt_planter()
for k in range(3):
    y = 2.76 + k * 0.68
    block("Locker", (4.10, y, 0.55), (0.72, 0.66, 1.07), oak_mat, 0.012)
    soup(frame_mat).box((3.732, y, 0.56), (0.016, 0.54, 0.82))
    soup(oak_mat).box((3.722, y, 0.56), (0.012, 0.40, 0.66))
    soup(brass_mat).hoop((3.712, y + 0.20, 0.60), 0.035, 0.007, TO_X, 10, 4)
    soup(brass_mat).box((3.722, y + 0.20, 0.64), (0.012, 0.02, 0.03))
block("Locker top", (4.08, 3.44, BENCH - 0.022), (0.80, 2.14, 0.045), oak_mat, 0.012)
# A spyglass, a bottle and a pewter can share the top with the planter.
soup(brass_mat).rod((4.22, 2.46, BENCH + 0.035), (4.14, 2.68, BENCH + 0.035), 0.034, 8)
soup(oak_mat).rod((4.14, 2.68, BENCH + 0.032), (4.06, 2.90, BENCH + 0.032), 0.03, 8)
soup(brass_mat).rod((4.06, 2.90, BENCH + 0.028), (4.04, 2.955, BENCH + 0.028), 0.034, 8)
lathe("Rum bottle", (4.24, 4.30, BENCH), [(0.055, 0), (0.06, 0.02), (0.06, 0.14), (0.02, 0.21), (0.017, 0.29), (0.023, 0.30), (0.0, 0.30)], bottle_mat, 10)
lathe("Pewter can", (4.06, 4.36, BENCH), [(0.045, 0), (0.04, 0.10), (0.044, 0.11), (0.0, 0.10)], pewter_mat, 10)
soup(pewter_mat).hoop((4.06, 4.41, BENCH + 0.055), 0.03, 0.006, TO_X, 8, 4)

# --- Where the hearth stood: a gun housed fore and aft against the side --------------------------
room("Kettle")
GX, GY, BORE = 3.94, 0.94, 0.62
red, iron = soup(carriage_mat), soup(gun_mat)
for sign in (-1, 1):
    x = GX + sign * 0.25
    for length, low, high, shift in ((1.10, 0.20, 0.36, -0.22), (0.80, 0.36, 0.46, -0.07), (0.48, 0.46, 0.55, 0.09)):
        red.box((x, GY + shift, (low + high) / 2), (0.08, length, high - low))
    for y, r in ((GY + 0.14, 0.16), (GY - 0.58, 0.13)):
        red.spin((GX + sign * 0.37, y, r), [(r, -0.045), (r, 0.045)], 12, TO_X)
        soup(strap_mat).spin((GX + sign * 0.37, y, r), [(0.04, -0.06), (0.04, 0.06)], 6, TO_X)
for y in (GY + 0.14, GY - 0.58):
    red.box((GX, y, 0.20), (0.86, 0.13, 0.12))
red.box((GX, GY - 0.22, 0.30), (0.44, 0.90, 0.05))
red.box((GX, GY - 0.56, 0.42), (0.26, 0.24, 0.10), Matrix.Rotation(0.2, 3, "X"))
breech = Vector((GX, GY - 0.72, BORE))
iron.spin(breech, [(0.02, -0.11), (0.045, -0.08), (0.03, -0.035), (0.10, 0.0), (0.135, 0.03), (0.135, 0.10), (0.125, 0.12), (0.12, 0.56),
                   (0.13, 0.58), (0.11, 0.61), (0.09, 1.30), (0.105, 1.34), (0.11, 1.41), (0.09, 1.45)], 14, TO_Y)
soup(strap_mat).spin(breech, [(0.055, 1.44), (0.055, 1.452)], 10, TO_Y)
iron.rod(breech + Vector((-0.31, 0.66, -0.02)), breech + Vector((0.31, 0.66, -0.02)), 0.05, 8)
for sign in (-1, 1):
    soup(strap_mat).box((GX + sign * 0.25, GY - 0.06, 0.56), (0.09, 0.22, 0.025))
# Breeching and muzzle lashing hold it to ringbolts in the side.
rope = soup(rope_mat)
side = hull(0.62) - 0.02
rope.run([(side, GY - 1.02, 0.66), (GX + 0.10, GY - 0.83, 0.62), (GX, GY - 0.80, 0.66), (GX - 0.12, GY - 0.80, 0.60), (GX - 0.33, GY - 0.52, 0.40), (GX - 0.33, GY + 0.10, 0.38)], 0.022, 6)
rope.run([(GX, GY + 0.70, 0.74), (GX + 0.2, GY + 0.74, 0.86), (hull(1.05) - 0.02, GY + 0.78, 1.05)], 0.018, 6)
rope.hoop((GX, GY + 0.70, BORE), 0.115, 0.018, TO_Y, 12, 5)
for at in ((side, GY - 1.02, 0.66), (hull(1.05) - 0.02, GY + 0.78, 1.05)):
    soup(strap_mat).hoop(at, 0.04, 0.01, TO_Y, 8, 4)
# A closed gunport in the side beside it, and shot ready in a garland.
lid_x = hull(1.12) - 0.01
lean = Matrix.Rotation(-math.atan2(hull(0.8) - hull(1.45), 0.65), 3, "Y")
PORT_Y = (FRAMES[3] + FRAMES[4]) / 2
red.box((lid_x, PORT_Y, 1.12), (0.035, 0.66, 0.62), lean)
for dy in (-0.20, 0.20):
    soup(strap_mat).box((lid_x - 0.02, PORT_Y + dy, 1.14), (0.012, 0.05, 0.60), lean)
soup(strap_mat).hoop((lid_x - 0.035, PORT_Y, 0.95), 0.04, 0.009, TO_X, 8, 4)
soup(oak_mat).box((GX - 0.08, GY - 1.22, 0.03), (0.50, 0.16, 0.06))
for k in range(4):
    iron.ball((GX - 0.26 + k * 0.12, GY - 1.22, 0.115), 0.058, 8, 5)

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

# --- Light for the bake ---------------------------------------------------------------------------
room(None)
# The low sun shines in level through the stern lights and a little down onto the deck.
window_light("Sunset", (0, FRONT - 0.3, (SILL + HEAD) / 2), (4.9, 2.5), 380, SUNSET, (math.radians(-80), 0, 0))
# The upper sky is already blue: it fills the deck head and the shadows with a cooler light.
window_light("Dusk sky", (0, FRONT - 0.3, 2.7), (4.9, 0.7), 90, (0.42, 0.52, 0.95), (math.radians(-112), 0, 0))
for sign in (-1, 1):
    glow("Quarter light", (sign * 3.5, FRONT - 0.4, 1.9), 26, SUNSET, 0.3)

finish("captains_cabin")
