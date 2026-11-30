"""Tea house skin of the attic: a Japanese tea room at night on the attic's floor plan.

Tatami in offset rows with dark cloth borders, dark timber posts and a coffered grid ceiling over
sand plaster, a lantern-lit shoji bay and a tokonoma alcove with a scroll and flowers to port, a
step chest under the planter and the jug to starboard, painted sliding doors behind the sitter.
The front wall opens between slid-back shoji onto the veranda and the garden, with a round moon
window on either side. The sitter has a low timber daybed with floor cushions.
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

CEIL = 3.62
BAYS = [REAR, -0.525, 1.25, 3.025, FRONT]
ROWS, MAT_END = 8, 4.35
ROW = (MAT_END - REAR) / ROWS
OPEN_HALF, OPEN_TOP, SILL = 2.62, 3.10, 0.11
MOON_Z, MOON_R = 1.95, 0.56
LAMP, MOON = (1.0, 0.62, 0.30), (0.46, 0.62, 1.0)
rng = random.Random(12)
begin((0.004, 0.006, 0.012))

tatami_mats = [material("Tatami straw", (0.62, 0.56, 0.34)), material("Tatami green", (0.56, 0.56, 0.34)), material("Tatami aged", (0.64, 0.54, 0.30))]
heri_mat = material("Tatami border", (0.03, 0.04, 0.07))
timber_mat = material("Dark timber", (0.13, 0.08, 0.05))
cedar_mat = material("Cedar boards", (0.52, 0.36, 0.22))
ceiling_beam_mat = material("Cedar lattice", (0.30, 0.19, 0.11))
veranda_mat = material("Veranda boards", (0.36, 0.24, 0.14))
log_mat = material("Alcove log", (0.50, 0.36, 0.22))
plaster_mat = material("Sand plaster", (0.62, 0.54, 0.38))
alcove_mat = material("Alcove plaster", (0.34, 0.38, 0.30))
paper_mat = material("Shoji paper", (0.92, 0.88, 0.76))
garden_paper_mat = material("Garden shoji paper", (0.92, 0.86, 0.72), 0.5, glow=0.6)
lattice_mat = material("Shoji lattice", (0.34, 0.22, 0.12))
fusuma_mat = material("Fusuma paper", (0.80, 0.74, 0.60))
ink_mats = [material("Ink wash far", (0.76, 0.71, 0.60)), material("Ink wash middle", (0.68, 0.65, 0.56)), material("Ink wash near", (0.58, 0.57, 0.51))]
gold_mat = material("Gold leaf", (0.80, 0.60, 0.22))
lacquer_mat = material("Black lacquer", (0.02, 0.02, 0.025), 0.2)
red_mat = material("Red lacquer", (0.56, 0.07, 0.04), 0.2)
chest_mat = material("Keyaki chest", (0.42, 0.20, 0.09))
drawer_mat = material("Keyaki drawer", (0.50, 0.25, 0.11))
iron_mat = material("Black iron", (0.04, 0.04, 0.045), 0.5, 0.6)
indigo_mat = material("Indigo cloth", (0.08, 0.14, 0.34))
persimmon_mat = material("Persimmon cloth", (0.70, 0.30, 0.12))
lantern_mat = material("Lantern paper", (1.0, 0.76, 0.44), 0.4, glow=2.0)
ember_mat = material("Charcoal ember", (1.0, 0.35, 0.08), 0.4, glow=3.0)
ash_mat = material("Brazier ash", (0.50, 0.49, 0.47))
porcelain_mat = material("Blue porcelain", (0.78, 0.82, 0.88), 0.2)
celadon_mat = material("Celadon", (0.50, 0.66, 0.56), 0.2)
bronze_mat = material("Old bronze", (0.22, 0.20, 0.14), 0.4, 0.8)
scroll_mat = material("Scroll paper", (0.88, 0.84, 0.72))
mount_mat = material("Scroll mount", (0.24, 0.30, 0.30))
ink_mat = material("Brush ink", (0.03, 0.03, 0.035))
branch_mat = material("Branch", (0.16, 0.11, 0.08))
blossom_mat = material("Plum blossom", (0.92, 0.50, 0.58))
leaf_mat = material("Pine green", (0.08, 0.24, 0.12))
sweet_mat = material("Sweet green", (0.50, 0.66, 0.30))
white_mat = material("Rice white", (0.90, 0.88, 0.82))


def rod(name, a, b, radius, mat, segments=10):
    """A round bar between two points."""
    a, b = Vector(a), Vector(b)
    bpy.ops.mesh.primitive_cylinder_add(vertices=segments, radius=radius, depth=(b - a).length, location=(a + b) / 2)
    obj = bpy.context.object
    obj.name = name
    obj.data.materials.append(mat)
    obj.rotation_euler = (b - a).to_track_quat("Z", "Y").to_euler()
    return obj


def bar(name, a, b, across, deep, mat, piece=0.9):
    """A squared timber along X, Y or Z between two points, cut into pieces so the baked light can
    change along it. Along X the section is (y, z); along Y it is (x, z); along Z it is (x, y)."""
    a, b = Vector(a), Vector(b)
    span = b - a
    axis = max(range(3), key=lambda i: abs(span[i]))
    count = max(1, round(span.length / piece))
    step = span.length / count
    size = [(step, across, deep), (across, step, deep), (across, deep, step)][axis]
    for k in range(count):
        block(name, a + span * ((k + 0.5) / count), size, mat)


def flat(obj):
    """A border or line lying on a surface: it must not shadow the surface under it in the bake."""
    obj.visible_shadow = obj.visible_diffuse = False
    return obj


def lit(obj):
    """Lantern paper glows by itself and must not shadow the bake light inside it."""
    obj.visible_shadow = obj.visible_diffuse = False
    return obj


def back_light(name, at, size, energy, colour, toward):
    """An area light behind a paper screen on a side wall, facing the room along X."""
    return window_light(name, at, size, energy, colour, (0, math.radians(-90 * toward), 0))


def leaf(at, heading, pitch, length, width, mat):
    """A folded leaf seen from both sides, growing from a point at a compass heading and pitch."""
    points = [(0, 0, 0), (length * 0.45, width / 2, length * 0.05), (length, 0, -length * 0.10),
              (length * 0.45, -width / 2, length * 0.05), (length * 0.5, 0, 0)]
    faces = [(0, 1, 4), (1, 2, 4), (2, 3, 4), (3, 0, 4)]
    obj = mesh("Leaf", points, faces + [tuple(reversed(f)) for f in faces], mat)
    obj.location, obj.rotation_euler = at, (0, -pitch, heading)
    return obj


def bud(name, at, radius, mat, squash=1.0):
    """A small rounded lump: blossoms, sweets, foliage pads."""
    profile = [(radius * math.sin(math.pi * k / 4), radius * squash * (1 - math.cos(math.pi * k / 4))) for k in range(5)]
    return lathe(name, (at[0], at[1], at[2] - radius * squash), profile, mat, 7)


def shoji(name, axis, plane, lo, hi, z0, z1, facing, paper, cols, rows, cell=0.18, wood=None):
    """A paper screen with its frame and lattice. axis "x": it stands in the plane x = plane and
    runs lo..hi along Y; axis "y": in the plane y = plane, running along X. facing is the sign of
    the direction from the screen into the room."""
    def at(u, z, off):
        return (plane + facing * off, u, z) if axis == "x" else (u, plane + facing * off, z)

    def piece(label, u, z, w, h, off, thick, mat):
        block(label, at(u, z, off), (thick, w, h) if axis == "x" else (w, thick, h), mat)

    wood = wood or lattice_mat
    run = (0, hi - lo, 0) if axis == "x" else (hi - lo, 0, 0)
    room = at((lo + hi) / 2, (z0 + z1) / 2, 3.0)
    sheet(name + " paper", at(lo, z0, 0), run, (0, 0, z1 - z0), paper, cell, toward=room)
    stile, mid = 0.04, (lo + hi) / 2
    for u in (lo + stile / 2, hi - stile / 2):
        piece(name + " frame", u, (z0 + z1) / 2, stile, z1 - z0, 0.016, 0.032, wood)
    for z in (z0 + 0.035, z1 - stile / 2):
        piece(name + " frame", mid, z, hi - lo, 0.07 if z < z0 + 0.1 else stile, 0.016, 0.032, wood)
    for k in range(1, cols):
        piece(name + " lattice", lo + (hi - lo) * k / cols, (z0 + z1) / 2, 0.013, z1 - z0, 0.008, 0.016, wood)
    for k in range(1, rows):
        piece(name + " lattice", mid, z0 + (z1 - z0) * k / rows, hi - lo, 0.013, 0.008, 0.016, wood)


def andon(at, size=0.30, height=0.80, energy=70):
    """A paper floor lantern: a black frame on four legs around a glowing paper box. Nothing of it
    shadows the bake, so its light falls as a clean pool on the mats around it."""
    x, y = at
    h = size / 2
    for sx in (-1, 1):
        for sy in (-1, 1):
            flat(block("Andon frame", (x + sx * h, y + sy * h, height / 2), (0.024, 0.024, height), lacquer_mat))
    for z in (0.17, 0.42, height - 0.03):
        thick = 0.012 if z == 0.42 else 0.024
        for s in (-1, 1):
            flat(block("Andon frame", (x, y + s * h, z), (size, thick, thick), lacquer_mat))
            flat(block("Andon frame", (x + s * h, y, z), (thick, size, thick), lacquer_mat))
    box = height - 0.03 - 0.17
    for s in (-1, 1):
        lit(block("Andon paper", (x, y + s * (h - 0.004), 0.17 + box / 2), (size - 0.02, 0.004, box), lantern_mat))
        lit(block("Andon paper", (x + s * (h - 0.004), y, 0.17 + box / 2), (0.004, size - 0.02, box), lantern_mat))
    flat(block("Andon floor", (x, y, 0.165), (size, size, 0.012), lacquer_mat))
    glow("Andon glow", (x, y, 0.42), energy, LAMP, 0.08)


def drawer(x, y, z, wide, high):
    """A drawer front on the chest's room face with its iron pull."""
    block("Chest drawer", (x - 0.006, y, z), (0.012, wide - 0.03, high - 0.03), drawer_mat)
    block("Chest pull plate", (x - 0.014, y, z), (0.004, 0.07, 0.05), iron_mat)
    block("Chest pull", (x - 0.022, y, z - 0.012), (0.012, 0.11, 0.012), iron_mat)


