"""Modelling and material helpers for the cassette lounge's close-up objects.

Every object is authored twice in the same local frame (Blender axes, metres, origin
where it stands): a dense model with real materials, which never ships, and the light
mesh that receives its colour, normals and finish (see bake.py).
"""
import math
from pathlib import Path

import bmesh
import bpy
import numpy as np
from mathutils import Matrix, Vector

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[2]
WORK = ROOT / 'build/vhs-real'
PRINTS = WORK / 'prints'
PI = math.pi
MM = .001


def G(x, y, z):
    """Godot metres to Blender."""
    return Vector((x, -z, y))


# --------------------------------------------------------------------------
# Materials

class Mat:
    """Short-hand for a Principled material that can also print its own channels.

    `done` keeps the sockets, so a bake can swap the output for a plain emission of the
    colour, or of (roughness, metal, pile), without touching the relief."""
    ALL = {}

    def __new__(cls, name):
        return super().__new__(cls)

    def __init__(self, name):
        self.m = bpy.data.materials.new(name)
        self.m.use_nodes = True
        self.t = self.m.node_tree
        self.t.nodes.clear()
        self.out = self.t.nodes.new('ShaderNodeOutputMaterial')
        self._coord = None
        Mat.ALL[self.m.name] = self

    def node(self, kind, inputs=None, **props):
        n = self.t.nodes.new('ShaderNode' + kind)
        for k, v in props.items():
            setattr(n, k, v)
        for k, v in (inputs or {}).items():
            self.put(n.inputs[k], v)
        return n

    def put(self, socket, value):
        if value is None:
            return
        if hasattr(value, 'is_output'):
            self.t.links.new(value, socket)
        elif hasattr(socket, 'default_value'):
            want = socket.default_value
            if hasattr(want, '__len__') and not hasattr(value, '__len__'):
                value = (value,) * len(want)
            if hasattr(want, '__len__') and len(want) == 4 and len(value) == 3:
                value = (*value, 1.0)
            socket.default_value = value

    # Coordinates -----------------------------------------------------------
    @property
    def p(self):
        if self._coord is None:
            self._coord = self.node('TexCoord')
        return self._coord.outputs['Object']

    def warp(self, scale=(1, 1, 1), shift=(0, 0, 0), turn=(0, 0, 0), vec=None):
        n = self.node('Mapping', {'Vector': vec or self.p, 'Scale': scale, 'Location': shift, 'Rotation': turn})
        return n.outputs[0]

    def xyz(self, vec=None):
        n = self.node('SeparateXYZ', {0: vec or self.p})
        return n.outputs[0], n.outputs[1], n.outputs[2]

    def join(self, x, y, z=0):
        return self.node('CombineXYZ', {0: x, 1: y, 2: z}).outputs[0]

    # Values ----------------------------------------------------------------
    def math(self, op, a, b=None, c=None, clamp=False):
        n = self.node('Math', operation=op, use_clamp=clamp)
        for i, v in enumerate((a, b, c)):
            if v is not None:
                self.put(n.inputs[i], v)
        return n.outputs[0]

    def add(self, a, b): return self.math('ADD', a, b)
    def sub(self, a, b): return self.math('SUBTRACT', a, b)
    def mul(self, a, b): return self.math('MULTIPLY', a, b)
    def abs(self, a): return self.math('ABSOLUTE', a)
    def max(self, a, b): return self.math('MAXIMUM', a, b)
    def min(self, a, b): return self.math('MINIMUM', a, b)

    def hyp(self, a, b):
        return self.math('SQRT', self.add(self.mul(a, a), self.mul(b, b)))

    def step(self, value, lo, hi, a=0.0, b=1.0):
        """Smooth ramp from a at lo to b at hi. lo may exceed hi."""
        if not hasattr(lo, 'is_output') and not hasattr(hi, 'is_output') and lo > hi:
            lo, hi, a, b = hi, lo, b, a
        n = self.node('MapRange', {'Value': value, 'From Min': lo, 'From Max': hi, 'To Min': a, 'To Max': b},
                      interpolation_type='SMOOTHSTEP')
        return n.outputs[0]

    def line(self, value, lo, hi, a=0.0, b=1.0):
        n = self.node('MapRange', {'Value': value, 'From Min': lo, 'From Max': hi, 'To Min': a, 'To Max': b})
        return n.outputs[0]

    def noise(self, size, detail=2.0, rough=.5, vec=None, distort=0.0, seed=0.0):
        """Fractal noise with features `size` metres across; 0..1 centred on .5."""
        n = self.node('TexNoise', {'Vector': vec or self.p, 'W': seed, 'Scale': 1 / size, 'Detail': detail,
                                   'Roughness': rough, 'Distortion': distort}, noise_dimensions='4D')
        return n.outputs[0]

    def cells(self, size, feature='F1', vec=None, output='Distance', rand=1.0, smooth=None):
        n = self.node('TexVoronoi', feature=feature)
        for key, v in (('Vector', vec or self.p), ('Scale', 1 / size), ('Randomness', rand)):
            self.put(n.inputs[key], v)
        if smooth is not None:
            self.put(n.inputs['Smoothness'], smooth)
        return n.outputs[output]

    def image(self, path, vec=None, data=False, extend='CLIP', interpolation='Cubic'):
        n = self.node('TexImage', {'Vector': vec}, interpolation=interpolation, extension=extend)
        n.image = bpy.data.images.load(str(path), check_existing=True)
        if data:
            n.image.colorspace_settings.name = 'Non-Color'
        return n

    def sheet(self, path, size, axes='xy', centre=(0, 0), data=False, flip=(1, 1), extend='CLIP'):
        """A picture laid flat across two local axes; `size` in metres."""
        x, y, z = self.xyz()
        pick = dict(x=x, y=y, z=z)
        u = self.math('MULTIPLY_ADD', self.sub(pick[axes[0]], centre[0]), flip[0] / size[0], .5)
        v = self.math('MULTIPLY_ADD', self.sub(pick[axes[1]], centre[1]), flip[1] / size[1], .5)
        return self.image(path, self.join(u, v), data, extend)

    # Colours ---------------------------------------------------------------
    def mix(self, a, b, f, blend='MIX'):
        n = self.node('Mix', data_type='RGBA', blend_type=blend, clamp_factor=True)
        self.put(n.inputs[0], f)
        self.put(n.inputs[6], a)
        self.put(n.inputs[7], b)
        return n.outputs[2]

    def lerp(self, a, b, f):
        n = self.node('Mix', data_type='FLOAT')
        self.put(n.inputs[0], f)
        self.put(n.inputs[2], a)
        self.put(n.inputs[3], b)
        return n.outputs[0]

    def ramp(self, f, stops, mode='LINEAR'):
        n = self.node('ValToRGB', {0: f})
        r = n.color_ramp
        r.interpolation = mode
        while len(r.elements) < len(stops):
            r.elements.new(.5)
        for e, (at, c) in zip(r.elements, stops):
            e.position = at
        for e, (at, c) in zip(r.elements, stops):
            e.color = (*c, 1.0) if hasattr(c, '__len__') else (c, c, c, 1.0)
        return n.outputs[0]

    def tint(self, colour, f):
        """Colour times a value."""
        return self.node('VectorMath', {0: colour, 3: f}, operation='SCALE').outputs[0]

    # Relief and wear -------------------------------------------------------
    def bump(self, height, depth, normal=None, strength=1.0, invert=False):
        n = self.node('Bump', {'Strength': strength, 'Distance': depth, 'Height': height, 'Normal': normal}, invert=invert)
        return n.outputs['Normal']

    def rounded(self, radius, samples=6):
        return self.node('Bevel', {'Radius': radius}, samples=samples).outputs[0]

    def edges(self, radius, lo=.02, hi=.25):
        """1 along convex and concave edges within about `radius`."""
        true = self.node('NewGeometry').outputs['Normal']
        dot = self.node('VectorMath', {0: self.rounded(radius, 8), 1: true}, operation='DOT_PRODUCT').outputs['Value']
        return self.step(self.sub(1.0, dot), lo, hi)

    def hollow(self, distance, lo=.35, hi=.95, samples=8):
        """1 in recesses, 0 in the open."""
        ao = self.node('AmbientOcclusion', {'Distance': distance}, samples=samples).outputs['AO']
        return self.step(ao, hi, lo)

    def scratches(self, size=.02, width=.02, seed=0, turn=0.0, amount=.55, vec=None):
        """Hairline scratches: long thin cells picked at random, broken along their length."""
        total = 0.0
        for i, a in enumerate((turn, turn + .9, turn + 2.2)):
            v = self.warp((1, 1, 1), (seed * .37 + i, seed * .11, 0), (0, 0, a), vec)
            v = self.node('VectorMath', {0: v, 1: self.tint(self.node('TexNoise', {'Vector': v, 'Scale': 1 / (size * 3)}).outputs[1], size * .5)}, operation='ADD').outputs[0]
            thin = self.warp((1 / size, 1 / (size * width), 1 / size), vec=v)
            n = self.node('TexNoise', {'Vector': thin, 'Scale': 1.0, 'Detail': 0.0})
            one = self.step(n.outputs[0], .73, .80)
            gate = self.step(self.noise(size * 2.2, 1.0, vec=v, seed=seed + i), 1 - amount, 1 - amount + .12)
            total = self.max(total, self.mul(one, gate)) if i else self.mul(one, gate)
        return total

    # Outputs ---------------------------------------------------------------
    def done(self, colour, rough=.5, metal=0.0, normal=None, pile=0.0, coat=0.0, coat_rough=.05, sheen=0.0,
             sss=0.0, sss_radius=(.004, .002, .001), ior=1.5, spec=None, through=0.0, aniso=0.0, tangent=None):
        self.shown = dict(colour=colour, rough=rough, metal=metal, pile=pile)
        b = self.node('BsdfPrincipled', {'Base Color': colour, 'Roughness': rough, 'Metallic': metal, 'IOR': ior})
        self.put(b.inputs['Normal'], normal)
        self.put(b.inputs['Coat Weight'], coat)
        self.put(b.inputs['Coat Roughness'], coat_rough)
        self.put(b.inputs['Coat Normal'], normal)
        self.put(b.inputs['Sheen Weight'], sheen)
        self.put(b.inputs['Anisotropic'], aniso)
        self.put(b.inputs['Tangent'], tangent)
        if spec is not None:
            self.put(b.inputs['Specular IOR Level'], spec)
        if sss:
            self.put(b.inputs['Subsurface Weight'], sss)
            self.put(b.inputs['Subsurface Radius'], sss_radius)
            self.put(b.inputs['Subsurface Scale'], 1.0)
        surface = b.outputs[0]
        if through:
            # A thin sheet lets some light through from behind.
            back = self.node('BsdfTranslucent', {'Color': colour, 'Normal': normal})
            mix = self.node('MixShader', {0: through})
            self.put(mix.inputs[1], surface)
            self.put(mix.inputs[2], back.outputs[0])
            surface = mix.outputs[0]
        self.surface = surface
        self.t.links.new(surface, self.out.inputs['Surface'])
        return self.m

    def show(self, what):
        """'surface' for rendering; 'colour' or 'finish' prints a channel as light."""
        if what == 'surface':
            self.t.links.new(self.surface, self.out.inputs['Surface'])
            return
        em = self.t.nodes.get('Print') or self.node('Emission')
        em.name = 'Print'
        for link in list(em.inputs['Color'].links):
            self.t.links.remove(link)
        s = self.shown
        self.put(em.inputs['Color'], s['colour'] if what == 'colour' else self.join(s['rough'], s['metal'], s['pile']))
        em.inputs['Strength'].default_value = 1.0
        self.t.links.new(em.outputs[0], self.out.inputs['Surface'])


