"""Snow cabin skin of the attic: a log chalet under a steep roof, in falling snow.

Round-log walls, an A-frame roof on rafters and collar ties, a gabled picture window where the arch
was, a fieldstone fireplace where the hearth stood, a log-frame sofa under plaid cushions and a
lit fir tree in the corner. Run through bake_skin.py.
"""
import math
import random
import sys
from pathlib import Path

import bpy

sys.path.append(str(Path(__file__).resolve().parents[1]))
from skin_kit import *  # noqa: F401,F403

EAVE, RIDGE = 2.2, 5.0
begin(world=(0.01, 0.014, 0.03))
rng = random.Random(4)

log_mat = material("Pine log", (0.62, 0.42, 0.22))
board_mat = material("Pine board", (0.66, 0.48, 0.28))
dark_mat = material("Smoked timber", (0.20, 0.12, 0.07))
stone_mat = material("Fieldstone", (0.50, 0.48, 0.45))
soot_mat = material("Soot", (0.03, 0.025, 0.02))
flame_mat = material("Hearth flame", (1.0, 0.42, 0.06), glow=4)
core_mat = material("Flame core", (1.0, 0.86, 0.40), glow=4)
plaid_mat = material("Plaid wool", (0.55, 0.12, 0.10))
rug_mat = material("Hearth rug", (0.50, 0.14, 0.12))
fur_mat = material("Sheepskin", (0.86, 0.82, 0.74))
iron_mat = material("Wrought iron", (0.06, 0.06, 0.065))
lamp_mat = material("Lantern glass", (1.0, 0.72, 0.36), glow=3)
fir_mat = material("Fir needle", (0.07, 0.22, 0.12))
fairy_mat = material("Fairy light", (1.0, 0.80, 0.45), glow=3)
snow_mat = material("Sill snow", (0.86, 0.90, 0.96))
frame_mat = material("Window frame", (0.30, 0.19, 0.10))


def roof(x):
    return RIDGE - (RIDGE - EAVE) * abs(x) / HALF


def log(name, a, b, radius, mat=log_mat, step=0.5, sides=8):
    """A round log between two points, ringed every half metre so the firelight can fall along it."""
    a, b = Vector(a), Vector(b)
    axis = (b - a).normalized()
    side = axis.cross(Vector((0, 0, 1)))
    side = Vector((1, 0, 0)) if side.length < 0.01 else side.normalized()
    up = side.cross(axis)
    rings = max(1, round((b - a).length / step))
    verts = [tuple(a + (b - a) * (r / rings) + (side * math.cos(i * math.tau / sides) + up * math.sin(i * math.tau / sides)) * radius)
             for r in range(rings + 1) for i in range(sides)]
    faces = [(r * sides + i, r * sides + (i + 1) % sides, (r + 1) * sides + (i + 1) % sides, (r + 1) * sides + i)
             for r in range(rings) for i in range(sides)]
    faces += [tuple(reversed(range(sides))), tuple(range(rings * sides, (rings + 1) * sides))]
    obj = mesh(name, verts, faces, mat)
    for poly in obj.data.polygons[:-2]:
        poly.use_smooth = True
    return obj


def log_wall(name, courses, radius, place):
    """Stacked half-round courses seen from inside; place(a, k, station) gives each vertex."""
    arc = [math.radians(d) for d in (-80, -40, 0, 40, 80)]
    stations = 19
    verts, faces = [], []
    for s in range(stations):
        for k in range(courses):
            for a in arc:
                verts.append(place(a, k, s / (stations - 1)))
    per = courses * len(arc)
    for s in range(stations - 1):
        for i in range(per - 1):
            faces.append((s * per + i, s * per + i + 1, (s + 1) * per + i + 1, (s + 1) * per + i))
    return face(mesh(name, verts, faces, log_mat), lambda c: (0, 1.2, 1.4))


# --- Log walls, roof and floor ---------------------------------------------------------------
collection("Fabric | cabin shell")
R = EAVE / 14
for sign in (-1, 1):
    log_wall("Side logs", 7, R, lambda a, k, t, sign=sign: (sign * (HALF + 0.04 - R * math.cos(a)), REAR + t * (FRONT - REAR + 0.2), R + 2 * R * k + R * math.sin(a)))
    log("Wall plate", (sign * (HALF - 0.10), REAR, EAVE + 0.06), (sign * (HALF - 0.10), FRONT + 0.1, EAVE + 0.06), 0.13)
    for y in (REAR + 0.12, FRONT - 0.10):
        log("Corner post", (sign * (HALF - 0.14), y, 0), (sign * (HALF - 0.14), y, EAVE + 0.1), 0.17)
    sheet("Roof boards", (sign * (HALF + 0.05), REAR - 0.1, EAVE - 0.03), (0, FRONT - REAR + 0.4, 0), (-sign * (HALF + 0.05), 0, RIDGE - EAVE + 0.03), board_mat, 0.45, toward=(0, 1.2, 1.5))