# --- Floor: eight rows of mats, every other row shifted by half a mat ---------------------------
collection("Fabric | tea room floor")
for j in range(ROWS):
    y0 = REAR + j * ROW
    edges = [-HALF, -3.6, -1.8, 0.0, 1.8, 3.6, HALF] if j % 2 else [-HALF, -2.7, -0.9, 0.9, 2.7, HALF]
    for x0, x1 in zip(edges, edges[1:]):
        sheet("Tatami", (x0, y0, 0), (x1 - x0, 0, 0), (0, ROW, 0), rng.choice(tatami_mats), 0.2)
        if x1 < HALF:
            flat(sheet("Tatami joint", (x1 - 0.004, y0, 0.002), (0.008, 0, 0), (0, ROW, 0), heri_mat, 0.3))
for j in range(ROWS + 1):
    flat(sheet("Tatami border", (-HALF, REAR + j * ROW - 0.03, 0.004), (2 * HALF, 0, 0), (0, 0.06, 0), heri_mat, 0.3))
# A strip of polished boards runs along the open wall.
sheet("Inner veranda", (-HALF, MAT_END + 0.03, 0), (2 * HALF, 0, 0), (0, FRONT - MAT_END - 0.03, 0), veranda_mat, 0.25)
for y in (MAT_END + 0.18, MAT_END + 0.32):
    flat(sheet("Board joint", (-HALF, y, 0.002), (2 * HALF, 0, 0), (0, 0.006, 0), timber_mat, 0.45))

