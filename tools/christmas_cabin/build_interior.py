"""Build the fixed-seat cabin's static meshes and bake soft light into their vertices.

Run Blender in background with --python tools/christmas_cabin/build_interior.py,
then run pack_interior.gd in the Godot project. Coordinates here are Godot metres.
"""

import math
from contextlib import contextmanager
import random
import struct
from pathlib import Path

from mathutils import Matrix, Vector
from mathutils.bvhtree import BVHTree


ROOT = Path(__file__).resolve().parents[2]
BUILD = ROOT / "build/christmas-cabin"
BUILD.mkdir(parents=True, exist_ok=True)
SLOTS = ["planks", "grain", "stone", "plaid", "rug", "plain", "scenery", "fire"]
groups = {key: [[], []] for key in SLOTS}
polygons = []
world = []
rng = random.Random(221225)
V = Vector
UP = V((0, 1, 0))
WHITE = (1, 1, 1)
WOOD = (.88, .82, .74)
DARK_WOOD = (.57, .46, .38)
IRON = (.18, .16, .14)
BRASS = (.77, .57, .29)


pose = None


@contextmanager
def placed(origin, yaw):
    global pose
    previous = pose
    pose = V(origin), Matrix.Rotation(math.radians(yaw), 3, "Y")
    try:
        yield
    finally:
        pose = previous


def polygon(points, uv, mat, tint=WHITE, glow=False, normals=None):
    """Counterclockwise looking at the front; Godot uses the opposite winding."""
    pts = list(map(V, points))
    if pose is not None:
        origin, rotation = pose
        pts = [origin + rotation @ p for p in pts]
        if normals:
            normals = [rotation @ n for n in normals]
    normal = (pts[1] - pts[0]).cross(pts[2] - pts[0]).normalized()
    verts, inds = groups[mat]
    start = len(verts)
    for i, (pt, texcoord) in enumerate(zip(pts, uv)):
        verts.append((pt, normals[i] if normals else normal, texcoord, tint, glow))
    for i in range(1, len(pts) - 1):
        inds.extend((start, start + i + 1, start + i))
    if not glow:
        polygons.append(tuple(range(len(world), len(world) + len(pts))))
        world.extend(pts)


def panel(center, u, v, mat, tint=WHITE, uv=None, step=.55, glow=False):
    """One-sided subdivided rectangle. u is horizontal; v points to texture top."""
    c, u, v = V(center), V(u), V(v)
    if uv is None:
        uv = (0, 0, u.length / 1.95, v.length / 1.45)
    ox, oy, su, sv = uv
    nx, ny = max(1, math.ceil(u.length / step)), max(1, math.ceil(v.length / step))
    for iy in range(ny):
        for ix in range(nx):
            coords = [(ix/nx, iy/ny), ((ix+1)/nx, iy/ny),
                      ((ix+1)/nx, (iy+1)/ny), (ix/nx, (iy+1)/ny)]
            polygon([c + u*(x-.5) + v*(y-.5) for x, y in coords],
                    [(ox+x*su, oy+(1-y)*sv) for x, y in coords], mat, tint, glow)


def box(center, size, mat="grain", tint=WOOD, step=.65, axes=None, glow=False):
    c = V(center)
    axes = axes or (V((1,0,0)), UP, V((0,0,1)))
    a, b, d = [V(axis)*length for axis, length in zip(axes, size)]
    for n,u,v in [(d,a,b), (-d,-a,b), (a,-d,b), (-a,d,b), (b,a,-d), (-b,a,d)]:
        # Long hewn members have continuous grain along their longest edge.
        if mat == "grain" and v.length > u.length:
            u, v = v, -u
        panel(c+n*.5, u, v, mat, tint, step=step, glow=glow)


def beam(a, b, width, depth, tint=DARK_WOOD):
    a, b = V(a), V(b)
    axis = (b-a).normalized()
    across = V((0,0,1)) if abs(axis.z)<.9 else V((1,0,0))
    vertical = across.cross(axis).normalized()
    across = axis.cross(vertical)
    box((a+b)*.5, ((b-a).length, width, depth), "grain", tint, axes=(axis, vertical, across))


def lathe(center, profile, mat, tint, sides=20, glow=False, translucent_shade=False):
    """Turn a profile of (height, radius) points about Y."""
    c = V(center)
    for (h0,r0),(h1,r1) in zip(profile,profile[1:]):
        for j in range(sides):
            pts, uv, normals = [], [], []
            for s,h,r in [(j,h0,r0),(j,h1,r1),(j+1,h1,r1),(j+1,h0,r0)]:
                angle = math.tau*s/sides
                radial = V((math.cos(angle),0,math.sin(angle)))
                pts.append(c+radial*r+UP*h)
                uv.append((s/sides, -h))
                normals.append((radial*(h1-h0) - UP*(r1-r0)).normalized())
            color=tint
            if translucent_shade:
                mid_angle=math.tau*(j+.5)/sides
                profile_height=profile[-1][0]-profile[0][0]
                along=((h1+h0)*.5-profile[0][0])/profile_height
                soft=.85+.07*math.cos(mid_angle+.74)+.075*math.sin(along*math.pi)
                color=tuple(value*soft for value in tint)
            polygon(pts, uv, mat, color, glow, normals)