log_wall("Rear logs", 7, R, lambda a, k, t: (-HALF + t * 2 * HALF, REAR - 0.04 + R * math.cos(a), R + 2 * R * k + R * math.sin(a)))
slab("Rear gable", REAR - 0.16, REAR, board_mat, outline=[(-4.6, EAVE - 0.02), (4.6, EAVE - 0.02), (0, RIDGE + 0.06)], z=(1.9, 5.2))
log("Ridge log", (0, REAR, RIDGE - 0.14), (0, FRONT + 0.1, RIDGE - 0.14), 0.13)
for i in range(7):
    y = REAR + 0.25 + i * 1.14
    for sign in (-1, 1):
        beam("Rafter", (sign * (HALF - 0.08), y, EAVE + 0.02), (sign * 0.05, y, RIDGE - 0.16), 0.11, 0.15, log_mat, 0.012)
for y in (-0.60, 1.75, 4.10):
    log("Collar tie", (-1.95, y, 3.72), (1.95, y, 3.72), 0.10)
    log("King post", (0, y, 3.72), (0, y, RIDGE - 0.2), 0.08)
sheet("Floor boards", (-HALF, REAR, 0), (2 * HALF, 0, 0), (0, FRONT - REAR + 0.2, 0), board_mat, 0.45, toward=(0, 1, 2))
sheet("Hearth rug", (-1.7, -0.9, 0.012), (3.4, 0, 0), (0, 2.6, 0), rug_mat, 0.42, toward=(0, 1, 2))
for sign in (-1, 1):
    block("Rug fringe", (sign * 1.74, 0.4, 0.008), (0.07, 2.6, 0.01), fur_mat)

# --- Front gable: a picture window under the roof line, two small casements beside it -----------
collection("Fabric | cabin gable")
VIEW = [(-2.5, 0.35), (2.5, 0.35), (2.5, 3.05), (0, 4.38), (-2.5, 3.05)]
front = slab("Front gable", FRONT, FRONT + 0.16, board_mat, outline=[(-4.6, -0.1), (4.6, -0.1), (4.6, EAVE), (0, RIDGE + 0.05), (-4.6, EAVE)], z=(-0.3, 5.2))
cut(front, prism("Picture window cut", VIEW, FRONT - 0.5, FRONT + 0.7, board_mat))
for a, b in zip(VIEW, VIEW[1:] + VIEW[:1]):
    log("Window log", (a[0], FRONT - 0.04, a[1]), (b[0], FRONT - 0.04, b[1]), 0.10)
for x in (-1.25, 1.25):
    block("Mullion", (x, FRONT + 0.06, (0.35 + 3.05 + (2.5 - abs(x)) * 0.532) / 2), (0.06, 0.06, 3.05 + (2.5 - abs(x)) * 0.532 - 0.35), frame_mat)
block("Transom", (0, FRONT + 0.06, 3.05), (5.0, 0.06, 0.06), frame_mat)
block("Sill", (0, FRONT - 0.10, 0.31), (5.3, 0.30, 0.08), log_mat, 0.02)
block("Sill snow", (0, FRONT + 0.10, 0.39), (4.9, 0.10, 0.07), snow_mat, 0.03)
for sign in (-1, 1):
    pane = [(sign * 3.5 - 0.5, 1.0), (sign * 3.5 + 0.5, 1.0), (sign * 3.5 + 0.5, 2.0), (sign * 3.5 - 0.5, 2.0)]
    cut(front, prism("Casement cut", pane, FRONT - 0.5, FRONT + 0.7, board_mat))
    sleeve("Casement reveal", pane, FRONT + 0.02, FRONT + 0.38, frame_mat)
    block("Casement bar", (sign * 3.5, FRONT + 0.20, 1.5), (0.04, 0.04, 1.0), frame_mat)
    block("Casement bar", (sign * 3.5, FRONT + 0.20, 1.5), (1.0, 0.04, 0.04), frame_mat)
    for a, b in zip(pane, pane[1:] + pane[:1]):
        beam("Casement frame", (a[0], FRONT - 0.03, a[1]), (b[0], FRONT - 0.03, b[1]), 0.10, 0.10, log_mat, 0.015)
    block("Casement snow", (sign * 3.5, FRONT + 0.22, 1.04), (0.96, 0.24, 0.06), snow_mat, 0.025)

