"""A double-height riverside loft with a listening corner and a split stair. Run via bake_skin.py."""
import math
import random
import sys
from pathlib import Path

import bpy
from mathutils import Vector

sys.path.append(str(Path(__file__).resolve().parents[1]))
from skin_kit import *  # noqa: F401,F403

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
throw_mat = material("Cream throw", (0.82, 0.78, 0.68))
walnut_mat = material("Walnut", (0.30, 0.19, 0.11))
walnut_front_mat = material("Walnut front", (0.36, 0.23, 0.13))
cabinet_mat = material("Charcoal cabinet", (0.10, 0.11, 0.12))
stone_mat = material("Counter stone", (0.82, 0.81, 0.78))
brass_mat = material("Brushed brass", (0.80, 0.60, 0.26), 0.3, 0.9)
chrome_mat = material("Polished steel", (0.70, 0.72, 0.76), 0.2, 0.9)
shade_mat = material("Lamp shade", (1.0, 0.72, 0.40), 0.4, glow=2.0)
spot_mat = material("Spot lens", (1.0, 0.86, 0.66), 0.4, glow=2.0)
amp_mat = material("Amplifier dial", (1.0, 0.55, 0.15), 0.3, glow=2.0)
canvas_mat = material("Canvas", (0.86, 0.83, 0.76))
rust_mat = material("Paint rust", (0.66, 0.24, 0.10))
navy_mat = material("Paint navy", (0.07, 0.12, 0.26))
ochre_mat = material("Paint ochre", (0.80, 0.58, 0.16))
sage_mat = material("Paint sage", (0.40, 0.50, 0.40))
vinyl_mat = material("Vinyl", (0.02, 0.02, 0.022), 0.3)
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
    """Aim the offline spotlight at the selected surface."""
    data = bpy.data.lights.new(name, "SPOT")
    data.energy, data.color, data.shadow_soft_size = energy, colour, 0.06
    data.spot_size, data.spot_blend = math.radians(degrees), 0.6
    lamp = bpy.data.objects.new(name, data)
    lamp.location = at
    lamp.rotation_euler = (Vector(target) - Vector(at)).to_track_quat("-Z", "Y").to_euler()
    scene.collection.objects.link(lamp)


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


def picture(name, along, z, width, height, patches):
    """A framed rear-wall canvas with fields of colour raised 4 mm apart."""
    def place(depth, offset, dz, w, h, thick, mat, label):
        block(label, (along + offset, REAR + depth, z + dz), (w, thick, h), mat)
    place(0.025, 0, 0, width, height, 0.05, steel_mat, name + " frame")
    place(0.052, 0, 0, width - 0.07, height - 0.07, 0.008, canvas_mat, name + " canvas")
    for k, (offset, dz, w, h, mat) in enumerate(patches):
        place(0.058 + 0.002 * k, offset, dz, w, h, 0.006 + 0.004 * k, mat, name + " paint")


# Loft cut around the lounge. Glazing wraps the two corners with no vertical
# joints in the central pane. The return of the stair holds up the mezzanine.
collection("Fabric | double height living room")
W, REAR, FRONT, CEIL = 5.94, -5.35, 5.66, 6.1
sheet("Smoked oak", (-W, REAR, 0), (2*W, 0, 0), (0, FRONT-REAR, 0), boards_mat, .35)
sheet("Ceiling", (-W, REAR, CEIL), (2*W, 0, 0), (0, FRONT-REAR, 0), ceiling_mat, .72)
sheet("Rear wall", (-W, REAR, 0), (2*W, 0, 0), (0, 0, CEIL), plaster_mat, .51)
for side, stop in ((-1, 2.3), (1, .4)):
    x = W*side
    sheet("Concrete return", (x, REAR, 0), (0, stop-REAR, 0), (0, 0, CEIL), concrete_mat, .57)
    for y in (stop, (stop+FRONT)/2, FRONT):
        block("Glazing post", (x, y, CEIL/2), (.12, .10, CEIL), steel_mat)
    for z, t in ((.09,.18),(4.8,.07),(6,.2)):
        block("Glazing return", (x,(stop+FRONT)/2,z), (.15, FRONT-stop, t), steel_mat)
    block("Edge post", (side*3.87, FRONT, CEIL/2), (.085, .17, CEIL), steel_mat)
    block("Cable tray", (side*4.26, .8, 5.22), (.21, 9.7, .42), steel_mat)
    block("Light cove", (side*4.26, .8, 5.0), (.08, 9.3, .03), spot_mat)
for z, t in ((.09,.18),(4.8,.07),(6,.2)):
    block("Transom", (0, FRONT, z), (2*W,.18,t), steel_mat)
for y in (-3.6,-.72,2.17,5.12):
    block("Beam", (0,y,5.79), (2*W,.1,.62), steel_mat)
    block("Flange", (0,y,5.48), (2*W,.28,.04), steel_mat)
