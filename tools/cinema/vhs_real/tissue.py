"""A soft film pack of tissues with one sheet pulled up. Film and paper are cloth
simulations; the result is kept in build/vhs-real/tissue_sim.npz (delete it to redo)."""
import math

import sys
from pathlib import Path

import bmesh
import bpy
import numpy as np
sys.path.insert(0, str(Path(__file__).resolve().parent))
from kit import Item, Mat, PI, PRINTS, Shape, WORK, bumps, make, rbox, rounded_rect
from table_items import TOP

LENGTH, ROUND = .262, .361          # the film laid flat
BX, BY, BZ = .200, .108, .056       # the stack of tissues inside
SLOT = (.104, .0125)
CACHE = WORK / 'tissue_sim.npz'
VERSION = 6


def cross_section(n):
    """Points round the pack at equal steps, from the middle of its underside."""
    w, h, r = .1130, .0610, .016
    pts = np.array(rounded_rect(w, h, r, 12))
    pts = np.roll(pts, -int(np.argmin(np.hypot(pts[:, 0] - 0, pts[:, 1] + h / 2) + (pts[:, 0] < 0) * 1e-3)), 0)
    loop = np.vstack([[0, -h / 2], pts[pts[:, 1] > -9], [0, -h / 2]])
    body = loop[1:-1][np.argsort((np.arctan2(loop[1:-1, 1], loop[1:-1, 0]) + PI / 2) % (2 * PI))]
    loop = np.vstack([[0, -h / 2], body, [0, -h / 2]])
    s = np.r_[0, np.cumsum(np.linalg.norm(np.diff(loop, axis=0), axis=1))]
    t = np.linspace(0, s[-1], n + 1)
    return np.stack([np.interp(t, s, loop[:, 0]), np.interp(t, s, loop[:, 1])], 1), s[-1]


def run(obj, frames, gravity=1.0, **cloth):
    scene = bpy.context.scene
    scene.gravity = (0, 0, -9.81 * gravity)
    mod = obj.modifiers.new('Cloth', 'CLOTH')
    c = mod.settings
    for k, v in cloth.items():
        setattr(c, k, v)
    mod.collision_settings.distance_min = .0006
    mod.collision_settings.collision_quality = 3
    mod.collision_settings.friction = 4
    mod.point_cache.frame_start, mod.point_cache.frame_end = 1, frames
    scene.frame_start, scene.frame_end = 1, frames
    for f in range(1, frames + 1):
        scene.frame_set(f)
    dep = bpy.context.evaluated_depsgraph_get()
    mesh = obj.evaluated_get(dep).to_mesh()
    co = np.empty(len(mesh.vertices) * 3, np.float32)
    mesh.vertices.foreach_get('co', co)
    return co.reshape(-1, 3)


