"""Sun temple skin of the attic: the inner hall of a river temple at dusk (an original design).

Two rows of papyrus-bundle columns carry stone architraves under a flat ceiling painted with gold
stars; the walls are ashlar with a painted register; the front wall is a battered pylon doorway
with a cavetto cornice and a winged disc, open to the river. Fire bowls light it. Run through
bake_skin.py.
"""
import math
import sys
from pathlib import Path

import bpy
from mathutils import Vector

sys.path.append(str(Path(__file__).resolve().parents[1]))
from skin_kit import *  # noqa: F401,F403

CEILING = 4.62
# One texture tile is 1.111 m tall: the painted register fills exactly the second tile up the wall.
BAND = (1.0 / 0.9, 2.0 / 0.9)
COLUMN_X, COLUMN_Y = 3.95, (-0.60, 1.85)
ABACUS = 3.92
DOOR = [(-2.60, 0.10), (2.60, 0.10), (2.32, 3.60), (-2.32, 3.60)]
BOWLS = [(-2.60, -1.75), (2.60, -1.75), (-3.66, 0.05), (3.66, 0.05)]
GUARDIANS = [(-3.75, 4.40), (3.75, 4.40)]
begin((0.02, 0.012, 0.02))

stone_mat = material("Sandstone", (0.74, 0.62, 0.42))
beam_mat = material("Sandstone architrave", (0.70, 0.58, 0.40))
shaft_mat = material("Sandstone column", (0.78, 0.64, 0.42))
relief_mat = material("Painted relief", (0.76, 0.64, 0.44))
floor_mat = material("Stone flag", (0.56, 0.46, 0.34))
frieze_mat = material("Painted frieze", (0.80, 0.72, 0.56))
throne_mat = material("Throne gold", (0.74, 0.52, 0.16), 0.3, 0.9)
throne_shade_mat = material("Throne gold shade", (0.44, 0.28, 0.08), 0.4, 0.9)
flame_deep_mat = material("Flame deep", (1.0, 0.30, 0.06), 0.3, glow=3.0)
ceiling_mat = material("Star ceiling", (0.12, 0.20, 0.50))
gold_mat = material("Gilding", (0.90, 0.68, 0.22), 0.3, 0.9)
lapis_mat = material("Lapis paint", (0.10, 0.17, 0.50))
turquoise_mat = material("Turquoise paint", (0.10, 0.56, 0.54))
capital_mat = material("Capital paint", (0.08, 0.40, 0.62))
red_mat = material("Red ochre paint", (0.62, 0.18, 0.10))
ochre_mat = material("Yellow ochre paint", (0.82, 0.58, 0.18))
white_mat = material("Gypsum white", (0.86, 0.82, 0.72))
basalt_mat = material("Basalt", (0.10, 0.10, 0.12), 0.3)
bronze_mat = material("Bronze", (0.50, 0.32, 0.14), 0.35, 0.9)
flame_mat = material("Flame", (1.0, 0.56, 0.12), 0.3, glow=3.0)
flame_core_mat = material("Flame heart", (1.0, 0.82, 0.36), 0.3, glow=3.0)
coal_mat = material("Charcoal", (0.5, 0.08, 0.02), 0.6, glow=1.0)
alabaster_mat = material("Alabaster", (0.84, 0.78, 0.64))
jar_mat = material("Painted jar", (0.70, 0.42, 0.24))
chest_mat = material("Painted chest", (0.62, 0.44, 0.22))
niche_mat = material("Niche lapis", (0.08, 0.13, 0.40))
bread_mat = material("Offering bread", (0.74, 0.54, 0.30))


def surface(name, point, nu, nv, mat, toward):
    """A gridded one-sided surface through point(u, v), u and v from 0 to 1."""
    verts = [point(i / nu, j / nv) for j in range(nv + 1) for i in range(nu + 1)]
    faces = [(j * (nu + 1) + i, j * (nu + 1) + i + 1, (j + 1) * (nu + 1) + i + 1, (j + 1) * (nu + 1) + i)
             for j in range(nv) for i in range(nu)]
    return face(mesh(name, verts, faces, mat), toward)


def cord(name, points, width, mat):
    """A rope, tail or wire as a chain of square rods."""
    for a, b in zip(points, points[1:]):
        beam(name, a, b, width, width, mat)


def outward(obj):
    """Wind a closed solid's faces outward."""
    bpy.context.view_layer.objects.active = obj
    obj.select_set(True)
    bpy.ops.object.mode_set(mode="EDIT")
    bpy.ops.mesh.select_all(action="SELECT")
    bpy.ops.mesh.normals_make_consistent(inside=False)
    bpy.ops.object.mode_set(mode="OBJECT")
    obj.select_set(False)
    return obj


def spindle(name, at, profile, mat, segments, along):
    """A lathe laid along +X or +Y instead of standing up."""
    obj = lathe(name, at, profile, mat, segments)
    obj.rotation_euler = (0, math.pi / 2, 0) if along == "x" else (-math.pi / 2, 0, 0)
    return obj


