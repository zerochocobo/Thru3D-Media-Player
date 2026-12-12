"""Tea in the rain. The seat is one step down from the tokonoma and faces a deep engawa.
The garden extends around the open return to starboard (concepts/tea_house.gd).
"""

import math
import random
import sys
from pathlib import Path

import bpy
from mathutils import Vector

sys.path.append(str(Path(__file__).resolve().parents[1]))
from skin_kit import *  # noqa: F401,F403

CEIL = 5.21
REAR, FRONT = -3.48, 5.18
BAYS = [REAR, -0.95, 1.02, 3.78, FRONT]
ROWS, MAT_END = 9, 4.52
ROW = (MAT_END - REAR) / ROWS
LAMP, RAIN = (1.0, 0.57, 0.25), (0.64, 0.79, 0.88)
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


def bar(name, a, b, across, deep, mat, piece=1.64):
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
    points = [
        (0, 0, 0),
        (length * 0.45, width / 2, length * 0.05),
        (length, 0, -length * 0.10),
        (length * 0.45, -width / 2, length * 0.05),
        (length * 0.5, 0, 0),
    ]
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


# Floor mats, every other row shifted by half a mat.
collection("Fabric | tea room floor")
for j in range(ROWS):
    y0 = REAR + j * ROW
    edges = [-HALF, -3.6, -1.8, 0.0, 1.8, 3.6, HALF] if j % 2 else [-HALF, -2.7, -0.9, 0.9, 2.7, HALF]
    for x0, x1 in zip(edges, edges[1:]):
        sheet("Tatami", (x0, y0, 0), (x1 - x0, 0, 0), (0, ROW, 0), rng.choice(tatami_mats), 0.29)
        if x1 < HALF:
            flat(sheet("Tatami joint", (x1 - 0.004, y0, 0.002), (0.008, 0, 0), (0, ROW, 0), heri_mat, 0.3))
for j in range(ROWS + 1):
    flat(sheet("Tatami border", (-HALF, REAR + j * ROW - 0.03, 0.004), (2 * HALF, 0, 0), (0, 0.06, 0), heri_mat, 0.3))
# A strip of polished boards runs along the open wall.
sheet("Inner veranda", (-HALF, MAT_END + 0.03, 0), (2 * HALF, 0, 0), (0, FRONT - MAT_END - 0.03, 0), veranda_mat, 0.25)
for y in (MAT_END + 0.18, MAT_END + 0.32):
    flat(sheet("Board joint", (-HALF, y, 0.002), (2 * HALF, 0, 0), (0, 0.006, 0), timber_mat, 0.45))


# The low edge of the deep veranda falls beyond the film plane.
collection("Fabric | garden corner")
sheet("Rear plaster", (-HALF, REAR, 0), (9, 0, 0), (0, 0, CEIL), plaster_mat, 0.47)
sheet("West plaster", (-HALF, REAR, 0), (0, FRONT - REAR, 0), (0, 0, CEIL), plaster_mat, 0.48)
sheet("East plaster", (HALF, REAR, 0), (0, 2.55, 0), (0, 0, CEIL), plaster_mat, 0.49)
sheet("East head", (HALF, -0.95, 3.13), (0, 6.15, 0), (0, 0, CEIL - 3.13), plaster_mat, 0.52)
sheet("Ceiling", (-HALF, REAR, CEIL), (9, 0, 0), (0, FRONT - REAR, 0), cedar_mat, 0.56)
for x in (-4.38, -2.63, -0.88, 0.88, 2.63, 4.38):
    block("Cedar rib", (x, 0.85, 5.15), (0.084, 8.66, 0.138), ceiling_beam_mat)
for y in (-3.4, -1.5, 0.84, 3.2, 5.10):
    block("Cedar tie", (0, y, 5.05), (9.0, 0.17, 0.20), ceiling_beam_mat)
for x in (-4.43, 4.44):
    for y in (REAR + 0.07, -0.95, 1.02, FRONT):
        block("Post", (x, y, CEIL / 2), (0.14, 0.14, CEIL), timber_mat)
    block("Head", (x, 0.85, 3.13), (0.19, 8.66, 0.20), timber_mat)
    block("Set threshold", (x, 0.85, 0.028), (0.15, 8.66, 0.056), timber_mat)
for x in (-1.87, 1.87):
    block("Door jamb", (x, REAR + 0.055, 2.6), (0.14, 0.13, 5.2), timber_mat)