def simulate():
    """Run in an empty scene; needs no window."""
    nu, nv = 128, 176
    ring, girth = cross_section(nv)
    us = np.linspace(-1, 1, nu + 1)
    flat_w = .124
    rest, start, pin = [], [], []
    for i, u in enumerate(us):
        x = u * LENGTH / 2
        for j in range(nv):
            y, z = ring[j]
            rest.append((x, y * ROUND / girth, z * ROUND / girth))
            # Drawn in to a flat crimped fin at either end, gussets folded inwards.
            t = min(max((abs(u) - .72) / .20, 0), 1)
            t = t * t * (3 - 2 * t)
            fy = np.interp(j / nv, [0, .25, .5, .75, 1], [0, flat_w / 2, 0, -flat_w / 2, 0])
            fz = .0008 * (1 if .25 < j / nv < .75 else -1)
            tuck = -math.copysign(1, y) * .010 * math.sin(PI * min(t, 1)) * max(0, 1 - (z / .026) ** 2) if abs(y) > .035 else 0
            pull = .0085 * t                       # the end wall folds over and brings the fin closer
            xx = math.copysign(abs(x) - pull - .012 * max(0, (abs(u) - .72) / .28) ** 1.0, x) if t > 0 else x
            wob = .0007 * float(bumps(x, y, z, .011, 7))
            start.append((xx, y * (1 - t) + fy * t + tuck, (z + wob) * (1 - t) + fz * t + (1 - t) * .0315 + t * .024))
            pin.append(1.0 if abs(u) > .955 else 0.0)
    faces = [(i * nv + j, (i + 1) * nv + j, (i + 1) * nv + (j + 1) % nv, i * nv + (j + 1) % nv) for i in range(nu) for j in range(nv)]
    film = make('Film', Shape(start, faces), None, None)
    film.shape_key_add(name='Basis')
    key = film.shape_key_add(name='Rest')
    key.data.foreach_set('co', np.array(rest, np.float32).ravel())
    key.value = 0
    group = film.vertex_groups.new(name='Pin')
    for k, w in enumerate(pin):
        if w:
            group.add([k], w, 'REPLACE')
    block = make('Stack', rbox((BX, BY, BZ), .009, 4, (0, 0, .0305)), None, None)
    block.modifiers.new('Collision', 'COLLISION')
    block.collision.thickness_outer = .001
    floor = make('Floor', Shape([(-.4, -.4, 0), (.4, -.4, 0), (.4, .4, 0), (-.4, .4, 0)], [(0, 1, 2, 3)]), None, None)
    floor.modifiers.new('Collision', 'COLLISION')
    floor.collision.thickness_outer = .0004
    wrapped = run(film, 46, .6, quality=9, mass=.05, air_damping=4, tension_stiffness=40, compression_stiffness=40, shear_stiffness=25,
                  bending_stiffness=.012, tension_damping=12, compression_damping=12, shear_damping=12, bending_damping=.2,
                  vertex_group_mass='Pin', rest_shape_key=key)
    print('FILM', wrapped.min(0), wrapped.max(0), flush=True)
    bpy.data.objects.remove(film, do_unlink=True)

    # The sheet: gathered in the slot, standing a little, falling away from the viewer's right.
    W, H = .200, .108
    mu, mv = 120, 66
    rest, start, pinned = [], [], []
    for j in range(mv + 1):
        v = j / mv
        for i in range(mu + 1):
            u = i / mu
            s = (u - .5)
            rest.append((s * W, 0, v * H))
            k = max(0, 1 - v * 1.15)
            wide = (.094 * k + .158 * (1 - k))
            wave = math.sin(s * 2 * PI * 4.4 + .8) * (.0052 * k + .0080 * (1 - k)) + .0035 * math.sin(s * 2 * PI * 2.1 + 2) * (1 - k)
            lean = .010 * v * v
            start.append((s * wide + .006 * v, wave + lean + .0012 * float(bumps(s * W, 0, v * H, .016, 11)), .0545 + v * H * .96))
            pinned.append(1.0 if v < .13 else 0.0)
    faces = [(j * (mu + 1) + i, j * (mu + 1) + i + 1, (j + 1) * (mu + 1) + i + 1, (j + 1) * (mu + 1) + i) for j in range(mv) for i in range(mu)]
    sheet = make('Sheet', Shape(start, faces), None, None)
    sheet.shape_key_add(name='Basis')
    key = sheet.shape_key_add(name='Rest')
    key.data.foreach_set('co', np.array(rest, np.float32).ravel())
    key.value = 0
    group = sheet.vertex_groups.new(name='Pin')
    group.add([k for k, w in enumerate(pinned) if w], 1.0, 'REPLACE')
    lid = make('Lid', rbox((.216, .118, .064), .014, 4, (0, 0, .0305)), None, None)
    lid.modifiers.new('Collision', 'COLLISION')
    lid.collision.thickness_outer = .0005
    tissue = run(sheet, 22, .8, quality=9, mass=.012, air_damping=3, tension_stiffness=12, compression_stiffness=12, shear_stiffness=6,
                 bending_stiffness=.010, tension_damping=5, compression_damping=5, shear_damping=5, bending_damping=.12,
                 vertex_group_mass='Pin', rest_shape_key=key)
    print('SHEET', tissue.min(0), tissue.max(0), flush=True)
    bpy.data.objects.remove(sheet, do_unlink=True)
    for o in (block, floor, lid):
        bpy.data.objects.remove(o, do_unlink=True)
    np.savez(CACHE, version=VERSION, film=wrapped, sheet=tissue, film_grid=(nu, nv), sheet_grid=(mu, mv))


def load():
    if not CACHE.exists() or int(np.load(CACHE)['version']) != VERSION:
        # In its own scene, so nothing already built is disturbed.
        old = bpy.context.window.scene if bpy.context.window else bpy.context.scene
        simulate_apart(old)
    return np.load(CACHE)


def simulate_apart(old):
    import subprocess
    here = str(__file__)
    subprocess.run([bpy.app.binary_path, '-b', '--factory-startup', '--python-exit-code', '1', '-P', here, '--', 'sim'], check=True)