def band(name, at, radius, thick, height, mat, segments=16):
    return lathe(name, at, [(radius, 0), (radius + thick, 0), (radius + thick, height), (radius, height)], mat, segments)


def blob(name, at, radii, mat):
    """A small rounded lump: paws, heads, loaves."""
    bpy.ops.mesh.primitive_uv_sphere_add(segments=10, ring_count=6, location=at)
    obj = bpy.context.object
    obj.name = name
    obj.data.materials.append(mat)
    obj.scale = radii
    for poly in obj.data.polygons:
        poly.use_smooth = True
    return obj


def course(name, start, end, width, z_low, z_high, mat, piece=0.82, edge=0):
    """A run of stone blocks between two (x, y) points, cut into lengths so light can vary along it."""
    a, b = Vector((*start, 0)), Vector((*end, 0))
    count = max(1, round((b - a).length / piece))
    along_x = abs(b.x - a.x) > abs(b.y - a.y)
    for k in range(count):
        mid = a.lerp(b, (k + 0.5) / count)
        length = (b - a).length / count - 0.012
        block(name, (mid.x, mid.y, (z_low + z_high) / 2), (length, width, z_high - z_low) if along_x else (width, length, z_high - z_low), mat, edge)


def extrude_x(name, profile, x_from, x_to, mat, pieces=12):
    """A (y, z) profile run along X in pieces: mouldings such as the cavetto cornice."""
    count = len(profile)
    verts = [(x_from + (x_to - x_from) * k / pieces, y, z) for k in range(pieces + 1) for y, z in profile]
    faces = [(k * count + i, k * count + i + 1, (k + 1) * count + i + 1, (k + 1) * count + i) for k in range(pieces) for i in range(count - 1)]
    return face(mesh(name, verts, faces, mat), lambda c: (c.x, 0, 1.5))


def bundle(name, at, profile, mat, lobes=8, depth=0.07, segments=32):
    """A lathe whose section is a ring of bound stems: the papyrus-bundle shaft."""
    verts = []
    for r, z in profile:
        for i in range(segments):
            a = i * math.tau / segments
            swell = 1 + depth * (abs(math.cos(a * lobes / 2)) - 0.64)
            verts.append((at[0] + r * swell * math.cos(a), at[1] + r * swell * math.sin(a), at[2] + z))
    faces = []
    for row in range(len(profile) - 1):
        for i in range(segments):
            a, b = row * segments + i, row * segments + (i + 1) % segments
            faces.append((a, b, b + segments, a + segments))
    obj = mesh(name, verts, faces, mat)
    for poly in obj.data.polygons:
        poly.use_smooth = True
    return obj


def column(x, y):
    """A papyrus-bundle column with an open bell capital, painted bindings and a stone abacus."""
    lathe("Column base", (x, y, 0), [(0.52, 0), (0.52, 0.09), (0.47, 0.14), (0.0, 0.14)], stone_mat, 24)
    bundle("Column shaft", (x, y, 0), [(0.35, 0.14), (0.41, 0.36), (0.43, 0.75), (0.42, 1.4), (0.40, 2.1), (0.37, 2.7), (0.345, 3.02)], shaft_mat)
    for k, mat in enumerate((ochre_mat, lapis_mat, ochre_mat)):
        band("Column foot band", (x, y, 0.16 + k * 0.05), 0.385 + k * 0.012, 0.03, 0.05, mat, 24)
    for k, mat in enumerate((gold_mat, lapis_mat, gold_mat, turquoise_mat, gold_mat)):
        band("Column binding", (x, y, 3.02 + k * 0.045), 0.33, 0.035, 0.045, mat, 24)
    bundle("Column capital", (x, y, 0), [(0.335, 3.245), (0.34, 3.40), (0.38, 3.56), (0.47, 3.70), (0.51, 3.76)], capital_mat, 16, 0.10)
    band("Column capital rim", (x, y, 3.76), 0.0, 0.525, 0.035, gold_mat, 24)
    # Painted petals rise up the bell.
    for k in range(16):
        a = k * math.tau / 16
        c, s = math.cos(a), math.sin(a)
        t = (-s, c)
        verts = [(x + 0.352 * c - 0.05 * t[0], y + 0.352 * s - 0.05 * t[1], 3.26), (x + 0.352 * c + 0.05 * t[0], y + 0.352 * s + 0.05 * t[1], 3.26),
                 (x + 0.445 * c, y + 0.445 * s, 3.66)]
        face(mesh("Column petal", verts, [(0, 1, 2)], ochre_mat if k % 2 else white_mat), lambda c_: (x + 3 * c, y + 3 * s, 3.0))
    block("Column abacus", (x, y, 3.795 + (ABACUS - 3.795) / 2), (0.66, 0.66, ABACUS - 3.795), stone_mat, 0.012)


