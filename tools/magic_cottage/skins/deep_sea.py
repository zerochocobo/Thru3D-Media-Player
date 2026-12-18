"""Glass pressure gallery on the edge of a submarine canyon."""
import math
import random
import sys
from pathlib import Path

import bpy
from mathutils import Matrix, Vector

sys.path.append(str(Path(__file__).resolve().parents[1]))
sys.path.append(str(Path(__file__).resolve().parent))
from skin_kit import *  # noqa: F401,F403
import deep_sea_fittings as fittings

TAU = math.tau
TO_X = Matrix.Rotation(math.pi / 2, 3, "Y")
TO_Y = Matrix.Rotation(-math.pi / 2, 3, "X")
TO_BACK = Matrix.Rotation(math.pi / 2, 3, "X")
TO_PORT = Matrix.Rotation(-math.pi / 2, 3, "Y")
UP = Matrix.Identity(3)
rng = random.Random(7)

begin((0.002, 0.010, 0.012))

plate_mat = material("Vault plate", (0.14, 0.30, 0.22))
bulkhead_mat = material("Bulkhead plate", (0.12, 0.30, 0.32))
iron_mat = material("Painted iron", (0.07, 0.11, 0.10))
brass_mat = material("Saloon brass", (0.72, 0.50, 0.18))
copper_mat = material("Steam copper", (0.62, 0.30, 0.16))
mahogany_mat = material("Mahogany", (0.40, 0.18, 0.10))
damask_mat = material("Oxblood damask", (0.46, 0.09, 0.08))
parquet_mat = material("Parquet", (0.55, 0.38, 0.22))
carpet_mat = material("Saloon carpet", (0.08, 0.26, 0.28))
border_mat = material("Carpet border", (0.55, 0.40, 0.14))
leather_mat = material("Cognac leather", (0.42, 0.18, 0.07))
flame_mat = material("Gas mantle", (1.0, 0.70, 0.32), glow=3.0)
dial_mat = material("Dial face", (0.86, 0.80, 0.62))
ink_mat = material("Dial ink", (0.05, 0.04, 0.03))
specimen_mat = material("Specimen spirit", (0.30, 0.85, 0.45), glow=1.2)
globe_mat = material("Globe ocean", (0.16, 0.34, 0.40))
land_mat = material("Globe land", (0.62, 0.52, 0.30))
parchment_mat = material("Sea chart", (0.74, 0.64, 0.44))
glass_mat = material("Port glass", (0.03, 0.07, 0.08))
shadow_mat = material("Panel shadow", (0.05, 0.02, 0.015))
books = [material("Book cloth %d" % i, c) for i, c in enumerate([(0.36, 0.08, 0.07), (0.07, 0.20, 0.16), (0.10, 0.13, 0.28), (0.42, 0.30, 0.12)])]


