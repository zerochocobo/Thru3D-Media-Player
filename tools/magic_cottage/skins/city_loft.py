"""City loft skin of the attic: a penthouse living room at night on the attic's floor plan.

A flat concrete ceiling on black steel beams with track spots, board-formed concrete side walls,
a white rear wall, pale oak boards under a large rug, and a front wall that is glass from floor to
ceiling between slim black mullions. A low sectional sofa seats the sitter; a walnut media console
runs along the port wall and a kitchen counter carries the planter and the jug to starboard.
Run through bake_skin.py.
"""
import math
import random
import sys
from pathlib import Path

import bpy
from mathutils import Vector

sys.path.append(str(Path(__file__).resolve().parents[1]))
from skin_kit import *  # noqa: F401,F403

CEIL = 3.72
BEAM_UNDER = 3.41
GLASS_HALF, GLASS_TOP, SILL = 2.58, 3.50, 0.11
# The slot windows sit toward the glazing so the kitchen counter ends clear of the starboard one.
SIDE_AT, SIDE_HALF, SIDE_LOW, SIDE_HIGH = 3.28, 0.33, 0.72, 3.22
WARM, LAMP, CITY = (1.0, 0.76, 0.50), (1.0, 0.60, 0.28), (0.42, 0.58, 1.0)
rng = random.Random(7)
begin((0.004, 0.005, 0.010))

concrete_mat = material("Board concrete", (0.52, 0.52, 0.51))
ceiling_mat = material("Ceiling concrete", (0.46, 0.46, 0.46))
plaster_mat = material("White plaster", (0.80, 0.79, 0.76))
boards_mat = material("Oak boards", (0.62, 0.50, 0.36))
steel_mat = material("Black steel", (0.035, 0.036, 0.04), 0.5, 0.6)
duct_mat = material("Galvanised duct", (0.46, 0.48, 0.50), 0.4, 0.8)
rug_mat = material("Rug pattern", (0.60, 0.57, 0.52))
rug_edge_mat = material("Rug border", (0.16, 0.17, 0.19))
sofa_mat = material("Sofa upholstery", (0.36, 0.38, 0.40))
sofa_base_mat = material("Sofa base", (0.22, 0.23, 0.25))
mustard_mat = material("Mustard pillow", (0.78, 0.55, 0.12))
teal_mat = material("Teal pillow", (0.08, 0.36, 0.38))
throw_mat = material("Cream throw", (0.82, 0.78, 0.68))
walnut_mat = material("Walnut", (0.30, 0.19, 0.11))
walnut_front_mat = material("Walnut front", (0.36, 0.23, 0.13))
cabinet_mat = material("Charcoal cabinet", (0.10, 0.11, 0.12))
stone_mat = material("Counter stone", (0.82, 0.81, 0.78))
brass_mat = material("Brushed brass", (0.80, 0.60, 0.26), 0.3, 0.9)
chrome_mat = material("Polished steel", (0.70, 0.72, 0.76), 0.2, 0.9)
shade_mat = material("Lamp shade", (1.0, 0.72, 0.40), 0.4, glow=2.0)
spot_mat = material("Spot lens", (1.0, 0.86, 0.66), 0.4, glow=2.0)
neon_mat = material("Neon tube", (1.0, 0.25, 0.55), 0.3, glow=3.0)
amp_mat = material("Amplifier dial", (1.0, 0.55, 0.15), 0.3, glow=2.0)
canvas_mat = material("Canvas", (0.86, 0.83, 0.76))
rust_mat = material("Paint rust", (0.66, 0.24, 0.10))
navy_mat = material("Paint navy", (0.07, 0.12, 0.26))
ochre_mat = material("Paint ochre", (0.80, 0.58, 0.16))
sage_mat = material("Paint sage", (0.40, 0.50, 0.40))
vinyl_mat = material("Vinyl", (0.02, 0.02, 0.022), 0.3)
pot_mat = material("Matte pot", (0.86, 0.84, 0.80))
soil_mat = material("Pot soil", (0.08, 0.06, 0.04))
leaf_mat = material("Leaf", (0.10, 0.30, 0.12))
leaf_dark_mat = material("Leaf dark", (0.05, 0.19, 0.09))
trunk_mat = material("Plant trunk", (0.22, 0.16, 0.10))
orange_mat = material("Orange", (0.95, 0.48, 0.06))
lemon_mat = material("Lemon", (0.92, 0.80, 0.16))
bottle_green_mat = material("Bottle green", (0.06, 0.24, 0.12), 0.2)
bottle_amber_mat = material("Bottle amber", (0.50, 0.24, 0.05), 0.2)
glass_mat = material("Clear glass", (0.66, 0.74, 0.78), 0.1)
BOOKS = [material("Book " + name, colour) for name, colour in [
    ("red", (0.55, 0.10, 0.08)), ("cream", (0.84, 0.80, 0.68)), ("blue", (0.10, 0.22, 0.46)),
    ("black", (0.05, 0.05, 0.06)), ("ochre", (0.76, 0.54, 0.14)), ("green", (0.12, 0.34, 0.24)),
    ("white", (0.88, 0.88, 0.86)), ("terracotta", (0.70, 0.34, 0.20))]]


def rod(name, a, b, radius, mat, segments=10):
    """A round bar between two points: legs, lamp poles, rails."""
    a, b = Vector(a), Vector(b)
    bpy.ops.mesh.primitive_cylinder_add(vertices=segments, radius=radius, depth=(b - a).length, location=(a + b) / 2)
    obj = bpy.context.object
    obj.name = name
    obj.data.materials.append(mat)
    obj.rotation_euler = (b - a).to_track_quat("Z", "Y").to_euler()
    return obj


