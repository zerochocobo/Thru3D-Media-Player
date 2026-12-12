"""The clock tower. Rebuilt with the same coordinate system and XR bake as the eleven rooms."""
import math
import random
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from skin_kit import *

rng = random.Random(7117)
pi, tau = math.pi, math.tau
sin, cos = math.sin, math.cos
X, Y, Z = (Vector(axis) for axis in ((1,0,0), (0,1,0), (0,0,1)))
begin()
# Keep the master file used by the other rooms intact. Build the two hand-held
# vessels here with new profiles, but exactly the same soil and bench datums.
for obj in list(scene.objects):
    if obj.type in {"MESH", "CURVE"}:
        bpy.data.objects.remove(obj, do_unlink=True)
bpy.data.collections.remove(bpy.data.collections["Jug"])

oak = material("Walnut joinery", (.78,.45,.32))
# Small props share a single polished draw. Their wood needs its own colour
# since the furniture's full-size walnut texture is not sampled here.
rosewood = material("Rosewood veneer", (.19,.044,.015))
cork = material("Beeswaxed cork", (.34,.136,.041))
dark = material("Smoked oak", (.39,.25,.24))
deck = material("Radial oak", (.68,.44,.36))
brass = material("Burnished gilt", (.67,.34,.092), .32, .28)
aged = material("Antiqued bronze", (.31,.136,.056))
iron = material("Cast iron", (.049,.043,.064))
blue = material("Peacock lacquer", (.028,.115,.137))
night = material("Indigo", (.034,.044,.105))
cloth = material("Bottle green velvet", (.042,.177,.165))
stone = material("Dressed stone", (.60,.45,.38))
cream = material("Vellum", (.78,.54,.315))
glass = material("Lamp honey", (.94,.42,.097))
ivory = material("Candle heart", (1.,.76,.38))
light = material("Backlit dial", (.72,.34,.09))
verdigris = material("Old copper", (.056,.197,.186))
ink = material("Ink", (.012,.009,.021))
bindings = [material("Morocco %02d" % i, rgb) for i,rgb in enumerate([
    (.34,.054,.041),(.044,.18,.16),(.05,.075,.16),(.24,.088,.04),
    (.18,.05,.09),(.38,.19,.067),(.11,.052,.043)])]

# Batch little fittings and ticks by material; no Blender operators for individual studs.
def box(at, size, mat, angle=0):
    x,y,z = [s*.5 for s in size]
    obj = mesh(mat.name, [(s*x,t*y,h*z) for h in (-1,1) for s,t in [(-1,-1),(1,-1),(1,1),(-1,1)]],
               [(0,3,2,1),(4,5,6,7),(0,1,5,4),(1,2,6,5),(2,3,7,6),(3,0,4,7)], mat)
    obj.location = at
    if angle: obj.rotation_euler.z = angle
    return obj


def rod(a,b,w,d,mat):
    v = Vector(b)-Vector(a)
    obj = box((Vector(a)+Vector(b))*.5,(w,d,v.length),mat)
    obj.rotation_euler = v.to_track_quat("Z","Y").to_euler()
    return obj


def rim(c,u,v,r,width,mat,start=0,end=tau,n=64):
    verts = []
    for i in range(n+1):
        t = start + (end-start)*i/n
        vec = u*cos(t)+v*sin(t)
        verts.extend([Vector(c)+vec*(r-width),Vector(c)+vec*r])
    return mesh("Inlay",verts,[(j,j+1,j+3,j+2) for j in range(0,2*n,2)],mat)


def rail(c,u,v,r,thick,mat,start=0,end=tau,n=48):
    obj = line("Curved rail",[Vector(c)+(u*cos(t)+v*sin(t))*r for t in
                 [start+(end-start)*i/n for i in range(n+1 if end-start<tau else n)]],
               thick,mat,end-start>=tau)
    obj.data.bevel_resolution = 0
    return obj