class Soup:
    """Small solids of one material gathered into a single mesh."""
    BOX = [(0, 1, 3, 2), (4, 6, 7, 5), (0, 4, 5, 1), (2, 3, 7, 6), (0, 2, 6, 4), (1, 5, 7, 3)]

    def __init__(self, mat):
        self.mat, self.verts, self.faces, self.smooth = mat, [], [], []

    def add(self, verts, faces, smooth=False):
        base = len(self.verts)
        self.verts += [tuple(v) for v in verts]
        self.faces += [tuple(base + i for i in f) for f in faces]
        self.smooth += [smooth] * len(faces)

    def box(self, at, size, turn=None):
        half = [s / 2 for s in size]
        pts = [Vector(((2 * i - 1) * half[0], (2 * j - 1) * half[1], (2 * k - 1) * half[2])) for i in (0, 1) for j in (0, 1) for k in (0, 1)]
        if turn:
            pts = [turn @ p for p in pts]
        mirrored = turn is not None and turn.determinant() < 0
        self.add([p + Vector(at) for p in pts], [tuple(reversed(f)) for f in self.BOX] if mirrored else self.BOX)

    def post(self, at, size, parts=5):
        """A tall box cut into storeys so baked light can change along it."""
        for k in range(parts):
            self.box((at[0], at[1], at[2] + size[2] * ((k + 0.5) / parts - 0.5)), (size[0], size[1], size[2] / parts))

    def rail(self, a, b, width, height, parts=6):
        """A straight bar between two points on the same level, cut into lengths."""
        a, b = Vector(a), Vector(b)
        along = (b - a) / parts
        turn = Matrix.Rotation(math.atan2(along.y, along.x), 3, "Z")
        for k in range(parts):
            self.box(a + along * (k + 0.5), (along.length, width, height), turn)

    def rod(self, a, b, radius, sides=8, tip=None):
        a, b = Vector(a), Vector(b)
        axis = (b - a).normalized()
        side = axis.orthogonal().normalized()
        other = axis.cross(side)
        ring = lambda c, r: [c + (side * math.cos(i * TAU / sides) + other * math.sin(i * TAU / sides)) * r for i in range(sides)]
        self.add(ring(a, radius) + ring(b, radius if tip is None else tip),
                 [(i, (i + 1) % sides, sides + (i + 1) % sides, sides + i) for i in range(sides)], True)
        self.add(ring(a, radius), [tuple(reversed(range(sides)))])
        self.add(ring(b, radius if tip is None else tip), [tuple(range(sides))])

    def run(self, points, radius, sides=6):
        for a, b in zip(points, points[1:]):
            self.rod(a, b, radius, sides)

    def spin(self, at, profile, sides=12, turn=UP):
        """Lathe an upward (radius, height) profile about Z, then turn the axis and place it."""
        at = Vector(at)
        verts = [at + turn @ Vector((r * math.cos(i * TAU / sides), r * math.sin(i * TAU / sides), z)) for r, z in profile for i in range(sides)]
        faces = [(row * sides + i, row * sides + (i + 1) % sides, (row + 1) * sides + (i + 1) % sides, (row + 1) * sides + i)
                 for row in range(len(profile) - 1) for i in range(sides)]
        self.add(verts, faces, True)
        self.add(verts[:sides], [tuple(reversed(range(sides)))])
        self.add(verts[-sides:], [tuple(range(sides))])

    def ball(self, at, radius, sides=10, rings=6, squash=1.0):
        profile = [(max(radius * math.sin(math.pi * k / rings), 0.001), -radius * squash * math.cos(math.pi * k / rings)) for k in range(rings + 1)]
        self.spin(at, profile, sides)

    def hoop(self, at, major, minor, turn=UP, sides=20, around=6):
        at = Vector(at)
        verts = [at + turn @ Vector(((major + minor * math.cos(j * TAU / around)) * math.cos(i * TAU / sides),
                                     (major + minor * math.cos(j * TAU / around)) * math.sin(i * TAU / sides), minor * math.sin(j * TAU / around)))
                 for i in range(sides) for j in range(around)]
        faces = [(i * around + j, ((i + 1) % sides) * around + j, ((i + 1) % sides) * around + (j + 1) % around, i * around + (j + 1) % around)
                 for i in range(sides) for j in range(around)]
        self.add(verts, faces, True)

    def stud(self, at, radius, normal):
        """A rivet head: a low pyramid standing on a surface."""
        at, normal = Vector(at), Vector(normal).normalized()
        side = normal.orthogonal().normalized()
        other = normal.cross(side)
        verts = [at + side * radius, at + other * radius, at - side * radius, at - other * radius, at + normal * radius * 0.8]
        self.add(verts, [(0, 1, 4), (1, 2, 4), (2, 3, 4), (3, 0, 4)])

    def build(self):
        if not self.faces:
            return
        obj = mesh(self.mat.name + " parts", self.verts, self.faces, self.mat)
        for poly, smooth in zip(obj.data.polygons, self.smooth):
            poly.use_smooth = smooth


bank = {}


def soup(mat):
    return bank.setdefault(mat.name, Soup(mat))


def room(name):
    """Close the meshes of the collection in hand and open the next."""
    for gathered in bank.values():
        gathered.build()
    bank.clear()
    if name:
        collection(name)


