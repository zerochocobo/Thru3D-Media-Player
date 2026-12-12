"""Transfer station, day side. Swept decks around an offset hub and an uninterrupted orbital view."""
import math
import sys
from pathlib import Path
from mathutils import Matrix, Vector

sys.path.append(str(Path(__file__).resolve().parents[1]))
from skin_kit import *  # noqa: F401,F403

begin((.012,.023,.047))
alloy = material("Hull plating", (.54,.66,.78))
seal = material("Viewport frame", (.068,.09,.133))
carbon = material("Hull rib", (.23,.32,.41))
deck = material("Deck plate", (.37,.44,.54))
navy = material("Deck walkway", (.17,.25,.37))
ice = material("Light strip", (.26,.74,.94), glow=1.0)
amber = material("Amber guide light", (1.,.39,.105), glow=1.5)
glass = material("Console top", (.018,.045,.078))
leather = material("Couch cushion", (.38,.45,.52))
copper = material("Rescue orange", (.85,.22,.058))
rim = material("Chrome trim", (.45,.5,.55))
ceramic = material("Couch shell", (.77,.83,.9))

cx, cy = -.75, -2.10
N = 54
angles = [math.radians(-90+180*i/N) for i in range(N+1)]


def point(a, r, z, slope=0.):
    x = cx + r*math.sin(a)
    return Vector((x,cy+r*math.cos(a),z-slope*x))


def band(r0,z0,r1,z1,mat,slope=0.,gap=0.,every=0):
    data, faces = [], []
    for i,(a,b) in enumerate(zip(angles,angles[1:])):
        if every and i % every == 0:
            continue
        data.extend((point(a,r0,z0,slope),point(b-gap,r0,z0,slope),
                     point(b-gap,r1,z1,slope),point(a,r1,z1,slope)))
        j = len(data)-4
        faces.append((j,j+1,j+2,j+3))
    face(mesh("Arc",data,faces,mat),lambda p: EYE)


collection("Fabric | promenade")
# One surface per ring. Grooves and the power rail have their own edges, not overlays.
for i in range(16):
    start=.001+i*.45
    if i in (7,8,9,10):
        # Recessed perimeter of the turntable, with inset non-slip panels.
        band(start,0,start+.45,0,seal)
        band(start+.009,.007,start+.441,.007,carbon,gap=.002)
    else:
        band(start,0,start+.45,0,navy)
for r in (3.06,5.04):
    band(r,0.006,r+.056,.006,seal)
    band(r+.015,.009,r+.041,.009,alloy,gap=.009)
for a in angles[::3]:
    beam("Turntable key",point(a,3.22,.012),point(a,3.36,.012),.036,.009,amber)
    beam("Deck lock",point(a,4.62,.012),point(a,4.83,.012),.066,.009,seal)
    beam("Mark",point(a,4.66,.019),point(a,4.79,.019),.028,.007,alloy)
for r0,r1,mat in [(7.201,7.28,seal),(7.28,7.32,alloy),(7.32,8.45,seal),(8.45,8.55,alloy),
                  (8.55,8.63,seal),(8.63,8.691,ice),(8.691,8.75,seal),(8.75,9.32,deck)]:
    band(r0,0,r1,0,mat)
band(7.338,.009,8.43,.009,deck,gap=.0026)
for a in angles[::3]:
    beam("Deck register",point(a,7.35,.012),point(a,7.50,.012),.022,.014,amber)
for r,z,u,h,m in [(9.32,0,9.62,.36,carbon),(9.62,.36,9.63,.47,seal),(9.63,.47,9.84,.5,alloy),
                  (9.84,.5,9.98,.30,seal),(9.98,.30,9.98,-.6,carbon)]:
    band(r,z,u,h,m)
sheet("Aft deck",(-10.73,-3.55,0.),(19.96,0,0),(0,1.45,0),navy,.46)
# Broad luminous soffit sweeps down toward starboard, above the maximum screen.
for i in range(10):
    band(.001+i*.74,5.94,.001+(i+1)*.74,5.94,carbon,.106)
for r,z,u,h,m in [(7.401,5.94,7.75,5.69,alloy),(7.75,5.69,8.04,5.69,seal),
                   (8.04,5.69,8.13,5.69,ice),(8.13,5.69,8.25,5.69,seal),
                   (8.25,5.69,9.31,5.69,carbon),(9.31,5.69,9.57,5.48,alloy),
                   (9.57,5.48,9.92,5.48,seal),(9.92,5.48,9.95,6.24,alloy)]:
    band(r,z,u,h,m,.106)
for r in (3.42,5.09):
    band(r,5.914,r+.13,5.914,seal,.106)
    band(r+.054,5.902,r+.086,5.902,alloy,.106,gap=.008)
band(8.27,5.674,9.28,5.674,navy,.106,gap=.0036)
for deg in (-90,-69,-48,-30,44,65,86):
    a = math.radians(deg)
    inward = Vector((-math.sin(a),-math.cos(a),0))
    base = point(a,9.68,.40)
    neck = point(a+.054,9.65,4.82,.106)
    head = point(a+.105,9.16,5.73,.106)
    beam("Raked mullion",base,neck,.31,.33,seal,.026)
    beam("Hinge",neck,head,.44,.41,alloy,.034)
    beam("Bearing",point(a-.027,9.21,.02),base.lerp(neck,.20),.39,.36,carbon,.021)
    beam("Porcelain spline",base+inward*.161,neck+inward*.161,.12,.102,alloy)
    beam("Amber catch",base.lerp(neck,.29)+inward*.22,base.lerp(neck,.42)+inward*.22,.062,.046,amber)