def tongue(at, tall, wide, lean, turn, mat):
    """One tongue of flame: a flattened blade that bends as it rises to a point."""
    heights = (0.0, 0.16, 0.40, 0.68, 0.88)
    widths = (0.55, 1.0, 0.80, 0.46, 0.20)
    c, s = math.cos(turn), math.sin(turn)
    verts = []
    for t, w in zip(heights, widths):
        off = lean * t * t
        for i in range(6):
            a = i * math.tau / 6
            px, py = off + math.cos(a) * wide * w, math.sin(a) * wide * w * 0.55
            verts.append((at[0] + px * c - py * s, at[1] + px * s + py * c, at[2] + tall * t))
    off = lean * 1.15
    verts.append((at[0] + off * c, at[1] + off * s, at[2] + tall))
    faces = []
    for row in range(len(heights) - 1):
        for i in range(6):
            a, b = row * 6 + i, row * 6 + (i + 1) % 6
            faces += [(a, b, b + 6), (a, b + 6, a + 6)]
    top = (len(heights) - 1) * 6
    faces += [(top + i, top + (i + 1) % 6, len(verts) - 1) for i in range(6)]
    return mesh("Flame", verts, faces, mat)


def fire_bowl(x, y):
    """A tall bronze stand with a bowl of fire."""
    lathe("Fire stand", (x, y, 0), [(0.17, 0), (0.17, 0.03), (0.07, 0.10), (0.035, 0.15), (0.035, 0.56), (0.065, 0.59), (0.065, 0.63), (0.035, 0.66),
                                    (0.03, 1.14), (0.07, 1.20), (0.11, 1.25)], bronze_mat, 12)
    lathe("Fire bowl", (x, y, 0), [(0.07, 1.22), (0.19, 1.29), (0.24, 1.40), (0.25, 1.44), (0.22, 1.44), (0.18, 1.40), (0.0, 1.39)], bronze_mat, 16)
    # Deep red tongues outside, amber within, a pale heart: each leans its own way.
    for k in range(6):
        a = k * math.tau / 6 + 0.3
        tall = (0.34, 0.50, 0.28, 0.44, 0.32, 0.54)[k]
        tongue((x + 0.11 * math.cos(a), y + 0.11 * math.sin(a), 1.41), tall, 0.075, 0.10 * (1 if k % 2 else -0.6), a + 1.9, flame_deep_mat)
    for k in range(4):
        a = k * math.tau / 4 + 1.0
        tall = (0.46, 0.30, 0.40, 0.26)[k]
        tongue((x + 0.055 * math.cos(a), y + 0.055 * math.sin(a), 1.42), tall, 0.065, 0.07 * (-1 if k % 2 else 0.8), a + 0.6, flame_mat)
    tongue((x, y, 1.43), 0.30, 0.055, 0.03, 0.4, flame_core_mat)
    tongue((x + 0.02, y - 0.03, 1.43), 0.18, 0.06, -0.04, 2.0, flame_core_mat)
    # A bed of glowing charcoal fills the bowl under the flames.
    blob("Flame bed", (x, y, 1.42), (0.20, 0.20, 0.05), flame_mat)
    for k in range(6):
        a = k * math.tau / 6 + 0.4
        blob("Charcoal", (x + 0.14 * math.cos(a), y + 0.14 * math.sin(a), 1.45), (0.05, 0.045, 0.035), coal_mat)


def guardian(x, y, scale=1.3):
    """A seated cat of black stone on a pedestal, looking down the hall."""
    block("Guardian pedestal", (x, y, 0.24), (0.58, 0.74, 0.48), stone_mat, 0.012)
    block("Guardian pedestal cap", (x, y, 0.51), (0.64, 0.80, 0.07), stone_mat, 0.012)
    block("Pedestal band", (x, y - 0.372, 0.26), (0.46, 0.012, 0.10), lapis_mat)
    for k in range(5):
        block("Pedestal band", (x - 0.18 + k * 0.09, y - 0.378, 0.26), (0.03, 0.012, 0.07), gold_mat)
    z0 = 0.545
    m = lambda dx, dy, dz: (x + dx * scale, y + dy * scale, z0 + dz * scale)
    oval("Cat haunches", m(0, 0.10, 0.20), (0.165 * scale, 0.21 * scale, 0.21 * scale), basalt_mat)
    body = lathe("Cat chest", m(0, 0.02, 0.06), [(0.14 * scale, 0), (0.15 * scale, 0.22 * scale), (0.125 * scale, 0.44 * scale), (0.085 * scale, 0.60 * scale), (0.07 * scale, 0.68 * scale)], basalt_mat, 14)
    body.rotation_euler = (math.radians(9), 0, 0)
    for side in (-1, 1):
        beam("Cat foreleg", m(side * 0.065, -0.13, 0.0), m(side * 0.065, -0.10, 0.50), 0.065 * scale, 0.075 * scale, basalt_mat)
        blob("Cat paw", m(side * 0.065, -0.17, 0.025), (0.04 * scale, 0.07 * scale, 0.03 * scale), basalt_mat)
        lathe("Cat ear", m(side * 0.062, -0.085, 0.905), [(0.050 * scale, 0), (0.034 * scale, 0.07 * scale), (0.004, 0.17 * scale)], basalt_mat, 6)
        blob("Cat earring", m(side * 0.112, -0.10, 0.86), (0.014 * scale, 0.014 * scale, 0.022 * scale), gold_mat)
    oval("Cat head", m(0, -0.10, 0.84), (0.105 * scale, 0.12 * scale, 0.10 * scale), basalt_mat)
    blob("Cat muzzle", m(0, -0.20, 0.81), (0.05 * scale, 0.055 * scale, 0.042 * scale), basalt_mat)
    band("Cat collar", m(0, -0.075, 0.69), 0.07 * scale, 0.022 * scale, 0.05 * scale, gold_mat, 12)
    blob("Cat pendant", m(0, -0.175, 0.66), (0.03 * scale, 0.012 * scale, 0.035 * scale), turquoise_mat)
    cord("Cat tail", [m(0.10, 0.27, 0.03), m(0.19, 0.16, 0.03), m(0.21, 0.0, 0.03), m(0.17, -0.13, 0.03)], 0.05 * scale, basalt_mat)
    # A saucer lamp burns at its feet.
    lathe("Lamp saucer", (x, y - 0.33, 0.545), [(0.03, 0), (0.07, 0.02), (0.075, 0.035), (0.0, 0.025)], bronze_mat, 10)
    lathe("Flame", (x, y - 0.33, 0.57), [(0.012, 0), (0.024, 0.03), (0.014, 0.07), (0.002, 0.12)], flame_mat, 6)