# --- Shell: plaster between timber, a board ceiling under a lattice of beams --------------------
collection("Fabric | tea room shell")
LENGTH = FRONT - REAR
for sign in (-1, 1):
    sheet("Side wall", (sign * HALF, REAR, 0), (0, LENGTH, 0), (0, 0, CEIL), plaster_mat, 0.3)
sheet("Rear wall", (-HALF, REAR, 0), (2 * HALF, 0, 0), (0, 0, CEIL), plaster_mat, 0.3)
sheet("Ceiling boards", (-HALF, REAR, CEIL), (2 * HALF, 0, 0), (0, LENGTH, 0), cedar_mat, 0.45)
front = slab("Garden wall", FRONT, FRONT + 0.16, plaster_mat, x=(-4.5, 4.5), z=(0.0, 3.9))
cut(front, prism("Garden cut", [(-OPEN_HALF, SILL), (OPEN_HALF, SILL), (OPEN_HALF, OPEN_TOP), (-OPEN_HALF, OPEN_TOP)], FRONT - 0.5, FRONT + 0.7, plaster_mat))
for sign in (-1, 1):
    cx = sign * 3.5
    cut(front, cylinder_cutter((cx, FRONT, MOON_Z), MOON_R))
    tube("Moon window reveal", (cx, FRONT + 0.02, MOON_Z), MOON_R, 0.36, timber_mat)
    ring("Moon window rim", (cx, FRONT - 0.005, MOON_Z), MOON_R + 0.03, 0.04, timber_mat)
    # A lattice of thin bars across the circle, closer together toward one side.
    for d in (-0.30, -0.06, 0.14, 0.30):
        chord = math.sqrt(MOON_R ** 2 - d ** 2)
        block("Moon window lattice", (cx + sign * d, FRONT + 0.05, MOON_Z), (0.018, 0.02, 2 * chord), timber_mat)
        block("Moon window lattice", (cx, FRONT + 0.05, MOON_Z + d), (2 * chord, 0.02, 0.018), timber_mat)

# Timber frame.
for sign in (-1, 1):
    deep = 0.14 if sign < 0 else 0.10
    for y in BAYS:
        y = min(max(y, REAR + 0.07), FRONT - 0.07)
        bar("Post", (sign * (HALF - deep / 2), y, 0), (sign * (HALF - deep / 2), y, CEIL), deep, 0.14, timber_mat)
    bar("Wall plate", (sign * (HALF - 0.08), REAR, CEIL - 0.11), (sign * (HALF - 0.08), FRONT, CEIL - 0.11), 0.16, 0.22, timber_mat)
for x in (-1.88, 1.88):
    bar("Post", (x, REAR + 0.05, 0), (x, REAR + 0.05, CEIL), 0.14, 0.10, timber_mat)
for x in (-2.70, 2.70):
    bar("Post", (x, FRONT - 0.04, 0), (x, FRONT - 0.04, CEIL), 0.15, 0.08, timber_mat)
for y in (REAR + 0.08, FRONT - 0.08):
    bar("Wall plate", (-HALF, y, CEIL - 0.11), (HALF, y, CEIL - 0.11), 0.16, 0.22, timber_mat)
# The tie rail that runs round a tea room above door height.
RAIL = 2.22
for a, b in zip(BAYS, BAYS[1:]):
    bar("Tie rail", (HALF - 0.025, a, RAIL), (HALF - 0.025, b, RAIL), 0.05, 0.11, timber_mat)
    if a != 1.25:
        bar("Tie rail", (-HALF + 0.025, a, RAIL), (-HALF + 0.025, b, RAIL), 0.05, 0.11, timber_mat)
for x0, x1 in ((-HALF, -1.95), (1.95, HALF)):
    bar("Tie rail", (x0, REAR + 0.025, RAIL), (x1, REAR + 0.025, RAIL), 0.05, 0.11, timber_mat)
for x0, x1 in ((-HALF, -2.77), (2.77, HALF)):
    bar("Skirting", (x0, FRONT - 0.015, 0.06), (x1, FRONT - 0.015, 0.06), 0.03, 0.12, timber_mat)
# Ceiling lattice.
for k in range(1, 8):
    y = REAR + k * LENGTH / 8
    bar("Ceiling lattice", (-HALF, y, CEIL - 0.045), (HALF, y, CEIL - 0.045), 0.07, 0.08, ceiling_beam_mat, 0.9)
for k in range(1, 10):
    x = -HALF + k * 0.9
    bar("Ceiling lattice", (x, REAR, CEIL - 0.046), (x, FRONT, CEIL - 0.046), 0.07, 0.08, ceiling_beam_mat, 0.9)

# The garden opening: threshold, lintel, a transom of upright slats, a shoji leaf slid to each side.
collection("Fabric | tea room garden wall")
bar("Threshold", (-OPEN_HALF - 0.01, FRONT + 0.03, SILL / 2), (OPEN_HALF + 0.01, FRONT + 0.03, SILL / 2), 0.26, SILL, timber_mat)
bar("Lintel", (-OPEN_HALF - 0.15, FRONT - 0.01, OPEN_TOP + 0.06), (OPEN_HALF + 0.15, FRONT - 0.01, OPEN_TOP + 0.06), 0.08, 0.12, timber_mat)
bar("Transom rail", (-OPEN_HALF - 0.15, FRONT - 0.02, CEIL - 0.25), (OPEN_HALF + 0.15, FRONT - 0.02, CEIL - 0.25), 0.05, 0.05, timber_mat)
for k in range(41):
    x = -OPEN_HALF + 0.03 + k * (2 * OPEN_HALF - 0.06) / 40
    block("Transom slat", (x, FRONT - 0.015, (OPEN_TOP + 0.12 + CEIL - 0.275) / 2), (0.016, 0.02, CEIL - 0.275 - OPEN_TOP - 0.12), timber_mat)
