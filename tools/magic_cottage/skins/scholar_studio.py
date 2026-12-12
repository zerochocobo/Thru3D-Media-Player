"""Autumn waterside study. Bake the open timber pavilion and its furniture here.
pack_workshop.gd adds the surrounding lake and riverside village at full depth.
"""
import math
import random
import sys
from pathlib import Path

import bpy
from mathutils import Matrix, Vector

sys.path.append(str(Path(__file__).resolve().parents[1]))
sys.path.append(str(Path(__file__).resolve().parent))
from skin_kit import *  # noqa: F401,F403
# One font for every written character in the room, named once in the texture script.
from scholar_studio_textures import CJK_FONT

TAU = math.tau
UP = Matrix.Identity(3)
TO_X = Matrix.Rotation(math.pi / 2, 3, "Y")
TO_Y = Matrix.Rotation(-math.pi / 2, 3, "X")
rng = random.Random(1644)

VERANDA = 5.36
LANTERN = (1.0, 0.55, 0.20)
COUPLET = ("落霞與孤鶩齊飛", "秋水共長天一色")
MOTTO = "寧靜致遠"

begin((0.004, 0.005, 0.006))

plaster_mat = material("Lime plaster", (0.86, 0.85, 0.80))
tile_mat = material("Elm boards", (0.46, 0.45, 0.44))
roof_mat = material("Timber ceiling", (0.62, 0.63, 0.62))
stone_mat = material("Drum stone", (0.58, 0.58, 0.55))
lacquer_mat = material("Column lacquer", (0.36, 0.11, 0.07))
beam_mat = material("Beam timber", (0.30, 0.13, 0.08))
board_mat = material("Board lacquer", (0.03, 0.03, 0.035))
pear_mat = material("Huanghuali", (0.60, 0.36, 0.15))
zitan_mat = material("Zitan", (0.20, 0.09, 0.07))
cane_mat = material("Cane mat", (0.74, 0.66, 0.46))
indigo_mat = material("Indigo brocade", (0.10, 0.16, 0.34))
crimson_mat = material("Crimson brocade", (0.52, 0.08, 0.08))
ochre_mat = material("Ochre silk", (0.72, 0.52, 0.18))
mount_mat = material("Scroll mount", (0.70, 0.72, 0.66))
picture_mat = material("Landscape scroll", (0.80, 0.76, 0.62))
paper_mat = material("Xuan paper", (0.90, 0.88, 0.80))
ink_mat = material("Ink", (0.03, 0.03, 0.035))
silk_mat = material("Silk shade", (0.92, 0.62, 0.33))
lamp_mat = material("Lantern silk", (1.0, 0.72, 0.38), glow=3.0)
tassel_mat = material("Red tassel", (0.60, 0.05, 0.04), glow=0.4)
white_mat = material("White porcelain", (0.88, 0.90, 0.92))
cobalt_mat = material("Cobalt blue", (0.07, 0.14, 0.42))
celadon_mat = material("Celadon", (0.52, 0.70, 0.60))
jade_mat = material("Jade green", (0.18, 0.46, 0.34))
clay_mat = material("Purple clay", (0.34, 0.16, 0.12))
bronze_mat = material("Old bronze", (0.24, 0.22, 0.13))
slate_mat = material("Inkstone", (0.07, 0.07, 0.08))
bamboo_mat = material("Bamboo", (0.70, 0.60, 0.34))
leaf_mat = material("Pine green", (0.12, 0.30, 0.14))
bark_mat = material("Pine bark", (0.22, 0.14, 0.09))
moss_mat = material("Moss", (0.22, 0.34, 0.14))
blossom_mat = material("Plum blossom", (0.90, 0.52, 0.60))
rock_mat = material("Scholar rock", (0.50, 0.50, 0.47))
book_mat = material("Book covers", (0.12, 0.20, 0.36))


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
        self.add([p + Vector(at) for p in pts], self.BOX)

    def span(self, low, high, parts=1):
        """A box given by two opposite corners, cut along its longest side so baked light can
        change along it."""
        low, high = Vector(low), Vector(high)
        size = high - low
        axis = max(range(3), key=lambda i: abs(size[i]))
        for k in range(parts):
            a, b = low.copy(), high.copy()
            a[axis] = low[axis] + size[axis] * k / parts
            b[axis] = low[axis] + size[axis] * (k + 1) / parts
            self.box((a + b) / 2, [abs(v) for v in (b - a)])

    def strut(self, a, b, width, depth, parts=1):
        """A squared timber between two points: width lies level across its run, depth stands up."""
        a, b = Vector(a), Vector(b)
        step = (b - a) / parts
        turn = step.to_track_quat("Z", "Y").to_matrix()
        for k in range(parts):
            self.box(a + step * (k + 0.5), (width, depth, step.length), turn)

    def rod(self, a, b, radius, sides=8, tip=None, parts=1):
        a, b = Vector(a), Vector(b)
        axis = (b - a).normalized()
        side = axis.orthogonal().normalized()
        other = axis.cross(side)
        ring = lambda c, r: [c + (side * math.cos(i * TAU / sides) + other * math.sin(i * TAU / sides)) * r for i in range(sides)]
        end = radius if tip is None else tip
        for k in range(parts):
            p, q = a + (b - a) * k / parts, a + (b - a) * (k + 1) / parts
            r0, r1 = radius + (end - radius) * k / parts, radius + (end - radius) * (k + 1) / parts
            self.add(ring(p, r0) + ring(q, r1), [(i, (i + 1) % sides, sides + (i + 1) % sides, sides + i) for i in range(sides)], True)
        self.add(ring(a, radius), [tuple(reversed(range(sides)))])
        self.add(ring(b, end), [tuple(range(sides))])

    def run(self, points, radius, sides=6):
        for a, b in zip(points, points[1:]):
            self.rod(a, b, radius, sides)

    def spin(self, at, profile, sides=12, turn=UP, phase=0.0):
        """Lathe an upward (radius, height) profile about Z, then turn the axis and place it."""
        at = Vector(at)
        verts = [at + turn @ Vector((r * math.cos(phase + i * TAU / sides), r * math.sin(phase + i * TAU / sides), z)) for r, z in profile for i in range(sides)]
        faces = [(row * sides + i, row * sides + (i + 1) % sides, (row + 1) * sides + (i + 1) % sides, (row + 1) * sides + i)
                 for row in range(len(profile) - 1) for i in range(sides)]
        self.add(verts, faces, sides > 6)
        self.add(verts[:sides], [tuple(reversed(range(sides)))])
        self.add(verts[-sides:], [tuple(range(sides))])

    def blob(self, at, radius, height, sides=8, rings=4):
        """A flattened ball: foliage pads, pebbles, cushions' ends."""
        self.spin(at, [(max(radius * math.sin(math.pi * k / rings), 0.002), -height * math.cos(math.pi * k / rings)) for k in range(rings + 1)], sides)

    def hoop(self, at, major, minor, turn=UP, sides=12, around=4):
        at = Vector(at)
        verts = [at + turn @ Vector(((major + minor * math.cos(j * TAU / around)) * math.cos(i * TAU / sides),
                                     (major + minor * math.cos(j * TAU / around)) * math.sin(i * TAU / sides), minor * math.sin(j * TAU / around)))
                 for i in range(sides) for j in range(around)]
        faces = [(i * around + j, ((i + 1) % sides) * around + j, ((i + 1) % sides) * around + (j + 1) % around, i * around + (j + 1) % around)
                 for i in range(sides) for j in range(around)]
        self.add(verts, faces, True)

    def stud(self, at, radius, normal):
        """A boss or inlaid dot: a low pyramid standing on a surface."""
        at, normal = Vector(at), Vector(normal).normalized()
        side = normal.orthogonal().normalized()
        other = normal.cross(side)
        verts = [at + side * radius, at + other * radius, at - side * radius, at - other * radius, at + normal * radius * 0.6]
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


def placer(at, turn=UP):
    """Local (x, y, z) of a piece of furniture to the room."""
    at = Vector(at)
    return lambda x, y, z: at + turn @ Vector((x, y, z))


def cuts(low, high, cell, near=0.02, over=0.05):
    """Stations across a wall: evenly spaced, with one just inside each end so the row that
    overshoots into the neighbouring wall stays out of sight."""
    count = max(1, round((high - low - 2 * near) / cell))
    inner = [low + near + (high - low - 2 * near) * k / count for k in range(count + 1)]
    return [low - over] + inner + [high + over]


