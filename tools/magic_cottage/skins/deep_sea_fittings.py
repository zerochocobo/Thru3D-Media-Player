"""Pressure gallery joinery and the two navigator's work tables, in metres."""
import math
import random

from mathutils import Matrix, Vector
from hall_mesh import block, material, mesh
from skin_kit import glow

Z = Vector((0, 0, 1))
TAU = math.tau
I = Matrix.Identity(3)


def turn(a):
    return Matrix.Rotation(a, 3, "Z")


def deck(soup, wood, brass, iron, width, aft, fore):
    # Separate boards with a narrow black caulking bed. Subdivide towards
    # the seat so there are vertices to receive the cast shadows of furniture.
    rng = random.Random(618)
    points, quads, coords = [], [], []
    pitch = width * 2 / 53
    for col in range(53):
        x = -width + col * pitch
        y = aft
        while y < fore:
            end = min(fore, y + rng.uniform(1.46, 2.54))
            if fore-end < .48:
                end = fore
            dx, dy = rng.random(), rng.random()
            near = abs(x) < 2.85 and y < 1.3 and end > -2.9
            nx, ny = (2 if near else 1), math.ceil((end-y)/(.096 if near else .238))
            for j in range(ny+1):
                for i in range(nx+1):
                    px = x + .0024 + (pitch-.0048)*i/nx
                    py = y + .002 + (end-y-.004)*j/ny
                    index = len(points)
                    points.append((px,py,0))
                    coords.append((dx+(px-x)*.59,dy+(py-y)*.46))
                    if i and j:
                        quads.append((index-nx-2,index-nx-1,index,index-1))
            y = end
    top = mesh("Teak planks",points,quads,wood)
    uv = top.data.uv_layers.new(name="Plank")
    for corner in top.data.loops:
        uv.data[corner.index].uv = coords[corner.vertex_index]
    soup(iron).box((0,(fore+aft)*.5,-.026),(width*2,fore-aft,.024))
    # Two parallel brass boundaries, with a dark strip between the metals.
    for s in (-1,1):
        for x, w in [(3.19,.026),(3.28,.011)]:
            soup(brass).rail((x*s,aft, .004),(x*s,fore,.004),w,.008,28)
        for i in range(22):
            soup(brass).stud((3.235*s,aft+.18+i*.42,.006),.017,Z)
    # A stepped bezel, radial minute marks and a raised boss around the existing rose.
    c = Vector((0,2.19,.008))
    for radius, w in [(1.655,.017),(1.707,.008),(.53,.012),(.565,.006)]:
        for j in range(112):
            a, b = TAU*j/112,TAU*(j+1)/112
            def at(t,r):
                return c + Vector((math.sin(t)*r,math.cos(t)*r,0))
            soup(brass).add([at(a,radius),at(b,radius),at(b,radius+w),at(a,radius+w)],[(0,1,2,3)])
    soup(brass).spin(c,[(.155,.007),(.15,.018),(.12,.02),(.112,.026),(.03,.031)],32)


def sill(soup, brass, timber, shadow, lamp, fore):
    # Louvred apron beneath the existing low bow rail. Keep the view of the wreck.
    def band(y,z,depth,height,mat):
        soup(mat).rail((-5.86,y,z),(5.86,y,z),depth,height,40)
    band(fore-.17,.336,.078,.055,timber)
    band(fore-.198,.354,.03,.014,brass)
    band(fore-.178,.298,.012,.012,lamp)
    band(fore-.201,.128,.057,.041,shadow)
    band(fore-.232,.144,.017,.012,brass)
    band(fore-.212,.058,.113,.08,timber)
    band(fore-.273,.09,.022,.018,brass)
    for i in range(-6,6):
        x = (i+.5)*.865
        for j in range(7):
            soup(timber).box((x+(j-3)*.107,fore-.17,.223),(.095,.036,.143))
        for s in (-1,1):
            soup(brass).box((x+s*.378,fore-.204,.224),(.014,.027,.138))
    for j in range(-6,7):
        soup(brass).box((.865*j,fore-.23,.335),(.106,.05,.037))
        soup(brass).stud((.865*j,fore-.261,.335),.02,(0,-1,0))
    for s in (-1,1):
        for z,w,h,mat in [(.714,.098,.04,timber),(.68,.068,.012,lamp),
                          (.627,.052,.022,brass),(.23,.065,.036,brass),(.117,.116,.067,timber)]:
            soup(mat).rail((5.70*s,-3.25,z),(5.70*s,5.74,z),w,h,30)
        for j in range(33):
            soup(timber).box((5.728*s,-3.1+.27*j,.433),(.074,.25,.34))
            soup(brass).stud((5.688*s,-3.1+.27*j,.435),.019,(-s,0,0))
    for x in (-4.55,-2.32,0,2.32,4.55):
        glow("Light below bow rail",(x,fore-.33,.268),2.6,(1.,.43,.14),.31)