for z in (2.07, 3.12):
    block("Rear rail", (0, REAR + 0.06, z), (9, 0.108, 0.122), timber_mat)
sheet("Garden apron", (-HALF, FRONT, 3.62), (9, 0, 0), (0, 0, 1.6), plaster_mat, 0.5)
for z, w, h in ((0.038, 0.18, 0.076), (3.10, 0.20, 0.19), (3.64, 0.18, 0.118)):
    block("Lintel", (0, FRONT, z), (9, w, h), timber_mat)
for i in range(48):
    block("Ranma", (-4.394 + i * 0.187, FRONT, 3.38), (0.029, 0.079, 0.399), lattice_mat)
# Two tracks. The left-hand leaves stack to different depths, the right is drawn almost clear.
for y, lo, hi in ((5.15, -4.37, -3.01), (5.065, -3.99, -2.63), (5.16, 3.32, 4.38)):
    shoji("Garden shoji", "y", y, lo, hi, 0.073, 3.02, -1, garden_paper_mat, 4, 9, 0.39)
    block("Cypress foot", ((lo + hi) / 2, y - 0.015, 0.20), (hi - lo, 0.048, 0.238), veranda_mat)
shoji("East shoji", "x", 4.49, -0.885, 0.34, 0.045, 3.04, -1, garden_paper_mat, 4, 8, 0.4)
block("Return jamb", (4.45, 4.8, 1.57), (0.135, 0.15, 3.1), timber_mat)
# A darker veranda beyond the threshold, the boards running out to the garden.
sheet("Engawa", (-4.56, FRONT, -0.04), (10.46, 0, 0), (0, 1.34, 0), veranda_mat, 0.28)
sheet("Return", (HALF, -0.96, -0.04), (1.4, 0, 0), (0, 6.14, 0), veranda_mat, 0.32)
for i in range(36):
    x = -4.54 + i * 0.297
    flat(block("Joint", (x, 5.85, -0.037), (0.008, 1.34, 0.005), timber_mat))
for i in range(21):
    flat(block("Joint", (5.2, -0.90 + i * 0.298, -0.037), (1.4, 0.008, 0.005), timber_mat))
for x in (-4.45, 5.54):
    block("Outer post", (x, 6.08, 1.51), (0.145, 0.14, 3.10), timber_mat)
sheet("Soffit", (-4.62, 5.18, 3.58), (10.8, 0, 0), (0, 1.79, -0.52), veranda_mat, 0.35)
sheet("Soffit return", (4.5, -0.99, 3.58), (1.68, 0, -0.52), (0, 6.19, 0), veranda_mat, 0.4)
for i in range(21):
    x = -4.49 + i * 0.52
    beam("Rafter", (x, 5.18, 3.53), (x, 6.97, 2.99), 0.081, 0.10, timber_mat)
block("Shadow edge", (0.79, 6.95, 3.01), (10.79, 0.10, 0.17), timber_mat)
block("Shadow return", (6.15, 2.1, 3.06), (0.10, 6.21, 0.17), timber_mat)
# The floor is inset relative to the surrounding raised tea ledge.
block("Ledge", (-4.17, -1.22, 0.076), (0.66, 4.43, 0.146), timber_mat)
sheet("Mat", (-4.47, -3.40, 0.15), (0.59, 0, 0), (0, 4.37, 0), tatami_mats[0], 0.27)
block("Shinobi", (-3.873, -1.22, 0.158), (0.039, 4.43, 0.017), lacquer_mat)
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
    steps = 34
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
shoji("Port shoji", "x", SHOJI_X, A, (A + B) / 2, 0.06, 2.61, 1, paper_mat, 3, 6)
shoji("Port shoji", "x", SHOJI_X, (A + B) / 2, B, 0.06, 2.61, 1, paper_mat, 3, 6)
bar("Shoji head", (-4.36, A, 2.64), (-4.36, B, 2.64), 0.28, 0.06, timber_mat)
bar("Shoji sill", (-4.36, A, 0.03), (-4.36, B, 0.03), 0.28, 0.06, timber_mat)
for y in (A + 0.012, B - 0.012):
    bar("Shoji jamb", (-4.37, y, 0.06), (-4.37, y, 2.61), 0.26, 0.024, timber_mat)
