"""Shared modelling tools for the attic's skins (tools/magic_cottage/skins/<name>.py).

A skin is another room on the attic's floor plan. Its builder runs in Blender on the attic master,
calls begin(), models its own shell, seat and furnishings, places lights for the bake, and calls
finish(name). bake_skin.py drives the whole chain.

Blender axes: X across the room (-4.5 port .. 4.5 starboard), Y along it (REAR -2.30 behind the
sitter .. FRONT 4.80 at the screen wall), Z up from the floor at 0. The sitter's eye is EYE.
"""
import math
import sys
from pathlib import Path

import bpy
from mathutils import Vector

sys.path.append(str(Path(__file__).resolve().parent))
from hall_mesh import beam, block, collection, lathe, line, material, mesh, oval, prism  # noqa: F401 (re-exported)

ROOT = Path(__file__).resolve().parents[2]
SKINS = ROOT / "build/magic-cottage-design/skins"
HALF, REAR, FRONT = 4.5, -2.30, 4.80
EYE = (0.0, -1.82, 1.15)
# The planter and the watering jug stay where the attic has them, standing on a top at BENCH.
BENCH = 1.13
PLANTER_AT, JUG_AT = (4.05, 3.64), (4.00, 3.07)
PLANTER = ("Moonbell | thrown planter", "Earth")
# The player draws the outdoors on three flat panes behind the front wall: centre (x, y, z) and
# (width, height). Openings in the front wall must stay inside these rectangles.
PANES = {"centre": ((0.0, 4.97, 2.325), (5.32, 4.46)), "port": ((-3.5, 5.18, 1.99), (1.26, 2.60)), "starboard": ((3.5, 5.18, 1.99), (1.26, 2.60))}

scene = bpy.context.scene


def begin(world=(0.004, 0.006, 0.012)):
    """Strip the attic master down to what every skin shares: the jug and the planter."""
    scene.frame_set(1)
    kept = [o for o in scene.objects if o.users_collection[0].name == "Jug" or o.name in PLANTER]
    for obj in kept:
        pose = obj.matrix_world.copy()
        obj.parent = None
        obj.matrix_world = pose
        obj.animation_data_clear()
    for obj in [o for o in scene.objects if o not in kept]:
        bpy.data.objects.remove(obj, do_unlink=True)
    for group in [c for c in bpy.data.collections if c.name != "Jug"]:
        bpy.data.collections.remove(group)
    scene.world.node_tree.nodes["Background"].inputs[0].default_value = (*world, 1)


def adopt_planter():
    """Move the planter into the current collection (name it "East wall | herbalist ...")."""
    for name in PLANTER:
        obj = bpy.data.objects[name]
        for group in obj.users_collection:
            group.objects.unlink(obj)
        bpy.context.collection.objects.link(obj)


def face(obj, toward):
    """Wind every face toward a point; toward(centre) gives that point for a face centre."""
    for poly in obj.data.polygons:
        if poly.normal.dot(Vector(toward(poly.center)) - poly.center) < 0:
            poly.flip()
    return obj


def face_axis(obj, height=1.7):
    """Wind every face toward the room's long axis."""
    return face(obj, lambda c: (0, c.y, height))


def sweep(name, outline, stations, mat, height=1.7):
    """Quads through the same (x, z) outline at each y station: hulls, vaults, tent cloth."""
    count = len(outline)
    verts = [(x, y, z) for y in stations for x, z in outline]
    faces = [(r * count + i, r * count + i + 1, (r + 1) * count + i + 1, (r + 1) * count + i)
             for r in range(len(stations) - 1) for i in range(count - 1)]
    return face_axis(mesh(name, verts, faces, mat), height)


def inset(points, depth):
    """Move (x, z, inward normal) outline points into the room: ribs and trims proud of a hull."""
    return [(x + n[0] * depth, z + n[1] * depth) for x, z, n in points]


