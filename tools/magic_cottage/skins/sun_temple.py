"""River sanctuary. A shaded open portico above the quay at sunset.
Retain the seated guardians, ritual vessels and throne of the original sanctuary.
The stairs, obelisks, river traffic and far shore are in concepts/sun_temple.gd.
"""
import math
import sys
from pathlib import Path

import bpy
from mathutils import Vector

sys.path.append(str(Path(__file__).resolve().parents[1]))
from skin_kit import *  # noqa: F401,F403

CEILING, REAR = 5.88, -3.22
COLUMN_X, COLUMN_Y = 4.72, (-1.75, 1.48, 4.78)
ABACUS = 5.05
BOWLS = [(-3.02, -1.91), (3.02, -1.91), (-4.07, 3.28), (4.12, -0.30)]
GUARDIANS = [(-3.62, 5.60), (3.62, 5.60)]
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
    return face(mesh(name, verts, faces, mat), lambda _: toward)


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


def bundle(name, at, profile, mat, lobes=8, depth=0.07, segments=24):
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
    lathe("Column base", (x, y, 0), [(0.52, 0), (0.52, 0.09), (0.47, 0.14), (0.0, 0.14)], stone_mat, 16)
    bundle("Column shaft", (x, y, 0), [(0.35, 0.14), (0.41, 0.36), (0.43, 0.75), (0.42, 1.4), (0.40, 2.65), (0.37, 3.750), (0.345, 4.070)], shaft_mat)
    for k, mat in enumerate((ochre_mat, lapis_mat, ochre_mat)):
        band("Column foot band", (x, y, 0.16 + k * 0.05), 0.385 + k * 0.012, 0.03, 0.05, mat, 16)
    for k, mat in enumerate((gold_mat, lapis_mat, gold_mat, turquoise_mat, gold_mat)):
        band("Column binding", (x, y, 4.070 + k * 0.045), 0.33, 0.035, 0.045, mat, 16)
    bundle("Column capital", (x, y, 0), [(0.335, 4.295), (0.34, 4.450), (0.38, 4.610), (0.47, 4.750), (0.51, 4.810)], capital_mat, 16, 0.10)
    band("Column capital rim", (x, y, 4.810), 0.0, 0.525, 0.035, gold_mat, 16)
    # Painted petals rise up the bell.
    for k in range(16):
        a = k * math.tau / 16
        c, s = math.cos(a), math.sin(a)
        t = (-s, c)
        verts = [(x + 0.352 * c - 0.05 * t[0], y + 0.352 * s - 0.05 * t[1], 4.310), (x + 0.352 * c + 0.05 * t[0], y + 0.352 * s + 0.05 * t[1], 4.310),
                 (x + 0.445 * c, y + 0.445 * s, 4.710)]
        face(mesh("Column petal", verts, [(0, 1, 2)], ochre_mat if k % 2 else white_mat), lambda c_: (x + 3 * c, y + 3 * s, 4.050))
    block("Column abacus", (x, y, 4.845 + (ABACUS - 4.845) / 2), (0.66, 0.66, ABACUS - 4.845), stone_mat, 0.012)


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
    for k in range(3):
        a = k * math.tau / 3 + 0.4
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


# The long joints catch bands of low light between the columns.
collection("Fabric | terrace")
for j in range(10):
    for i in range(10):
        x, y = (i-4.5)*1.2, -2.75+j*.94
        surface("Stone flag", lambda u,v: (x+(u-.5)*1.188, y+(v-.5)*.929, 0), 4, 4, floor_mat, (0, 0, 2))
block("Mortar", (0, 1.48, -.20), (12, 9.4, .386), basalt_mat)
surface("Relief", lambda u,v: (12*u-6, REAR, v*CEILING), 32, 15, relief_mat, EYE)
surface("Firmament", lambda u,v: (12*u-6, v*9.4+REAR, CEILING), 26, 18, ceiling_mat, EYE)
for sign in (-1,1):
    x = sign*5.82
    block("Sanctum corner", (x, REAR+.64, 2.95), (.34, 1.34, 5.9), stone_mat)
    for y in (-2.7, -.28, 2.67):
        jar("Temple urn", (x*.944,y), 1.42, alabaster_mat, ((.37, red_mat), (.86, turquoise_mat)))
for z,h,mat in ((.08,.16,basalt_mat),(3.70,.085,lapis_mat),(3.80,.075,gold_mat),(4.95,.16,stone_mat)):
    course("Sanctum cornice", (-6,REAR), (6,REAR), .15, z, z+h, mat, 1.5)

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
    x = sign * COLUMN_X
    for y in COLUMN_Y:
        column(x, y)
    course("Architrave", (x, REAR), (x, 6.17), .89, ABACUS, CEILING, beam_mat, 1.52)
    for z,h,mat in ((5.1,.08,lapis_mat),(5.19,.05,ochre_mat),(5.26,.48,frieze_mat),(5.77,.08,red_mat)):
        course("Painted fascia", (x-sign*.45, REAR), (x-sign*.45, 6.17), .022, z, z+h, mat, 1.56)
for y in COLUMN_Y:
    course("Lintel", (-4.27,y), (4.27,y), .65, ABACUS+.04, CEILING, beam_mat, 1.42)
    for z, h, mat in ((5.12,.04,gold_mat),(5.18,.09,turquoise_mat),(5.29,.43,frieze_mat),(5.74,.07,gold_mat)):
        course("Painted bands", (-4.27,y-.33), (4.27,y-.33), .018, z, z+h, mat, 1.42)
# A winged sun on the outer architrave, with overlapping inlaid feathers.
for sign in (-1,1):
    for j in range(30):
        x = sign*(.275+.095*j)
        z = 5.42 + .095*math.sin(j*.103)
        block("Flight feather", (x,4.421,z), (.086,.025,.46-j*.011), (lapis_mat, turquoise_mat, gold_mat)[j%3]).rotation_euler.y = sign*.28
blob("Solar disc", (0,4.375,5.43), (.34,.095,.34), gold_mat)
blob("Garnet", (0,4.308,5.43), (.238,.068,.238), red_mat)

# --- Port side: jars and a painted chest ------------------------------------------------------------------
collection("West wall | temple stores")
painted_chest((-4.63, 2.48, 0), (1.04, .67, .46))
jar("Alabaster jar", (-4.24, .72), 1.24, alabaster_mat, ((.52, lapis_mat), (.63, ochre_mat)))
jar("Painted jar", (-4.14, .09), .88, jar_mat, ((.67, white_mat),))
jar("Painted jar", (-4.82, .23), 1., jar_mat, ((.58, turquoise_mat),))
guardian(*GUARDIANS[0])

# --- Starboard: the offering table under the planter and the jug --------------------------------------------
collection("East wall | herbalist offering table")
adopt_planter()
TABLE = (4.22, 3.35)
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
# A grazing light from the west casts the shadows of the columns across the stone.
window_light("Sun across the portico", (-7, 7.7, 3.8), (1.75, 1.6), 1750, (1.,.49,.19),
             (Vector((0,1,.12))-Vector((-7,7.7,3.8))).to_track_quat("-Z","Y").to_euler())
window_light("Reflected light", (0,6.5,2.55), (8.2,4.8), 560, (1.,.72,.52))
glow("Sky fill", (2,1,3.55), 65, DUSK, .92)
glow("River reflection", (3.58,4.5,1.9), 27, (1.,.69,.40), .6)

finish("sun_temple")
