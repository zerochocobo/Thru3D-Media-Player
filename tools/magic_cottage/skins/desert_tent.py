"""Desert tent skin of the attic: a nomad's great tent in the dunes at night.

A striped canopy hangs from a ridge pole and two rows of carved side poles and sags between them;
patterned cloth panels hang for walls; carpets overlap on the sand; the front wall is the tent
mouth with its flaps tied back. Brass lanterns light it. Run through bake_skin.py.
"""
import math
import sys
from pathlib import Path

import bpy
from mathutils import Vector

sys.path.append(str(Path(__file__).resolve().parents[1]))
from skin_kit import *  # noqa: F401,F403

RIDGE, POLE_X, POLE_Z, WALL_TOP = 4.65, 3.6, 3.55, 2.45
SAG_X, SAG_Y = 0.22, 0.26
# Side poles stand at these stations; the cloth sags in the bays between them.
BAYS = [-2.22, -0.05, 2.12, 4.72]
MOUTH = [(-2.5, 0.12), (2.5, 0.12), (2.5, 3.05), (0.0, 4.42), (-2.5, 3.05)]
begin((0.003, 0.005, 0.014))

canopy_mat = material("Canopy stripes", (0.62, 0.20, 0.14))
wall_mat = material("Tent wall", (0.60, 0.16, 0.12))
skirt_mat = material("Canopy skirt", (0.12, 0.15, 0.36))
flap_mat = material("Door flap", (0.70, 0.30, 0.16))
valance_mat = material("Valance", (0.80, 0.54, 0.14))
valance_band_mat = material("Valance band", (0.16, 0.20, 0.46))
tassel_mat = material("Tassel", (0.62, 0.10, 0.10))
sand_mat = material("Sand", (0.78, 0.66, 0.46))
rug_red_mat = material("Rug field madder", (0.60, 0.14, 0.12))
plain_blue_mat = material("Rug plain indigo", (0.20, 0.24, 0.50))
plain_wine_mat = material("Rug plain wine", (0.50, 0.12, 0.12))
plain_gold_mat = material("Rug plain saffron", (0.80, 0.54, 0.20))
kilim_mat = material("Kilim", (0.62, 0.22, 0.16))
border_blue_mat = material("Rug border indigo", (0.13, 0.16, 0.38))
border_red_mat = material("Rug border madder", (0.46, 0.08, 0.08))
border_gold_mat = material("Rug border saffron", (0.78, 0.52, 0.14))
fringe_mat = material("Rug fringe", (0.82, 0.76, 0.62))
wood_mat = material("Carved pole", (0.30, 0.17, 0.09))
dark_wood_mat = material("Chest wood", (0.24, 0.13, 0.07))
paint_red_mat = material("Pole paint madder", (0.62, 0.10, 0.08))
paint_gold_mat = material("Pole paint gold", (0.84, 0.60, 0.16))
rope_mat = material("Hemp rope", (0.66, 0.56, 0.38))
brass_mat = material("Brass", (0.80, 0.58, 0.22), 0.3, 0.9)
bronze_mat = material("Brazier bronze", (0.40, 0.24, 0.10), 0.4, 0.9)
lamp_mat = material("Lantern glow", (1.0, 0.62, 0.22), 0.3, glow=2.0)
ruby_mat = material("Lantern ruby pane", (0.9, 0.14, 0.10), 0.3, glow=2.0)
coal_mat = material("Coal", (0.60, 0.10, 0.03), 0.6, glow=1.5)
flame_mat = material("Flame", (1.0, 0.55, 0.12), 0.3, glow=3.0)
divan_mat = material("Divan cover", (0.60, 0.16, 0.14))
bolster_red_mat = material("Bolster madder", (0.56, 0.08, 0.08))
bolster_blue_mat = material("Bolster indigo", (0.12, 0.16, 0.42))
bolster_gold_mat = material("Bolster saffron", (0.84, 0.56, 0.12))
bolster_teal_mat = material("Bolster teal", (0.08, 0.36, 0.38))
back_gold_mat = material("Back cushion saffron", (0.80, 0.54, 0.20))
back_blue_mat = material("Back cushion indigo", (0.24, 0.28, 0.52))
striped_mat = material("Striped bolster", (0.62, 0.22, 0.16))
leather_mat = material("Leather", (0.34, 0.18, 0.09))
tapestry_mat = material("Tapestry", (0.60, 0.16, 0.14))
clay_mat = material("Water jar", (0.62, 0.36, 0.22))
glass_mat = material("Hookah glass", (0.10, 0.20, 0.50), 0.2)
china_mat = material("Coffee cup", (0.88, 0.86, 0.80))


def bay(y):
    """0 at a pole station, 1 midway between two."""
    for a, b in zip(BAYS, BAYS[1:]):
        if a <= y <= b:
            t = (y - a) / (b - a)
            return 4 * t * (1 - t)
    return 0.0


def eave_z(y):
    return POLE_Z - SAG_Y * bay(y)