def padded(center, size, mat, tint, exponent=.37):
    """A stuffed superellipsoid with softly rounded corners and a sewn perimeter."""
    c, half = V(center), V(size)*.5
    def point(lat, lon):
        if abs(abs(lat)-math.pi*.5)<1e-8:
            direction=UP*math.copysign(1,lat)
            return c+direction*half.y,direction
        def power(x):
            return math.copysign(abs(x)**exponent, x)
        p = V((power(math.cos(lat))*power(math.cos(lon)), power(math.sin(lat)),
               power(math.cos(lat))*power(math.sin(lon))))
        norm = V([math.copysign(abs(k)**(2/exponent-1), k)/a for k,a in zip(p, half)]).normalized()
        return c+p*half, norm
    for ring in range(8):
        for j in range(24):
            pts, uvs, normals = [], [], []
            corners=[(j,ring),(j,ring+1),(j+1,ring+1),(j+1,ring)]
            if ring==0: corners.pop()
            if ring==7: corners.pop(2)
            for s,t in corners:
                lat = -math.pi*.5 + math.pi*t/8
                p,n = point(lat,math.tau*s/24)
                pts.append(p)
                normals.append(n)
                # Project near-horizontal cushions from above and upright cushions from the front.
                if mat == "wool":
                    across = (p.z-c.z)/half.z if half.z>half.x*1.5 else (p.x-c.x)/half.x
                    up = (p.z-c.z)/half.z if half.y<half.z and half.z<=half.x*1.5 else (c.y-p.y)/half.y
                    uvs.append((.5+.46*across,.819+.158*up))
                    continue
                uvs.append(((p.x-c.x)*2.1, (p.z-c.z if half.y<half.z else c.y-p.y)*2.1))
            polygon(pts,uvs,"rug" if mat=="wool" else mat,tint,normals=normals)


def room_shell():
    # Same 9 x 7.2 m floor, 3.5 m eaves and 5.2 m ridge as the magic cottage master.
    panel((0,0,-1.3),(0,0,7.2),(9,0,0),"planks",(.76,.75,.74),uv=(.05,0,3.2,6.9),step=.20)
    for sign in (-1,1):
        # Roof slopes; front-facing gables close the volumes above both end walls.
        panel((sign*2.25,4.35,-1.3),(0,0,-7.2),(4.5,-sign*1.7,0),"planks",(.81,.7,.61),
              uv=(0,0,3.6,3.1))
    for z, front in [(-4.90,1),(2.30,-1)]:
        def wall(x0,x1,y0,y1):
            panel(((x0+x1)*.5,(y0+y1)*.5,z),((x1-x0)*front,0,0),(0,y1-y0,0),"planks",
                  (.88,.82,.76),uv=(x0/2.3,-y1/1.50,(x1-x0)/2.3,(y1-y0)/1.50),step=.235)
        if front == 1:
            wall(-4.5,-4.19,0,3.5)
            wall(-4.19,-2.82,0,.83)
            wall(-4.19,-2.82,3.09,3.5)
            wall(-2.82,4.5,0,3.5)
        else:
            wall(-4.5,4.5,0,3.5)
        # Sample the illuminated gable in rows so the pools above the garland
        # can taper off into the rafters without adding wall-light meshes.
        for side in [-1,1]:
            rows=8
            for row in range(rows):
                y0=3.5+1.7*row/rows
                y1=3.5+1.7*(row+1)/rows
                w0=4.5*(1-row/rows)
                w1=4.5*(1-(row+1)/rows)
                for col in range(10):
                    lo,hi=col/10,(col+1)/10
                    pts=[(side*lo*w0,y0,z),(side*hi*w0,y0,z),(side*hi*w1,y1,z)]
                    if w1>0: pts.append((side*lo*w1,y1,z))
                    if side!=front: pts.reverse()
                    polygon(pts,[(xx/2.3,-yy/1.5) for xx,yy,_ in pts],"planks",(.89,.81,.72))
        for x in [-4.45,-2.70,2.70,4.45]:
            box((x,1.75,z+front*.045),(.12,3.5,.10),"grain",DARK_WOOD)
        box((0,3.48,z+front*.060),(9,.16,.14),"grain",DARK_WOOD)
    # Timber walls are physically cut around the openings: the landscape stands beyond the glazing.
    for sign in [-1,1]:
        z0,z1 = (-2.95,.12) if sign < 0 else (-2.46,-.13)
        y0,y1 = .91,2.85
        def side(a,b,low,high):
            panel((sign*4.5,(low+high)*.5,(a+b)*.5),(0,0,(b-a)*sign),(0,high-low,0),"planks",
                  (.92,.87,.81),uv=(a/2.3,-high/1.5,(b-a)/2.3,(high-low)/1.5),step=.25)
        side(-4.9,z0,0,3.5)
        side(z1,2.30,0,3.5)
        side(z0,z1,0,y0)
        side(z0,z1,y1,3.5)
        x = sign*4.47
        for y,h in [(.10,.20),(3.42,.17)]:
            box((x,y,-1.3),(.13,h,7.2),"grain",DARK_WOOD)
        window((x,(y0+y1)*.5,(z0+z1)*.5),V((0,0,sign)),z1-z0,y1-y0)
        # Green painted wainscot below the windows grounds the warm wood grain.
        # The moulded cap catches lamplight. Room placement remains collision-free.
        interior_x=sign*4.427
        panel((interior_x,.49,-1.30),(0,0,sign*7.2),(0,.72,0),"grain",(.45,.54,.42),
              uv=(0,0,3.6,.55),step=.31)
        for center_y,width in [(.17,.066),(.737,.057),(.809,.078)]:
            box((sign*4.39,center_y,-1.30),(.063,width,7.2),"grain",
                (.56,.61,.47) if center_y<.80 else (.80,.68,.46))
        for i in range(13):
            zz=-4.81+i*.57
            box((sign*4.402,.46,zz),(.04,.52,.034),"grain",(.54,.59,.45))
    window((-3.505,1.96,-4.88),V((1,0,0)),1.37,2.26)
    for z in [-4.68,-2.32,.02,2.15]:
        for s in [-1,1]:
            beam((s*4.47,3.39,z),(0,5.08,z),.19,.22)
            beam((s*4.39,2.78,z),(s*3.68,3.69,z),.135,.135)
        if z not in (-4.68,2.15):
            beam((-1.31,4.54,z),(1.31,4.54,z),.13,.145)
    box((0,5.07,-1.3),(.24,.22,7.2),"grain",DARK_WOOD)


