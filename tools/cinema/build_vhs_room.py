"""Build the single-seat cassette room and its navigation in Godot metres.

blender --background --factory-startup --python-exit-code 1 \
  --python tools/cinema/build_vhs_room.py -- --samples 160 --atlas 2048
Stages only to build/output/cinema-vhs. Use --install after checking a bake.
The two wall prints remain independent UV quads. The player supplies their images.
"""
import argparse
import json
import math
import random
import shutil
import struct
import sys
from pathlib import Path

import bmesh
import bpy
import numpy as np
from mathutils import Vector

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
sys.path.insert(0, str(HERE))
import build_hall as hall
import build_full_lighting as lighting
import build_sample as study
from vhs_clock import CLOCK_Y, HANDS, pack_clock
from light_atlas import install_light_maps

OUT = ROOT / "build/output/cinema-vhs"
DEST = ROOT / "app/godot/environments/vhs_cinema"
EYE = [0.0, 1.12, 1.95]
WIDTH = 1.00
HEIGHT = .75
WALL = 1.84
FRONT = -.95
REAR = 3.05
TOP = 2.42
X_LIMIT = WALL-.08
Z_LIMIT = REAR-.08
RNG = random.Random(1989)
PI = math.pi
SPEAKER_X = .603
SPEAKER_Y = 1.165
ART_X = 1.39
ART_Y = 1.78
ART_Z = -.87


def manifest():
    seat = dict(id="A01", label="A01", row=1, column=1, eye_position=EYE, yaw=0.0,
                exit_position=[-1.10, 0, 1.85])
    volumes = [
        ("wall_front", (-WALL, 0, FRONT-.1), (WALL, TOP, -.72)),
        ("wall_rear", (-WALL, 0, Z_LIMIT), (WALL, TOP, REAR+.1)),
        ("wall_left", (-WALL-.1, 0, FRONT), (-X_LIMIT, TOP, REAR)),
        ("wall_right", (X_LIMIT, 0, FRONT), (WALL+.1, TOP, REAR)),
        # The rear passage includes the 2.70 m navigation row. Keep the knob
        # on the outer edge of the frame, clear of the turn behind the chair.
        ("door", (-1.72,0,REAR-.125), (-.62,2.17,REAR)),
        ("door_handle", (-1.60,.85,REAR-.185), (-1.51,1.04,REAR)),
        ("console", (-.88, 0, -.86), (.88, 1.63, .12)),
        ("plant", (-1.72, 0, -.31), (-1.13, 1.42, .28)),
        ("lamp", (.91, 0, -.82), (1.78, 1.36, .03)),
        ("table", (-.52, 0, .73), (.52, .61, 1.24)),
        ("seat_A01_base", (-.53, 0, 1.52), (.53, .67, 2.37)),
        ("seat_A01_back", (-.50, .54, 2.12), (.50, 1.0, 2.38)),
    ]
    return dict(schema_version=1, id="vhs_cinema", name="Video Lounge", units="metres",
                source_version=1, model="cinema.glb",
                screen=dict(position=[0, EYE[1], 0], width=WIDTH, height=HEIGHT, aspect_ratio=4/3, yaw=0.0),
                room=dict(width=WALL*2, depth=REAR-FRONT, height=TOP),
                seats=[seat], default_seat=seat["id"], spawn=dict(seat_id=seat["id"], eye_position=EYE, yaw=0.0),
                walkable=[dict(id="floor", min=[-X_LIMIT, 0, -.72], max=[X_LIMIT, 0, Z_LIMIT], height=0.0)],
                colliders=[dict(id=k, min=lo, max=hi) for k, lo, hi in volumes],
                design=dict(row_count=1, seats_per_row=1, row_pitch=1.8, row_riser=0.0, seat_pitch=1.06,
                            room_front=FRONT, room_back=REAR, room_half_width=WALL, ceiling_rear=TOP,
                            screen_bottom=EYE[1]-HEIGHT/2, seated_eye_height=EYE[1], first_row_z=EYE[2],
                            seat_front=.43, seat_rear=.43, seat_back_top=1.02, seat_line_from_eye=0.0,
                            reference="Single-chair cassette room",
                            tv_speakers=[[x, SPEAKER_Y, .01] for x in (-SPEAKER_X, SPEAKER_X)]))


# Base finishes use the same CC0 scans and two-UV shader as Grand Cinema.
# Small props and trim get their own vertex irradiance, so tiny keys and seams
# cannot bleed across a 2K architecture bake. See build_full_lighting.py.
FINISH = {
    'Walnut': ('wood_walnut', (.98, .74, .53)),
    'DarkWood': ('wood_walnut', (.42, .33, .26)),
    'Plaster': ('VhsLinen', (.73, .62, .44)),
    'Ceiling': ('VhsLinen', (.98, .92, .78)),
    'Metal': ('metal_brushed', (.22, .235, .25)),
    'Slate': ('metal_brushed', (.48, .495, .51)),
    'Veneer': ('wood_walnut', (.68, .55, .48)),
    'Cord': ('wall_fabric', (.42, .58, .61)),
    'Cushion': ('VhsPalette', (.19, .215, .25)),
    'Rug': ('wall_fabric', (.98, .56, .26)),
}
DETAIL = {
    "Onyx": (.007, .007, .009), "Coal": (.018, .020, .024),
    "Graphite": (.054, .061, .068), "Steel": (.14, .15, .16),
    "Silver": (.36, .38, .39), "Gold": (.50, .30, .12),
    "Bone": (.63, .54, .42), "Maple": (.26, .121, .054),
    "Umber": (.094, .038, .022), "Dark": (.035, .015, .011),
    "Russet": (.29, .054, .026), "Ink": (.013, .028, .045),
    "Mint": (.05, .185, .16), "Azure": (.045, .145, .27),
    "Cream": (.77, .7, .59), "Yellow": (.70, .35, .042),
    "Paprika": (.53, .052, .016), "Plum": (.24, .029, .081),
    "Fig": (.080, .012, .022), "Blush": (.65, .292, .211),
    "Green": (.032, .15, .047), "Lime": (.12, .29, .077),
    "Tobacco": (.165, .091, .035), "Indigo": (.035, .047, .14),
    "Milk": (.91,.89,.85), "Jade": (.29,.61,.58), "Aqua": (.1,.37,.35),
    "Smoke": (.078,.058,.043), "Glass": (.22,.184,.136), "Lustre": (.65,.56,.45),
    "Terracotta": (.223, .034, .029), "LeatherTrim": (.014, .016, .019),
}
# Linear colours. The opal pendant and both pleats follow the house dimmer.
FIX = {
    "Masking": (0, 0, 0), "Sconce": (.93, .60, .31),
    "Paper": (.33, .133, .049), "PaperDark": (.242, .085, .026),
    "Vfd": (.014, .135, .098), "Standby": (.39, .019, .006),
}

room = hall.Builder("Hall")
props = hall.Builder("Seats_Props")
fixtures = hall.Builder("Fixtures")
leather_uv = {}
counter_uv = {}


