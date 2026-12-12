"""A cantilevered alpine lodge at dawn. The wraparound view is in concepts/snow_cabin.gd."""
import math
import random
import sys
from pathlib import Path

import bpy

sys.path.append(str(Path(__file__).resolve().parents[1]))
from skin_kit import *  # noqa: F401,F403

W, BACK, BAY = 5.35, -3.55, 5.20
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
fur_mat = material("Sheepskin", (0.86, 0.82, 0.74))
iron_mat = material("Wrought iron", (0.085, 0.07, 0.076))
lamp_mat = material("Lantern glass", (1.0, 0.72, 0.36), glow=3)
frame_mat = material("Window frame", (0.30, 0.19, 0.10))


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



copper = material("Burnished copper", (.66, .29, .105))
blue = material("Slate linen", (.095, .235, .25))
ochre = material("Ochre velvet", (.66, .32, .096))
hide = material("Saddle hide", (.41, .165, .08))
cream = material("Oatmeal piping", (.94, .79, .60))


def lantern(x, y, z, top):
    log("Flex", (x,y,z+.26), (x,y,top), .012, iron_mat, 5)
    lathe("Frost glass", (x,y,z), [(.107,0), (.128,.034), (.10,.25)], lamp_mat, 12)
    lathe("Copper shade", (x,y,z+.214), [(.21,0), (.21,.014), (.054,.119), (.044,.16)], copper, 14)
    lathe("Rim", (x,y,z-.01), [(.125,0),(.125,.024)], iron_mat, 12)
    glow("Pendant", (x-.14,y,z-.06), 21, (1,.57,.28), .21)


collection("Fabric | alpine lodge")
sheet("Pine boards", (-W,BACK,0), (2*W,0,0), (0,BAY-BACK,0), board_mat, .29)
sheet("Lining", (-W,BACK,5.25), (2*W,0,0), (0,5.75-BACK,.85), board_mat, .6)
sheet("Behind the seat", (-W,BACK,0), (2*W,0,0), (0,0,5.26), board_mat, .48)
for x in (-5.24,-3.6,-1.8,0,1.8,3.6,5.24):
    beam("Purlin", (x,BACK,5.10), (x,5.7,5.95), .19,.29, dark_mat)
    block("Rear jamb",(x,BACK+.07,2.57),(.19,.17,5.14),log_mat)
for z in (.28, 2.8, 5):
    block("Rear plate", (0,BACK+.14,z),(10.6,.16,.18),log_mat)
for s in (-1,1):
    x = s*W
    end = 3.85 if s < 0 else -.82
    sheet("Log cabin", (x,BACK,0),(0,end-BACK,0),(0,0,6.08),board_mat,.37)
    sheet("High wall", (x,end,3.48),(0,BAY-end,0),(0,0,2.64),board_mat,.5)
    block("Kick board",(x,(end+BAY)/2,.16),(.21,BAY-end,.33),frame_mat)
    for y in (-2.12,-.82,1.14,2.48,3.85,BAY):
        block("Pier",(s*5.28,y,2.85),(.21,.18,5.7),log_mat)
    for z in (.36,3.46):
        block("Rebate",(s*5.24,.85,z),(.30,8.72,.105),log_mat)
    block("Side beam",(s*5.11,.85,3.65),(.25,8.72,.34),dark_mat)
sheet("Clerestory apron", (-W,BAY,3.49), (2*W,0,0), (0,0,2.66), board_mat, .48)
for x in (-5.2,-3.03,2.84,5.2):
    block("Bay post",(x,BAY,2.98),(.16,.18,5.97),dark_mat)
    block("Inner bead",(x+.058,BAY-.102,1.93),(.026,.04,3.2),log_mat)
block("Bay breast",(0,BAY,.14),(10.7,.25,.28),dark_mat)
for z,w,h in ((.303,.42,.086),(3.47,.32,.31),(3.70,.42,.093),(5.48,.39,.34)):
    block("Bay rail",(0,BAY,z),(10.7,w,h),log_mat,.012)
for y in (-2.48,.78,3.69):
    block("Tie",(0,y,5.10+.085*(y-BACK)),(10.57,.21,.36),frame_mat)
    for s in (-1,1):
        if y > -2:
            beam("Knee",(s*5.14,y,3.8),(s*4.05,y,5.10+.085*(y-BACK)),.16,.16,log_mat)
for x,y,z in ((4.16,1.71,2.18),(4.56,1.3,2.45),(-2.6,-2.57,1.96)):
    lantern(x,y,z,5.24+.09*(y-BACK))

# The suspended hood faces the seat; its open front exposes the coals from both eye heights.
X, Y = -4.61, 2.92
collection("Fabric | suspended hearth")
for j in range(3):
    for i in range(4):
        block("Stone", (X-.04,Y+(i-1.5)*.484,.082+j*.166),
              (1.44,.477,.158),stone_mat,.015)
block("Lintel",(X-.04,Y,.534),(1.50,2.08,.079),stone_mat,.02)
lathe("Grate",(X,Y,.577),[(.55,0),(.62,.07),(.61,.11)],iron_mat,22)
lathe("Smoke hood",(X,Y,1.49),[(.764,0),(.751,.076),(.225,.98),(.213,1.1),(.213,4.41)],iron_mat,24)
for z,r in ((1.48,.772),(2.49,.24),(2.73,.225),(4.4,.224)):
    lathe("Folded copper",(X,Y,z),[(r,0),(r,.046)],copper,24)
for i in range(4):
    a = i*math.pi/2
    log("Char",(X-.4*math.cos(a),Y-.4*math.sin(a),.72),(X+.31*math.cos(a),Y+.27*math.sin(a),.81),.083,dark_mat)
