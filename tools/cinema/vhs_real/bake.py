"""Print the dense models onto two 2048 atlases for their light counterparts.

    blender -b --factory-startup --python-exit-code 1 -P tools/cinema/vhs_real/bake.py -- [--samples 48] [--size 2048]

Writes to build/vhs-real: cinema_{props,furniture}_{color.jpg,detail.png} and props.blend with the
objects "Props" and "Furniture" (UV map "Atlas", vertex attribute "Hand" for the clock's hands).
Maps follow docs/CINEMA_NEAR_FIELD_20261228_CN.md: detail RGB is the world normal in Godot axes,
alpha the kind of surface as cinema_near_field.gdshaderinc reads it.
"""
import argparse
import math
import shutil
import subprocess
import sys
import time
from pathlib import Path

import bmesh
import bpy
import numpy as np
from mathutils import Matrix, Vector
from mathutils.bvhtree import BVHTree

HERE = Path(__file__).resolve().parent
sys.path[:0] = [str(HERE), str(HERE.parent)]
from kit import Item, Mat, WORK, box_out

# Millimetres per texel, before the whole atlas is fitted.
ATLASES = {
    'props': dict(cassette=.36, remote=.36, coaster=.52, mug=.37, ashtray=.39, tissue=.46, strip=.47, volume=.36, tone=.36, channel=.36,
                  tune=.36, screws=.18, recorder=.56, tapes=.64, clock=1.0, hands=.7, switch=.6),
    'furniture': dict(table=.75, console=1.1, sidetable=1.3, pulls=.9, lamp=.9, flask=.8, plant=1.5, front=1.05, aerials=1.6, lines=3.0, rug=2.8,
                      frames=2.0, pelmet=3.0, lock=1.0, feet=2.0, pendant=1.9, shade=1.3),
}
MARGIN = 3                       # texels between islands
# Things seen from a step or two away, a pixel to every two to four texels: slopes and glints narrower
# than that would break up into dots, so compose.py softens them by so many texels.
STEADY = dict(front=1.3, strip=1.2, volume=1.0, tone=1.0, channel=1.0, tune=1.0, remote=1.1, recorder=1.2, console=1.0, sidetable=1.0,
              table=.8, pendant=1.2, aerials=1.2)
DEPTH = dict(cassette=.016, tissue=.010, front=.018, recorder=.012, console=.020, strip=.010, table=.006)


def assemble():
    import controls, deck, furniture, table_items, television, tissue, trim
    makers = {k: v for g in (table_items, tissue, controls, deck, television, furniture, trim) for k, v in g.ITEMS.items()}
    wanted = [n for names in ATLASES.values() for n in names]
    assert set(wanted) == set(makers), set(wanted) ^ set(makers)
    for n in wanted:
        makers[n]()
    print('DENSE', sum(len(o.data.polygons) for it in Item.ALL.values() for o in it.high), 'faces', flush=True)


# --------------------------------------------------------------------------
# Flattening

def flatten(piece):
    """UVs in metres for one shipping piece."""
    s = piece['shape']
    s = s if s.uv is not None else box_out(s)
    return np.array([c for f in s.uv for c in f], np.float64)


def islands(piece):
    """Loop indices of each patch that hangs together in the flat."""
    s, uv = piece['shape'], piece['uv']
    parent = {}

    def root(k):
        while parent[k] != k:
            parent[k] = parent[parent[k]]
            k = parent[k]
        return k
    at, first = 0, []
    for f in s.f:
        keys = [(i, round(uv[at + n][0], 6), round(uv[at + n][1], 6)) for n, i in enumerate(f)]
        for k in keys:
            parent.setdefault(k, k)
        for k in keys[1:]:
            parent[root(k)] = root(keys[0])
        first.append((keys[0], at, at + len(f)))
        at += len(f)
    out = {}
    for k, a, b in first:
        out.setdefault(root(k), []).extend(range(a, b))
    return [np.array(v) for v in out.values()]