def window(center, u, w, h):
    c=V(center)
    n=u.cross(UP)
    def bar(offset, widths, mat="grain", tint=DARK_WOOD):
        dx,dy,dz=offset
        box(c+u*dx+UP*dy+n*dz,widths,mat,tint,axes=(u,UP,n))
    for sign in (-1,1):
        bar((sign*w*.5,0,.025),(.13,h+.18,.16))
        bar((0,sign*h*.5,.025),(w+.23,.13,.16))
        bar((sign*(w*.5+.072),0,.055),(.032,h+.22,.066),"grain",(.91,.75,.54))
        bar((0,sign*(h*.5+.078),.055),(w+.28,.031,.066),"grain",(.91,.75,.54))
        bar((sign*(w*.5-.07),0,-.04),(.045,h-.09,.08),"plain",IRON)
    bar((0,-h*.5-.045,.08),(w+.33,.105,.31),"grain",WOOD)
    panes = 3 if w>2 else 2
    for i in range(1,panes):
        bar((w*(i/panes-.5),0,-.03),(.042,h-.10,.075))
    bar((0,h*.11,-.03),(w-.1,.044,.075))
    # Overscan the window for natural binocular separation and leaning from the fixed seat.
    eye=V((0,1.15,1.82))
    distant=eye+(c-eye)*2.1
    crop=(.04,.09,.84,.82) if w>2.5 else ((.35,.12,.59,.78) if w>2 else (.10,.09,.44,.83))
    panel(distant,u*w*2.60,UP*h*2.6,"scenery",(.76,.84,.94),uv=crop,step=30,glow=True)


def projection_wall():
    # Video is a separate playback-owned surface at z=-4.725. The dark surround
    # leaves 5.28 x 3.10 m clear even at maximum scale.
    box((0,1.75,-4.788),(5.28,3.10,.07),"plain",(.055,.058,.062))
    for x in [-2.675,2.675]: box((x,1.75,-4.78),(.065,3.23,.077),"grain",(.60,.51,.41))
    for y in [.166,3.334]: box((0,y,-4.78),(5.42,.065,.077),"grain",(.60,.51,.41))


def stone(center, size, tint, outward=1):
    """Uneven bed and split faces. The side return uses the same courses as the front."""
    c=V(center)
    w,h,d=size
    m=min(w,h)*rng.uniform(.11,.23)
    l,r,t,b=-w*.5,w*.5,h*.5,-h*.5
    outline=[(l+m*.72,b),(r-m*1.48,b),(r,b+m),(r,t-m*.54),(r-m*.76,t),
             (l+m*1.54,t),(l,t-m*.84),(l,b+m*1.42)]
    outline=[(xx+rng.uniform(-.007,.007), yy+rng.uniform(-.010,.010)) for xx, yy in outline]
    def oriented(xx,yy,zz):
        return c+(V((xx,yy,zz)) if outward == 1 else V((-zz,yy,xx)))
    back=[oriented(xx,yy,-d*.5) for xx,yy in outline]
    shoulders=[oriented(xx,yy,d*.5-.021) for xx,yy in outline]
    face=[oriented(xx*.94,yy*.90,d*.5+rng.uniform(-.007,.007)) for xx,yy in outline]
    def poly(pts):
        polygon(pts,[(p.x*.98+p.z*.65,-p.y*.91) for p in pts],"stone",tint)
    poly(face)
    for j in range(8):
        k=(j+1)%8
        poly([back[j],back[k],shoulders[k],shoulders[j]])
        poly([shoulders[j],shoulders[k],face[k],face[j]])


def hearth():
    x,z=3.63,-3.89
    # Opening is set back from the masonry jambs. The flame plate is opaque;
    # the cheeks, grate, mantel and slate hearth provide depth around it in stereo.
    box((x,.075,z-.12),(1.72,.15,1.22),"stone",(.65,.61,.56))
    box((x,.145,z-.16),(1.62,.09,1.07),"stone",(.83,.80,.75))
    for s in [-1,1]:
        box((x+s*.655,.65,z-.41),(.29,1.03,.98),"stone",(.43,.38,.32))
        y=.18
        while y<1.064:
            h=min(1.064-y,rng.uniform(.13,.24))
            k=rng.uniform(.60,.82)
            stone((x+s*.646,y+h*.5,z+.063),(.32+rng.uniform(-.01,.019),h-.004,.17),
                  (k,k*.94,k*.87))
            y+=h
    # A single smoked lintel spans the open fire, bedded into both stone piers.
    box((x,1.19,z-.41),(1.55,.26,.98),"stone",(.42,.37,.31))
    stone((x,1.18,z+.067),(1.60,.225,.21),(.57,.49,.42))
    box((x,1.38,z-.35),(1.76,.16,1.17),"grain",(.84,.67,.47))
    # Rough courses follow a battered smoke breast, becoming a narrow flue which
    # continues beyond the sloping roof. Face and return stones span alternate joints.
    y=1.455
    row=0
    while y < 4.12:
        h=rng.choice([.123,.151,.17,.19,.206,.224])
        taper=min(1,max(0,(y-1.70)/1.16))
        width=1.46-.62*taper
        front=-4.09-.23*taper
        depth=front+4.89
        box((x,y+h*.5,-4.89+depth*.5),(width-.05,h,depth),"stone",(.39,.35,.30))
        pieces=max(2,round(width/(.31 if row%2 else .43)))
        cuts=[-width*.5]+[-width*.5+width*j/pieces+rng.uniform(-.10,.10) for j in range(1,pieces)]+[width*.5]
        for a,b in zip(cuts,cuts[1:]):
            k=rng.uniform(.44,.74)
            stone((x+(a+b)*.5,y+h*.5,front+rng.uniform(-.016,.012)),
                  (b-a-.005,h-.005,rng.uniform(.063,.11)),(k,k*.94,k*.85))
        cuts=[0,depth*.48+rng.uniform(-.07,.07),depth]
        for a,b in zip(cuts,cuts[1:]):
            k=rng.uniform(.46,.63)
            stone((x-width*.5,y+h*.5,-4.89+(a+b)*.5),(b-a-.008,h-.006,.068),(k,k*.93,k*.86),-1)
        y+=h
        row+=1
    # Cast iron reveal and reflected glow at its lip.
    box((x,.68,z-.45),(1.0,1.03,.15),"plain",(.075,.056,.044))
    panel((x,.643,z+.008),(1.10,0,0),(0,.88,0),"fire",WHITE,uv=(.02,.14,.97,.85),step=2,glow=True)
    for s in [-1,1]:
        box((x+s*.46,.54,z-.13),(.045,.74,.25),"plain",IRON)
    box((x,.24,z-.11),(.99,.038,.27),"plain",IRON)
    for k in range(7):
        box((x+(k-3)*.135,.275,z+.028),(.025,.12,.026),"plain",(.31,.22,.13))