for i in range(3):
    z = .005+i*.006
    sheet("Woven wool", (-3.32+i*.052,-2.38+i*.052,z), (6.64-i*.104,0,0),
          (0,5.18-i*.104,0), (rug_edge_mat,throw_mat,rug_mat)[i], .38)

# Upper gallery and a dog-leg stair with an open stringer.
block("Mezzanine", ((2.08-W)/2,-4.21,3.23), (W+2.08,2.29,.26), walnut_mat)
for x in (-5.72, -2.8, 2.0):
    block("Bearing", (x,-3.21,1.57), (.13,.16,3.14), steel_mat)
for i in range(12):
    x = -5.8 + 7.8*i/11
    block("Baluster", (x,-3.12,3.88), (.034,.034,1.06), steel_mat)
for z in (3.68,4.01,4.41):
    block("Gallery rail", (-1.9,-3.12,z), (7.89,.052,.052), steel_mat)
block("Landing", (5.4,-3.71,1.61), (1.04,1.08,.14), walnut_mat)
for x in (4.96,5.83):
    block("Bearing", (x,-3.22,.78), (.08,.08,1.56), steel_mat)
for start, step, cross in [(Vector((5.4,-.51,.168)),Vector((0,-.28,.168)),Vector((-1,0,0))),
                           (Vector((4.74,-3.71,1.848)),Vector((-.28,0,.168)),Vector((0,1,0)))]:
    for i in range(10):
        p = start+step*i
        block("Tread", p-Vector((0,0,.044)), (1.04,.29,.088) if cross.x else (.29,1.04,.088), walnut_mat)
        if i%2 == 0:
            q = p+cross*.49
            rod("Baluster", q, q+Vector((0,0,1.05)), .019, steel_mat, 6)
    for s in (-.42,.42):
        a = start+cross*s-Vector((0,0,.15))
        beam("Stringer", a, a+step*9.6, .09,.17, steel_mat)
    a = start+cross*.49+Vector((0,0,1.05))
    rod("Handrail", a-step*.5, a+step*9.5, .033, steel_mat)
    spot("Wall wash", a+Vector((0,0,1.6)), start+step*4, 120, WARM, 84)

# Fluted walnut panels below the gallery, a geometric wall hanging above it.
for i in range(25):
    block("Walnut batten", (-5.8+i*.17,REAR+.05,1.55), (.095,.09,3.1), walnut_mat)
block("Door", (-.66, REAR+.05,1.28), (1.52,.1,2.56), cabinet_mat)
block("Pull", (-.11, REAR+.124,1.2), (.03,.05,.43), brass_mat)
picture("Triptych", -2.82,4.72, 3.32,1.9, [
    (-.85,-.08,1.15,1.24,rust_mat), (.69,.22,1.38,.78,navy_mat), (.15,-.48,.86,.45,ochre_mat)])
spot("Gallery", (-3.1,-3.73,5.72), (-2.8,REAR,4.72), 190, WARM, 105)

# LP storage below the turntable. A few gatefold sleeves face out.
collection("West wall | listening corner")
CON_X, CON_TOP = -4.23, .91
block("Record chest", (-4.45,2.35,.455), (.08,3.04,.91), walnut_mat)
for z in (.065,.474,.883):
    block("Console shelf", (CON_X,2.35,z), (.57,3.04,.054), walnut_mat)
for j in range(6):
    block("Cubby", (CON_X,.85+j*.60,.474), (.54,.034,.80), walnut_mat)
for i in range(10):
    y, z = 1.15+i%5*.6,.092+i//5*.409
    if i in (0,4,6,8):
        block("Album jacket", (-4.176,y,z+.161), (.364,.326,.322), BOOKS[i%8])
        rod("Printed disc", (-3.993,y,z+.161), (-3.987,y,z+.161), .127, vinyl_mat, 18)
        rod("Label", (-3.985,y,z+.161), (-3.981,y,z+.161), .042, BOOKS[(i+1)%8], 10)
    else:
        for j in range(14):
            block("LPs", (-4.18+rng.uniform(-.015,.015),y-.245+j*.037,z+.157), (.32,.035,.314), rng.choice(BOOKS))