def roof_z(x, y):
    """Canopy height: hung from the ridge, lifted by the side poles, sagging between both."""
    s = abs(x) / POLE_X
    if s <= 1:
        return RIDGE - (RIDGE - POLE_Z) * s - SAG_X * 4 * s * (1 - s) - SAG_Y * s * bay(y)
    s = (abs(x) - POLE_X) / (HALF + 0.06 - POLE_X)
    low = WALL_TOP - 0.10
    return eave_z(y) + (low - eave_z(y)) * s - 0.07 * 4 * s * (1 - s)


def surface(name, point, nu, nv, mat, toward):
    """A gridded one-sided surface through point(u, v), u and v from 0 to 1."""
    verts = [point(i / nu, j / nv) for j in range(nv + 1) for i in range(nu + 1)]
    faces = [(j * (nu + 1) + i, j * (nu + 1) + i + 1, (j + 1) * (nu + 1) + i + 1, (j + 1) * (nu + 1) + i)
             for j in range(nv) for i in range(nu)]
    return face(mesh(name, verts, faces, mat), toward)


def cord(name, points, width, mat):
    """A rope, chain or hose as a run of square rods."""
    for a, b in zip(points, points[1:]):
        beam(name, a, b, width, width, mat)


def spindle(name, at, profile, mat, segments, along):
    """A lathe laid along +X or +Y instead of standing up."""
    obj = lathe(name, at, profile, mat, segments)
    obj.rotation_euler = (0, math.pi / 2, 0) if along == "x" else (-math.pi / 2, 0, 0)
    return obj


def band(name, at, radius, thick, height, mat, segments=12):
    return lathe(name, at, [(radius, 0), (radius + thick, 0), (radius + thick, height), (radius, height)], mat, segments)


def pole(at, height, radius=0.07):
    """A turned and painted tent pole."""
    r = radius
    lathe("Carved pole", (at[0], at[1], 0), [(r * 1.5, 0), (r * 1.5, 0.05), (r, 0.10), (r, 0.92), (r * 1.3, 0.96), (r * 1.3, 1.02), (r * 1.05, 1.05),
                                             (r * 1.05, 1.22), (r * 1.3, 1.25), (r * 1.3, 1.31), (r, 1.35), (r * 0.92, height - 0.42),
                                             (r * 1.3, height - 0.38), (r * 1.3, height - 0.30), (r * 0.9, height - 0.26), (r * 0.9, height)], wood_mat, 10)
    band("Pole paint", (at[0], at[1], 1.06), r * 1.07, 0.006, 0.15, paint_red_mat, 10)
    band("Pole paint", (at[0], at[1], 1.115), r * 1.07, 0.010, 0.04, paint_gold_mat, 10)
    band("Pole paint", (at[0], at[1], height - 0.37), r * 1.31, 0.006, 0.06, paint_gold_mat, 10)
    band("Pole lashing", (at[0], at[1], height - 0.20), r * 0.9, 0.014, 0.10, rope_mat, 10)


def lantern(hook, scale=1.0, ruby=False):
    """A pierced brass lantern hanging below the hook point: a glowing core inside a cage of ribs."""
    x, y, z = hook
    r, h = 0.115 * scale, 0.36 * scale
    base = z - 0.11 * scale - h
    lathe("Lantern glow", (x, y, base), [(r * 0.50, 0), (r * 0.93, h * 0.28), (r * 0.93, h * 0.62), (r * 0.46, h)], ruby_mat if ruby else lamp_mat, 8)
    lathe("Lantern foot", (x, y, base - 0.045 * scale), [(r * 0.25, 0), (r * 0.72, 0.012 * scale), (r * 0.58, 0.045 * scale)], brass_mat, 8)
    lathe("Lantern crown", (x, y, base + h), [(r * 0.56, 0), (r * 0.78, 0.02 * scale), (r * 0.30, 0.08 * scale), (r * 0.10, 0.11 * scale)], brass_mat, 8)
    band("Lantern girdle", (x, y, base + h * 0.42), r * 0.94, 0.012 * scale, 0.03 * scale, brass_mat, 8)
    for k in range(8):
        a = (k + 0.5) * math.tau / 8
        c, s = math.cos(a), math.sin(a)
        knee = (x + c * r * 1.0, y + s * r * 1.0, base + h * 0.45)
        beam("Lantern rib", (x + c * r * 0.55, y + s * r * 0.55, base), knee, 0.014 * scale, 0.014 * scale, brass_mat)
        beam("Lantern rib", knee, (x + c * r * 0.5, y + s * r * 0.5, base + h), 0.014 * scale, 0.014 * scale, brass_mat)
    return base