def fit(rects, side):
    """MaxRects, best short side. Returns (x, y, turned) per rect, or None if they do not fit."""
    free = [(0, 0, side, side)]
    put = [None] * len(rects)
    for i in sorted(range(len(rects)), key=lambda i: (-max(rects[i]), -min(rects[i]))):
        best = None
        for turned in (False, True):
            w, h = rects[i][::-1] if turned else rects[i]
            for fx, fy, fw, fh in free:
                if w <= fw and h <= fh:
                    score = (min(fw - w, fh - h), max(fw - w, fh - h))
                    if best is None or score < best[0]:
                        best = (score, fx, fy, w, h, turned)
        if best is None:
            return None
        _, x, y, w, h, turned = best
        put[i] = (x, y, turned)
        cut = []
        for fx, fy, fw, fh in free:
            if x >= fx + fw or x + w <= fx or y >= fy + fh or y + h <= fy:
                cut.append((fx, fy, fw, fh))
                continue
            if x > fx: cut.append((fx, fy, x - fx, fh))
            if x + w < fx + fw: cut.append((x + w, fy, fx + fw - x - w, fh))
            if y > fy: cut.append((fx, fy, fw, y - fy))
            if y + h < fy + fh: cut.append((fx, y + h, fw, fy + fh - y - h))
        cut.sort(key=lambda r: -r[2] * r[3])
        free = []
        for r in cut:
            if not any(r[0] >= q[0] and r[1] >= q[1] and r[0] + r[2] <= q[0] + q[2] and r[1] + r[3] <= q[1] + q[3] for q in free):
                free.append(r)
    return put


def pack(names, size):
    """All islands of an atlas laid out together; returns its pieces with final UVs."""
    pieces, parts = [], []
    for n, mm in names.items():
        for q in Item.ALL[n].low:
            q = dict(q, item=n, uv=flatten(q) * (1000 / mm * q['weight']))       # in texels
            pieces.append(q)
            for loops in islands(q):
                box = q['uv'][loops]
                parts.append((q, loops, box.min(0), np.ptp(box, 0)))
    lo, hi, good = .3, 1.6, None
    for _ in range(9):
        k = (lo + hi) / 2
        put = fit([(math.ceil(max(p[3][0] * k, 1)) + MARGIN, math.ceil(max(p[3][1] * k, 1)) + MARGIN) for p in parts], size)
        if put:
            lo, good = k, (k, put)
        else:
            hi = k
    k, put = good
    for q in pieces:
        q['final'] = np.zeros_like(q['uv'])
    for (q, loops, low, span), (x, y, turned) in zip(parts, put):
        c = (q['uv'][loops] - low) * k + MARGIN / 2
        if turned:
            c = np.stack([span[1] * k + MARGIN - c[:, 1], c[:, 0]], 1)
        q['final'][loops] = c + (x, y)
    for q in pieces:
        q['uv'] = (q.pop('final') / size).astype(np.float32)
        q['rects'] = [(x, y) + tuple(int(math.ceil(max(c * k, 1))) + MARGIN for c in (p[3][::-1] if turned else p[3])) for p, (x, y, turned) in zip(parts, put) if p[0] is q]
    total = sum(poly(p) for q in pieces for p in loops_of(q))
    print('PACKED %d pieces, %d islands, filled %.2f, texels x%.2f the size asked' % (len(pieces), len(parts), total, 1 / k), flush=True)
    for n, mm in names.items():
        share = [sum(poly(p) for p in loops_of(q)) for q in pieces if q['item'] == n]
        print('   %-10s %.2f mm per texel, %4.1f%% of the sheet: %s' % (n, mm / k, 100 * sum(share), ' '.join('%.1f' % (100 * v) for v in share if v > .002)), flush=True)
    return pieces


def loops_of(piece):
    at = 0
    for f in piece['shape'].f:
        yield piece['uv'][at:at + len(f)]
        at += len(f)


def poly(q):
    return abs(float(np.sum(q[:, 0] * np.roll(q[:, 1], 1) - np.roll(q[:, 0], 1) * q[:, 1]))) / 2