def plane(name, origin, across, us, up, vs, mat, toward):
    """A flat one-sided wall on its own stations: origin plus unit directions times stations."""
    origin, across, up = Vector(origin), Vector(across), Vector(up)
    verts = [tuple(origin + across * u + up * v) for v in vs for u in us]
    row = len(us)
    faces = [(j * row + i, j * row + i + 1, (j + 1) * row + i + 1, (j + 1) * row + i) for j in range(len(vs) - 1) for i in range(row - 1)]
    return face(mesh(name, verts, faces, mat), lambda c: toward)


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


def timber(name, xs, bottom, top, y, width, mat):
    """A beam across the room whose soffit and back follow curves: one closed piece."""
    verts = [(x, y + s * width / 2, z) for x in xs for s in (-1, 1) for z in (bottom(x), top(x))]
    at = lambda i, side, upper: i * 4 + side * 2 + upper
    faces = [(at(0, 0, 0), at(0, 0, 1), at(0, 1, 1), at(0, 1, 0)), (at(len(xs) - 1, 0, 0), at(len(xs) - 1, 1, 0), at(len(xs) - 1, 1, 1), at(len(xs) - 1, 0, 1))]
    for i in range(len(xs) - 1):
        faces.append((at(i, 0, 0), at(i, 1, 0), at(i + 1, 1, 0), at(i + 1, 0, 0)))
        faces.append((at(i, 0, 1), at(i + 1, 0, 1), at(i + 1, 1, 1), at(i, 1, 1)))
        for side in (0, 1):
            faces.append((at(i, side, 0), at(i + 1, side, 0), at(i + 1, side, 1), at(i, side, 1)))
    return solid(mesh(name, verts, faces, mat))


def plate(name, contour, x_from, x_to, mat):
    """A flat piece lying against a side wall: a (y, z) contour with a little thickness in X."""
    count = len(contour)
    verts = [(x, y, z) for x in (x_from, x_to) for y, z in contour]
    faces = [tuple(range(count)), tuple(reversed(range(count, count * 2)))]
    faces.extend((i, count + i, count + (i + 1) % count, (i + 1) % count) for i in range(count))
    return solid(mesh(name, verts, faces, mat))


def calligraphy(text, at, size, step, mat, turn=0.0, lean=0.0):
    """Brush-written characters as flat pieces, one every `step`, standing a little off a wall
    and facing the room. Turn is 0 on the front wall, pi on the rear, -pi/2 to starboard."""
    if not CJK_FONT.exists():
        return
    font = bpy.data.fonts.load(str(CJK_FONT), check_existing=True)
    out = Vector((math.sin(turn), -math.cos(turn), 0))
    for k, glyph in enumerate(text):
        data = bpy.data.curves.new("Glyph", "FONT")
        data.body, data.font, data.size, data.resolution_u = glyph, font, size, 2
        data.align_x, data.align_y = "CENTER", "CENTER"
        writer = bpy.data.objects.new("Glyph", data)
        bpy.context.collection.objects.link(writer)
        writer.rotation_euler = (math.pi / 2 + lean, 0, turn)
        writer.location = Vector(at) + Vector(step) * k
        bpy.context.view_layer.update()
        strokes = bpy.data.meshes.new_from_object(writer.evaluated_get(bpy.context.evaluated_depsgraph_get()))
        strokes.transform(writer.matrix_world)
        bpy.data.objects.remove(writer, do_unlink=True)
        piece = bpy.data.objects.new("Brush strokes", strokes)
        bpy.context.collection.objects.link(piece)
        strokes.materials.clear()
        strokes.materials.append(mat)
        face(piece, lambda c: Vector(c) + out)


def blade(mat, start, way, flank, length, normal, fat=0.10):
    """One brushed leaf or petal lying on a surface: a pointed sliver facing along the normal."""
    start, way, flank = Vector(start), Vector(way).normalized(), Vector(flank).normalized()
    pts = [start, start + way * length * 0.4 + flank * length * fat, start + way * length, start + way * length * 0.4 - flank * length * fat]
    if (pts[1] - pts[0]).cross(pts[2] - pts[0]).dot(Vector(normal)) < 0:
        pts.reverse()
    soup(mat).add(pts, [(0, 1, 2, 3)])


def tassel(at, scale=1.0, knot=True):
    """A silk tassel hanging from a point: a knot, a bound neck and a flaring skirt of threads."""
    at, red = Vector(at), soup(tassel_mat)
    red.spin(at, [(r * scale, z * scale) for r, z in ((0.032, -0.30), (0.028, -0.18), (0.016, -0.108), (0.012, -0.092), (0.012, -0.08))], 6)
    if knot:
        red.blob(at + Vector((0, 0, -0.048 * scale)), 0.026 * scale, 0.024 * scale, 6, 3)
        soup(ochre_mat).spin(at, [(0.0175 * scale, -0.107 * scale), (0.0175 * scale, -0.088 * scale)], 6)


def hoof_table(mat, at, size, turn=UP, leg=0.05, waist=True, hump=True, top=0.04, apron=0.06):
    """A Ming table: a framed top over a recessed waist, a straight apron, square legs ending in
    horse-hoof feet, and humpback stretchers on its long sides. Size is (long, deep, high)."""
    long, deep, high = size
    s, p = soup(mat), placer(at, turn)
    s.box(p(0, 0, high - top / 2), (long, deep, top), turn)
    under = high - top - 0.003
    if waist:
        s.box(p(0, 0, under - 0.0125), (long - 0.08, deep - 0.08, 0.025), turn)
        under -= 0.028
    ix, iy = long / 2 - 0.02 - leg / 2, deep / 2 - 0.02 - leg / 2
    for sx in (-1, 1):
        for sy in (-1, 1):
            s.box(p(sx * ix, sy * iy, (under + 0.04) / 2), (leg, leg, under - 0.04), turn)
            s.box(p(sx * (ix - 0.008), sy * (iy - 0.008), 0.021), (leg + 0.016, leg + 0.016, 0.034), turn)
    for sy in (-1, 1):
        s.box(p(0, sy * iy, under - apron / 2), (2 * ix - leg - 0.004, leg * 0.7, apron), turn)
        if hump:
            z = under - apron - 0.075
            s.box(p(0, sy * iy, z), (ix * 1.1, leg * 0.6, 0.03), turn)
            for sx in (-1, 1):
                s.box(p(sx * (ix * 0.775 - leg / 4), sy * iy, z - 0.034), (ix * 0.45 - leg / 2 - 0.004, leg * 0.6, 0.03), turn)
                s.box(p(sx * ix * 0.55, sy * iy, z - 0.017), (0.03, leg * 0.6, 0.064), turn)
    for sx in (-1, 1):
        s.box(p(sx * ix, 0, under - apron / 2), (leg * 0.7, 2 * iy - leg - 0.004, apron), turn)


def fret(mat, a, b, low, high, thick, pitch=0.24, bar=0.032):
    """A latticed railing panel between two floor points: a frame filled with staggered uprights
    between level rails, the pattern of a luohan bed's sides."""
    s = soup(mat)
    a, b = Vector((a[0], a[1], 0)), Vector((b[0], b[1], 0))
    run = b - a
    turn = Matrix.Rotation(math.atan2(run.y, run.x), 3, "Z")
    along = lambda t, z: a + run * t + Vector((0, 0, z))
    length, tall = run.length, high - low
    for z in (low + bar / 2, high - bar / 2):
        s.box(along(0.5, z), (length, thick, bar), turn)
    for t in (bar / 2 / length, 1 - bar / 2 / length):
        s.box(along(t, (low + high) / 2), (bar, thick, tall - 2 * bar - 0.004), turn)
    rails = [low + bar + (tall - 2 * bar) * k / 3 for k in (1, 2)]
    for z in rails:
        s.box(along(0.5, z), (length - 2 * bar - 0.004, thick * 0.8, bar * 0.8), turn)
    count = max(2, round(length / pitch))
    edges = [low + bar] + rails + [high - bar]
    for tier in range(3):
        z0, z1 = edges[tier] + bar * 0.4 + 0.002, edges[tier + 1] - bar * 0.4 - 0.002
        for k in range(count + (tier % 2)):
            t = (k + (0.5 if tier % 2 == 0 else 0.0)) / count
            if bar / length < t < 1 - bar / length:
                s.box(along(t, (z0 + z1) / 2), (bar * 0.8, thick * 0.8, z1 - z0), turn)