def furniture():
    # The open carpet belongs to the viewer; seats follow the perimeter.
    box((0,.25,1.75),(2.34,.31,.90),"grain",(.64,.50,.37))
    for x in [-.78,0,.78]:
        padded((x,.45,1.72),(.775,.23,.83),"wool",(.48,.56,.43))
        padded((x,.69,2.155),(.77,.57,.175),"wool",(.45,.53,.40))
    for x in [-1.16,1.16]:
        padded((x,.55,1.73),(.24,.44,.94),"wool",(.38,.47,.34))
    padded((-.85,.71,2.008),(.44,.42,.24),"plaid",(.93,.85,.74))
    padded((.88,.72,2.014),(.46,.43,.24),"wool",(.68,.30,.24))
    box((-4.10,.51,-1.39),(.70,.115,3.01),"grain",WOOD)
    for z in [-2.52,-.24]:
        box((-4.10,.24,z),(.51,.48,.14),"grain",DARK_WOOD)
    padded((-4.09,.63,-1.44),(.70,.18,2.82),"wool",(.60,.65,.49))
    for z,tint in [(-2.23,(.69,.32,.25)),(-1.72,(.72,.62,.43))]:
        padded((-4.27,.89,z),(.24,.45,.50),"wool",tint,.56)
    # The tartan throw rolls over the edge and gathers in soft folds.
    fold_profile=[(-4.36,.731),(-4.16,.740),(-3.92,.744),(-3.77,.733),
                  (-3.735,.686),(-3.728,.550),(-3.707,.430),(-3.72,.361)]
    for j,((xa,ya),(xb,yb)) in enumerate(zip(fold_profile,fold_profile[1:])):
        for i in range(16):
            pts=[]; uv=[]
            for side,amount in [(i,j),(i+1,j),(i+1,j+1),(i,j+1)]:
                xx,yy=(xa,ya) if amount==j else (xb,yb)
                t=side/16
                drop=max(0,.72-yy)
                phase=math.sin(t*math.tau*3.2+.7*amount)
                pts.append((xx+drop*.075*phase,yy+.012*phase+drop*.13*math.cos(t*9),-.90+.71*t))
                uv.append((t*.86,amount*.155))
            polygon(pts,uv,"plaid",(.92,.80,.72))
    # A reading chair beside the cabinet, angled in towards the screen.
    with placed((2.88,0,.69),76):
        box((0,.27,0),(.79,.16,.75),"grain",(.61,.48,.36))
        for x in [-.33,.33]:
            for z in [-.31,.31]:
                lathe((x,.01,z),[(0,.033),(.035,.040),(.18,.040),(.26,.061)],"grain",WOOD,10)
        padded((0,.41,.02),(.79,.23,.73),"wool",(.43,.52,.37))
        padded((0,.75,.34),(.86,.72,.21),"wool",(.45,.55,.39))
        for x in [-.416,.416]:
            padded((x,.565,.04),(.17,.31,.79),"wool",(.40,.48,.34))
        padded((.09,.644,.222),(.45,.38,.19),"plaid",(.95,.83,.73),.60)
    # Narrow writing cabinet on the right, with warm hand-blown glass lamp.
    box((4.15,.53,1.18),(.59,.99,1.55),"grain",(.68,.53,.38))
    box((4.12,1.055,1.18),(.76,.083,1.66),"grain",WOOD)
    for z in [.8,1.55]:
        box((3.843,.54,z),(.038,.78,.64),"grain",(.79,.65,.47))
        box((3.816,.54,z),(.024,.61,.49),"grain",(.61,.49,.37))
        box((3.79,.80,z),(.048,.035,.09),"plain",BRASS)
    lamp((4.06,1.098,1.22),.84)
    # The viewer sits almost alongside these cabinets. Their near ends are
    # open display shelves; the spines face inward where a seated reader sees them.
    for side in [-1,1]:
        x=side*2.90
        near=x-side*.84
        box((x+side*.84,1.17,2.04),(.075,2.34,.41),"grain",DARK_WOOD)
        for z in [1.85,2.25]:
            box((near,1.17,z),(.042,2.34,.033),"grain",(.70,.57,.42))
        for y in [.13,.58,1.04,1.50,1.97,2.33]:
            box((x,y,2.06),(1.78,.055,.47),"grain",WOOD)
        with placed((near+side*.18,0,2.04),-90*side):
            cabinet_keepsakes(side)
        for y in [.16,1.07]:
            for j in range(5):
                with placed((x+side*(.38-j*.08),y,2.05),180):
                    leather_volume(.073,.27+.021*(j%3),j)
        with placed((side*1.23,1.59,2.247),180):
            framed_winter_art(side)
    # Keepsakes and taper candles now stand on the freed mantel shelf.
    for x,z,height in [(3.04,-3.90,.185),(3.19,-3.92,.30),(3.33,-3.95,.213),(4.13,-3.92,.241)]:
        candle((x,1.463,z),height)
    lathe((3.99,1.46,-4.00),[(0,.053),(.014,.061),(.042,.094),(.14,.109),(.192,.079),(.207,.064),
                              (.218,.066),(.224,.052)],"plain",(.44,.51,.37),18)
    # A brass-faced clock over the settle occupies the otherwise empty rear gable.
    with placed((0,2.28,2.23),180):
        wall_clock()
    # Split birch lies in a copper wood carrier beside the hearth. Pale, uneven
    # end grain and darker bark separate the individual pieces in the pile.
    for row in range(3):
        for j in range(4-row):
            px=3.93+.107*j+.054*row
            py=.079+.086*row
            z=-3.02+rng.uniform(-.04,.04)
            points=[]
            for i in range(7):
                angle=math.tau*i/7+.25
                rad=rng.uniform(.056,.071)
                points.append(V((px+rad*math.cos(angle),py+rad*math.sin(angle),z)))
            uv=[(p.x*3,p.y*3) for p in points]
            polygon(points,uv,"grain",(.9,.76,.51))
            direction=V((rng.uniform(-.025,.025),-.012,-rng.uniform(.34,.45)))
            for i,a in enumerate(points):
                b=points[(i+1)%len(points)]
                polygon([b,a,a+direction,b+direction],[(0,0),(0,.26),(.45,.26),(.45,0)],
                        "grain",rng.choice([(.62,.55,.46),(.48,.41,.33),(.76,.63,.50)]))
    for x in [3.85,4.32]:
        box((x,.13,-3.19),(.02,.24,.46),"plain",(.45,.31,.19))
    lathe((4.04,1.10,.67),[(0,.058),(.025,.085),(.11,.103),(.15,.084),(.20,.049),(.205,.052)],
          "plain",(.37,.44,.34),18)
    candle((4.07,1.10,1.74),.19)
    for mount,yaw in SCONCES:
        with placed(mount,yaw):
            sconce()
    # Tin cap, cord and amber opaline shade hanging from the ridge.
    lathe((0,3.84,-1.42),[(.39,.012),(1.25,.012)],"plain",IRON,10)
    lathe((0,3.84,-1.42),[(.016,.001),(.032,.118),(.04,.16),(.068,.21),(.12,.216),(.24,.164),(.27,.07)],
          "plain",(.99,.86,.63),28,True,True)
    lathe((0,3.84,-1.42),[(.26,.085),(.292,.093),(.32,.054),(.365,.036),(.402,.013)],"plain",BRASS)