def lit(obj):
    """A lamp shade or lens: it glows by itself and must not shadow the bake light inside it."""
    obj.visible_shadow = obj.visible_diffuse = False
    return obj


def spot(name, at, target, energy, colour, degrees=70):
    """A track spot for the bake, aimed at a point in the room."""
    data = bpy.data.lights.new(name, "SPOT")
    data.energy, data.color, data.shadow_soft_size = energy, colour, 0.06
    data.spot_size, data.spot_blend = math.radians(degrees), 0.6
    lamp = bpy.data.objects.new(name, data)
    lamp.location = at
    lamp.rotation_euler = (Vector(target) - Vector(at)).to_track_quat("-Z", "Y").to_euler()
    scene.collection.objects.link(lamp)
    return lamp


def leaf(at, heading, pitch, length, width, mat):
    """A folded leaf seen from both sides, growing from a point at a compass heading and pitch."""
    points = [(0, 0, 0), (length * 0.45, width / 2, length * 0.05), (length, 0, -length * 0.10),
              (length * 0.45, -width / 2, length * 0.05), (length * 0.5, 0, 0)]
    faces = [(0, 1, 4), (1, 2, 4), (2, 3, 4), (3, 0, 4)]
    obj = mesh("Leaf", points, faces + [tuple(reversed(f)) for f in faces], mat)
    obj.location, obj.rotation_euler = at, (0, -pitch, heading)
    return obj


def book_row(x, y_from, y_to, z, depth, tall=(0.20, 0.30), face=-1):
    """Books standing in a row along Y, spines toward the room."""
    y = y_from
    while y < y_to - 0.02:
        thick, height = rng.uniform(0.025, 0.055), rng.uniform(*tall)
        deep = depth * rng.uniform(0.78, 1.0)
        block("Book", (x + face * (depth - deep) / 2, y + thick / 2, z + height / 2), (deep, thick - 0.003, height), rng.choice(BOOKS))
        y += thick


def book_stack(at, count, mats=None):
    """Books lying in a pile."""
    z = at[2]
    for k in range(count):
        thick = rng.uniform(0.028, 0.05)
        book = block("Book", (at[0] + rng.uniform(-0.01, 0.01), at[1] + rng.uniform(-0.01, 0.01), z + thick / 2),
                     (rng.uniform(0.20, 0.24), rng.uniform(0.27, 0.32), thick - 0.003), rng.choice(mats or BOOKS))
        book.rotation_euler = (0, 0, rng.uniform(-0.25, 0.25))
        z += thick
    return z


def bottle(at, mat, height=0.30, radius=0.04):
    lathe("Bottle", at, [(radius, 0), (radius, height * 0.58), (radius * 0.36, height * 0.74), (radius * 0.36, height), (0, height)], mat, 12)


def tumbler(at, mat, height=0.09, radius=0.035):
    lathe("Glass", at, [(radius * 0.85, 0), (radius, height), (radius * 0.85, height), (radius * 0.75, 0.01), (0, 0.01)], mat, 10)


def picture(name, wall, along, z, width, height, patches):
    """A framed canvas flat on the port wall ("port", y along) or the rear wall ("rear", x along).
    Patches are (along offset, z offset, width, height, material) fields of colour on the canvas.
    Each lies 4 mm proud of the one before, so a patch laid over another never shares its plane."""
    def place(depth, offset, dz, w, h, thick, mat, label):
        if wall == "port":
            block(label, (-HALF + depth, along + offset, z + dz), (thick, w, h), mat)
        else:
            block(label, (along + offset, REAR + depth, z + dz), (w, thick, h), mat)
    place(0.025, 0, 0, width, height, 0.05, steel_mat, name + " frame")
    place(0.052, 0, 0, width - 0.07, height - 0.07, 0.008, canvas_mat, name + " canvas")
    for k, (offset, dz, w, h, mat) in enumerate(patches):
        place(0.058 + 0.002 * k, offset, dz, w, h, 0.006 + 0.004 * k, mat, name + " paint")


# --- Shell: boards, concrete, plaster ---------------------------------------------------------
collection("Fabric | loft shell")
LENGTH = FRONT - REAR
sheet("Oak boards", (-HALF, REAR, 0), (2 * HALF, 0, 0), (0, LENGTH, 0), boards_mat, 0.3)
sheet("Ceiling", (-HALF, REAR, CEIL), (2 * HALF, 0, 0), (0, LENGTH, 0), ceiling_mat, 0.4)
for sign in (-1, 1):
    sheet("Side wall", (sign * HALF, REAR, 0), (0, LENGTH, 0), (0, 0, CEIL), concrete_mat, 0.3)
sheet("Rear wall", (-HALF, REAR, 0), (2 * HALF, 0, 0), (0, 0, CEIL), plaster_mat, 0.3)
for sign in (-1, 1):
    block("Skirting", (sign * (HALF - 0.01), (REAR + FRONT) / 2, 0.05), (0.02, LENGTH, 0.10), steel_mat)
block("Rear skirting", (0, REAR + 0.01, 0.05), (2 * HALF, 0.02, 0.10), plaster_mat)