def gauge(at, radius, turn, needle):
    """A brass-cased dial facing along the turned Z axis."""
    at = Vector(at)
    soup(brass_mat).spin(at, [(radius, 0), (radius, 0.05), (radius * 0.88, 0.065)], 16, turn)
    soup(dial_mat).spin(at, [(radius * 0.86, 0.05), (radius * 0.86, 0.068)], 16, turn)
    tip = at + turn @ Vector((math.cos(needle) * radius * 0.7, math.sin(needle) * radius * 0.7, 0.074))
    soup(ink_mat).rod(at + turn @ Vector((0, 0, 0.074)), tip, 0.008, 4)
    for k in range(8):
        a = math.radians(-40 + k * 37)
        soup(ink_mat).box(at + turn @ Vector((math.cos(a) * radius * 0.72, math.sin(a) * radius * 0.72, 0.07)), (radius * 0.07,) * 3, turn)


def valve(at, radius, turn, stem=0.12, mat=None):
    """A hand wheel on a stem; the wheel faces along the turned Z axis."""
    mat = mat or brass_mat
    at = Vector(at)
    hub = at + turn @ Vector((0, 0, stem))
    soup(copper_mat).rod(at, hub, 0.022, 6)
    soup(mat).hoop(hub, radius, radius * 0.14, turn, 16, 5)
    soup(mat).spin(hub - turn @ Vector((0, 0, 0.02)), [(radius * 0.22, 0), (radius * 0.22, 0.04)], 8, turn)
    for k in range(4):
        a = k * math.pi / 2 + 0.4
        soup(mat).rod(hub, hub + turn @ Vector((math.cos(a) * radius, math.sin(a) * radius, 0)), radius * 0.09, 5)


def sconce(at, out):
    """A gas bracket: a swan-neck arm from the wall, a brass cup and a glowing mantle."""
    at, out = Vector(at), Vector(out)
    soup(brass_mat).spin(at, [(0.075, 0), (0.075, 0.015), (0.03, 0.03)], 10, out.to_track_quat("Z", "Y").to_matrix())
    elbow = at + out * 0.24
    soup(brass_mat).run([at, at + out * 0.12 + Vector((0, 0, -0.07)), elbow + Vector((0, 0, -0.05)), elbow + Vector((0, 0, 0.05))], 0.014, 6)
    soup(brass_mat).spin(elbow + Vector((0, 0, 0.05)), [(0.02, 0), (0.075, 0.03), (0.08, 0.06)], 10)
    soup(flame_mat).ball(elbow + Vector((0, 0, 0.17)), 0.085, 10, 6, 1.25)
    glow("Gas light", elbow + out * 0.22 + Vector((0, 0, 0.26)), 42, (1.0, 0.62, 0.28), 0.12)


room("Fabric | pressure gallery")
FORE, AFT, WIDTH = 5.92, -3.48, 5.96
fittings.deck(soup,parquet_mat,brass_mat,iron_mat,WIDTH,AFT,FORE)
sheet("Rear pressure wall",(-WIDTH,AFT,0),(2*WIDTH,0,0),(0,0,6.94),plate_mat,.43)

# The barrel roof and side walls are continuous glass between steel frames.
# Each frame sweeps a bolted brass flange either side of a thick inner casting.
def ribs(y):
    outline = [(-WIDTH,0),(-WIDTH,2.2)]
    for i in range(33):
        a=math.pi*i/32.
        outline.append((-WIDTH*math.cos(a),2.36+4.38*math.sin(a)))
    outline.extend([(WIDTH,2.2),(WIDTH,0)])
    def section(d):
        return [(x*(1.-d/WIDTH), z-max(0,z-2.36)*d/4.38) for x,z in outline]
    def strip(p,q,m):
        verts = [(x,y+dy,z) for d,dy in [p,q] for x,z in section(d)]
        count=len(outline)
        faces=[(i,i+1,i+count+1,i+count) for i in range(count-1)]
        face(mesh("Gasket",verts,faces,m),lambda c:EYE)
    profile = [((-.08,-.17),(.16,-.17),iron_mat),((.16,-.17),(.23,-.12),brass_mat),
               ((.23,-.12),(.23,.12),plate_mat),((.23,.12),(.16,.17),brass_mat),
               ((.16,.17),(-.08,.17),iron_mat),((-.08,.17),(-.08,-.17),iron_mat)]
    for p,q,m in profile: strip(p,q,m)
    for x,z in section(.065)[1:-1]:
        soup(brass_mat).stud((x,y-.174,z),.045,(0,-1,0))