def candle(center, height):
    x,y,z=center
    lathe(center,[(0,.067),(.018,.083),(.03,.078),(.034,.045)],"plain",BRASS,16)
    lathe((x,y+.034,z),[(0,.043),(height,.043),(height+.004,.035),(height-.008,.006)],
          "plain",(.95,.80,.56),16)
    lathe((x,y+height+.034,z),[(0,.002),(.011,.010),(.035,.006),(.05,.001)],"plain",(1,.77,.37),8,True)


BOOK_COVERS=[(.67,.24,.19),(.29,.50,.42),(.30,.40,.55),(.67,.49,.26),(.54,.30,.36)]


def leather_volume(w,h,index,base=(0,0,0)):
    # Stamped ribs, inset title label and gold rules are all in the existing
    # plain surface. The page block catches the light above the coloured spine.
    c=V(base)
    col=BOOK_COVERS[index%len(BOOK_COVERS)]
    d=.19
    panel(c+V((0,h*.5,d*.5)),(w,0,0),(0,h,0),"plain",col)
    panel(c+V((0,h,0)),(w-.004,0,0),(0,0,-d),"plain",(.86,.78,.58))
    for sign in [-1,1]:
        panel(c+V((sign*w*.5,h*.5,0)),(0,0,-sign*d),(0,h,0),"plain",col)
    for y in [.035,h-.046,h-.028]:
        panel(c+V((0,y,d*.5+.001)),(w-.007,0,0),(0,.006,0),"plain",BRASS)
    label=c+V((0,h*.59,d*.5+.001))
    panel(label,(w*.64,0,0),(0,.048,0),"plain",(.29,.25,.21))
    for y,width in [(.010,.40),(-.003,.30)]:
        panel(label+V((0,y,.001)),(w*width,0,0),(0,.003,0),"plain",(.88,.69,.38))