def pillow(at, size, mat, turn=0.0, lean=0.0):
    """A stuffed cushion lying flat: a rounded square (width, length, thickness) that thins to its
    seams. lean stands it up about X, turn spins it about Z."""
    w, l, t = size
    rings, around = 6, 12
    squared = lambda v: math.copysign(abs(v) ** 0.55, v)
    verts = [(0, 0, -t / 2)]
    for j in range(1, rings):
        lat = -math.pi / 2 + math.pi * j / rings
        r = math.cos(lat) ** 0.6
        for i in range(around):
            lon = math.tau * i / around
            verts.append((squared(math.cos(lon)) * r * w / 2, squared(math.sin(lon)) * r * l / 2, math.sin(lat) * t / 2))
    verts.append((0, 0, t / 2))
    faces = [(0, 1 + (i + 1) % around, 1 + i) for i in range(around)]
    for j in range(rings - 2):
        for i in range(around):
            a, b = 1 + j * around + i, 1 + j * around + (i + 1) % around
            faces += [(a, b, b + around), (a, b + around, a + around)]
    last = len(verts) - 1
    base = 1 + (rings - 2) * around
    faces += [(last, base + i, base + (i + 1) % around) for i in range(around)]
    obj = mesh("Cushion", verts, faces, mat)
    obj.location, obj.rotation_euler = at, (lean, 0, turn)
    return obj


def bolster(at, length, radius, mat, along):
    """A long round pillow with gold end buttons."""
    r = radius
    spindle("Bolster", at, [(0.0, 0), (r * 0.7, 0.01), (r, 0.07), (r, length - 0.07), (r * 0.7, length - 0.01), (0.0, length)], mat, 12, along)
    for end in (-0.012, length + 0.002):
        centre = (at[0] + end, at[1], at[2]) if along == "x" else (at[0], at[1] + end, at[2])
        spindle("Bolster button", centre, [(0.0, 0), (r * 0.3, 0), (r * 0.3, 0.01), (0.0, 0.01)], paint_gold_mat, 8, along)


def rug(centre, size, turn, lift, field_mat, border_mat, edge=0.13):
    """A carpet lying on the sand: patterned field, plain border, fringes at both ends."""
    cx, cy = centre
    w, l = size
    c, s = math.cos(turn), math.sin(turn)
    place = lambda x, y, z: (cx + x * c - y * s, cy + x * s + y * c, z)
    up = lambda _: (cx, cy, 20)
    surface("Rug field", lambda u, v: place((u - 0.5) * (w - 2 * edge), (v - 0.5) * (l - 2 * edge), lift), max(2, round(w / 0.45)), max(2, round(l / 0.45)), field_mat, up)
    for sx in (-1, 1):
        surface("Rug border", lambda u, v: place(sx * (w / 2 - edge * u), (v - 0.5) * l, lift), 1, max(2, round(l / 0.45)), border_mat, up)
        surface("Rug border", lambda u, v: place((u - 0.5) * (w - 2 * edge), sx * (l / 2 - edge * v), lift), max(2, round(w / 0.45)), 1, border_mat, up)
        # Fringe: separate tufts of warp ends.
        tufts = max(4, round(w / 0.09))
        verts, faces = [], []
        for k in range(tufts):
            x0 = -w / 2 + (k + 0.15) * w / tufts
            x1 = -w / 2 + (k + 0.85) * w / tufts
            base = len(verts)
            verts += [place(x0, sx * l / 2, lift), place(x1, sx * l / 2, lift), place((x0 + x1) / 2 + 0.01, sx * (l / 2 + 0.09), lift * 0.4)]
            faces.append((base, base + 1, base + 2))
        face(mesh("Rug fringe", verts, faces, fringe_mat), up)


def chest(at, size, lid=0.06, straps=3):
    """A banded travelling chest with a brass hasp, long side along Y."""
    x, y, z = at
    w, l, h = size
    block("Chest", (x, y, z + h / 2), (w, l, h), dark_wood_mat, 0.012)
    block("Chest lid", (x, y, z + h + lid / 2), (w + 0.03, l + 0.03, lid), dark_wood_mat, 0.015)
    for k in range(straps):
        ys = y + (k - (straps - 1) / 2) * l / straps
        block("Chest strap", (x, ys, z + (h + lid) / 2 + 0.003), (w + 0.045, 0.05, h + lid + 0.012), brass_mat)
    return z + h + lid


# --- Canopy, walls and poles ------------------------------------------------------------------
collection("Fabric | tent canopy")
stations = [-2.46]
for a, b in zip(BAYS, BAYS[1:]):
    stations += [a + (b - a) * k / 8 for k in range(8)]
