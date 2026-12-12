"""Bake the fir tree, wreath and stockings. Run with Python, Pillow, NumPy and Godot 4.

The temporary Godot project imports just the two shared swatches. No modeling,
procedural texture packing, or geometry construction runs on the headset.
"""
import argparse
import json
import math
from pathlib import Path
import random
import shutil
import subprocess

import numpy as np
from decor_textures import surface_atlas
from garlands import bell, cone, make_garlands


ROOT = Path(__file__).resolve().parents[2]
FOLDER = Path("environments/christmas_cabin")
BUILD = ROOT / "build/christmas_cabin/decor"
OUTPUT = ROOT / "app/godot" / FOLDER
Y = np.array([0., 1., 0.])
Z = np.array([0., 0., 1.])
WHITE = np.ones(3)
TAU = math.tau
SIN, COS = math.sin, math.cos


def unit(v):
    return v / np.linalg.norm(v)


def tile(index, u, v):
    return ((index%4 + .012 + .976*u)/4, (index//4 + .012 + .976*v)/2)


class Surface:
    def __init__(self):
        self.data = {"xyz": [], "uv": [], "color": [], "index": []}

    def point(self, xyz, color, uv, alpha=1.):
        index = len(self.data["xyz"])//3
        self.data["xyz"].extend(round(float(v), 5) for v in xyz)
        self.data["color"].extend(max(0., min(1., round(float(v), 4))) for v in color)
        self.data["color"].append(alpha)
        self.data["uv"].extend(round(float(v), 5) for v in uv)
        return index

    def quad(self, a, b, c, d):
        self.data["index"].extend([a, b, c, a, c, d])

    def face(self, points, shade, swatch=7):
        corners = [self.point(p, shade, tile(swatch,u,v)) for p, (u,v) in zip(points, [(0,1),(1,1),(1,0),(0,0)])]
        self.quad(*corners)


class Decoration:
    def __init__(self, seed):
        self.rng = random.Random(seed)
        self.fir = Surface()
        self.solid = Surface()
        self.glow = Surface()

    def halo(self, at, viewer, radius, color):
        # Small graduated rings face the fixed seat without per-frame transforms.
        facing = unit(viewer - at)
        right = unit(np.cross(Y, facing))
        up = np.cross(facing, right)
        center = self.glow.point(at, color, (0,0), .82)
        previous = []
        for r,alpha in ((.21,.48),(.50,.16),(1.,0.)):
            row = []
            for k in range(8):
                a = TAU*k/8
                p = at + radius*r*(right*COS(a)+up*SIN(a))
                row.append(self.glow.point(p, color, (0,0), alpha))
            for k in range(8):
                n = (k+1)%8
                if previous:
                    self.glow.quad(previous[k], previous[n], row[n], row[k])
                else:
                    self.glow.data["index"].extend((center,row[k],row[n]))
            previous = row

    def fairy_bulb(self, at, viewer, radius, tint=(1.,.86,.56)):
        self.ball(at,[radius*.69,radius,radius*.69],tint,True,3,5)
        self.halo(at + unit(viewer-at)*radius*.9,viewer,radius*4.9,(1.,.58,.19))

    def resize(self, scale):
        for surface in (self.solid,self.fir,self.glow):
            surface.data["xyz"] = [round(v*scale,5) for v in surface.data["xyz"]]

    def rings(self, rows, swatch=7):
        """Rows share vertices within a ring, with a duplicate UV seam at its end."""
        previous = None
        for j, row in enumerate(rows):
            cur = [self.solid.point(p, c, tile(swatch, k/(len(row)-1), j/(len(rows)-1)))
                   for k, (p,c) in enumerate(row)]
            if previous:
                for k in range(len(row)-1):
                    self.solid.quad(previous[k], previous[k+1], cur[k+1], cur[k])
            previous = cur

    def round_body(self, at, profile, sides, swatch, color):
        self.rings([[(at + (r*COS(k*TAU/sides), h, r*SIN(k*TAU/sides)),
                      np.array(color)*(.78 + .20*COS(k*TAU/sides-1.)))
                     for k in range(sides+1)] for r,h in profile], swatch)

    def ball(self, at, size, dye, bright=False, rings=6, sides=10):
        rows = []
        for j in range(rings+1):
            angle = math.pi*(j/rings-.5)
            row = []
            for k in range(sides+1):
                a = TAU*k/sides
                n = np.array([COS(angle)*COS(a), SIN(angle), COS(angle)*SIN(a)])
                if bright:
                    c = np.array(dye)*(.84+.16*(1-abs(n[1])))
                else:
                    # Baked warm window streak and ceiling/floor reflections on convex glass.
                    diffuse = .61 + .22*n[1] + .18*n[0] + .12*n[2]
                    streak = max(0., n @ np.array([.37,.46,.806]))**10
                    glint = max(0., n @ np.array([-.37,.5,.783]))**18
                    c = np.array(dye)*diffuse + np.array([.95,.74,.49])*streak*.76 + glint*.87
                row.append((at+n*size, c))
            rows.append(row)
        self.rings(rows)

    def wire(self, points, radius, color, sides=5):
        path = np.array(points)
        rows = []
        for i, p in enumerate(path):
            d = unit(path[min(i+1,len(path)-1)] - path[max(0,i-1)])
            reference = Y if abs(d[1]) < .9 else Z
            across = unit(np.cross(d,reference))
            up = np.cross(d,across)
            rows.append([(p+radius*(across*COS(k*TAU/sides)+up*SIN(k*TAU/sides)), np.array(color)*(.82+.18*COS(k*TAU/sides)))
                         for k in range(sides+1)])
        self.rings(rows)

    def bough(self, root, delta, across, ridge, width, sag, shade, variant):
        """A bent, tapered spray. Alpha-test only the pixels within its silhouette."""
        previous = None
        for t, coverage in [(0.,.34),(.24,.99),(.57,.78),(.84,.53),(1.,.25)]:
            center = root + delta*t - ridge*sag*SIN(t*math.pi)
            row = []
            for q in (-1,0,1):
                p = center + across*(q*width*coverage) + ridge*(1-abs(q))*.16*width*SIN(t*math.pi)
                light = np.array(shade)*(.63+.37*t)*(.92+.08*(1-abs(q)))
                row.append(self.fir.point(p,light,((variant+.5+q*.497*coverage)/2, .992-.984*t)))
            if previous:
                for k in (0,1):
                    self.fir.quad(previous[k],previous[k+1],row[k+1],row[k])
            previous = row

    def bow(self, center, axis, up, facing, width, dye):
        # Two rolled ribbon loops, their twisted ends and two fishtail streamers.
        for side in (-1,1):
            previous = None
            for i in range(15):
                a = TAU*i/14
                p = center+axis*(side*width*.5*(1-COS(a)))+up*(.22*width*SIN(a)) + facing*(.14*width*SIN(a))
                ribbon = unit(up*(.8+.25*COS(a))+facing*(.8*SIN(a)-.3))
                half = width*(.07+.13*(1-COS(a))*.5)
                light = np.array(dye)*(.75+.22*COS(a-.9))
                row = [self.solid.point(p+ribbon*q*half,light*(1 if q else 1.22),tile(7,.5,.5)) for q in (-1,0,1)]
                if previous:
                    for k in (0,1):
                        self.solid.quad(previous[k],previous[k+1],row[k+1],row[k])
                previous = row
            end = center + axis*(side*width*.53)-up*width*.94-facing*width*.04
            self.solid.face([center,end-axis*.15*width,end+up*.12*width,end+axis*.15*width], np.array(dye)*.90)
        self.ball(center, [width*.17,width*.14,width*.13], dye, rings=3, sides=8)

    def parcel(self, origin, size, a, swatch, ribbon):
        right = np.array([COS(a),0,SIN(a)])
        front = np.cross(right,Y)
        w,h,d = size
        def at(x,y,z):
            return origin+right*x+Y*y+front*z
        coords = [[(-1,0,1),(1,0,1),(1,1,1),(-1,1,1)],
                  [(1,0,-1),(-1,0,-1),(-1,1,-1),(1,1,-1)],
                  [(1,0,1),(1,0,-1),(1,1,-1),(1,1,1)],
                  [(-1,0,-1),(-1,0,1),(-1,1,1),(-1,1,-1)],
                  [(-1,1,1),(1,1,1),(1,1,-1),(-1,1,-1)]]
        for face, light in zip(coords,[.93,.67,.85,.68,1.0]):
            self.solid.face([at(x*w/2,y*h,z*d/2) for x,y,z in face],WHITE*light,swatch)
        ribbon = np.array(ribbon)
        half = min(w,d)*.073
        for axis, perpendicular, span, depth in [(right,front,w,d),(front,right,d,w)]:
            for side in (-1,1):
                c = origin+axis*(side*(span/2+.0008))
                self.solid.face([c-perpendicular*half,c+perpendicular*half,c+perpendicular*half+Y*h,c-perpendicular*half+Y*h],ribbon*.85)
            top = origin+Y*(h+.0015+(axis is right)*.0007)
            self.solid.face([top-axis*span/2-perpendicular*half,top+axis*span/2-perpendicular*half,
                             top+axis*span/2+perpendicular*half,top-axis*span/2+perpendicular*half],ribbon)
        self.bow(origin+Y*(h+.023),right,front,Y,min(w,d)*.30,ribbon)

    def star(self, at, radius):
        border = [at + radius*(1 if k%2==0 else .44)*np.array([SIN(math.pi*k/5),COS(math.pi*k/5),0.]) for k in range(10)]
        for side in (-1,1):
            for k in range(10):
                color = np.array([1.,.79,.44])*(.50+.25*((k+1)%2)+.16*COS(k*.63))
                corners = [self.solid.point(p,color,tile(7,.5,.5)) for p in (at+Z*(side*.36*radius),border[k],border[(k+1)%10])]
                self.solid.data["index"].extend(corners)


def make_tree():
    tree = Decoration(153)
    rng = tree.rng
    tree.round_body(np.zeros(3),[(.21,.008),(.27,.28),(.275,.33),(.26,.345),(.23,.318)],30,3,WHITE)
    tree.round_body(np.zeros(3),[(.056,.31),(.008,2.26)],9,7,(.31,.19,.11))
    # Needled sprays fill even the deep interior. Seen at eye level, the downward
    # fans expose the branch texture and leave fine gaps through to the next tier.
    for tier in range(15):
        t = tier/15
        height = .81+1.40*t
        reach = .78*(1-t)**.77
        count = round(17-10*t)
        phase = tier*2.40
        for j in range(count):
            a = TAU*j/count+phase+rng.uniform(-.12,.12)
            outward = np.array([COS(a),0,SIN(a)])
            across = np.cross(outward,Y)
            length = reach*rng.uniform(.87,1.05)
            root = Y*(height+rng.uniform(-.040,.040))+outward*.019
            drop = rng.uniform(.20,.34)*(1-.53*t)
            shade = np.array([1.,.98,.85])*(.89+.13*COS(a-.3)+rng.uniform(-.08,.08))
            root_reach = outward*length*.34
            roll = rng.uniform(-.73,.73)
            sweep = unit(across*COS(roll) + Y*SIN(roll))
            tree.bough(root+root_reach,outward*length*.64-Y*drop,sweep,Y,
                       length*.30+.024,.075*(1-t),shade,j%2)
            twig = unit(outward+across*rng.choice([-1,1])*.41)
            tree.bough(root+outward*length*.59-Y*drop*.14,twig*length*.38-Y*(drop*.77),unit(np.cross(twig,Y)),
                       Y,length*.165+.020,.025,shade*1.04,(j+1)%2)
            tree.bough(root,outward*length*.55-Y*(.26-.09*t),across,Y,length*.27+.025,.025,
                       shade*.74,(j+1)%2)
    for j in range(9):
        a = TAU*j/9
        d = np.array([COS(a),0,SIN(a)])
        tree.bough(Y*2.06,d*.11+Y*.185,np.cross(d,Y),Y,.066,.006,WHITE*.95,j%2)
    viewer = np.array([3.42,1.15,5.72])
    for i in range(52):
        t = (i+.3)/52
        a = i*2.400 + rng.uniform(-.13,.13)
        r = .66*(1-t)**.75
        h = .57+1.56*t
        p = np.array([r*COS(a),h,r*SIN(a)])
        size = rng.uniform(.033,.053)*(1-.21*t)
        dye = [(.88,.12,.13),(.91,.64,.27),(.89,.82,.63),(.53,.095,.17),(.27,.48,.49),(.73,.38,.18)][i%6]
        tree.ball(p, [size,size*1.05,size],dye)
        tree.round_body(p,[(size*.27,size*.94),(size*.25,size*1.18)],7,7,(.81,.66,.42))
    wire = []
    for j in range(186):
        t = j/185
        a = .5+TAU*5.20*t
        r = .708*(1-t*.955)**.79
        p = np.array([r*COS(a),.535+1.65*t-.044*COS(a*1.8),r*SIN(a)])
        wire.append(p)
        if j%2==0:
            tree.fairy_bulb(p+Y*.006,viewer,.020,(1.,.84+.09*(j%3)/2,.52+.13*(j%3)/2))
    tree.wire(wire,.0025,(.20,.23,.14),4)
    tree.star(np.array([.0,2.308,0.]),.142)
    tree.halo(np.array([0.,2.31,.047]),viewer,.211,(1.,.62,.23))
    for j in range(11):
        t=(j+.20)/11
        a=2.40*j+.92
        outward=np.array([COS(a),0.,SIN(a)])
        origin=outward*(.735*(1-t)**.76)+Y*(.62+1.38*t)
        tree.bow(origin,np.cross(Y,outward),Y,outward,.082*(1-.30*t),(.81,.13,.17))
        if j%2==0:
            cone(tree,origin-Y*.05+outward*.012,.092)
    for pos, size, angle, paper, ribbon in [
        ((-.38,.006,.29),(.39,.27,.27),.32,2,(.89,.68,.39)),
        ((.24,.006,.44),(.43,.19,.32),-.25,0,(.91,.73,.41)),
        ((.24,.197,.43),(.23,.13,.21),.16,1,(.55,.15,.16)),
        ((-.12,.006,.60),(.24,.15,.19),-.15,1,(.56,.17,.13)),
        ((.49,.006,.15),(.27,.32,.23),.36,2,(.77,.62,.36))]:
        tree.parcel(np.array(pos),size,angle,paper,ribbon)
    tree.resize(1.27)
    return tree


def make_wreath():
    wreath = Decoration(311)
    rng = wreath.rng
    for i in range(68):
        a = TAU*i/68
        radial = np.array([COS(a),SIN(a),0])
        tangent = np.array([-SIN(a),COS(a),0])
        root = radial*rng.uniform(.235,.287) + Z*rng.uniform(.037,.072)
        slope = .16 if i%3 else -.13
        forward = unit(tangent*.20+radial*slope)
        across = unit(np.cross(forward,Z))
        wreath.bough(root,forward*rng.uniform(.14,.20)+Z*rng.uniform(.0,.035),
                     across,Z,rng.uniform(.048,.076),.01,WHITE*rng.uniform(.79,1.02),i%2)
    for i in range(9):
        a = TAU*i/9+.23
        center = np.array([.27*COS(a),.27*SIN(a),.091])
        for j in range(3):
            angle = j*TAU/3
            wreath.ball(center+(.021*COS(angle),.021*SIN(angle),0),[.021,.022,.021],(.79,.14,.12),rings=4,sides=7)
    wreath.bow(np.array([.0,-.20,.107]),np.array([1.,0,0]),Y,Z,.14,(.75,.18,.18))
    for i in range(18):
        a = TAU*i/18
        p = np.array([.27*COS(a),.27*SIN(a),.115])
        wreath.fairy_bulb(p,np.array([0.,-3.,6.6]),.010)
    bell(wreath,np.array([-.031,-.221,.13]),np.array([-.34,-1.,.1]),.12)
    bell(wreath,np.array([.038,-.219,.14]),np.array([.30,-1.,.10]),.10)
    wreath.resize(1.32)
    return wreath


def make_stockings():
    result = Decoration(271)
    for origin, scale, side in [(np.array([-.16,-.013,.016]),1.,-1),(np.array([.11,-.010,.01]),.82,1)]:
        def at(x,y,z):
            return origin+scale*np.array([x*side,y,z])
        # The calf narrows at the ankle before the instep fans into a separate toe.
        rows = []
        profile = [(0,-.008,.063,.022),(0,-.07,.068,.030),(.002,-.14,.06,.033),
                   (-.002,-.21,.054,.036),(-.007,-.266,.054,.04),(-.005,-.306,.06,.042),
                   (.022,-.328,.064,.044),(.060,-.339,.06,.045),(.103,-.348,.048,.038),
                   (.14,-.351,.032,.027),(.151,-.352,.003,.004)]
        for i,(x,y,width,depth) in enumerate(profile):
            dx = profile[min(i+1,len(profile)-1)][0]-profile[max(i-1,0)][0]
            dy = profile[min(i+1,len(profile)-1)][1]-profile[max(i-1,0)][1]
            normal = unit(np.array([-dy,dx]))
            row = []
            for k in range(17):
                a = TAU*k/16
                row.append((at(x+normal[0]*width*COS(a),y+normal[1]*width*COS(a),.023+depth*SIN(a)),
                            WHITE*(.80+.15*SIN(a)+.055*COS(a))))
            rows.append(row)
        result.rings(rows,4)
        cuff = []
        for y,w,d in [(-.005,.067,.033),(-.014,.078,.043),(-.064,.079,.045),(-.078,.073,.040),(-.082,.068,.034)]:
            row=[]
            for k in range(33):
                a=TAU*k/32
                fur=1+.025*SIN(11*a+.3)+.02*COS(7*a)
                row.append((at(w*fur*COS(a),y+.003*SIN(9*a),.020+d*fur*SIN(a)),
                            WHITE*(.88+.09*SIN(a)+.03*COS(7*a))))
            cuff.append(row)
        result.rings(cuff,5)
        result.wire([at(-.040,-.024,.001),at(-.060,.014,.003),at(-.045,.023,.003),at(-.029,-.017,.012)],
                    .003*scale,(.57,.18,.17))
        result.ball(at(-.055,.015,.01),[.009,.009,.009],(.78,.57,.29),rings=3,sides=6)
        # Ivory embroidered snow crystal just below the fold.
        for j in range(6):
            a=TAU*j/6
            c=np.array([.0,-.127])
            axis=np.array([COS(a),SIN(a)])
            def thread(p,q):
                result.wire([at(*p,.056),at(*q,.056)],.0016*scale,(.88,.78,.60),4)
            thread(c,c+axis*.026)
            for s in (-1,1):
                twig=np.array([COS(a+s*.74),SIN(a+s*.74)])
                thread(c+axis*.014,c+axis*.014+twig*.010)
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--godot", default="godot")
    parser.add_argument("--output-dir", type=Path, default=OUTPUT)
    parser.add_argument("--fir-atlas", type=Path, default=OUTPUT/"fir_boughs.png",
                        help="Original fir texture, with two raised sprays side by side and roots pointing down.")
    args = parser.parse_args()
    source = Path(__file__).resolve().parent
    project = BUILD / "project"
    assets = project / FOLDER
    assets.mkdir(parents=True, exist_ok=True)
    args.output_dir.mkdir(parents=True, exist_ok=True)
    (project/"project.godot").write_text('config_version=5\n[rendering]\nrenderer/rendering_method="gl_compatibility"\ntextures/vram_compression/import_etc2_astc=true\n', encoding="utf-8")
    shutil.copyfile(args.fir_atlas, assets/"fir_boughs.png")
    surface_atlas().save(assets/"christmas_wrap.png")
    for name in ("fir_boughs.png","christmas_wrap.png"):
        if (OUTPUT/(name+".import")).exists():
            shutil.copyfile(OUTPUT/(name+".import"), assets/(name+".import"))
    def godot(*options):
        subprocess.run([args.godot, "--headless", "--path", str(project), "--log-file", str(BUILD/"godot.log"), *options],check=True)
    godot("--import")
    for path in assets.glob("*.png.import"):
        params = path.read_text(encoding="utf8").replace("compress/mode=0","compress/mode=2").replace("mipmaps/generate=false","mipmaps/generate=true")
        path.write_text(params,encoding="utf8")
    godot("--import")
    for name, obj in [("christmas_tree",make_tree()),("christmas_wreath",make_wreath()),("xmas_garlands",make_garlands(Decoration)),("christmas_stockings",make_stockings())]:
        data = {k:s.data for k,s in [("solid",obj.solid),("fir",obj.fir),("glow",obj.glow)] if s.data["index"]}
        serialized = BUILD/(name+".json")
        serialized.write_text(json.dumps(data,separators=(",",":")),encoding="utf8")
        godot("--script",str(source/"pack_decor.gd"),"--",str(serialized),"res://"+FOLDER.as_posix()+"/"+name+".res")
    for filename in ("christmas_tree.res","christmas_wreath.res","christmas_stockings.res","xmas_garlands.res",
                     "fir_boughs.png","fir_boughs.png.import","christmas_wrap.png","christmas_wrap.png.import"):
        shutil.copyfile(assets/filename,args.output_dir/filename)


if __name__ == "__main__":
    main()