# The window wall: glass from the floor rail to the head, a tall slot window on either side.
front = slab("Window wall", FRONT, FRONT + 0.16, concrete_mat, x=(-4.5, 4.5), z=(0.0, 3.9))
cut(front, prism("Glazing cut", [(-GLASS_HALF, SILL), (GLASS_HALF, SILL), (GLASS_HALF, GLASS_TOP), (-GLASS_HALF, GLASS_TOP)], FRONT - 0.5, FRONT + 0.7, concrete_mat))
for sign in (-1, 1):
    x0, x1 = sign * SIDE_AT - SIDE_HALF, sign * SIDE_AT + SIDE_HALF
    slot = [(x0, SIDE_LOW), (x1, SIDE_LOW), (x1, SIDE_HIGH), (x0, SIDE_HIGH)]
    cut(front, prism("Slot cut", slot, FRONT - 0.5, FRONT + 0.7, concrete_mat))
    sleeve("Slot reveal", slot, FRONT + 0.02, 5.17, steel_mat)
    for x in (x0, x1):
        block("Slot frame", (x, FRONT + 0.03, (SIDE_LOW + SIDE_HIGH) / 2), (0.045, 0.06, SIDE_HIGH - SIDE_LOW + 0.045), steel_mat)
    for z in (SIDE_LOW, SIDE_HIGH, 2.50):
        block("Slot frame", (sign * SIDE_AT, FRONT + 0.03, z), (2 * SIDE_HALF, 0.06, 0.045 if z != 2.50 else 0.03), steel_mat)
for x in (-GLASS_HALF, -0.86, 0.86, GLASS_HALF):
    block("Mullion", (x, FRONT + 0.06, (SILL + GLASS_TOP) / 2), (0.05, 0.09, GLASS_TOP - SILL), steel_mat)
for z, deep in ((SILL - 0.02, 0.10), (GLASS_TOP, 0.07), (3.09, 0.035)):
    block("Glazing rail", (0, FRONT + 0.06, z), (2 * GLASS_HALF + 0.05, 0.09, deep), steel_mat)

# Steel: beams across the room on wall columns, a duct along the port wall, two tracks of spots.
collection("Fabric | loft steel")
BEAMS = [-1.55, 0.25, 2.05, 3.85]
DOWNLIT = (0.25, 2.05)
for y in BEAMS:
    for k in range(6):
        x = -HALF + 1.5 * (k + 0.5)
        block("Beam flange", (x, y, BEAM_UNDER + 0.0125), (1.5, 0.20, 0.025), steel_mat)
        block("Beam web", (x, y, (BEAM_UNDER + CEIL) / 2), (1.5, 0.022, CEIL - BEAM_UNDER), steel_mat)
        block("Beam flange", (x, y, CEIL - 0.0125), (1.5, 0.20, 0.025), steel_mat)
    for sign in (-1, 1):
        block("Beam bearing", (sign * (HALF - 0.03), y, BEAM_UNDER - 0.06), (0.06, 0.30, 0.12), steel_mat)
    # Flush downlights under the beams over the rug.
    if y in DOWNLIT:
        for x in (-1.25, 1.25):
            lathe("Downlight", (x, y, BEAM_UNDER - 0.035), [(0.055, 0.035), (0.065, 0), (0.0, 0)], steel_mat, 12)
            lit(lathe("Downlight lens", (x, y, BEAM_UNDER - 0.038), [(0.05, 0.003), (0.05, 0), (0.0, 0)], spot_mat, 12))
            spot("Downlight", (x, y, BEAM_UNDER - 0.06), (x, y, 0), 60, WARM, 80)
DUCT_X, DUCT_Z = -4.16, 3.10
for k in range(8):
    y0, y1 = REAR + LENGTH * k / 8, REAR + LENGTH * (k + 1) / 8
    rod("Duct", (DUCT_X, y0, DUCT_Z), (DUCT_X, y1, DUCT_Z), 0.15, duct_mat, 14)
    rod("Duct collar", (DUCT_X, y1 - 0.03, DUCT_Z), (DUCT_X, y1 + 0.03, DUCT_Z), 0.165, duct_mat, 14)
for y in BEAMS:
    block("Duct strap", (DUCT_X, y + 0.25, (DUCT_Z + CEIL) / 2 + 0.07), (0.03, 0.006, CEIL - DUCT_Z - 0.14), steel_mat)
TRACK_X = 2.95
SPOTS = [(-0.75, (-3.7, -0.4, 1.2)), (1.15, (-4.4, 2.4, 1.6)), (2.95, (-4.3, 3.3, 0.8)), (4.25, (-3.4, 4.7, 1.4)),
         (-0.75, (3.8, -0.9, 1.3)), (1.15, (3.9, 1.0, 0.7)), (2.95, (4.2, 2.6, 1.3)), (4.25, (4.2, 3.7, 1.3))]
for sign in (-1, 1):
    block("Spot track", (sign * TRACK_X, 1.3, BEAM_UNDER - 0.015), (0.035, 6.6, 0.03), steel_mat)
for index, (y, target) in enumerate(SPOTS):
    sign = -1 if index < 4 else 1
    head = Vector((sign * TRACK_X, y, BEAM_UNDER - 0.10))
    aim = (Vector(target) - head).normalized()
    rod("Spot stem", (head.x, y, BEAM_UNDER - 0.03), head, 0.012, steel_mat, 6)
    rod("Spot can", head - aim * 0.07, head + aim * 0.09, 0.048, steel_mat, 10)
    lit(rod("Spot lens", head + aim * 0.088, head + aim * 0.094, 0.040, spot_mat, 10))
    spot("Track spot", head + aim * 0.12, target, 95, WARM, 62)