def group(key):
    if key in FIX:
        return fixtures
    if key in DETAIL:
        return props
    assert key in FINISH, key
    return room


def box(key, p, size, faces="+x-x+y-y+z-z", rotation=0):
    centre = Vector(p)
    r = Vector(size) * .5
    b = group(key)
    start = len(b.verts)
    b.box(tuple(centre-r), tuple(centre+r), key, faces)
    if rotation:
        c = hall.G(*centre)
        for i in range(start, len(b.verts)):
            a = b.verts[i]-c
            b.verts[i] = c + Vector((a.x*math.cos(rotation) - a.y*math.sin(rotation),
                                    a.x*math.sin(rotation) + a.y*math.cos(rotation), a.z))


def round_box(key, p, size, radius, segments=3, tilt=0):
    """Rounded furniture silhouette, built with real chamfers on all twelve edges."""
    bm = bmesh.new()
    bmesh.ops.create_cube(bm, size=1.0)
    for v in bm.verts:
        v.co = Vector((v.co.x*size[0], v.co.y*size[1], v.co.z*size[2]))
    bmesh.ops.bevel(bm, geom=list(bm.edges), offset=radius, segments=segments,
                    profile=.5, affect='EDGES')
    bm.normal_update()
    for f in bm.faces:
        poly = []
        for v in f.verts:
            x, y, z = v.co
            poly.append((p[0]+x, p[1]+y*math.cos(tilt)-z*math.sin(tilt),
                         p[2]+y*math.sin(tilt)+z*math.cos(tilt)))
        group(key).poly(poly, key)
    bm.free()


def pipe(key, start, end, radius, n=10, radius2=None, cap=True):
    """Lathed trim, roundels and tapers between two model-space points."""
    e, s = Vector(end), Vector(start)
    a = (e-s).normalized()
    ref = Vector((0, 0, 1)) if abs(a.z) < .95 else Vector((0, 1, 0))
    u = a.cross(ref).normalized()
    v = a.cross(u)
    rim = [math.cos(2*PI*i/n)*u + math.sin(2*PI*i/n)*v for i in range(n)]
    r0 = [tuple(s + radius*t) for t in rim]
    r1 = [tuple(e + (radius2 if radius2 is not None else radius)*t) for t in rim]
    b = group(key)
    for i in range(n):
        j = (i+1) % n
        b.poly([r0[i], r0[j], r1[j], r1[i]], key)
    if cap:
        b.poly(list(reversed(r0)), key)
        b.poly(r1, key)


def ring(key, centre, radius, thickness, n=32, axis="y"):
    def p(i):
        a = 2*PI*i/n
        x, y = radius*math.cos(a), radius*math.sin(a)
        return tuple(Vector(centre) + Vector((x, 0, y) if axis == 'y' else (x, y, 0)))
    for i in range(n):
        group(key).tube(p(i), p(i+1), thickness, key, 6)


def shell():
    width, depth = WALL*2, REAR-FRONT
    middle = (FRONT+REAR)/2
    for key, y, side in [("Cord",-.04,"+y"), ("Ceiling",TOP+.04,"-y")]:
        box(key, (0,y,middle), (width,.08,depth), side)
    for sign in [-1,1]:
        z = middle+sign*(depth+.1)/2
        for key, y, h in [("Plaster",(TOP+.83)/2,TOP-.83), ("Veneer",.42,.84)]:
            box(key, (0,y,z), (width,h,.1), "-z" if sign>0 else "+z")
            box(key, (sign*(WALL+.05),y,middle), (.1,h,depth), "-x" if sign>0 else "+x")
        for y, h in [(.054,.108), (.845,.062)]:
            box("DarkWood", (0,y,z-.071*sign), (width,h,.055))
            box("DarkWood", (sign*(WALL-.035),y,middle), (.057,h,depth))
        box("Gold", (0,.850,z-.101*sign), (width,.004,.005))
        box("Gold", (sign*(WALL-.066),.850,middle), (.005,.004,depth))
        for i in range(-10,11):
            box("Umber", (i*.167,.46,z-.056*sign), (.008,.716,.014))
        for i in range(-11,12):
            box("Umber", (sign*(WALL-.006),.46,middle+i*.166), (.014,.716,.008))
        # Small painted cornice with two reveals, continuous around all walls.
        for drop, h, d in [(.098,.019,.018), (.061,.05,.03), (.018,.035,.072)]:
            box("Ceiling", (0,TOP-drop,middle+sign*(depth-d)/2), (width,h,d))
            box("Ceiling", (sign*(WALL-d/2),TOP-drop,middle), (d,h,depth-2*d))
    # Woven mat with a chain of little border diamonds.
    box("Rug", (0, .005, 1.67), (2.5, .009, 2.45), "+y")
    for sign in [-1, 1]:
        for d, w, key in ((.033, .025, "Dark"), (.094, .081, "Fig"), (.149, .012, "Tobacco")):
            box(key, (sign*(1.25-d), .011, 1.67), (w, .003, 2.45-2*d+w))
            box(key, (0, .011, 1.67+sign*(1.225-d)), (2.5-2*d-w, .003, w))
        for i in range(-10, 11):
            box("Tobacco", (sign*1.156, .014, 1.67+i*.106), (.045, .002, .045), "+y", PI/4)
            box("Tobacco", (i*.106, .014, 1.67+sign*1.131), (.045, .002, .045), "+y", PI/4)


def art_prints():
    for sign, name in [(-1, "ArtLeft"), (1, "ArtRight")]:
        x = sign*ART_X
        box("DarkWood", (x, ART_Y, -.918), (.703, .983, .059))
        # A continuous linen mat is visible if the viewer removes the print.
        box("Ceiling", (x, ART_Y, -.88), (.648, .927, .01), "+z")
        for side in (-1, 1):
            box("Gold", (x+.322*side, ART_Y, -.873), (.006, .93, .007))
            box("Gold", (x, ART_Y+.461*side, -.873), (.64, .006, .007))
        picture = hall.Builder(name)
        picture.poly([(x-.28, ART_Y-.42, ART_Z), (x+.28, ART_Y-.42, ART_Z),
                      (x+.28, ART_Y+.42, ART_Z), (x-.28, ART_Y+.42, ART_Z)], name)
        art = picture.to_object({name: hall.unlit_material(name, (.21, .138, .066))})
        uv = art.data.uv_layers.new(name='Print')
        for loop in art.data.loops:
            pt = art.data.vertices[loop.vertex_index].co
            uv.data[loop.index].uv = ((pt.x-x)/.56+.5, (pt.z-ART_Y)/.84+.5)
    # Wall clock with lacquer case, twelve baton markers and red second hand.
    pipe("Dark", (0, CLOCK_Y, -.942), (0, CLOCK_Y, -.853), .212, 48)
    pipe("Gold", (0, CLOCK_Y, -.851), (0, CLOCK_Y, -.846), .197, 48)
    pipe("Cream", (0, CLOCK_Y, -.844), (0, CLOCK_Y, -.841), .187, 48)
    for i in range(12):
        a = i*PI/6
        pipe("Dark", (.167*math.cos(a), CLOCK_Y+.167*math.sin(a), -.838),
             (.14*math.cos(a), CLOCK_Y+.14*math.sin(a), -.838), .007 if i%3 == 0 else .004, 6)
    for a, r, z, key, w in HANDS:
        pipe(key, (0, CLOCK_Y, z), (r*math.cos(a), CLOCK_Y+r*math.sin(a), z), w, 8)
    pipe("Gold", (0, CLOCK_Y, -.84), (0, CLOCK_Y, -.809), .014, 12)