def jar(name, at, scale, mat, stripes=()):
    x, y = at
    s = scale
    lathe(name, (x, y, 0), [(0.07 * s, 0), (0.10 * s, 0.03 * s), (0.20 * s, 0.30 * s), (0.23 * s, 0.62 * s), (0.17 * s, 0.90 * s), (0.09 * s, 1.02 * s), (0.085 * s, 1.14 * s),
                            (0.12 * s, 1.17 * s), (0.0, 1.17 * s)], mat, 16)
    for height, colour in stripes:
        r = 0.232 * s if 0.5 < height < 0.75 else 0.212 * s
        band("Jar stripe", (x, y, height * s), r, 0.004, 0.05 * s, colour, 16)


def painted_chest(at, size):
    """A chest on short legs with a curved lid, banded in blue and gold."""
    x, y, z = at
    w, l, h = size
    for dx in (-1, 1):
        for dy in (-1, 1):
            block("Chest leg", (x + dx * (w / 2 - 0.035), y + dy * (l / 2 - 0.035), z + (h + 0.10) / 2), (0.07, 0.07, h + 0.10), ochre_mat)
    block("Painted chest", (x, y, z + 0.10 + h / 2), (w - 0.03, l - 0.03, h), chest_mat)
    lid = [(-w / 2 - 0.02, 0), (w / 2 + 0.02, 0), (w / 2 + 0.02, 0.04), (w * 0.22, 0.16), (-w * 0.22, 0.16), (-w / 2 - 0.02, 0.04)]
    outward(prism("Painted chest lid", [(x + px, z + 0.10 + h + pz) for px, pz in lid], y - l / 2 - 0.02, y + l / 2 + 0.02, lapis_mat))
    face_x = x + (w / 2 - 0.012) * (1 if x < 0 else -1)
    for k in range(5):
        block("Chest panel", (face_x, y + (k - 2) * l / 5.4, z + 0.10 + h / 2), (0.012, l / 7, h * 0.72), (lapis_mat, red_mat, turquoise_mat, red_mat, lapis_mat)[k])
    for dz in (0.06, h - 0.06):
        block("Chest band", (face_x, y, z + 0.10 + dz), (0.016, l - 0.05, 0.035), gold_mat)


# --- Walls, floor and ceiling ----------------------------------------------------------------------
collection("Fabric | temple shell")
LENGTH = FRONT - REAR + 0.30
sheet("Stone flags", (-4.6, REAR - 0.12, 0), (9.2, 0, 0), (0, LENGTH, 0), floor_mat, 0.42, (0, 1.5, 20))
sheet("Star ceiling", (-4.6, REAR - 0.12, CEILING), (9.2, 0, 0), (0, LENGTH, 0), ceiling_mat, 0.42, (0, 1.5, 0))
for low, high, mat in ((0.0, BAND[0], stone_mat), (BAND[0], BAND[1], relief_mat), (BAND[1], CEILING, stone_mat)):
    for sign in (-1, 1):
        sheet("Side wall", (sign * HALF, REAR - 0.12, low), (0, LENGTH, 0), (0, 0, high - low), mat, 0.4, (0, 1.5, 1.5))
    sheet("Rear wall", (-4.6, REAR, low), (9.2, 0, 0), (0, 0, high - low), mat, 0.4, (0, 1.5, 1.5))