# Aft pressure door and recessed storage, closing the semicircle.
sheet("Pressure wall",(-10.74,-3.52,0),(20,0,0),(0,0,7.19),carbon,.59)
sheet("Aft roof",(-10.73,-3.55,7.077),(19.96,0,-2.116),(0,1.45,0),carbon,.55)
for s in (-1,1):
    x = cx+s*9.94
    sheet("Return",(x,-3.55,0),(0,1.45,0),(0,0,7.16),seal,.40)
    block("Airlock leaf",(s*.506,-3.42,1.42),(.99,.14,2.84),alloy,.04)
    block("Airlock seal",(s*1.12,-3.37,1.54),(.18,.23,3.08),seal)
    block("Status",(s*.89,-3.341,1.57),(.032,.025,1.92),ice)
    for i in range(6):
        x = s*(1.88+1.31*i)
        block("Storage locker",(x,-3.36,1.63),(1.26,.27,3.18),alloy,.045)
        block("Sight strip",(x,-3.21,1.93),(1.21,.04,.36),seal)
        block("Storage latch",(x+.30,-3.18,1.94),(.24,.04,.08),amber)
        block("Locker base",(x,-3.204,.34),(1.1,.06,.22),carbon)
for x in (-.46,.46):
    block("Port", (x,-3.34,2.02), (.66,.046,.88), carbon,.05)
    block("Port shade",(x,-3.31,2.02),(.54,.032,.77),glass,.04)
    for j in range(4):
        block("Grip", (x,-3.309,1.16+.11*j), (.22,.065,.036),seal)
block("Header",(0,-3.34,3.02),(2.46,.31,.19),seal)
block("Door key",(0,-3.12,2.99),(.69,.10,.061),amber)
glow("Aft wash",(0,-2.42,2.79),72,(1,.54,.32),.52)

# Low, inward-facing flight instruments on independent pedestals.
def console(x,y,angle):
    origin = Vector((x,y,.834))
    heading = Matrix.Rotation(math.radians(angle),3,"Z")
    tilt = heading @ Matrix.Rotation(.53,3,"X")
    def panel(at,size,mat,edge=.0,turn=tilt):
        obj=block("Bridge",origin+turn@Vector(at),size,mat,edge)
        obj.rotation_euler=turn.to_euler()
    panel((0,0,-.43),(1.48,.56,.808),carbon,.048,heading)
    panel((0,0,-.725),(1.55,.61,.146),seal,.018,heading)
    panel((0,-.288,-.39),(1.40,.025,.034),amber,.0,heading)
    panel((0,0,0),(1.88,.78,.135),alloy,.035)
    panel((0,0,.083),(1.76,.683,.036),glass,.014)
    for j in range(3):
        r=.082+j*.074
        for i in range(18):
            a=math.tau*i/20+j*1.9
            b=a+.32
            p=lambda t: origin+tilt@Vector((-.42+r*math.cos(t),r*math.sin(t),.109))
            beam("Radar trace",p(a),p(b),.010,.010,ice if j!=1 else amber)
    for j in range(15):
        h=.126+.223*(.5+.5*math.sin(j*1.33))
        panel((.06+.05*j,-.156+h*.5,.106),(.021,h,.009),amber if j%5==0 else ice)
    for j in range(6):
        panel((.095+.12*j,-.247,.119),(.082,.057,.039),copper if j==0 else alloy)
    glow("Readout",origin+Vector((0,-.32,.50)),8.,(.16,.6,1),.35)

collection("West wall | telemetry")
console(-4.89,2.42,51)
console(-5.72,.72,70)
collection("Kettle")
console(4.99,.25,-63)
collection("East wall | herbalist lab")
adopt_planter()
block("Grow drawer",(4.18,3.54,.517),(.53,1.69,1.03),carbon,.036)
block("Tray",(4.147,3.54,1.07),(.67,1.82,.12),ceramic,.026)
block("Light trim",(4.15,3.54,.98),(.625,1.80,.046),ice)
for i in range(11):
    block("Filter",(3.902,2.82+i*.143,.52),(.047,.054,.66),seal,.008)
glow("Grow bed",(4.0,3.28,2.19),34,(.85,.74,.55),.3)

collection("South wall | flight bench")
block("Seat pedestal",(0,-1.94,.154),(2.49,.94,.308),carbon,.055)
block("Couch shell",(0,-2.428,.83),(2.57,.22,1.15),ceramic,.065)
for x in (-1.216,1.216):
    block("Arm",(x,-1.94,.456),(.169,.956,.56),ceramic,.05)
    block("Arm trim",(x,-1.94,.758),(.151,.89,.055),copper,.022)
for x in (-.74,0,.74):
    block("Seat",(x,-1.85,.375),(.718,.96,.168),leather,.07)
    back=block("Backrest",(x,-2.221,.88),(.716,.212,.984),leather,.084)
    back.rotation_euler[0]=.103
    block("Headrest",(x,-2.13,1.261),(.61,.15,.188),copper,.067)

window_light("Planet",(-3.56,4.81,2.78),(7.,4.),615,(.34,.69,1.))
window_light("Top",(0,1.,5.32),(6.,6.),298,(.48,.72,1.),(0.,0.,0.))
for x in (-5.,5.):
    glow("Pendant",(x,-1.7,2.71),102,(.54,.77,1.),.67)
for a in angles[::6]:
    glow("Floor halo",point(a,8.67,.44),9,(.23,.65,1.),.47)
finish("starship")