def cabinet_keepsakes(side):
    for y,offset in [(.161,0),(1.532,2)]:
        at=-.177
        for i,w in enumerate([.063,.081,.055,.070,.064]):
            index=i+offset+(0 if side==1 else 2)
            leather_volume(w-.003,.26+.028*(i%3),index,(at+w*.5,y,.044))
            at+=w+.003
    # Red and forest green clothbound books stacked beneath a little stoneware pitcher.
    for i,col in enumerate([BOOK_COVERS[0],BOOK_COVERS[1]]):
        yy=.610+i*.042
        for edge in [0,.035]:
            box((-.004,yy+edge,.006),(.30-.022*i,.006,.189),"plain",col)
        box((-.004,yy+.017,.008),(.29-.022*i,.028,.168),"plain",(.77,.69,.51))
        box((-.004,yy+.017,.099),(.30-.022*i,.033,.011),"plain",col)
    lathe((.05,.691,.028),[(0,.039),(.016,.057),(.063,.071),(.111,.052),(.139,.036),(.147,.041)],
          "plain",(.59,.64,.50),14)
    if side<0:
        # A carved evergreen miniature, turned with three scalloped tiers.
        lathe((0,1.071,.024),[(0,.057),(.016,.068),(.078,.058),(.093,.064)],"plain",(.66,.49,.30),12)
        lathe((0,1.146,.024),[(0,.091),(.018,.095),(.109,.031),(.088,.070),(.169,.024),
                              (.151,.045),(.224,.003)],"plain",(.36,.50,.35),10)
    else:
        # A hand-carved snow cottage with a pitched roof and two tiny gilded windows.
        house_z=.016
        box((0,1.139,house_z),(.22,.135,.15),"grain",(.91,.71,.48))
        ridge=1.293
        for sign in [-1,1]:
            u=V((sign*.13,-.094,0))
            depth=V((0,0,-sign*.185))
            panel((sign*.065,ridge-.047,house_z),u,depth,"plain",(.90,.85,.69))
        front=house_z+.077
        polygon([(-.11,1.205,front),(.11,1.205,front),(0,ridge,front)],
                [(0,1),(1,1),(.5,0)],"plain",(.57,.32,.20))
        box((0,1.112,front+.001),(.035,.076,.01),"plain",(.33,.23,.14))
        for x in [-.067,.067]:
            panel((x,1.154,front+.009),(.044,0,0),(0,.04,0),"plain",(.97,.75,.38),glow=True)
            panel((x,1.154,front+.011),(.004,0,0),(0,.04,0),"plain",(.34,.23,.14))
        box((.070,1.264,house_z-.025),(.031,.083,.035),"plain",(.60,.36,.23))
    # A narrow pitcher and a squat copper pot are silhouetted in the top opening.
    lathe((-.075,2.0,.006),[(0,.041),(.02,.057),(.076,.076),(.139,.055),(.198,.034),(.207,.043)],
          "plain",(.35,.57,.57),14)
    lathe((.083,2.0,.027),[(0,.044),(.019,.064),(.074,.067),(.102,.042),(.111,.045)],
          "plain",(.77,.50,.28),14)


def alpine_print(width,height):
    # Separate flat inks for a miniature woodcut print. The snow shader belongs
    # to the actual windows, so this image is drawn in the existing opaque mesh.
    def ink(points,z,col):
        edges=list(zip(points,points[1:]+points[:1]))
        if sum(a[0]*b[1]-b[0]*a[1] for a,b in edges)<0:
            points=list(reversed(points))
        pts=[((x-.5)*width,(y-.5)*height,z) for x,y in points]
        polygon(pts,[(0,0)]*len(pts),"plain",col)
    sky=(.27,.43,.51)
    ink([(0,0),(1,0),(1,1),(0,1)],.061,sky)
    moon=[(.73+.053*math.cos(math.tau*j/20),.80+.084*math.sin(math.tau*j/20)) for j in range(20)]
    ink(moon,.062,(.94,.79,.50))
    ridge=[(0,.42),(.16,.65),(.235,.59),(.38,.87),(.485,.67),(.54,.71),(.67,.49),(.85,.64),(1,.49)]
    for (x0,y0),(x1,y1) in zip(ridge,ridge[1:]):
        ink([(x0,.22),(x1,.22),(x1,y1),(x0,y0)],.063,(.48,.55,.54))
    for shape in [[(.265,.648),(.38,.87),(.485,.67),(.407,.712)],
                  [(.11,.575),(.16,.65),(.208,.603)],[(.478,.664),(.54,.71),(.596,.615)]]:
        ink(shape,.064,(.87,.82,.65))
    for band in range(3):
        hill=[(0,.35-band*.09),(.23,.42-band*.09),(.60,.38-band*.09),(.83,.52-band*.11),(1,.45-band*.11)]
        colors=[(.32,.46,.45),(.44,.57,.54),(.86,.83,.66)]
        for (x0,y0),(x1,y1) in zip(hill,hill[1:]):
            ink([(x0,0),(x1,0),(x1,y1),(x0,y0)],.065+band*.001,colors[band])
    for x,y,size in [(0.07,.13,.37),(.13,.18,.30),(.205,.23,.25),(.78,.25,.23),(.84,.19,.33),(.93,.14,.48)]:
        for off,spread in [(0,.27),(.22,.20),(.43,.14)]:
            ink([(x-spread*size,y+size*off),(x+spread*size,y+size*off),(x,y+size*(off+.59))],
                .068,(.22,.34,.30))
    for x,y,scale in [(.32,.20,.82),(.49,.21,1.0),(.61,.235,.61)]:
        w,h=.092*scale,.082*scale
        ink([(x-w*.5,y),(x+w*.5,y),(x+w*.5,y+h),(x-w*.5,y+h)],.069,(.61,.35,.23))
        ink([(x-w*.62,y+h),(x+w*.62,y+h),(x,y+h*1.77)],.070,(.90,.85,.69))
        ink([(x-w*.15,y+h*.30),(x+w*.13,y+h*.30),(x+w*.13,y+h*.73),(x-w*.15,y+h*.73)],.071,(1,.73,.34))


def framed_winter_art(side):
    # An alpine print and an eight-petal winter sampler, both dressed with an
    # ivory mat and stepped timber moulding. The physical frame faces the seat.
    w,h=.94,.62
    box((0,0,.026),(w+.120,h+.120,.060),"grain",(.52,.38,.27))
    panel((0,0,.059),(w,0,0),(0,h,0),"plain",(.85,.77,.60))
    width,height=w-.105,h-.10
    if side==1:
        alpine_print(width,height)
    else:
        panel((0,0,.061),(width,0,0),(0,height,0),"rug",(.98,.91,.74),
              uv=(.117,.214,.77,.195),step=.25)
    for sign in [-1,1]:
        box((sign*(w+.038)*.5,0,.066),(.041,h+.102,.043),"grain",(.86,.67,.43))
        box((0,sign*(h+.038)*.5,.066),(w+.102,.041,.043),"grain",(.86,.67,.43))
        panel((sign*w*.5,0,.078),(.009,0,0),(0,h+.018,0),"plain",BRASS)
        panel((0,sign*h*.5,.078),(w+.018,0,0),(0,.009,0),"plain",BRASS)
    # A warm, shielded picture lamp gives the back wall its own pool of light.
    for x in [-.114,.114]:
        box((x,.384,.061),(.019,.025,.123),"plain",BRASS)
    box((0,.385,.124),(.34,.043,.040),"plain",(.64,.46,.25))
    panel((0,.362,.125),(.315,0,0),(0,0,.027),"plain",(.99,.78,.44),glow=True)