def srgb(code):
    c = [int(code[i:i + 2], 16) / 255 for i in (0, 2, 4)]
    return tuple(v / 12.92 if v <= .04045 else ((v + .055) / 1.055) ** 2.4 for v in c)


def glass(name, tint=(1, 1, 1), rough=.02):
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    b = m.node_tree.nodes['Principled BSDF']
    b.inputs['Base Color'].default_value = (*tint, 1)
    b.inputs['Roughness'].default_value = rough
    b.inputs['Transmission Weight'].default_value = 1.0
    b.inputs['IOR'].default_value = 1.45
    return m


# --------------------------------------------------------------------------
# Plane curves

def arc(cx, cy, r, a0, a1, n):
    return [(cx + r * math.cos(math.radians(a0 + (a1 - a0) * i / n)), cy + r * math.sin(math.radians(a0 + (a1 - a0) * i / n)))
            for i in range(n + 1)]


def rounded_rect(w, h, r, n=6, centre=(0, 0)):
    """Anticlockwise outline."""
    x, y = w / 2, h / 2
    rs = r if hasattr(r, '__len__') else (r,) * 4        # right-low, right-high, left-high, left-low
    pts = []
    for (sx, sy, a), k in zip(((1, -1, -90), (1, 1, 0), (-1, 1, 90), (-1, -1, 180)), rs):
        pts += arc(centre[0] + sx * (x - k), centre[1] + sy * (y - k), k, a, a + 90, n)
    return pts