# Two more spots over the rug wash the rear wall and the sofa from behind the beam line.
for x in (-1.5, 1.5):
    head = Vector((x, -1.25, BEAM_UNDER - 0.10))
    aim = (Vector((x * 1.1, -2.3, 1.7)) - head).normalized()
    block("Spot track", (x, -1.25, BEAM_UNDER - 0.015), (0.6, 0.035, 0.03), steel_mat)
    rod("Spot can", head - aim * 0.07, head + aim * 0.09, 0.048, steel_mat, 10)
    lit(rod("Spot lens", head + aim * 0.088, head + aim * 0.094, 0.040, spot_mat, 10))
    spot("Wall washer", head + aim * 0.12, (x * 1.1, -2.3, 1.7), 20, WARM, 70)

# The rug: a ribbon pattern woven into a cream ground inside a dark border, within 2 cm of the boards.
collection("Fabric | loft rug")
sheet("Rug border", (-2.33, -1.21, 0.014), (4.66, 0, 0), (0, 4.10, 0), rug_edge_mat, 0.35)
# The field's edges fall on the pattern's 0.278 m grid.
sheet("Rug pattern", (-2.222, -1.111, 0.018), (4.444, 0, 0), (0, 3.889, 0), rug_mat, 0.3)

# --- Rear wall: three canvases over the sofa, a neon ring over the corner of the sectional ------
collection("Fabric | loft rear wall")
picture("Centre canvas", "rear", 0.0, 2.05, 1.50, 1.05, [(-0.30, 0.10, 0.62, 0.62, rust_mat), (0.34, -0.16, 0.50, 0.40, navy_mat), (0.34, 0.30, 0.50, 0.07, ochre_mat)])
picture("Left canvas", "rear", -1.35, 2.05, 0.74, 1.05, [(0, -0.18, 0.50, 0.44, sage_mat), (0, 0.26, 0.50, 0.20, navy_mat)])
picture("Right canvas", "rear", 1.35, 2.05, 0.74, 1.05, [(0, 0.14, 0.50, 0.52, ochre_mat), (0, -0.30, 0.50, 0.12, rust_mat)])
NEON_X = -3.05
lit(ring("Neon ring", (NEON_X, REAR + 0.07, 2.10), 0.36, 0.016, neon_mat))
lit(rod("Neon bar", (NEON_X - 0.45, REAR + 0.07, 1.62), (NEON_X + 0.45, REAR + 0.07, 1.62), 0.016, neon_mat, 8))
# --- Port wall: the media console, its records, books and a painting --------------------------
collection("West wall | loft console")
CON_X, CON_TOP = -4.17, 0.58
block("Console body", (CON_X, 2.40, 0.37), (0.56, 3.10, 0.42), walnut_mat, 0.012)
for y in (0.95, 2.40, 3.85):
    block("Console foot", (CON_X, y, 0.08), (0.46, 0.03, 0.16), steel_mat)
for k in range(5):
    block("Console door", (CON_X + 0.284, 0.87 + 0.615 * (k + 0.5), 0.37), (0.012, 0.595, 0.37), walnut_front_mat)
    block("Console pull", (CON_X + 0.294, 0.87 + 0.615 * (k + 0.5), 0.535), (0.012, 0.16, 0.012), brass_mat)
# Turntable and amplifier.
block("Turntable plinth", (CON_X, 1.22, CON_TOP + 0.035), (0.38, 0.46, 0.07), cabinet_mat, 0.008)
lathe("Platter", (CON_X - 0.02, 1.16, CON_TOP + 0.07), [(0.155, 0), (0.155, 0.018), (0, 0.018)], chrome_mat, 24)
lathe("Record", (CON_X - 0.02, 1.16, CON_TOP + 0.088), [(0.148, 0), (0.148, 0.004), (0, 0.004)], vinyl_mat, 24)
lathe("Record label", (CON_X - 0.02, 1.16, CON_TOP + 0.092), [(0.05, 0), (0.05, 0.002), (0, 0.002)], rust_mat, 16)
rod("Tonearm post", (CON_X + 0.13, 1.38, CON_TOP + 0.07), (CON_X + 0.13, 1.38, CON_TOP + 0.12), 0.014, chrome_mat, 8)
rod("Tonearm", (CON_X + 0.13, 1.38, CON_TOP + 0.115), (CON_X + 0.04, 1.20, CON_TOP + 0.105), 0.006, chrome_mat, 6)
block("Amplifier", (CON_X - 0.02, 1.78, CON_TOP + 0.06), (0.34, 0.40, 0.12), cabinet_mat, 0.006)
for dy in (-0.10, 0.02):
    rod("Amplifier dial", (CON_X + 0.15, 1.78 + dy, CON_TOP + 0.06), (CON_X + 0.158, 1.78 + dy, CON_TOP + 0.06), 0.022, amp_mat, 10)
# Record sleeves lean against the wall beside the deck.
for k in range(7):
    sleeve_card = block("Record sleeve", (CON_X - 0.19 + k * 0.014, 2.30 + rng.uniform(-0.01, 0.01), CON_TOP + 0.158), (0.008, 0.315, 0.315), rng.choice(BOOKS))
    sleeve_card.rotation_euler = (0, math.radians(-9), 0)
