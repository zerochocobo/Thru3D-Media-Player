"""Build the single-seat cassette room and its navigation in Godot metres.

blender --background --factory-startup --python-exit-code 1 \
  --python tools/cinema/build_vhs_room.py -- --samples 160 --atlas 2048 [--out build/vhs-real/room]
Stages only to build/output/cinema-vhs (or --out). Use --install after checking a bake.
The two wall prints remain independent UV quads. The player supplies their images.

Everything within reach (table, television front, recorder, lamp, flask, plant, joinery) is modelled
densely in vhs_real/ and printed onto two atlases by vhs_real/bake.py; this file only places the
light counterparts. They are printed again when missing, or with --props.
"""
import argparse
import json
import math
import shutil
import struct
import subprocess
import sys
from pathlib import Path

import bmesh
import bpy
import numpy as np
from mathutils import Matrix, Vector
from mathutils.bvhtree import BVHTree
from mathutils.kdtree import KDTree

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
sys.path.insert(0, str(HERE))
import build_hall as hall
import build_full_lighting as lighting
import build_sample as study
import lounge_seat as seats
import near_chair
from light_atlas import install_light_maps, place

OUT = ROOT / "build/output/cinema-vhs"
DEST = ROOT / "app/godot/environments/vhs_cinema"
REAL = ROOT / "build/vhs-real"          # printed atlases and shipping meshes from vhs_real/bake.py
EYE = [0.0, 1.12, 1.95]
WIDTH = 1.00
HEIGHT = .75
WALL = 1.84
FRONT = -.95
REAR = 3.35
TOP = 2.42
X_LIMIT = WALL-.08
Z_LIMIT = REAR-.08
PI = math.pi
SPEAKER_X = .603
SPEAKER_Y = 1.165
ART_X = 1.39
ART_Y = 1.78
ART_Z = -.87
DECK = .70
CLOCK_Y = 2.083
# How far the chair stands behind the eyes: the head clears the headrest and can lean back.
SEAT_LINE = .20


# Range of the television light map; see SCREEN_LIGHT_SCALE in build_full_lighting.py.
SCREEN_LIGHT_SCALE = .6


def manifest():
    seat = dict(id="A01", label="A01", row=1, column=1, eye_position=EYE, yaw=0.0,
                exit_position=[-1.10, 0, 2.15])
    volumes = [
        ("wall_front", (-WALL, 0, FRONT-.1), (WALL, TOP, -.72)),
        ("wall_rear", (-WALL, 0, Z_LIMIT), (WALL, TOP, REAR+.1)),
        ("wall_left", (-WALL-.1, 0, FRONT), (-X_LIMIT, TOP, REAR)),
        ("wall_right", (X_LIMIT, 0, FRONT), (WALL+.1, TOP, REAR)),
        # The rear passage includes the 3.00 m navigation row. Keep the knob
        # on the outer edge of the frame, clear of the turn behind the chair.
        ("door", (-1.72,0,REAR-.125), (-.62,2.17,REAR)),
        ("door_handle", (-1.60,.85,REAR-.185), (-1.51,1.04,REAR)),
        ("console", (-.88, 0, -.86), (.88, 1.63, .12)),
        ("plant", (-1.72, 0, -.31), (-1.13, 1.42, .28)),
        ("lamp", (.91, 0, -.82), (1.78, 1.36, .03)),
        ("curtain", (WALL-.16, 0, .36), (WALL, 2.24, 2.08)),
        ("table", (-.52, 0, .73), (.52, .61, 1.24)),
        ("seat_A01_base", (-.59, 0, 1.76), (.59, .66, 2.52)),
        # Stops below the seated head, or nobody could sit here (can_select_seat).
        ("seat_A01_back", (-.36, .54, 2.30), (.36, 1.00, 2.54)),
    ]
    return dict(schema_version=1, id="vhs_cinema", name="Video Lounge", units="metres",
                source_version=1, model="cinema.glb", screen_light_scale=SCREEN_LIGHT_SCALE,
                screen=dict(position=[0, EYE[1], 0], width=WIDTH, height=HEIGHT, aspect_ratio=4/3, yaw=0.0),
                room=dict(width=WALL*2, depth=REAR-FRONT, height=TOP),
                seats=[seat], default_seat=seat["id"], spawn=dict(seat_id=seat["id"], eye_position=EYE, yaw=0.0),
                walkable=[dict(id="floor", min=[-X_LIMIT, 0, -.72], max=[X_LIMIT, 0, Z_LIMIT], height=0.0)],
                colliders=[dict(id=k, min=lo, max=hi) for k, lo, hi in volumes],
                design=dict(row_count=1, seats_per_row=1, row_pitch=1.8, row_riser=0.0, seat_pitch=1.06,
                            room_front=FRONT, room_back=REAR, room_half_width=WALL, ceiling_rear=TOP,
                            screen_bottom=EYE[1]-HEIGHT/2, seated_eye_height=EYE[1], first_row_z=EYE[2],
                            seat_front=.43, seat_rear=.43, seat_back_top=1.09, seat_line_from_eye=SEAT_LINE,
                            reference="Single-chair cassette room",
                            tv_speakers=[[x, SPEAKER_Y, .01] for x in (-SPEAKER_X, SPEAKER_X)]))