def fillet(points, n=5, closed=False):
    """Polyline whose corners (x, y, radius) are turned by arcs."""
    out, m = [], len(points)
    for i, q in enumerate(points):
        b = Vector(q[:2])
        r = q[2] if len(q) > 2 else 0
        if not r or (not closed and i in (0, m - 1)):
            out.append(tuple(b))
            continue
        a, c = Vector(points[i - 1][:2]), Vector(points[(i + 1) % m][:2])
        u, v = (a - b).normalized(), (c - b).normalized()
        half = math.acos(max(-1, min(1, u.dot(v)))) / 2
        if half > PI / 2 - 1e-3:
            out.append(tuple(b))
            continue
        reach = min(r / math.tan(half), .49 * (a - b).length, .49 * (c - b).length)
        rad = reach * math.tan(half)
        centre = b + (u + v).normalized() * (rad / math.sin(half))
        s, e = b + u * reach - centre, b + v * reach - centre
        turn = math.atan2(s.x * e.y - s.y * e.x, s.dot(e))
        for k in range(n + 1):
            t = turn * k / n
            out.append((centre.x + s.x * math.cos(t) - s.y * math.sin(t), centre.y + s.x * math.sin(t) + s.y * math.cos(t)))
    return out


def inset(outline, d):
    """Offset an anticlockwise outline inwards by d along its vertex normals."""
    p = np.array(outline)
    a, b = np.roll(p, 1, 0), np.roll(p, -1, 0)
    e0, e1 = p - a, b - p
    n0 = np.stack([-e0[:, 1], e0[:, 0]], 1) / np.maximum(np.linalg.norm(e0, axis=1, keepdims=True), 1e-12)
    n1 = np.stack([-e1[:, 1], e1[:, 0]], 1) / np.maximum(np.linalg.norm(e1, axis=1, keepdims=True), 1e-12)
    n = n0 + n1
    n /= np.maximum((n * n).sum(1, keepdims=True), .5) / 2
    return [tuple(q) for q in p + n * d]


def smooth_path(points, n=8, closed=False):
    """Centripetal-ish Catmull-Rom through 3D points."""
    p = [Vector(q) for q in points]
    out, m = [], len(p)
    for i in range(m if closed else m - 1):
        p0 = p[i - 1] if closed or i else p[0] * 2 - p[1]
        p1, p2 = p[i], p[(i + 1) % m]
        p3 = p[(i + 2) % m] if closed or i + 2 < m else p2 * 2 - p1
        for k in range(n):
            t = k / n
            out.append(.5 * ((2 * p1) + (p2 - p0) * t + (2 * p0 - 5 * p1 + 4 * p2 - p3) * t * t + (3 * p1 - p0 - 3 * p2 + p3) * t ** 3))
    if not closed:
        out.append(p[-1])
    return out


# --------------------------------------------------------------------------
# Meshes. Each returns (vertices, faces, uvs per corner in metres or None).