def join(pieces, name, twins, sharp, shift=None):
    """Pieces in world space as one object with the Atlas UVs."""
    verts, faces, uvs, hands, thin, even, marks = [], [], [], [], [], [], []
    for q in pieces:
        m = Matrix.Translation(shift[q['item']] if shift else (0, 0, 0)) @ Item.ALL[q['item']].matrix
        moves = [(0, 0, 0)]
        t = q.get('twin') if twins else None
        if t:
            moves += [t] if not hasattr(t[0], '__len__') else list(t)
        for d in moves:
            first = len(verts)
            verts += [tuple(m @ (Vector(v) + Vector(d))) for v in (parted(q['shape']) if q.get('thin') else q['shape'].v)]
            faces += [tuple(i + first for i in f) for f in q['shape'].f]
            uvs.append(q['uv'])
            hands += [q.get('hand', 0)] * len(q['shape'].v)
            thin += [q.get('thin', 0)] * len(q['shape'].v)
            even += [q.get('even', 0)] * len(q['shape'].v)
            marks += [q['smooth']] * len(q['shape'].f)
    mesh = bpy.data.meshes.new(name)
    mesh.from_pydata(verts, [], faces)
    mesh.uv_layers.new(name='Atlas').data.foreach_set('uv', np.concatenate(uvs).astype(np.float32).ravel())
    mesh.attributes.new('Hand', 'FLOAT', 'POINT').data.foreach_set('value', hands)
    mesh.attributes.new('Thin', 'FLOAT', 'POINT').data.foreach_set('value', thin)
    mesh.attributes.new('Even', 'FLOAT', 'POINT').data.foreach_set('value', even)
    # For printing every face looks straight ahead: slanted normals would slant the rays into raised keys.
    mesh.polygons.foreach_set('use_smooth', [sharp] * len(faces))
    if sharp:
        crease(mesh, marks)
    obj = bpy.data.objects.new(name, mesh)
    bpy.context.scene.collection.objects.link(obj)
    return obj


def parted(sheet, gap=.0004):
    """The two sides of a sheet share their points; hold them apart so neither shades the other."""
    turn = [Vector() for _ in sheet.v]
    for f in sheet.f:
        p = [Vector(sheet.v[i]) for i in f]
        n = sum(((p[i] - p[0]).cross(p[i + 1] - p[0]) for i in range(1, len(p) - 1)), Vector())
        for i in f:
            turn[i] += n
    return [Vector(v) + (n.normalized() * gap if n.length else n) for v, n in zip(sheet.v, turn)]


def crease(mesh, limit):
    """Hard edges where neighbouring faces turn by more than their piece allows."""
    seen = {}
    normals = [p.normal.copy() for p in mesh.polygons]
    for p in mesh.polygons:
        for e in p.edge_keys:
            seen.setdefault(e, []).append(p.index)
    sharp = np.zeros(len(mesh.edges), bool)
    for e in mesh.edges:
        f = seen.get(tuple(sorted(e.vertices)), [])
        if len(f) == 2 and normals[f[0]].angle(normals[f[1]], 0) > math.radians(limit[f[0]]):
            sharp[e.index] = True
    mesh.attributes.new('sharp_edge', 'BOOLEAN', 'EDGE').data.foreach_set('value', sharp)


def audit(pieces):
    """Shipping faces must lie on the dense surface and look the same way."""
    trees = {}
    for n in {q['item'] for q in pieces}:
        v, f = [], []
        for o in Item.ALL[n].high + Item.ALL[n].panes:
            ev = o.evaluated_get(bpy.context.evaluated_depsgraph_get()).to_mesh()
            base = len(v)
            v += [o.matrix_world @ p.co for p in ev.vertices]
            f += [tuple(i + base for i in p.vertices) for p in ev.polygons]
        trees[n] = BVHTree.FromPolygons(v, f)
    for k, q in enumerate(pieces):
        m = Item.ALL[q['item']].matrix
        s = q['shape'].moved(m)
        off, turn, area = [], [], []
        for f in s.f:
            p = [Vector(s.v[i]) for i in f]
            c = sum(p, Vector()) / len(p)
            n = Vector()
            for i in range(1, len(p) - 1):
                n += (p[i] - p[0]).cross(p[i + 1] - p[0])
            if n.length < 1e-12:
                continue
            hit, hn, _, d = trees[q['item']].find_nearest(c)
            if hit is None:
                continue
            off.append(d)
            turn.append(hn.dot(n.normalized()))
            area.append(n.length / 2)
        off, turn, area = np.array(off), np.array(turn), np.array(area)
        bad = float((area * (turn < 0)).sum() / area.sum())
        if bad > .15 and not q.get('thin') or np.average(off, weights=area) > .004:
            print('AUDIT %s piece %d: %.0f%% faces away, mean gap %.1f mm, worst %.1f mm' % (q['item'], k, bad * 100, 1000 * np.average(off, weights=area), 1000 * off.max()), flush=True)