for sign in (-1, 1):
    lo, hi = sorted((sign * 2.27, sign * OPEN_HALF))
    shoji("Garden shoji", "y", FRONT + 0.07, lo, hi, SILL, OPEN_TOP, -1, garden_paper_mat, 2, 9, wood=timber_mat)

# --- Rear wall: four sliding doors painted with mountains in ink ---------------------------------
collection("Fabric | tea room sliding doors")
DOOR_Y, DOOR_TOP = REAR + 0.05, 1.94
sheet("Fusuma", (-1.80, DOOR_Y, 0.05), (3.60, 0, 0), (0, 0, DOOR_TOP - 0.05), fusuma_mat, 0.3)
bar("Door head", (-1.95, REAR + 0.04, DOOR_TOP + 0.05), (1.95, REAR + 0.04, DOOR_TOP + 0.05), 0.08, 0.10, timber_mat)
bar("Door sill", (-1.81, REAR + 0.04, 0.025), (1.81, REAR + 0.04, 0.025), 0.08, 0.05, timber_mat)
# The painting: three soft ridges in thinned ink, each only a shade deeper than the paper, and a
# small gold moon. The ridges are strips with a middle row so the baked light can grade them.
rod("Painted moon", (-1.05, DOOR_Y + 0.002, 1.66), (-1.05, DOOR_Y + 0.004, 1.66), 0.085, gold_mat, 24)
RIDGES = [(1.22, 0.30, 1.3, 0.4), (1.10, 0.20, 2.1, 2.2), (1.00, 0.13, 3.4, 4.0)]
for layer, (base, rise, pace, phase) in enumerate(RIDGES):
    steps = 72
    verts = []
    for i in range(steps + 1):
        x = -1.785 + 3.57 * i / steps
        crest = base + rise * (0.5 + 0.32 * math.sin(x * pace + phase) + 0.18 * math.sin(x * pace * 2.3 + phase * 1.7))
        verts += [(x, DOOR_Y + 0.005 + 0.003 * layer, z) for z in (0.07, (0.07 + crest) / 2, crest)]
    faces = [(3 * i + r, 3 * i + 3 + r, 3 * i + 4 + r, 3 * i + 1 + r) for i in range(steps) for r in (0, 1)]
    face(mesh("Ink ridge", verts, faces, ink_mats[layer]), lambda c: EYE)
for k in range(5):
    x = -1.80 + 0.90 * k
    block("Fusuma edge", (x, DOOR_Y + 0.024, (DOOR_TOP + 0.05) / 2), (0.028, 0.02, DOOR_TOP - 0.05), lacquer_mat)
for x in (-0.99, -0.81, 0.81, 0.99):
    rod("Fusuma pull", (x, DOOR_Y + 0.016, 0.86), (x, DOOR_Y + 0.022, 0.86), 0.032, lacquer_mat, 12)

# --- Port wall ----------------------------------------------------------------------------------
collection("West wall | tea room alcove")
# The lantern-lit shoji bay stands a little proud of the wall.
SHOJI_X = -4.24
A, B = BAYS[1] + 0.07, BAYS[2] - 0.07
shoji("Port shoji", "x", SHOJI_X, A, (A + B) / 2, 0.06, 1.96, 1, paper_mat, 3, 6)
shoji("Port shoji", "x", SHOJI_X, (A + B) / 2, B, 0.06, 1.96, 1, paper_mat, 3, 6)
bar("Shoji head", (-4.36, A, 1.99), (-4.36, B, 1.99), 0.28, 0.06, timber_mat)
bar("Shoji sill", (-4.36, A, 0.03), (-4.36, B, 0.03), 0.28, 0.06, timber_mat)
for y in (A + 0.012, B - 0.012):
    bar("Shoji jamb", (-4.37, y, 0.06), (-4.37, y, 1.96), 0.26, 0.024, timber_mat)
# The tokonoma: a raised floor between two wing walls under a low lintel.
T0, T1, TOKO_X = BAYS[2], BAYS[3], -3.78
for y in (T0, T1):
    bar("Alcove wing wall", ((-HALF + TOKO_X) / 2, y, 0), ((-HALF + TOKO_X) / 2, y, CEIL), TOKO_X + HALF, 0.05, plaster_mat)
bar("Alcove post", (TOKO_X, T0, 0), (TOKO_X, T0, CEIL), 0.12, 0.12, timber_mat)
for k in range(4):
    rod("Alcove log post", (TOKO_X, T1, CEIL * k / 4), (TOKO_X, T1, CEIL * (k + 1) / 4), 0.068, log_mat, 12)
block("Alcove floor", ((-HALF + TOKO_X) / 2, (T0 + T1) / 2, 0.055), (TOKO_X + HALF, T1 - T0, 0.11), timber_mat)
sheet("Alcove mat", (-HALF, T0 + 0.03, 0.112), (TOKO_X + HALF - 0.05, 0, 0), (0, T1 - T0 - 0.06, 0), tatami_mats[1], 0.3)
bar("Alcove sill", (TOKO_X - 0.02, T0, 0.06), (TOKO_X - 0.02, T1, 0.06), 0.05, 0.125, lacquer_mat)
bar("Alcove lintel", (TOKO_X, T0, 2.06), (TOKO_X, T1, 2.06), 0.06, 0.09, timber_mat)
sheet("Alcove head wall", (TOKO_X, T0, 2.10), (0, T1 - T0, 0), (0, 0, CEIL - 2.10), plaster_mat, 0.3)
sheet("Alcove back", (-HALF + 0.01, T0, 0.11), (0, T1 - T0, 0), (0, 0, 2.0), alcove_mat, 0.25)
# The hanging scroll: a brushed circle on paper in a cloth mount.
SCROLL_Y = 2.30
block("Scroll mount", (-HALF + 0.022, SCROLL_Y, 1.28), (0.008, 0.46, 1.46), mount_mat)
block("Scroll paper", (-HALF + 0.028, SCROLL_Y, 1.34), (0.006, 0.34, 0.88), scroll_mat)
enso = ring("Brushed circle", (-HALF + 0.034, SCROLL_Y, 1.42), 0.105, 0.014, ink_mat, (0, math.pi / 2, 0))
enso.scale = (1, 1, 0.15)
block("Scroll seal", (-HALF + 0.033, SCROLL_Y + 0.10, 1.02), (0.004, 0.035, 0.035), red_mat)
for z in (0.55, 2.01):
    rod("Scroll roller", (-HALF + 0.03, SCROLL_Y - 0.25, z), (-HALF + 0.03, SCROLL_Y + 0.25, z), 0.013, lacquer_mat, 8)