stations += [BAYS[-1], 5.0]
ROWS = len(stations) - 1
across = [-POLE_X + 2 * POLE_X * i / 30 for i in range(31)]
verts = [(x, y, roof_z(x, y)) for y in stations for x in across]
faces = [(r * 31 + i, r * 31 + i + 1, (r + 1) * 31 + i + 1, (r + 1) * 31 + i) for r in range(ROWS) for i in range(30)]
face_axis(mesh("Canopy", verts, faces, canopy_mat), 1.5)
for sign in (-1, 1):
    # The skirt falls from the pole line to the head of the wall panels.
    skirt = [sign * (POLE_X + (HALF + 0.06 - POLE_X) * i / 4) for i in range(5)]
    verts = [(x, y, roof_z(x, y)) for y in stations for x in skirt]
    faces = [(r * 5 + i, r * 5 + i + 1, (r + 1) * 5 + i + 1, (r + 1) * 5 + i) for r in range(ROWS) for i in range(4)]
    face_axis(mesh("Canopy skirt", verts, faces, skirt_mat), 1.5)
    # Wall panels hang in soft folds.
    fold = lambda y: sign * (HALF - 0.033 * (1 + math.cos(y * math.tau / 0.62)))
    surface("Wall panel", lambda u, v: (fold(-2.45 + u * 7.45), -2.45 + u * 7.45, v * (WALL_TOP + 0.05)), 48, 7, wall_mat, lambda c: (0, c.y, 1.2))
    # A valance of pennants with tassels hangs along the pole line.
    x = sign * (POLE_X - 0.015)
    verts, faces, heads = [], [], []
    y = -2.30
    while y < 4.75:
        y1 = min(y + 0.36, 4.78)
        base = len(verts)
        verts += [(x, y, eave_z(y) + 0.02), (x, y1, eave_z(y1) + 0.02), (x, y1, eave_z(y1) - 0.12), (x, y, eave_z(y) - 0.12)]
        heads.append((base, base + 1, base + 2, base + 3))
        mid = (y + y1) / 2
        tip = eave_z(mid) - 0.44
        base = len(verts)
        verts += [(x, y + 0.01, eave_z(y) - 0.12), (x, y1 - 0.01, eave_z(y1) - 0.12), (x, mid, tip)]
        faces.append((base, base + 1, base + 2))
        lathe("Tassel", (x, mid, tip - 0.13), [(0.008, 0), (0.030, 0.02), (0.022, 0.09), (0.032, 0.105), (0.010, 0.14)], tassel_mat, 6)
        y = y1
    face_axis(mesh("Valance pennants", verts, faces, valance_mat))
    band_mesh = mesh("Valance band", verts, heads, valance_band_mat)
    face_axis(band_mesh)
    cord("Eave rope", [(sign * POLE_X, y, eave_z(y) - 0.02) for y in stations[1:-1]], 0.032, rope_mat)
    for k, y in enumerate(BAYS):
        pole((sign * POLE_X, y), POLE_Z + 0.02)
        # Guy ropes run from each pole head down to pegs at the foot of the wall.
        for reach in (-0.85, 0.85):
            if BAYS[0] < y + reach < BAYS[-1]:
                cord("Guy rope", [(sign * POLE_X, y, POLE_Z - 0.16), (sign * 4.36, y + reach, 0.10)], 0.022, rope_mat)
                beam("Tent peg", (sign * 4.40, y + reach * 1.03, 0.0), (sign * 4.33, y + reach * 0.97, 0.20), 0.045, 0.045, wood_mat)

# The ridge pole runs the length of the tent on a king pole behind the divan.
spindle("Ridge pole", (0, -2.44, RIDGE - 0.075), [(0.06, 0), (0.06, 7.42)], wood_mat, 10, "y")
for y in BAYS[1:3]:
    spindle("Ridge binding", (0, y - 0.07, RIDGE - 0.075), [(0.066, 0), (0.072, 0.02), (0.072, 0.12), (0.066, 0.14)], rope_mat, 10, "y")
pole((0, -2.245), RIDGE - 0.12, 0.075)

collection("Fabric | tent ends")
gable = [(x, roof_z(x, BAYS[0]) + 0.06) for x in [-4.62 + 9.24 * i / 44 for i in range(45)]]
outline = [(-4.62, -0.3)] + gable + [(4.62, -0.3)]
front = slab("Mouth wall", FRONT, FRONT + 0.16, wall_mat, outline=outline)
cut(front, prism("Mouth cut", MOUTH, FRONT - 0.5, FRONT + 0.7, wall_mat))
slab("Rear wall", REAR - 0.14, REAR, wall_mat, outline=outline)
# Rope hem around the mouth, door poles, and the flaps tied back to them.
for a, b in zip(MOUTH[1:], MOUTH[2:]):
    cord("Mouth hem", [(a[0], FRONT - 0.01, a[1]), (b[0], FRONT - 0.01, b[1])], 0.056, rope_mat)
    cord("Mouth hem", [(-a[0], FRONT - 0.01, a[1]), (-b[0], FRONT - 0.01, b[1])], 0.056, rope_mat)