# A brass ring sculpture on a stack of books.
top = book_stack((CON_X, 2.92, CON_TOP), 3)
block("Sculpture base", (CON_X, 2.92, top + 0.02), (0.14, 0.14, 0.04), cabinet_mat)
ring("Sculpture ring", (CON_X, 2.92, top + 0.24), 0.19, 0.028, brass_mat, (math.pi / 2, 0, math.radians(72)))
oval("Sculpture ball", (CON_X, 2.92, top + 0.24), (0.07, 0.07, 0.07), brass_mat)
block("Bookend", (CON_X, 3.28, CON_TOP + 0.10), (0.16, 0.012, 0.20), steel_mat)
book_row(CON_X, 3.29, 3.70, CON_TOP, 0.22)
block("Bookend", (CON_X, 3.71, CON_TOP + 0.10), (0.16, 0.012, 0.20), steel_mat)
# Floor speakers at both ends.
for y in (0.60, 4.20):
    block("Speaker", (-4.22, y, 0.52), (0.30, 0.25, 1.00), cabinet_mat, 0.01)
    block("Speaker plinth", (-4.22, y, 0.012), (0.34, 0.29, 0.024), steel_mat)
    for z, radius in ((0.34, 0.085), (0.60, 0.085), (0.84, 0.035)):
        rod("Speaker cone", (-4.07, y, z), (-4.062, y, z), radius, duct_mat, 14)
        rod("Speaker cap", (-4.062, y, z), (-4.058, y, z), radius * 0.35, steel_mat, 8)
# The big painting with its picture light.
picture("Console painting", "port", 2.40, 1.95, 2.10, 1.30, [(-0.52, 0.0, 0.86, 1.05, navy_mat), (-0.52, -0.32, 0.30, 0.30, sage_mat), (0.36, 0.28, 0.72, 0.48, rust_mat), (0.36, -0.30, 0.72, 0.42, canvas_mat), (0.40, -0.02, 0.92, 0.05, ochre_mat)])
rod("Picture light arm", (-HALF, 2.40, 2.72), (-4.28, 2.40, 2.76), 0.008, brass_mat, 6)
rod("Picture light", (-4.28, 1.95, 2.76), (-4.28, 2.85, 2.76), 0.022, brass_mat, 8)
lit(block("Picture light glow", (-4.28, 2.40, 2.742), (0.02, 0.84, 0.006), shade_mat))

# --- The lounge: floor lamp and the big plant to port, a side table to starboard -----------------------------
collection("Fabric | loft lounge")
LAMP_AT = (-3.72, 0.22)
lathe("Floor lamp foot", (*LAMP_AT, 0), [(0.17, 0), (0.17, 0.02), (0.02, 0.035), (0, 0.035)], steel_mat, 20)
rod("Floor lamp pole", (*LAMP_AT, 0.03), (*LAMP_AT, 1.52), 0.012, brass_mat, 8)
lit(lathe("Floor lamp shade", (*LAMP_AT, 1.42), [(0.01, 0.34), (0.20, 0.34), (0.24, 0), (0.01, 0)], shade_mat, 20))
TABLE_AT = (2.28, -1.80)
lathe("Side table", (*TABLE_AT, 0), [(0.20, 0), (0.20, 0.015), (0.018, 0.03), (0.018, 0.50), (0.27, 0.50), (0.27, 0.53), (0, 0.53)], steel_mat, 24)
lathe("Table lamp base", (TABLE_AT[0] - 0.05, TABLE_AT[1] - 0.06, 0.53), [(0.07, 0), (0.09, 0.08), (0.06, 0.17), (0.015, 0.20), (0.015, 0.27), (0, 0.27)], pot_mat, 16)
lit(lathe("Table lamp shade", (TABLE_AT[0] - 0.05, TABLE_AT[1] - 0.06, 0.78), [(0.01, 0.20), (0.10, 0.20), (0.14, 0), (0.01, 0)], shade_mat, 16))
book_stack((TABLE_AT[0] + 0.09, TABLE_AT[1] + 0.10, 0.53), 2)
lathe("Mug", (TABLE_AT[0] + 0.02, TABLE_AT[1] - 0.20 + 0.36, 0.53), [(0.036, 0), (0.04, 0.09), (0.034, 0.09), (0.03, 0.012), (0, 0.012)], teal_mat, 10)
# A fiddle-leaf fig at the open end of the sofa, in the rear starboard corner beside the shelving.
FIG = (3.55, -1.74)
lathe("Fig pot", (*FIG, 0), [(0.20, 0), (0.29, 0.50), (0.26, 0.50), (0.25, 0.44), (0, 0.44)], pot_mat, 20)
lathe("Fig soil", (*FIG, 0.44), [(0.25, 0), (0, 0.005)], soil_mat, 12)
rod("Fig trunk", (*FIG, 0.44), (FIG[0] + 0.05, FIG[1] + 0.03, 1.55), 0.022, trunk_mat, 6)
rod("Fig trunk", (FIG[0] + 0.05, FIG[1] + 0.03, 1.55), (FIG[0] + 0.14, FIG[1] + 0.10, 2.25), 0.016, trunk_mat, 6)
rod("Fig branch", (FIG[0] + 0.03, FIG[1] + 0.02, 1.10), (FIG[0] + 0.30, FIG[1] - 0.05, 1.75), 0.013, trunk_mat, 6)
for k in range(40):
    t = k / 39
    height = 0.95 + 1.35 * t
    stem_x = FIG[0] + 0.05 + 0.10 * max(0.0, (height - 1.55) / 0.7) + (0.16 if k % 3 == 0 and height < 1.8 else 0)
    stem_y = FIG[1] + 0.03 + 0.07 * max(0.0, (height - 1.55) / 0.7)
    leaf((stem_x, stem_y, height), k * 2.4 + 0.4, math.radians(rng.uniform(-5, 40)), rng.uniform(0.42, 0.60), rng.uniform(0.26, 0.36), leaf_mat if k % 2 else leaf_dark_mat)