for y in (-3.29,-.34,2.66,FORE):
    ribs(y)
for sign in (-1,1):
    x=sign*5.86
    block("Deck cove",(x,1.22,.37),(.19,9.4,.74),plate_mat)
    block("Side sill",(x-.062*sign,1.22,.75),(.27,9.32,.088),brass_mat,.024)
    for z in (.22,.62):
        block("Inlay",(sign*5.73,1.22,z),(.08,9.32,.066),mahogany_mat,.013)
    for y in (-.34,2.66,FORE):
        sconce((sign*5.742,y,1.906),(-sign,0,0))
    for x in (sign*3.83,sign*5.43):
        z=2.36+4.38*math.sqrt(1.-(x/WIDTH)**2)
        soup(iron_mat).rod((x,AFT,z),(x,FORE,z),.077,9)
        soup(brass_mat).rod((x,AFT,z-.062),(x,FORE,z-.062),.032,7)
    # Bow rail. A low rim leaves the wreck visible over the floor.
block("Bow",(0,FORE,.20),(11.9,.29,.41),mahogany_mat,.035)
block("Brass lip",(0,FORE,.431),(11.9,.33,.075),brass_mat,.023)
block("Footlight",(0,FORE-.154,.135),(11.56,.032,.021),specimen_mat)
fittings.sill(soup,brass_mat,mahogany_mat,iron_mat,flame_mat,FORE)
for i in range(13):
    x=(i-6)*.865
    block("Buttress",(x,FORE-.191,.21),(.066,.092,.42),iron_mat)
    soup(brass_mat).stud((x,FORE-.24,.32),.029,(0,-1,0))
# Inlaid compass on the walking deck, radial spokes cut from contrasting woods.
pos=Vector((0,2.19,.011))
for i in range(64):
    a=i*TAU/64.
    b=a+TAU/64.
    u=Vector((math.sin(a),math.cos(a),0))
    v=Vector((math.sin(b),math.cos(b),0))
    soup(border_mat).add([pos+1.61*u,pos+1.64*u,pos+1.64*v,pos+1.61*v],[(0,1,2,3)])
    r=1.42 if i%4==0 else 1.53
    soup(brass_mat).add([pos+u*r,pos+u*1.60,pos+v*.025+u*1.575],[(0,1,2)])
    if i%4==0:
        point=pos+u*(1.34 if i%8==0 else .84)
        tangent=Vector((u.y,-u.x,0))*.145
        soup(border_mat).add([pos,point,pos+u*.36+tangent],[(0,1,2)])
        soup(mahogany_mat).add([pos,point,pos+u*.36-tangent],[(0,1,2)])
# Sealed hatch with handwheel and copper returns on the pressure wall.
hatch=Vector((0,AFT+.018,1.62))
soup(iron_mat).spin(hatch,[(1.41,0),(1.38,.139)],36,TO_Y)
soup(brass_mat).hoop(hatch+Vector((0,.157,0)),1.28,.065,TO_Y,36)
valve(hatch+Vector((0,.154,0)),.37,TO_Y,.16)
for i in range(20):
    a=i*TAU/20
    soup(brass_mat).stud(hatch+Vector((1.115*math.cos(a),.15,1.115*math.sin(a))),.046,(0,1,0))
for s in (-1,1):
    x=s*2.61
    for j in range(4):
        u=x+j*.243*s
        soup(copper_mat).rod((u,AFT+.18,0),(u,AFT+.18,3.65),.081,8)
        for z in (.28,1.2,3.16):
            soup(brass_mat).spin((u,AFT+.18,z),[(.108,0),(.108,.076)],8)
    block("Manifold",(x+s*.37,AFT+.184,3.64),(1.77,.42,.33),iron_mat,.046)
    sconce((x+s*.37,AFT+.39,3.54),(0,1,0))