INNER = [(0.02, 4.40), (0.40, 4.02), (0.85, 3.70), (1.35, 3.44), (1.85, 3.24), (2.16, 3.07), (2.28, 2.70), (2.33, 2.20), (2.37, 1.78)]
OUTER = [(0.02, 4.52), (0.50, 4.26), (1.00, 3.99), (1.50, 3.72), (2.05, 3.42), (2.62, 3.12), (2.64, 2.70), (2.64, 2.20), (2.62, 1.78)]
for sign in (-1, 1):
    verts, faces = [], []
    for k, (a, b) in enumerate(zip(INNER, OUTER)):
        deep = 0.05 if k % 2 else 0.0
        verts += [(sign * a[0], FRONT - 0.13 - deep, a[1]),
                  (sign * (a[0] * 0.6 + b[0] * 0.4), FRONT - 0.07 - deep * 1.4, a[1] * 0.6 + b[1] * 0.4),
                  (sign * (a[0] * 0.25 + b[0] * 0.75), FRONT - 0.09 + deep * 0.5, a[1] * 0.25 + b[1] * 0.75),
                  (sign * b[0], FRONT - 0.03, b[1])]
    for k in range(len(INNER) - 1):
        for i in range(3):
            faces.append((k * 4 + i, k * 4 + i + 1, (k + 1) * 4 + i + 1, (k + 1) * 4 + i))
    face(mesh("Door flap", verts, faces, flap_mat), lambda c: (0, 0, 1.5))
    # Below the tie the gathered cloth hangs in a bundle against the door pole.
    lathe("Door flap bundle", (sign * 2.50, FRONT - 0.13, 0.22), [(0.03, 0), (0.15, 0.07), (0.18, 0.45), (0.14, 1.10), (0.085, 1.50), (0.075, 1.60), (0.13, 1.72), (0.04, 1.80)], flap_mat, 10)
    band("Flap tie", (sign * 2.50, FRONT - 0.13, 1.76), 0.078, 0.02, 0.07, paint_gold_mat, 10)
    lathe("Tassel", (sign * 2.36, FRONT - 0.22, 1.42), [(0.01, 0), (0.045, 0.03), (0.03, 0.20), (0.045, 0.23), (0.012, 0.30)], tassel_mat, 6)
    cord("Flap cord", [(sign * 2.44, FRONT - 0.20, 1.80), (sign * 2.36, FRONT - 0.22, 1.70)], 0.020, paint_gold_mat)
    pole((sign * 2.70, FRONT - 0.07), 3.30, 0.055)
    oval("Sand drift", (sign * 2.3, FRONT - 0.02, -0.03), (1.3, 0.5, 0.10), sand_mat)
block("Mouth sill", (0, FRONT + 0.09, 0.05), (5.3, 0.22, 0.15), sand_mat)
# A hanging behind the divan, seen when the sitter turns round.
sheet("Tapestry", (-1.665, REAR + 0.02, 0.89), (3.33, 0, 0), (0, 0, 2.22), tapestry_mat, 0.4)
for z in (0.85, 3.15):
    block("Tapestry rail", (0, REAR + 0.03, z), (3.50, 0.05, 0.06), wood_mat)
for k in range(17):
    lathe("Tassel", (-1.6 + k * 0.2, REAR + 0.035, 0.64), [(0.008, 0), (0.028, 0.02), (0.02, 0.13), (0.03, 0.15), (0.01, 0.18)], paint_gold_mat, 6)

# --- Sand and carpets -------------------------------------------------------------------------
collection("Fabric | tent floor")
sheet("Sand", (-4.62, REAR - 0.14, 0), (9.24, 0, 0), (0, FRONT + 0.2 - REAR + 0.14, 0), sand_mat, 0.42, (0, 1.5, 20))
rug((0.0, 1.45), (4.44, 5.0), 0.0, 0.008, rug_red_mat, border_blue_mat, 0.16)
rug((-3.42, 1.9), (1.75, 3.6), math.radians(-4), 0.015, plain_blue_mat, border_gold_mat)
rug((3.05, 2.2), (1.55, 2.9), math.radians(5), 0.015, plain_wine_mat, border_gold_mat)
rug((0.1, -1.62), (4.3, 1.75), math.radians(1.5), 0.021, kilim_mat, border_blue_mat, 0.07)
rug((-1.35, 4.34), (1.25, 0.78), math.radians(82), 0.015, plain_gold_mat, border_red_mat, 0.05)
rug((3.3, -1.2), (1.5, 1.9), math.radians(-8), 0.012, plain_blue_mat, border_red_mat)

# --- Port side: the caravan's baggage ------------------------------------------------------------
collection("West wall | caravan baggage")
top = chest((-4.02, 3.42, 0.03), (0.66, 1.15, 0.50))
chest((-4.05, 3.50, top), (0.48, 0.70, 0.30), 0.05, 2)
for at, size, turn, lean in [((-3.98, 2.50, 0.20), (0.62, 0.52, 0.40), 0.12, 0.0), ((-4.08, 2.46, 0.56), (0.50, 0.46, 0.34), -0.2, 0.08),
                             ((-3.95, 1.90, 0.17), (0.56, 0.48, 0.34), -0.1, 0.0)]:
    bag = block("Saddle bag", at, size, kilim_mat, 0.10)
    bag.rotation_euler = (lean, 0, turn)
    strap = block("Bag strap", (at[0], at[1], at[2] + 0.004), (size[0] + 0.014, 0.07, size[2] + 0.014), leather_mat)
    strap.rotation_euler = (lean, 0, turn)
    for dy in (-0.16, 0, 0.16):
        lathe("Tassel", (at[0] + size[0] / 2 + 0.01, at[1] + dy, at[2] - size[2] / 2 + 0.02), [(0.008, 0), (0.026, 0.02), (0.02, 0.10), (0.028, 0.115), (0.01, 0.14)], paint_gold_mat, 6)