DADO = ((0.74, 0.80, ochre_mat), (0.806, 0.94, lapis_mat), (0.946, 1.00, red_mat))
FRIEZE = (3.0 / 0.9, 4.0 / 0.9)
for sign in (-1, 1):
    for low, high, mat in DADO:
        sheet("Dado line", (sign * (HALF - 0.008), REAR, low), (0, FRONT + 0.02 - REAR, 0), (0, 0, high - low), mat, 0.6, (0, 1.5, 0.9))
        sheet("Dado line", (sign * 3.10, FRONT + 0.012, low), (sign * 1.40, 0, 0), (0, 0, high - low), mat, 0.6, (0, 1.5, 0.9))
    sheet("Wall frieze", (sign * (HALF - 0.008), REAR, FRIEZE[0]), (0, FRONT + 0.02 - REAR, 0), (0, 0, FRIEZE[1] - FRIEZE[0]), frieze_mat, 0.4, (0, 1.5, 3.0))
    sheet("Wall frieze", (sign * 3.12, FRONT + 0.012, FRIEZE[0]), (sign * 1.38, 0, 0), (0, 0, FRIEZE[1] - FRIEZE[0]), frieze_mat, 0.4, (0, 1.5, 3.0))
for low, high, mat in DADO:
    for sign in (-1, 1):
        sheet("Dado line", (sign * 1.50, REAR + 0.008, low), (sign * 3.0, 0, 0), (0, 0, high - low), mat, 0.6, (0, 1.5, 0.9))
sheet("Wall frieze", (-4.5, REAR + 0.008, FRIEZE[0]), (9.0, 0, 0), (0, 0, FRIEZE[1] - FRIEZE[0]), frieze_mat, 0.4, (0, 1.5, 3.0))
for z in BAND:
    for sign in (-1, 1):
        course("Register moulding", (sign * (HALF - 0.02), REAR), (sign * (HALF - 0.02), FRONT), 0.04, z - 0.025, z + 0.025, stone_mat, 1.2, 0)
    course("Register moulding", (-4.5, REAR + 0.02), (4.5, REAR + 0.02), 0.04, z - 0.025, z + 0.025, stone_mat, 1.2, 0)

# The pylon doorway: a thick wall with a battered opening.
front = slab("Pylon wall", FRONT + 0.02, FRONT + 0.18, stone_mat, z=(-0.3, CEILING + 0.18))
cut(front, prism("Doorway cut", DOOR, FRONT - 0.5, FRONT + 0.7, stone_mat))
for sign in (-1, 1):
    sheet("Pylon register", (sign * 2.98, FRONT + 0.012, BAND[0]), (sign * 1.52, 0, 0), (0, 0, BAND[1] - BAND[0]), relief_mat, 0.4, (0, 1.5, 1.5))
    # Battered jambs stand proud of the wall, with a painted fillet on the inner edge.
    for k in range(6):
        t0, t1 = k / 6, (k + 1) / 6
        piece = [(2.60 + (2.32 - 2.60) * t0, 3.6 * t0), (3.06 + (2.76 - 3.06) * t0, 3.6 * t0), (3.06 + (2.76 - 3.06) * t1, 3.6 * t1 - 0.012), (2.60 + (2.32 - 2.60) * t1, 3.6 * t1 - 0.012)]
        outward(prism("Door jamb", [(sign * px, pz) for px, pz in piece], FRONT - 0.10, FRONT + 0.03, stone_mat))
    beam("Jamb fillet", (sign * 2.635, FRONT - 0.105, 0.0), (sign * 2.355, FRONT - 0.105, 3.60), 0.05, 0.012, lapis_mat)
    beam("Jamb fillet", (sign * 2.705, FRONT - 0.105, 0.0), (sign * 2.425, FRONT - 0.105, 3.60), 0.035, 0.012, gold_mat)
course("Door lintel", (-2.80, FRONT - 0.05), (2.80, FRONT - 0.05), 0.18, 3.60, 4.06, stone_mat, 0.8)
spindle("Lintel roll", (-2.95, FRONT - 0.15, 4.10), [(0.0, 0), (0.055, 0), (0.055, 5.90), (0.0, 5.90)], gold_mat, 10, "x")
CAVETTO = [(FRONT + 0.03, 4.15), (FRONT - 0.11, 4.15), (FRONT - 0.12, 4.26), (FRONT - 0.17, 4.37), (FRONT - 0.27, 4.47), (FRONT - 0.42, 4.53), (FRONT - 0.42, CEILING), (FRONT + 0.03, CEILING)]
extrude_x("Cavetto cornice", CAVETTO, -3.05, 3.05, stone_mat, 14)
for k in range(41):
    x = -2.90 + k * 0.145
    mat = (lapis_mat, ochre_mat, red_mat, ochre_mat, turquoise_mat, ochre_mat)[k % 6]
    beam("Cornice leaf", (x, FRONT - 0.128, 4.20), (x, FRONT - 0.185, 4.37), 0.085, 0.012, mat)
    beam("Cornice leaf", (x, FRONT - 0.19, 4.375), (x, FRONT - 0.335, 4.50), 0.085, 0.012, mat)