def armchair(at, turn):
    """An official's-hat armchair with four protruding ends: local -Y is the way it faces."""
    s, p = soup(pear_mat), placer(at, turn)
    s.box(p(0, 0, 0.49), (0.58, 0.46, 0.04), turn)
    soup(cane_mat).box(p(0, 0, 0.513), (0.47, 0.35, 0.008), turn)
    lean = Matrix.Rotation(math.radians(5), 3, "X")
    for sx in (-1, 1):
        for y in (-0.20, 0.20):
            s.box(p(sx * 0.26, y, 0.24), (0.04, 0.04, 0.455), turn)
        # The back post rakes on above the seat; the arm runs from it out past the front post.
        s.box(p(sx * 0.26, 0.222, 0.80), (0.036, 0.036, 0.58), turn @ lean)
        s.box(p(sx * 0.26, -0.17, 0.625), (0.034, 0.034, 0.225), turn)
        s.box(p(sx * 0.26, 0.03, 0.625), (0.028, 0.028, 0.225), turn)
        s.box(p(sx * 0.26, -0.02, 0.755), (0.038, 0.50, 0.032), turn)
        s.box(p(sx * 0.26, 0, 0.17), (0.028, 0.36, 0.028), turn)
        s.box(p(sx * 0.395, 0.25, 1.118), (0.07, 0.036, 0.036), turn @ Matrix.Rotation(sx * -0.3, 3, "Y"))
    s.box(p(0, 0.249, 1.105), (0.74, 0.038, 0.042), turn)
    s.box(p(0, 0.226, 0.80), (0.15, 0.018, 0.565), turn @ lean)
    s.box(p(0, -0.20, 0.11), (0.48, 0.03, 0.03), turn)
    s.box(p(0, 0.20, 0.22), (0.48, 0.028, 0.028), turn)
    s.box(p(0, -0.208, 0.445), (0.48, 0.016, 0.05), turn)


def porcelain(at, profile, body, bands=(), band=None, sides=12):
    """A thrown pot; painted bands are (from, to) fractions of its height."""
    at = Vector(at)
    soup(body).spin(at, profile, sides)
    tall = profile[-1][1]

    def radius(z):
        for (r0, z0), (r1, z1) in zip(profile, profile[1:]):
            if z0 <= z <= z1:
                return r0 + (r1 - r0) * (z - z0) / max(z1 - z0, 1e-6)
        return profile[-1][0]

    for low, high in bands:
        low, high = low * tall, high * tall
        ring = [(radius(low), low)] + [(r, z) for r, z in profile if low < z < high] + [(radius(high), high)]
        soup(band).spin(at, [(r + 0.004, z) for r, z in ring], sides)


def books(at, turn, count, size=(0.17, 0.25, 0.03)):
    """Thread-bound books lying in a stack: blue covers, white page edges."""
    p = placer(at, turn)
    for k in range(count):
        skew = turn @ Matrix.Rotation(rng.uniform(-0.12, 0.12), 3, "Z")
        soup(paper_mat).box(p(0, 0, size[2] * (k + 0.5)), (size[0] - 0.008, size[1] - 0.008, size[2] - 0.008), skew)
        for z in (0.002, size[2] - 0.006):
            soup(book_mat).box(p(0, 0, size[2] * k + z + 0.002), (size[0], size[1], 0.004), skew)


def pine(at, scale=1.0):
    """A penjing pine: a twisted trunk reaching sideways, with flat pads of needles."""
    at = Vector(at)
    spine = [(0, 0, 0), (0.035, 0.01, 0.10), (-0.03, 0.0, 0.19), (-0.10, -0.02, 0.26), (-0.07, 0.0, 0.36), (0.03, 0.02, 0.43), (0.12, 0.02, 0.47)]
    points = [at + Vector(p) * scale for p in spine]
    for k, (a, b) in enumerate(zip(points, points[1:])):
        soup(bark_mat).rod(a, b, (0.024 - 0.0028 * k) * scale, 6, (0.024 - 0.0028 * (k + 1)) * scale)
    for a, b in (((-0.10, -0.02, 0.26), (-0.22, -0.03, 0.27)), ((0.03, 0.02, 0.43), (-0.02, 0.05, 0.53)), ((-0.03, 0.0, 0.19), (0.10, -0.03, 0.22))):
        soup(bark_mat).rod(at + Vector(a) * scale, at + Vector(b) * scale, 0.011 * scale, 5)
    for pad, wide in (((-0.24, -0.03, 0.29), 0.10), ((0.14, 0.02, 0.50), 0.11), ((-0.03, 0.05, 0.56), 0.10), ((0.13, -0.03, 0.245), 0.075), ((-0.10, 0.02, 0.40), 0.07)):
        soup(leaf_mat).blob(at + Vector(pad) * scale, wide * scale, 0.032 * scale, 7, 4)


# Three open bays on the water. Keep the low lintel, lattice and blind entirely
# beyond the screen, including the packer's grid clearance and the yaw stop.
room("Fabric | scholar's studio shell")
x_edge, lintel = 4.49, 3.95
wood, red, trim = soup(beam_mat), soup(lacquer_mat), soup(pear_mat)
# Separate boards let the seams darken naturally. No coplanar strips on top
# of the baking samples: they would black out the entire row of vertices.
plane("Underfloor", (0, 0, -0.022), (1, 0, 0), [-4.53, 4.53], (0, 1, 0), [REAR - 0.01, VERANDA], board_mat, EYE)
for i in range(-18, 18):
    x = 0.25 * i
    plane("Elm boards", (x, 0, 0), (1, 0, 0), [0.0015, 0.2485], (0, 1, 0), cuts(REAR, VERANDA, 0.28, 0.03, 0.01), tile_mat, EYE)
wood.box((0, VERANDA, 0.014), (9.06, 0.29, 0.10))
trim.box((0, VERANDA - 0.148, 0.055), (9.06, 0.022, 0.015))

# A quiet rear bay with plaster, paper doors and the bed. Both side walls stop
# before the gallery; the angled sunlight can enter through all three sides.
wall_z = [-0.08, 0.12, 0.82, 1.14, 1.58, 2.06, 2.57, 3.15, 3.85, 4.68, 5.36]
rear_x = sorted(s * x for s in (-1, 1) for x in (0.465, 0.67, 1.045, 1.48, 1.59, 1.95, 2.46, 3.02, 3.63, 4.02, 4.34, 4.57))
plane("Rear plaster", (0, REAR, 0), (1, 0, 0), rear_x, (0, 0, 1), wall_z, plaster_mat, (0, 1, 1))
for sign in (-1, 1):
    wall_x = sign * HALF
    along = [-2.33, -2.16, -1.65, -1.04, -0.95, -0.175, 0.065] if sign < 0 else cuts(REAR, 0.06, 0.34)
    plane("Rear return", (wall_x, 0, 0), (0, 1, 0), along, (0, 0, 1), wall_z, plaster_mat, (0, 0, 1))
    for h in (0.10, 0.83, 3.05, 4.62):
        wood.box((sign * 4.46, -1.11, h), (0.07, 2.36, 0.11))
    wood.box((sign * 4.42, -2.21, 2.61), (0.14, 0.14, 5.22))
    # The open side rails are outside the easel, curio cabinet and jug table.
    wood.box((sign * x_edge, 2.68, 4.635), (0.19, 5.42, 1.27))
    trim.box((sign * 4.39, 2.68, 4.08), (0.035, 5.42, 0.045))
    for y0, y1 in ((0.10, 2.30), (2.30, VERANDA)):
        fret(beam_mat, (wall_x, y0), (wall_x, y1), 0.13, 0.76, 0.086, 0.46, 0.061)
        wood.box((wall_x, (y0 + y1) * 0.5, 0.785), (0.128, y1 - y0, 0.068))

# The beam bottoms are higher than the 4.64 m screen stop even at the ends.
plane("Timber ceiling", (0, 0, 5.25), (1, 0, 0), cuts(-4.91, 4.91, 0.55), (0, 1, 0), cuts(REAR, 5.93, 0.51), roof_mat, EYE)
for i in range(-16, 17):
    wood.box((i * 0.30, 1.84, 5.145), (0.105, 8.29, 0.195))
for y in (-2.13, 0.10, 2.30, VERANDA):
    z = lintel if y == VERANDA else 4.76
    camber = lambda x: z + 0.042 * (1.0 - (x / HALF) ** 2)
    timber("Cambered tie", [-4.74 + 0.395 * i for i in range(25)], camber, lambda x: 5.05, y, 0.31, beam_mat)
    for h, tall, mat in ((z + 0.025, 0.055, beam_mat), (z + 0.079, 0.024, pear_mat)):
        soup(mat).box((0, y - 0.162, h), (9.49, 0.04, tall))
    if y == -2.13:
        continue
    for sign in (-1, 1):
        x = sign * 4.48
        # The first pair of pillars is let into the end of the plaster wall.
        soup(stone_mat).spin((x, y, 0), [(0.208, 0), (0.229, 0.04), (0.224, 0.17), (0.175, 0.25)], 12)
        trim.spin((x, y, 0.25), [(0.171, 0), (0.175, 0.038), (0.148, 0.059)], 12)
        red.spin((x, y, 0), [(0.147, h) for h in (0.30, 0.62, 1.36, 2.14, 2.84, 3.41, z)], 12)
        for j in range(3):
            wood.box((x, y, z - 0.32 + 0.126 * j), (0.37 + 0.18 * j, 0.34, 0.124))
        wood.strut((x, y, z - 0.82), (sign * 3.97, y, z - 0.05), 0.095, 0.13)