def picture_set():
    # The renderer places the actual picture 35 mm proud of the anchor.
    # Keep the inner trim slightly below it, with a black backing behind.
    box("Masking", (0, 1.12, -.006), (1.047, .79, .010), "+z")
    round_box("Walnut", (0, 1.102, -.37), (1.41, .996, .68), .036)
    round_box("Metal", (0, 1.102, -.038), (1.392, .970, .060), .015)
    for side in (-1, 1):
        box("Onyx", (side*.528, 1.12, .002), (.052, .84, .016))
        box("Graphite", (side*.54, 1.12, .013), (.009, .839, .005))
        box("Onyx", (0, 1.12+side*.395, .002), (1.010, .04, .016))
        box("Graphite", (0, 1.12+side*.411, .013), (1.067, .007, .005))
        box("Gold", (side*.686, 1.107, .001), (.006, .944, .008))
        box("Gold", (0, 1.107+side*.466, .001), (1.368, .005, .008))
        # Separate right and left speaker grille rails.
        x = SPEAKER_X*side
        box("Onyx", (x, SPEAKER_Y, -.003), (.121, .683, .011))
        for i in range(42):
            box("Graphite", (x, SPEAKER_Y+(i-20.5)*.0156, .003), (.119, .008, .011))
        # Mechanical channel/tone wheels with radial teeth.
        for y, r in [(.758, .043), (.672, .025)]:
            pipe("Onyx", (x, y, -.005), (x, y, .008), r+.008, 24)
            pipe("Silver", (x, y, .006), (x, y, .015), r, 24)
            pipe("Graphite", (x, y, .015), (x, y, .016), r*.87, 24)
            pipe("Cream", (x-.003, y+r*.08, .017), (x-r*.34, y+r*.65, .017), .0025, 6)
        for i in range(11):
            a = i*PI/10
            pipe("Bone", (x+.047*math.cos(a), .758+.047*math.sin(a), .010),
                 (x+.051*math.cos(a), .758+.051*math.sin(a), .010), .0015, 5)
        # Ribbed moulded side vent and a pair of low feet.
        for i in range(17):
            box("Onyx", (side*.706, 1.195, -.31+i*.012), (.005, .19, .006))
        box("Dark", (side*.497, .582, -.241), (.165, .055, .369))
    # Casement controls, tuner scale, red standby lens.
    box("Steel", (0, .67, -.003), (1.051, .061, .014))
    box("Onyx", (.108, .672, .005), (.362, .039, .006))
    for i in range(22):
        box("Bone", (-.058+.016*i, .677, .009), (.002, .013 if i%5 else .024, .003))
    box("Standby", (.012, .67, .012), (.005, .028, .004))
    for i in range(6):
        box("Onyx", (.329+.032*i, .67, .006), (.029, .032, .012))
        box("Silver", (.326+.032*i, .67, .013), (.023, .024, .005))
    for i, key in enumerate(['Paprika', 'Yellow', 'Mint', 'Azure']):
        box(key, (-.462+.025*i, .671, .008), (.021, .023, .006))
    box("Onyx", (-.244, .67, .008), (.169, .032, .006))
    box("Gold", (-.244, .67, .013), (.141, .006, .005))
    # Short antenna stems with chrome tips.
    for side in [-1, 1]:
        pipe("Dark", (side*.62, 1.588, -.475), (side*.62, 1.652, -.475), .036, 12)
        pipe("Steel", (side*.62, 1.64, -.475), (side*.76, 1.97, -.545), .006, 8)
        pipe("Silver", (side*.76, 1.97, -.545), (side*.82, 2.09, -.575), .003, 8)
        pipe("Onyx", (side*.82, 2.09, -.575), (side*.82, 2.112, -.575), .008, 8)