def compass(c,u,v,r,tips,mat,shade):
    center = Vector(c)
    verts, faces = [], []
    for i in range(tips):
        a = tau*i/tips
        p = center+(u*cos(a)+v*sin(a))*r*(.71 if i%2 else 1)
        l = center+(u*cos(a-pi/tips)+v*sin(a-pi/tips))*r*.24
        q = center+(u*cos(a+pi/tips)+v*sin(a+pi/tips))*r*.24
        verts.extend([center,l,p,center,p,q])
        faces.append((6*i,6*i+1,6*i+2))
    mesh("East leaf",verts,faces,mat)
    mesh("West leaf",verts,[(i+3,j+3,k+3) for i,j,k in faces],shade)


def lantern(x,y,z,drop,scale=1):
    s = scale
    rod((x,y,z+.21*s),(x,y,z+drop),.017,.017,aged)
    for h in [-.218,.218]:
        lathe("Filigree cap",(x,y,z+h*s),[(r*s,a*s) for r,a in [(.135,-.021),(.15,0),(.135,.021)]],brass,8)
    lathe("Silk and mica",(x,y,z),[(.114*s,-.197*s),(.125*s,.0),(.114*s,.197*s)],glass,8)
    for i in range(0,8,2):
        dx,dy=.122*s*cos(i*pi/4),.122*s*sin(i*pi/4)
        box((x+dx,y+dy,z),(.014,.014,.412*s),aged)
    lathe("Finial",(x,y,z),[(.01*s,-.347*s),(.082*s,-.27*s),(.115*s,-.232*s)],aged,8)
    lathe("Hood",(x,y,z),[(.117*s,.239*s),(.063*s,.295*s),(.032*s,.349*s)],blue,8)
    glow("Warm pool",(x*.94,y-.18,z-.18),50*s,(1,.465,.18),.22)