# --------------------------------------------------------------------------
# Printing

def groups(names, together):
    """Items of the same reach and depth; if they stay in place, only such as keep clear of each other."""
    out = []
    for n in names:
        it = Item.ALL[n]
        points = [o.matrix_world @ Vector(c) for o in it.high for c in o.bound_box]
        lo = Vector(min(p[k] for p in points) for k in range(3)) - Vector((.02,) * 3)
        hi = Vector(max(p[k] for p in points) for k in range(3)) + Vector((.02,) * 3)
        want = (it.reach, DEPTH.get(n, .008))
        for g in out:
            if g['want'] == want and not (together and any(all(lo[k] < b[k] and a[k] < hi[k] for k in range(3)) for a, b in g['boxes'])):
                break
        else:
            g = dict(want=want, names=[], boxes=[])
            out.append(g)
        g['names'].append(n)
        g['boxes'].append((lo, hi))
    return [g['names'] for g in out]


def hash_name(name):
    return int.from_bytes(name.encode()[:7], 'little')


def weave(parts):
    """The dense objects as one, each keeping its own coordinates for its patterns: every texel is
    looked up in every source object in turn, on one processor core."""
    graph = bpy.context.evaluated_depsgraph_get()
    made = []
    for o, move in parts:
        mesh = bpy.data.meshes.new_from_object(o.evaluated_get(graph))
        home = np.empty(len(mesh.vertices) * 3, np.float32)
        mesh.vertices.foreach_get('co', home)
        mesh.attributes.new('Home', 'FLOAT_VECTOR', 'POINT').data.foreach_set('vector', home)
        mesh.transform(Matrix.Translation(move) @ o.matrix_world)
        for layer in mesh.uv_layers:
            layer.name = 'UVMap'
        copy = bpy.data.objects.new('Dense', mesh)
        bpy.context.scene.collection.objects.link(copy)
        made.append(copy)
    for o in bpy.context.selected_objects:
        o.select_set(False)
    for o in made:
        o.select_set(True)
    bpy.context.view_layer.objects.active = made[0]
    if len(made) > 1:
        bpy.ops.object.join()
    return made[0]


def at_home():
    """Patterns are drawn in each object's own coordinates; read them from the vertices instead."""
    for m in Mat.ALL.values():
        for n in [n for n in m.t.nodes if n.type == 'TEX_COORD']:
            own = m.t.nodes.new('ShaderNodeAttribute')
            own.attribute_name = 'Home'
            for link in list(n.outputs['Object'].links):
                m.t.links.new(own.outputs['Vector'], link.to_socket)
            assert not any(n.outputs[k].links for k in ('Generated', 'Normal', 'Camera', 'Window', 'Reflection')), m.m.name