# Fretwork and shutters frame the open front, with one partially rolled blind.
for sign in (-1, 1):
    x, y = sign * 3.36, VERANDA
    soup(stone_mat).spin((x, y, 0), [(0.203, 0.04), (0.212, 0.12), (0.203, 0.29), (0.155, 0.35)], 12)
    trim.spin((x, y, 0.35), [(0.168, 0), (0.164, 0.061)], 12)
    red.spin((x, y, 0), [(0.146, h) for h in (0.406, 0.76, 1.46, 2.09, 2.72, 3.42, lintel)], 12)
    for j in range(3):
        wood.box((x, y, 3.61 + 0.129 * j), (0.44 + 0.24 * j, 0.35, 0.126))
    wood.strut((x, y, 3.14), (sign * 2.48, y, lintel), 0.128, 0.12)
    for h in (0.19, 0.81, 0.97, 2.99, 3.14, 3.59):
        wood.box((sign * 3.92, y, h), (0.91, 0.10, 0.078))
    for j in range(7):
        wood.box((sign * (3.55 + j * 0.123), y, 1.93), (0.036, 0.057, 3.74))
    for i in range(2):
        center = sign * (3.73 + i * 0.38)
        for way in (-1, 1):
            for h in (1.03, 2.93):
                wood.strut((center + way * 0.182, y - 0.057, 1.98), (center, y - 0.057, h), 0.044, 0.044)
for i in range(15):
    soup(bamboo_mat).box((-1.76, VERANDA - 0.14, 3.925 - 0.045 * i), (2.68, 0.034, 0.043))
for x in (-2.84, -0.68):
    wood.box((x, VERANDA - 0.17, 3.61), (0.03, 0.022, 0.82))
wood.rod((-3.14, VERANDA - 0.14, 3.23), (-0.38, VERANDA - 0.14, 3.23), 0.052, 8)

# Two large silk lanterns off axis. The tassels and the posts never sit between the
# eye and the planter; keep the hanging lamps outside the inner projection cells.
for x, y, z in ((-4.12, 1.81, 2.91), (4.12, 3.54, 2.92)):
    wood.box((x, y, 4.89), (0.21, 0.16, 0.38))
    wood.rod((x, y, z + 0.37), (x, y, 4.71), 0.015, 5)
    for h in (-1, 1):
        wood.spin((x, y, z), [(0.08, h * 0.445), (0.19, h * 0.415), (0.285, h * 0.35), (0.285, h * 0.316)], 8)
        trim.spin((x, y, z), [(0.29, h * 0.35), (0.29, h * 0.336)], 8)
    for i in range(8):
        angle = i * math.tau / 8
        u, v = x + 0.276 * math.cos(angle), y + 0.276 * math.sin(angle)
        wood.rod((u, v, z - 0.33), (u, v, z + 0.33), 0.016, 5)
    soup(silk_mat).spin((x, y, z), [(0.271, h * 0.082) for h in range(-4, 5)], 8)
    glow("Lantern core", (x, y, z), 18, (1.0, 0.66, 0.27), 0.09)
    wood.spin((x, y, z), [(0.01, -0.44), (0.10, -0.45)], 8)
    trim.spin((x, y, z), [(0.125, -0.45), (0.125, -0.429)], 8)
    tassel((x, y, z - 0.45), 1.24)
    for dx, dy in ((-0.47, 0), (0.47, 0), (0, -0.47), (0, 0.47)):
        glow("Amber light", (x + dx, y + dy, z), 33, LANTERN, 0.17)

# The scroll: the painting between z 1.28 and 2.20 where the texture lays it, silk above and below.
soup(mount_mat).span((-0.44, REAR + 0.008, 1.085), (0.44, REAR + 0.02, 2.645), 4)
plane("Landscape scroll", (0, REAR + 0.03, 0), (1, 0, 0), [-0.36, -0.18, 0.0, 0.18, 0.36], (0, 0, 1), [1.28, 1.51, 1.74, 1.97, 2.20], picture_mat, (0, 1, 1.7))
soup(zitan_mat).rod((-0.50, REAR + 0.03, 1.05), (0.50, REAR + 0.03, 1.05), 0.022, 8)
soup(zitan_mat).rod((-0.45, REAR + 0.022, 2.665), (0.45, REAR + 0.022, 2.665), 0.012, 6)
soup(ochre_mat).run([(-0.30, REAR + 0.02, 2.67), (0, REAR + 0.02, 2.84), (0.30, REAR + 0.02, 2.67)], 0.008, 4)
for sign, line in zip((-1, 1), COUPLET):
    x = sign * 0.86
    soup(paper_mat).span((x - 0.135, REAR + 0.008, 1.115), (x + 0.135, REAR + 0.02, 2.612), 4)
    soup(zitan_mat).rod((x - 0.16, REAR + 0.028, 1.09), (x + 0.16, REAR + 0.028, 1.09), 0.016, 6)
    soup(zitan_mat).rod((x - 0.15, REAR + 0.022, 2.63), (x + 0.15, REAR + 0.022, 2.63), 0.010, 6)
    soup(ochre_mat).run([(x - 0.08, REAR + 0.02, 2.63), (x, REAR + 0.02, 2.74), (x + 0.08, REAR + 0.02, 2.63)], 0.007, 4)
    calligraphy(line, (x, REAR + 0.027, 2.47), 0.19, (0, 0, -0.205), ink_mat, math.pi)

# Lattice door-leaves line the rest of the rear wall under a lintel: four to each side.
LEAF, LEAF_TOP = 0.66, 2.96
joinery = soup(beam_mat)
joinery.span((-HALF + 0.03, REAR + 0.006, LEAF_TOP + 0.02), (HALF - 0.03, REAR + 0.10, LEAF_TOP + 0.20), 18)
for sign in (-1, 1):
    for k in range(4):
        x = sign * (1.58 + LEAF * (k + 0.5))
        y = REAR + 0.045
        for dx in (-1, 1):
            joinery.span((x + dx * (LEAF / 2 - 0.035) - 0.03, y - 0.03, 0.05), (x + dx * (LEAF / 2 - 0.035) + 0.03, y + 0.03, LEAF_TOP), 5)
        for z, tall in ((0.10, 0.09), (0.90, 0.07), (1.12, 0.07), (LEAF_TOP - 0.05, 0.09)):
            joinery.box((x, y, z), (LEAF - 0.134, 0.056, tall))
        # A plain skirt board and a narrow belt panel below; lattice over window paper above.
        joinery.box((x, y - 0.012, 0.50), (LEAF - 0.20, 0.016, 0.64))
        joinery.box((x, y + 0.004, 0.50), (LEAF - 0.32, 0.016, 0.50))
        joinery.box((x, y, 1.01), (LEAF - 0.24, 0.02, 0.09))
        soup(paper_mat).span((x - LEAF / 2 + 0.07, y - 0.022, 1.16), (x + LEAF / 2 - 0.07, y - 0.012, LEAF_TOP - 0.10), 4)
        low, high = 1.158, LEAF_TOP - 0.097
        for j in range(1, 4):
            joinery.box((x - LEAF / 2 + 0.067 + (LEAF - 0.134) * j / 4, y + 0.005, (low + high) / 2), (0.028, 0.03, high - low - 0.004))
        for j in range(1, 8):
            z = low + (high - low) * j / 8
            if j in (1, 7):
                joinery.box((x, y + 0.012, z), (LEAF - 0.138, 0.024, 0.026))
            else:
                for dx in (-1, 1):
                    joinery.box((x + dx * (LEAF - 0.134) * 3 / 8, y + 0.012, z), ((LEAF - 0.134) / 4 - 0.03, 0.024, 0.026))