def deck_and_vault():
    collection("Fabric | meridian gallery")
    # Board joints are below the brass. All engraving is clear of the lowest film.
    box((0,1.25,-.12),(10.1,7.8,.15),ink)
    for i in range(-16,16):
        for j in range(3):
            lo,hi = (-2.52,.15+(i%3)*.48,2.68+(i%3)*.48,5.05)[j:j+2]
            sheet("Plank",(.31*i+.003,lo+.003,0.),(.304,0,0),(0,hi-lo-.006,0),deck,.32)
    c = Vector((0,.96,.006))
    for r,w,mat in [(3.135,.028,brass),(3.075,.020,aged),(2.99,.152,blue),(2.83,.027,brass),
                     (2.75,.011,brass),(2.37,.025,aged),(1.04,.036,brass),(.93,.014,brass)]:
        rim(c,X,Y,r,w,mat,n=128)
    for i in range(120):
        a = tau*i/120
        v = X*cos(a)+Y*sin(a)
        long = i%5==0
        rod(c+v*(2.78 if long else 2.89)+Z*.004,c+v*2.974+Z*.004,.005,.024 if long else .011,brass)
    compass(c+Z*.008,X,Y,2.62,16,brass,aged)
    for i in range(8):
        angle = tau*(i+.5)/8
        p = c+(X*cos(angle)+Y*sin(angle))*2.537
        rim(p,X,Y,.107,.015,brass,n=20)
        compass(p,X,Y,.078,8,cream,aged)
    # An open copper dome on a square drum. Split front ribs frame the sky.
    for sign in [-1,1]:
        x=4.84*sign
        sheet("Plaster",(x,-2.6,0),(0,7.75,0),(0,0,4.99),night,.40)
        for z,h,d,m in [(.16,.32,.27,dark),(1.20,.075,.21,aged),(3.53,.23,.34,dark),
                        (3.66,.04,.35,brass),(4.81,.32,.48,oak),(4.64,.034,.46,brass)]:
            box((x,1.25,z),(d,7.6,h),m)
        for y in [-2.31,-.23,1.52,4.65]:
            box((4.53*sign,y,2.51),(.29,.24,5.),oak)
            for z in [.25,3.45,4.36,4.66]:
                box((4.53*sign,y,z),(.38,.32,.07),brass)
            rod((4.48*sign,y,3.67),(3.92*sign,y,4.88),.165,.17,oak)
        for y in [-1.15,.59,2.48,3.74]:
            rim((4.824*sign,y,4.16),-Y*sign,Z,.354,.024,aged,n=28)
            compass((4.821*sign,y,4.16),-Y*sign,Z,.267,8,brass,aged)
    # Vault segments, narrowing towards the lantern above the observer.
    dome = Vector((0,1.26,4.92))
    def crown(a,t):
        return dome + (X*cos(a)+Y*sin(a))*(5.98*cos(t)) + Z*(2.95*sin(t))
    for i in range(24):
        a = i*tau/24
        # Front four bays are open to the skyline.
        if i not in range(4,8):
            points = [crown(a+tau*(j/4)/24,.98*k/8) for k in range(9) for j in range(5)]
            face_axis(mesh("Patinated ceiling",points,[(k,k+1,k+6,k+5) for k in range(40) if k%5!=4],
                           blue if i%2 else night))
        line("Copper truss",[crown(a,k*.097) for k in range(11)],.087,aged).data.bevel_resolution=0
        line("Edge of truss",[crown(a,k*.097)-Z*.084 for k in range(11)],.023,brass).data.bevel_resolution=0
    for t in [.1,.6,.96]:
        p = dome+Z*(2.95*sin(t))
        rail(p,X,Y,5.98*cos(t),.075,aged,n=72)
        rail(p-Z*.067,X,Y,5.98*cos(t),.023,brass,n=72)
    # Fill the corner spandrels where the round roof meets the four walls.
    for side in [-1,1]:
        box((4.97*side,1.25,4.94),(2.32,7.68,.16),dark)
    box((0,-2.88,4.95),(10,1.4,.18),dark)
    sheet("Rear library",(-5,-2.45,0),(10,0,0),(0,0,5.10),blue)
    for i in range(-5,6):
        x = i*.86
        box((x,-2.33,2.34),(.064,.12,4.68),oak)
        for z in [.27,1.6,3.52,4.48]: box((x,-2.26,z),(.10,.15,.056),brass)
    for z in [.26,1.55,3.57,4.51]:
        box((0,-2.32,z),(9.66,.17,.084),dark)
    for sign in [-1,1]:
        lantern(4.10*sign,-1.86,3.10,1.78,1.19)
    for r in [1.18,1.26]:
        rim((0,-2.21,2.81),X,Z,r,.037,brass)
    compass((0,-2.19,2.81),X,Z,1.096,16,brass,aged)


def opening():
    collection("Glazing")
    # The engraved altitude dial, window casements and rail sit beyond the far stop.
    # Keep the alcoves (and the raid's approach) open around x = +/-3.5.
    for sign in [-1,1]:
        for x,w in [(2.736,.146),(4.347,.286)]:
            box((x*sign,5.07,2.52),(w,.34,5.04),dark)
            box((x*sign,4.888,2.54),(.036,.024,4.91),brass)
            for z in [.28,.42,3.26,4.14,4.61,4.88]:
                box((x*sign,5.09,z),(w+.072,.416,.069),aged)
        c=(3.5*sign,5.05,2.66)
        for r in [.627,.686]:
            rail(c,X,Z,r,.025,brass,0,pi,24)
        for j in [-1,1]: box((3.5*sign+.63*j,5.05,1.586),(.05,.056,2.15),aged)
        lantern(3.5*sign,5.12,3.86,1.22,.91)
    box((0,5.106,.124),(9.7,.45,.248),dark)
    for z in [.304,.65,.739]: box((0,5.16,z),(9.7,.103,.04 if z<.7 else .122),aged if z<.7 else brass)
    for i in range(-16,17):
        x=i*.289
        box((x,5.16,.476),(.031,.035,.48),aged)
        box((x,5.16,.465),(.075,.065,.075),brass).rotation_euler.y=pi/4
    for r,w,m in [(2.575,.023,brass),(2.63,.015,brass),(2.706,.049,aged),(2.785,.025,brass)]:
        rail((0,4.985,2.13),X,Z,r,w,m,0,pi,80)
    for i in range(121):
        a = pi*i/120
        u = Vector((cos(a),0,sin(a)))
        c = Vector((0,4.983,2.13))
        rod(c+u*(2.536 if i%5==0 else 2.655),c+u*2.773,.022 if i%5==0 else .012,.023,
            light if i%5==0 else brass)
    for i in range(1,12):
        a = pi*i/12
        p = Vector((0,4.942,2.13))+Vector((cos(a),0,sin(a)))*2.91
        compass(p,X,Z,.132,8,light,aged)
    collection("Front wall | star wheel")
    c = Vector((-2.70,4.835,1.19))
    for r,w,mat,y in [(.228,.228,blue,.032),(.22,.021,brass,.018),(.17,.009,light,.003)]:
        rim(c+Y*y,X,Z,r,w,mat,n=40)
    compass(c,X,Z,.16,12,ivory,brass)
    rail(c,X,Z,.209,.012,brass,n=36)
    glow("Azimuth",(-2.6,4.64,1.23),25,(1,.41,.16))
    # The front return must clear the film's 4.87 m wall stop plus 3 cm.
    for name in ["Glazing", "Front wall | star wheel"]:
        for obj in bpy.data.collections[name].objects:
            obj.location.y += .087


