"""Starship skin of the attic: an observation lounge on the attic's floor plan.

A ribbed barrel hull instead of the timber roof, a bulkhead with one wide viewport and two
portholes where the arch and lancets were, deck plates, lockers, a hydroponics bench under the
planter and a lounge couch for the sitter. Run through bake_skin.py.
"""
import math
import sys
from pathlib import Path

import bpy
from mathutils import Vector

sys.path.append(str(Path(__file__).resolve().parents[1]))
from skin_kit import *  # noqa: F401,F403

SPRING, CROWN = 1.0, 3.6
begin()


def hoop(name, at, radius, thick, mat, tilt=(0, 0, 0), segments=24):
    """A light square-section ring: orbit lines and rims without the cost of a torus."""
    verts, faces = [], []
    for i in range(segments):
        a = i * math.tau / segments
        for r, z in ((radius - thick, -thick), (radius + thick, -thick), (radius + thick, thick), (radius - thick, thick)):
            verts.append((r * math.cos(a), r * math.sin(a), z))
    for i in range(segments):
        j = (i + 1) % segments
        for k in range(4):
            faces.append((i * 4 + k, i * 4 + (k + 1) % 4, j * 4 + (k + 1) % 4, j * 4 + k))
    obj = mesh(name, verts, faces, mat)
    obj.location, obj.rotation_euler = at, tilt
    return obj


def wire_globe(name, at, radius, core, line):
    """A hologram: a small bright core inside three crossed orbit lines."""
    oval(name + " core", at, (radius * 0.42,) * 3, core)
    for tilt in ((0, 0, 0), (math.radians(90), 0, 0), (math.radians(90), 0, math.radians(90)), (math.radians(62), math.radians(20), 0)):
        hoop(name + " line", at, radius, 0.009, line, tilt)

hull_mat = material("Hull plating", (0.56, 0.60, 0.66), 0.45, 0.6)
bulkhead_mat = material("Bulkhead", (0.48, 0.52, 0.58), 0.5, 0.6)
rib_mat = material("Hull rib", (0.30, 0.33, 0.38), 0.4, 0.7)
deck_mat = material("Deck plate", (0.34, 0.37, 0.42), 0.6, 0.5)
walk_mat = material("Deck walkway", (0.22, 0.24, 0.28), 0.7, 0.3)
frame_mat = material("Viewport frame", (0.10, 0.11, 0.13), 0.5, 0.6)
strip_mat = material("Light strip", (0.62, 0.90, 1.0), 0.3, glow=2.0)
amber_mat = material("Amber guide light", (1.0, 0.55, 0.16), 0.3, glow=2.0)
screen_mat = material("Display glow", (0.10, 0.55, 0.68), 0.2, glow=1.2)
grow_mat = material("Grow light", (1.0, 0.45, 0.85), 0.3, glow=2.0)
holo_mat = material("Holo planet", (0.20, 0.62, 0.78), 0.3, glow=1.0)
body_mat = material("Console body", (0.36, 0.39, 0.45), 0.5, 0.4)
top_mat = material("Console top", (0.78, 0.80, 0.84), 0.35)
chrome_mat = material("Chrome trim", (0.60, 0.66, 0.72), 0.2, 0.9)
crate_mat = material("Cargo crate", (0.62, 0.36, 0.10), 0.7)
trim_mat = material("Viewport trim", (0.26, 0.28, 0.33), 0.4, 0.7)
shell_mat = material("Couch shell", (0.78, 0.80, 0.84), 0.3)
cushion_mat = material("Couch cushion", (0.10, 0.26, 0.32), 0.9)


def section(steps=24):
    """Hull outline as (x, z, inward normal), from the starboard deck edge over to port."""
    points = [(HALF, 0.0, (-1, 0)), (HALF, SPRING * 0.5, (-1, 0))]
    for i in range(steps + 1):
        t = math.pi * i / steps
        x, z = HALF * math.cos(t), SPRING + CROWN * math.sin(t)
        nx, nz = -math.cos(t) / HALF, -math.sin(t) / CROWN
        size = math.hypot(nx, nz)
        points.append((x, z, (nx / size, nz / size)))
    return points + [(-HALF, SPRING * 0.5, (1, 0)), (-HALF, 0.0, (1, 0))]