def sheet(name, origin, across, up, mat, cell=0.4, toward=EYE):
    """A flat one-sided rectangle from origin spanned by two edge vectors, cut into cells so the
    baked light (stored per corner) has somewhere to change. Faces the given point."""
    across, up, origin = Vector(across), Vector(up), Vector(origin)
    nu, nv = max(1, round(across.length / cell)), max(1, round(up.length / cell))
    verts = [tuple(origin + across * (i / nu) + up * (j / nv)) for j in range(nv + 1) for i in range(nu + 1)]
    faces = [(j * (nu + 1) + i, j * (nu + 1) + i + 1, (j + 1) * (nu + 1) + i + 1, (j + 1) * (nu + 1) + i)
             for j in range(nv) for i in range(nu)]
    return face(mesh(name, verts, faces, mat), lambda c: toward)


def cut(target, cutter, how="DIFFERENCE"):
    """Boolean the cutter out of (or INTERSECT it with) a closed target, then discard it."""
    mod = target.modifiers.new("Opening", "BOOLEAN")
    mod.operation, mod.object, mod.solver = how, cutter, "EXACT"
    bpy.context.view_layer.objects.active = target
    bpy.ops.object.modifier_apply(modifier=mod.name)
    bpy.data.objects.remove(cutter, do_unlink=True)
    return target


def slab(name, y_inner, y_outer, mat, cell=0.3, outline=None, x=(-4.8, 4.8), z=(-0.3, 4.8)):
    """A closed, gridded wall plate across the room between two y values, ready for cut().
    With an (x, z) outline it is trimmed to that cross-section."""
    across, up = round((x[1] - x[0]) / cell), round((z[1] - z[0]) / cell)
    ys = (y_inner, y_outer)
    verts = [(x[0] + i * cell, y, z[0] + j * cell) for y in ys for j in range(up + 1) for i in range(across + 1)]
    layer = (across + 1) * (up + 1)
    grid = lambda i, j, k: k * layer + j * (across + 1) + i
    faces = []
    for j in range(up):
        for i in range(across):
            faces.append((grid(i, j, 0), grid(i + 1, j, 0), grid(i + 1, j + 1, 0), grid(i, j + 1, 0)))
            faces.append((grid(i, j, 1), grid(i, j + 1, 1), grid(i + 1, j + 1, 1), grid(i + 1, j, 1)))
    for i in range(across):
        faces.append((grid(i, 0, 0), grid(i, 0, 1), grid(i + 1, 0, 1), grid(i + 1, 0, 0)))
        faces.append((grid(i, up, 0), grid(i + 1, up, 0), grid(i + 1, up, 1), grid(i, up, 1)))
    for j in range(up):
        faces.append((grid(0, j, 0), grid(0, j + 1, 0), grid(0, j + 1, 1), grid(0, j, 1)))
        faces.append((grid(across, j, 0), grid(across, j, 1), grid(across, j + 1, 1), grid(across, j + 1, 0)))
    plate = mesh(name, verts, faces, mat)
    bpy.context.view_layer.objects.active = plate
    plate.select_set(True)
    bpy.ops.object.mode_set(mode="EDIT")
    bpy.ops.mesh.select_all(action="SELECT")
    bpy.ops.mesh.normals_make_consistent(inside=False)
    bpy.ops.object.mode_set(mode="OBJECT")
    plate.select_set(False)
    if outline:
        cut(plate, prism("Outline trim", outline, min(ys) - 0.5, max(ys) + 0.5, mat), "INTERSECT")
    return plate


def cylinder_cutter(at, radius, depth=1.4, segments=40):
    """A cylinder along Y for cutting a round opening through a slab()."""
    bpy.ops.mesh.primitive_cylinder_add(vertices=segments, radius=radius, depth=depth, location=at, rotation=(math.pi / 2, 0, 0))
    return bpy.context.object


def tube(name, at, radius, length, mat, segments=40):
    """An open sleeve along +Y seen from inside: the reveal between a wall and a side pane."""
    verts = [(at[0] + radius * math.cos(i * math.tau / segments), at[1] + k * length, at[2] + radius * math.sin(i * math.tau / segments))
             for k in (0, 1) for i in range(segments)]
    faces = [(i, (i + 1) % segments, segments + (i + 1) % segments, segments + i) for i in range(segments)]
    return face(mesh(name, verts, faces, mat), lambda c: (at[0], c.y, at[2]))