def shelves():
    collection("West wall | celestial library")
    # Shadows behind hand-bound runs. Keep the three folios isolated in their own bays.
    box((-4.52,1.65,1.93),(.15,5.94,3.77),dark)
    for y in [-1.29,.14,1.51,4.5]:
        box((-4.21,y,1.81),(.59,.094,3.61),oak)
        box((-3.90,y,1.84),(.043,.113,3.65),aged)
        for z in [.17,.37,2.96,3.57]: box((-3.924,y,z),(.15,.174,.065),brass)
    for z in [.13,.68,1.21,1.94,2.46,3.01,3.55,3.67]:
        box((-4.182,1.605,z),(.62,5.94,.072),oak)
        box((-3.866,1.605,z),(.016,5.94,.018),brass)
    for start,length in [(-1.23,1.30),(.20,1.25),(1.58,2.86)]:
        for j,base in enumerate([.166,.716,1.246,1.976,2.496,3.046]):
            if j==2 and start>1.: continue
            y=start
            while y<start+length-.1:
                w=rng.uniform(.071,.143)
                h=rng.uniform(.27,.436)+(.096 if j==2 else 0)
                y+=w*.5
                x=-4.02-rng.uniform(.021,.082)
                box((x,y,base+h*.5),(.255,w-.006,h),rng.choice(bindings))
                for t in [.19,.86]:
                    box((x+.129,y,base+h*t),(.006,w*.90,.012),aged if rng.random()>.35 else brass)
                y+=w*.5
    # Set the upper cases back. The reading ledge remains under the three books.
    for obj in bpy.context.collection.objects:
        if obj.location.z > 1.90:
            obj.location.x -= .35
    box((-4.18,1.605,.061),(.612,5.9,.122),dark)
    for y in [.65,1.19]:
        rod((-3.850,y,.02),(-3.89,y,3.59),.073,.079,aged)
    for i in range(11):
        box((-3.875-i*.003,.92,.195+i*.293),(.11,.58,.055),oak)
    for i in range(4):
        box((-4.13,1.773,1.291+i*.085),(.36,.411,.072),bindings[i],.04*(-1)**i)
    # Heliocentric lamp with coaxial hoops visible in profile.
    c=Vector((-4.012,2.867,2.958))
    u=Vector((.072,.997,0))
    for r,a in [(.83,.30),(.68,-.27),(.54,.14)]:
        v=Z*cos(a*.55)+X*sin(a*.55)
        rail(c,u,v,r,.019,brass,n=48)
        p=c+r*(u*cos(r*17)+v*sin(r*17))
        oval("Planet",p,(.071,)*3,verdigris if a<0 else light)
    oval("Sun",c,(.159,.228,.228),glass)
    for i in range(16):
        a=tau*i/16
        v=u*cos(a)+Z*sin(a)
        rod(c+.268*v,c+(.40 if i%2 else .344)*v,.022,.031,brass)
    glow("Orrery lamp",(-3.69,2.62,3.13),140,(1,.53,.20),.44)
    lantern(-4.01,4.19,3.15,1.85)
    lantern(-4.02,-.54,2.47,2.49,1.13)
    for i,(label,material_id) in enumerate([("Star",2),("Moonbell",1),("Projection",4)]):
        collection("Manuscript | "+label)
        y=2.292+.82*i
        c=Vector((-3.916,y,1.56))
        box(c,(.108,.472,.56),cream)
        for side in [-1,1]:
            box(c+X*.062*side,(.019,.51,.606),bindings[material_id])
        box(c-Y*.247,(.15,.038,.608),bindings[material_id])
        for h in [-.24,-.198,.198,.24]:
            box(c-Y*.267+Z*h,(.146,.009,.014),brass)
        for sign in [-1,1]:
            box(c+X*.074+Y*sign*.214,(.006,.009,.526),brass)
            box(c+X*.074+Z*sign*.262,(.006,.435,.009),brass)
            for side in [-1,1]:
                compass(c+X*.079+Y*sign*.179+Z*side*.22,Y,Z,.046,8,brass,light)
        p = c+X*.078
        rim(p,Y,Z,.17,.007,brass,n=36)
        if i==0:
            compass(p,Y,Z,.134,12,brass,light)
            rim(p,Y,Z,.086,.005,light,n=22)
        elif i==1:
            rod(p-Z*.13,p+Z*.126,.009,.009,brass)
            for j in range(5):
                vec=Y*(-1 if j%2 else 1)
                a=p+Z*(j*.038-.107)
                mesh("Herbal leaf",[a,a+vec*.07+Z*.008,a+vec*.098+Z*.081,a+Z*.06+vec*.033],
                     [(0,1,2),(0,2,3)],light)
        else:
            rail(p-Z*.043,Y,Z,.083,.011,light,1.17,2*pi+.38,22)
            for s in [-1,1]: rod(p+Y*.036*s+Z*.026,p+Y*.036*s+Z*.122,.013,.012,brass)
            rod(p-Y*.05+Z*.12,p+Y*.05+Z*.12,.016,.014,light)
        glow("Reader",(-3.44,y-.22,1.78),14,(1,.71,.46),.36)
    # The old hidden Recipe slot remains so existing saves and prompts map to Journal.
    collection("Recipe")
    box((-4.58,1.99,2.23),(.018,.18,.29),oak)