# The winged disc on the lintel.
blob("Sun disc", (0, FRONT - 0.15, 3.83), (0.19, 0.05, 0.19), gold_mat)
blob("Sun disc heart", (0, FRONT - 0.19, 3.83), (0.12, 0.03, 0.12), red_mat)
for sign in (-1, 1):
    for k, (reach, drop, mat) in enumerate(((2.45, 0.16, lapis_mat), (1.95, 0.115, turquoise_mat), (1.40, 0.07, red_mat))):
        wing = [(0.16, 3.93), (reach, 3.97), (reach + 0.07, 3.93 - drop * 0.6), (reach - 0.10, 3.93 - drop * 1.25), (0.16, 3.93 - drop * 1.5)]
        outward(prism("Disc wing", [(sign * px, pz) for px, pz in wing], FRONT - 0.15 - 0.012 * (k + 1), FRONT - 0.14, mat))
    for k in range(11):
        px = 0.34 + k * 0.20
        block("Wing quill", (sign * px, FRONT - 0.19, 3.865 - 0.004 * k), (0.022, 0.012, 0.21 - 0.006 * k), gold_mat)
    cord("Disc serpent", [(sign * 0.17, FRONT - 0.17, 3.74), (sign * 0.27, FRONT - 0.17, 3.68), (sign * 0.22, FRONT - 0.17, 3.80)], 0.03, gold_mat)
block("Door sill", (0, FRONT + 0.09, 0.05), (5.3, 0.22, 0.12), stone_mat)

# A false door of nested frames behind the throne.
for k, (w, h, d, mat) in enumerate(((2.9, 3.3, 0.05, stone_mat), (2.3, 2.95, 0.035, ochre_mat), (1.7, 2.6, 0.02, stone_mat))):
    for sign in (-1, 1):
        block("False door post", (sign * (w / 2 - 0.13), REAR + d / 2, h / 2), (0.26, d, h), mat, 0.008)
    block("False door lintel", (0, REAR + d / 2, h - 0.13), (w, d, 0.26), mat, 0.008)
block("False door niche", (0, REAR + 0.006, 1.17), (1.22, 0.012, 2.34), niche_mat)
blob("Niche disc", (0, REAR + 0.03, 1.95), (0.24, 0.03, 0.24), gold_mat)
for k in range(5):
    block("Niche rung", (0, REAR + 0.016, 0.25 + k * 0.27), (1.0 - k * 0.14, 0.01, 0.07), turquoise_mat if k % 2 else ochre_mat)

# --- Columns and architraves ----------------------------------------------------------------------------
collection("Fabric | temple colonnade")
for sign in (-1, 1):
    for y in (REAR, *COLUMN_Y):
        column(sign * COLUMN_X, y)
    course("Architrave", (sign * COLUMN_X, REAR), (sign * COLUMN_X, FRONT + 0.03), 0.78, ABACUS, CEILING, beam_mat)
    course("Architrave fillet", (sign * (COLUMN_X - 0.394), REAR), (sign * (COLUMN_X - 0.394), FRONT), 0.012, ABACUS + 0.30, ABACUS + 0.44, ochre_mat, 1.2, 0)
    course("Architrave fillet", (sign * (COLUMN_X - 0.398), REAR), (sign * (COLUMN_X - 0.398), FRONT), 0.012, ABACUS + 0.34, ABACUS + 0.40, lapis_mat, 1.2, 0)
for y in COLUMN_Y:
    course("Cross architrave", (-COLUMN_X + 0.39, y), (COLUMN_X - 0.39, y), 0.66, ABACUS + 0.10, CEILING, beam_mat)
    for side in (-1, 1):
        course("Cross fillet", (-COLUMN_X + 0.39, y + side * 0.334), (COLUMN_X - 0.39, y + side * 0.334), 0.012, ABACUS + 0.30, ABACUS + 0.44, ochre_mat, 1.2, 0)
        course("Cross fillet", (-COLUMN_X + 0.39, y + side * 0.338), (COLUMN_X - 0.39, y + side * 0.338), 0.012, ABACUS + 0.34, ABACUS + 0.40, lapis_mat, 1.2, 0)

# --- Port side: jars and a painted chest ------------------------------------------------------------------
collection("West wall | temple stores")
painted_chest((-4.06, 3.25, 0.0), (0.66, 1.10, 0.46))
jar("Painted jar", (-3.63, 2.50), 0.85, jar_mat, ((0.62, lapis_mat), (0.70, white_mat)))
jar("Alabaster jar", (-3.96, 0.94), 1.25, alabaster_mat, ((0.58, lapis_mat), (0.66, ochre_mat)))
jar("Painted jar", (-3.62, 1.22), 0.8, jar_mat, ((0.62, white_mat),))
jar("Painted jar", (-4.22, 0.52), 0.9, jar_mat, ((0.62, turquoise_mat), (0.70, white_mat)))
guardian(*GUARDIANS[0])