# Flowers in a low bronze basin: a tall plum branch, a lower one, pine at the foot.
VASE = (-4.12, 1.72)
lathe("Flower basin", (*VASE, 0.112), [(0.10, 0), (0.17, 0.05), (0.16, 0.05), (0.09, 0.012), (0, 0.012)], bronze_mat, 16)
STEMS = [((0.0, 0.0, 0.14), (0.02, 0.10, 0.55), (-0.04, 0.30, 0.98), (0.03, 0.36, 1.22)),
         ((0.0, 0.0, 0.14), (0.05, -0.10, 0.40), (0.10, -0.26, 0.62)),
         ((0.0, 0.02, 0.14), (0.08, 0.16, 0.34), (0.16, 0.30, 0.38))]
for stem in STEMS:
    for a, b in zip(stem, stem[1:]):
        rod("Flower branch", (VASE[0] + a[0], VASE[1] + a[1], a[2]), (VASE[0] + b[0], VASE[1] + b[1], b[2]), 0.008, branch_mat, 5)
for stem in STEMS[:2]:
    for a, b in zip(stem[1:], stem[2:]):
        for t in (0.15, 0.5, 0.85):
            p = Vector(a).lerp(Vector(b), t)
            bud("Plum blossom", (VASE[0] + p.x + rng.uniform(-0.02, 0.02), VASE[1] + p.y + rng.uniform(-0.02, 0.02), p.z + 0.02), 0.026, blossom_mat)
for k in range(9):
    leaf((VASE[0] + 0.03, VASE[1] + 0.03, 0.17), k * 0.7, math.radians(rng.uniform(10, 60)), rng.uniform(0.14, 0.24), 0.05, leaf_mat)
# Staggered shelves over a low cupboard in the bay beside the garden wall.
C0, C1 = T1 + 0.05, FRONT - 0.10
block("Cupboard", (-4.22, (C0 + C1) / 2, 0.21), (0.56, C1 - C0, 0.42), timber_mat)
block("Cupboard top", (-4.21, (C0 + C1) / 2, 0.43), (0.60, C1 - C0, 0.025), lacquer_mat)
for k in range(2):
    y = C0 + (C1 - C0) * (k + 0.5) / 2
    block("Cupboard door", (-3.936, y, 0.21), (0.008, (C1 - C0) / 2 - 0.05, 0.33), gold_mat)
    rod("Cupboard pull", (-3.932, y + (0.30 if k == 0 else -0.30), 0.21), (-3.926, y + (0.30 if k == 0 else -0.30), 0.21), 0.022, lacquer_mat, 10)
SPLIT = (C0 + C1) / 2
bar("Low shelf", (-4.32, C0, 1.10), (-4.32, SPLIT + 0.12, 1.10), 0.36, 0.028, timber_mat)
bar("High shelf", (-4.32, SPLIT - 0.12, 1.42), (-4.32, C1, 1.42), 0.36, 0.028, timber_mat)
block("Shelf strut", (-4.20, SPLIT, 1.26), (0.03, 0.03, 0.30), timber_mat)
block("Lacquer box", (-4.32, C0 + 0.30, 1.114 + 0.05), (0.20, 0.26, 0.10), red_mat, 0.008)
block("Lacquer box band", (-4.32, C0 + 0.30, 1.114 + 0.075), (0.204, 0.264, 0.012), gold_mat)
lathe("Incense burner", (-4.30, C0 + 0.66, 1.114), [(0.05, 0), (0.07, 0.04), (0.07, 0.08), (0.04, 0.10), (0.015, 0.13), (0, 0.13)], bronze_mat, 12)
lathe("Shelf vase", (-4.32, C1 - 0.34, 1.434), [(0.04, 0), (0.075, 0.08), (0.06, 0.20), (0.025, 0.27), (0.035, 0.30), (0, 0.30)], celadon_mat, 14)
rod("Vase twig", (-4.32, C1 - 0.34, 1.73), (-4.28, C1 - 0.44, 2.05), 0.006, branch_mat, 5)
for t in (0.4, 0.7, 1.0):
    bud("Plum blossom", (-4.32 + 0.04 * t, C1 - 0.34 - 0.10 * t, 1.74 + 0.31 * t), 0.022, blossom_mat)
# A bonsai on the cupboard under the moon window.
BONSAI = (-4.18, C1 - 0.42, 0.4425)
block("Bonsai tray", (BONSAI[0], BONSAI[1], BONSAI[2] + 0.03), (0.22, 0.32, 0.06), porcelain_mat, 0.006)
TRUNK = [(0, 0, 0.06), (0.03, 0.05, 0.20), (-0.02, 0.10, 0.32), (0.04, 0.04, 0.46)]
for a, b in zip(TRUNK, TRUNK[1:]):
    rod("Bonsai trunk", (BONSAI[0] + a[0], BONSAI[1] + a[1], BONSAI[2] + a[2]), (BONSAI[0] + b[0], BONSAI[1] + b[1], BONSAI[2] + b[2]), 0.018, branch_mat, 6)