def benches():
    collection("East wall | herbalist cabinet")
    box((4.49,3.09,1.72),(.16,3.35,3.37),dark)
    box((4.231,3.09,.060),(.675,3.22,.12),dark)
    for h in [.13,1.04,2.25,3.16]:
        box((4.22,3.09,h),(.77,3.32,.12),oak)
        box((3.826,3.09,h),(.015,3.28,.021),brass)
    box((4.23,3.09,1.114),(.78,3.31,.032),aged)
    for i in range(6):
        y=1.77+i*.526
        for z in [.389,.775]:
            box((4.205,y,z),(.585,.512,.36),oak)
            box((3.898,y,z),(.026,.44,.31),aged)
            box((3.878,y,z),(.018,.399,.272),blue)
            box((3.854,y,z),(.022,.143,.060),brass)
            box((3.834,y,z),(.018,.083,.018),iron)
    for y in [1.48,4.66]:
        box((4.197,y,1.73),(.59,.092,3.38),oak)
        for h in [.23,1.01,2.25,3.02]:
            box((4.195,y,h),(.66,.126,.067),brass)
    for i in range(6):
        y=1.86+.46*i
        lathe("Ingredient rest",(4.10,y,2.309),[(.181,0),(.173,.013)],brass,20)
        glow("A vial's pool",(3.91,y,2.86),7,(1.,.53,.23),.25)
        box((4.25,y,3.46),(.42,.34,.396),bindings[(i+2)%7])
        for j in [-1,1]: box((4.025,y+j*.105,3.46),(.03,.038,.42),aged)
    for y,z in [(1.24,3.28),(2.94,4.02),(4.53,3.95),(-.57,2.2)]:
        lantern(4.074,y,z,4.96-z,1.04)
    for i in range(4):
        y=-1.97+i*.39
        box((4.4,y,1.22),(.77,.34,2.42),dark)
        for j in range(8):
            h=.185+j*.298
            box((3.986,y,h),(.051,.33,.26),oak)
            box((3.957,y,h),(.012,.15,.083),aged)
            box((3.921,y,h),(.054,.052,.052),brass)
    collection("East wall | singing coffer")
    c=Vector((4.049,2.18,1.13))
    block("Singing box",c+Z*.14,(.383,.609,.27),blue,.018)
    roof=[(.28*cos(t*pi/14),.18*sin(t*pi/14)) for t in range(15)]
    obj=prism("Curved lid",roof,-.19,.19,rosewood)
    obj.location=c+Z*.271
    obj.rotation_euler.z=pi*.5
    for x in (-.186,.0,.186):
        rail(c+Z*.271+X*x,Y*.28,Z*.181,1.,.008,brass,0,pi,14)
    for sign in (-1,1):
        rod(c+Y*sign*.197-X*.19+Z*.401,c+Y*sign*.197+X*.19+Z*.401,.014,.014,aged)
    compass(c-X*.193+Z*.355,-Y,Z,.072,12,brass,aged)
    for z in [.021,.259,.285]: box(c+Z*z,(.41,.622,.021),brass)
    for sign in [-1,1]:
        box(c+Y*.247*sign+Z*.136,(.397,.038,.27),aged)
    for x in [-.027,.0,.027]:
        box(c-X*.211+Y*x+Z*.235,(.025,.036,.102),brass)
    rim(c-X*.203+Z*.114,-Y,Z,.065,.009,brass,n=20)
    compass(c-X*.208+Z*.114,-Y,Z,.049,8,brass,light)
    collection("Planter")
    x,y=PLANTER_AT
    lathe("Terracotta",(x,y,BENCH),[(.131,0),(.146,.024),(.132,.055),(.181,.294),(.193,.300),
           (.196,.358),(.171,.375),(.176,.4),(.157,.4),(.155,.34)],verdigris,24)
    for z,r in [(.055,.139),(.287,.18),(.324,.195),(.366,.185)]:
        lathe("Planter bead",(x,y,BENCH+z),[(r,0),(r+.004,.006),(r,.013)],brass,24)
    soil=material("Rich loam",(.064,.029,.017))
    lathe("Potting soil",(x,y,1.523),[(.155,-.047),(.16,0)],soil,24)
    for i in range(14):
        a=tau*i/14
        p=Vector((x,y,1.31))+.161*(X*cos(a)+Y*sin(a))
        obj=box(p,(.016,.044,.044),brass,a)
        obj.rotation_euler.x=.785
    collection("Jug")
    glaze=material("Celadon glaze",(.09,.39,.52))
    c=Vector((4.,3.04,BENCH))
    lathe("Stoneware ewer",c,[(.096,0),(.115,.016),(.108,.04),(.147,.075),(.174,.142),(.167,.198),
        (.143,.24),(.09,.317),(.078,.348),(.086,.381),(.11,.394),(.102,.404),(.085,.398),(.073,.352)],glaze,32)
    for h,r in [(.042,.115),(.214,.166),(.348,.086),(.393,.112)]:
        lathe("Gilt lip",c+Z*h,[(r,0),(r,.009)],brass,28)
    pts=[c+Vector((0,.128+.124*sin(t*pi/16),.244+.115*cos(t*pi/16))) for t in range(17)]
    line("Loop handle",pts,.023,aged)
    line("Glazed spout",[c+Vector((0,-.11,.21)),c+Vector((0,-.183,.273)),c+Vector((0,-.208,.37)),
        c+Vector((0,-.24,.387))],.043,glaze)