def wall_clock():
    center=V((0,0,0))
    def ring(ri,ro,depth,color):
        for j in range(48):
            a,b=[k*math.tau/48 for k in (j,j+1)]
            p=[center+V((r*math.cos(t),r*math.sin(t),depth)) for r,t in [(ri,a),(ro,a),(ro,b),(ri,b)]]
            polygon(p,[(.5+v.x,.5-v.y) for v in p],"plain",color)
    ring(.001,.252,.10,(.90,.84,.62))
    ring(.25,.269,.109,(.64,.48,.22))
    ring(.267,.299,.101,(.35,.22,.13))
    ring(.296,.310,.104,(.76,.58,.27))
    for j in range(12):
        ang=j*math.tau/12
        n=V((math.sin(ang),math.cos(ang),0))
        t=V((n.y,-n.x,0))
        base=n*.208+V((0,0,.115))
        polygon([base-t*.008,base+t*.008,base+t*.008+n*.024,base-t*.008+n*.024],
                [(0,1),(1,1),(1,0),(0,0)],"plain",(.28,.20,.13))
    for ang,length,width in [(math.radians(305),.128,.017),(math.radians(53),.187,.010)]:
        n=V((math.sin(ang),math.cos(ang),0))
        t=V((n.y,-n.x,0))
        pivot=V((0,0,.123))
        polygon([pivot-n*.026,pivot+t*width,pivot+n*length,pivot-t*width],
                [(0,0),(1,0),(1,1),(0,1)],"plain",(.20,.17,.13))
    ring(.001,.022,.128,BRASS)


SCONCES = [((-2.91,3.08,-4.89),0), ((2.90,3.08,-4.89),0),
           ((-4.47,2.01,.69),90), ((4.47,2.02,-3.06),-90)]


def sconce():
    # Short turned arm, brass cap and cutaway cage enclosing the ribbed opal globe.
    box((0,0,.033),(.13,.27,.046),"plain",(.43,.29,.17))
    for y in [-.10,.10]:
        box((0,y,.062),(.028,.028,.021),"plain",BRASS)
    box((0,-.10,.151),(.043,.048,.208),"plain",(.57,.40,.22))
    z=.239
    metal=(.60,.43,.25)
    lathe((0,0,z),[(-.113,.021),(-.108,.069),(-.096,.080),(-.073,.055),(-.054,.069)],"plain",metal,16)
    glass=[(-.055,.034),(-.042,.078),(-.008,.109),(.039,.116),(.131,.110),(.180,.084),(.208,.055)]
    lathe((0,0,z),glass,"plain",(1,.845,.53),24,True,True)
    lathe((0,0,z),[(.195,.071),(.209,.081),(.220,.078),(.232,.062),(.245,.026),(.271,.011)],"plain",metal,18)
    for angle in [0,math.pi*.5,math.pi,math.pi*1.5]:
        x=math.cos(angle); d=math.sin(angle)
        for (a,ra),(b,rb) in zip(glass,glass[1:]):
            pa,pb=V((x*(ra+.004),a,z+d*(ra+.004))),V((x*(rb+.004),b,z+d*(rb+.004)))
            t=V((-d*.004,0,x*.004))
            polygon([pa+t,pa-t,pb-t,pb+t],[(0,1),(1,1),(1,0),(0,0)],"plain",metal)


def lamp(center, scale=1.0):
    x,y,z=center
    profile=[(0,.16),(.018,.17),(.06,.11),(.085,.045),(.39,.025),(.43,.073),(.46,.06)]
    lathe(center,[(h*scale,r*scale) for h,r in profile],"plain",BRASS)
    lathe(center,[(h*scale,r*scale) for h,r in [(.447,.001),(.43,.22),(.46,.235),(.73,.145),(.748,.14)]],
          "plain",(1,.82,.53),32,True,True)
    for h,r in [(.435,.23),(.733,.145)]:
        lathe(center,[(h*scale,r*scale),((h+.014)*scale,r*scale)],"plain",BRASS,32)


def rug():
    # A hand-knotted runner with a medallion and a narrow, woven border.
    panel((0,.012,-1.51),(3.26,0,0),(0,0,-3.94),"rug",WHITE,uv=(.002,.001,.996,.622),step=.23)
    for s in [-1,1]:
        for j in range(76):
            x=(j-37.5)*.041
            panel((x,.014,-1.51+s*1.991),(.019,0,0),(.006,0,-.044),"plain",(.72,.63,.47),step=1)


# Baked light uses finite emitters with visibility rays, plus short-range hemisphere
# occlusion and a diffuse bounce floor. All of it is offline; the scene has no lights.
LIGHTS = [
    ((3.19,1.76,-3.85), (1,.49,.19), .32, .10),
    ((3.60,.64,-3.53), (1,.35,.095), 4.8, .26),
    ((-4.34,2.14,-1.42), (.43,.63,1), 1.52, .73),
    ((4.28,2.10,-1.35), (.43,.62,1), 1.25, .58),
    ((-3.51,2.28,-4.73), (.49,.67,1), 1.34, .39),
    ((4.06,1.60,1.22), (1,.54,.26), 2.15, .20),
    ((-3.37,1.62,-3.53), (1,.49,.20), 1.85, .43),
    ((-2.59,1.19,-.08), (1,.49,.20), .29, .06),
    ((0,3.91,-1.42), (1,.74,.47), 1.28, .30),
]
for flank in [-1,1]:
    LIGHTS.append(((flank*1.23,1.93,2.04),(1,.72,.46),.55,.11))
    LIGHTS.append(((flank*1.83,1.76,1.74),(1,.71,.45),.49,.13))