class Shape:
    def __init__(self, verts, faces, uv=None):
        self.v, self.f, self.uv = [tuple(q) for q in verts], [tuple(q) for q in faces], uv

    def moved(self, matrix):
        flip = matrix.to_3x3().determinant() < 0
        v = [tuple(matrix @ Vector(q)) for q in self.v]
        if flip:
            return Shape(v, [f[::-1] for f in self.f], [u[::-1] for u in self.uv] if self.uv else None)
        return Shape(v, self.f, self.uv)

    def at(self, x=0, y=0, z=0, rx=0, ry=0, rz=0, s=1):
        s = s if hasattr(s, '__len__') else (s, s, s)
        return self.moved(Matrix.Translation((x, y, z)) @ Matrix.Rotation(rz, 4, 'Z') @ Matrix.Rotation(ry, 4, 'Y')
                          @ Matrix.Rotation(rx, 4, 'X') @ Matrix.Diagonal((*s, 1)))

    def __add__(self, other):
        n = len(self.v)
        uv = self.uv + other.uv if self.uv is not None and other.uv is not None else None
        return Shape(self.v + other.v, self.f + [tuple(i + n for i in f) for f in other.f], uv)

    @property
    def tris(self):
        return sum(len(f) - 2 for f in self.f)


def merge(shapes):
    out = Shape([], [], [] if all(s.uv is not None for s in shapes) else None)
    for s in shapes:
        out = out + s
    return out


def lathe(profile, n=96, wobble=None, start=0.0, close=True):
    """Turn (radius, height) pairs about Z, bottom to top outside, so faces point out.
    Laid out flat as unrolled walls and plain discs."""
    pts = [(max(q[0], 0), q[1]) for q in profile]
    verts, faces, uvs, index = [], [], [], []
    for r, h in pts:
        if r < 1e-9:
            index.append([len(verts)] * (n + 1))
            verts.append((0, 0, h))
            continue
        row = []
        for i in range(n):
            a = start + 2 * PI * i / n
            rr, hh = wobble(r, h, a) if wobble else (r, h)
            verts.append((rr * math.cos(a), rr * math.sin(a), hh))
            row.append(len(verts) - 1)
        index.append(row + [row[0]])
    # Runs of the profile that lie flat are seen from above; the others are unrolled.
    runs = []
    for j in range(len(pts) - 1):
        (r0, h0), (r1, h1) = pts[j], pts[j + 1]
        flat = abs(h1 - h0) < .62 * abs(r1 - r0) and min(r0, r1) < .72 * max(r0, r1)
        if not runs or runs[-1][0] != flat or flat and (r1 - r0) * runs[-1][3] < 0:
            runs.append([flat, j, j + 1, r1 - r0])
        else:
            runs[-1][2] = j + 1
    for flat, lo_, hi_, _ in runs:
        mean = np.average([(pts[j][0] + pts[j + 1][0]) / 2 for j in range(lo_, hi_)],
                          weights=[math.dist(pts[j], pts[j + 1]) + 1e-9 for j in range(lo_, hi_)])
        along = 0.0
        for j in range(lo_, hi_):
            lo, hi = index[j], index[j + 1]
            step = math.dist(pts[j], pts[j + 1])
            for i in range(n):
                quad = [lo[i], lo[i + 1], hi[i + 1], hi[i]]
                if flat:
                    a0, a1 = 2 * PI * i / n, 2 * PI * (i + 1) / n
                    r0, r1 = pts[j][0], pts[j + 1][0]
                    coords = [(r0 * math.cos(a0), r0 * math.sin(a0)), (r0 * math.cos(a1), r0 * math.sin(a1)),
                              (r1 * math.cos(a1), r1 * math.sin(a1)), (r1 * math.cos(a0), r1 * math.sin(a0))]
                else:
                    t0, t1 = 2 * PI * i / n * mean, 2 * PI * (i + 1) / n * mean
                    coords = [(t0, along), (t1, along), (t1, along + step), (t0, along + step)]
                keep = [k for k in range(4) if quad[k] != quad[(k + 1) % 4]]
                if len(keep) < 3:
                    continue
                faces.append(tuple(quad[k] for k in keep))
                uvs.append([coords[k] for k in keep])
            along += step
    return Shape(verts, faces, uvs)


def grid(fn, us, vs, closed_u=False):
    """Parametric patch; faces point along d/du x d/dv."""
    us, vs = [np.linspace(0, 1, k + 1) if isinstance(k, int) else k for k in (us, vs)]
    nu = len(us) - (1 if closed_u else 0)
    verts = [tuple(fn(float(u), float(v))) for v in vs for u in us[:nu]]
    faces = []
    for j in range(len(vs) - 1):
        for i in range(len(us) - 1):
            k = (i + 1) % nu
            faces.append((j * nu + i, j * nu + k, (j + 1) * nu + k, (j + 1) * nu + i))
    return Shape(verts, faces)