# Base finishes use the same CC0 scans and two-UV shader as Grand Cinema.
# Small props and trim get their own vertex irradiance, so tiny keys and seams
# cannot bleed across a 2K architecture bake. See build_full_lighting.py.
FINISH = {
    'Walnut': ('wood_walnut', (.98, .74, .53)),
    'DarkWood': ('wood_walnut', (.42, .33, .26)),
    'Plaster': ('VhsPaper', (.73, .62, .44)),
    'Ceiling': ('VhsPaint', (.98, .92, .78)),
    'Metal': ('metal_brushed', (.22, .235, .25)),
    'Slate': ('metal_brushed', (.48, .495, .51)),
    'Veneer': ('wood_walnut', (.68, .55, .48)),
    'Cord': ('wall_fabric', (.42, .58, .61)),
    'Rug': ('VhsRug', (.40, .235, .115)),
    'Drape': ('VhsPaint', (.40, .125, .085)),
}
# Linear colours. The opal pendant and both pleats follow the house dimmer.
FIX = {
    "Masking": (0, 0, 0), "Sconce": (.93, .60, .31),
    "Paper": (.33, .133, .049), "PaperDark": (.242, .085, .026),
    "Vfd": (.014, .135, .098), "Standby": (.39, .019, .006),
}

room = hall.Builder("Hall")
fixtures = hall.Builder("Fixtures")
counter_uv = {}


def group(key):
    if key in FIX:
        return fixtures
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
        # Small painted cornice with two reveals, continuous around all walls.
        for drop, h, d in [(.098,.019,.018), (.061,.05,.03), (.018,.035,.072)]:
            box("Ceiling", (0,TOP-drop,middle+sign*(depth-d)/2), (width,h,d))
            box("Ceiling", (sign*(WALL-d/2),TOP-drop,middle), (d,h,depth-2*d))
    # The rug's plain field. Its woven border is printed (vhs_real/trim.py).
    box("Rug", (0, .00425, 1.82), (2.46, .0085, 2.71), "+y")


def art_prints():
    for sign, name in [(-1, "ArtLeft"), (1, "ArtRight")]:
        x = sign*ART_X
        box("DarkWood", (x, ART_Y, -.918), (.703, .983, .059))
        # A continuous linen mat is visible if the viewer removes the print.
        box("Ceiling", (x, ART_Y, -.88), (.648, .927, .01), "+z")
        picture = hall.Builder(name)
        picture.poly([(x-.28, ART_Y-.42, ART_Z), (x+.28, ART_Y-.42, ART_Z),
                      (x+.28, ART_Y+.42, ART_Z), (x-.28, ART_Y+.42, ART_Z)], name)
        art = picture.to_object({name: hall.unlit_material(name, (.21, .138, .066))})
        uv = art.data.uv_layers.new(name='Print')
        for loop in art.data.loops:
            pt = art.data.vertices[loop.vertex_index].co
            uv.data[loop.index].uv = ((pt.x-x)/.56+.5, (pt.z-ART_Y)/.84+.5)


def picture_set():
    # The renderer places the actual picture 35 mm proud of the anchor.
    # Keep the inner trim slightly below it, with a black backing behind.
    box("Masking", (0, 1.12, -.006), (1.047, .79, .010), "+z")
    round_box("Walnut", (0, 1.102, -.37), (1.41, .996, .68), .036)
    # Tuning needle behind its own glass; the rest of the front is printed.
    box("Standby", (.012, .672, -.0016), (.0021, .030, .0010))