for mount, yaw in SCONCES:
    origin=V(mount)+Matrix.Rotation(math.radians(yaw),3,"Y") @ V((0,.065,.244))
    LIGHTS.append((origin,(1,.61,.27),1.46,.13))
# Warm fringe of the small bulbs reflects off the beam and the window lintels.
for x in [-3.87,-1.36,0,1.36,3.87]:
    LIGHTS.append(((x,3.65,-4.51),(1,.50,.14),.23,.17))
for side in [-1,1]:
    for z in [-1.9,.08,1.75]:
        LIGHTS.append(((side*4.25,3.05,z),(1,.50,.18),.24,.17))
OFFSETS=[V((-.55,.29,-.34)),V((.33,-.49,-.27)),V((.17,.58,.32))]
SAMPLES = []
for j in range(12):
    r=math.sqrt((j+.5)/12)
    angle=j*2.399963
    SAMPLES.append((r*math.cos(angle),r*math.sin(angle),math.sqrt(1-r*r)))


def irradiance(pos, normal, tree):
    base = pos + normal*.011
    helper=UP if abs(normal.y)<.8 else V((1,0,0))
    tangent=helper.cross(normal).normalized()
    bitangent=normal.cross(tangent)
    ao=0
    for x,y,z in SAMPLES:
        hit=tree.ray_cast(base,tangent*x+bitangent*y+normal*z,.78)
        if hit[0] is not None:
            ao+=1-hit[3]/.78
    ambient=(1-ao/len(SAMPLES)*.84)*(.097+.024*normal.y)
    rgb=[ambient*1.06,ambient*.89,ambient*.74]
    for location,color,power,radius in LIGHTS:
        source=V(location)
        direction=source-base
        dist=direction.length
        diffuse=normal.dot(direction.normalized())
        if diffuse<.015: continue
        visible=0
        for offset in OFFSETS:
            ray=source+offset*radius-base
            if tree.ray_cast(base,ray.normalized(),max(.01,ray.length-.015))[0] is None:
                visible+=1/len(OFFSETS)
        strength=power*diffuse*visible/(.41+dist*dist)**1.18
        for k in range(3):
            rgb[k]+=color[k]*strength
    if pos.y < .021 and normal.y > .85:
        # Both the tree and its parcels ship as separate meshes. Ground their
        # footprint and the raised hearth in the floor bake from the same fixed anchors.
        def footprint(cx,cz,sx,sz):
            return math.exp(-(((pos.x-cx)/sx)**2+((pos.z-cz)/sz)**2))
        contact = (1-.72*footprint(-3.42,-3.81,.90,.70)-.65*footprint(3.63,-3.86,.99,.56))
        # Soft contact from the gift rack, including the feet of the angled frame.
        rack_x,rack_z=pos.x+2.17,pos.z+.46
        angle=math.radians(42)
        along=rack_x*math.cos(angle)-rack_z*math.sin(angle)
        across=rack_x*math.sin(angle)+rack_z*math.cos(angle)
        contact*=1-.55*math.exp(-((along/.78)**2+(across/.32)**2))
        fire_bounce = footprint(3.38,-3.09,1.00,.81)
        for k in range(3):
            rgb[k]=rgb[k]*contact + [1.00,.24,.035][k]*fire_bounce
    return [min(1.24,math.sqrt(v)) for v in rgb]


def floor_gloss(pos):
    # Fixed-seat reflection on a varnished floorboard. Trace the seat to the
    # mirrored flame and spread the reflection along the grain; fully baked.
    if abs(pos.y)>.002:
        return 0
    dx,dz=pos.x-2.44,pos.z+1.92
    along=dx*.55-dz*.835
    across=dx*.835+dz*.55
    lobe=math.exp(-((along/1.05)**2+(across/.41)**2))
    spill=math.exp(-(((pos.x-3.37)/.74)**2+((pos.z+3.10)/.80)**2))
    return min(1.0,.83*lobe+.32*spill)



def bake():
    tree=BVHTree.FromPolygons(world,polygons)
    cache={}
    with (BUILD/"interior.bin").open("wb") as f:
        f.write(struct.pack("<I",len(SLOTS)))
        for mat in SLOTS:
            verts,inds=groups[mat]
            # Reuse corners with matching UVs, colours and positions within a material.
            packed,lookup,remap=[],{},[]
            for p,n,uv,tint,glow in verts:
                if glow:
                    light=WHITE
                else:
                    key=tuple(round(c,3) for c in (*p,*n))
                    if key not in cache: cache[key]=irradiance(p,n,tree)
                    light=cache[key]
                rgb=[round(min(1,max(0,a*b))*255) for a,b in zip(light,tint)]
                finish=round(255*floor_gloss(p)) if mat=="planks" else 255
                data=struct.pack("<5f4B",*p,*uv,*rgb,finish)
                if data not in lookup:
                    lookup[data]=len(packed)
                    packed.append(data)
                remap.append(lookup[data])
            f.write(struct.pack("<II",len(packed),len(inds)))
            f.write(b"".join(packed))
            f.write(struct.pack("<%sI"%len(inds),*(remap[i] for i in inds)))
            print(mat,len(packed),len(inds)//3,flush=True)


room_shell()
projection_wall()
hearth()
furniture()
rug()
bake()