def alembic():
    collection("Kettle")
    p=Vector((4.24,.94,0))
    lathe("Brazier",p,[(.408,0),(.425,.035),(.406,.103),(.365,.127),(.353,.19),(.399,.207),
        (.405,.243),(.349,.26)],stone,24)
    lathe("Coals",p,[(.326,.232),(.335,.301),(.237,.328)],iron,16)
    for i in range(3):
        v=(X*cos(tau*i/3)+Y*sin(tau*i/3))
        rod(p+v*.335+Z*.212,p+v*.235+Z*.65,.067,.076,aged)
    lathe("Rolled iron",p,[(.153,.487),(.251,.525),(.322,.596),(.376,.72),(.388,.814),
            (.379,.873),(.328,1.022),(.352,1.056),(.355,1.107),(.306,1.126),(.296,1.05),(.313,.951)],iron,36)
    for r,h in [(.379,.745),(.385,.867),(.333,.998),(.351,1.082)]:
        rail(p+Z*h,X,Y,r,.012,brass,n=40)
    for side in [-1,1]:
        rail(p+Y*side*.382+Z*.9,Y,Z,.113,.025,brass,n=26)
    for i in range(16):
        v=(X*cos(tau*i/16)+Y*sin(tau*i/16))
        box(p+v*.39+Z*.806,(.025,.055,.055),brass,tau*i/16).rotation_euler.x=pi/4
    lathe("Simmer",p,[(.305,1.066),(.303,1.086)],material("Elixir",(.061,.77,.51)), 40)
    for i in range(3):
        x=4.75
        y=.091+.24*i
        h=2.35+.44*i
        line("Still copper",[(x,y,0),(x,y,h-.21),(x,y+.035,h-.1),(x,y+.15,h),(x,1.58,h)],.043,aged)
        for z in [.41,1.16,1.24,2.039]:
            lathe("Collar",(x,y,z),[(.065,0),(.065,.06)],brass,12)
    for i in range(2):
        p0=Vector((4.63,.294+i*.48,1.72+.4*i))
        rim(p0,-Y,Z,.207,.207,brass,n=28)
        rim(p0-X*.009,-Y,Z,.173,.173,cream,n=28)
        for k in range(11):
            v=Z*sin(pi*k/10)+Y*cos(pi*k/10)
            rod(p0-X*.023+v*.119,p0-X*.023+v*.157,.013,.009,iron)
        rod(p0-X*.025,p0-X*.025+Y*(.104-.195*i)+Z*.098,.014,.012,ink)
    glow("Jade vapour",p+Z*1.359-X*.18,42,(.07,1,.65),.32)
    glow("Coal glow",p+Z*.396-X*.19,68,(1.,.24,.044),.28)
    collection("Fire")
    for i in range(17):
        a=tau*i/17
        q=p+(X*cos(a)+Y*sin(a))*(.25+.054*sin(i*8))
        flame=lathe("Peat flame",q+Z*.282,[(.048,0),(.064,.068),(.044,.14),
                    (.023,.21),(0,.297+.05*sin(i))],glass,7)
        flame.rotation_euler.x=.22*cos(i*5)