for dx, dy, dz, r in ((0.04, 0.04, 0.50, 0.12), (-0.06, 0.16, 0.36, 0.09), (0.08, -0.08, 0.34, 0.08), (0.02, 0.10, 0.44, 0.08)):
    bud("Bonsai pad", (BONSAI[0] + dx, BONSAI[1] + dy, BONSAI[2] + dz), r, leaf_mat, 0.45)
# A robe airing on a rack in the rear bay.
RACK_X, R0, R1 = -4.24, -2.02, -0.88
for y in (R0, R1):
    block("Robe rack foot", (RACK_X, y, 0.025), (0.40, 0.05, 0.05), lacquer_mat)
    block("Robe rack post", (RACK_X, y, 0.86), (0.035, 0.035, 1.66), lacquer_mat)
block("Robe rack rail", (RACK_X, (R0 + R1) / 2, 1.68), (0.035, R1 - R0 + 0.22, 0.035), lacquer_mat)
block("Robe rack rail", (RACK_X, (R0 + R1) / 2, 0.45), (0.03, R1 - R0, 0.03), lacquer_mat)
sheet("Robe sleeves", (RACK_X + 0.03, R0 + 0.04, 1.08), (0, R1 - R0 - 0.08, 0), (0, 0, 0.60), persimmon_mat, 0.2)
sheet("Robe body", (RACK_X + 0.034, R0 + 0.30, 0.34), (0, R1 - R0 - 0.60, 0), (0, 0, 0.76), persimmon_mat, 0.2)
sheet("Robe collar", (RACK_X + 0.038, (R0 + R1) / 2 - 0.05, 0.34), (0, 0.10, 0), (0, 0, 1.34), indigo_mat, 0.2)
sheet("Robe sash", (RACK_X + 0.042, R0 + 0.30, 0.98), (0, R1 - R0 - 0.60, 0), (0, 0, 0.16), gold_mat, 0.2)

# --- Starboard: the step chest under the planter and the jug -----------------------------------
collection("East wall | herbalist step chest")
adopt_planter()
FACE = 3.75
STEPS = [(2.36, 4.50, BENCH), (1.91, 2.36, 1.55), (1.46, 1.91, 1.97)]
for y0, y1, top in STEPS:
    block("Chest body", ((FACE + 4.47) / 2, (y0 + y1) / 2, (top - 0.02 + 0.06) / 2), (4.47 - FACE, y1 - y0, top - 0.02 - 0.06), chest_mat)
    block("Chest top", (4.10, (y0 + y1) / 2, top - 0.011), (0.76, y1 - y0 + (0.02 if top > BENCH else 0.04), 0.022), chest_mat)
    block("Chest foot", ((FACE + 4.47) / 2 + 0.02, (y0 + y1) / 2, 0.03), (4.47 - FACE - 0.06, y1 - y0 - 0.04, 0.06), iron_mat)
# Drawer fronts: three ranks under the bench top, a single stack in each step.
for row, (z, high) in enumerate(((0.92, 0.30), (0.60, 0.32), (0.26, 0.34))):
    count = 4 if row == 0 else 3
    for k in range(count):
        wide = (4.50 - 2.36) / count
        drawer(FACE, 2.36 + wide * (k + 0.5), z, wide, high)
for y0, y1, top in STEPS[1:]:
    ranks = round((top - 0.10) / 0.36)
    for k in range(ranks):
        high = (top - 0.10) / ranks
        drawer(FACE, (y0 + y1) / 2, 0.08 + high * (k + 0.5), y1 - y0, high)
for y in (2.36, 4.50):
    for z in (0.10, BENCH - 0.06):
        block("Chest corner iron", (FACE - 0.004, y + (0.035 if y < 3 else -0.035), z), (0.006, 0.07, 0.07), iron_mat)
# A daruma ahead of the jug, a small pine on the top step, a sake set beyond the planter.
# The daruma: a squat red egg turned toward the sitter, a pale face with brows and eyes, gold on the belly.
# It stands on the bench top ahead of the jug, where the taller steps do not hide it from the seat.
DARUMA = Vector((3.93, 2.70, BENCH))
lathe("Daruma", DARUMA, [(0.075, 0), (0.118, 0.05), (0.125, 0.10), (0.108, 0.16), (0.075, 0.205), (0.035, 0.228), (0, 0.232)], red_mat, 14)
look = Vector((EYE[0] - DARUMA.x, EYE[1] - DARUMA.y, 0)).normalized()
side = Vector((-look.y, look.x, 0))
brow = DARUMA + look * 0.104 + Vector((0, 0, 0.150))
rod("Daruma face", brow - look * 0.03, brow + look * 0.004, 0.066, white_mat, 14)
for s in (-1, 1):
    rod("Daruma eye", brow + side * (s * 0.027) + Vector((0, 0, 0.008)) + look * 0.003, brow + side * (s * 0.027) + Vector((0, 0, 0.008)) + look * 0.008, 0.017, ink_mat, 10)
    beam("Daruma brow", brow + side * (s * 0.008) + Vector((0, 0, 0.034)) + look * 0.006, brow + side * (s * 0.056) + Vector((0, 0, 0.048)) + look * 0.006, 0.012, 0.012, ink_mat)
belly = DARUMA + look * 0.118 + Vector((0, 0, 0.060))
rod("Daruma gold", belly - look * 0.02, belly + look * 0.008, 0.034, gold_mat, 10)
PINE = (4.12, 1.68, 1.97)
block("Pine tray", (PINE[0], PINE[1], PINE[2] + 0.03), (0.20, 0.28, 0.06), celadon_mat, 0.006)
SHOOT = [(0, 0, 0.06), (-0.03, 0.04, 0.18), (0.02, -0.04, 0.30), (-0.05, -0.10, 0.40)]
for a, b in zip(SHOOT, SHOOT[1:]):
    rod("Pine trunk", (PINE[0] + a[0], PINE[1] + a[1], PINE[2] + a[2]), (PINE[0] + b[0], PINE[1] + b[1], PINE[2] + b[2]), 0.016, branch_mat, 6)