def sleeve(name, contour, y_from, y_to, mat):
    """The same reveal for any (x, z) opening contour."""
    count = len(contour)
    verts = [(x, y, z) for y in (y_from, y_to) for x, z in contour]
    faces = [(i, (i + 1) % count, count + (i + 1) % count, count + i) for i in range(count)]
    cx, cz = sum(p[0] for p in contour) / count, sum(p[1] for p in contour) / count
    return face(mesh(name, verts, faces, mat), lambda c: (cx, c.y, cz))


def ring(name, at, radius, thick, mat, rotation=(math.pi / 2, 0, 0)):
    bpy.ops.mesh.primitive_torus_add(major_radius=radius, minor_radius=thick, major_segments=40, minor_segments=8, location=at, rotation=rotation)
    obj = bpy.context.object
    obj.name = name
    obj.data.materials.append(mat)
    return obj


def glow(name, at, energy, colour, radius=0.15):
    """A point light for the bake. The headset has no real-time lights: this is where the room's
    light comes from, so put one wherever the room shows a lamp, flame, screen or window."""
    data = bpy.data.lights.new(name, "POINT")
    data.energy, data.color, data.shadow_soft_size = energy, colour, radius
    lamp = bpy.data.objects.new(name, data)
    lamp.location = at
    scene.collection.objects.link(lamp)
    return lamp


def window_light(name, at, size, energy, colour, rotation=(math.radians(-90), 0, 0)):
    """An area light; the default rotation shines back into the room from the front wall."""
    data = bpy.data.lights.new(name, "AREA")
    data.energy, data.color, data.shape, data.size, data.size_y = energy, colour, "RECTANGLE", size[0], size[1]
    lamp = bpy.data.objects.new(name, data)
    lamp.location, lamp.rotation_euler = at, rotation
    scene.collection.objects.link(lamp)
    return lamp


def finish(name):
    """Join everything into one object per collection and material (the bake pays per object) and
    save the hall for export_workshop.py."""
    bpy.ops.object.select_all(action="DESELECT")
    solids = [o for o in scene.objects if o.type in {"MESH", "CURVE"}]
    for obj in solids:
        obj.hide_set(False)
        obj.hide_viewport = obj.hide_select = False
        obj.select_set(True)
    bpy.context.view_layer.objects.active = solids[0]
    bpy.ops.object.make_single_user(object=True, obdata=True)
    bpy.ops.object.convert(target="MESH")
    batches = {}
    # The planter stays its own object: the export makes it a node the sitter can lift.
    for obj in [o for o in scene.objects if o.type == "MESH" and o.name not in PLANTER]:
        look = obj.data.materials[0].name if obj.data.materials else ""
        batches.setdefault((obj.users_collection[0].name, look, obj.hide_render), []).append(obj)
    for (_, look, _), members in batches.items():
        bpy.ops.object.select_all(action="DESELECT")
        for obj in members:
            obj.select_set(True)
        bpy.context.view_layer.objects.active = members[0]
        if len(members) > 1:
            bpy.ops.object.join()
        bpy.context.view_layer.objects.active.name = look or "Unpainted"
    folder = SKINS / name
    folder.mkdir(parents=True, exist_ok=True)
    bpy.ops.wm.save_as_mainfile(filepath=str(folder / "hall.blend"))
    meshes = [o for o in scene.objects if o.type == "MESH"]
    groups = sorted({o.users_collection[0].name for o in meshes})
    for wanted in ("South wall", "East wall | herbalist", "Jug"):
        if not any(g.startswith(wanted) for g in groups):
            raise SystemExit("SKIN BUILD: no collection named '%s...' (seat, planter bench and jug are required)" % wanted)
    print("SKIN BUILD", name, len(meshes), "objects", sum(len(o.data.polygons) for o in meshes), "polygons", groups)