LAMP = Vector((-2.28, -1.86, 0))
stand, shade = soup(zitan_mat), soup(lamp_mat)
# A palace floor lamp: crossed feet braced to the post, a tray, and a square lantern that widens
# upward under a little hipped roof with a tassel at each corner.
for quarter in (0, 1):
    turn = Matrix.Rotation(quarter * math.pi / 2, 3, "Z")
    stand.box(LAMP + Vector((0, 0, 0.045)), (0.48, 0.055, 0.05), turn)
    for sx in (-1, 1):
        stand.box(LAMP + turn @ Vector((sx * 0.215, 0, 0.011)), (0.06, 0.075, 0.018), turn)
        stand.strut(LAMP + turn @ Vector((sx * 0.19, 0, 0.075)), LAMP + turn @ Vector((sx * 0.03, 0, 0.36)), 0.022, 0.03)
stand.rod(LAMP + Vector((0, 0, 0.07)), LAMP + Vector((0, 0, 1.30)), 0.02, 6, None, 3)
stand.spin(LAMP + Vector((0, 0, 1.30)), [(0.03, 0), (0.05, 0.02), (0.15, 0.045), (0.15, 0.06)], 4, UP, math.pi / 4)
SHADE_Z, SHADE_H, SHADE_LOW, SHADE_TOP = 1.372, 0.38, 0.092, 0.128
wide = lambda z: SHADE_LOW + (SHADE_TOP - SHADE_LOW) * (z - SHADE_Z) / SHADE_H
shade.spin(LAMP + Vector((0, 0, SHADE_Z)), [(SHADE_LOW * math.sqrt(2), 0), (SHADE_TOP * math.sqrt(2), SHADE_H)], 4, UP, math.pi / 4)
for quarter in range(4):
    turn = Matrix.Rotation(quarter * math.pi / 2, 3, "Z")
    on = lambda along, z, out=0.005: LAMP + turn @ Vector((wide(z) + out, along, z))
    stand.rod(on(wide(SHADE_Z) + 0.004, SHADE_Z - 0.008), on(wide(SHADE_Z + SHADE_H) + 0.004, SHADE_Z + SHADE_H + 0.008), 0.011, 4)
    for z in (SHADE_Z + 0.004, SHADE_Z + SHADE_H - 0.004):
        stand.box(on(0, z), (0.014, 2 * wide(z), 0.02), turn)
    # Fret corners inside each paper panel.
    for z, way in ((SHADE_Z + 0.062, -1), (SHADE_Z + SHADE_H - 0.062, 1)):
        stand.box(on(0, z), (0.008, 2 * wide(z) - 0.05, 0.011), turn)
        for sy in (-1, 1):
            stand.box(on(sy * (wide(z) - 0.05), z + way * 0.026), (0.008, 0.011, 0.045), turn)
            stand.box(on(sy * (wide(z) - 0.028), z + way * 0.026), (0.008, 0.034, 0.011), turn)
stand.spin(LAMP + Vector((0, 0, SHADE_Z + SHADE_H + 0.012)), [(0.215, 0), (0.235, 0.012), (0.11, 0.07), (0.04, 0.10), (0.02, 0.125)], 4, UP, math.pi / 4)
stand.blob(LAMP + Vector((0, 0, SHADE_Z + SHADE_H + 0.155)), 0.026, 0.026, 6, 3)
for sx in (-1, 1):
    for sy in (-1, 1):
        tassel(LAMP + Vector((sx * 0.158, sy * 0.158, SHADE_Z + SHADE_H + 0.018)), 0.5, False)
for dx, dy in ((0.36, 0.10), (-0.20, 0.34), (0.10, -0.30)):
    glow("Standing lamp light", LAMP + Vector((dx, dy, 1.58)), 16, LANTERN, 0.1)

# Two framed fan paintings hang on the return beside the lamp.
def framed(sign, y, z, wide, tall):
    """A hardwood frame with a silk mount on a side wall."""
    x = sign * HALF
    soup(mount_mat).box((x - sign * 0.012, y, z), (0.012, wide, tall))
    for s in (-1, 1):
        soup(zitan_mat).box((x - sign * 0.022, y, z + s * (tall / 2 + 0.014)), (0.036, wide + 0.056, 0.028))
        soup(zitan_mat).box((x - sign * 0.022, y + s * (wide / 2 + 0.014), z), (0.036, 0.028, tall - 0.002))


ART_X, RIGHT, RISE, OUT = -HALF + 0.03, Vector((0, 1, 0)), Vector((0, 0, 1)), Vector((1, 0, 0))
# The round fan: a clump of orchid leaves and two flowers.
FAN_Y, FAN_Z = -1.34, 1.89
framed(-1, FAN_Y, FAN_Z, 0.50, 0.46)
plate("Round fan", [(FAN_Y + 0.205 * math.cos(k * TAU / 18), FAN_Z + 0.205 * math.sin(k * TAU / 18)) for k in range(18)], -HALF + 0.021, -HALF + 0.026, paper_mat)
root = Vector((ART_X, FAN_Y - 0.05, FAN_Z - 0.135))
for a, length in ((-1.0, 0.16), (-0.55, 0.23), (-0.18, 0.27), (0.30, 0.24), (0.78, 0.20), (1.15, 0.14)):
    blade(ink_mat, root, RIGHT * math.sin(a) + RISE * math.cos(a), RIGHT * math.cos(a) - RISE * math.sin(a), length, OUT, 0.05)
for a in (-0.9, -0.2, 0.6):
    blade(ink_mat, root + Vector((0, 0.085, 0.10)), RIGHT * math.sin(a) + RISE * math.cos(a), RIGHT * math.cos(a) - RISE * math.sin(a), 0.055, OUT, 0.22)
    blade(ink_mat, root + Vector((0, 0.015, 0.16)), RIGHT * math.sin(a + 0.4) + RISE * math.cos(a + 0.4), RIGHT * math.cos(a + 0.4) - RISE * math.sin(a + 0.4), 0.045, OUT, 0.22)
soup(crimson_mat).box((ART_X - 0.001, FAN_Y + 0.11, FAN_Z - 0.085), (0.003, 0.024, 0.024))
# The folding fan: a branch of plum in flower.
LEAF_Y, LEAF_Z = -0.56, 1.89
framed(-1, LEAF_Y, LEAF_Z, 0.66, 0.46)
pivot = (LEAF_Y, LEAF_Z - 0.245)
arc = lambda radius, k, n: (pivot[0] + radius * math.sin(math.radians(-50 + 100 * k / n)), pivot[1] + radius * math.cos(math.radians(-50 + 100 * k / n)))
plate("Folding fan", [arc(0.40, k, 12) for k in range(13)] + [arc(0.17, k, 6) for k in range(6, -1, -1)], -HALF + 0.021, -HALF + 0.026, paper_mat)
branch = [(0.22, 0.24), (0.09, 0.285), (-0.03, 0.262), (-0.15, 0.32)]
for (y0, z0), (y1, z1) in zip(branch, branch[1:]):
    soup(ink_mat).box((ART_X, pivot[0] + (y0 + y1) / 2, pivot[1] + (z0 + z1) / 2), (0.003, 0.014, math.hypot(y1 - y0, z1 - z0) + 0.008),
                      Matrix.Rotation(math.atan2(-(y1 - y0), z1 - z0), 3, "X"))
for (y0, z0), a, length in (((0.09, 0.285), 0.5, 0.07), ((-0.03, 0.262), -0.9, 0.06), ((0.16, 0.262), -0.4, 0.05)):
    blade(ink_mat, (ART_X, pivot[0] + y0, pivot[1] + z0), RIGHT * math.sin(a) + RISE * math.cos(a), RIGHT * math.cos(a) - RISE * math.sin(a), length, OUT, 0.07)
for y, z in ((0.19, 0.275), (0.12, 0.30), (0.05, 0.255), (0.0, 0.30), (-0.07, 0.262), (-0.10, 0.325), (-0.16, 0.30), (0.10, 0.345), (-0.03, 0.335)):
    soup(blossom_mat).stud((ART_X - 0.002, pivot[0] + y, pivot[1] + z), 0.014, OUT)
soup(crimson_mat).box((ART_X - 0.001, pivot[0] - 0.17, pivot[1] + 0.225), (0.003, 0.022, 0.022))

# --- Starboard wall: a long scroll of four characters over the armchairs --------------------------
SCROLL_Y, SCROLL_Z = -1.26, 1.95
soup(mount_mat).box((HALF - 0.012, SCROLL_Y, SCROLL_Z), (0.012, 1.56, 0.50))
soup(paper_mat).box((HALF - 0.0235, SCROLL_Y, SCROLL_Z), (0.005, 1.30, 0.38))
for sy in (-1, 1):
    soup(zitan_mat).rod((HALF - 0.024, SCROLL_Y + sy * 0.795, SCROLL_Z - 0.27), (HALF - 0.024, SCROLL_Y + sy * 0.795, SCROLL_Z + 0.27), 0.015, 6)