def counter(x, y, z):
    # HH:MM:SS on smoked glass. Each pair is one 14-bit mask. Record
    # (pair, bit) by vertex because the fixture builder welds and reorders.
    tip, edge, half = .0053, .00425, .0011
    face = [(-tip,0), (-edge,-half), (edge,-half), (tip,0), (edge,half), (-edge,half)]
    for i, offset in enumerate([-.066, -.045, -.0105, .0105, .045, .066]):
        for bit, (dx, dy) in enumerate([(0,2), (1,1), (1,-1), (0,-2), (-1,-1), (-1,1), (0,0)]):
            cx, cy = offset + dx*.006, y + dy*.006
            fixtures.poly([(x+(cx-v)*DECK, cy+u, z) if dx else (x+(cx+u)*DECK, cy+v, z) for u,v in face], "Vfd")
            for vertex in fixtures.verts[-len(face):]:
                counter_uv[tuple(vertex)] = (i//2, bit + 7*(i%2))
    for dx in [-.02775, .02775]:
        for dy in [-.0045, .0045]:
            box("Vfd", (x+dx*DECK, y+dy, z-.0005), (.0025*DECK, .0025, .001), faces="+z")


def tag_counter(mesh):
    uv = mesh.uv_layers.new(name="Segments", do_init=False)
    for loop in mesh.loops:
        # 3 identifies the separators and status bars. Blender flips V on export.
        pair, bit = counter_uv.get(tuple(mesh.vertices[loop.vertex_index].co), (3, 0))
        uv.data[loop.index].uv = (pair, 1 - bit)


def cabinets():
    """The bench's carcase. Its boards' front edges, doors and pulls, everything standing on it and
    the lamp table are printed (vhs_real/furniture.py, deck.py)."""
    for side in (-1, 1):
        box("DarkWood", (.801*side, .31, -.351), (.046, .400, .775))
        box("Walnut", (.443*side, .31, -.351), (.031, .400, .775))
        for z in (-.597, -.047):
            pipe("DarkWood", (side*.71, .002, z), (side*.71, .062, z), .040, 12, .047)
    for y, h in ((.0845, .050), (.5345, .050)):
        box("Walnut", (0, y, -.382), (1.692, h, .724), "+x-x+y-y")
    box("DarkWood", (0, .310, -.716), (1.604, .400, .032))
    box("Walnut", (0, .304, -.347), (.855, .037, .794), "+y-y")
    counter(.164*DECK, .445, .1602)
    for i in range(5):
        box("Vfd" if i < 4 else "Standby", (.0014, .418+i*.011, .1593), (.0140, .0056, .0010), "+z+y-y+x-x")


def chair(folder):
    """The halls' lounge chair in this room's own leather, with a console on either side."""
    # Its own scratch folder: the giant hall's bake may be running beside this one.
    lighting.OUT = OUT
    path = lighting.bake_albedo('vhs', folder)
    material = lighting.chair_material(path)
    # One chair in arm's reach: the finely built one.
    seat = lighting.chair_source('Seats_A01', 'vhs', 2, material)
    end = lighting.chair_source('End', 'vhs', 2, material, True)
    end.location.x = seats.PITCH / 2
    hall.select_only(end)
    bpy.ops.object.transform_apply(location=True, rotation=False, scale=False)
    hall.select_only(seat, end)
    bpy.context.view_layer.objects.active = seat
    bpy.ops.object.join()
    seat.name = seat.data.name = 'Seats_A01'
    seat.location = hall.G(0, 0, EYE[2] + SEAT_LINE)
    lighting.install_detail('vhs', folder, OUT / 'cinema_seat_detail.png')
    return seat, path


DRAPE_ROWS = (2.13, 2.07, 1.72, 1.38, .62, .285, .267, .263, .259, .241, .176, .171)
# The hem: a stitched groove with the turned-up cloth a little fuller below it, and its rounded fold.
# A row close above and below the groove keeps its tilt from shading the cloth on either side.
# How far each of these rows stands back, and how much more of the light map the narrow ones get.
DRAPE_BACK = {7: .0038, 8: -.0018, 9: -.0018, 10: -.0018, 11: .0030}
DRAPE_WIDE = {7: 4.0, 8: 4.0, 11: 2.5}
DRAPE = {}          # (column, row): point


def curtain():
    """A pair of lined curtains drawn along the right wall, below a walnut pelmet: narrow gathers under
    the heading tape that open into round folds, no two alike, and one edge lying over the other."""
    a, b, n = .42, 2.02, 216
    x = WALL - .070     # hangs clear of the dado rail
    folds = 13.5
    def point(i, k):
        t, high = i / n, DRAPE_ROWS[k]
        fall = min(1, (2.13 - high) / .75)
        ease = fall * fall * (3 - 2*fall)
        turn = 2*PI*(t*folds + .21*math.sin(2*PI*t*2.3 + .4) + .13*math.sin(2*PI*t*5.1 + 1.7) + .05*(1-high/2.13)*math.sin(2*PI*t*7.7 + 2))
        full = .78 + .20*math.sin(2*PI*t*3.7 + 2.1) + .16*math.sin(2*PI*t*6.3 + .9)      # some folds hang deeper
        deep = (.022 + .044*ease) * (full if high < 2 else 1)
        round_ = (.5 + .5*math.sin(turn)) ** .85
        # Round backs and steep sides: cloth folds in tubes, not in a wave.
        along = -.0088*ease*full*math.sin(2*turn)
        gather = .30*(1-ease)*.022*math.sin(2*turn + 1.1)
        over = .020 if i > n//2 else 0      # the right-hand curtain laps over the left one
        z = a + (b-a)*t + along + (0 if i in (0, n) else .006*(1-high/2.13)*math.sin(2*PI*t*4.3))
        hem = .005*math.sin(2*PI*t*4.1) if high < .3 else 0
        return (x - .008 - deep*round_ - gather - over + DRAPE_BACK.get(k, 0), high + hem, z)
    DRAPE.update({(i, k): point(i, k) for i in range(n+1) for k in range(len(DRAPE_ROWS))})
    for i in range(n):
        for k in range(len(DRAPE_ROWS)-1):
            room.poly([DRAPE[q] for q in ((i,k+1), (i+1,k+1), (i+1,k), (i,k))], 'Drape')
    round_box('Walnut', (WALL-.077, 2.165, (a+b)/2), (.15, .13, b-a+.12), .010, 2)


def lamps():
    """What glows: the pleated paper shade and the opal bowl. Their fittings are printed."""
    x, z = 1.254, -.279
    # Knife pleats, each a broad lit face and a narrow one turned away.
    n = 96
    def shade(i, up):
        k, second = divmod(i, 2)
        a = 2*PI*(k + (.62 if second else 0))/n
        r = (.1385 if up else .2155) - (0 if second else .0065 if up else .0085)
        return (x+r*math.cos(a), 1.30 if up else 1.016, z+r*math.sin(a))
    for i in range(2*n):
        fixtures.poly([shade(i,0),shade(i,1),shade(i+1,1),shade(i+1,0)], "PaperDark" if i%2 else "Paper")
    pipe("Paper", (x,1.294,z), (x,1.296,z), .131, 48)
    # A low opal bowl drops from a short brass stem above the chair.
    # One even curve, close enough in its steps to be shaded smooth (main()).
    turns = [math.radians(a) for a in (3, 14, 25, 36, 47, 58, 69, 80, 91)]
    levels = [(2.204 - .083*math.cos(a), .273*math.sin(a)) for a in turns]
    for (y0,r0), (y1,r1) in zip(levels,levels[1:]):
        pipe("Sconce", (0,y0,1.635), (0,y1,1.635), r0, 48, r1, False)
    pipe("Sconce", (0,2.1209,1.635), (0,levels[0][0],1.635), .001, 48, levels[0][1])


def entrance():
    # Solid hinged panel door. Lock and hinges are printed (vhs_real/trim.py).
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


def make_wall_textures():
    """Original tiles: a striped wallpaper one roll wide with its butt joint, and rolled ceiling paint."""
    rng = np.random.default_rng(1989)
    size = 512
    y, x = np.indices((size, size))
    def cloud(cut):
        f = np.fft.rfft2(rng.standard_normal((size, size)))
        r = np.hypot(np.fft.fftfreq(size)[:, None], np.fft.rfftfreq(size)[None])
        v = np.fft.irfft2(f*np.exp(-(r*cut)**2), (size, size))
        return v/v.std()
    # Broad tone-on-tone stripes, each edged by a pair of fine lines, over a laid paper grain.
    t = (x/size*4) % 1
    stripe = np.where(t < .5, .024, -.020)
    lines = sum(np.exp(-((t-c)/.010)**2) for c in (.035, .465, .535, .965))
    paper = .53 + stripe - .030*lines + .010*cloud(3) + .006*cloud(40) + .006*np.sin(2*PI*y/4)
    joint = np.minimum(x, size-1-x)
    paper *= 1 - .20*np.exp(-(joint/.8)**2) + .05*np.exp(-((joint-3)/1.6)**2)
    paint = .53 + .011*cloud(5) + .009*cloud(11) + .008*cloud(90)
    # Hand-knotted wool: rows of tufts, each its own shade. No clouds: on a pale field they look like damp.
    tuft = np.abs(np.sin(PI*x/size*64 + .5*cloud(20))) ** .6 * np.abs(np.sin(PI*y/size*64 + .5*cloud(21))) ** .6
    rug = .55*(.62 + .40*tuft) * (1 + .008*cloud(26) + .025*cloud(4))
    for name, value, tile in [('VhsPaper', paper, .53), ('VhsPaint', paint, .62), ('VhsRug', rug, .50)]:
        data = np.ones((size, size, 4), dtype=np.float32)
        data[:, :, :3] = np.clip(value, .1, .9)[:, :, None]
        image = bpy.data.images.new(name, size, size, alpha=False, float_buffer=True)
        image.pixels.foreach_set(data.ravel())
        path = OUT / (name.replace('Vhs', 'vhs_').lower() + '.jpg')
        image.filepath_raw = str(path)
        image.file_format = 'JPEG'
        image.save(quality=94)
        hall.TEXTURES[name] = {'file': str(path), 'tile_metres': tile}


def architecture():
    make_wall_textures()
    surfaces = {}
    for key, (scan, tint) in FINISH.items():
        hall.HALL_FINISH[key] = (scan, 1.)
        mat = hall._principled(key, tint, .54 if "Wood" in key else .91)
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
    # Furniture veneer is finer than the wall boards this scan was made for, and the
    # wainscot's grain runs up its boards, not along the wall.
    tiles, names = obj.data.uv_layers['Tile'].data, [m.name.split('.')[0] for m in obj.data.materials]
    for face in obj.data.polygons:
        key = names[face.material_index]
        if key not in ('Walnut', 'DarkWood', 'Veneer'): continue
        points = [obj.data.vertices[i].co for i in face.vertices]
        run = max(max(p[k] for p in points) - min(p[k] for p in points) for k in (0, 1))
        wall = key == 'Veneer' and abs(face.normal.z) < .1 and run > 1.5
        for loop in face.loop_indices:
            co = obj.data.vertices[obj.data.loops[loop].vertex_index].co
            tiles[loop].uv = (co.z*1.1, (co.x+co.y)*1.1) if wall else tiles[loop].uv*1.9
    obj.data.uv_layers.active = obj.data.uv_layers.new(name='Bake')
    hall.select_only(obj)
    bpy.ops.object.mode_set(mode='EDIT')
    bpy.ops.mesh.select_all(action='SELECT')
    bpy.ops.uv.smart_project(angle_limit=math.radians(58), island_margin=.0007, area_weight=.2)
    bpy.ops.object.mode_set(mode='OBJECT')
    unroll_curtain(obj.data, [face for face in obj.data.polygons if names[face.material_index] == 'Drape'])
    bpy.ops.object.mode_set(mode='EDIT')
    bpy.ops.mesh.select_all(action='SELECT')
    bpy.ops.uv.pack_islands(rotate=True, margin_method="FRACTION", margin=.0018, shape_method="AABB")
    bpy.ops.object.mode_set(mode='OBJECT')
    return obj


def unroll_curtain(mesh, faces):
    """One continuous sheet whose folds run straight up the atlas. Slanting across its columns, or
    split into slivers a texel or two wide, their shadows start and stop halfway down the cloth."""
    light, points = mesh.uv_layers['Bake'].data, mesh.vertices
    flat = lambda face: [light[i].uv for i in face.loop_indices]
    def area(p): return abs(sum(p[i].x*p[i-1].y - p[i-1].x*p[i].y for i in range(len(p)))) / 2
    others = [f for f in mesh.polygons if f.area > .05]
    density = float(np.median([math.sqrt(area(flat(f))/f.area) for f in others])) * 1.45
    # Along a row the points go by their column, not by place: folds overhang.
    grid, keys = KDTree(len(DRAPE)), list(DRAPE)
    for k, key in enumerate(keys): grid.insert(hall.G(*DRAPE[key]), k)
    grid.balance()
    columns = max(i for i, _ in keys) + 1
    run = np.zeros(columns)
    for i in range(1, columns):
        run[i] = run[i-1] + max(math.dist(DRAPE[i, k], DRAPE[i-1, k]) for k in range(len(DRAPE_ROWS)))
    drop = [0.0]
    for k in range(1, len(DRAPE_ROWS)):
        drop.append(drop[-1] - (DRAPE_ROWS[k-1] - DRAPE_ROWS[k])*DRAPE_WIDE.get(k, 1))
    place_ = {i: keys[grid.find(points[i].co)[1]] for f in faces for i in f.vertices}
    for face in faces:
        face.use_smooth = True
        for loop, i in zip(face.loop_indices, face.vertices):
            light[loop].uv = (float(run[place_[i][0]])*density, drop[place_[i][1]]*density)


def furnishings(again):
    """The printed things as one object with a material per atlas; UVs, creases and the numbers of
    the clock's hands come from vhs_real/bake.py."""
    maps = ["cinema_%s_%s" % (k, f) for k in ("props", "furniture") for f in ("color.jpg", "detail.png")]
    if again or not all((REAL / f).exists() for f in maps + ["props.blend"]):
        subprocess.run([bpy.app.binary_path, "-b", "--factory-startup", "--python-exit-code", "1", "-P", str(HERE / "vhs_real/bake.py")], check=True)
    OUT.mkdir(parents=True, exist_ok=True)
    with bpy.data.libraries.load(str(REAL / "props.blend")) as (there, here):
        here.objects = ["Props", "Furniture"]
    for obj, key in zip(here.objects, ("props", "furniture")):
        bpy.context.scene.collection.objects.link(obj)
        obj.hide_render = False
        for name in ("color.jpg", "detail.png"):
            shutil.copyfile(REAL / ("cinema_%s_%s" % (key, name)), OUT / ("cinema_%s_%s" % (key, name)))
        # Godot names an extracted picture <model>_<picture>, so inside the model it is props_color.
        shutil.copyfile(REAL / ("cinema_%s_color.jpg" % key), OUT / (key + "_color.jpg"))
        mat = hall._principled("Printed_" + key, (.5, .5, .5))
        tex = mat.node_tree.nodes.new("ShaderNodeTexImage")
        tex.image = bpy.data.images.load(str(OUT / (key + "_color.jpg")), check_existing=True)
        mat.node_tree.links.new(tex.outputs["Color"], mat.node_tree.nodes["Principled BSDF"].inputs["Base Color"])
        obj.data.materials.clear()
        obj.data.materials.append(mat)
    first, second = here.objects
    hall.select_only(first, second)
    bpy.context.view_layer.objects.active = first
    bpy.ops.object.join()
    first.name = first.data.name = "Seats_Props"
    turn_hands(first.data, 1)
    return first


def turn_hands(mesh, way):
    """The hands are drawn pointing at twelve. For the light they stand apart, clear of each other's shadow,
    and well in front of the face: the player turns them, but their shadows would stay behind."""
    hand = mesh.attributes["Hand"].data
    for v in mesh.vertices:
        k = round(hand[v.index].value)
        if k:
            turn = Matrix.Rotation(way * (0, 1.1, -.9, 2.6)[k], 3, "Y")
            pivot = Vector((0, 0, CLOCK_Y))
            out = Vector((0, -.30, 0))      # into the room
            v.co = pivot + (turn @ (v.co - pivot) + out if way > 0 else turn @ (v.co - pivot - out))
    mesh.update()


def neighbours(mesh):
    edges = np.empty(len(mesh.edges)*2, np.int32)
    mesh.edges.foreach_get("vertices", edges)
    return edges.reshape(-1, 2)


def covered(obj, walls, fixture):
    """Vertices with something standing on them: inside another printed thing, or flat against it.
    Under the belly of a dish counts as well: the few dark points there would draw a black box, and
    the soft shadow round a dish is already in the picture of the table top."""
    trees = []
    for item in [obj, walls, fixture]:
        points = [item.matrix_world @ v.co for v in item.data.vertices]
        names = [m.name.split(".")[0] for m in item.data.materials]
        # Of the glowing things only the recorder's bars and digits lie on something; a shade stands open.
        faces = [tuple(p.vertices) for p in item.data.polygons if item is not fixture or names[p.material_index] in ("Vfd", "Standby")]
        trees.append(BVHTree.FromPolygons(points, faces))
    hidden = np.zeros(len(obj.data.vertices), bool)
    for v in obj.data.vertices:
        start = v.co + v.normal*.0006
        reach = .016 if v.normal.z > .95 else .0015
        for tree in trees:
            _, normal, _, away = tree.ray_cast(start, v.normal, .12)
            if away is not None and (normal.dot(v.normal) > 0 or away < reach):
                hidden[v.index] = True
    return hidden


def settle(obj, mode, hidden, pairs):
    """Vertices under things take the light beside them, or a black patch would spread out from below.
    Paper and leaves pass some light through to their other side."""
    mesh = obj.data
    attr = mesh.color_attributes["Irradiance_" + mode].data
    light = np.empty(len(attr)*4, np.float32)
    attr.foreach_get("color", light)
    light = light.reshape(-1, 4)
    edges = neighbours(mesh)
    edges = np.concatenate([edges, edges[:, ::-1]])
    known = ~hidden
    for _ in range(60):
        use = edges[known[edges[:, 1]] & ~known[edges[:, 0]]]
        if not len(use): break
        total, count = np.zeros_like(light), np.zeros(len(light))
        np.add.at(total, use[:, 0], light[use[:, 1]])
        np.add.at(count, use[:, 0], 1)
        fresh = count > 0
        light[fresh] = total[fresh]/count[fresh, None]
        known |= fresh
    if len(pairs):
        a, b, share = pairs[:, 0].astype(int), pairs[:, 1].astype(int), pairs[:, 2:]
        light[a] = light[a]*(1-share) + light[b]*share
        # In crumpled white paper it also wanders on from fold to fold, which leaves no grey sides.
        light[a] *= np.where(share > .4, 1.45, 1)
    # A dial or a sheet of film has few points, and a small shadow on one of them would run out in a star.
    passes = np.empty(len(light), np.float32)
    mesh.attributes["Even"].data.foreach_get("value", passes)
    where = np.empty(len(light)*3, np.float32)
    mesh.vertices.foreach_get("co", where)
    # The two ends of a dial's ring lie on each other, and so do the sides of a sheet, which keep their own light.
    where = np.c_[np.round(where.reshape(-1, 3), 5), np.where(passes > 50, 0, np.arange(len(light)))]
    _, same = np.unique(where, axis=0, return_inverse=True)
    same = same.ravel()
    for k in range(int(passes.max())):
        use = edges[(passes[edges[:, 0]] > k) & (passes[edges[:, 1]] > k)]
        total, count = np.zeros_like(light), np.zeros(len(light))
        np.add.at(total, use[:, 0], light[use[:, 1]])
        np.add.at(count, use[:, 0], 1)
        go = count > 0
        light[go] = light[go]*.5 + total[go]/count[go, None]*.5
        light = np.stack([np.bincount(same, light[:, c])/np.bincount(same) for c in range(4)], 1)[same].astype(np.float32)
    attr.foreach_set("color", light.ravel())


def level(mesh):
    """Points on top of each other share their light, or a seam shows as a line (as near_chair.py does)."""
    where = np.empty(len(mesh.vertices)*3, np.float32)
    mesh.vertices.foreach_get("co", where)
    _, same = np.unique(np.round(where.reshape(-1, 3), 5), axis=0, return_inverse=True)
    same = same.ravel()
    for attr in mesh.color_attributes:
        light = np.empty(len(same)*4, np.float32)
        attr.data.foreach_get("color", light)
        light = light.reshape(-1, 4)
        mean = np.stack([np.bincount(same, light[:, k])/np.bincount(same) for k in range(4)], 1)
        attr.data.foreach_set("color", mean[same].astype(np.float32).ravel())


def through(mesh):
    """Front and back vertex of every thin sheet, with the share of light that crosses it."""
    thin = np.empty(len(mesh.vertices), np.float32)
    mesh.attributes["Thin"].data.foreach_get("value", thin)
    ids = np.flatnonzero(thin > 0)
    tree = KDTree(len(ids))
    for i in ids: tree.insert(mesh.vertices[i].co, i)
    tree.balance()
    pairs = []
    for i in ids:
        v = mesh.vertices[i]
        for _, j, _ in tree.find_range(v.co, .003):
            if mesh.vertices[j].normal.dot(v.normal) < -.5:
                pairs.append((i, j, thin[i]))
                break
    return np.array(pairs).reshape(-1, 3)


def lights():
    defs = [
        # name, location, target, width, height, colour, on/off power
        ("Pendant", (0,2.092,1.635), (0,0,1.4), .56,.56,(1,.82,.65), 58,0),
        ("Lamp up", (1.254,1.33,-.279), (1.49,2.32,-.73), .22,.19,(1,.48,.19), 12,0),
        ("Lamp down", (1.254,1.009,-.279), (1.30,.66,-.275), .27,.27,(1,.53,.24), 6,0),
        ("Lamp side", (1.036,1.108,-.28), (-.56,1.03,.137), .23,.22,(1,.47,.23), 4,0),
        ("Ceiling bounce", (0,2.31,1.635), (0,2.405,1.635), .74,.74,(1,.89,.74), 3.4,0),
        ("Pendant spill", (0,2.09,1.56), (1.4,1.6,.66), .5,.34,(1,.93,.85), 10,0),
        # What rug and walls return under the coffee table: enough to see that the shelf is a board.
        ("Under table", (0,.30,1.0), (0,.14,1.0), .80,.30,(1,.80,.60), .5,0),
        # What the pale back wall returns to the chair's own back.
        ("Wall bounce", (0,1.05,3.26), (0,.35,2.15), 2.2,1.2,(1,.84,.66), 7,0),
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


def surroundings(fixture):
    """The lit room from the seat, for the reflections in everything within reach."""
    # The lamps are area lights hung in front of their shades: show the shades instead.
    lamps = [o for o in bpy.context.scene.objects if o.type == 'LIGHT']
    for lamp in lamps: lamp.visible_camera = False
    keep = list(fixture.data.materials)
    for i, key in enumerate(fixtures.mats):
        fixture.data.materials[i] = hall._emitter('Mirror_' + key, FIX[key], {'Sconce': 16.0, 'Paper': 5.0, 'PaperDark': 5.0}.get(key, 1.0))
    near_chair.bake_surroundings(hall.G(*EYE), OUT / 'cinema_surroundings.png')
    for i, mat in enumerate(keep): fixture.data.materials[i] = mat
    for lamp in lamps: lamp.visible_camera = True


def bake(obj, details, house, zones, atlas, fixture):
    hall.LIGHT_SCALE = lighting.LIGHT_SCALE
    channels = []
    printed = details[0]
    hidden, pairs = covered(printed, obj, fixture), through(printed.data)
    print('VHS_COVERED', int(hidden.sum()), 'of', len(hidden), 'vertices;', len(pairs), 'on thin sheets', flush=True)
    samples = bpy.context.scene.cycles.samples
    for i, mode in enumerate(['on','off','zone0','zone1','zone2']):
        size = atlas if i < 2 else atlas//2
        for lamp, on, off in house:
            lamp.data.energy = on if i==0 else off if i==1 else 0
        for index, lamp in enumerate(zones):
            lamp.data.energy = 8.0 if i==index+2 else 0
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
        # A vertex has no neighbours to average with, and there are few of them: spend rays here.
        bpy.context.scene.cycles.samples = samples * 7
        lighting.bake_chairs(details, [], mode)
        bpy.context.scene.cycles.samples = samples
        settle(printed, mode, hidden, pairs)
        if mode == 'on': surroundings(fixture)
    packed = bpy.data.images.new("VhsScreen", size, size, alpha=False, float_buffer=True)
    rgba = np.ones((size,size,4), np.float32)
    rgba[:,:,:3] = np.stack(channels, axis=-1)
    packed.pixels.foreach_set(rgba.ravel())
    hall.LIGHT_SCALE = SCREEN_LIGHT_SCALE
    hall.encode_light(packed, str(OUT / 'cinema_screen_light.jpg'))
    hall.LIGHT_SCALE = lighting.LIGHT_SCALE
    turn_hands(printed.data, -1)
    # The number of a clock hand travels in the light's spare component (cinema_near_props.gdshader).
    hand = np.empty(len(printed.data.vertices), np.float32)
    printed.data.attributes['Hand'].data.foreach_get('value', hand)
    printed.data.attributes.new('Slot', 'FLOAT', 'POINT').data.foreach_set('value', hand)
    for name in ('Hand', 'Thin', 'Even'): printed.data.attributes.remove(printed.data.attributes[name])
    # On the chair the same component says how finely each part is drawn on the maps (cinema_near_seat.gdshader).
    leather = details[1].data
    fine = np.empty(len(leather.vertices), np.float32)
    leather.attributes['Mirrored'].data.foreach_get('value', fine)
    leather.attributes.new('Slot', 'FLOAT', 'POINT').data.foreach_set('value', fine)
    leather.attributes.remove(leather.attributes['Mirrored'])
    level(leather)
    for item in details: lighting.pack_chair_light(item)


def export(obj, detail, fixture, seat, albedo):
    images = {}
    tag_counter(fixture.data)
    for i,key in enumerate(room.mats):
        obj.data.materials[i] = hall.hall_export_material(key, images, FINISH[key][1])
    for i,key in enumerate(fixtures.mats):
        fixture.data.materials[i] = hall.unlit_material(key, FIX[key])
    leather = bpy.data.images.load(str(albedo), check_existing=False)
    seat.data.materials.clear()
    seat.data.materials.append(hall.unlit_material("SeatDual", image=leather, uv=seats.UV_NAME, color_attribute="DualLight"))
    for poly in seat.data.polygons:
        poly.material_index = 0
    for i, (key, name) in enumerate((("props", "SeatDualProps"), ("furniture", "SeatDualFurniture"))):
        picture = bpy.data.images.load(str(OUT / (key + "_color.jpg")), check_existing=True)
        detail.data.materials[i] = hall.unlit_material(name, image=picture, uv="Atlas", color_attribute="DualLight")
    path = OUT / 'cinema.glb'
    for actor in list(bpy.context.scene.objects):
        if actor.type in ('LIGHT', 'CAMERA'):
            bpy.data.objects.remove(actor, do_unlink=True)
    bpy.ops.export_scene.gltf(filepath=str(path), export_format="GLB", export_texcoords=True, export_normals=True,
                              export_tangents=False, export_materials='EXPORT', export_image_format='JPEG',
                              export_image_quality=96, export_vertex_color='NAME', export_vertex_color_name='DualLight',
                              export_cameras=False, export_lights=False, export_animations=False, export_yup=True)
    raw = bytearray(path.read_bytes())
    header_end = 20 + struct.unpack_from("<I", raw, 12)[0]
    doc = json.loads(raw[20:header_end])
    meshes = {item['name']:item['primitives'] for item in doc['meshes']}
    assert all(key in meshes for key in ['Hall','Seats_Props','Seats_A01','Fixtures','ArtLeft','ArtRight'])
    assert all('TEXCOORD_1' in p['attributes'] for p in meshes['Hall'])
    assert all('TEXCOORD_0' in p['attributes'] for key in ['ArtLeft','ArtRight'] for p in meshes[key])
    vfd, = [p for p in meshes['Fixtures'] if doc['materials'][p['material']]['name'].split('.')[0] == 'Vfd']
    assert 'TEXCOORD_0' in vfd['attributes']
    names = [doc['materials'][p['material']]['name'] for p in meshes['Seats_Props']]
    assert names == ['SeatDualProps', 'SeatDualFurniture'], names
    for p in meshes['Seats_Props'] + meshes['Seats_A01']:
        assert set(['NORMAL','COLOR_0','TEXCOORD_0','TEXCOORD_1','TEXCOORD_2','TEXCOORD_3']) <= p['attributes'].keys()
    count_hands(doc, memoryview(raw)[header_end + 8:], meshes['Seats_Props'][0])
    primitives = [p for items in meshes.values() for p in items]
    size = lambda parts: sum(doc['accessors'][p['indices']]['count']//3 for p in parts)
    own = size(meshes['Seats_A01'])
    tris = size(primitives) - own
    # Without the chair, which lounge_seat.py budgets.
    assert tris < 90000 and len(primitives) < 32, (tris, len(primitives))
    print("VHS_ROOM_EXPORTED", len(raw), "bytes", tris, "triangles and", own, "in the chair,", len(primitives), "surfaces;",
          "printed", [size([p]) for p in meshes['Seats_Props']], flush=True)


def count_hands(doc, binary, primitive):
    """Hour, minute and second hand must reach the player numbered 1, 2, 3 and pointing at twelve."""
    def read(name, size):
        accessor = doc['accessors'][primitive['attributes'][name]]
        view = doc['bufferViews'][accessor['bufferView']]
        assert accessor['componentType'] == 5126 and 'byteStride' not in view
        first = view.get('byteOffset', 0) + accessor.get('byteOffset', 0)
        return np.frombuffer(binary[first:first + accessor['count']*size*4], np.float32).reshape(-1, size)
    points, spare = read('POSITION', 3), read('TEXCOORD_3', 2)[:, 1]
    for k in (1, 2, 3):
        hand = points[np.abs(spare - k) < .01]
        assert len(hand) and np.abs(hand[:, 0]).max() < .02 and hand[:, 1].max() - CLOCK_Y > .09, (k, len(hand))
    assert np.isin(np.round(spare, 2), (0, 1, 2, 3)).all()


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
        ("table", (0,1.12,1.95), (0,.41,1.00)),
        ("reverse", (1.2,1.37,.23), (-.05,.87,2.30)),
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
    parser.add_argument('--props', action='store_true', help='print the two atlases again first')
    parser.add_argument('--out', help='staging folder, relative to the repository')
    args = parser.parse_args(sys.argv[sys.argv.index('--')+1:] if '--' in sys.argv else [])
    if args.out:
        global OUT
        OUT = ROOT / args.out
    OUT.mkdir(exist_ok=True, parents=True)
    (OUT / 'manifest.json').write_text(json.dumps(manifest(),indent=2)+'\n', encoding='utf-8')
    bpy.ops.wm.read_factory_settings(use_empty=True)
    scene = bpy.context.scene
    hall.setup_cycles(args.samples)
    scene.cycles.seed = 1989
    scene.view_settings.view_transform = "Standard"
    scene.view_settings.look = "None"
    for builder in [shell, art_prints, picture_set, cabinets, curtain, lamps, entrance]:
        builder()
    detail = furnishings(args.props)
    seat, albedo = chair(lighting.chair_maps('vhs'))
    obj = architecture()
    fixture = fixtures.to_object({k:hall._principled(k,(.002,.002,.002)) for k in FIX})
    for face in fixture.data.polygons:
        face.use_smooth = fixtures.mats[face.material_index] == "Sconce"
    house, zones = lights()
    if args.preview:
        for i,key in enumerate(fixtures.mats):
            fixture.data.materials[i] = hall._emitter(key,FIX[key],1.0)
        preview(scene)
        return
    bake(obj,[detail,seat],house,zones,args.atlas,fixture)
    export(obj,detail,fixture,seat,albedo)
    if args.install:
        DEST.mkdir(exist_ok=True, parents=True)
        for filename in ["manifest.json", "cinema.glb", "cinema_seat_detail.png", "cinema_surroundings.png", "cinema_props_detail.png", "cinema_furniture_detail.png"]:
            place(OUT / filename, DEST / filename)
        install_light_maps(OUT, DEST)


if __name__ == "__main__":
    main()