def print_own(q, image, sources, shade, extra):
    """Crumpled cloth and film: rays sent in from the plain sheet strike the wrong fold. The dense sheet
    has the same grid as the shipping one, so it is unrolled into the same place and prints itself."""
    name, frame = q['own']
    src = next(o for o in Item.ALL[q['item']].high if o.name == q['item'] + '_' + name)
    mesh = bpy.data.meshes.new_from_object(src.evaluated_get(bpy.context.evaluated_depsgraph_get()))
    n = len(mesh.vertices)
    home = np.empty(n * 3, np.float32)
    mesh.vertices.foreach_get('co', home)
    mesh.attributes.new('Home', 'FLOAT_VECTOR', 'POINT').data.foreach_set('vector', home)
    mesh.transform(src.matrix_world)
    plain = np.array([c for f in q['shape'].uv for c in f])
    turn, *_ = np.linalg.lstsq(np.c_[plain, np.ones(len(plain))], q['uv'], rcond=None)
    assert np.abs(np.c_[plain, np.ones(len(plain))] @ turn - q['uv']).max() < 2e-4, q['item']
    mesh.uv_layers[0].name = 'UVMap'
    loops = np.empty(len(mesh.loops) * 2, np.float32)
    mesh.uv_layers['UVMap'].data.foreach_get('uv', loops)
    at = np.c_[frame(loops.reshape(-1, 2)), np.ones(len(mesh.loops))] @ turn
    atlas = mesh.uv_layers.new(name='Atlas')
    atlas.data.foreach_set('uv', at.astype(np.float32).ravel())
    mesh.uv_layers['UVMap'].active_render = True
    mesh.uv_layers.active = atlas
    # What the shipping sheet leaves out must not run over its neighbours on the map.
    spare = (MARGIN / 2 - 1) / image.size[0]
    fine = ((at > q['uv'].min(0) - spare) & (at < q['uv'].max(0) + spare)).all(1)
    bm = bmesh.new()
    bm.from_mesh(mesh)
    bm.faces.ensure_lookup_table()
    bmesh.ops.delete(bm, geom=[bm.faces[p.index] for p in mesh.polygons if not fine[p.loop_start:p.loop_start + p.loop_total].all()], context='FACES')
    if q.get('back'):
        bmesh.ops.reverse_faces(bm, faces=bm.faces)
    bm.to_mesh(mesh)
    bm.free()
    obj = bpy.data.objects.new('Own', mesh)
    bpy.context.scene.collection.objects.link(obj)
    nodes = []
    for m in mesh.materials:
        slot = m.node_tree.nodes.new('ShaderNodeTexImage')
        slot.image = image
        m.node_tree.nodes.active = slot
        nodes.append((m, slot))
    if shade:
        for o in sources:
            o.hide_render = o is src
    for o in bpy.context.selected_objects:
        o.select_set(False)
    obj.select_set(True)
    bpy.context.view_layer.objects.active = obj
    bpy.ops.object.bake(type='AO' if shade else 'NORMAL' if extra else 'EMIT', use_selected_to_active=False, use_clear=False,
                        margin=0, uv_layer='Atlas', **extra)
    for m, slot in nodes:
        m.node_tree.nodes.remove(slot)
    bpy.data.objects.remove(obj, do_unlink=True)
    bpy.data.meshes.remove(mesh, do_unlink=True)


def calm(q, normals, plain):
    """Draw the shipping mesh's own normals, as the player will have them, into `plain`. Paper, film and
    thin edges keep only part of the relief on top of that. The player lights a slope by its ratio to the
    mesh's rounding, and on the side turned away from the picture, where the ratio's lower half is almost
    nothing, every small dent would come out as a hard-edged patch."""
    size = len(normals)
    obj = join([q], 'Calm', False, True)
    mesh = obj.data
    mesh.calc_loop_triangles()
    uv = np.empty(len(mesh.loops) * 2, np.float32)
    mesh.uv_layers['Atlas'].data.foreach_get('uv', uv)
    uv = uv.reshape(-1, 2) * size - .5
    own = np.array([c.vector[:] for c in mesh.corner_normals])[:, [0, 2, 1]] * (1, 1, -1)
    for t in mesh.loop_triangles:
        a, b, c = p = uv[list(t.loops)]
        area = (b[0] - a[0]) * (c[1] - a[1]) - (b[1] - a[1]) * (c[0] - a[0])
        if abs(area) < 1e-6:
            continue
        lo, hi = np.floor(p.min(0)).astype(int), np.ceil(p.max(0)).astype(int) + 1
        x, y = np.meshgrid(np.arange(lo[0], hi[0]), np.arange(lo[1], hi[1]))
        v = ((x - a[0]) * (c[1] - a[1]) - (y - a[1]) * (c[0] - a[0])) / area
        w = ((b[0] - a[0]) * (y - a[1]) - (b[1] - a[1]) * (x - a[0])) / area
        inside = (v >= -.01) & (w >= -.01) & (v + w <= 1.01) & (x >= 0) & (y >= 0) & (x < size) & (y < size)
        x, y, v, w = x[inside], size - 1 - y[inside], v[inside, None], w[inside, None]
        n = own[list(t.loops)]
        n = n[0] * (1 - v - w) + n[1] * v + n[2] * w
        n /= np.maximum(np.linalg.norm(n, axis=1, keepdims=True), 1e-6)
        plain[y, x] = n * .5 + .5
        if not q.get('relief'):
            continue
        dense = normals[y, x]
        there = dense.max(1) >= 0
        out = n * (1 - q['relief']) + (dense * 2 - 1) * q['relief']
        out /= np.maximum(np.linalg.norm(out, axis=1, keepdims=True), 1e-6)
        normals[y[there], x[there]] = out[there] * .5 + .5
    bpy.data.objects.remove(obj, do_unlink=True)
    bpy.data.meshes.remove(mesh, do_unlink=True)