# The tokonoma: a raised floor between two wing walls under a low lintel.
T0, T1, TOKO_X = BAYS[2], BAYS[3], -3.91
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
SCROLL_Y = 2.17
block("Scroll mount", (-HALF + 0.022, SCROLL_Y, 1.28), (0.008, 0.46, 1.46), mount_mat)
block("Scroll paper", (-HALF + 0.028, SCROLL_Y, 1.34), (0.006, 0.34, 0.88), scroll_mat)
# Dry-brush enso, tapering out at the end of the stroke.
arc = []
for i in range(36):
    angle = i * 0.179 + 0.34
    r = 0.116 + 0.005 * math.sin(5 * angle)
    for edge in (-1, 1):
        stroke = r + edge * (0.020 - 0.00042 * i)
        arc.append((-HALF + 0.034, SCROLL_Y + stroke * math.cos(angle), 1.42 + stroke * math.sin(angle)))
face(mesh("Ink", arc, [(i, i + 1, i + 3, i + 2) for i in range(0, 70, 2)], ink_mat), lambda c: EYE)
block("Scroll seal", (-HALF + 0.033, SCROLL_Y + 0.10, 1.02), (0.004, 0.035, 0.035), red_mat)
for z in (0.55, 2.01):
    rod("Scroll roller", (-HALF + 0.03, SCROLL_Y - 0.25, z), (-HALF + 0.03, SCROLL_Y + 0.25, z), 0.013, lacquer_mat, 8)
# Flowers in a low bronze basin: a tall plum branch, a lower one, pine at the foot.
VASE = (-4.14, 2.94)
lathe("Flower basin", (*VASE, 0.112), [(0.10, 0), (0.17, 0.05), (0.16, 0.05), (0.09, 0.012), (0, 0.012)], bronze_mat, 16)
STEMS = [
    ((0.0, 0.0, 0.14), (0.02, 0.10, 0.55), (-0.04, 0.30, 0.98), (0.03, 0.36, 1.57)),
    ((0.0, 0.0, 0.14), (0.05, -0.10, 0.40), (0.10, -0.26, 0.62)),
    ((0.0, 0.02, 0.14), (0.08, 0.16, 0.34), (0.16, 0.30, 0.38)),
]
for stem in STEMS:
    for a, b in zip(stem, stem[1:]):
        rod("Flower branch", (VASE[0] + a[0], VASE[1] + a[1], a[2]), (VASE[0] + b[0], VASE[1] + b[1], b[2]), 0.008, branch_mat, 5)
for stem in STEMS[:2]:
    for a, b in zip(stem[1:], stem[2:]):
        for t in (0.15, 0.5, 0.85):
            p = Vector(a).lerp(Vector(b), t)
            bud("Plum blossom", (VASE[0] + p.x + rng.uniform(-0.02, 0.02), VASE[1] + p.y + rng.uniform(-0.02, 0.02), p.z + 0.02), 0.043, blossom_mat)
for k in range(9):
    leaf((VASE[0] + 0.03, VASE[1] + 0.03, 0.17), k * 0.7, math.radians(rng.uniform(10, 60)), rng.uniform(0.14, 0.24), 0.05, leaf_mat)

# The far end of the niche is extended by a single ikebana pedestal.
block("Base", (-4.21, 4.388, 0.21), (0.53, 1.08, 0.42), chest_mat, 0.013)
block("Cap", (-4.21, 4.388, 0.444), (0.588, 1.13, 0.048), lacquer_mat, 0.012)
lathe(
    "Tall vase",
    (-4.16, 4.45, 0.468),
    [(0.089, 0), (0.146, 0.062), (0.173, 0.214), (0.156, 0.28), (0.08, 0.38), (0.056, 0.48), (0.078, 0.50), (0.061, 0.51), (0.045, 0.483)],
    celadon_mat,
    15,
)
for k in range(4):
    leaf((-4.16, 4.45, 0.95), k * 1.9, 0.62 + 0.24 * k, 0.38, 0.072, leaf_mat)
stalk = [(-4.16, 4.45, 0.86), (-4.11, 4.23, 1.27), (-4.13, 4.29, 1.72), (-4.06, 4.54, 1.92)]
for a, b in zip(stalk, stalk[1:]):
    rod("Branch", a, b, 0.012, branch_mat, 6)
    for t in (0.6, 0.87):
        bud("Petal", Vector(a).lerp(Vector(b), t), 0.045, blossom_mat)

