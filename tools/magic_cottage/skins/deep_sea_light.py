"""Visibility of the surface light, in Blender coordinates. No XR shadow maps."""
from math import cos, sin, sqrt

import bpy
import numpy as np
from mathutils import Vector
from mathutils.bvhtree import BVHTree

DESKS = ("PortDesk", "StarboardDesk")
# The tables share the brass draw. UV2.y picks the finish within a table.
FINISH = {"Chart walnut": 1, "Chart bronze": 3, "Chart gilt": 3, "Chart opal": 4,
          "Chart navy": 5, "Chart oxblood": 5}


def bake_clear_deck(scene):
    """Only the upper plank faces need a second, desk-free diffuse bake."""
    floor = scene.objects["Parquet"]
    hidden = [o for o in scene.objects if not o.hide_render and
              (o.users_collection[0].name in DESKS or o.name in ("Chart lamp", "Binnacle light"))]
    bpy.ops.object.select_all(action="DESELECT")
    floor.select_set(True)
    bpy.context.view_layer.objects.active = floor
    colors = floor.data.color_attributes
    colors.active_color = colors.new("Clear deck", "FLOAT_COLOR", "CORNER")
    for o in hidden:
        o.hide_render = True
    try:
        bpy.ops.object.bake(type="DIFFUSE", pass_filter={"DIRECT", "INDIRECT"}, target="VERTEX_COLORS")
    finally:
        for o in hidden:
            o.hide_render = False
    bpy.context.view_layer.update()


def _tree(objects):
    points, faces = [], []
    for obj in objects:
        base = len(points)
        points.extend(obj.matrix_world @ v.co for v in obj.data.vertices)
        faces.extend(tuple(base + i for i in face.vertices) for face in obj.data.polygons)
    return BVHTree.FromPolygons(points, faces)


class SaloonLight:
    def __init__(self, objects):
        fixed, desks = [], []
        for obj in objects:
            group = obj.users_collection[0].name
            if group.startswith(("South wall", "Jug", "Planter")) or obj.name.startswith(("Moonbell", "Earth")):
                continue
            (desks if group in DESKS else fixed).append(obj)
        self.hall = _tree(fixed)
        self.tables = _tree(desks)
        # A cosine-weighted cone of rays to the rippled ceiling.
        self.rays = []
        for i in range(32):
            r = .87 * sqrt((i + .5) / 32)
            self.rays.append(Vector((r*cos(2.39996*i), r*sin(2.39996*i), sqrt(1-r*r))))

    def visibility(self, tree, p):
        total = 0.
        for ray in self.rays:
            distance = tree.ray_cast(p, ray, 2.15)[3]
            if distance is not None:
                total += min(1., (2.15-distance)*.92)
        return 1. - total / len(self.rays)

    def bake(self, positions, group, name, floor):
        unique, remap = np.unique(positions.round(4), axis=0, return_inverse=True)
        desk = group in DESKS
        secondary = FINISH.get(name, 2) if desk else (5 if name == "Cognac leather" else 0)
        channels = []
        for x, y, z in unique:
            p = Vector((x, y, z+.006))
            primary = self.visibility(self.tables if desk else self.hall, p)
            # Keep movable desk shadows independent of the sill and fixed furniture.
            if floor:
                secondary = 0.
                if abs(abs(x)-1.8) < 1.95 and abs(y+.25) < 1.95:
                    secondary = 1. - self.visibility(self.tables, p)
            channels.append((primary, secondary))
        return np.asarray(channels, np.float32)[remap.ravel()]