room("West wall | research console")
block("Survey stand",(-4.34,1.66,.483),(.774,2.95,.96),mahogany_mat,.034)
block("Survey top",(-4.34,1.66,1.01),(.894,3.06,.096),brass_mat,.018)
block("Chart key",(-4.34,1.22,1.064),(.602,1.54,.011),parchment_mat)
for i in range(3):
    y=.66+i*1.02
    block("Cabinet panel",(-3.93,y,.46),(.048,.93,.74),iron_mat)
    block("Cabinet drawer",(-3.895,y,.46),(.034,.84,.61),mahogany_mat)
    soup(brass_mat).spin((-3.88,y,.54),[(.04,0),(.04,.043)],10,TO_X)
block("Instrument bank",(-4.64,1.34,1.316),(.19,1.84,.49),iron_mat,.026)
for i in range(3):
    gauge((-4.53,.78+i*.56,1.32),.171,TO_X,1.+i*1.2)
soup(brass_mat).spin((-4.34,2.61,1.059),[(.161,0),(.13,.083),(.05,.106),(.06,.179)],12)
soup(globe_mat).ball((-4.34,2.61,1.539),.31,20,10)
soup(brass_mat).hoop((-4.34,2.61,1.539),.349,.016,TO_X,24)
for j in range(6):
    turn=Matrix.Rotation(j*TAU/12,3,"Z")@TO_X
    soup(border_mat).hoop((-4.34,2.61,1.539),.311,.006,turn,20,4)
glow("Soundings",(-3.91,1.54,1.54),15,(.94,.68,.36))
room("East wall | herbalist laboratory")
adopt_planter()
for i in range(3):
    y=2.95+i*.585
    block("Chest",(4.176,y,.55),(.601,.573,1.03),mahogany_mat,.018)
    block("Recess",(3.861,y,.54),(.027,.487,.81),iron_mat)
    block("Drawer",(3.847,y,.53),(.021,.414,.717),mahogany_mat)
    soup(brass_mat).stud((3.8365,y,.78),.025,(-1,0,0))
block("Senior botanist's desk",(4.182,3.546,1.093),(.74,1.81,.074),mahogany_mat,.018)
block("Cabinet trim",(4.189,3.546,1.033),(.729,1.79,.033),brass_mat)
glow("Desk bounce",(4.11,3.41,2.071),18,(.98,.62,.31),.4)

# --- Where the hearth stood: the engine-order telegraph ---------------------------------------
room("Kettle")
STAND = Vector((4.32, 0.94, 0))
lathe("Telegraph pedestal", STAND, [(0.21, 0), (0.21, 0.04), (0.14, 0.08), (0.08, 0.15), (0.06, 0.52), (0.09, 0.57), (0.06, 0.63), (0.07, 0.92), (0.13, 0.99)], brass_mat, 20)
HEAD = STAND + Vector((0, 0, 1.25))
drum = soup(brass_mat)
drum.spin(HEAD - Vector((0.12, 0, 0)), [(0.25, 0), (0.28, 0.02), (0.28, 0.22), (0.25, 0.24)], 24, TO_X)
for sign in (-1, 1):
    turn = TO_X if sign > 0 else TO_PORT
    soup(dial_mat).spin(HEAD + Vector((sign * 0.12, 0, 0)), [(0.235, 0.0), (0.235, 0.008)], 24, turn)
    for k in range(10):
        a = math.radians(-162 + k * 36)
        soup(ink_mat).box(HEAD + Vector((sign * 0.13, 0.235 * 0.82 * math.sin(a), 0.235 * 0.82 * math.cos(a))), (0.006, 0.018, 0.08), Matrix.Rotation(a, 3, "X"))
    # Order lever with its turned grip, and the answering pointer.
    lever = Vector((sign * 0.155, -0.36 * math.sin(0.7), 0.36 * math.cos(0.7)))
    drum.rod(HEAD + Vector((sign * 0.155, 0, 0)), HEAD + lever, 0.016, 6)
    soup(mahogany_mat).spin(HEAD + lever + Vector((sign * 0.01, 0, 0)), [(0.02, 0), (0.028, 0.03), (0.022, 0.09), (0.012, 0.10)], 8, turn)
    soup(ink_mat).rod(HEAD + Vector((sign * 0.135, 0, 0)), HEAD + Vector((sign * 0.135, 0.19 * math.sin(1.9), 0.19 * math.cos(1.9))), 0.012, 4)
    drum.spin(HEAD + Vector((sign * 0.125, 0, 0)), [(0.05, 0), (0.05, 0.035), (0.03, 0.045)], 10, turn)