collection("East wall | herbalist chest")
adopt_planter()
FACE = 3.856
block("Chest", (4.135, 3.55, 0.56), (0.558, 1.74, 1.01), chest_mat)
block("Top", (4.121, 3.55, BENCH - 0.034), (0.618, 1.8, 0.068), drawer_mat, 0.01)
block("Foot", (4.135, 3.55, 0.028), (0.50, 1.71, 0.056), timber_mat)
for row in range(3):
    count = 2 if row < 2 else 4
    for j in range(count):
        drawer(FACE, 2.68 + 1.74 * (j + 0.5) / count, 0.218 + 0.336 * row, 1.74 / count, 0.336)
# A porcelain brazier and iron kettle on the open side of the tea room.
collection("Kettle")
HIBACHI = (4.15, 1.72)
lathe("Brazier", (*HIBACHI, 0), [(0.20, 0), (0.29, 0.10), (0.30, 0.30), (0.27, 0.34), (0.25, 0.34), (0.25, 0.29), (0, 0.29)], porcelain_mat, 24)
lathe("Brazier band", (*HIBACHI, 0.15), [(0.300, 0), (0.303, 0.03), (0.303, 0.06), (0.300, 0.09)], indigo_mat, 24)
lathe("Brazier ash", (*HIBACHI, 0.29), [(0.25, 0), (0.0, 0.012)], ash_mat, 16)
for k in range(5):
    turn = k * 1.26
    lit(bud("Charcoal ember", (HIBACHI[0] + 0.07 * math.cos(turn), HIBACHI[1] + 0.07 * math.sin(turn), 0.325), 0.034, ember_mat, 0.7))
for k in range(3):
    turn = k * math.tau / 3 + 0.5
    rod(
        "Trivet leg",
        (HIBACHI[0] + 0.13 * math.cos(turn), HIBACHI[1] + 0.13 * math.sin(turn), 0.29),
        (HIBACHI[0] + 0.10 * math.cos(turn), HIBACHI[1] + 0.10 * math.sin(turn), 0.40),
        0.008,
        iron_mat,
        5,
    )
lathe(
    "Iron kettle",
    (*HIBACHI, 0.40),
    [(0.07, 0), (0.125, 0.05), (0.13, 0.10), (0.09, 0.15), (0.06, 0.16), (0.06, 0.17), (0.02, 0.18), (0.02, 0.20), (0, 0.20)],
    iron_mat,
    16,
)
rod("Kettle spout", (HIBACHI[0] - 0.10, HIBACHI[1], 0.50), (HIBACHI[0] - 0.19, HIBACHI[1], 0.56), 0.016, iron_mat, 6)


def bail(j):
    a = j * math.pi / 10
    return (HIBACHI[0], HIBACHI[1] + 0.109 * math.cos(a), 0.53 + 0.14 * math.sin(a))


for i in range(10):
    rod("Bail", bail(i), bail(i + 1), 0.008, iron_mat, 6)


collection("Fabric | tea room table")
shoji("Rear screen", "x", 4.44, -3.33, -1.025, 0.06, 2.62, -1, paper_mat, 6, 7, 0.28)
andon((3.99, -1.56), energy=34)
andon((-4.154, -1.61), energy=27)
# The table stands clear of the player's crystal ball stand at (1.66, -1.15).
TABLE = (-2.14, -1.63)
block("Tea table top", (*TABLE, 0.30), (0.96, 0.60, 0.035), chest_mat, 0.008)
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


window_light("Garden", (0, 4.89, 1.68), (6.75, 2.8), 236, RAIN)
back_light("Engawa", (4.27, 2.58, 1.6), (4.42, 2.90), 172, RAIN, -1)
back_light("Lamplit paper", (-4.4, 0.02, 1.28), (1.78, 2.2), 23, LAMP, 1)
back_light("Dusk", (4.47, -2.14, 1.35), (1.98, 2.25), 26, RAIN, -1)
glow("Alcove", (-4.07, 2.72, 1.89), 20, (1, 0.78, 0.50), 0.43)
glow("Vase", (-3.94, 4.18, 2.09), 16, (1, 0.75, 0.56), 0.42)
glow("Roji", (-2.3, -1.25, 2.25), 34, LAMP, 0.64)
glow("Embers", (4.06, 1.59, 0.39), 3.5, (1, 0.38, 0.10), 0.093)
finish("tea_house")