for dx, dy, dz, r in ((-0.05, -0.10, 0.44, 0.11), (0.05, 0.06, 0.30, 0.08), (-0.10, 0.06, 0.24, 0.07)):
    bud("Pine pad", (PINE[0] + dx, PINE[1] + dy, PINE[2] + dz), r, leaf_mat, 0.45)
block("Sake tray", (4.08, 4.24, BENCH + 0.008), (0.26, 0.34, 0.016), lacquer_mat)
lathe("Sake flask", (4.10, 4.30, BENCH + 0.016), [(0.035, 0), (0.05, 0.05), (0.04, 0.11), (0.016, 0.14), (0.022, 0.17), (0, 0.17)], porcelain_mat, 12)
for dy in (-0.10, 0.0):
    lathe("Sake cup", (4.04, 4.18 + dy, BENCH + 0.016), [(0.012, 0), (0.03, 0.03), (0.026, 0.03), (0, 0.008)], porcelain_mat, 10)

# --- Where the hearth stood: a porcelain brazier with an iron kettle ----------------------------
collection("Kettle")
HIBACHI = (3.96, 0.94)
lathe("Brazier", (*HIBACHI, 0), [(0.20, 0), (0.29, 0.10), (0.30, 0.30), (0.27, 0.34), (0.25, 0.34), (0.25, 0.29), (0, 0.29)], porcelain_mat, 24)
lathe("Brazier band", (*HIBACHI, 0.15), [(0.300, 0), (0.303, 0.03), (0.303, 0.06), (0.300, 0.09)], indigo_mat, 24)
lathe("Brazier ash", (*HIBACHI, 0.29), [(0.25, 0), (0.0, 0.012)], ash_mat, 16)
for k in range(5):
    turn = k * 1.26
    lit(bud("Charcoal ember", (HIBACHI[0] + 0.07 * math.cos(turn), HIBACHI[1] + 0.07 * math.sin(turn), 0.325), 0.034, ember_mat, 0.7))
for k in range(3):
    turn = k * math.tau / 3 + 0.5
    rod("Trivet leg", (HIBACHI[0] + 0.13 * math.cos(turn), HIBACHI[1] + 0.13 * math.sin(turn), 0.29), (HIBACHI[0] + 0.10 * math.cos(turn), HIBACHI[1] + 0.10 * math.sin(turn), 0.40), 0.008, iron_mat, 5)
lathe("Iron kettle", (*HIBACHI, 0.40), [(0.07, 0), (0.125, 0.05), (0.13, 0.10), (0.09, 0.15), (0.06, 0.16), (0.06, 0.17), (0.02, 0.18), (0.02, 0.20), (0, 0.20)], iron_mat, 16)
rod("Kettle spout", (HIBACHI[0] - 0.10, HIBACHI[1], 0.50), (HIBACHI[0] - 0.19, HIBACHI[1], 0.56), 0.016, iron_mat, 6)
handle = ring("Kettle handle", (HIBACHI[0], HIBACHI[1], 0.56), 0.10, 0.007, iron_mat, (0, math.pi / 2, math.pi / 2))

# --- Starboard, further back: a moonlit shoji bay and a gold folding screen ---------------------
collection("Fabric | tea room starboard")
STAR_X = 4.40
shoji("Starboard shoji", "x", STAR_X, A, (A + B) / 2, 0.06, 1.96, -1, paper_mat, 3, 6)
shoji("Starboard shoji", "x", STAR_X, (A + B) / 2, B, 0.06, 1.96, -1, paper_mat, 3, 6)
bar("Shoji head", (4.44, A, 1.99), (4.44, B, 1.99), 0.12, 0.06, timber_mat)
bar("Shoji sill", (4.44, A, 0.03), (4.44, B, 0.03), 0.12, 0.06, timber_mat)
FOLDS = [(4.40 if k % 2 == 0 else 4.12, -2.20 + k * 0.27) for k in range(7)]
SCREEN_TOP = 1.66
for (x0, y0), (x1, y1) in zip(FOLDS, FOLDS[1:]):
    # The leaf's corners stay clear of the edge strips, or the bake would find them buried.
    rows, cols = 5, (0.07, 0.5, 0.93)
    verts = [(x0 + (x1 - x0) * i, y0 + (y1 - y0) * i, 0.06 + (SCREEN_TOP - 0.09) * j / rows) for j in range(rows + 1) for i in cols]
    faces = [(3 * j + k, 3 * j + k + 1, 3 * j + k + 4, 3 * j + k + 3) for j in range(rows) for k in (0, 1)]
    face(mesh("Folding screen leaf", verts, faces, gold_mat), lambda c: (0, c.y, c.z))
    for z in (0.03, SCREEN_TOP):
        beam("Folding screen edge", (x0, y0, z), (x1, y1, z), 0.03, 0.03, lacquer_mat)
for x, y in FOLDS:
    block("Folding screen edge", (x, y, (SCREEN_TOP + 0.03) / 2), (0.024, 0.024, SCREEN_TOP - 0.03), lacquer_mat)
# A red sun and a pine bough painted across the middle leaves.
for (x0, y0), (x1, y1), z, r in ((FOLDS[2], FOLDS[3], 1.18, 0.10), (FOLDS[3], FOLDS[4], 1.06, 0.085)):
    mid, normal = Vector(((x0 + x1) / 2, (y0 + y1) / 2, z)), Vector((-(y1 - y0), x1 - x0, 0)).normalized()
    normal = normal if normal.x < 0 else -normal
    rod("Painted sun", mid + normal * 0.002, mid + normal * 0.005, r, red_mat, 16)
andon((3.52, -1.32))

# --- Around the seat: the tea table and a floor lantern -----------------------------------------
collection("Fabric | tea room table")
# The table stands clear of the player's crystal ball stand at (1.66, -1.15).
TABLE = (2.50, -1.62)
block("Tea table top", (*TABLE, 0.30), (0.96, 0.62, 0.035), chest_mat, 0.008)
for sx in (-1, 1):
    for sy in (-1, 1):
        block("Tea table leg", (TABLE[0] + sx * 0.42, TABLE[1] + sy * 0.25, 0.141), (0.05, 0.05, 0.283), chest_mat)