# Rolled carpets and water jars toward the rear corner.
spindle("Rolled rug", (-4.22, 0.25, 0.14), [(0.0, 0), (0.14, 0), (0.14, 1.35), (0.0, 1.35)], plain_blue_mat, 12, "y")
spindle("Rolled rug", (-3.95, 0.35, 0.12), [(0.0, 0), (0.12, 0), (0.12, 1.20), (0.0, 1.20)], plain_wine_mat, 12, "y")
spindle("Rolled rug", (-4.10, 0.30, 0.36), [(0.0, 0), (0.12, 0), (0.12, 1.28), (0.0, 1.28)], kilim_mat, 12, "y")
for at, scale in [((-4.05, -0.45), 1.0), ((-3.80, -0.85), 0.8), ((-4.15, -1.15), 1.1)]:
    lathe("Water jar", (at[0], at[1], 0), [(0.10 * scale, 0), (0.20 * scale, 0.10 * scale), (0.24 * scale, 0.32 * scale), (0.18 * scale, 0.52 * scale),
                                           (0.08 * scale, 0.62 * scale), (0.09 * scale, 0.72 * scale), (0.11 * scale, 0.74 * scale), (0.0, 0.74 * scale)], clay_mat, 14)
lantern((-3.62, 4.42, 0.74), 1.45)
lantern((-3.50, -1.95, 0.62), 1.2, True)

# --- Starboard: the carved chest under the planter and the jug --------------------------------------
collection("East wall | herbalist chest")
adopt_planter()
for dx in (-0.30, 0.30):
    for dy in (-0.66, 0.66):
        lathe("Chest foot", (4.05 + dx, 3.35 + dy, 0), [(0.045, 0), (0.07, 0.03), (0.05, 0.07), (0.07, 0.12)], dark_wood_mat, 8)
block("Carved chest", (4.05, 3.35, 0.60), (0.74, 1.50, 0.98), dark_wood_mat, 0.012)
block("Carved chest top", (4.05, 3.35, BENCH - 0.02), (0.80, 1.58, 0.04), wood_mat, 0.012)
FACE = 4.05 - 0.37
for k in range(3):
    y = 3.35 + (k - 1) * 0.48
    for dz in (0.22, 0.98):
        block("Chest rail", (FACE - 0.008, y, dz), (0.016, 0.44, 0.035), wood_mat)
    for dy in (-0.21, 0.21):
        block("Chest stile", (FACE - 0.008, y + dy, 0.60), (0.016, 0.035, 0.76), wood_mat)
    for size, mat, out in ((0.21, paint_gold_mat, 0.006), (0.15, paint_red_mat, 0.012), (0.07, paint_gold_mat, 0.018)):
        boss = block("Chest lozenge", (FACE - out, y, 0.60), (0.012, size, size), mat)
        boss.rotation_euler = (math.pi / 4, 0, 0)
    for dz in (0.32, 0.88):
        for dy in (-0.14, 0.14):
            boss = block("Chest stud", (FACE - 0.008, y + dy, dz), (0.014, 0.045, 0.045), brass_mat)
            boss.rotation_euler = (math.pi / 4, 0, 0)
for y in (2.615, 4.085):
    block("Chest strap", (4.05, y, 0.61), (0.76, 0.04, 1.00), brass_mat)
# Cushions and a small chest beside it, a lantern on the sand beyond.
top = chest((4.10, 1.92, 0.03), (0.56, 0.62, 0.36), 0.05, 2)
pillow((4.10, 1.92, top + 0.075), (0.50, 0.48, 0.15), bolster_teal_mat, 0.2)
pillow((4.08, 1.94, top + 0.20), (0.40, 0.42, 0.13), bolster_gold_mat, -0.25)
lantern((3.62, 4.44, 0.74), 1.45)

# --- Where the hearth stood: a brazier ---------------------------------------------------------------
collection("Kettle")
HEARTH = (3.96, 0.94)
lathe("Brazier tray", (*HEARTH, 0.012), [(0.0, 0), (0.50, 0), (0.52, 0.03), (0.49, 0.03), (0.0, 0.015)], bronze_mat, 20)
for k in range(3):
    a = math.radians(90 + k * 120)
    foot = (HEARTH[0] + 0.36 * math.cos(a), HEARTH[1] + 0.36 * math.sin(a), 0.03)
    beam("Brazier leg", foot, (HEARTH[0] + 0.20 * math.cos(a), HEARTH[1] + 0.20 * math.sin(a), 0.47), 0.04, 0.04, bronze_mat)
    oval("Brazier paw", foot, (0.045, 0.045, 0.03), bronze_mat)