def bake_atlas(key, pieces, size, samples, only=None):
    clock = time.time()
    scene = bpy.context.scene
    images = {}
    for what in ('colour', 'finish', 'normal', 'shade'):
        img = bpy.data.images.new(key + what, size, size, alpha=True, float_buffer=True)
        img.colorspace_settings.name = 'Non-Color'
        img.generated_color = (-1, -1, -1, 0)
        img.pixels.foreach_set(np.full(size * size * 4, -1, np.float32))
        images[what] = img
    target = bpy.data.materials.new('Target')
    target.use_nodes = True
    slot = target.node_tree.nodes.new('ShaderNodeTexImage')
    target.node_tree.nodes.active = slot
    every = [o for it in Item.ALL.values() for o in it.high + it.panes]
    names = [n for n in ATLASES[key] if only is None or n in only]
    plain = bpy.data.materials.new('Plain')
    plain.use_nodes = True
    # Things of the same reach are printed in one go. For their own looks they are set out apart from
    # each other; only the soft shade needs them back in their places, and then none may touch another.
    layer = bpy.context.view_layer
    for what in ('colour', 'finish', 'normal', 'shade'):
        slot.image = images[what]
        for m in Mat.ALL.values():
            m.show(what if what in ('colour', 'finish') else 'surface')
        layer.material_override = plain if what == 'shade' else None
        scene.cycles.samples = samples * (2 if what == 'shade' else 1)
        for group in groups(names, what == 'shade'):
            it = Item.ALL[group[0]]
            depth = DEPTH.get(group[0], .008)
            # Windows are clear in the picture of what lies behind them, and a surface of their own otherwise.
            glazed = what in ('finish', 'normal')
            shift = {n: Vector() if what == 'shade' else Vector((4.0 * (i % 5), 4.0 * (i // 5), 0)) for i, n in enumerate(group)}
            for n in group:
                for o in Item.ALL[n].panes:
                    o.data.materials[0] = Item.ALL[n].skin if glazed else Item.ALL[n].glass
            sources = [o for n in group for o in Item.ALL[n].high + (Item.ALL[n].panes if glazed else [])]
            apart = [o for n in group for k in getattr(Item.ALL[n], 'apart', ()) for o in Item.ALL[k].high]
            for o in every:
                # The rest of the room only matters to the soft shade around things that touch.
                o.hide_render = what != 'shade' or o in sources or group == ['hands'] or o in apart or any(o in i.panes for i in Item.ALL.values())
            dense = weave([(o, shift[n]) for n in group for o in Item.ALL[n].high + (Item.ALL[n].panes if glazed else [])])
            obj = join([q for q in pieces if q['item'] in group], 'Low', False, False, shift)
            obj.data.materials.append(target)
            for o in bpy.context.selected_objects:
                o.select_set(False)
            dense.select_set(True)
            obj.select_set(True)
            layer.objects.active = obj
            extra = dict(normal_space='OBJECT', normal_r='POS_X', normal_g='POS_Z', normal_b='NEG_Y') if what == 'normal' else {}
            bpy.ops.object.bake(type={'normal': 'NORMAL', 'shade': 'AO'}.get(what, 'EMIT'), use_selected_to_active=True, cage_extrusion=it.reach,
                                max_ray_distance=it.reach + depth, use_clear=False, margin=0, **extra)
            bpy.data.objects.remove(obj, do_unlink=True)
            bpy.data.meshes.remove(dense.data, do_unlink=True)
            for q in pieces:
                if q['item'] in group and q.get('own'):
                    print_own(q, images[what], sources, what == 'shade', extra)
            print('PRINTED', key, what, ' '.join(group), '%.0f s' % (time.time() - clock), flush=True)
    layer.material_override = None
    out = {}
    for what, img in images.items():
        px = np.empty(size * size * 4, np.float32)
        img.pixels.foreach_get(px)
        out[what] = px.reshape(size, size, 4)[..., :3][::-1].copy()
        bpy.data.images.remove(img)
    out['plain'] = np.full((size, size, 3), -1, np.float32)
    for q in pieces:
        if q['item'] in names:
            calm(q, out['normal'], out['plain'])
    out['layout'] = np.array([(hash_name(q['item']),) + b for q in pieces for b in q['rects']], np.int64)
    out['soft'] = np.array([q.get('soft', 0) for q in pieces for _ in q['rects']], np.float32)
    out['steady'] = np.array([STEADY.get(q['item'], 0) for q in pieces for _ in q['rects']], np.float32)
    if only:
        # Renew just these items in the print that is already there; the sheet must be laid out the same.
        old = dict(np.load(WORK / (key + '_raw.npz')))
        assert np.array_equal(old['layout'], out['layout']), 'the layout changed: print the whole atlas'
        for q in pieces:
            for x, y, w, h in q['rects'] if q['item'] in names else ():
                for what in (*images, 'plain'):
                    old[what][size - y - h:size - y, x:x + w] = out[what][size - y - h:size - y, x:x + w]
        out = old
    np.savez(WORK / (key + '_raw.npz'), **out)
    subprocess.run([shutil.which('python') or shutil.which('python3'), '-B', str(HERE / 'compose.py'), key], check=True)


def setup(samples):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    s = bpy.context.scene
    prefs = bpy.context.preferences.addons['cycles'].preferences
    prefs.compute_device_type = 'OPTIX'
    prefs.get_devices()
    for d in prefs.devices:
        d.use = d.type != 'CPU'
    s.render.engine = 'CYCLES'
    s.cycles.device = 'GPU'
    s.cycles.samples = samples
    s.cycles.use_denoising = False
    s.world = bpy.data.worlds.new('World')
    s.world.light_settings.distance = .022
    s.view_settings.view_transform = 'Standard'


def main():
    clock = time.time()
    p = argparse.ArgumentParser()
    p.add_argument('--samples', type=int, default=48)
    p.add_argument('--size', type=int, default=2048)
    p.add_argument('--layout', action='store_true', help='stop after packing and saving the meshes')
    p.add_argument('--atlas', default='props,furniture')
    p.add_argument('--only', help='print just these items, for a test')
    a = p.parse_args(sys.argv[sys.argv.index('--') + 1:] if '--' in sys.argv else [])
    setup(a.samples)
    assemble()
    made = []
    layouts = {}
    print('BUILT in %.0f s' % (time.time() - clock), flush=True)
    for key in ATLASES:
        layouts[key] = pieces = pack(ATLASES[key], a.size)
        audit(pieces)
        obj = join(pieces, key.capitalize(), True, True)
        obj.hide_render = True
        made.append(obj)
        print('SHIPPING', key, sum(len(f.vertices) - 2 for f in obj.data.polygons), 'triangles', '%.0f s' % (time.time() - clock), flush=True)
    bpy.data.libraries.write(str(WORK / 'props.blend'), set(made), compress=True)
    if a.layout:
        return
    at_home()
    for key in a.atlas.split(','):
        if not a.only or set(a.only.split(',')) & set(ATLASES[key]):
            bake_atlas(key, layouts[key], a.size, a.samples, a.only and a.only.split(','))


if __name__ == '__main__':
    main()