# Snake plants in a tall pot under the port slot window.
SNAKE = (-3.66, 4.48)
lathe("Snake pot", (*SNAKE, 0), [(0.17, 0), (0.19, 0.46), (0.17, 0.46), (0.165, 0.42), (0, 0.42)], cabinet_mat, 16)
for k in range(11):
    turn = k * 2.1
    leaf((SNAKE[0] + 0.07 * math.cos(turn), SNAKE[1] + 0.07 * math.sin(turn), 0.42), turn, math.radians(rng.uniform(68, 86)), rng.uniform(0.45, 0.85), 0.085, leaf_mat if k % 2 else leaf_dark_mat)

# --- Starboard: the kitchen counter under the planter and the jug -----------------------------
collection("East wall | herbalist counter")
adopt_planter()
COUNTER_X = 4.125
block("Counter plinth", (COUNTER_X + 0.03, 3.025, 0.05), (0.60, 2.90, 0.10), steel_mat)
for k in range(5):
    y = 1.56 + 0.59 * (k + 0.5)
    block("Counter cabinet", (COUNTER_X, y, 0.595), (0.69, 0.585, 0.98), cabinet_mat, 0.008)
    block("Counter pull", (COUNTER_X - 0.352, y, 1.035), (0.014, 0.40, 0.014), brass_mat)
block("Counter top", (4.11, 3.025, BENCH - 0.0225), (0.78, 3.02, 0.045), stone_mat, 0.008)
# Sink and tap at the near end, fruit beside them.
block("Sink", (4.10, 2.42, BENCH + 0.002), (0.40, 0.46, 0.004), steel_mat)
rod("Tap", (4.36, 2.42, BENCH), (4.36, 2.42, BENCH + 0.34), 0.014, brass_mat, 8)
rod("Tap", (4.36, 2.42, BENCH + 0.34), (4.16, 2.42, BENCH + 0.34), 0.012, brass_mat, 8)
rod("Tap", (4.16, 2.42, BENCH + 0.34), (4.16, 2.42, BENCH + 0.27), 0.012, brass_mat, 8)
lathe("Fruit bowl", (4.08, 1.86, BENCH), [(0.06, 0), (0.17, 0.085), (0.16, 0.085), (0.05, 0.012), (0, 0.012)], walnut_front_mat, 16)
for dx, dy, dz, mat in ((0.0, 0.0, 0.085, orange_mat), (0.07, 0.04, 0.075, orange_mat), (-0.06, 0.05, 0.075, lemon_mat), (0.0, -0.07, 0.075, orange_mat), (0.01, 0.02, 0.14, lemon_mat)):
    oval("Fruit", (4.08 + dx, 1.86 + dy, BENCH + dz), (0.042, 0.042, 0.040), mat)
# A walnut shelf with glasses and bottles, clear of the planter, and two pendants over the sink end.
block("Wall shelf", (4.36, 2.15, 1.92), (0.26, 1.10, 0.035), walnut_mat)
for y in (1.70, 2.60):
    block("Shelf bracket", (4.46, y, 1.86), (0.06, 0.02, 0.10), steel_mat)
for k in range(4):
    tumbler((4.36, 1.72 + k * 0.10, 1.9375), glass_mat)
bottle((4.38, 2.25, 1.9375), bottle_green_mat, 0.30)
bottle((4.36, 2.36, 1.9375), bottle_amber_mat, 0.26)
bottle((4.38, 2.48, 1.9375), glass_mat, 0.32, 0.035)
PENDANTS = [(3.98, 1.80), (3.98, 2.52)]
for x, y in PENDANTS:
    rod("Pendant cord", (x, y, 2.62), (x, y, CEIL), 0.004, steel_mat, 4)
    lathe("Pendant", (x, y, 2.40), [(0.13, 0), (0.13, 0.02), (0.05, 0.18), (0.02, 0.22), (0, 0.22)], brass_mat, 16)
    lit(lathe("Pendant bulb", (x, y, 2.395), [(0.0, 0), (0.11, 0.003), (0.11, 0.006), (0, 0.006)], shade_mat, 12))

collection("Fabric | loft kitchen")
for y in (1.95, 2.85):
    lathe("Stool seat", (3.52, y, 0.70), [(0.15, 0), (0.17, 0.02), (0.17, 0.05), (0, 0.05)], walnut_front_mat, 16)
    for k in range(4):
        turn = math.pi / 4 + k * math.pi / 2
        rod("Stool leg", (3.52 + 0.12 * math.cos(turn), y + 0.12 * math.sin(turn), 0.70), (3.52 + 0.19 * math.cos(turn), y + 0.19 * math.sin(turn), 0), 0.011, steel_mat, 6)
    ring("Stool rest", (3.52, y, 0.26), 0.165, 0.008, brass_mat, (0, 0, 0))

# --- Where the hearth stood: a brass bar cart ---------------------------------------------------
collection("Kettle")
CART = (3.96, 0.94)
for sx in (-0.21, 0.21):
    for sy in (-0.34, 0.34):
        rod("Cart post", (CART[0] + sx, CART[1] + sy, 0.07), (CART[0] + sx, CART[1] + sy, 0.92), 0.011, brass_mat, 6)
        rod("Cart wheel", (CART[0] + sx - 0.012, CART[1] + sy, 0.04), (CART[0] + sx + 0.012, CART[1] + sy, 0.04), 0.04, steel_mat, 10)
for z in (0.28, 0.80):
    block("Cart tray", (CART[0], CART[1], z), (0.46, 0.72, 0.018), walnut_front_mat)
    for sy in (-0.35, 0.35):
        rod("Cart rail", (CART[0] - 0.21, CART[1] + sy, z + 0.07), (CART[0] + 0.21, CART[1] + sy, z + 0.07), 0.007, brass_mat, 6)