lathe("Brazier bowl", (*HEARTH, 0), [(0.06, 0.42), (0.24, 0.47), (0.36, 0.58), (0.40, 0.70), (0.42, 0.72), (0.37, 0.72), (0.33, 0.66), (0.0, 0.66)], bronze_mat, 20)
for k in range(9):
    a = k * 2.4
    r = 0.07 + 0.026 * k
    oval("Coal", (HEARTH[0] + r * math.cos(a), HEARTH[1] + r * math.sin(a), 0.68 + 0.01 * (k % 3)), (0.065, 0.06, 0.045), coal_mat)
for dx, dy, tall in ((0.0, 0.02, 0.26), (-0.10, -0.06, 0.17), (0.11, -0.03, 0.20), (0.02, 0.13, 0.14)):
    lathe("Flame", (HEARTH[0] + dx, HEARTH[1] + dy, 0.70), [(0.02, 0), (0.055, tall * 0.25), (0.035, tall * 0.6), (0.004, tall)], flame_mat, 6)

# --- By the divan: coffee on a brass tray, and a water pipe --------------------------------------------
collection("Fabric | tent comforts")
TRAY = (2.34, -1.75)
for k in range(4):
    a = math.radians(45 + k * 90)
    beam("Tray stand", (TRAY[0] + 0.30 * math.cos(a), TRAY[1] + 0.30 * math.sin(a), 0.0),
         (TRAY[0] - 0.22 * math.cos(a), TRAY[1] - 0.22 * math.sin(a), 0.40), 0.035, 0.035, wood_mat)
lathe("Coffee tray", (*TRAY, 0.40), [(0.0, 0), (0.40, 0), (0.43, 0.035), (0.40, 0.035), (0.38, 0.012), (0.0, 0.012)], brass_mat, 24)
POT = (TRAY[0] - 0.08, TRAY[1] - 0.06, 0.412)
lathe("Coffee pot", POT, [(0.05, 0), (0.085, 0.02), (0.09, 0.07), (0.045, 0.16), (0.055, 0.21), (0.06, 0.22), (0.035, 0.26), (0.012, 0.31), (0.018, 0.33), (0.0, 0.345)], brass_mat, 14)
beam("Coffee pot spout", (POT[0] + 0.05, POT[1], POT[2] + 0.17), (POT[0] + 0.17, POT[1], POT[2] + 0.25), 0.025, 0.035, brass_mat)
cord("Coffee pot handle", [(POT[0] - 0.05, POT[1], POT[2] + 0.20), (POT[0] - 0.13, POT[1], POT[2] + 0.17), (POT[0] - 0.12, POT[1], POT[2] + 0.07), (POT[0] - 0.08, POT[1], POT[2] + 0.05)], 0.016, brass_mat)
for k in range(4):
    a = math.radians(-30 + k * 55)
    lathe("Coffee cup", (TRAY[0] + 0.24 * math.cos(a), TRAY[1] + 0.24 * math.sin(a), 0.412), [(0.016, 0), (0.03, 0.03), (0.032, 0.045), (0.026, 0.045), (0.0, 0.03)], china_mat, 8)
PIPE = (-2.18, -1.70)
lathe("Pipe tray", (*PIPE, 0.022), [(0.0, 0), (0.24, 0), (0.26, 0.02), (0.24, 0.02), (0.0, 0.01)], brass_mat, 16)
lathe("Pipe vase", (*PIPE, 0.035), [(0.07, 0), (0.12, 0.02), (0.15, 0.10), (0.13, 0.18), (0.05, 0.27), (0.04, 0.36), (0.0, 0.36)], glass_mat, 14)
lathe("Pipe stem", (*PIPE, 0.38), [(0.045, 0), (0.05, 0.02), (0.022, 0.05), (0.02, 0.18), (0.035, 0.20), (0.035, 0.24), (0.018, 0.26), (0.018, 0.50), (0.06, 0.53),
                                 (0.065, 0.55), (0.022, 0.57), (0.03, 0.63), (0.055, 0.68), (0.0, 0.68)], brass_mat, 10)
oval("Coal", (PIPE[0], PIPE[1], 1.065), (0.04, 0.04, 0.02), coal_mat)
cord("Pipe hose", [(PIPE[0] + 0.03, PIPE[1], 0.60), (PIPE[0] + 0.16, PIPE[1] + 0.06, 0.52), (PIPE[0] + 0.26, PIPE[1] + 0.16, 0.20), (PIPE[0] + 0.36, PIPE[1] + 0.26, 0.05),
                   (PIPE[0] + 0.52, PIPE[1] + 0.20, 0.045), (PIPE[0] + 0.60, PIPE[1] + 0.02, 0.05), (PIPE[0] + 0.55, PIPE[1] - 0.10, 0.20), (PIPE[0] + 0.58, PIPE[1] - 0.12, 0.42)], 0.028, paint_red_mat)