def slab(outline, z0, z1, top=0.0, bottom=0.0, n=3, caps=(True, True), power=1.0):
    """Extruded outline with rounded edges at the top and bottom."""
    rings = []
    if bottom > 0:
        for k in range(n + 1):
            a = PI / 2 * k / n
            rings.append((bottom * (1 - math.sin(a)), z0 + bottom * (1 - math.cos(a))))
    else:
        rings.append((0, z0))
    if top > 0:
        for k in range(n + 1):
            a = PI / 2 * k / n
            rings.append((top * (1 - math.cos(a)), z1 - top * (1 - math.sin(a))))
    else:
        rings.append((0, z1))
    m, verts, faces = len(outline), [], []
    for d, z in rings:
        verts += [(x, y, z) for x, y in (inset(outline, d) if d > 0 else outline)]
    for j in range(len(rings) - 1):
        faces += [(j * m + i, j * m + (i + 1) % m, (j + 1) * m + (i + 1) % m, (j + 1) * m + i) for i in range(m)]
    if caps[0]:
        faces.append(tuple(reversed(range(m))))
    if caps[1]:
        faces.append(tuple(range((len(rings) - 1) * m, len(rings) * m)))
    return Shape(verts, faces)


def plate(outline, holes, z0, z1, edge=0.0):
    """Flat sheet with holes (all anticlockwise), walls included. Triangulated by bmesh."""
    bm = bmesh.new()
    loops = [outline] + [h[::-1] for h in holes]
    edges = []
    rings = []
    for loop in loops:
        vs = [bm.verts.new((x, y, z1)) for x, y in loop]
        rings.append(vs)
        edges += [bm.edges.new((vs[i], vs[(i + 1) % len(vs)])) for i in range(len(vs))]
    bmesh.ops.triangle_fill(bm, use_beauty=True, use_dissolve=False, edges=edges, normal=(0, 0, 1))
    bm.verts.index_update()
    verts = [tuple(v.co) for v in bm.verts]
    faces = []
    for f in bm.faces:
        idx = [v.index for v in f.verts]
        faces.append(tuple(idx if f.normal.z > 0 else idx[::-1]))
    for vs in rings:
        m = len(vs)
        first = len(verts)
        verts += [(v.co.x, v.co.y, z0) for v in vs]
        for i in range(m):
            j = (i + 1) % m
            faces.append((first + i, first + j, vs[j].index, vs[i].index))
    bm.free()
    return Shape(verts, faces)


def corners(w, h, r, n):
    """The four corner arcs of a rounded rectangle, anticlockwise from the lower right. A radius of
    nothing gives n+1 points in one place, so outlines of different sizes always match point by point."""
    x, y = w / 2 - r, h / 2 - r
    return [[(sx * x + r * math.cos(math.radians(a + 90 * k / n)), sy * y + r * math.sin(math.radians(a + 90 * k / n))) for k in range(n + 1)]
            for sx, sy, a in ((1, -1, -90), (1, 1, 0), (-1, 1, 90), (-1, -1, 180))]