calligraphy(MOTTO, (HALF - 0.032, SCROLL_Y - 0.435, SCROLL_Z), 0.25, (0, 0.29, 0), ink_mat, -math.pi / 2)
soup(crimson_mat).box((HALF - 0.029, SCROLL_Y + 0.59, SCROLL_Z - 0.10), (0.003, 0.03, 0.03))

# --- Armchairs and a tea table in the rear starboard bay -----------------------------------------
FACE_PORT = Matrix.Rotation(-math.pi / 2, 3, "Z")
for y in (-1.80, -0.72):
    armchair((4.10, y, 0.004), FACE_PORT)
hoof_table(pear_mat, (4.12, -1.26, 0.004), (0.42, 0.40, 0.70), FACE_PORT, 0.04, hump=False)
soup(pear_mat).box((4.12, -1.26, 0.22), (0.30, 0.32, 0.02))
porcelain((4.10, -1.20, 0.706), [(0.03, 0), (0.05, 0.015), (0.055, 0.05), (0.04, 0.062), (0.012, 0.075), (0.016, 0.09)], white_mat, ((0.25, 0.6),), cobalt_mat, 10)
soup(white_mat).spin((4.08, -1.38, 0.706), [(0.018, 0), (0.033, 0.04), (0.035, 0.045)], 8)

# --- Port side: the painting table, the curio shelf ------------------------------
room("West wall | scholar's studio painting table")
ALONG = Matrix.Rotation(math.pi / 2, 3, "Z")
TABLE = 0.82
hoof_table(pear_mat, (-4.11, 3.55, 0.004), (1.76, 0.59, TABLE - 0.004), ALONG, 0.06)
top = lambda x, y, z=0.0: (-4.11 + (x + 4.04) * 0.85, y, TABLE + z)
# A sheet under paperweights with a spray of bamboo begun on it.
soup(paper_mat).box(top(-4.00, 3.52, 0.004), (0.41, 0.72, 0.006))
for y in (3.20, 3.84):
    soup(zitan_mat).box(top(-4.00, y, 0.016), (0.34, 0.03, 0.018))
for k in range(5):
    soup(ink_mat).box(top(-4.02 + 0.012 * k, 3.36 + 0.085 * k, 0.009), (0.012, 0.08, 0.003), Matrix.Rotation(0.14, 3, "Z"))
for a, y in ((0.7, 3.50), (-0.5, 3.54), (1.1, 3.62), (-0.9, 3.66), (0.3, 3.71)):
    soup(ink_mat).box(top(-3.98 + 0.05 * math.sin(a * 3), y, 0.009), (0.016, 0.10, 0.003), Matrix.Rotation(a, 3, "Z"))
# The inkstone with its ink stick, the brush rest, the water pot and the seal with its paste.
soup(slate_mat).box(top(-3.86, 4.06, 0.016), (0.15, 0.21, 0.03))
soup(ink_mat).box(top(-3.86, 4.04, 0.033), (0.10, 0.13, 0.004))
soup(ink_mat).box(top(-3.80, 4.22, 0.014), (0.022, 0.09, 0.022), Matrix.Rotation(0.4, 3, "Z"))
for dx, tall in ((-0.05, 0.035), (-0.02, 0.055), (0.012, 0.04), (0.045, 0.028)):
    soup(celadon_mat).box(top(-4.14 + dx, 3.98, tall / 2 + 0.002), (0.034, 0.03, tall))
for dx, lie in ((-0.035, 0.05), (0.03, -0.04)):
    soup(bamboo_mat).rod(top(-4.14 + dx, 3.80 + lie, 0.03), top(-4.14 + dx, 4.01, 0.052), 0.008, 5)
    soup(ink_mat).rod(top(-4.14 + dx, 4.01, 0.052), top(-4.14 + dx, 4.07, 0.045), 0.009, 5, 0.002)
porcelain(top(-4.20, 4.22, 0.002), [(0.035, 0), (0.055, 0.02), (0.055, 0.05), (0.03, 0.07), (0.032, 0.075)], jade_mat, sides=10)
porcelain(top(-3.82, 3.02, 0.002), [(0.04, 0), (0.045, 0.012), (0.045, 0.03), (0.02, 0.036)], white_mat, ((0.0, 0.5),), cobalt_mat, 10)
soup(crimson_mat).spin(top(-3.82, 3.02, 0.039), [(0.03, 0), (0.03, 0.004)], 10)
soup(rock_mat).box(top(-3.94, 3.00, 0.035), (0.034, 0.034, 0.066))
soup(crimson_mat).box(top(-3.94, 3.00, 0.002), (0.03, 0.03, 0.003))
# A brush pot, and brushes hanging from their rack.
soup(bamboo_mat).spin(top(-4.24, 2.86, 0.002), [(0.052, 0), (0.052, 0.13), (0.044, 0.13), (0.044, 0.02)], 10)
for k in range(4):
    a = 0.8 + k * 1.6
    foot, head = Vector(top(-4.24 + 0.012 * math.cos(a), 2.86 + 0.012 * math.sin(a), 0.03)), Vector(top(-4.24 + 0.05 * math.cos(a), 2.86 + 0.05 * math.sin(a), 0.27))
    soup(bamboo_mat).rod(foot, head, 0.007, 5)
    soup(ink_mat).rod(head, head + (head - foot).normalized() * 0.05, 0.010, 5, 0.002)
rack = soup(zitan_mat)
for y in (3.36, 3.74):
    rack.box(top(-4.26, y, 0.012), (0.12, 0.035, 0.02))
    rack.box(top(-4.26, y, 0.19), (0.024, 0.024, 0.34))
rack.box(top(-4.26, 3.55, 0.365), (0.028, 0.46, 0.026))
rack.box(top(-4.26, 3.55, 0.06), (0.02, 0.356, 0.02))
for k in range(5):
    y = 3.43 + k * 0.06
    tall = 0.20 + 0.03 * (k % 3)
    soup(bamboo_mat).rod(top(-4.26, y, 0.35), top(-4.26, y, 0.35 - tall), 0.007, 5)
    soup(paper_mat if k % 2 else ink_mat).rod(top(-4.26, y, 0.35 - tall), top(-4.26, y, 0.30 - tall), 0.010, 5, 0.002)
# Rolled paintings wait at the window end.
for at, turn_by, length in (((-4.16, 4.34, 0.032), 0.10, 0.345), ((-4.06, 4.37, 0.032), -0.14, 0.38), ((-4.11, 4.355, 0.086), 0.0, 0.40)):
    way = Vector((math.cos(turn_by), math.sin(turn_by), 0)) * length / 2
    soup(paper_mat).rod(Vector(top(*at)) - way, Vector(top(*at)) + way, 0.028, 7)
    soup(indigo_mat).rod(Vector(top(*at)) - way * 0.15, Vector(top(*at)) + way * 0.15, 0.030, 7)
# The curio shelf: a cupboard below, uneven pigeonholes above.
SHELF_Y, SHELF_W, SHELF_X, SHELF_D, SHELF_H = 0.36, 1.64, -4.22, 0.36, 2.05
case = soup(pear_mat)
board = 0.032


def level(z, u0, u1):
    case.box((SHELF_X, SHELF_Y + (u0 + u1) / 2, z), (SHELF_D, u1 - u0 - board - 0.004, board))


def upright(u, z0, z1):
    case.box((SHELF_X, SHELF_Y + u, (z0 + z1) / 2), (SHELF_D, board, z1 - z0 - board - 0.004))


for u in (0.0, SHELF_W):
    case.box((SHELF_X, SHELF_Y + u, SHELF_H / 2 + 0.002), (SHELF_D + 0.01, board + 0.008, SHELF_H))
for z in (0.14, 0.58, SHELF_H - board / 2):
    level(z, 0, SHELF_W)
upright(1.10, 0.58, SHELF_H - board / 2)
upright(0.62, 0.58, 1.16)
upright(0.46, 1.50, SHELF_H - board / 2)
level(1.16, 0, 1.10)
level(1.50, 0, 1.10)
level(0.98, 1.10, SHELF_W)
level(1.46, 1.10, SHELF_W)
# The cupboard: two panelled doors with round brass plates, and an apron between the feet.
case.box((SHELF_X + 0.14, SHELF_Y + SHELF_W / 2, 0.36), (0.02, SHELF_W - board - 0.006, 0.40))
for u in (0.42, 1.22):
    case.box((SHELF_X + 0.156, SHELF_Y + u, 0.36), (0.012, 0.66, 0.30))