# Turntable and amplifier.
block("Turntable plinth", (CON_X, 1.22, CON_TOP + 0.035), (0.38, 0.46, 0.07), cabinet_mat, 0.008)
lathe("Platter", (CON_X - 0.02, 1.16, CON_TOP + 0.07), [(0.155, 0), (0.155, 0.018), (0, 0.018)], chrome_mat, 24)
lathe("Record", (CON_X - 0.02, 1.16, CON_TOP + 0.088), [(0.148, 0), (0.148, 0.004), (0, 0.004)], vinyl_mat, 24)
lathe("Record label", (CON_X - 0.02, 1.16, CON_TOP + 0.092), [(0.05, 0), (0.05, 0.002), (0, 0.002)], rust_mat, 16)
rod("Tonearm post", (CON_X + 0.13, 1.38, CON_TOP + 0.07), (CON_X + 0.13, 1.38, CON_TOP + 0.12), 0.014, chrome_mat, 8)
rod("Tonearm", (CON_X + 0.13, 1.38, CON_TOP + 0.115), (CON_X + 0.04, 1.20, CON_TOP + 0.105), 0.006, chrome_mat, 6)
block("Amplifier", (CON_X - 0.02, 1.78, CON_TOP + 0.06), (0.34, 0.40, 0.12), cabinet_mat, 0.006)
for dy in (-0.10, 0.02):
    rod("Amplifier dial", (CON_X + .15, 1.78 + dy, CON_TOP + .06), (CON_X + .158, 1.78 + dy, CON_TOP + .06), .022, amp_mat, 10)

book_stack((CON_X, 2.25, CON_TOP),4)
for i in range(2):
    y = 3.25+i*.17
    lathe("Bottle vase",(CON_X, y, CON_TOP),[(.074,0),(.079,.15),(.032,.24),(.036,.29+i*.14),(0,.29+i*.14)], (sage_mat, rust_mat)[i],14)
block("Bookend", (CON_X, 3.71, CON_TOP + 0.10), (0.16, 0.012, 0.20), steel_mat)
# Floor speakers at both ends.
for y in (0.57, 4.2):
    block("Speaker", (-4.22, y, 0.52), (0.30, 0.25, 1.00), cabinet_mat, 0.01)
    block("Speaker plinth", (-4.22, y, 0.012), (0.34, 0.29, 0.024), steel_mat)
    for z, radius in ((0.34, 0.085), (0.60, 0.085), (0.84, 0.035)):
        rod("Speaker cone", (-4.07, y, z), (-4.062, y, z), radius, duct_mat, 14)
        rod("Speaker cap", (-4.062, y, z), (-4.058, y, z), radius * 0.35, steel_mat, 8)

collection("Fabric | reading light")
base=(-4.83,2.94)
lathe("Reading foot",(*base,0),[(.26,0),(.26,.045),(.038,.075),(0,.075)],steel_mat,18)
rod("Standard",(*base,.04),(*base,2.24),.028, brass_mat)
rod("Arm",(-4.92,2.89,2.19),(-4.16,3.36,2.67),.031,brass_mat)
rod("Drop",(-4.16,3.36,2.67),(-4.16,3.36,2.12),.017,steel_mat)
lit(lathe("Linen pendant",(-4.16,3.36,1.73),[(.01,.40),(.23,.40),(.306,.00),(.02,0)],shade_mat,24))
glow("Linen warmth", (-4.16,3.36,1.87),72, LAMP,.18)
spot("Vinyl",(-4.1,1.54,4.89),(-4.15,1.52,.76),180,WARM,58)
collection("East wall | herbalist island")
adopt_planter()
block("Shadow plinth",(4.21,3.55,.057),(.51,1.7,.114),steel_mat)
block("Walnut island",(4.19,3.55,.59),(.639,1.83,.96),walnut_mat,.02)
for j in range(5):
    block("Flush cabinet",(3.857,2.822+j*.364,.58),(.038,.35,.915),walnut_front_mat)
    block("Pull",(3.83,2.822+j*.364,.95),(.021,.126,.022),brass_mat)
block("Marble worktop",(4.19,3.55,1.097),(.756,1.93,.066),stone_mat,.015)
for y in (3.09,3.99):
    rod("Cord",(4.16,y,5.46),(4.16,y,2.67),.01,steel_mat,6)
    lathe("Pendant",(4.16,y,2.42),[(0,.28),(.046,.28),(.064,.13),(.162,.01),(.162,0),(0,0)],brass_mat,16)
    lit(rod("Lens",(4.16,y,2.403),(4.16,y,2.421),.142,shade_mat,16))
    spot("Island",(4.16,y,2.39),(4.02,y,1.12),42,LAMP,84)
collection("Kettle")
CART = (4.28, 0.94)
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


block("Sofa arm", (-1.375,-1.89,.385), (.17,.72,.51), sofa_base_mat, .03)
window_light("Afterglow",(0,FRONT-.2,2.5),(9.2,4.6),310,CITY)
window_light("Soft fill", (0,.32,4.97), (6,4.5), 145, WARM, (0,0,0))
glow("Stair", (3.5,-2.1,2.11), 58, LAMP,.4)
glow("Gallery bounce", (-2.4,-3.8,2.25), 68,LAMP,.4)
glow("Skyline", (5.52,1.6,2.45), 82,CITY,.7)
glow("Console", (-3.85,1.4,1.43), 16,WARM,.36)
finish("city_loft")