def counter(x, y, z):
    # HH:MM:SS behind smoked glass. Each pair is one 14-bit mask. Record
    # (pair, bit) by vertex because the fixture builder welds and reorders.
    box("Onyx", (x, y, z), (.176, .044, .009))
    tip, edge, half = .0053, .00425, .0011
    face = [(-tip,0), (-edge,-half), (edge,-half), (tip,0), (edge,half), (-edge,half)]
    for i, offset in enumerate([-.066, -.045, -.0105, .0105, .045, .066]):
        for bit, (dx, dy) in enumerate([(0,2), (1,1), (1,-1), (0,-2), (-1,-1), (-1,1), (0,0)]):
            cx, cy = x + offset + dx*.006, y + dy*.006
            fixtures.poly([(cx-v, cy+u, z+.006) if dx else (cx+u, cy+v, z+.006) for u,v in face], "Vfd")
            for vertex in fixtures.verts[-len(face):]:
                counter_uv[tuple(vertex)] = (i//2, bit + 7*(i%2))
    for dx in [-.02775, .02775]:
        for dy in [-.0045, .0045]:
            box("Vfd", (x+dx, y+dy, z+.005), (.0025, .0025, .002), faces="+z")


def tag_counter(mesh):
    uv = mesh.uv_layers.new(name="Segments", do_init=False)
    for loop in mesh.loops:
        # 3 identifies the separators and status bars. Blender flips V on export.
        pair, bit = counter_uv.get(tuple(mesh.vertices[loop.vertex_index].co), (3, 0))
        uv.data[loop.index].uv = (pair, 1 - bit)


def vcr():
    round_box("Slate", (0, .414, -.14), (.79, .161, .43), .012)
    box("Graphite", (0, .442, .078), (.764, .091, .011))
    box("Onyx", (-.174, .444, .085), (.313, .060, .005))
    box("Coal", (-.174, .449, .088), (.293, .041, .007))
    box("Silver", (-.174, .433, .092), (.252, .003, .003))
    counter(.164, .445, .086)
    for i in range(9):
        box("Onyx", (-.045+.041*i, .367, .077), (.037, .036, .013))
        box("Silver" if i != 4 else "Paprika", (-.045+.041*i, .366, .086), (.032, .028, .012))
    for i in range(4):
        box("Steel", (-.336+i*.059, .368, .079), (.038, .025, .011))
    pipe("Onyx", (.337, .409, .080), (.337, .409, .101), .049, 24)
    pipe("Steel", (.337, .409, .101), (.337, .409, .105), .041, 24)
    pipe("Coal", (.337, .409, .105), (.337, .409, .108), .033, 18)
    pipe("Onyx", (.349, .426, .108), (.349, .426, .11), .008, 12)
    for i in range(5):
        box("Vfd" if i < 4 else "Standby", (.002, .418+i*.011, .089), (.021, .006, .009))


def cabinets():
    for side in (-1, 1):
        box("DarkWood", (.801*side, .29, -.331), (.046, .458, .815))
        box("Walnut", (.443*side, .29, -.331), (.031, .452, .816))
    for y in (.085, .535):
        round_box("Walnut", (0, y, -.322), (1.7, .05, .84), .012, 2)
    box("DarkWood", (0, .295, -.716), (1.604, .424, .032))
    box("Walnut", (0, .31, -.334), (.855, .038, .82))
    for sign in (-1, 1):
        for z in (-.597, -.047):
            pipe("Dark", (sign*.71, .012, z), (sign*.71, .064, z), .047, 12)
        # Slatted sliding doors framing the VCR's open bay.
        box("Veneer", (sign*.617, .307, .057), (.312, .406, .04))
        for i in range(9):
            box("Dark", (sign*(.487+i*.032), .303, .080), (.011, .355, .008))
        box("Gold", (sign*.489, .292, .094), (.014, .086, .019))
    for x in (-.30, -.1, .1, .3):
        for i in range(RNG.randrange(2, 5)):
            box(RNG.choice(["Ink", "Coal", "Bone", "Plum", "Mint"]), (x, .131+.04*i, -.075),
                (.195, .036, .291))
            box("Bone", (x, .131+.04*i, .072), (.119, .018, .006))
            box("Ink", (x-.044, .131+.04*i, .076), (.014, .011, .002))
            box("Russet", (x+.011, .13+.04*i, .076), (.057, .002, .002))
    vcr()
    # A simple lamp table. Keep the floor open under its tapered legs.
    round_box("Walnut", (1.34, .658, -.334), (.810, .038, .601), .014, 2)
    box("DarkWood", (1.34, .603, -.334), (.709, .073, .482))
    for x in (1.019, 1.661):
        for z in (-.133, -.535):
            pipe("Umber", (x, .036, z), (x, .619, z), .023, 12, .036)
            pipe("Gold", (x, .002, z), (x, .038, z), .021, 12, .023)


def padded(p, size, tilt=0.0, tuft=False):
    # Uniform angular steps around a superellipse, including a row at the
    # actual button height. The old signed-power spacing skipped the tufts.
    def section(t):
        a, b = math.cos(t), math.sin(t)
        scale = (a**4+b**4)**-.25
        return a*scale, b*scale

    def sample(i, j):
        u, w = section(2*PI*i/36)
        radial, v = section(PI*(j/16-.5))
        x, y, z = u*radial*size[0]*.5, v*size[1]*.5, w*radial*size[2]*.5
        if tuft and z<0:
            for k in [-.242, 0, .242]:
                z += .020*math.exp(-((x-k)**2+(y-.066)**2)/.0032)
        point = (p[0]+x, p[1]+y*math.cos(tilt)-z*math.sin(tilt), p[2]+y*math.sin(tilt)+z*math.cos(tilt))
        # Reuse the same piece of leather on the front of the backrest and
        # on top of the cushion. Keep the side panels away from the piping.
        # Orthogonal projection collapses the leather to a line at the
        # rounded edges. Wrap the visible half past the tangent so the grain
        # continues down the front skirt and arm bolsters without extra UV seams.
        front = -w*radial if tuft else v
        wrap = 1 - .18*front
        s, t = u*radial*wrap, (v if tuft else -w*radial)*wrap
        if size[0] < .2:
            s = .44*s + (p[0] * .38)
        leather_uv[tuple(hall.G(*point))] = ((64+58*s)/128, (80+42*t)/128)
        return point

    for j in range(16):
        for i in range(36):
            a, b, c, d = sample(i,j), sample(i,j+1), sample(i+1,j+1), sample(i+1,j)
            room.poly([a,b,c] if j==0 else [a,b,d] if j==15 else [a,b,c,d], "Cushion")


def chair():
    for sign in [-1, 1]:
        for z in [1.635, 2.245]:
            pipe("Dark", (sign*.443, .018, z), (sign*.396, .199, z), .032, 12, .051)
            pipe("Gold", (sign*.441, .017, z), (sign*.437, .042, z), .033, 12, .035)
        # Midcentury side cheeks with walnut-capped arm bolsters.
        round_box("Veneer", (.455*sign, .354, 1.937), (.12,.351,.77), .046, 3)
        padded((.437*sign, .558, 1.931), (.174, .21, .802))
        round_box("Walnut", (.45*sign, .657, 1.932), (.134, .048, .727), .022, 3)
        for z in [1.66, 2.211]:
            pipe("Gold", (.516*sign, .397, z), (.521*sign, .397, z), .016, 12)
    round_box("DarkWood", (0, .239, 1.947), (.836, .162, .781), .059)
    padded((0, .401, 1.898), (.78, .19, .736))
    padded((0, .704, 2.222), (.861, .663, .205), .158, True)
    for x in [-.242, 0, .242]:
        pipe("LeatherTrim", (x, .781, 2.165), (x, .785, 2.141), .016, 12)
        pipe("Graphite", (x, .785, 2.141), (x, .786, 2.138), .016, 12, .013)
    for i in range(11):
        pipe("Gold", (-.32+.064*i, .251, 1.553), (-.32+.064*i, .251, 1.558), .004, 8)


def coffee_table():
    # Low, chamfered walnut table, tapered legs and an undershelf.
    for x in [-.425, .425]:
        for z in [.803, 1.168]:
            pipe("Umber", (x*1.04, .016, z), (x, .35, z), .022, 12, .035)
    round_box("DarkWood", (0, .12, .985), (.861, .032, .342), .012, 2)
    round_box("Walnut", (0, .358, .985), (1.04, .057, .51), .024)
    box("Umber", (0, .323, .985), (.924, .045, .397))
    # VHS cassette with clear windows, exposed hubs, write-on paper and tangs.
    p, y, z = -.15, .403, .926
    round_box("Coal", (p, y, z), (.193, .031, .11), .003, 2)
    box("Graphite", (p, y+.01, z-.044), (.194, .014, .022))
    for s in [-1, 1]:
        x = p+s*.055
        box("Onyx", (x, y+.016, z+.004), (.05, .002, .066))
        pipe("Bone", (x, y+.017, z+.004), (x, y+.0182, z+.004), .021, 20)
        pipe("Coal", (x, y+.0182, z+.004), (x, y+.019, z+.004), .008, 12)
        for i in range(3):
            a = 2*PI*i/3
            pipe("Graphite", (x+.013*math.cos(a), y+.018, z+.004+.013*math.sin(a)),
                 (x+.013*math.cos(a), y+.0195, z+.004+.013*math.sin(a)), .003, 8)
        for i in range(7):
            box("Graphite", (p+s*.089, y+.016, z-.024+i*.01), (.009, .002, .003))
    box("Cream", (p, y+.017, z+.004), (.05, .003, .065))
    box("Paprika", (p, y+.019, z-.02), (.049, .001, .01))
    for i in range(3):
        box("Steel", (p, y+.019, z+i*.012), (.041, .001, .002))
    box("Bone", (p, y, z+.055), (.161, .017, .002))
    # Infrared remote with colour-coded soft keys, volume rocker and transport.
    x = .145
    round_box("Graphite", (x, .4, 1.036), (.059,.024,.181), .008, 3)
    box("Onyx", (x,.41,.95), (.038,.004,.007))
    for i in range(7):
        for j in range(3):
            k = ("Paprika" if j==0 else "Graphite") if i==0 else "Silver" if i<4 else "Coal"
            box(k, (x+(j-1)*.016,.414,.969+i*.021), (.011,.005,.009))
    box("Mint", (x, .415, 1.104), (.038, .005, .009))
    # Blue-rimmed enamel mug with a rolled lip on a cork saucer.
    x, z = .356, .941
    pipe("Tobacco", (x,.388,z), (x,.395,z), .077, 24)
    pipe("Indigo", (x,.395,z), (x,.4,z), .043, 28, .047, False)
    pipe("Cream", (x,.4,z), (x,.498,z), .047, 28, .052, False)
    pipe("Indigo", (x,.484,z), (x,.486,z), .052, 28, .0525, False)
    # Inner surface faces into the cup. The handle stops at its outer wall.
    for i in range(28):
        a, b = 2*PI*i/28, 2*PI*(i+1)/28
        props.poly([(x+r*math.cos(t), h, z+r*math.sin(t)) for r,h,t in
                    [(.05,.499,a),(.045,.467,a),(.045,.467,b),(.05,.499,b)]], "Bone")
    pipe("Umber", (x,.471,z), (x,.473,z), .046, 24)
    ring("Indigo", (x,.499,z), .051, .003, 24)
    for i in range(10):
        a, b = PI*(i/10-.5), PI*((i+1)/10-.5)
        props.tube((x+.045+.039*math.cos(a), .448+.032*math.sin(a), z),
                   (x+.045+.039*math.cos(b), .448+.032*math.sin(b), z), .006, "Cream", 8)
    tissues(-.351, .388, 1.098)
    ashtray(-.021, .388, 1.081)


def tissues(x, y, z):
    # A soft pack with crimped ends, little printed petals and a slit.
    round_box("Jade", (x,y+.037,z), (.224,.074,.116), .017, 4)
    for side in [-1,1]:
        box("Aqua", (x,y+.033,z+side*.058), (.193,.017,.002))
        box("Milk", (x,y+.045,z+side*.058), (.192,.003,.002))
        box("Jade", (x+side*.113,y+.037,z), (.014,.003,.092))
        for i in range(10):
            box("Aqua", (x+side*.117,y+.039,z-.04+.009*i), (.005,.001,.001))
        for j in range(6):
            # Small shell-coloured petals just above the blue-green band.
            cx, cz = x-.083+j*.033, z+side*(.029+.004*(j%2))
            for k in range(5):
                angle = k*2*PI/5
                px, pz = cx+math.sin(angle)*.004, cz+math.cos(angle)*.004
                pipe("Milk",(px,y+.074,pz),(px,y+.0747,pz),.0024,6)
            pipe("Yellow",(cx,y+.074,cz),(cx,y+.0748,cz),.002,6)
    round_box("Aqua", (x,y+.074,z), (.147,.003,.025), .0014, 2)
    box("Mint", (x,y+.0756,z), (.139,.001,.012))
    # The sheet gathers in the opening and fans out in uneven folds. Duplicate
    # the reverse face to avoid relying on a two-sided or transparent material.
    def fold(i,j):
        t = i/12
        u = j/5
        h = .056+.023*math.sin(t*PI)+.009*math.sin(7*PI*t+.55)
        px = x+(t-.5)*(.126+u*.036)+u*.017
        py = y+.075+h*u-.014*u**5-.011*max(0,4*t-3)*u**3
        pz = z+(.004+.013*u)*math.sin(PI*5*t+.33*u)+.024*u**4
        return (px,py,pz)
    for i in range(12):
        for j in range(5):
            quad = [fold(i,j),fold(i+1,j),fold(i+1,j+1),fold(i,j+1)]
            props.poly(quad,"Milk")
            props.poly([(a,b,c-.0005) for a,b,c in quad[::-1]],"Milk")


def ashtray(x,y,z):
    # Cast smoky glass. Four opposite scoops are modelled in the broad
    # polished rim, and alternating facets catch the baked indoor light.
    n = 48
    def point(i,level):
        a = 2*PI*i/n + PI/12
        dip = (.017 if i%12==0 else .004 if i%12 in [1,11] else 0)
        r,h = [(.073,.001),(.085,.007),(.092,.039-dip),
               (.089,.044-dip),(.071,.044-dip),(.067,.04-dip),
               (.061,.017),(.055,.014)][level]
        return (x+r*math.cos(a),y+h,z+r*math.sin(a))
    for i in range(n):
        bands = ["Glass", ("Glass","Smoke","Tobacco","Glass")[i%4],
                 "Lustre" if i%4 else "Glass", "Glass" if i%12 else "Smoke",
                 "Lustre", "Smoke", "Glass"]
        for k,key in enumerate(bands):
            props.poly([point(i,k),point(i,k+1),point(i+1,k+1),point(i+1,k)],key)
    props.poly([point(i,7) for i in reversed(range(n))],"Smoke")
    ring("Glass",(x,y+.0145,z),.044,.0016,24)
    for i in range(10):
        a = 2*PI*i/10
        pipe("Glass",(x+.015*math.cos(a),y+.0146,z+.015*math.sin(a)),
             (x+.034*math.cos(a),y+.0146,z+.034*math.sin(a)),.0011,5)


def flask():
    # Painted hot water flask with plated neck, stopper and a moulded handle.
    x, y, z = 1.562, .678, -.181
    profile = [
        ("Umber",0,.014,.071,.083), ("Bone",.014,.035,.083,.082),
        ("Russet",.035,.271,.082,.082), ("Bone",.271,.28,.083,.083),
        ("Russet",.28,.318,.082,.064), ("Silver",.318,.332,.064,.052),
        ("Silver",.332,.346,.052,.052), ("Tobacco",.346,.361,.033,.033),
        ("Bone",.361,.371,.042,.038)]
    for key,bottom,top,r0,r1 in profile:
        pipe(key,(x,y+bottom,z),(x,y+top,z),r0,24,r1,key in ("Bone","Silver"))
    for h in [.051,.252,.258]:
        pipe("Gold",(x,y+h,z),(x,y+h+.003,z),.0825,24,cap=False)
    path = [(0.074,.121),(.111,.121),(.136,.147),(.136,.259),(.122,.279),(.074,.279)]
    for (x0,h0), (x1,h1) in zip(path,path[1:]):
        props.tube((x+x0,y+h0,z),(x+x1,y+h1,z),.011,"Bone",8)
    # Small ivory and yellow petals on the curved red metal casing.
    for dx,dy,r in [(.025,.194,.018), (-.021,.148,.013), (.032,.119,.008)]:
        for i in range(6):
            a = 2*PI*i/6
            x0 = dx+r*math.cos(a)
            y0 = dy+r*math.sin(a)
            z0 = math.sqrt(.082**2-x0**2)
            pipe("Cream",(x+x0*.96,y+y0,z+z0*.96),(x+x0*1.021,y+y0,z+z0*1.021),r*.57,8)
        pipe("Yellow",(x+dx,y+dy,z+.073),(x+dx,y+dy,z+.083),r*.49,8)


def lamps():
    x, z = 1.254, -.279
    pipe("Dark", (x, .684, z), (x, .714, z), .146, 26, .121)
    pipe("Gold", (x, .714, z), (x, .73, z), .103, 22, .086)
    pipe("Dark", (x,.727,z), (x,.815,z), .065, 20, .103)
    pipe("Dark", (x,.815,z), (x,.935,z), .103, 20, .028)
    pipe("Gold", (x,.935,z), (x,1.184,z), .026, 14)
    # Folded silk, scaled pleats and dark brass piping.
    def shade(i, up):
        a = i*PI/36
        r = (.139 if up else .216) - (i%2)*.012
        return (x+r*math.cos(a), 1.30 if up else 1.016, z+r*math.sin(a))
    for i in range(72):
        key = "Paper" if i%2 else "PaperDark"
        fixtures.poly([shade(i,0),shade(i,1),shade(i+1,1),shade(i+1,0)], key)
    for y, r in [(1.016,.214),(1.3,.137)]:
        ring("Gold", (x,y,z), r, .006, 36)
    pipe("Paper", (x,1.294,z), (x,1.296,z), .134, 32)
    pipe("Silver", (x+.086,.937,z+.074), (x+.086,1.111,z+.074), .0014, 6)
    pipe("Gold", (x+.086,.94,z+.074), (x+.086,.95,z+.074), .009, 10)
    # A low opal bowl drops from a short brass stem above the chair.
    pipe("Gold", (0,2.378,1.635), (0,2.420,1.635), .048, 24, .107)
    pipe("Umber", (0,2.271,1.635), (0,2.379,1.635), .014, 12)
    pipe("Gold", (0,2.219,1.635), (0,2.277,1.635), .278, 32, .051)
    pipe("Dark", (0,2.209,1.635), (0,2.221,1.635), .286, 32)
    pipe("Gold", (0,2.201,1.635), (0,2.209,1.635), .285, 32)
    levels = [(2.124,.046),(2.132,.129),(2.148,.198),(2.174,.251),(2.202,.271)]
    for (y0,r0), (y1,r1) in zip(levels,levels[1:]):
        pipe("Sconce", (0,y0,1.635), (0,y1,1.635), r0, 32, r1, False)
    pipe("Gold", (0,2.115,1.635), (0,2.128,1.635), .028, 16, .067)


def entrance():
    # Solid hinged panel door with a narrow brass lock.
    x, z = -1.17, REAR+.08
    box("DarkWood", (x,1.084,z-0.083), (1.084,2.166,.109))
    box("Walnut", (x,1.047,z-0.139), (.906,2.064,.044))
    box("DarkWood", (x,.466,z-0.163), (.696,.685,.025))
    box("Veneer", (x,.466,z-0.186), (.636,.623,.029))
    box("DarkWood", (x,1.466,z-0.163), (.696,.997,.025))
    box("Veneer", (x,1.466,z-0.186), (.636,.935,.029))
    for side in [-1,1]:
        box("Walnut", (x+side*.489,1.05,z-0.144), (.054,2.1,.088))
    box("Walnut", (x,2.114,z-0.144), (1.03,.057,.088))
    # Round brass lock with a curved knob and key slot.
    box("Dark", (x-.386,.945,z-0.170), (.072,.178,.036))
    pipe("Gold", (x-.386,.968,z-0.171), (x-.386,.968,z-0.197), .037, 20)
    pipe("Umber", (x-.386,.968,z-0.197), (x-.386,.968,z-0.230), .016, 14)
    pipe("Gold", (x-.386,.968,z-0.221), (x-.386,.968,z-0.239), .021, 20, .038)
    pipe("Gold", (x-.386,.968,z-0.239), (x-.386,.968,z-0.260), .038, 20, .025)
    box("Onyx", (x-.386,.968,z-0.261), (.018,.004,.003))
    for y in (.213,1.755):
        pipe("Gold", (x+.467,y,z-0.181), (x+.467,y+.113,z-0.181), .012, 10)


def plant():
    x, z = -1.431, -.07
    pipe("Dark", (x,.008,z), (x,.044,z), .192, 20)
    # Keep the pot's original red clay, independent of the chair upholstery.
    pipe("Terracotta", (x,.042,z), (x,.357,z), .134, 22, .208)
    pipe("Tobacco", (x,.347,z), (x,.394,z), .223, 22)
    pipe("Dark", (x,.393,z), (x,.396,z), .192, 22)
    # Arcing, folded blades with two visible sides.
    for i in range(22):
        a = 2*PI*i/22
        u = Vector((math.cos(a),0,math.sin(a)))
        left = Vector((-u.z,0,u.x))
        h = RNG.uniform(.29,.81)
        l = RNG.uniform(.18,.394)
        def leaf(t, sign):
            middle = Vector((x,.381,z)) + u*l*t*t + Vector((0,h*math.sin(t*1.87),0))
            edge = math.sin(t*PI)*.054
            return tuple(middle + left*(edge*sign) + Vector((0,-abs(sign)*edge*.26,0)))
        for k in range(7):
            for j in [-1,1]:
                poly = [leaf(k/7,0), leaf(k/7,j), leaf((k+1)/7,j), leaf((k+1)/7,0)]
                if k==0:
                    poly = poly[1:]
                if k==6:
                    poly = poly[:-1]
                if j < 0:
                    poly.reverse()
                props.poly(poly, "Green" if i%3 or j==-1 else "Lime")
                props.poly([(x0,y0-.002,z0) for x0,y0,z0 in reversed(poly)], "Green")


def make_linen_texture():
    """Original woven albedo with warp, weft, and irregular linen slubs."""
    rng = np.random.default_rng(1989)
    y, x = np.indices((512, 512))
    weft = .019 * np.sin(PI*y/2) + rng.normal(0,.018, (512,1))
    warp = .016 * np.sin(PI*x/2) + rng.normal(0,.013, (1,512))
    value = .53 + weft + warp + rng.normal(0,.03, (512,512))
    data = np.ones((512,512,4), dtype=np.float32)
    data[:,:,:3] = np.clip(value, .1, .9)[:,:,None]
    image = bpy.data.images.new("VhsLinen", 512, 512, alpha=False, float_buffer=True)
    image.pixels.foreach_set(data.ravel())
    path = OUT / "vhs_linen.jpg"
    image.filepath_raw = str(path)
    image.file_format = 'JPEG'
    image.save(quality=94)
    hall.TEXTURES['VhsLinen'] = {'file': str(path), 'tile_metres': .49}


def architecture():
    make_linen_texture()
    surfaces = {}
    for key, (scan, tint) in FINISH.items():
        hall.HALL_FINISH[key] = (scan, 1.)
        mat = hall._principled(key, tint, .46 if key == 'Cushion' else .54 if "Wood" in key else .91)
        nt = mat.node_tree
        tex = nt.nodes.new("ShaderNodeTexImage")
        tex.image = bpy.data.images.load(str(Path(hall.TEXTURE_DIR) / hall.TEXTURES[scan]['file']), check_existing=True)
        uv = nt.nodes.new("ShaderNodeUVMap")
        uv.uv_map = "Tile"
        nt.links.new(uv.outputs[0], tex.inputs["Vector"])
        mix = nt.nodes.new("ShaderNodeMixRGB")
        mix.blend_type = 'MULTIPLY'
        mix.inputs[0].default_value = 1.
        mix.inputs[2].default_value = (*tint,1.)
        nt.links.new(tex.outputs['Color'], mix.inputs[1])
        nt.links.new(mix.outputs[0], nt.nodes.get('Principled BSDF').inputs['Base Color'])
        surfaces[key] = mat
    obj = room.to_object(surfaces)
    # Coarser UV2 islands than Grand Cinema. Several hundred rounded surfaces
    # share a modest atlas; a separate island per fillet is counterproductive.
    hall.add_tile_uvs(obj)
    mesh = obj.data
    tile = mesh.uv_layers["Tile"]
    for face in mesh.polygons:
        if face.material_index == room.mats.index('Cushion'):
            face.use_smooth = True
            for loop in face.loop_indices:
                tile.data[loop].uv = leather_uv[tuple(mesh.vertices[mesh.loops[loop].vertex_index].co)]
    obj.data.uv_layers.active = obj.data.uv_layers.new(name='Bake')
    hall.select_only(obj)
    bpy.ops.object.mode_set(mode='EDIT')
    bpy.ops.mesh.select_all(action='SELECT')
    bpy.ops.uv.smart_project(angle_limit=math.radians(58), island_margin=.0007, area_weight=.2)
    bpy.ops.uv.pack_islands(rotate=True, margin_method="FRACTION", margin=.0018, shape_method="AABB")
    bpy.ops.object.mode_set(mode='OBJECT')
    return obj


PALETTE_SIZE = 384


def leather_panel():
    # Keep the original swatch layout and leave space for turned edges. Sample
    # Leather030 directly at three times the previous panel resolution.
    width, height = PALETTE_SIZE, PALETTE_SIZE * 3 // 4
    path = Path(hall.TEXTURE_DIR) / hall.TEXTURES['seat_leather']['file']
    scan = bpy.data.images.load(str(path))
    scan.scale(width, height)
    rgba = np.empty((height,width,4), np.float32)
    scan.pixels.foreach_get(rgba.ravel())
    bpy.data.images.remove(scan)
    grain = rgba[:,:,:3] @ np.array([.2126,.7152,.0722], np.float32)
    # The finer scan already has stronger local contrast. Retain the pores
    # without turning the smooth leather into speckled fabric.
    grain = np.clip(1 + .82*(grain/grain.mean()-1), .72, 1.28)
    y, x = np.indices((height,width))
    scale = width / 128
    u, v = ((x+.5)/scale-64)/58, ((y+.5)/scale-48)/42
    def bell(t):
        return np.exp(-t*t)
    roll = .18*bell((v-.915)/.084) + .12*bell((abs(u)-.925)/.075)
    panel = (.125 + .035*bell((v-.52+.16*u)/.32) + roll)*grain
    seam = abs(u)*58 - 42.5
    # A narrow crease, a raised welt and a row of matching thread. These
    # modulate the base finish so the whole seam still dims with the room.
    panel *= 1-.78*bell(seam/.54) + .48*bell((seam-.87)/.64)
    stitch = np.clip(.5 + .9*np.cos(2*PI*(y+.5)/(1.65*scale)), 0, 1)
    panel *= 1 + .47*bell((seam+1.06)/.31)*stitch
    return panel


def details():
    obj = props.to_object({k: hall._principled(k, c) for k,c in DETAIL.items()})
    bm = bmesh.new()
    bm.from_mesh(obj.data)
    # Independent vertex illumination at corners; a dark tangent must not
    # blacken a visible key face. Keep the smooth round stem rims continuous.
    bmesh.ops.split_edges(bm, edges=[e for e in bm.edges if not e.is_manifold or e.calc_face_angle() > .78])
    bm.to_mesh(obj.data)
    bm.free()
    # Flat UVs use only the centres of the colour chips, even at a distance.
    uv = obj.data.uv_layers.new(name="Swatch")
    chip = PALETTE_SIZE // 16
    palette = np.ones((PALETTE_SIZE,PALETTE_SIZE,4), np.float32)
    assert len(props.mats) <= 64
    palette[4*chip:,:,:3] = leather_panel()[:,:,None]
    for i, key in enumerate(props.mats):
        x, y = i%16, i//16
        palette[chip*y:chip*(y+1),chip*x:chip*(x+1),:3] = DETAIL[key]
    for face in obj.data.polygons:
        i = face.material_index
        for loop in face.loop_indices:
            uv.data[loop].uv = ((i%16+.5)/16, (i//16+.5)/16)
    image = bpy.data.images.new("VhsPalette", PALETTE_SIZE,PALETTE_SIZE, alpha=False, float_buffer=True)
    image.pixels.foreach_set(palette.ravel())
    image.filepath_raw = str(OUT / "vhs_palette.jpg")
    image.file_format = 'JPEG'
    image.save(quality=100)
    hall.TEXTURES['VhsPalette'] = {'file': image.filepath_raw, 'tile_metres': 1.0}
    return obj


def lights():
    defs = [
        # name, location, target, width, height, colour, on/off power
        ("Pendant", (0,2.092,1.635), (0,0,1.5), .55,.55,(1,.82,.65), 43,0),
        ("Wall wash", (-.79,2.18,.22), (-1.23,1.59,-.86), .8,.33,(1,.73,.49), 15,0),
        ("Lamp up", (1.254,1.33,-.279), (1.49,2.32,-.73), .22,.19,(1,.48,.19), 12,0),
        ("Lamp down", (1.254,1.009,-.279), (1.30,.66,-.275), .27,.27,(1,.53,.24), 6,0),
        ("Lamp side", (1.036,1.108,-.28), (-.56,1.03,.137), .23,.22,(1,.47,.23), 4,0),
        ("Ceiling bounce", (0,2.31,1.635), (0,2.405,1.635), .74,.74,(1,.89,.74), 10,0),
        ("Pendant spill", (0,2.09,1.56), (1.4,1.6,.66), .5,.34,(1,.93,.85), 10,0),
    ]
    result = []
    for name, p, aim, w, h, color, on, off in defs:
        obj = study.area(name,p,aim,on,w,color,h)
        result.append((obj,on,off))
    zones = []
    for zone in range(3):
        x = (zone-1)*WIDTH/3
        zones.append(study.area("ScreenZone%d"%zone,(x,1.12,.025),(x,1.12,1.4),0,WIDTH/3,(1,1,1),HEIGHT))
    return result, zones


def bake(obj, detail, house, zones, atlas):
    hall.LIGHT_SCALE = lighting.LIGHT_SCALE
    channels = []
    for i, mode in enumerate(['on','off','zone0','zone1','zone2']):
        size = atlas if i < 2 else atlas//2
        for lamp, on, off in house:
            lamp.data.energy = on if i==0 else off if i==1 else 0
        for index, lamp in enumerate(zones):
            lamp.data.energy = 5.0 if i==index+2 else 0
        # No emergency lighting in this room. Keep the hall loader's off
        # texture contract without allocating another full atlas of black.
        if mode == "off" and not any(off for _, _, off in house):
            image = bpy.data.images.new("Unlit", 4, 4, alpha=False, float_buffer=True)
        else:
            image = lighting.bake_irradiance(obj, size, mode)
        if i < 2:
            path = 'cinema_light.jpg' if i==0 else 'cinema_light_off.jpg'
            hall.encode_light(image, str(OUT / path))
        else:
            pixels = np.empty(size*size*4, np.float32)
            image.pixels.foreach_get(pixels)
            luma = pixels.reshape(size,size,4)[:,:,:3] @ np.array([.2126,.7152,.0722], np.float32)
            channels.append(luma)
        bpy.data.images.remove(image)
        lighting.bake_chairs([detail], [], mode)
    packed = bpy.data.images.new("VhsScreen", size, size, alpha=False, float_buffer=True)
    rgba = np.ones((size,size,4), np.float32)
    rgba[:,:,:3] = np.stack(channels, axis=-1)
    packed.pixels.foreach_set(rgba.ravel())
    hall.encode_light(packed, str(OUT / 'cinema_screen_light.jpg'))
    lighting.pack_chair_light(detail)


def export(obj, detail, fixture):
    images = {}
    tag_counter(fixture.data)
    for i,key in enumerate(room.mats):
        obj.data.materials[i] = hall.hall_export_material(key, images, FINISH[key][1])
    for i,key in enumerate(fixtures.mats):
        fixture.data.materials[i] = hall.unlit_material(key, FIX[key])
    palette = images['VhsPalette']
    detail.data.materials.clear()
    detail.data.materials.append(hall.unlit_material("SeatDualProps", image=palette, uv="Swatch", color_attribute="DualLight"))
    for poly in detail.data.polygons:
        poly.material_index = 0
    path = OUT / 'cinema.glb'
    for actor in list(bpy.context.scene.objects):
        if actor.type in ('LIGHT', 'CAMERA'):
            bpy.data.objects.remove(actor, do_unlink=True)
    bpy.ops.export_scene.gltf(filepath=str(path), export_format="GLB", export_texcoords=True, export_normals=False,
                              export_tangents=False, export_materials='EXPORT', export_image_format='JPEG',
                              export_image_quality=96, export_vertex_color='NAME', export_vertex_color_name='DualLight',
                              export_cameras=False, export_lights=False, export_animations=False, export_yup=True)
    raw = bytearray(path.read_bytes())
    header_end = 20 + struct.unpack_from("<I", raw, 12)[0]
    doc = json.loads(raw[20:header_end])
    meshes = {item['name']:item['primitives'] for item in doc['meshes']}
    assert all(key in meshes for key in ['Hall','Seats_Props','Fixtures','ArtLeft','ArtRight'])
    assert all('TEXCOORD_1' in p['attributes'] for p in meshes['Hall'])
    assert all('TEXCOORD_0' in p['attributes'] for key in ['ArtLeft','ArtRight'] for p in meshes[key])
    vfd, = [p for p in meshes['Fixtures'] if doc['materials'][p['material']]['name'].split('.')[0] == 'Vfd']
    assert 'TEXCOORD_0' in vfd['attributes']
    assert len(meshes['Seats_Props'])==1
    assert set(['COLOR_0','TEXCOORD_0','TEXCOORD_1','TEXCOORD_2','TEXCOORD_3']) <= meshes['Seats_Props'][0]['attributes'].keys()
    primitives = [p for items in meshes.values() for p in items]
    tris = sum(doc['accessors'][p['indices']]['count']//3 for p in primitives)
    assert tris < 80000 and len(primitives) < 32
    pack_clock(doc, memoryview(raw)[header_end + 8:])
    path.write_bytes(raw)
    print("VHS_ROOM_EXPORTED", len(raw), "bytes", tris, "triangles", len(primitives), "surfaces", flush=True)


def preview(scene):
    camera = bpy.data.objects.new("Review", bpy.data.cameras.new("Review"))
    bpy.context.collection.objects.link(camera)
    scene.camera = camera
    camera.data.lens = 20
    scene.cycles.use_denoising = True
    scene.cycles.samples = 12
    scene.render.resolution_percentage = 100
    scene.render.resolution_x = 1320
    scene.render.resolution_y = 928
    for name, pos, target in [
        ("seat", EYE, (0,1.2,0)),
        ("reverse", (1.2,1.37,.23), (-.05,.87,2.00)),
    ]:
        camera.location = hall.G(*pos)
        camera.rotation_euler = (hall.G(*target)-camera.location).to_track_quat('-Z','Y').to_euler()
        scene.render.filepath = str(OUT / (name+".png"))
        bpy.ops.render.render(write_still=True)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--samples', type=int, default=160)
    parser.add_argument('--atlas', type=int, default=2048)
    parser.add_argument('--preview', action='store_true')
    parser.add_argument('--install', action='store_true')
    args = parser.parse_args(sys.argv[sys.argv.index('--')+1:] if '--' in sys.argv else [])
    OUT.mkdir(exist_ok=True, parents=True)
    (OUT / 'manifest.json').write_text(json.dumps(manifest(),indent=2)+'\n', encoding='utf-8')
    bpy.ops.wm.read_factory_settings(use_empty=True)
    scene = bpy.context.scene
    hall.setup_cycles(args.samples)
    scene.cycles.seed = 1989
    scene.view_settings.view_transform = "Standard"
    scene.view_settings.look = "None"
    for builder in [shell, art_prints, picture_set, cabinets, chair, coffee_table, flask, lamps, entrance, plant]:
        builder()
    detail = details()
    obj = architecture()
    fixture = fixtures.to_object({k:hall._principled(k,(.002,.002,.002)) for k in FIX})
    house, zones = lights()
    if args.preview:
        for i,key in enumerate(fixtures.mats):
            fixture.data.materials[i] = hall._emitter(key,FIX[key],1.0)
        preview(scene)
        return
    bake(obj,detail,house,zones,args.atlas)
    export(obj,detail,fixture)
    if args.install:
        DEST.mkdir(exist_ok=True, parents=True)
        for filename in ["manifest.json", "cinema.glb"]:
            shutil.copyfile(OUT / filename, DEST / filename)
        install_light_maps(OUT, DEST)


if __name__ == "__main__":
    main()