# --- Hull, ribs and deck -------------------------------------------------------------------
collection("Fabric | starship hull")
outline = section()
stations = [REAR + i * (FRONT + 0.2 - REAR) / 18 for i in range(19)]
sweep("Hull plating", [(x, z) for x, z, _ in outline], stations, hull_mat)
RIBS = [-2.12, -0.95, 0.22, 1.39, 2.56, 3.73, 4.70]
smooth = section(40)
for y in RIBS:
    half = 0.13
    inner = inset(smooth, 0.20)
    outer = [(x, z) for x, z, _ in smooth]
    count = len(smooth)
    verts = [(x, y + s * half, z) for row in (outer, inner) for s in (-1, 1) for x, z in row]
    at = lambda row, side, i: (row * 2 + side) * count + i
    faces = []
    for i in range(count - 1):
        faces.append((at(1, 0, i), at(1, 0, i + 1), at(1, 1, i + 1), at(1, 1, i)))
        for side in (0, 1):
            faces.append((at(0, side, i), at(0, side, i + 1), at(1, side, i + 1), at(1, side, i)))
    rib = mesh("Hull rib", verts, faces, rib_mat)
    for poly in rib.data.polygons:
        toward = Vector((0, poly.center.y, 1.7)) - poly.center if abs(poly.normal.y) < 0.5 else Vector((0, poly.center.y - y, 0))
        if poly.normal.dot(toward) < 0:
            poly.flip()
    # A light line runs up each rib from the bench height and over the crown.
    lit = [p for p in smooth if p[1] > 1.35]
    sweep("Light strip", inset(lit, 0.206), [y - 0.035, y + 0.035], strip_mat)
for t in (math.radians(38), math.radians(142)):
    x, z = (HALF - 0.16) * math.cos(t), SPRING + (CROWN - 0.16) * math.sin(t)
    block("Hull stringer", (x, (REAR + FRONT) / 2, z), (0.12, FRONT - REAR, 0.12), rib_mat, 0.012)
for sign in (-1, 1):
    block("Skirting", (sign * (HALF - 0.05), (REAR + FRONT) / 2, 0.09), (0.10, FRONT - REAR, 0.18), rib_mat, 0.012)
    block("Skirting light", (sign * (HALF - 0.105), (REAR + FRONT) / 2, 0.15), (0.012, FRONT - REAR - 0.2, 0.035), amber_mat)

collection("Fabric | starship deck")
block("Subfloor", (0, (REAR + FRONT) / 2, -0.09), (9.0, FRONT - REAR + 0.3, 0.10), frame_mat)
PLATE = 0.9
for i in range(10):
    for j in range(8):
        x, y = -HALF + PLATE * (i + 0.5), REAR + PLATE * (j + 0.5)
        size_y = PLATE - 0.022 if j < 7 else PLATE - 0.022 + (FRONT - REAR - 8 * PLATE)
        block("Deck plate", (x, y + (size_y - PLATE + 0.022) / 2, -0.03), (PLATE - 0.022, size_y, 0.06), walk_mat if i in (4, 5) else deck_mat, 0.008)
for sign in (-1, 1):
    block("Walkway light", (sign * 0.9, (REAR + FRONT) / 2, 0.002), (0.045, FRONT - REAR - 0.5, 0.008), amber_mat)

# --- Bulkheads: the viewport and portholes sit where the arch and lancets were --------------
collection("Fabric | starship bulkheads")
VIEW = [(-2.55, 0.30), (2.55, 0.30), (2.55, 3.00), (1.40, 4.15), (-1.40, 4.15), (-2.55, 3.00)]
PORT, PORT_RADIUS = 1.75, 0.58
front = slab("Forward bulkhead", FRONT, FRONT + 0.16, bulkhead_mat, outline=[(x, z) for x, z, _ in section(48)])
cut(front, prism("Viewport cut", VIEW, FRONT - 0.5, FRONT + 0.7, bulkhead_mat))
for sign in (-1, 1):
    cut(front, cylinder_cutter((sign * 3.5, FRONT, PORT), PORT_RADIUS))
    tube("Porthole sleeve", (sign * 3.5, FRONT + 0.02, PORT), PORT_RADIUS, 0.36, frame_mat)
    ring("Porthole rim", (sign * 3.5, FRONT - 0.01, PORT), PORT_RADIUS + 0.03, 0.045, trim_mat)
for a, b in zip(VIEW, VIEW[1:] + VIEW[:1]):
    beam("Viewport frame", (a[0], FRONT + 0.02, a[1]), (b[0], FRONT + 0.02, b[1]), 0.16, 0.16, trim_mat, 0.02)
for x, z in VIEW:
    oval("Viewport bolt", (x, FRONT - 0.045, z), (0.06, 0.03, 0.06), trim_mat)
block("Viewport sill light", (0, FRONT - 0.068, 0.215), (4.6, 0.012, 0.03), strip_mat)
rear = slab("Aft bulkhead", REAR - 0.16, REAR, bulkhead_mat, outline=[(x, z) for x, z, _ in section(48)])
# A sealed hatch behind the sitter's left shoulder.
for x in (-3.45, -2.25):
    block("Hatch post", (x, REAR + 0.05, 1.12), (0.14, 0.10, 2.24), rib_mat, 0.015)