def ingredients():
    colours=[(.65,.039,.076),(.026,.49,.57),(.88,.365,.026),(.48,.14,.89),(.114,.56,.233),(.99,.59,.063)]
    vials=[[(.083,0),(.113,.024),(.144,.086),(.151,.146),(.122,.226),(.058,.267),(.048,.296),
             (.048,.34),(.065,.351),(.067,.372),(.044,.38)],
           [(.089,0),(.12,.039),(.12,.253),(.075,.315),(.044,.343),(.046,.382),(.068,.387),(.072,.41)],
           [(.077,0),(.127,.02),(.16,.135),(.153,.193),(.068,.248),(.06,.261),(.084,.279),(.08,.31)]]
    for i,rgb in enumerate(colours):
        collection("Dose"+str(i))
        mat=material("Tincture "+str(i),rgb,.22)
        c=Vector((4.10,1.86+.46*i,2.317))
        if i<3:
            profile=vials[i]
            lathe("Cut glass",c,profile,mat,[24,8,12][i])
            z=profile[-1][1]
            lathe("Stopper",c+Z*z,[(.04,0),(.051,.035),(.047,.048)],cork,12)
            for h,r in [(z-.038,profile[-2][0]),(.028,profile[1][0])]:
                rail(c+Z*h,X,Y,r,.009,brass,n=24)
            p=c-X*[.151,.122,.16][i]+Z*.14
            rim(p,-Y,Z,.068,.068,aged,n=16)
            compass(p-X*.004,-Y,Z,.055,[8,6,12][i],ivory,brass)
        elif i==3:
            for j in range(5):
                v=Vector((.054*cos(j*1.6),.038*(j-2),0))
                obj=lathe("Faceted shard",c+v,[(.033,0),(.062,.081),(.059,.258+.084*sin(j)),(.003,.357+.08*sin(j))],mat,6)
                obj.rotation_euler.x=(2-j)*.10
                for f in obj.data.polygons: f.use_smooth=False
        elif i==4:
            lathe("Bundle",c,[(.035,0),(.053,.044),(.049,.069)],brass,12)
            for j in [-1,0,1]:
                pts=[]
                for k in range(19):
                    a=k*.28
                    r=.064-.0027*k
                    pts.append(c+Vector((.024*j,j*.09+r*sin(a),.302-.069*abs(j)-r*cos(a))))
                line("Crozier",[c+Z*.054,pts[0]-Z*.067]+pts,.013,mat).data.bevel_resolution=1
                for k in range(5):
                    p=c+Z*(.076+k*.029)+Y*(j*.014*k)
                    v=Y*(-1 if k%2 else 1)
                    mesh("Frond",[p,p+Z*.055+v*.065,p+Z*.045+v*.096,p+v*.031],[(0,1,2),(0,2,3)],mat)
        else:
            lathe("Sunstone base",c,[(.097,0),(.106,.024),(.038,.093)],aged,12)
            q=c+Z*.174
            oval("Sunstone",q,(.108,)*3,mat)
            for j in [-1,1]:
                rail(q,X*.7+Y*.714,(X*.714-Y*.7)*.66+Z*(.75*j),.155,.009,brass,n=32)
            compass(q-X*.11,-Y,Z,.071,12,ivory,light)