glow("Telegraph dial light", (3.50, 0.94, 1.45), 4, (1.0, 0.75, 0.45), 0.1)

# --- The sitter's chesterfield: rolled arms, a deep-buttoned back, brass nail heads ------------
room("South wall | deep sea chesterfield")
for x in (-1.36, 1.36):
    for y in (-2.20, -1.56):
        lathe("Chesterfield foot", (x, y, 0), [(0.03, 0), (0.055, 0.02), (0.055, 0.06), (0.04, 0.09)], mahogany_mat, 10)
block("Chesterfield base", (0, -1.83, 0.19), (2.38, 0.90, 0.22), leather_mat, 0.03)
for x in (-0.78, 0, 0.78):
    block("Seat cushion", (x, -1.76, 0.375), (0.77, 0.75, 0.15), leather_mat, 0.045)
block("Chesterfield back", (0, -2.19, 0.60), (2.96, 0.18, 0.66), leather_mat, 0.03)
tufts = soup(leather_mat)
ARM_FRONT = -1.475
for sign in (-1, 1):
    # The arms stop short of the seat front, clear of the crystal ball's stand.
    block("Chesterfield arm", (sign * 1.335, -1.875, 0.39), (0.29, 0.80, 0.62), leather_mat, 0.03)
    tufts.rod((sign * 1.33, -2.27, 0.70), (sign * 1.33, ARM_FRONT, 0.70), 0.165, 14)
    soup(mahogany_mat).spin((sign * 1.33, ARM_FRONT, 0.70), [(0.05, 0), (0.05, 0.012), (0.02, 0.02)], 10, TO_BACK)
    for k in range(12):
        a = k * TAU / 12
        soup(brass_mat).stud((sign * 1.33 + 0.13 * math.cos(a), ARM_FRONT, 0.70 + 0.13 * math.sin(a)), 0.014, (0, 1, 0))
tufts.rod((-1.48, -2.17, 0.98), (1.48, -2.17, 0.98), 0.135, 14)
PITCH_X, PITCH_Z = 0.26, 0.25


def tufted(u, v):
    x, z = -1.17 + 2.34 * u, 0.45 + 0.50 * v
    a, b = x / PITCH_X, (z - 0.45) / PITCH_Z
    return (x, -2.10 + 0.065 * math.sqrt(abs(math.sin(math.pi * (a + b)) * math.sin(math.pi * (a - b)))), z)


verts = [tufted(i / 36, j / 8) for j in range(9) for i in range(37)]
faces = [(j * 37 + i, j * 37 + i + 1, (j + 1) * 37 + i + 1, (j + 1) * 37 + i) for j in range(8) for i in range(36)]
face(mesh("Buttoned back", verts, faces, leather_mat), lambda c: EYE)
for m in range(-10, 11):
    for n in range(-10, 11):
        x, z = PITCH_X * (m + n) / 2, 0.45 + PITCH_Z * (m - n) / 2
        if abs(x) < 1.15 and 0.5 < z < 0.92:
            soup(brass_mat).stud((x, -2.10, z), 0.016, (0, 1, 0))
for k in range(39):
    soup(brass_mat).stud((-1.14 + k * 0.06, -1.38, 0.105), 0.012, (0, 1, 0))

fittings.stations(soup,room)
room(None)
window_light("Bow daylight",(0,5.41,2.73),(8.2,4.7),378,(.155,.86,.92))
window_light("Shaft",(1.2,1.05,6.4),(8.,6.),541,(.26,.85,.96),(0.,0.,0.))
glow("Reading light",(-2.31,-1.1,2.42),118,(.95,.49,.215),.65)
glow("Port light",(2.77,-1.47,1.92),106,(1.,.51,.22),.5)
for s in (-1,1):
    glow("Sea bounce",(s*4.23,4.35,2.93),72,(.21,.77,.93),.66)
finish("deep_sea")