# --- Starboard: the offering table under the planter and the jug --------------------------------------------
collection("East wall | herbalist offering table")
adopt_planter()
TABLE = (4.06, 3.35)
block("Offering table plinth", (*TABLE, 0.06), (0.74, 1.24, 0.12), stone_mat, 0.012)
for k in range(3):
    block("Offering table body", (TABLE[0], TABLE[1] + (k - 1) * 0.385, 0.53), (0.64, 0.38, 0.82), stone_mat, 0.01)
block("Offering table flare", (*TABLE, 1.01), (0.72, 1.20, 0.10), stone_mat, 0.03)
block("Offering table top", (*TABLE, BENCH - 0.03), (0.80, 1.28, 0.06), alabaster_mat, 0.012)
FACE = TABLE[0] - 0.32
for k in range(7):
    block("Table inlay", (FACE - 0.006, TABLE[1] + (k - 3) * 0.15, 0.56), (0.012, 0.10, 0.50), (lapis_mat, ochre_mat, turquoise_mat, ochre_mat, red_mat, ochre_mat, lapis_mat)[k])
for dz in (0.27, 0.85):
    block("Table inlay band", (FACE - 0.008, TABLE[1], dz), (0.014, 1.06, 0.04), gold_mat)
for dx, dy, r in ((0.22, -0.50, 0.085), (0.10, -0.54, 0.07), (0.20, -0.40, 0.06)):
    blob("Offering bread", (TABLE[0] + dx, TABLE[1] + dy, BENCH + r * 0.45), (r, r, r * 0.5), bread_mat)
lathe("Offering cup", (TABLE[0] - 0.24, TABLE[1] + 0.02, BENCH), [(0.03, 0), (0.035, 0.01), (0.012, 0.03), (0.012, 0.07), (0.05, 0.12), (0.055, 0.14), (0.0, 0.12)], gold_mat, 10)
guardian(*GUARDIANS[1])
jar("Painted jar", (4.24, 2.50), 0.8, jar_mat, ((0.62, lapis_mat),))

# --- Where the hearth stood: a stele like a small obelisk ----------------------------------------------------
collection("Kettle")
STELE = (3.96, 0.94)
block("Stele base", (*STELE, 0.11), (0.62, 0.62, 0.22), stone_mat, 0.015)
needle = lathe("Stele", (*STELE, 0.22), [(0.34, 0), (0.32, 0.4), (0.30, 0.8), (0.28, 1.2), (0.26, 1.6), (0.245, 1.9)], shaft_mat, 4)
needle.rotation_euler = (0, 0, math.pi / 4)
tip = lathe("Stele tip", (*STELE, 2.12), [(0.245, 0), (0.12, 0.17), (0.0, 0.33)], gold_mat, 4)
tip.rotation_euler = (0, 0, math.pi / 4)
for k, (kind, mat) in enumerate((("square", gold_mat), ("bar", turquoise_mat), ("lozenge", red_mat), ("bar", lapis_mat), ("square", ochre_mat), ("lozenge", turquoise_mat), ("bar", gold_mat))):
    z = 1.92 - k * 0.22
    half = (0.34 - (z - 0.22) * 0.05) * math.sqrt(0.5) + 0.004
    for axis in ("x", "y"):
        at = (STELE[0] - half, STELE[1], z) if axis == "x" else (STELE[0], STELE[1] - half, z)
        wide = 0.20 if kind == "bar" else 0.12
        tall = 0.05 if kind == "bar" else 0.12
        mark = block("Stele sign", at, (0.012, wide, tall) if axis == "x" else (wide, 0.012, tall), mat)
        if kind == "lozenge":
            mark.rotation_euler = (math.pi / 4, 0, 0) if axis == "x" else (0, math.pi / 4, 0)

# --- Fire bowls ------------------------------------------------------------------------------------------------
collection("Fabric | temple fires")
for x, y in BOWLS:
    fire_bowl(x, y)

# --- The sitter's couch: a gilded throne-couch on lion legs with a striped mattress ---------------------
# It stops short of the crystal ball's stand by the sitter's right hand.
collection("South wall | temple throne")
block("Throne seat rail", (0, -1.80, 0.325), (2.44, 0.84, 0.09), throne_mat, 0.012)
block("Throne apron", (0, -1.80, 0.25), (2.30, 0.74, 0.06), throne_shade_mat)
for sx in (-1.12, 1.12):
    for sy in (-2.14, -1.49):
        lathe("Lion leg", (sx, sy, 0), [(0.05, 0), (0.07, 0.015), (0.07, 0.04), (0.05, 0.055), (0.075, 0.07), (0.085, 0.13), (0.06, 0.20), (0.05, 0.27), (0.075, 0.29)], throne_shade_mat, 10)
        block("Lion paw", (sx, sy + 0.04, 0.085), (0.13, 0.17, 0.07), throne_mat, 0.03)
        for toe in (-0.04, 0, 0.04):
            block("Lion claw", (sx + toe, sy + 0.125, 0.066), (0.028, 0.02, 0.035), throne_shade_mat)
for k in range(11):
    block("Throne frieze", (-0.95 + k * 0.19, -1.386, 0.325), (0.13, 0.012, 0.055), (lapis_mat, turquoise_mat, red_mat)[k % 3])