# --- The fireplace, where the attic's hearth stood ----------------------------------------------
collection("Kettle")
HEARTH_Y = 0.94
for course in range(7):
    z = 0.17 + course * 0.34
    edge = -0.92 + (0.12 if course % 2 else 0)
    while edge < 0.92:
        width = min(rng.uniform(0.34, 0.62), 0.92 - edge)
        if width < 0.2:
            width = 0.92 - edge
        centre = edge + width / 2
        in_firebox = course < 3 and abs(centre) < 0.46
        if not in_firebox:
            depth = rng.uniform(0.66, 0.74)
            block("Fireplace stone", (HALF - depth / 2, HEARTH_Y + centre, z), (depth, width - 0.02, 0.32), stone_mat, 0.03)
        edge += width
for course in range(3):
    block("Chimney stone", (HALF - 0.27, HEARTH_Y - 0.26, 2.72 + course * 0.34), (0.54, 0.50, 0.32), stone_mat, 0.03)
    block("Chimney stone", (HALF - 0.27, HEARTH_Y + 0.26, 2.72 + course * 0.34), (0.54, 0.50, 0.32), stone_mat, 0.03)
block("Firebox", (HALF - 0.10, HEARTH_Y, 0.55), (0.20, 1.0, 1.1), soot_mat)
block("Hearthstone", (HALF - 0.62, HEARTH_Y, 0.04), (1.24, 2.0, 0.08), stone_mat, 0.03)
log("Mantel", (HALF - 0.78, HEARTH_Y - 1.0, 1.26), (HALF - 0.78, HEARTH_Y + 1.0, 1.26), 0.10)
for dy, turn in ((-0.18, 0.2), (0.16, -0.25), (0.0, 0.05)):
    log("Fire log", (HALF - 0.62, HEARTH_Y + dy - 0.26, 0.17 + abs(turn) * 0.3), (HALF - 0.36 + turn * 0.2, HEARTH_Y + dy + 0.26, 0.17), 0.065, dark_mat, 0.3)
for dy, tall, lean in ((-0.20, 0.40, 0.03), (-0.07, 0.56, -0.03), (0.06, 0.66, 0.0), (0.19, 0.44, 0.02), (-0.13, 0.30, 0.09), (0.12, 0.32, 0.08), (0.0, 0.26, 0.12)):
    lathe("Flame", (HALF - 0.50 + lean, HEARTH_Y + dy, 0.22), [(0.0, 0), (0.075, 0.05), (0.085, tall * 0.25), (0.045, tall * 0.62), (0.0, tall)], flame_mat, 8)
    lathe("Flame core", (HALF - 0.52 + lean, HEARTH_Y + dy, 0.23), [(0.0, 0), (0.04, 0.04), (0.045, tall * 0.2), (0.0, tall * 0.55)], core_mat, 8)
for dy in (-0.62, 0.66):
    lathe("Mantel lantern", (HALF - 0.78, HEARTH_Y + dy, 1.36), [(0.05, 0), (0.05, 0.02), (0.035, 0.03), (0.035, 0.16), (0.05, 0.17), (0.0, 0.20)], lamp_mat, 10)

# --- Starboard: a plank sideboard under the planter and the jug ---------------------------------
collection("East wall | herbalist sideboard")
adopt_planter()
block("Sideboard top", (4.06, 3.42, BENCH - 0.03), (0.80, 1.86, 0.06), board_mat, 0.015)
for y in (2.56, 4.28):
    log("Sideboard leg", (3.74, y, 0), (3.74, y, BENCH - 0.06), 0.07)
    log("Sideboard leg", (4.36, y, 0), (4.36, y, BENCH - 0.06), 0.07)
block("Sideboard shelf", (4.06, 3.42, 0.42), (0.72, 1.70, 0.05), board_mat, 0.012)
for y in (2.9, 3.35, 3.8):
    lathe("Preserve jar", (4.10, y, 0.445), [(0.09, 0), (0.09, 0.20), (0.06, 0.24), (0.06, 0.27), (0.0, 0.27)], lamp_mat if y == 3.35 else stone_mat, 12)

# --- Port: firewood, skis and a lit fir tree in the corner --------------------------------------
collection("West wall | cabin stores")
for row in range(5):
    for col in range(9 - row % 2):
        y = 0.55 + col * 0.21 + (0.105 if row % 2 else 0)
        log("Firewood", (-4.30, y, 0.11 + row * 0.185), (-3.72 + rng.uniform(-0.04, 0.04), y, 0.11 + row * 0.185), 0.095, log_mat, 0.6, 7)
for y in (0.42, 2.48):
    block("Wood rack post", (-3.95, y, 0.55), (0.06, 0.06, 1.1), iron_mat)