soup(bronze_mat).spin((SHELF_X + 0.165, SHELF_Y + SHELF_W / 2, 0.36), [(0.07, 0), (0.07, 0.008)], 10, TO_X)
case.box((SHELF_X + 0.15, SHELF_Y + SHELF_W / 2, 0.085), (0.02, SHELF_W - 0.16, 0.06))
shelf = lambda u, z, dx=0.0: (SHELF_X + 0.02 + dx, SHELF_Y + u, z + board / 2 + 0.002)
# Blue-and-white jar; books and a seal stone; a rock on its stand; rolled scrolls and a teapot.
porcelain(shelf(0.31, 0.58), [(0.07, 0), (0.09, 0.02), (0.135, 0.13), (0.14, 0.20), (0.10, 0.29), (0.06, 0.33), (0.065, 0.36), (0.075, 0.37)], white_mat, ((0.08, 0.2), (0.36, 0.62), (0.86, 1.0)), cobalt_mat)
books(shelf(0.86, 0.58), UP, 4)
soup(jade_mat).box(shelf(0.86, 0.58 + 0.12 + 0.03, 0.02), (0.035, 0.035, 0.06))
soup(zitan_mat).box(shelf(1.37, 0.58, 0.0), (0.20, 0.24, 0.03))
for dx, dy, dz, r, h in ((0, 0, 0.12, 0.075, 0.10), (0.01, 0.045, 0.22, 0.06, 0.07), (-0.01, -0.04, 0.25, 0.045, 0.09), (0, 0.01, 0.33, 0.04, 0.05)):
    soup(rock_mat).blob(Vector(shelf(1.37, 0.58)) + Vector((dx, dy, dz)), r, h, 6, 3)
for k, (du, dz) in enumerate(((0.0, 0.0), (0.07, 0.0), (0.035, 0.06))):
    centre = Vector(shelf(0.30 + du, 1.16)) + Vector((0, 0, 0.034 + dz))
    soup(paper_mat).rod(centre - Vector((0.15, 0, 0)), centre + Vector((0.15, 0, 0)), 0.032, 7)
    soup((crimson_mat, indigo_mat, ochre_mat)[k]).rod(centre + Vector((0.151, 0, 0)), centre + Vector((0.16, 0, 0)), 0.034, 7)
teapot = Vector(shelf(0.82, 1.16))
soup(clay_mat).spin(teapot, [(0.05, 0), (0.075, 0.02), (0.08, 0.06), (0.06, 0.10), (0.03, 0.11), (0.012, 0.13), (0.018, 0.145)], 10)
soup(clay_mat).rod(teapot + Vector((0, 0.07, 0.05)), teapot + Vector((0, 0.14, 0.10)), 0.014, 5, 0.008)
soup(clay_mat).hoop(teapot + Vector((0, -0.095, 0.06)), 0.035, 0.008, TO_X, 8, 4)
# A jade-green vase, a small penjing, a bronze tripod, and a painted dish on its stand.
porcelain(shelf(1.37, 0.98), [(0.04, 0), (0.055, 0.015), (0.085, 0.12), (0.075, 0.20), (0.03, 0.27), (0.028, 0.33), (0.045, 0.36)], jade_mat)
soup(clay_mat).box(shelf(1.37, 1.46, 0.0), (0.16, 0.26, 0.05))
soup(moss_mat).box(shelf(1.37, 1.46 + 0.029, 0.0), (0.14, 0.24, 0.012))
pine(Vector(shelf(1.37, 1.46)) + Vector((0, 0.04, 0.03)), 0.62)
tripod = Vector(shelf(0.23, 1.50))
soup(bronze_mat).spin(tripod + Vector((0, 0, 0.06)), [(0.05, 0), (0.085, 0.03), (0.09, 0.09), (0.08, 0.10), (0.095, 0.115)], 10)
for k in range(3):
    a = k * TAU / 3 + 0.5
    soup(bronze_mat).rod(tripod + Vector((0.06 * math.cos(a), 0.06 * math.sin(a), 0.075)), tripod + Vector((0.07 * math.cos(a), 0.07 * math.sin(a), 0)), 0.016, 5, 0.011)
for dy in (-0.085, 0.085):
    soup(bronze_mat).box(tripod + Vector((0, dy, 0.20)), (0.02, 0.016, 0.06))
dish = Vector(shelf(0.78, 1.50)) + Vector((-0.04, 0, 0.19))
lean_back = Matrix.Rotation(math.radians(78), 3, "Y")
soup(white_mat).spin(dish, [(0.05, -0.012), (0.15, 0.0), (0.165, 0.014)], 14, lean_back)
soup(cobalt_mat).spin(dish + lean_back @ Vector((0, 0, 0.018)), [(0.11, 0.0), (0.11, 0.004)], 14, lean_back)
soup(white_mat).spin(dish + lean_back @ Vector((0, 0, 0.026)), [(0.06, 0.0), (0.06, 0.004)], 14, lean_back)
soup(zitan_mat).box(Vector(shelf(0.78, 1.50)) + Vector((-0.02, 0, 0.02)), (0.10, 0.20, 0.035))

# --- Starboard: the altar table under the planter and the jug ------------------------------------
room("East wall | herbalist altar table")
adopt_planter()
dark = soup(zitan_mat)
T0, T1, TX0, TX1 = 2.66, 4.46, 3.812, 4.43
dark.span((TX0, T0, BENCH - 0.04), (TX1, T1, BENCH), 5)
for y, sign in ((T0, -1), (T1, 1)):
    # Everted flanges curl up at both ends like the eaves of a roof.
    curl = ((-0.10, 0.003), (0.0, 0.003), (0.035, 0.028), (0.046, 0.074), (0.030, 0.078), (0.014, 0.042), (-0.03, 0.024), (-0.10, 0.014))
    plate("Everted flange", [(y + sign * dy, BENCH + dz) for dy, dz in curl], TX0, TX1, zitan_mat)
LEGS, NEAR, FAR = (T0 + 0.34, T1 - 0.34), TX0 + 0.05, TX1 - 0.05
for y in LEGS:
    # Slender legs, tied front to back by a pair of stretchers.
    for x in (NEAR, FAR):
        dark.span((x - 0.02, y - 0.026, 0.004), (x + 0.02, y + 0.026, BENCH - 0.044), 4)
    for z in (0.20, 0.36):
        dark.box(((NEAR + FAR) / 2, y, z), (FAR - NEAR - 0.044, 0.026, 0.026))
    # A cloud head hangs beside each leg under the apron.
    for sign in (-1, 1):
        cloud = ((0.028, -0.068), (0.20, -0.068), (0.17, -0.10), (0.12, -0.115), (0.10, -0.16), (0.06, -0.18), (0.045, -0.235), (0.028, -0.26))
        plate("Cloud head", [(y + sign * dy, BENCH + dz) for dy, dz in cloud], NEAR - 0.009, NEAR + 0.009, zitan_mat)
for x in (NEAR, FAR):
    # The apron: a rail under the top, and between the legs a pierced band of short posts.
    for a, b in ((T0 + 0.06, LEGS[0] - 0.028), (LEGS[0] + 0.028, LEGS[1] - 0.028), (LEGS[1] + 0.028, T1 - 0.06)):
        dark.span((x - 0.009, a, BENCH - 0.066), (x + 0.009, b, BENCH - 0.044), 2)
    a, b = LEGS[0] + 0.215, LEGS[1] - 0.215
    dark.span((x - 0.008, a, BENCH - 0.128), (x + 0.008, b, BENCH - 0.110), 2)
    for k in range(6):
        dark.box((x, a + 0.01 + (b - a - 0.02) * k / 5, BENCH - 0.088), (0.014, 0.016, 0.04))
# A bronze incense burner on its stand, and a celadon vase of plum blossom.
burner = Vector((4.08, 4.24, BENCH + 0.002))
soup(zitan_mat).spin(burner, [(0.085, 0), (0.095, 0.012), (0.08, 0.024)], 10)
bronze = soup(bronze_mat)
bronze.spin(burner + Vector((0, 0, 0.065)), [(0.035, 0), (0.075, 0.02), (0.085, 0.06), (0.07, 0.075), (0.082, 0.09)], 10)
for k in range(3):
    a = k * TAU / 3
    bronze.rod(burner + Vector((0.05 * math.cos(a), 0.05 * math.sin(a), 0.075)), burner + Vector((0.058 * math.cos(a), 0.058 * math.sin(a), 0.024)), 0.014, 5, 0.01)
for dy in (-0.082, 0.082):
    bronze.box(burner + Vector((0, dy, 0.165)), (0.022, 0.014, 0.05))