def settle():
    collection("South wall | wheeled chaise")
    block("Frame",(0,-1.825,.20),(2.61,.764,.344),oak,.042)
    box((0,-1.432,.28),(2.61,.032,.029),brass)
    block("Back",(0,-2.163,.83),(2.672,.183,1.242),dark,.067)
    for i in range(-4,5):
        block("Channel tuft",(i*.28,-2.103,.926),(.294,.178,.89),cloth,.072)
        oval("Stud",(i*.28,-2.009,1.044),(.019,.011,.018),brass)
    for x in [-.826,0,.826]:
        block("Cushion",(x,-1.781,.425),(.829,.745,.198),cloth,.065)
    for sign in [-1,1]:
        block("Bolster",(sign*1.234,-1.79,.532),(.193,.713,.436),cloth,.089)
        for y in [-2.064,-1.462]:
            lathe("Post",(sign*1.25,y,0),[(.076,0),(.055,.16),(.054,.62),(.071,.69),(.049,.75)],oak,12)
            oval("Boss",(sign*1.25,y,.771),(.058,)*3,brass)
    for x in [-.8,0,.8]:
        compass((x,-1.414,.159),X,Z,.106,8,brass,aged)


deck_and_vault()
opening()
shelves()
benches()
alembic()
ingredients()
settle()
window_light("Dusk through the arch",(0,4.74,2.98),(7.75,4.40),470,(.49,.61,1.))
window_light("Zenith",(0,.8,5.25),(5.,5.),360,(.54,.64,1.),(0,0,0))
glow("Armillary bounce",(-2.79,.3,1.8),103,(1,.54,.32),1.04)
glow("Alchemist",(3.14,2.58,1.82),107,(1,.56,.24),.74)
glow("Seat lamp",(0,-1.70,2.56),82,(1,.60,.31),.86)
finish("attic")