for k, lean in enumerate((0.0, 0.07)):
    ski = block("Ski", (-4.26 + lean, 2.86 + k * 0.16, 0.98), (0.02, 0.09, 1.95), plaid_mat, 0.008)
    ski.rotation_euler = (0, math.radians(-7), 0)
TREE = (-3.55, 3.95)
log("Fir trunk", (TREE[0], TREE[1], 0), (TREE[0], TREE[1], 0.5), 0.07, dark_mat)
lathe("Fir tub", (TREE[0], TREE[1], 0), [(0.20, 0), (0.24, 0.26), (0.0, 0.26)], iron_mat, 12)
for tier in range(5):
    wide, base = 0.78 - tier * 0.14, 0.34 + tier * 0.40
    lathe("Fir bough", (TREE[0], TREE[1], base), [(0.0, 0), (wide, 0.04), (wide * 0.35, 0.34), (0.0, 0.62)], fir_mat, 14)
    for k in range(7 - tier):
        a = k * math.tau / (7 - tier) + tier
        oval("Fairy light", (TREE[0] + wide * 0.80 * math.cos(a), TREE[1] + wide * 0.80 * math.sin(a), base + 0.09), (0.04, 0.04, 0.04), fairy_mat)
oval("Tree star", (TREE[0], TREE[1], 2.60), (0.07, 0.03, 0.07), fairy_mat)
for z, y in ((1.75, 1.2), (1.75, 2.0)):
    block("Peg rail", (-4.30, 1.6, 1.80), (0.05, 1.4, 0.08), dark_mat)
    lathe("Hung lantern", (-4.18, y, 1.46), [(0.0, 0.28), (0.06, 0.24), (0.07, 0.04), (0.05, 0.0), (0.0, 0.0)], lamp_mat, 10)

# --- The sitter's sofa: peeled logs, plaid cushions and a sheepskin -----------------------------
collection("South wall | cabin sofa")
for sign in (-1, 1):
    log("Sofa leg", (sign * 1.30, -1.52, 0), (sign * 1.30, -1.52, 0.66), 0.075)
    log("Sofa leg", (sign * 1.30, -2.20, 0), (sign * 1.30, -2.20, 1.18), 0.075)
    log("Sofa arm", (sign * 1.30, -2.24, 0.66), (sign * 1.30, -1.46, 0.66), 0.07)
for z in (0.20, 1.14):
    log("Sofa rail", (-1.36, -2.20, z), (1.36, -2.20, z), 0.065)
log("Sofa rail", (-1.36, -1.52, 0.20), (1.36, -1.52, 0.20), 0.065)
block("Sofa deck", (0, -1.86, 0.26), (2.50, 0.72, 0.06), board_mat)
for x in (-0.82, 0, 0.82):
    block("Seat cushion", (x, -1.84, 0.38), (0.80, 0.70, 0.18), plaid_mat, 0.05)
    back = block("Back cushion", (x, -2.10, 0.80), (0.80, 0.18, 0.60), plaid_mat, 0.06)
    back.rotation_euler = (math.radians(-8), 0, 0)
block("Sheepskin fall", (0.82, -1.84, 0.49), (0.66, 0.64, 0.05), fur_mat, 0.02)

# --- Light for the bake: the fire, lanterns, the tree, and snow light through the glass ----------
glow("Firelight", (HALF - 0.75, HEARTH_Y, 0.55), 150, (1.0, 0.50, 0.18), 0.25)
glow("Fire on the ceiling", (HALF - 1.3, HEARTH_Y, 1.6), 40, (1.0, 0.55, 0.22), 0.4)
for dy in (-0.62, 0.66):
    glow("Mantel lantern light", (HALF - 0.95, HEARTH_Y + dy, 1.46), 9, (1.0, 0.70, 0.36))
for y in (1.2, 2.0):
    glow("Hung lantern light", (-4.0, y, 1.6), 14, (1.0, 0.70, 0.36))
glow("Tree light", (TREE[0] + 0.5, TREE[1] - 0.5, 1.2), 22, (1.0, 0.78, 0.42), 0.5)
glow("Jar light", (3.85, 3.35, 0.6), 5, (1.0, 0.70, 0.36))
window_light("Snow light", (0, FRONT - 0.2, 2.0), (4.6, 3.0), 300, (0.50, 0.66, 1.0))
for sign in (-1, 1):
    glow("Casement light", (sign * 3.5, FRONT - 0.3, 1.5), 14, (0.50, 0.66, 1.0), 0.3)
glow("Reading light", (0.0, -1.2, 2.6), 26, (1.0, 0.66, 0.36), 0.5)
for y in (0.4, 2.8):
    glow("Rafter light", (0.0, y, 4.0), 30, (1.0, 0.70, 0.42), 0.6)

finish("snow_cabin")