block("Hatch lintel", (-2.85, REAR + 0.05, 2.24), (1.34, 0.10, 0.14), rib_mat, 0.015)
for x in (-3.13, -2.57):
    block("Hatch leaf", (x, REAR + 0.025, 1.09), (0.54, 0.05, 2.14), body_mat, 0.012)
block("Hatch light", (-2.85, REAR + 0.105, 2.40), (0.5, 0.012, 0.05), amber_mat)

# --- Port side: lockers with a chart globe and two displays ---------------------------------
collection("West wall | starship lockers")
for k in range(5):
    y = 1.80 + k * 0.60
    block("Locker", (-4.12, y, 0.56), (0.72, 0.58, 1.08), body_mat, 0.015)
    block("Locker door", (-3.752, y, 0.58), (0.02, 0.52, 0.92), rib_mat, 0.01)
    block("Locker pull", (-3.735, y + 0.19, 0.62), (0.02, 0.03, 0.36), chrome_mat, 0.006)
block("Locker top", (-4.11, 3.0, 1.12), (0.78, 3.06, 0.045), top_mat, 0.012)
lathe("Globe stand", (-4.10, 3.0, 1.14), [(0.17, 0), (0.15, 0.03), (0.04, 0.05), (0.035, 0.20), (0.07, 0.22)], chrome_mat, 24)
wire_globe("Chart globe", (-4.10, 3.0, 1.58), 0.27, strip_mat, holo_mat)
for y in (2.0, 4.0):
    block("Display foot", (-4.10, y, 1.17), (0.20, 0.30, 0.05), body_mat, 0.01)
    panel = block("Display", (-4.10, y, 1.45), (0.03, 0.62, 0.42), frame_mat, 0.008)
    lit = block("Display picture", (-4.082, y, 1.45), (0.006, 0.56, 0.36), screen_mat)
    for part in (panel, lit):
        part.rotation_euler = (0, math.radians(-10), 0)

# --- Starboard: the hydroponics bench under the planter and the jug --------------------------
collection("East wall | herbalist hydroponics")
adopt_planter()
for k in range(5):
    y = 1.80 + k * 0.60
    block("Bench locker", (4.12, y, 0.535), (0.72, 0.58, 1.03), body_mat, 0.015)
    block("Bench drawer", (3.752, y, 0.80), (0.02, 0.52, 0.34), rib_mat, 0.01)
    block("Bench drawer", (3.752, y, 0.36), (0.02, 0.52, 0.46), rib_mat, 0.01)
    block("Bench pull", (3.735, y, 0.90), (0.02, 0.30, 0.03), chrome_mat, 0.006)
block("Bench top", (4.11, 3.0, BENCH - 0.022), (0.78, 3.06, 0.045), top_mat, 0.012)
# The grow lamp reaches out from the hull over the planter.
for y in (3.42, 3.86):
    beam("Lamp arm", (4.30, y, 2.36), (3.98, y, 2.36), 0.06, 0.06, rib_mat)
block("Grow lamp", (4.03, 3.64, 2.325), (0.20, 0.62, 0.05), body_mat, 0.012)
block("Grow lamp light", (4.03, 3.64, 2.297), (0.14, 0.54, 0.008), grow_mat)
for k in range(3):
    y = 1.86 + k * 0.30
    lathe("Sample canister", (4.14, y, BENCH), [(0.075, 0), (0.075, 0.02), (0.065, 0.03), (0.065, 0.27), (0.075, 0.28), (0.075, 0.31), (0.0, 0.31)], chrome_mat, 20)
    lathe("Sample light", (4.14, y, BENCH + 0.05), [(0.068, 0), (0.068, 0.20)], screen_mat, 20)

# --- Where the hearth stood: a chart table with a hologram ------------------------------------
collection("Kettle")
lathe("Chart table", (3.96, 0.94, 0), [(0.46, 0), (0.46, 0.05), (0.30, 0.10), (0.26, 0.70), (0.44, 0.78), (0.46, 0.84), (0.0, 0.84)], body_mat, 32)
ring("Chart table rim", (3.96, 0.94, 0.84), 0.44, 0.022, chrome_mat).rotation_euler = (0, 0, 0)
lathe("Projector lens", (3.96, 0.94, 0.84), [(0.20, 0), (0.20, 0.012), (0.0, 0.012)], strip_mat, 24)
wire_globe("Hologram", (3.96, 0.94, 1.34), 0.30, strip_mat, holo_mat)
hoop("Hologram ring", (3.96, 0.94, 1.34), 0.42, 0.012, amber_mat, (math.radians(74), math.radians(-14), 0))