bronze.spin(burner + Vector((0, 0, 0.157)), [(0.07, 0), (0.04, 0.03), (0.012, 0.04), (0.018, 0.058)], 8)
vase = Vector((4.25, 2.84, BENCH + 0.002))
porcelain(vase, [(0.04, 0), (0.05, 0.015), (0.062, 0.10), (0.085, 0.22), (0.07, 0.28), (0.026, 0.31), (0.024, 0.34), (0.036, 0.355)], celadon_mat)
neck = vase + Vector((0, 0, 0.34))
twigs = [[(0, 0, 0), (0.02, -0.05, 0.22), (0.06, -0.02, 0.42), (0.03, 0.03, 0.62)], [(0, 0, 0), (0.03, 0.06, 0.18), (0.07, 0.14, 0.30), (0.06, 0.20, 0.46)],
         [(0.02, -0.05, 0.22), (0.07, -0.13, 0.33), (0.08, -0.16, 0.47)], [(0.06, -0.02, 0.42), (0.10, 0.05, 0.52)]]
for twig in twigs:
    points = [neck + Vector(p) for p in twig]
    soup(bark_mat).run(points, 0.009, 4)
    for a, b in zip(points, points[1:]):
        for t in (0.35, 0.8):
            soup(blossom_mat).blob(a + (b - a) * t + Vector((rng.uniform(-0.015, 0.0), rng.uniform(-0.015, 0.015), 0.012)), 0.02, 0.014, 5, 2)

# --- Where the hearth stood: a tall flower stand with a penjing pine -----------------------------
room("Kettle")
STAND = (4.11, 0.94)
hoof_table(zitan_mat, (STAND[0], STAND[1], 0.004), (0.38, 0.38, 1.02), UP, 0.042, hump=False)
for sx in (-1, 1):
    soup(zitan_mat).box((STAND[0] + sx * 0.149, STAND[1], 0.20), (0.026, 0.25, 0.026))
    soup(zitan_mat).box((STAND[0], STAND[1] + sx * 0.149, 0.20), (0.25, 0.026, 0.026))
soup(clay_mat).box((STAND[0], STAND[1], 1.033), (0.24, 0.30, 0.014))
for sx in (-1, 1):
    for sy in (-1, 1):
        soup(clay_mat).box((STAND[0] + sx * 0.09, STAND[1] + sy * 0.12, 1.018), (0.03, 0.03, 0.014))
soup(clay_mat).box((STAND[0], STAND[1], 1.075), (0.26, 0.32, 0.07))
soup(moss_mat).box((STAND[0], STAND[1], 1.112), (0.235, 0.295, 0.012))
soup(rock_mat).blob((STAND[0] + 0.05, STAND[1] - 0.09, 1.135), 0.05, 0.035, 6, 3)
pine((STAND[0] - 0.02, STAND[1] + 0.03, 1.114), 1.05)

# --- The sitter's luohan bed ---------------------------------------------------------------------
room("South wall | scholar's studio luohan bed")
# The front edge stays 0.35 m clear of the crystal ball's stand at the sitter's right.
BED_X, BED_Y0, BED_Y1 = 1.45, -2.27, -1.44
BED_MID = (BED_Y0 + BED_Y1) / 2
bed = soup(pear_mat)
bed.span((-BED_X, BED_Y0, 0.33), (BED_X, BED_Y1, 0.41), 6)
bed.span((-BED_X + 0.05, BED_Y0 + 0.05, 0.303), (BED_X - 0.05, BED_Y1 - 0.05, 0.327), 6)
for sy, y in ((-1, BED_Y0 + 0.04), (1, BED_Y1 - 0.04)):
    bed.span((-BED_X + 0.135, y - 0.03, 0.215), (BED_X - 0.135, y + 0.03, 0.30), 6)
    for sx in (-1, 1):
        x = sx * (BED_X - 0.075)
        bed.box((x, y - sy * 0.02, 0.17), (0.11, 0.10, 0.26))
        bed.box((x - sx * 0.012, y - sy * 0.03, 0.022), (0.13, 0.12, 0.036))
for sx in (-1, 1):
    bed.span((sx * (BED_X - 0.04) - 0.03, BED_Y0 + 0.135, 0.215), (sx * (BED_X - 0.04) + 0.03, BED_Y1 - 0.135, 0.30), 2)
soup(cane_mat).span((-BED_X + 0.07, BED_Y0 + 0.085, 0.412), (BED_X - 0.07, BED_Y1 - 0.03, 0.432), 6)
soup(indigo_mat).span((-0.44, BED_Y0 + 0.14, 0.434), (0.44, BED_Y1 - 0.05, 0.462), 2)
soup(ochre_mat).span((-0.46, BED_Y0 + 0.13, 0.433), (0.46, BED_Y1 - 0.04, 0.446), 2)
# The railing on three sides: a taller middle screen at the back, lower wings and arms.
RAIL = 0.413
fret(pear_mat, (-0.66, BED_Y0 + 0.03), (0.66, BED_Y0 + 0.03), RAIL, 0.97, 0.042, 0.22)
for sx in (-1, 1):
    fret(pear_mat, (sx * 0.664, BED_Y0 + 0.03), (sx * (BED_X - 0.008), BED_Y0 + 0.03), RAIL, 0.85, 0.042, 0.26)
    fret(pear_mat, (sx * (BED_X - 0.03), BED_Y0 + 0.055), (sx * (BED_X - 0.03), BED_Y1 - 0.03), RAIL, 0.77, 0.042, 0.28)
# A bolster at the port arm, cushions against the back.
bolster = soup(crimson_mat)
bolster.rod((-1.24, BED_Y0 + 0.12, 0.535), (-1.24, BED_Y1 - 0.14, 0.535), 0.10, 10)
for y in (BED_Y0 + 0.118, BED_Y1 - 0.138):
    soup(ochre_mat).spin((-1.24, y, 0.535), [(0.075, -0.004), (0.075, 0.004)], 10, TO_Y)
for x, mat in ((-0.66, indigo_mat), (0.40, crimson_mat)):
    soup(mat).box((x, BED_Y0 + 0.16, 0.62), (0.40, 0.09, 0.36), Matrix.Rotation(math.radians(14), 3, "X"))
# The kang table at the starboard end, set for tea beside an open book.
KANG = (1.02, -1.86, 0.434)
hoof_table(zitan_mat, KANG, (0.58, 0.38, 0.26), UP, 0.036, hump=False, top=0.03, apron=0.04)
tea = Vector((KANG[0] + 0.12, KANG[1] + 0.05, KANG[2] + 0.262))
soup(clay_mat).spin(tea, [(0.04, 0), (0.06, 0.015), (0.065, 0.05), (0.05, 0.08), (0.025, 0.088), (0.01, 0.10), (0.015, 0.112)], 10)
soup(clay_mat).rod(tea + Vector((-0.055, 0, 0.04)), tea + Vector((-0.11, 0, 0.08)), 0.012, 5, 0.007)
soup(clay_mat).hoop(tea + Vector((0.078, 0, 0.05)), 0.03, 0.007, TO_Y, 8, 4)
for dx, dy in ((-0.16, -0.08), (-0.07, -0.12)):
    soup(white_mat).spin(tea + Vector((dx, dy, 0)), [(0.014, 0), (0.028, 0.03), (0.03, 0.034)], 8)
books((KANG[0] - 0.15, KANG[1] + 0.06, KANG[2] + 0.262), Matrix.Rotation(0.2, 3, "Z"), 2, (0.15, 0.22, 0.022))

# --- Light for the bake ---------------------------------------------------------------------------
room(None)
# Sunset over the opening, diffuse sky along the two open sides. A wide
# overhead bounce keeps the ceiling legible when the film dims the room.
window_light("Low sun", (1.6, 6.24, 4.04), (1.2, 1.3), 665, (1.0, 0.72, 0.45),
             (math.radians(-59), 0, math.radians(-12)))
window_light("Open sky", (0, 4.93, 3.38), (5.3, 2.42), 475, (1.0, 0.91, 0.77), (math.radians(-74), 0, 0))
for sign in (-1, 1):
    window_light("Lake bounce", (sign * 4.81, 2.48, 2.36), (4.24, 2.58), 255, (0.74, 0.89, 0.96),
                 (math.radians(-80), 0, -sign * math.pi / 2))
window_light("Floor bounce", (0, 1.6, 0.44), (6.0, 5.0), 215, (1.0, 0.78, 0.59), (math.pi, 0, 0))
window_light("Study light", (0, 0.53, 2.82), (6.0, 2.22), 106, (1.0, 0.90, 0.76))
window_light("Room bounce", (0, 0.18, 2.5), (6.5, 3.2), 158, (0.98, 0.85, 0.72), (math.pi / 2, 0, 0))

finish("scholar_studio")