rod("Cart handle", (CART[0] - 0.21, CART[1] - 0.34, 0.92), (CART[0] + 0.21, CART[1] - 0.34, 0.92), 0.011, brass_mat, 6)
bottle((CART[0] + 0.10, CART[1] + 0.20, 0.809), bottle_green_mat, 0.31)
bottle((CART[0] - 0.02, CART[1] + 0.24, 0.809), bottle_amber_mat, 0.27, 0.045)
bottle((CART[0] + 0.12, CART[1] + 0.06, 0.809), glass_mat, 0.29, 0.036)
lathe("Shaker", (CART[0] - 0.10, CART[1] - 0.02, 0.809), [(0.038, 0), (0.045, 0.14), (0.03, 0.19), (0.024, 0.22), (0, 0.22)], chrome_mat, 12)
for k in range(3):
    tumbler((CART[0] - 0.10 + k * 0.09, CART[1] - 0.22, 0.809), glass_mat)
lathe("Ice bucket", (CART[0], CART[1] + 0.12, 0.289), [(0.09, 0), (0.11, 0.18), (0.10, 0.18), (0.085, 0.012), (0, 0.012)], chrome_mat, 16)
bottle((CART[0] + 0.08, CART[1] - 0.18, 0.289), bottle_green_mat, 0.33, 0.042)
bottle((CART[0] - 0.08, CART[1] - 0.20, 0.289), bottle_amber_mat, 0.30, 0.042)

# --- Starboard rear: steel shelving with books beside the chaise --------------------------------
collection("Fabric | loft shelving")
SHELF_X, SHELF_Y0, SHELF_Y1 = 4.28, -1.80, -0.20
LEVELS = [0.12, 0.56, 1.00, 1.44, 1.88, 2.32]
for x in (SHELF_X - 0.17, SHELF_X + 0.17):
    for y in (SHELF_Y0, SHELF_Y1):
        block("Shelving post", (x, y, 1.19), (0.025, 0.025, 2.38), steel_mat)
for z in LEVELS:
    block("Shelving board", (SHELF_X, (SHELF_Y0 + SHELF_Y1) / 2, z), (0.36, SHELF_Y1 - SHELF_Y0, 0.03), walnut_mat)
book_row(SHELF_X, -1.76, -1.05, LEVELS[0] + 0.015, 0.24)
book_row(SHELF_X, -1.20, -0.26, LEVELS[1] + 0.015, 0.24)
book_stack((SHELF_X, -1.55, LEVELS[1] + 0.015), 4)
book_row(SHELF_X, -1.76, -0.90, LEVELS[2] + 0.015, 0.24)
lathe("Shelf vase", (SHELF_X, -0.55, LEVELS[2] + 0.015), [(0.05, 0), (0.09, 0.10), (0.07, 0.22), (0.03, 0.27), (0.04, 0.30), (0, 0.30)], teal_mat, 14)
lathe("Shelf globe lamp", (SHELF_X, -1.50, LEVELS[3] + 0.015), [(0.05, 0), (0.05, 0.03), (0.02, 0.04), (0, 0.04)], brass_mat, 12)
lit(oval("Shelf globe", (SHELF_X, -1.50, LEVELS[3] + 0.16), (0.12, 0.12, 0.12), shade_mat))
book_row(SHELF_X, -1.15, -0.26, LEVELS[3] + 0.015, 0.24)
book_row(SHELF_X, -1.76, -1.25, LEVELS[4] + 0.015, 0.24)
lathe("Shelf pot", (SHELF_X, -0.70, LEVELS[4] + 0.015), [(0.07, 0), (0.09, 0.13), (0.08, 0.13), (0, 0.11)], pot_mat, 12)
for k in range(9):
    leaf((SHELF_X, -0.70, LEVELS[4] + 0.13), k * 0.7, math.radians(rng.uniform(-35, 50)), rng.uniform(0.16, 0.30), 0.09, leaf_mat if k % 2 else leaf_dark_mat)
book_stack((SHELF_X, -0.60, LEVELS[5] + 0.015), 3)
block("Shelf box", (SHELF_X, -1.40, LEVELS[5] + 0.11), (0.28, 0.40, 0.19), cabinet_mat)

# The sectional runs on along the rear wall from the sitter's sofa into the port corner and
# returns along the port wall: a true L, clear of the screen volume and of the crystal ball.
collection("Fabric | loft sectional")
RUN_X0, RUN_X1 = -4.44, -1.48
RET_Y1 = -0.28
for x in (-4.36, -3.42, -2.45, -1.56):
    for y in (-2.18, -1.45):
        rod("Sectional leg", (x, y, 0), (x, y, 0.13), 0.016, steel_mat, 6)
for x in (-4.36, -3.42):
    rod("Sectional leg", (x, RET_Y1 - 0.08, 0), (x, RET_Y1 - 0.08, 0.13), 0.016, steel_mat, 6)
block("Sectional base", ((RUN_X0 + RUN_X1) / 2, -1.815, 0.20), (RUN_X1 - RUN_X0, 0.89, 0.14), sofa_base_mat, 0.02)
block("Sectional base", (-3.89, (-1.365 + RET_Y1) / 2, 0.20), (1.10, RET_Y1 + 1.365, 0.14), sofa_base_mat, 0.02)
block("Sectional back", ((RUN_X0 + RUN_X1) / 2, -2.19, 0.57), (RUN_X1 - RUN_X0, 0.14, 0.60), sofa_base_mat, 0.03)
block("Sectional back", (-4.37, (-2.11 + RET_Y1) / 2, 0.57), (0.14, RET_Y1 + 2.11, 0.60), sofa_base_mat, 0.03)
for x in (-1.93, -2.82):
    block("Sectional cushion", (x, -1.75, 0.355), (0.87, 0.74, 0.19), sofa_mat, 0.045)
    back = block("Sectional back cushion", (x, -2.09, 0.68), (0.86, 0.16, 0.44), sofa_mat, 0.05)
    back.rotation_euler = (math.radians(-10), 0, 0)