def film_material():
    m = Mat('Film')
    uv = m.node('TexCoord').outputs['UV']
    art = m.image(PRINTS / 'tissue_film.png', uv, extend='EXTEND').outputs[0]
    u, v, _ = m.xyz(uv)
    # Ink is thin and the paper shows through where the film lies tight.
    c = m.tint(m.mix(art, (.86, .875, .88), .06), .84)
    ends = m.step(m.abs(m.sub(u, .5)), .462, .466)
    ribs = m.math('SINE', m.mul(v, 2 * PI * ROUND / .0021))
    # Thin stiff film takes sharp little facets where it has been handled.
    warp = m.node('VectorMath', {0: m.p, 1: m.tint(m.node('TexNoise', {'Vector': m.p, 'Scale': 60, 'Detail': 2}).outputs[1], .022)}, operation='ADD').outputs[0]
    facets = m.add(m.cells(.021, vec=warp), m.mul(m.cells(.0095, vec=warp), .45))
    handled = m.step(m.noise(.05, 2, seed=5), .36, .66, .25, 1.0)
    n = m.bump(m.mul(ribs, ends), .00025)
    n = m.bump(m.mul(facets, handled), .00026, n)
    # A few long creases, crisp because the film is stiff.
    fold = m.min(m.cells(.050, 'DISTANCE_TO_EDGE', vec=m.warp((1, 1.7, 1.7), (.013, .02, .007), vec=warp)), .10)
    n = m.bump(m.mul(fold, m.step(m.noise(.06, 2, seed=15), .40, .60)), .0024, n)
    n = m.bump(m.noise(.004, 2, .5, seed=8), .00005, n)
    r = m.line(m.noise(.02, 3, seed=9), .3, .7, .17, .27)
    return m.done(c, r, normal=n, through=.10, coat=.3)


def paper_material():
    m = Mat('TissuePaper')
    uv = m.node('TexCoord').outputs['UV']
    mm = m.warp((.200, .108, 1), vec=uv)
    u, v, _ = m.xyz(mm)
    crepe = m.noise(.0011, 2, .6, vec=m.join(m.mul(u, .22), v, 0))
    dots = m.cells(.0034, vec=m.join(u, v, 0), rand=0.0)
    edge = m.min(u, m.sub(.200, u))
    emboss = m.mul(m.step(dots, .24, .12), m.step(edge, .013, .012))
    fibre = m.noise(.0004, 3, .7, vec=m.join(u, v, 0))
    # Clean and even: the only tones are those of the folds.
    c = m.mix((.925, .955, .980), (.910, .940, .964), crepe)
    n = m.bump(crepe, .00007)
    n = m.bump(emboss, .00009, n)
    n = m.bump(fibre, .00002, n)
    return m.done(c, .95, normal=n, pile=0.0, through=.42, sheen=.25)


def ironed(grid, centre, reach):
    """Lift a pit out of a net of points: a thin plate held by the net around it in height and slope."""
    a, b = np.mgrid[:grid.shape[0], :grid.shape[1]]
    inside = ((a - centre[0]) / reach[0]) ** 2 + ((b - centre[1]) / reach[1]) ** 2 < 1
    free = {tuple(k): i for i, k in enumerate(np.argwhere(inside))}
    plate = {(0, 0): 20, (1, 0): -8, (-1, 0): -8, (0, 1): -8, (0, -1): -8, (1, 1): 2, (1, -1): 2, (-1, 1): 2, (-1, -1): 2,
             (2, 0): 1, (-2, 0): 1, (0, 2): 1, (0, -2): 1}
    left, right = np.zeros((len(free),) * 2), np.zeros((len(free), 3))
    for (i, j), row in free.items():
        for (di, dj), w in plate.items():
            at = i + di, j + dj
            if at in free:
                left[row, free[at]] += w
            else:
                right[row] -= w * grid[at]
    out = grid.copy()
    out[inside] = np.linalg.solve(left, right)
    return out