block("Tea table apron", (*TABLE, 0.255), (0.86, 0.52, 0.05), chest_mat)
TOP = 0.3175
block("Tea tray", (TABLE[0] - 0.08, TABLE[1], TOP + 0.007), (0.50, 0.36, 0.014), lacquer_mat)
block("Tea tray inlay", (TABLE[0] - 0.08, TABLE[1], TOP + 0.0145), (0.46, 0.32, 0.002), red_mat)
POT = (TABLE[0] - 0.20, TABLE[1] + 0.03, TOP + 0.016)
lathe("Teapot", POT, [(0.04, 0), (0.07, 0.03), (0.07, 0.07), (0.04, 0.095), (0.04, 0.10), (0.012, 0.105), (0.012, 0.125), (0, 0.125)], iron_mat, 14)
rod("Teapot handle", (POT[0], POT[1] - 0.06, POT[2] + 0.06), (POT[0], POT[1] - 0.17, POT[2] + 0.08), 0.012, iron_mat, 6)
rod("Teapot spout", (POT[0] + 0.06, POT[1], POT[2] + 0.06), (POT[0] + 0.115, POT[1], POT[2] + 0.085), 0.010, iron_mat, 6)
for dx, dy in ((0.0, -0.08), (0.08, 0.06), (-0.04, 0.12)):
    lathe("Tea cup", (TABLE[0] + dx, TABLE[1] + dy, TOP + 0.016), [(0.022, 0), (0.034, 0.05), (0.030, 0.05), (0.018, 0.008), (0, 0.008)], celadon_mat, 10)
lathe("Sweets plate", (TABLE[0] + 0.30, TABLE[1] - 0.10, TOP), [(0.05, 0), (0.09, 0.012), (0, 0.010)], lacquer_mat, 12)
for k, mat in enumerate((blossom_mat, sweet_mat, white_mat)):
    bud("Sweet", (TABLE[0] + 0.30 + 0.035 * math.cos(k * 2.1), TABLE[1] - 0.10 + 0.035 * math.sin(k * 2.1), TOP + 0.030), 0.022, mat, 0.8)
lathe("Tea caddy", (TABLE[0] + 0.30, TABLE[1] + 0.14, TOP), [(0.03, 0), (0.036, 0.02), (0.036, 0.06), (0.03, 0.075), (0, 0.075)], lacquer_mat, 12)
andon((-2.10, -1.70))
andon((-3.62, 4.34), energy=55)
andon((3.50, 4.46), energy=45)

# --- The sitter's daybed: a low timber platform, floor cushions, a slatted back -----------------
collection("South wall | tea room daybed")
# The frame stops at |x| = 1.30 so its starboard corner clears the crystal ball's stand.
for x in (-1.22, 0, 1.22):
    for y in (-2.20, -1.43):
        block("Daybed leg", (x, y, 0.095), (0.09, 0.09, 0.19), timber_mat)
block("Daybed frame", (0, -1.815, 0.24), (2.60, 0.89, 0.10), timber_mat, 0.01)
block("Daybed mat", (0, -1.79, 0.305), (2.50, 0.78, 0.03), tatami_mats[0])
for y in (-2.165, -1.415):
    block("Daybed mat border", (0, y, 0.307), (2.50, 0.05, 0.03), heri_mat)
for x in (-0.85, 0, 0.85):
    block("Floor cushion", (x, -1.74, 0.385), (0.83, 0.72, 0.13), indigo_mat, 0.05)
    back = block("Back cushion", (x, -2.09, 0.67), (0.80, 0.13, 0.40), persimmon_mat if x == 0 else indigo_mat, 0.05)
    back.rotation_euler = (math.radians(-10), 0, 0)
for x in (-1.26, -0.42, 0.42, 1.26):
    block("Daybed back post", (x, -2.22, 0.62), (0.07, 0.07, 0.66), timber_mat)
block("Daybed top rail", (0, -2.22, 0.97), (2.66, 0.06, 0.08), timber_mat, 0.01)
block("Daybed low rail", (0, -2.22, 0.40), (2.52, 0.04, 0.05), timber_mat)
for k in range(22):
    x = -1.22 + 2.44 * (k + 0.5) / 22
    block("Daybed slat", (x, -2.22, 0.68), (0.03, 0.02, 0.52), timber_mat)
for sign in (-1, 1):
    block("Daybed arm post", (sign * 1.26, -1.41, 0.46), (0.07, 0.07, 0.34), timber_mat)
    block("Daybed arm", (sign * 1.26, -1.81, 0.65), (0.08, 0.88, 0.05), timber_mat, 0.01)
    block("Daybed arm rail", (sign * 1.26, -1.80, 0.46), (0.03, 0.78, 0.04), timber_mat)

# --- Light for the bake: paper lanterns indoors, the moon through the garden wall ---------------
window_light("Moonlight", (0, FRONT - 0.2, 1.7), (5.0, 2.8), 150, MOON, (math.radians(-90), 0, 0))
for sign in (-1, 1):
    glow("Moon window light", (sign * 3.5, FRONT - 0.3, MOON_Z), 16, MOON, 0.3)
back_light("Lantern behind the shoji", (-4.46, (A + B) / 2, 0.75), (1.1, 1.5), 4.0, LAMP, 1)
back_light("Moon behind the shoji", (4.47, (A + B) / 2, 1.20), (1.3, 1.5), 2.2, MOON, -1)
glow("Alcove light", (-4.02, (T0 + T1) / 2, 1.90), 14, (1.0, 0.72, 0.42), 0.15)
glow("Ember glow", (HIBACHI[0] - 0.22, HIBACHI[1] - 0.22, 0.42), 5, (1.0, 0.38, 0.10), 0.08)

finish("tea_house")