block("Corner cushion", (-3.79, -1.75, 0.355), (1.03, 0.74, 0.19), sofa_mat, 0.045)
back = block("Sectional back cushion", (-3.70, -2.09, 0.68), (0.84, 0.16, 0.44), sofa_mat, 0.05)
back.rotation_euler = (math.radians(-10), 0, 0)
for y in (-1.10, -0.57):
    block("Return cushion", (-3.79, y, 0.355), (1.03, 0.52, 0.19), sofa_mat, 0.045)
for y in (-1.50, -0.74):
    back = block("Return back cushion", (-4.25, y, 0.68), (0.16, 0.74, 0.44), sofa_mat, 0.05)
    back.rotation_euler = (0, math.radians(-10), 0)
block("Return arm", (-3.89, RET_Y1 - 0.09, 0.42), (1.10, 0.18, 0.44), sofa_base_mat, 0.03)
pillow = block("Sectional pillow", (-2.05, -1.95, 0.63), (0.42, 0.13, 0.36), teal_mat, 0.05)
pillow.rotation_euler = (math.radians(-18), 0, math.radians(-8))
pillow = block("Sectional pillow", (-4.10, -0.66, 0.63), (0.13, 0.40, 0.36), mustard_mat, 0.05)
pillow.rotation_euler = (0, math.radians(-16), math.radians(6))
pillow = block("Sectional pillow", (-4.02, -1.86, 0.63), (0.38, 0.13, 0.34), teal_mat, 0.05)
pillow.rotation_euler = (math.radians(-16), 0, math.radians(38))
folded = block("Folded throw", (-3.72, -1.02, 0.475), (0.50, 0.30, 0.05), throw_mat, 0.02)
folded.rotation_euler = (0, 0, math.radians(78))

# --- The sitter's sofa: a low three-seat run of the sectional ---------------------------------
# Its starboard end stops short and its arm is set back: the crystal ball stands just beyond.
collection("South wall | loft sofa")
for x in (-1.38, 0, 1.22):
    for y in (-2.18, -1.45):
        rod("Sofa leg", (x, y, 0), (x, y, 0.13), 0.016, steel_mat, 6)
block("Sofa base", (-0.085, -1.815, 0.20), (2.75, 0.89, 0.14), sofa_base_mat, 0.02)
block("Sofa back", (0, -2.19, 0.57), (2.92, 0.14, 0.60), sofa_base_mat, 0.03)
for x in (-0.88, 0, 0.86):
    block("Seat cushion", (x, -1.75, 0.355), (0.86 if x < 0.5 else 0.84, 0.74, 0.19), sofa_mat, 0.045)
    back = block("Back cushion", (x, -2.09, 0.68), (0.86, 0.16, 0.44), sofa_mat, 0.05)
    back.rotation_euler = (math.radians(-10), 0, 0)
block("Sofa arm", (1.375, -1.89, 0.385), (0.17, 0.72, 0.51), sofa_base_mat, 0.03)
for y in (-2.18, -1.60):
    rod("Sofa leg", (1.39, y, 0), (1.39, y, 0.13), 0.016, steel_mat, 6)
pillow = block("Sofa pillow", (-1.02, -1.96, 0.62), (0.40, 0.13, 0.36), mustard_mat, 0.05)
pillow.rotation_euler = (math.radians(-16), 0, math.radians(-10))
pillow = block("Sofa pillow", (1.00, -1.97, 0.61), (0.38, 0.13, 0.34), mustard_mat, 0.05)
pillow.rotation_euler = (math.radians(-14), 0, math.radians(7))
block("Throw over the arm", (1.375, -1.80, 0.648), (0.19, 0.44, 0.016), throw_mat)
block("Throw over the arm", (1.468, -1.80, 0.46), (0.016, 0.44, 0.38), throw_mat)
block("Throw over the arm", (1.282, -1.80, 0.57), (0.016, 0.44, 0.16), throw_mat)

# --- Light for the bake: warm lamps indoors, the cool city through the glass --------------------
window_light("City light", (0, FRONT - 0.2, 1.9), (5.0, 3.2), 120, CITY, (math.radians(-90), 0, 0))
for sign in (-1, 1):
    glow("Slot window light", (sign * SIDE_AT, FRONT - 0.3, 2.0), 22, CITY, 0.3)
glow("Floor lamp glow", (*LAMP_AT, 1.58), 80, LAMP, 0.15)
glow("Table lamp glow", (TABLE_AT[0] - 0.05, TABLE_AT[1] - 0.06, 0.88), 26, LAMP, 0.10)
for x, y in PENDANTS:
    glow("Pendant glow", (x, y, 2.30), 22, LAMP, 0.10)
glow("Picture light glow", (-4.22, 2.40, 2.70), 14, WARM, 0.2)
glow("Globe lamp glow", (SHELF_X - 0.2, -1.50, LEVELS[3] + 0.18), 9, LAMP, 0.12)
glow("Neon glow", (NEON_X, REAR + 0.25, 2.0), 16, (1.0, 0.22, 0.50), 0.3)
glow("Amplifier glow", (CON_X + 0.3, 1.74, CON_TOP + 0.08), 1.5, (1.0, 0.55, 0.15), 0.05)

finish("city_loft")