for i in range(12):
    a = math.tau*i/12
    x,y = X+.34*math.sin(a),Y+.34*math.cos(a)
    h = rng.uniform(.20,.48)
    f = lathe("Flame",(x,y,.69),[(.073,0),(.092,.10),(.048,h*.63),(.002,h)],flame_mat,7)
    f.rotation_euler[1] = -.37*math.sin(a)
    lathe("Embers",(x+.065,y-.05,.695),[(.05,0),(.054,.075),(.002,h*.56)],core_mat,6)
lathe("Flame",(X,Y,.73),[(.18,0),(.19,.14),(.086,.45),(.004,.69)],flame_mat,11)
glow("Fire",(X+.46,Y-.39,1.02),115,(1,.30,.064),.44)
glow("Reflected warmth",(-3.46,2.45,.88),41,(1,.39,.14),.66)

# Split wood faces out from the rack. Two skis lean on a rail beside it.
for edge in (.07,1.75):
    block("Rack",(-4.83,edge,.60),(.70,.062,1.20),iron_mat)
for row in range(5):
    for col in range(7-row%2):
        y,z = .22+(col+.5*(row%2))*.227,.12+row*.196
        x = rng.uniform(-4.56,-4.45)
        log("Bark",(-5.25,y,z),(x,y,z),.113,dark_mat,1,8)
        log("Heart",(x-.01,y,z),(x+.005,y,z),.092,log_mat,1,8)
block("Rack top",(-4.87,.91,1.16),(.86,1.77,.08),log_mat,.01)
for i in range(2):
    y = -.53+i*.21
    beam("Ski",(-4.78,y,0),(-5.14,y,2.22),.054,.155,hide)
    beam("Turned tip",(-5.14,y,2.2),(-5.08,y,2.34),.054,.155,hide)
    block("Binding",(-4.86,y,.81),(.15,.15,.14),iron_mat)
    block("Binding",(-4.94,y,1.19),(.15,.15,.09),copper)

collection("East wall | herbalist trestle")
adopt_planter()
block("Bench",(4.17,3.55,BENCH-.044),(.716,1.80,.088),log_mat,.016)
for y in (2.77,4.33):
    for x in (3.912,4.43):
        block("Leg",(x,y,.52),(.116,.109,1.048),frame_mat)
block("Shelf",(4.17,3.55,.24),(.655,1.70,.066),log_mat)
for y in (3.11,3.86):
    block("Birch box",(4.17,y,.46),(.56,.69,.37),frame_mat,.018)
    block("Pull",(3.877,y,.51),(.052,.17,.04),copper)

collection("Fabric | reading nook")
block("Plinth",(4.54,.20,.21),(1.29,4.3,.42),frame_mat)
for i in range(4):
    y = -1.4 + i*1.06
    block("Seat",(4.53,y,.54),(1.3,1.05,.227),hide,.068)
    block("Back",(5.03,y,.96),(.236,1.04,.82),hide,.075).rotation_euler[1] = .16
    if i in (0,1,3):
        pad=block("Pillow",(4.69,y,.97),(.254,.695,.65),blue if i%2 else ochre,.112)
        pad.rotation_euler = (.11*i,.42,.14*i)
# A folded throw follows the upholstery over the arris and breaks into loose tassels.
path = [(4.86,.666),(4.48,.681),(4.03,.674),(3.90,.65),(3.86,.55),(3.851,.17)]
verts=[]
for i in range(23):
    for j,(x,z) in enumerate(path):
        fold = math.cos(i*1.13+j*.54)*.018
        verts.append((x+fold if j>=4 else x,.14+i*.044,z+fold))
mesh("Throw",verts,[(i,i+1,i+7,i+6) for i in range(132) if i%6<5],plaid_mat)
for i in range(0,23):
    x,y,z = verts[i*6+5]
    beam("Fringe",(x,y,z),(x-.008,y+.008,z-.09),.012,.011,cream)
block("Tray",(4.26,1.83,.687),(.76,.82,.065),log_mat,.016)
for i in range(2):
    block("Journal",(4.32,1.61,.75+i*.051),(.30,.29,.048),blue if i else ochre).rotation_euler[2] = .18*i
lathe("Tea pot",(4.36,2.023,.72),[(.11,0),(.145,.062),(.15,.15),(.092,.253),(.054,.27),(.035,.31)], copper, 18)
log("Spout",(4.30,2.06,.83),(4.17,2.15,.96),.04,copper)
line("Bail",[(4.36+.12*math.cos(i*math.pi/10),2.023,.93+.21*math.sin(i*math.pi/10)) for i in range(11)],.013,iron_mat)
lathe("Tea cup",(4.057,1.854,.72),[(.067,0),(.086,.14),(.074,.14),(.061,.03)],cream,14)
lathe("Tea",(4.057,1.854,.835),[(.071,0),(.071,.004)],dark_mat,14)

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
    back = block("Back cushion", (x, -2.17, 0.80), (0.80, 0.18, 0.64), plaid_mat, 0.06)
    back.rotation_euler = (math.radians(-8), 0, 0)
block("Sheepskin fall", (0.82, -1.84, 0.49), (0.66, 0.64, 0.05), fur_mat, 0.02)


window_light("First light",(0,4.82,1.9),(8,3),388,(1,.73,.65))
window_light("Snow reflection",(4.95,1.7,2.1),(4,2.65),170,(.56,.68,1),(0,math.pi/2,0))
glow("Reading light",(.4,-1.68,2.92),86,(1,.65,.36),1.1)
finish("snow_cabin")
