"""The firefly keeper's perch. A fork of the oldest chestnut carries a sail,
a split-log settle, a spyglass, and the bridge up to the next nest.
The rest of the forest is built in concepts/tree_house.gd.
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
floor_mats = [material("Floor board honey", (0.66, 0.46, 0.24)), material("Floor board amber", (0.54, 0.36, 0.18)), material("Floor board pale", (0.70, 0.56, 0.34))]
subfloor_mat = material("Subfloor", (0.04, 0.03, 0.02))
firefly_mat = material("Firefly glow", (1.0, 0.82, 0.30), glow=2.0)
jar_mat = material("Jar glass", (0.55, 0.42, 0.12), glow=1.0)
bulb_mat = material("String bulb", (1.0, 0.70, 0.30), glow=2.0)
iron_mat = material("Stove iron", (0.09, 0.09, 0.10))
brass_mat = material("Brass", (0.78, 0.58, 0.24), 0.3, 0.8)
fleece_mat = material("Sheepskin", (0.86, 0.80, 0.66))
fleece_hem_mat = material("Sheepskin hem", (0.50, 0.42, 0.30))
pelt_mat = material("Dark pelt", (0.36, 0.26, 0.18))
pelt_hem_mat = material("Dark pelt hem", (0.18, 0.12, 0.08))
patch_mats = [material("Patch madder", (0.66, 0.20, 0.14)), material("Patch mustard", (0.80, 0.58, 0.16)),
              material("Patch moss", (0.32, 0.44, 0.18)), material("Patch indigo", (0.20, 0.30, 0.46))]
basket_mat = material("Basket", (0.66, 0.52, 0.28))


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



# The boards follow the grain in the timber image. The crooked ends overhang the rim.
collection("Fabric | lookout deck")
DECK = 5.47
sheet("Dark between the boards", (-5.29, -3.20, -.082), (10.59, 0, 0), (0, 8.62, 0), subfloor_mat, 1.1)
floor = [Soup() for _ in floor_mats]
for i in range(40):
    x = -5.30 + i * .265
    stations = [-3.22, -1.57 + i % 4 * .68, 1.86 + (i + 1) % 5 * .53, DECK + rng.uniform(-.03, .04)]
    for y0, y1 in zip(stations, stations[1:]):
        board(rng.choice(floor), (x, y0, 0), X, Z, Y, .258, y1 - y0 - .009, .075,
              slant=rng.uniform(-.004, .004), bow=.003, wobble=.004)
build_all(floor, floor_mats, "Chestnut deck")
for y in (-3.05, -1.1, 1.2, 3.4, 5.24):
    beam("Joist", (-5.37, y, -.20), (5.37, y, -.20), .24, .25, branch_mat)


def spar(a, b, radius=.026, mat=rope_mat, sides=6):
    limb("Binding", [(*a, radius), (*b, radius)], mat, sides, 1, .02, 0)


def binding(p, radius, turns=2):
    # One continuous whipping around the upright, tucked under a diagonal turn.
    ctl = []
    for i in range(turns * 9 + 1):
        a = i * math.tau / 9
        ctl.append((p[0] + math.cos(a) * radius, p[1] + math.sin(a) * radius, p[2] + i * .004, .024))
    limb("Whipping", ctl, rope_mat, 5, 1, .02, 0)


def railing(posts):
    for x, y in posts:
        top = rng.uniform(.82, .97)
        limb("Coppice upright", [(x, y, -.13, .097), (x + .018, y, .38, .076), (x, y, top, .071)], branch_mat, 8, 2)
        binding((x, y, .675), .083)
    for a, b in zip(posts, posts[1:]):
        mid = (Vector(a) + Vector(b)) * .5
        for height, size in ((.72, .035), (.35, .021)):
            limb("Slack hemp", [(*a, height, size), (*mid, height - .13, size), (*b, height, size)], rope_mat, 5, 4, .01, 0)


railing([(-5.12, -2.24), (-5.12, -.70), (-5.12, 1.02), (-5.12, 2.92), (-5.12, 5.19),
         (-3.17, 5.19), (-1.44, 5.19), (.18, 5.19), (1.79, 5.19), (3.43, 5.19)])
railing([(4.98, 5.19), (5.12, 3.61), (5.12, 1.76), (5.12, .08), (5.12, -1.68), (5.12, -3.02),
         (3.66, -3.02), (1.65, -3.02), (-1.82, -3.02), (-3.81, -3.02), (-5.12, -2.24)])

# The bench is set against the heartwood. The boughs leave the gallery open above and on the right.
collection("Fabric | three old stems")
limb("Heartwood", [(-.5, -4.75, -5., 2.26), (-.25, -4.47, .4, 1.87), (-.42, -4.12, 3.44, 1.60),
                   (1.14, -4.0, 6.7, 1.24), (.61, -4.5, 11.4, .76), (1.46, -4.8, 16., .54)], bark_mat, 19, 4)
limb("Low fork", [(-.5, -4.15, -1., 1.30), (-2.48, -3.21, .78, 1.02), (-3.20, -2.82, 3.7, .87),
                  (-5.05, -1.73, 6.3, .59), (-5.68, .73, 8., .25)], bark_mat, 13, 4)
limb("High fork", [(.5, -4.17, -.5, 1.18), (2.58, -3.26, 2.07, .94), (3.81, -2.37, 4.45, .75),
                   (5.18, -2.80, 6.12, .49), (6.30, -2.98, 9.30, .20)], bark_mat, 12, 4)
limb("North stem", [(-6.21, 2.96, -7., 1.38), (-5.37, 2.73, .09, 1.22), (-5.52, 2.65, 2.32, 1.10),
                    (-5.39, 2.79, 4.36, .89), (-5.93, 4., 7.21, .74), (-5.74, 3.36, 13., .49)], bark_mat, 18, 4)
keeper = limb("Keeper's branch", [(-5.35, 2.52, 2.87, .46), (-4.52, 4.55, 3.86, .36), (-3.62, 5.82, 4.16, .26),
                         (-2.21, 6.66, 4.59, .20), (-.82, 7.44, 5.22, .12), (.66, 7.68, 5.41, .03)], branch_mat, 11, 3)
keeper.location.y += .08
limb("Crossing branch", [(-5.46, 3.21, 6.40, .58), (-2.60, 3.88, 5.85, .35), (-.33, 4.06, 6.33, .24),
                         (1.54, 5.12, 7.21, .14), (3.15, 6.55, 7.52, .05)], branch_mat, 10, 3)
limb("Spar", [(-3.40, -2.89, 3.85, .38), (-4.68, -1.31, 4.46, .27), (-4.33, .72, 4.65, .20),
              (-5.04, 2.56, 4.74, .17)], branch_mat, 9, 3)
boom = limb("Canopy boom", [(3.49, -2.49, 4.62, .33), (4.21, -.22, 5.27, .23), (4.86, 1.02, 5.31, .13),
                     (5.39, 2.13, 5.16, .04)], branch_mat, 8, 3)
boom.location.z += .35
# Woven triangular rain fly. Vertical folds follow each segment between the three high ties.
sail = material("Sail flax", (.65, .49, .27))
centre = Vector((-.52, -.47, 5.28))
ties = [Vector(p) for p in [(-4.9, 2.41, 5.77), (4.54, 1.05, 5.39), (2.14, -3.33, 5.87), (-3.34, -3.07, 5.75)]]
for p, q in zip(ties, ties[1:] + ties[:1]):
    pts, faces, rail = [], [], []
    for i in range(17):
        f = i / 16
        edge = p.lerp(q, f).lerp(centre, .24 * math.sin(math.pi * f))
        edge.z -= .28 * math.sin(math.pi * f)
        rail.append((*edge, .039))
        for j in range(9):
            pt = centre.lerp(edge, (j + .01) / 8.01)
            pt.z += .042 * math.cos(i * math.pi) * j / 8
            pts.append(pt)
            if i and j:
                k = len(pts) - 1
                faces.append((k - 10, k - 1, k, k - 9))
    face(mesh("Hemp rain fly", pts, faces, sail), lambda c: (c.x, c.y, 0))
    limb("Selvedge", rail, rope_mat, 5, 1)
spar(centre, (-.47, -3.70, 6.0), .05)


def lantern(at, hang, scale):
    x, y, z = at
    def point(t):
        return (x, y, z + t * scale)
    spar(point(.43), hang, .013, rope_mat, 5)
    def spin(label, profile, mat):
        return lathe(label, at, [(r * scale, h * scale) for r, h in profile], mat, 10)
    bulb = spin("Glowworm bell", [(.06, -.31), (.19, -.22), (.245, .04), (.20, .25), (.115, .32)], bulb_mat)
    bulb.visible_shadow = False
    spin("Bronze hat", [(.25, .21), (.25, .24), (.11, .35), (.066, .36), (.054, .45)], iron_mat)
    spin("Fitted foot", [(.049, -.41), (.074, -.34), (.196, -.24), (.196, -.205)], brass_mat)
    for i in range(5):
        v = Vector((math.cos(i * math.tau / 5), math.sin(i * math.tau / 5), 0))
        limb("Cage", [(*(Vector(point(h)) + v * scale * r), .015 * scale)
                      for r, h in ((.18, -.235), (.25, .024), (.22, .23))], iron_mat, 5, 2)
    glow("Warm bell", at, 38 * scale, (1., .56, .153), .26 * scale)


lantern((-3.46, 5.91, 2.34), (-3.46, 5.91, 4.18), 1.33)
lantern((-2.65, 6.45, 3.24), (-2.65, 6.45, 4.47), .72)
lantern((-4.33, .59, 2.38), (-4.33, .59, 4.63), .95)
lantern((4.71, .74, 2.24), (4.71, .74, 5.31), 1.10)
lantern((2.52, -2.06, 1.82), (2.97, -2.76, 2.64), .68)
lantern((-2.24, -1.99, 1.58), (-2.53, -2.60, 2.20), .71)
for a, b, sag in [((-4.13, 5.10, 4.01), (4.81, 6.72, 5.21), .88),
                   ((4.81, 6.72, 5.21), (4.67, .64, 5.21), .68),
                   ((4.67, .64, 5.21), (4.24, -2.88, 5.38), .52)]:
    # Where the festoon crosses the front clearance it follows the outside of the bough.
    points = []
    for i in range(21):
        p = Vector(a).lerp(Vector(b), i / 20) - Z * sag * math.sin(i * math.pi / 20)
        points.append((*p, .014))
        if i % 2:
            bead("Festival light", p - Z * .08, (.061, .06, .11), bulb_mat)
    limb("Hemp festoon", points, rope_mat, 4, 1)
limb("Bridge anchor", [(4.97, 5.24, -.15, .15), (4.98, 5.41, 2.57, .12), (4.8, 6.72, 5.25, .075)], branch_mat, 8, 4)


# Keep all overhanging limbs behind the full, rotated picture, including the three
# ceiling samples just behind its nearest setting. The seat itself is independent.
def recess(p):
    t = min(1., max(0., (-p.y - 1.2) / .59))
    t *= min(1., max(0., (p.z - .62) / .57))
    t *= min(1., max(0., (4.34 - abs(p.x)) / .67))
    p.y -= .84 * t
    return p


bpy.context.view_layer.update()
for obj in bpy.data.collections["Fabric | three old stems"].objects:
    if obj.type == "LIGHT":
        obj.location = recess(obj.location.copy())
    elif obj.type == "MESH":
        inverse = obj.matrix_world.inverted()
        for vertex in obj.data.vertices:
            vertex.co = inverse @ recess(obj.matrix_world @ vertex.co)
        obj.data.update()

# A basket of saplings on the side bench. The greenhouse pieces themselves are inherited.
collection("East wall | herbalist grafting bench")
adopt_planter()
block("Slab", (4.163, 3.46, BENCH - .05), (.70, 2.05, .10), plank_mats[0], .019)
for x in (3.94, 4.37):
    for y in (2.57, 4.33):
        limb("Grafting leg", [(x, y, 0., .073), (x + .026, y, .47, .06), (x, y, BENCH - .068, .072)], branch_mat, 7, 2)
        binding((x, y, .72), .078, 2)
    spar((x, 2.5, .715), (x, 4.43, .715), .054, branch_mat)
for y in (2.96, 3.91):
    lathe("Seed basket", (4.13, y, 0.), [(.22, 0.), (.24, .08), (.271, .48), (.275, .50), (.24, .49), (.22, .29)], basket_mat, 14)
    for i in range(5):
        z = rng.uniform(.34, .48)
        bead("Fruit", (4.13 + .115 * math.sin(i * 1.4), y + .115 * math.cos(i * 1.4), z), (.09, .09, .117), patch_mats[i % 3])

# A brass telescope, silhouetted against the bay to port.
collection("West wall | scout's scope")
apex = Vector((-4.36, 4.06, 1.29))
for foot in ((-3.91, 3.72), (-4.87, 3.81), (-4.23, 4.72)):
    spar((*foot, .01), apex, .042, plank_mats[2])
aim = Vector((.27, .93, .18)).normalized()
scope = lathe("Spyglass", apex - aim * .52 + Z * .06, [(.044, 0.), (.044, .19), (.086, .21), (.092, .62), (.12, .64), (.13, 1.04), (.16, 1.06), (.16, 1.20)], brass_mat, 12)
scope.rotation_euler = aim.to_track_quat("Z", "Y").to_euler()
for pos, radius in ((.015, .057), (.31, .10), (.67, .125), (1.17, .166)):
    spar(scope.location + aim * pos, scope.location + aim * (pos + .042), radius, iron_mat, 12)

collection("Kettle")
# A little writing stump with a seed catalogue and a jar of fireflies.
lathe("Writing stump", (4.36, .90, 0), [(.44, 0.), (.39, .24), (.26, .63), (.33, .73)], bark_mat, 12)
lathe("Writing slab", (4.36, .90, .73), [(.50, 0.), (.53, .02), (.53, .09), (.50, .11)], plank_mats[0], 14)
jar((4.43, 1.21, .84))
for i in range(3):
    p = (4.29 + i * .028, .76, .854 + .062 * i)
    angle = .21 * (i - 1)
    for off, m in [(.0, patch_mats[i]), (.028, fleece_mat), (.056, patch_mats[i])]:
        block("Seed catalogue", (p[0], p[1], p[2] + off), (.32, .44, .048 if off == .028 else .009), m).rotation_euler.z = angle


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


# Amber lanterns scatter across the deck, with soft blue light from the ravine.
window_light("Mist", (1.54, 5.98, 4.41), (7.1, 4.3), 572, (.88, .95, 1.), (math.radians(-66), 0, 0))
window_light("Dusk", (5.21, 1.72, 2.56), (4.2, 3.8), 211, (1., .70, .39), (0, math.radians(80), 0))
window_light("Under leaves", (-.21, .41, 4.88), (4.9, 4.81), 152, (.58, .75, 1.))
glow("Warm reflection", (-3.53, 3.7, 1.58), 62, (1., .58, .17), .82)
glow("Nest lamp", (-.06, -1.42, 2.41), 39, (1., .68, .34), .57)
finish("tree_house")