collection("Fabric | starship cargo")
block("Cargo crate", (-3.85, -1.72, 0.36), (0.80, 0.80, 0.72), crate_mat, 0.03)
block("Cargo crate", (-3.92, -1.76, 1.00), (0.62, 0.62, 0.56), crate_mat, 0.03)
block("Cargo crate", (-2.95, -1.80, 0.29), (0.70, 0.58, 0.58), crate_mat, 0.03)
block("Crate band", (-2.95, -1.80, 0.29), (0.712, 0.09, 0.592), frame_mat)
for at in ((-3.85, -1.31, 0.50), (-2.95, -1.50, 0.40)):
    block("Crate label", at, (0.26, 0.012, 0.16), top_mat)
for at, size in [((-3.85, -1.72, 0.36), 0.80), ((-3.92, -1.76, 1.00), 0.62)]:
    block("Crate band", at, (size + 0.012, 0.09, (0.72 if size > 0.7 else 0.56) + 0.012), frame_mat)
for sign in (-1, 1):
    block("Helm console", (sign * 3.5, FRONT - 0.30, 0.42), (1.0, 0.56, 0.84), body_mat, 0.02)
    face = block("Helm display", (sign * 3.5, FRONT - 0.50, 0.90), (0.84, 0.34, 0.02), frame_mat, 0.008)
    lit = block("Helm picture", (sign * 3.5, FRONT - 0.505, 0.915), (0.76, 0.28, 0.006), screen_mat)
    for part in (face, lit):
        part.rotation_euler = (math.radians(-38), 0, 0)

# --- The sitter's couch: a low shell with loose cushions and a light under its edge ------------
collection("South wall | starship couch")
block("Couch shell", (0, -1.90, 0.19), (2.56, 0.90, 0.30), shell_mat, 0.05)
block("Couch plinth", (0, -1.86, 0.03), (2.60, 0.80, 0.06), frame_mat)
block("Couch underglow", (0, -1.40, 0.06), (2.50, 0.012, 0.025), strip_mat)
block("Couch back", (0, -2.20, 0.74), (2.80, 0.16, 0.86), shell_mat, 0.05)
for sign in (-1, 1):
    block("Couch arm", (sign * 1.30, -1.95, 0.48), (0.20, 0.80, 0.42), shell_mat, 0.05)
    block("Couch arm pad", (sign * 1.30, -1.94, 0.70), (0.16, 0.66, 0.04), cushion_mat, 0.015)
for x in (-0.82, 0, 0.82):
    block("Seat cushion", (x, -1.80, 0.41), (0.80, 0.78, 0.16), cushion_mat, 0.045)
    back = block("Back cushion", (x, -2.08, 0.82), (0.80, 0.16, 0.62), cushion_mat, 0.05)
    back.rotation_euler = (math.radians(-9), 0, 0)
block("Headrest", (0, -2.16, 1.21), (2.50, 0.14, 0.14), cushion_mat, 0.05)

# --- Light for the bake -----------------------------------------------------------------------
for y in RIBS[:-1]:
    for degrees in (22, 55, 90, 125, 158):
        t = math.radians(degrees)
        glow("Rib light", ((HALF - 0.5) * math.cos(t), y, SPRING + (CROWN - 0.5) * math.sin(t)), 11, (0.70, 0.90, 1.0))
window_light("Planet light", (0, FRONT - 0.25, 2.2), (4.6, 3.2), 420, (0.55, 0.70, 1.0))
for sign in (-1, 1):
    glow("Porthole light", (sign * 3.5, FRONT - 0.35, PORT), 26, (0.55, 0.70, 1.0), 0.3)
    for y in (-1.4, 0.4, 2.2, 4.0):
        glow("Walkway glow", (sign * 0.9, y, 0.14), 4, (1.0, 0.58, 0.22), 0.05)
        glow("Skirting glow", (sign * (HALF - 0.3), y, 0.2), 4, (1.0, 0.58, 0.22), 0.05)
glow("Grow lamp glow", (4.03, 3.64, 2.18), 16, (1.0, 0.50, 0.88), 0.2)
glow("Hologram glow", (3.96, 0.94, 1.32), 9, (0.35, 0.80, 1.0), 0.25)
glow("Globe glow", (-4.10, 3.0, 1.58), 7, (0.35, 0.80, 1.0), 0.2)
glow("Hatch glow", (-2.85, REAR + 0.3, 2.3), 6, (1.0, 0.58, 0.22), 0.1)

finish("starship")