def mitred(w, h, r, profile, nx=1, ny=1, n=10, along=1.0, across=1.0):
    """A frame of the given (inwards, up) profile round a rectangle with round corners, faces outwards.
    Further in than the radius the corners close to a mitre instead of folding over (as `inset` would).
    `nx`, `ny`: pieces per side, so its inner edge meets a grid of the same count point for point.
    Laid out as four lengths cut in the middle of the corners, stretched by `along` and `across`."""
    rows, index, known, verts = [], [], {}, []
    for d, z in profile:
        c = corners(w - 2 * d, h - 2 * d, max(r - d, 0), n)
        loop = []
        for k in range(4):
            a, b, m = c[k], c[(k + 1) % 4], (ny, nx, ny, nx)[k]
            loop += a + [(a[-1][0] + (b[0][0] - a[-1][0]) * i / m, a[-1][1] + (b[0][1] - a[-1][1]) * i / m) for i in range(1, m)]
        rows.append([(x, y, z) for x, y in loop])
        ids = []
        for q in rows[-1]:
            key = tuple(round(v, 7) for v in q)
            if key not in known:
                known[key] = len(verts)
                verts.append(q)
            ids.append(known[key])
        index.append(ids)
    size, sides = len(rows[0]), []
    # Which side each step of the loop belongs to: changes half way round every corner.
    turn = [n + 1 + ny - 1, 2 * (n + 1) + ny + nx - 2, 3 * (n + 1) + 2 * ny + nx - 3]
    starts = [0] + turn
    side = []
    for i in range(size):
        k = max(j for j in range(4) if i >= starts[j])
        side.append(k if i - starts[k] >= n // 2 else (k + 3) % 4)       # 0 right, 1 back, 2 left, 3 front
    up = [0.0]
    for a, b in zip(profile, profile[1:]):
        up.append(up[-1] + math.dist(a, b))
    flat = lambda q, k: {0: q[1], 1: -q[0], 2: -q[1], 3: q[0]}[k] * along + 60 * k
    faces, uv = [], []
    for j in range(len(rows) - 1):
        for i in range(size):
            t = (i + 1) % size
            ring = [(j, i), (j, t), (j + 1, t), (j + 1, i)]
            ids = [index[a][b] for a, b in ring]
            keep = [m for m in range(4) if ids[m] != ids[(m + 1) % 4]]
            if len(keep) < 3 or len({ids[m] for m in keep}) < 3:
                continue
            faces.append(tuple(ids[m] for m in keep))
            sides.append(side[i])
            uv.append([(flat(rows[ring[m][0]][ring[m][1]], side[i]), up[ring[m][0]] * across) for m in keep])
    out = Shape(verts, faces, uv)
    out.sides = sides
    return out


def lengths(frame, *keep):
    """Some of the four lengths of a mitred frame: 0 right, 1 back, 2 left, 3 front."""
    k = [i for i, s in enumerate(frame.sides) if s in keep]
    return Shape(frame.v, [frame.f[i] for i in k], [frame.uv[i] for i in k])


def smooth_profile(points, step=.0015, soft=0):
    """A turned outline as one flowing curve through (radius, height) points, at even steps. `soft`
    rounds of averaging take the last jumps in curvature out, which a glaze would show as bands."""
    curve = [(q[0], q[1]) for q in smooth_path([(a, b, 0) for a, b in points], 40)]
    at = np.r_[0, np.cumsum([math.dist(a, b) for a, b in zip(curve, curve[1:])])]
    t = np.linspace(0, at[-1], max(2, round(at[-1] / step)) + 1)
    p = np.stack([np.interp(t, at, [q[k] for q in curve]) for k in (0, 1)], 1)
    for _ in range(soft):
        p[1:-1] = (p[:-2] + p[2:] + 2 * p[1:-1]) / 4
    return [tuple(q) for q in p.tolist()]


def key(w, h, r, z0, z1, edge, arc, rows=4, n=1, corner=1, centre=(0, 0)):
    """A push key: straight sides, a narrow bevel and a top that is level across and hollowed by `arc`
    from front to back in one shallow curve."""
    ys = [-1 + 2 * k / rows for k in range(rows + 1)]
    def outline(d):
        c = corners(w - 2 * d, h - 2 * d, max(r - d, 0), corner)
        inner = h / 2 - r
        right = [(w / 2 - d, y * inner) for y in ys[1:-1]]
        left = [(-w / 2 + d, -y * inner) for y in ys[1:-1]]
        return c[0] + right + c[1] + c[2] + left + c[3]
    fall = lambda y: arc * (1 - min(1, (y / (h / 2 - edge)) ** 2))
    steps = [(0, z0)] + [(edge * (1 - math.cos(PI / 2 * k / n)), z1 - edge * (1 - math.sin(PI / 2 * k / n))) for k in range(n + 1)]
    m = len(outline(0))
    verts, faces = [], []
    for j, (d, z) in enumerate(steps):
        verts += [(x + centre[0], y + centre[1], z - (fall(y) if j else 0)) for x, y in outline(d)]
    for j in range(len(steps) - 1):
        faces += [(j * m + i, j * m + (i + 1) % m, (j + 1) * m + (i + 1) % m, (j + 1) * m + i) for i in range(m)]
    # The top in level strips from the right side to the left.
    top = (len(steps) - 1) * m
    k = corner + 1
    right = [top + i for i in range(corner, corner + rows)] + [top + k + rows - 1]
    left = [top + m - 1 - i for i in range(corner, corner + rows)] + [top + m - 1 - (k + rows - 1)]
    for a in range(rows):
        faces.append((left[a], right[a], right[a + 1], left[a + 1]))
    if corner:
        low = [top + i for i in range(corner + 1)] + [top + m - 1 - i for i in range(corner, -1, -1)]
        high = [top + k + rows - 1 + i for i in range(2 * corner + 2)]
        faces += [tuple(low), tuple(high)]
    return Shape(verts, faces)


def tube(path, radius, n=12, closed=False, caps=True, section=None, up=None, twist=0.0):
    """Sweep a round (or `section`) profile along a 3D polyline without twisting."""
    p = [Vector(q) for q in path]
    m = len(p)
    tang = []
    for i in range(m):
        a, b = p[i - 1] if closed or i else p[0], p[(i + 1) % m] if closed or i < m - 1 else p[-1]
        tang.append((b - a).normalized())
    ref = Vector(up) if up else (Vector((0, 0, 1)) if abs(tang[0].z) < .9 else Vector((1, 0, 0)))
    side = tang[0].cross(ref).normalized()
    verts, faces = [], []
    ring = section or [(math.cos(2 * PI * i / n), math.sin(2 * PI * i / n)) for i in range(n)]
    n = len(ring)
    for i in range(m):
        if up:
            side = tang[i].cross(Vector(up)).normalized()
        else:
            side = (side - tang[i] * side.dot(tang[i])).normalized()
        nor = side.cross(tang[i])
        r = radius(i / max(m - 1, 1)) if callable(radius) else radius
        for x, y in ring:
            verts.append(tuple(p[i] + side * (x * r) + nor * (y * r)))
    for i in range(m if closed else m - 1):
        a, b = i * n, ((i + 1) % m) * n
        faces += [(a + k, b + k, b + (k + 1) % n, a + (k + 1) % n) for k in range(n)]
    # `side x nor` runs against the path, so the sides above already face outwards.
    along = [0.0]
    for a, b in zip(p, p[1:] + p[:1]):
        along.append(along[-1] + (b - a).length)
    girth = [0.0]
    for k in range(n):
        girth.append(girth[-1] + (Vector(verts[k]) - Vector(verts[(k + 1) % n])).length)
    uv = [[(along[i], girth[k]), (along[i + 1], girth[k]), (along[i + 1], girth[k + 1]), (along[i], girth[k + 1])]
          for i in range(m if closed else m - 1) for k in range(n)]
    if caps and not closed:
        faces.append(tuple(range(n)))
        faces.append(tuple(reversed(range((m - 1) * n, m * n))))
        uv += [[(x * .5 * girth[-1] / PI + 9 + 9 * e, y * .5 * girth[-1] / PI) for x, y in (ring[::-1] if e else ring)] for e in (0, 1)]
    return Shape(verts, faces, uv)


def roll_out(shape, columns):
    """Flatten a `grid` patch by its own lengths: rows across, the middle column along."""
    v = [Vector(q) for q in shape.v]
    n = columns + 1
    rows = len(v) // n
    mid = n // 2
    y, flat = 0.0, []
    for r in range(rows):
        row = v[r * n:(r + 1) * n]
        if r:
            y += (row[mid] - v[(r - 1) * n + mid]).length
        x = [0.0]
        for a, b in zip(row, row[1:]):
            x.append(x[-1] + (b - a).length)
        flat += [(q - x[mid], y) for q in x]
    return Shape(shape.v, shape.f, [[flat[i] for i in f] for f in shape.f])


def box_out(shape):
    """Plain projections along whichever axis each face looks down; chamfers go with their face."""
    axes = [Vector(a) for a in ((0, 0, 1), (0, 0, -1), (0, -1, 0), (0, 1, 0), (1, 0, 0), (-1, 0, 0))]
    look = [(0, 1), (0, 1), (0, 2), (0, 2), (1, 2), (1, 2)]
    uv = []
    for f in shape.f:
        p = [Vector(shape.v[i]) for i in f]
        n = Vector()
        for i in range(1, len(p) - 1):
            n += (p[i] - p[0]).cross(p[i + 1] - p[0])
        n.normalize()
        k = max(range(6), key=lambda i: n.dot(axes[i]) * (1.03 - .004 * i))
        a, b = look[k]
        uv.append([(q[a] + 20 * k, q[b]) for q in p])
    return Shape(shape.v, shape.f, uv)


def cut(shape, step=.10):
    """Split long quads: the baked light sits on the vertices, and four corners cannot carry a shadow."""
    verts, faces, uvs = list(shape.v), [], []
    known = {}

    def point(p):
        key = tuple(round(c, 6) for c in p)
        if key not in known:
            known[key] = len(verts)
            verts.append(tuple(p))
        return known[key]
    for i, p in enumerate(shape.v):
        known.setdefault(tuple(round(c, 6) for c in p), i)
    for k, f in enumerate(shape.f):
        uv = shape.uv[k] if shape.uv else None
        p = [Vector(shape.v[i]) for i in f]
        n = [1, 1]
        if len(f) == 4:
            n = [max(1, math.ceil(max((p[1] - p[0]).length, (p[2] - p[3]).length) / step - .01)), max(1, math.ceil(max((p[3] - p[0]).length, (p[2] - p[1]).length) / step - .01))]
        if n == [1, 1]:
            faces.append(f)
            uvs.append(uv)
            continue

        def at(q, a, b):
            q = [Vector(c) for c in q]
            return (q[0] * (1 - a) + q[1] * a) * (1 - b) + (q[3] * (1 - a) + q[2] * a) * b
        for i in range(n[0]):
            for j in range(n[1]):
                ring = [(i, j), (i + 1, j), (i + 1, j + 1), (i, j + 1)]
                faces.append(tuple(point(at(p, a / n[0], b / n[1])) for a, b in ring))
                uvs.append([tuple(at(uv, a / n[0], b / n[1])) for a, b in ring] if uv else None)
    return Shape(verts, faces, uvs if shape.uv else None)


def crossed(shape):
    """Quads as triangles, split along their shorter diagonal. The two sides of a sheet must be split
    alike: over a twisted quad the other diagonal lies far enough off for the back to come through the front."""
    faces, uvs = [], []
    for k, f in enumerate(shape.f):
        ways = [tuple(range(len(f)))]
        if len(f) == 4:
            p = [Vector(shape.v[i]) for i in f]
            a, b = sorted((round((p[i] - p[i + 2]).length, 7), i) for i in (0, 1))
            if a[0] == b[0]:
                a = min((sorted((tuple(p[i]), tuple(p[i + 2]))), i) for i in (0, 1))
            i = a[1]
            ways = [(i, i + 1, i + 2), (i, i + 2, (i + 3) % 4)]
        for w in ways:
            faces.append(tuple(f[j] for j in w))
            uvs.append([shape.uv[k][j] for j in w] if shape.uv and shape.uv[k] else None)
    return Shape(list(shape.v), faces, uvs if shape.uv else None)


def only(shape, *ways, limit=.6):
    """The faces that look along one of `ways`."""
    ways = [Vector(w) for w in ways]
    keep = []
    for k, f in enumerate(shape.f):
        n = Vector()
        p = [Vector(shape.v[i]) for i in f]
        for i in range(1, len(p) - 1):
            n += (p[i] - p[0]).cross(p[i + 1] - p[0])
        if n.length and max(n.normalized().dot(w) for w in ways) > limit:
            keep.append(k)
    return Shape(shape.v, [shape.f[k] for k in keep], [shape.uv[k] for k in keep] if shape.uv else None)


def rbox(size, radius, n=3, at=(0, 0, 0)):
    """Box with evenly rounded edges, centred."""
    bm = bmesh.new()
    bmesh.ops.create_cube(bm, size=1.0)
    for v in bm.verts:
        v.co = Vector((v.co.x * size[0], v.co.y * size[1], v.co.z * size[2])) + Vector(at)
    if radius:
        bmesh.ops.bevel(bm, geom=list(bm.edges), offset=min(radius, min(size) * .499), segments=n, profile=.5, affect='EDGES')
    bm.verts.index_update()
    s = Shape([v.co[:] for v in bm.verts], [tuple(v.index for v in f.verts) for f in bm.faces])
    bm.free()
    return s


def dish(outline, z0, z1, edge, depth, cylinder=None, rows=10, n=4):
    """A key cap: rounded shoulders and a hollow finger dish. `cylinder` 'x'/'y' hollows one way only."""
    # The hollow is only as round as the outline has points.
    outline = [(p[0] + (q[0] - p[0]) * k / m, p[1] + (q[1] - p[1]) * k / m) for p, q in zip(outline, outline[1:] + outline[:1])
               for m in [max(1, round(math.dist(p, q) / .0016))] for k in range(m)]
    side = slab(outline, z0, z1, edge, 0, n, (True, False))
    rim = inset(outline, edge)
    c = np.mean(np.array(rim), 0)
    half = np.abs(np.array(rim) - c).max(0)
    m = len(outline)
    first = len(side.v) - m
    verts, faces = list(side.v), list(side.f)
    prev = list(range(first, first + m))
    for k in range(1, rows + 1):
        t = 1 - k / rows
        row = []
        for x, y in rim:
            px, py = c[0] + (x - c[0]) * t, c[1] + (y - c[1]) * t
            qx, qy = (px - c[0]) / half[0], (py - c[1]) / half[1]
            q = {None: (1 - qx * qx) * (1 - qy * qy), 'x': (1 - qx * qx) * (1 - qy ** 4), 'y': (1 - qy * qy) * (1 - qx ** 4)}[cylinder]
            verts.append((px, py, z1 - depth * max(q, 0)))
            row.append(len(verts) - 1)
        faces += [(prev[i], prev[(i + 1) % m], row[(i + 1) % m], row[i]) for i in range(m)]
        prev = row
    return Shape(verts, faces)


# --------------------------------------------------------------------------
# Objects

def make(name, shape, material=None, smooth=40, weld=0.0, collection=None):
    mesh = bpy.data.meshes.new(name)
    mesh.from_pydata(shape.v, [], shape.f)
    if shape.uv is not None:
        layer = mesh.uv_layers.new(name='UVMap')
        layer.data.foreach_set('uv', np.array([c for f in shape.uv for c in f], np.float32).ravel())
    if material:
        mesh.materials.append(material)
    if weld:
        bm = bmesh.new()
        bm.from_mesh(mesh)
        bmesh.ops.remove_doubles(bm, verts=bm.verts, dist=weld)
        bm.to_mesh(mesh)
        bm.free()
    mesh.polygons.foreach_set('use_smooth', [True] * len(mesh.polygons))
    if smooth is not None and smooth < 180:
        mesh.set_sharp_from_angle(angle=math.radians(smooth))
    mesh.update()
    obj = bpy.data.objects.new(name, mesh)
    (collection or bpy.context.scene.collection).objects.link(obj)
    return obj


def displace(obj, fn):
    """Move each vertex along its normal by fn(x, y, z arrays)."""
    m = obj.data
    n = len(m.vertices)
    co, no = np.empty(n * 3, np.float32), np.empty(n * 3, np.float32)
    m.vertices.foreach_get('co', co)
    m.vertices.foreach_get('normal', no)
    co, no = co.reshape(-1, 3), no.reshape(-1, 3)
    m.vertices.foreach_set('co', (co + no * np.asarray(fn(co[:, 0], co[:, 1], co[:, 2]))[:, None]).astype(np.float32).ravel())
    m.update()
    return obj


class Item:
    """One object on its spot: `high` parts (dense, never shipped) and `low` shapes."""
    ALL = {}

    def __init__(self, name, place, yaw=0.0, weight=1.0, reach=.004):
        self.name, self.weight, self.reach = name, weight, reach
        self.matrix = Matrix.Translation(G(*place)) @ Matrix.Rotation(yaw, 4, 'Z')
        self.high, self.panes, self.low, self.extra = [], [], [], []
        self.collection = bpy.data.collections.new(name)
        bpy.context.scene.collection.children.link(self.collection)
        Item.ALL[name] = self

    def add(self, name, shape, material, smooth=40, weld=0.0, pane=False):
        obj = make(self.name + '_' + name, shape, material, smooth, weld, self.collection)
        obj.matrix_world = self.matrix
        (self.panes if pane else self.high).append(obj)
        return obj

    def light(self, shape, weight=1.0, smooth=46, **kw):
        """A shipping piece. `weight` scales its share of texels."""
        shape = cut(shape)
        if kw.get('thin'):
            shape = crossed(shape)
        self.low.append(dict(shape=shape, weight=weight, smooth=smooth, **kw))
        return shape

    @property
    def tris(self):
        return sum(q['shape'].tris for q in self.low)


# Smooth tiling noise for modelling, in metres.
_FIELDS = {}


def bumps(x, y, z, size, seed=1):
    """-1..1 value noise in 3D with features about `size` across."""
    rng = _FIELDS.setdefault(seed, np.random.default_rng(seed).uniform(-1, 1, (32, 32, 32)).astype(np.float32))
    q = [np.asarray(k, np.float32) / size + 100 for k in np.broadcast_arrays(x, y, z)]
    i = [np.floor(k).astype(int) for k in q]
    f = [k - j for k, j in zip(q, i)]
    f = [k * k * (3 - 2 * k) for k in f]
    out = 0
    for a in (0, 1):
        for b in (0, 1):
            for c in (0, 1):
                w = (f[0] if a else 1 - f[0]) * (f[1] if b else 1 - f[1]) * (f[2] if c else 1 - f[2])
                out = out + w * rng[(i[0] + a) % 32, (i[1] + b) % 32, (i[2] + c) % 32]
    return out