def pack(place, yaw):
    it = Item('tissue', place, yaw, reach=.003)
    data = load()
    film, sheet = data['film'], data['sheet']
    nu, nv = data['film_grid']
    # The cloth buckles in lumps the size of its cells; stiff film is smoother than that.
    soft = film.reshape(nu + 1, nv, 3).astype(np.float64)
    for _ in range(9):
        soft = (np.roll(soft, 1, 1) + np.roll(soft, -1, 1) + 2 * soft) / 4
        soft[1:-1] = (soft[:-2] + soft[2:] + 2 * soft[1:-1]) / 4
    film = film.reshape(nu + 1, nv, 3) * .22 + soft * .78
    # The cloth was poked in at one corner of the stack, and the picture mirrored there looked like a stamp.
    film = ironed(film, (20, 116), (11, 12)).reshape(-1, 3)
    lift = .0004 - film[:, 2].min()
    film = film + (0, 0, lift)
    centre = nv // 2
    verts, faces, uvs = [tuple(p) for p in film], [], []
    for i in range(nu):
        for j in range(nv):
            mid = ((i + .5) / nu - .5) * LENGTH, ((j + .5) / nv - .5) * ROUND
            a, b = SLOT[0] / 2, SLOT[1] / 2
            dx = max(0, abs(mid[0]) - (a - b))
            if math.hypot(dx, mid[1]) < b * (1 + .10 * math.sin(mid[0] * 260)):
                continue
            quad = [(i, j), (i, j + 1), (i + 1, j + 1), (i + 1, j)]
            faces.append(tuple(q[0] * nv + q[1] % nv for q in quad))
            uvs.append([(q[0] / nu, 1 - q[1] / nv) for q in quad])
    s = Shape(verts, faces, uvs)
    obj = it.add('film', s, film_material(), None)
    clean(obj)
    sub = obj.modifiers.new('Smooth', 'SUBSURF')
    sub.levels = sub.render_levels = 1
    dark = Mat('PackInside')
    dark.done((.88, .895, .90), .95)
    slot_z = film[(nu // 2) * nv + centre, 2]
    it.add('stack', rbox((BX - .03, BY - .03, .010), .004, 2, (0, 0, slot_z - .0085)), dark.m)
    mu, mv = data['sheet_grid']
    # Where it is gathered the cloth crushes into knots that no shipping mesh can carry and that look like
    # dirt from the armchair. Soft paper stands in open pleats there.
    folds = sheet.reshape(mv + 1, mu + 1, 3).astype(np.float64)
    row = np.arange(mv + 1) / mv
    ease = np.clip((.66 - row) / .22, 0, 1)[:, None, None]
    for _ in range(45):
        near = folds.copy()
        near[1:-1] = (folds[:-2] + folds[2:] + 2 * folds[1:-1]) / 4
        near[:, 1:-1] = (near[:, :-2] + near[:, 2:] + 10 * near[:, 1:-1]) / 12
        folds += (near - folds) * ease * np.clip(row / .06, .25, 1)[:, None, None]
    sheet = folds.reshape(-1, 3)
    verts = [tuple(p) for p in sheet + (0, 0, lift)]
    faces, uvs = [], []
    for j in range(mv):
        for i in range(mu):
            q = [(i, j), (i + 1, j), (i + 1, j + 1), (i, j + 1)]
            faces.append(tuple(b * (mu + 1) + a for a, b in q))
            uvs.append([(a / mu, b / mv) for a, b in q])
    obj = it.add('sheet', Shape(verts, faces, uvs), paper_material(), None)
    sub = obj.modifiers.new('Smooth', 'SUBSURF')
    sub.levels = sub.render_levels = 1
    # Shipping: the same grids, every few rows; both faces of the sheet.
    def thin(points, columns, rows, wrap, size, back=False):
        n = len(columns)
        idx = lambda a, b: b * n + a
        vs = [points(c, r) for r in rows for c in columns]
        fs, us = [], []
        for b in range(len(rows) - 1):
            for a in range(n - 1):
                q = [(a, b), (a + 1, b), (a + 1, b + 1), (a, b + 1)]
                q = q[::-1] if back else q
                fs.append(tuple(idx(*k) for k in q))
                us.append([(columns[k[0]] * size[0], rows[k[1]] * size[1]) for k in q])
        return Shape(vs, fs, us)
    ends = [0, 2, 4, 7, 10, 13, 16, 20, 24, 28, 33, 38, 43, 48, 53, 58]
    cols = ends + [64] + [128 - c for c in ends[::-1]]
    ring = [k for k in range(18, nv - 17, 5)] + [nv - 18]        # not the side it lies on
    it.light(thin(lambda c, r: tuple(film[c * nv + r % nv]), cols, ring, True, (LENGTH / nu, ROUND / nv), True), 1.0, 70, soft=.32, relief=.3, even=3, own=('film', lambda uv: np.c_[uv[:, 0] * LENGTH, (1 - uv[:, 1]) * ROUND]))
    sc, sr = list(range(0, mu + 1, 2)), [0, 4, 7, 10, 13, 16, 19, 22, 25, 29, 33, 37, 41, 45, 49, 53, 57, 60, 63, 66]
    own = ('sheet', lambda uv: uv * (.200, .108))
    place_ = lambda c, r: verts[r * (mu + 1) + c]
    it.light(thin(place_, sc, sr, False, (.200 / mu, .108 / mv)), 1.0, 180, thin=.5, soft=.18, relief=.12, even=2, own=own)
    it.light(thin(place_, sc, sr, False, (.200 / mu, .108 / mv), True), .8, 180, thin=.5, soft=.18, relief=.12, even=2, own=own, back=True)
    it.aim = tuple(np.array(place) + (0, .055, 0))
    return it


def clean(obj):
    bm = bmesh.new()
    bm.from_mesh(obj.data)
    bmesh.ops.delete(bm, geom=[v for v in bm.verts if not v.link_faces], context='VERTS')
    bm.to_mesh(obj.data)
    bm.free()


ITEMS = dict(tissue=lambda: pack((-.330, TOP, 1.085), math.radians(9)))

if __name__ == '__main__':
    bpy.ops.wm.read_factory_settings(use_empty=True)
    simulate()