# Lanterns hang from brackets on the side poles and from the ridge behind the sitter.
HUNG = [(sign * POLE_X, y + 0.40, 2.74, sign < 0 and y < 1) for sign in (-1, 1) for y in BAYS[1:3]]
for x, y, z, ruby in HUNG:
    beam("Lantern bracket", (x, y - 0.42, z + 0.02), (x, y + 0.03, z + 0.14), 0.035, 0.035, wood_mat)
    cord("Lantern chain", [(x, y, z + 0.13), (x, y, z)], 0.014, brass_mat)
    lantern((x, y, z), 1.0, ruby)
for x in (-1.7, 1.7):
    cord("Lantern chain", [(x, -1.95, roof_z(x, -1.95)), (x, -1.95, 2.95)], 0.014, brass_mat)
    lantern((x, -1.95, 2.95), 1.25)

# --- The sitter's divan: a low frame, a plain mattress, bolsters and cushions ------------------------
# It stops short of the crystal ball's stand by the sitter's right hand.
collection("South wall | tent divan")
block("Divan frame", (0, -1.80, 0.12), (2.56, 0.82, 0.20), dark_wood_mat, 0.012)
for x in (-1.18, -0.40, 0.40, 1.18):
    lathe("Divan foot", (x, -1.47, 0), [(0.05, 0), (0.07, 0.02), (0.045, 0.05), (0.07, 0.10)], dark_wood_mat, 8)
for k in range(9):
    boss = block("Divan lozenge", (-1.0 + k * 0.25, -1.388, 0.13), (0.09, 0.012, 0.09), paint_gold_mat if k % 2 else paint_red_mat)
    boss.rotation_euler = (0, math.pi / 4, 0)
block("Divan mattress", (0, -1.80, 0.335), (2.50, 0.82, 0.23), divan_mat, 0.05)
# Back cushions of different sizes lean on the long bolster.
for x, w, h, thick, mat, turn in ((-0.84, 0.74, 0.56, 0.22, back_blue_mat, 0.05), (-0.10, 0.60, 0.46, 0.20, back_gold_mat, -0.08), (0.62, 0.78, 0.58, 0.24, back_blue_mat, 0.04)):
    pillow((x, -2.12, 0.50 + h / 2), (w, h, thick), mat, turn, math.radians(78))
bolster((-1.20, -2.04, 0.585), 2.40, 0.13, bolster_red_mat, "x")
for sign in (-1, 1):
    bolster((sign * 1.11, -2.14, 0.585), 0.72, 0.13, striped_mat, "y")
    pillow((sign * 1.17, -1.96, 0.86), (0.40, 0.34, 0.13), bolster_red_mat, math.pi / 2, math.pi / 2)
    pillow((sign * 0.72, -1.66, 0.525), (0.48, 0.44, 0.16), bolster_teal_mat if sign < 0 else bolster_gold_mat, sign * 0.4)
    pillow((sign * 0.96, -1.58, 0.505), (0.34, 0.30, 0.12), bolster_red_mat, sign * -0.3)
block("Divan throw", (0.55, -1.384, 0.30), (0.70, 0.016, 0.34), kilim_mat)
for k in range(8):
    lathe("Tassel", (0.24 + k * 0.088, -1.384, 0.02), [(0.006, 0), (0.02, 0.015), (0.015, 0.08), (0.022, 0.095), (0.008, 0.11)], paint_gold_mat, 6)

# --- Light for the bake: every lantern, the brazier, and the moon through the mouth ---------------------
WARM, RUBY = (1.0, 0.60, 0.26), (1.0, 0.24, 0.14)
for x, y, z, ruby in HUNG:
    inward = -0.22 if x > 0 else 0.22
    glow("Lantern light", (x + inward, y, z - 0.30), 22, RUBY if ruby else WARM, 0.08)
    glow("Lantern light below", (x, y, z - 0.68), 12, RUBY if ruby else WARM, 0.06)
    glow("Lantern light above", (x + inward, y, z + 0.30), 6, WARM, 0.06)
for x in (-1.7, 1.7):
    glow("Ridge lantern light", (x, -1.95, 2.18), 20, WARM, 0.08)
    glow("Ridge lantern light", (x, -1.62, 2.70), 14, WARM, 0.08)
for x, y in ((-3.62, 4.42), (3.62, 4.44)):
    glow("Floor lantern light", (x * 0.95, y - 0.28, 0.42), 15, WARM, 0.07)
    glow("Floor lantern light", (x, y, 0.92), 8, WARM, 0.07)
glow("Floor lantern light", (-3.28, -1.80, 0.40), 10, RUBY, 0.07)
glow("Brazier light", (HEARTH[0], HEARTH[1], 1.12), 26, (1.0, 0.42, 0.14), 0.16)
glow("Brazier light low", (HEARTH[0] - 0.55, HEARTH[1], 0.45), 7, (1.0, 0.36, 0.10), 0.10)
window_light("Moonlight", (0, FRONT - 0.25, 2.2), (4.6, 3.4), 110, (0.42, 0.58, 1.0))
glow("Moon on the sand", (0, 4.3, 0.5), 10, (0.42, 0.58, 1.0), 0.3)

finish("desert_tent")