for k in range(12):
    block("Mattress stripe", (-1.045 + k * 0.19, -1.80, 0.41), (0.186, 0.80, 0.085), (lapis_mat, white_mat, ochre_mat, white_mat)[k % 4], 0.02)
# The back, behind the sitter: a shaded frame, bright inlaid panels and a rolled top rail.
block("Throne back", (0, -2.215, 0.83), (2.44, 0.09, 0.92), throne_shade_mat, 0.012)
for k in range(5):
    x = (k - 2) * 0.47
    block("Back panel", (x, -2.160, 0.83), (0.43, 0.02, 0.78), throne_mat, 0.008)
    block("Back inlay", (x, -2.144, 0.83), (0.35, 0.012, 0.66), lapis_mat if k % 2 == 0 else turquoise_mat)
    block("Back inlay bar", (x, -2.132, 0.83), (0.27, 0.012, 0.035), throne_mat)
    lozenge = block("Back inlay lozenge", (x, -2.130, 0.83), (0.14, 0.012, 0.14), red_mat if k % 2 else ochre_mat)
    lozenge.rotation_euler = (0, math.pi / 4, 0)
spindle("Throne top rail", (-1.25, -2.215, 1.29), [(0.0, 0), (0.05, 0.02), (0.055, 0.06), (0.055, 2.44), (0.05, 2.48), (0.0, 2.50)], throne_mat, 10, "x")
spindle("Throne bolster", (-0.95, -2.06, 0.555), [(0.0, 0), (0.08, 0.01), (0.10, 0.06), (0.10, 1.84), (0.08, 1.89), (0.0, 1.90)], red_mat, 12, "x")
# Lions for arms: a shaded flank with a bright back line, and a squared head with mane, muzzle and ears.
for sign in (-1, 1):
    ax = sign * 1.19
    block("Lion flank", (ax, -1.90, 0.56), (0.12, 0.60, 0.30), throne_shade_mat, 0.02)
    block("Lion back", (ax, -1.90, 0.725), (0.13, 0.62, 0.04), throne_mat, 0.015)
    block("Lion flank inlay", (ax - sign * 0.064, -1.90, 0.57), (0.012, 0.44, 0.13), lapis_mat)
    block("Lion foreleg", (ax, -1.555, 0.50), (0.10, 0.07, 0.24), throne_mat, 0.02)
    spindle("Lion mane", (ax, -1.66, 0.71), [(0.0, 0), (0.105, 0), (0.115, 0.03), (0.105, 0.06), (0.0, 0.06)], lapis_mat, 10, "y")
    spindle("Lion mane ruff", (ax, -1.61, 0.71), [(0.0, 0), (0.09, 0), (0.095, 0.02), (0.0, 0.035)], throne_shade_mat, 10, "y")
    block("Lion head", (ax, -1.535, 0.72), (0.15, 0.15, 0.16), throne_mat, 0.035)
    block("Lion muzzle", (ax, -1.445, 0.685), (0.095, 0.07, 0.085), throne_mat, 0.02)
    block("Lion brow", (ax, -1.462, 0.775), (0.15, 0.025, 0.03), throne_shade_mat)
    block("Lion nose", (ax, -1.408, 0.712), (0.045, 0.012, 0.03), basalt_mat)
    for side in (-1, 1):
        block("Lion eye", (ax + side * 0.042, -1.458, 0.745), (0.03, 0.012, 0.022), lapis_mat)
        lathe("Lion ear", (ax + side * 0.055, -1.56, 0.795), [(0.032, 0), (0.022, 0.03), (0.003, 0.06)], throne_shade_mat, 6)

# --- Light for the bake: the fire bowls, the lamps, and the dusk through the doorway ---------------------------------
FIRE, DUSK = (1.0, 0.62, 0.30), (0.46, 0.46, 1.0)
for x, y in BOWLS:
    glow("Fire bowl light", (x, y, 2.08), 62 if y < -1 else 44, FIRE, 0.14)
    toward = -1 if x > 0 else 1
    glow("Fire bowl spill", (x + toward * 0.42, y, 1.30), 14, FIRE, 0.10)
for x, y in GUARDIANS:
    glow("Lamp light", (x, y - 0.50, 0.78), 7, FIRE, 0.05)
# The dusk comes in cool through the doorway: over the floor and onto the faces turned to it.
window_light("Dusk", (0, FRONT - 0.25, 2.0), (4.4, 3.2), 330, DUSK)
glow("Dusk on the floor", (0, 3.4, 0.9), 26, DUSK, 0.4)
for y in (0.4, 2.4):
    glow("Dusk between the columns", (0, y, 1.7), 26, DUSK, 0.5)
glow("Afterglow on the sill", (0, 4.4, 0.4), 8, (1.0, 0.45, 0.42), 0.3)
for y in (-0.6, 1.6):
    glow("Sky in the nave", (0, y, 3.5), 12, (0.42, 0.40, 0.95), 0.5)

finish("sun_temple")