def stations(soup,room):
    # Desk-local X runs to the sitter's right, Y away from the sitter.
    wood = material("Chart walnut",(.32,.102,.04))
    ink = material("Chart ink",(.014,.032,.052))
    blue = material("Chart navy",(.022,.107,.135))
    russet = material("Chart oxblood",(.33,.055,.023))
    gold = material("Chart bronze",(.63,.32,.079))
    edge = material("Chart gilt",(.91,.59,.215))
    ivory = material("Chart pages",(.71,.51,.26))
    paper = material("Chart vellum",(.53,.401,.237))
    face = material("Compass enamel",(.65,.47,.25))
    sea = material("Chart mineral",(.062,.263,.228))
    red = material("Chart vermilion",(.86,.088,.024))
    glow_mat = material("Chart opal",(1.,.61,.23),glow=2.1)
    for s in (-1,1):
        room("PortDesk" if s<0 else "StarboardDesk")
        basis = turn(-s*math.radians(47.8))
        origin = Vector((-1.76,-.22,.782) if s<0 else (1.844,-.293,.782))
        def at(p):
            return origin + basis @ Vector(p)
        def box(p,d,m,r=I):
            soup(m).box(at(p),d,basis@r)
        def rounded(p,d,m,bevel=.008,r=I):
            obj = block("Joinery",at(p),d,m,bevel)
            obj.rotation_euler = (basis@r).to_euler()
        def rod(a,b,r,m,sides=8,tip=None):
            soup(m).rod(at(a),at(b),r,sides,tip)
        def spin(p,profile,m,sides=24,r=I):
            soup(m).spin(at(p),profile,sides,basis@r)
        def ring(p,radius,wire,m,rotation=I,sides=32):
            soup(m).hoop(at(p),radius,wire,basis@rotation,sides,5)
        def polygon(points,m):
            soup(m).add([at(p) for p in points],[tuple(range(len(points)))])
        # Raised brass lipping, drawers, turned pulls, fluted pedestal and broad foot.
        rounded((0,0,-.046),(1.16,.68,.087),wood,.024)
        rounded((0,0,-.049),(1.165,.685,.013),gold,.005)
        # Grid the writing pad so the lamp pool and shadows reach the centre.
        pad = [at(((i-18)*.031,(j-10)*.032,.0025)) for j in range(21) for i in range(37)]
        soup(blue).add(pad,[(i,i+1,i+38,i+37) for i in range(740) if i%37<36])
        for side in (-1,1):
            box((0,side*.301,.003),(1.07,.005,.003),edge)
            box((side*.535,0,.003),(.005,.60,.003),edge)
            rounded((side*.233,-.012,-.147),(.454,.543,.112),wood,.01)
            box((side*.233,-.286,-.147),(.39,.01,.074),ink)
            box((side*.233,-.294,-.147),(.373,.01,.063),russet)
            rod((side*.233,-.295,-.147),(side*.233,-.324,-.147),.014,gold)
            rod((side*.233,-.324,-.147),(side*.233,-.339,-.147),.025,edge,14)
        spin((0,0,0),[(.308,-.781),(.313,-.754),(.25,-.725),(.218,-.707),(.125,-.65),
                      (.099,-.583),(.081,-.335),(.145,-.26),(.238,-.21),(.226,-.197)],wood,24)
        for height,r in [(-.748,.304),(-.702,.219),(-.58,.104),(-.349,.09),(-.236,.199)]:
            spin((0,0,height),[(r,-.011),(r+.006,0),(r,.012)],gold,20)
        for j in range(12):
            a = j*TAU/12
            rod((.098*math.cos(a),.098*math.sin(a),-.581),
                (.083*math.cos(a),.083*math.sin(a),-.345),.006,gold,5)

        def book(x,y,z,a,w,h,m):
            r = turn(a)
            def b(dx,dy,dz,wx,wy,wz,mat):
                box(Vector((x,y,z))+r@Vector((dx,dy,dz)),(wx,wy,wz),mat,r)
            b(0,0,.031,w-.013,h-.016,.052,ivory)
            for level in (.005,.059):
                b(0,0,level,w,h,.009,m)
            b(0,-h*.5,.032,w,.021,.055,m)
            for dx in (-.41,-.35,.35,.41):
                b(dx*w,-h*.5-.001,.032,.005,.024,.058,gold)
            b(0,-h*.5-.012,.032,w*.37,.003,.026,gold)
            b(0,-h*.5-.014,.032,w*.34,.002,.019,ink)
            for side in (-1,1):
                b(0,side*(h*.5-.019),.064,w-.038,.004,.002,edge)
                b(side*(w*.5-.019),0,.064,.004,h-.038,.002,edge)

        if s < 0:
            # Warm maritime cage lamp with milk glass, crown vents and a carrying bail.
            x,y=-.345,.103
            spin((x,y,0),[(.129,.006),(.132,.021),(.11,.032),(.092,.055),(.064,.065),
                          (.053,.102),(.091,.116),(.098,.137)],gold,28)
            spin((x,y,0),[(.08,.135),(.095,.163),(.09,.299),(.068,.343)],glow_mat,24)
            spin((x,y,0),[(.104,.325),(.112,.342),(.108,.352),(.053,.396),(.052,.438),
                          (.064,.445),(.053,.457),(.017,.469)],gold,28)
            for h,radius in [(.027,.124),(.128,.098),(.222,.098),(.33,.102),(.349,.114),(.433,.052)]:
                ring((x,y,h),radius,.005,edge)
            for j in range(8):
                a=j*TAU/8
                dx,dy=math.cos(a),math.sin(a)
                rod((x+.098*dx,y+.098*dy,.126),(x+.105*dx,y+.105*dy,.341),.005,gold,6)
                box((x+.052*dx,y+.052*dy,.417),(.008,.015,.022),ink,turn(a))
            ring((x,y,.476),.052,.007,gold,Matrix.Rotation(math.pi/2,3,"X"),20)
            glow("Chart lamp",at((x+.082,y-.10,.243)),3.3,(1.,.46,.17),.135)
            book(.218,.065,.006,.08,.515,.387,russet)
            book(.226,.053,.071,-.075,.478,.373,blue)
            # A tilted writing board, ink soundings, two island contours and dividers.
            board=Matrix.Rotation(.27,3,"X")
            center=Vector((.145,-.019,.206))
            def page(x,y,z=0):
                return center+board@Vector((x,y,z))
            for dx in (-.041,.341):
                rod((dx,.176,.131),(dx,.176,.24),.012,gold)
                rod((dx,-.103,.131),(dx,-.103,.166),.012,gold)
            box(page(0,0,-.012),(.661,.475,.02),wood,board)
            box(page(0,0),(.644,.468,.006),paper,board)
            for side in (-1,1):
                box(page(0,.209*side,.004),(.598,.003,.001),russet,board)
                box(page(.298*side,0,.004),(.003,.42,.001),russet,board)
            for j in range(-4,5):
                box(page(j*.06,0,.004),(.0014,.41,.0008),ivory,board)
            for j in range(-3,4):
                box(page(0,j*.055,.004),(.59,.0014,.0008),ivory,board)
            for cx,cy,r,phase in [(-.121,.03,.111,0),(.106,-.065,.076,1.1),(-.018,.147,.04,.76)]:
                for j in range(27):
                    def coast(k,scale):
                        a=k*TAU/27
                        d=r*scale*(1+.19*math.sin(3*a+phase)+.12*math.cos(7*a))
                        return page(cx+1.19*d*math.cos(a),cy+.76*d*math.sin(a),.005)
                    polygon([page(cx,cy,.005),coast(j,.92),coast(j+1,.92)],sea)
                    polygon([coast(j,1),coast(j,1.03),coast(j+1,1.03),coast(j+1,1)],blue)
            for j in range(8):
                a=j*TAU/8
                def wind(k,w):
                    return page(.207+w*math.cos(k),.116+w*math.sin(k),.006)
                polygon([wind(a-.30,.015),wind(a+.30,.015),wind(a,.059 if j%2==0 else .04)],red if j==2 else ink)
            pivot=page(-.019,.119,.017)
            for tip in [page(-.192,-.107,.01),page(.086,-.143,.01)]:
                rod(pivot,tip,.013,gold,8,.002)
                rod(pivot,pivot.lerp(tip,.57),.009,edge)
            spin(pivot,[(.023,-.009),(.026,.004),(.017,.013)],gold,18,board)
            spin(pivot,[(.008,.013),(.008,.018)],ink,10,board)
        else:
            # Nautical compass on an inclined binnacle. Independent bezel and dial.
            x,y=-.193,.037
            spin((x,y+.062,0),[(.194,.003),(.196,.027),(.134,.046),(.066,.078),(.049,.176)],wood,26)
            ring((x,y+.062,.034),.168,.01,gold)
            r = Matrix.Rotation(.86,3,"X")
            def dial(a,b,c):
                return Vector((x,y,.233))+r@Vector((a,b,c))
            spin((x,y,.233),[(.171,-.082),(.21,-.042),(.204,.022),(.184,.026)],gold,40,r)
            spin((x,y,.233),[(.182,.025),(.182,.032)],face,40,r)
            ring(dial(0,0,.035),.183,.009,edge,r,40)
            ring(dial(0,0,.035),.141,.002,ink,r,48)
            for j in range(48):
                a=j*TAU/48
                box(dial(.161*math.sin(a),.161*math.cos(a),.034),(.007,.024 if j%3==0 else .012,.002),ink,r@turn(-a))
                if j%6==0:
                    def star(t,l):
                        return dial(math.sin(t)*l,math.cos(t)*l,.036)
                    polygon([star(a-.45,.032),star(a,.116),star(a+.45,.032)],blue)
                    polygon([dial(0,0,.037),star(a,.116),star(a+.45,.032)],gold)
            for side,mat in [(-1,ink),(1,red)]:
                polygon([dial(-.017,.007,.04),dial(.017,-.007,.04),dial(.057*side,.137*side,.04)],mat)
            spin(dial(0,0,.04),[(.02,0),(.019,.009),(.009,.014)],edge,14,r)
            book(.259,.014,.007,-.14,.44,.308,blue)
            book(.264,.018,.072,.064,.399,.3,russet)
            # A collapsed spyglass with a leather grip and separate coloured lens.
            r=turn(.33)@Matrix.Rotation(math.pi/2,3,"Y")
            def barrel(k):
                return Vector((.258,.012,.192))+r@Vector((0,0,k))
            for a,b,radius,m in [(-.27,-.212,.063,gold),(-.212,-.097,.051,ink),
                                (-.097,.132,.041,gold),(.132,.207,.034,blue),(.207,.253,.028,edge)]:
                rod(barrel(a),barrel(b),radius,m,18)
                ring(barrel(a),radius,.005,edge,r,18)
            rod(barrel(-.274),barrel(-.271),.051,sea,20)
            rod(barrel(.252),barrel(.264),.032,ink,18)
            for j in [-.197,-.17,-.131,-.11,.008,.091,.122,.19]:
                ring(barrel(j),.052 if j<-.10 else (.042 if j<.13 else .035),.003,gold,r,18)
            glow("Binnacle light",at((-.28,-.213,.519)),1.8,(1.,.59,.235),.17)
