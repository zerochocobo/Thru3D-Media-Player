"""The chairs within arm's reach: one finely built chair, the light it stands in, and what it mirrors.

A hall's chairs are identical, so a single fine chair is baked at the default seat and drawn again
at the seats around the viewer (cinema_near_seats.gd). seat_light.json scales its light to theirs.
Used by build_full_lighting.py and build_modern_halls.py; `lab` is the module that bakes.
"""
import json
import math

import bmesh
import bpy
import numpy as np
from mathutils import Vector
from mathutils.kdtree import KDTree

RADIANCE_SCALE = 16.0
SURROUND_SIZE = 256
# The bake's lamps are broad panels nobody sees in the hall. Mirrored at full strength they make
# leather look varnished; left out, everything looks like cardboard.
LAMP_SHARE = .4
LAMP_PEAK = 2.6
# In a hall they also lose their outlines, which no ceiling there has: straight edges and torn
# patches of grey in leather came from them. What is left is a soft glow, stronger to either side,
# where the walls are washed, than overhead or towards the screen; that gives round things a light
# and a dark side.
GLOW_SPREAD = 16.0
GLOW_SHARE = .14, .52


def octahedral(size):
    """Directions (Godot axes) of a square map: straight up in the middle, down in the corners."""
    p = (np.arange(size) + .5) / size * 2 - 1
    x, z = np.meshgrid(p, p)
    y = 1 - np.abs(x) - np.abs(z)
    fx = np.where(y < 0, (1 - np.abs(z)) * np.where(x < 0, -1, 1), x)
    fz = np.where(y < 0, (1 - np.abs(x)) * np.where(z < 0, -1, 1), z)
    d = np.stack([fx, y, fz], -1)
    return d / np.linalg.norm(d, axis=-1, keepdims=True)


def soft_glow(panels, directions):
    """`panels` (row 0 straight down) blurred over the sphere and weighted by direction."""
    h, w = panels.shape[:2]
    small = panels.reshape(h // 8, 8, w // 8, 8, 3).mean((1, 3))
    h, w = small.shape[:2]
    lat, lon = ((np.arange(h) + .5) / h - .5) * math.pi, ((np.arange(w) + .5) / w - .5) * math.tau
    lat, lon = np.meshgrid(lat, lon, indexing="ij")
    source = np.stack([np.sin(lon) * np.cos(lat), np.sin(lat), -np.cos(lon) * np.cos(lat)], -1).reshape(-1, 3).astype(np.float32)
    area = np.cos(lat).ravel().astype(np.float32)
    small = small.reshape(-1, 3).astype(np.float32)
    flat = directions.reshape(-1, 3).astype(np.float32)
    out = np.empty_like(flat)
    for a in range(0, len(flat), 2048):
        weight = np.exp(GLOW_SPREAD * (flat[a:a + 2048] @ source.T - 1)) * area
        out[a:a + 2048] = weight @ small / weight.sum(1, keepdims=True)
    ease = lambda a, b, t: (lambda q: q * q * (3 - 2 * q))(np.clip((t - a) / (b - a), 0, 1))
    share = GLOW_SHARE[0] + (GLOW_SHARE[1] - GLOW_SHARE[0]) * ease(.05, .85, np.abs(flat[:, 0]))
    share *= 1 - .75 * ease(.10, .80, -flat[:, 2])
    return (out * share[:, None]).reshape(directions.shape)


def close_folds(path, alike=24, band=64):
    """The map folds the lower half of the room outwards, so each edge meets itself turned about its
    middle. Its smaller sizes know nothing of that and leave a sharp line across every blurred
    reflection of the floor under the seat. Let the two halves grow alike towards the edge."""
    image = bpy.data.images.load(str(path), check_existing=False)
    image.colorspace_settings.name = "Non-Color"
    n = image.size[0]
    px = np.empty(n * n * 4, np.float32)
    image.pixels.foreach_get(px)
    px = px.reshape(n, n, 4)
    near = np.clip((np.minimum(np.arange(n), np.arange(n)[::-1]) + .5 - alike) / (band - alike), 0, 1)
    share = .5 * (1 - near * near * (3 - 2 * near))
    px = px * (1 - share[:, None, None]) + px[:, ::-1] * share[:, None, None]
    px = px * (1 - share[None, :, None]) + px[::-1] * share[None, :, None]
    image.pixels.foreach_set(px.astype(np.float32).ravel())
    image.filepath_raw, image.file_format = str(path), "PNG"
    image.save()
    bpy.data.images.remove(image)


def bake_surroundings(place, path, samples=96, hidden=(), soften=False):
    """The room as seen from `place` (Blender axes) in every direction, for reflections."""
    scene = bpy.context.scene
    camera = bpy.data.objects.new("Surroundings", bpy.data.cameras.new("Surroundings"))
    scene.collection.objects.link(camera)
    camera.location = place; camera.rotation_euler = (math.pi / 2, 0, 0)
    camera.data.type = "PANO"; camera.data.clip_start = .02
    owner = camera.data if hasattr(camera.data, "panorama_type") else camera.data.cycles
    owner.panorama_type = "EQUIRECTANGULAR"
    keep = scene.camera, scene.cycles.samples, scene.cycles.use_denoising, scene.render.resolution_x, scene.render.resolution_y, scene.render.filepath
    settings = scene.render.image_settings
    was = settings.file_format, settings.color_depth
    scene.camera, scene.cycles.samples, scene.cycles.use_denoising = camera, samples, True
    scene.render.resolution_x, scene.render.resolution_y, scene.render.resolution_percentage = 1536, 768, 100
    for obj in hidden: obj.hide_render = True
    lamps = [obj for obj in scene.objects if obj.type == "LIGHT"]
    seen_before = [obj.visible_camera for obj in lamps]
    file = str(path) + ".exr"
    settings.file_format = "OPEN_EXR"; settings.color_depth = "16"; scene.render.filepath = file
    views = []
    for shown in (False, True):
        for obj in lamps: obj.visible_camera = shown
        bpy.ops.render.render(write_still=True)
        image = bpy.data.images.load(file, check_existing=False)
        w, h = image.size
        pixels = np.empty(w * h * 4, dtype=np.float32); image.pixels.foreach_get(pixels)
        views.append(np.clip(pixels.reshape(h, w, 4)[..., :3], 0, RADIANCE_SCALE))
        bpy.data.images.remove(image)
    panels = (views[1] - views[0]).clip(0)
    view = views[0] if soften else views[0] + (panels * LAMP_SHARE).clip(max=LAMP_PEAK)
    for obj in hidden: obj.hide_render = False
    for obj, was_seen in zip(lamps, seen_before): obj.visible_camera = was_seen
    settings.file_format, settings.color_depth = was
    scene.camera, scene.cycles.samples, scene.cycles.use_denoising, scene.render.resolution_x, scene.render.resolution_y, scene.render.filepath = keep
    bpy.data.objects.remove(camera, do_unlink=True)
    # Average several rays per texel; row 0 of `view` is straight down.
    fine = octahedral(SURROUND_SIZE * 4)
    u = (np.arctan2(fine[..., 0], -fine[..., 2]) / math.tau + .5) * w
    v = (np.arcsin(np.clip(fine[..., 1], -1, 1)) / math.pi + .5) * h
    seen = view[np.clip(v.astype(int), 0, h - 1), u.astype(int) % w]
    seen = seen.reshape(SURROUND_SIZE, 4, SURROUND_SIZE, 4, 3).mean((1, 3))
    if soften: seen = seen + soft_glow(panels, octahedral(SURROUND_SIZE)).clip(max=LAMP_PEAK)
    out = np.ones((SURROUND_SIZE, SURROUND_SIZE, 4), dtype=np.float32)
    out[..., :3] = np.sqrt(seen / RADIANCE_SCALE)[::-1]         # Blender stores the bottom row first
    result = bpy.data.images.new("SurroundingsMap", SURROUND_SIZE, SURROUND_SIZE, alpha=False, float_buffer=False)
    result.colorspace_settings.name = "Non-Color"
    result.pixels.foreach_set(out.ravel())
    result.filepath_raw = str(path); result.file_format = "PNG"; result.save()
    bpy.data.images.remove(result)
    close_folds(path)
    print("SURROUNDINGS_BAKED", path, "mean %.3f max %.2f" % (seen.mean(), seen.max()), flush=True)


class NearChair:
    def __init__(self, lab, hall, seats, manifest, style, albedo, near, far):
        self.lab, self.hall, self.seats, self.manifest, self.near, self.far = lab, hall, seats, manifest, near, far
        self.veneer = seats.STYLES[style]["cheek"] == "wood"
        material = lab.chair_material(albedo)
        self.source = lab.chair_source("FineChair", style, 2, material)
        self.end = lab.chair_source("FineEnd", style, 2, material, True)
        for obj in (self.source, self.end): obj.hide_render = True
        self.rows = {row: sorted(origins) for row, origins in hall.seat_rows(manifest).items()}
        seat = next(s for s in manifest["seats"] if s["id"] == manifest["default_seat"])
        row = seat["row"]
        slot = min(range(len(self.rows[row])), key=lambda i: abs(self.rows[row][i][0] - seat["eye_position"][0]))
        run = slot // hall.SEATS_PER_CHUNK
        self.slot = slot % hall.SEATS_PER_CHUNK
        picks = self.rows[row][run * hall.SEATS_PER_CHUNK:(run + 1) * hall.SEATS_PER_CHUNK]
        self.old = next(o for o in near if o.name.startswith("Seats_%02d%s_" % (row, chr(65 + run))))
        bm = bmesh.new()
        for origin in picks:
            count = len(bm.verts)
            bm.from_mesh(self.source.data); bm.verts.ensure_lookup_table()
            bmesh.ops.translate(bm, verts=bm.verts[count:], vec=hall.G(*origin) - Vector(self.old.location))
        mesh = bpy.data.meshes.new("FineRun"); bm.to_mesh(mesh); bm.free()
        mesh.materials.append(material)
        self.run = bpy.data.objects.new("FineRun", mesh); self.run.location = self.old.location
        bpy.context.scene.collection.objects.link(self.run)
        self.run.cycles.shadow_terminator_geometry_offset = .4; self.run.cycles.shadow_terminator_offset = .05
        self.run.hide_render = True
        self.eye = hall.G(*seat["eye_position"])

    def _stage(self):
        """The room as it is seen: every chair once, in its near form."""
        for obj in self.near: obj.hide_render = False
        for obj in self.far + [self.run]: obj.hide_render = True

    def bake(self, mode):
        self._stage()
        self.lab.bake_chairs([self.run], [self.old], mode)
        self._stage()

    def surroundings(self, path):
        self._stage()
        bake_surroundings(self.eye, path, soften=True)

    def gains(self, size):
        """Mean light on every ordinary chair (`size` vertices each) relative to the default seat's."""
        modes = ["on", "off", "zone0", "zone1", "zone2"]
        light, back = {}, []
        for obj in self.near:
            row, run = int(obj.name[6:8]), ord(obj.name[8]) - 65
            count = len(obj.data.vertices)
            fields = []
            for mode in modes:
                values = np.empty(count * 4, dtype=np.float32)
                obj.data.color_attributes["Irradiance_" + mode].data.foreach_get("color", values)
                fields.append(values.reshape(count, 4)[:, :3])
            normals = np.empty(count * 3, dtype=np.float32); obj.data.vertices.foreach_get("normal", normals)
            rearward = -normals.reshape(-1, 3)[:, 1]
            heights = np.empty(count * 3, dtype=np.float32); obj.data.vertices.foreach_get("co", heights)
            heights = heights.reshape(-1, 3)[:, 2] + obj.location.z - self.hall.G(*self.rows[row][0])[2]
            if row == max(self.rows): back.append((heights[rearward > .6], [f[rearward > .6] for f in fields]))
            for k in range(len(self.rows[row][run * self.hall.SEATS_PER_CHUNK:(run + 1) * self.hall.SEATS_PER_CHUNK])):
                part = slice(k * size, (k + 1) * size)
                # What stands behind a chair says nothing about the light on the rest of it.
                seen = rearward[part] < .3
                on, off, *zones = [f[part][seen].mean(0) for f in fields]
                light["%s%02d" % (chr(64 + row), run * self.hall.SEATS_PER_CHUNK + k + 1)] = np.concatenate([on, off, [z.mean() for z in zones]])
        base = np.maximum(light[self.manifest["default_seat"]], 1e-5)
        # A console between two chairs is shaded from both sides. The one at the end of a row has
        # its outer cheek in the open aisle, so that light comes from a chair that has one.
        row = next(s for s in self.manifest["seats"] if s["id"] == self.manifest["default_seat"])["row"]
        last = max((o for o in self.near if int(o.name[6:8]) == row), key=lambda o: o.name[8])
        points = np.empty(len(last.data.vertices) * 3, dtype=np.float32); last.data.vertices.foreach_get("co", points)
        # In the end console's own coordinates, as lounge_seat.py builds it.
        points = points.reshape(-1, 3) - np.array(self.hall.G(*self.rows[row][-1]) - Vector(last.location)) + (self.seats.CONSOLE_X, 0, 0)
        outside = np.flatnonzero((points[:, 0] > .02) & (points[:, 2] < .60))
        where = points[outside]
        self.aisle = where, {}
        for mode in modes:
            values = np.empty(len(points) * 4, dtype=np.float32)
            last.data.color_attributes["Irradiance_" + mode].data.foreach_get("color", values)
            self.aisle[1][mode] = values.reshape(-1, 4)[outside, :3]
        table = {key: [round(float(np.clip(q, 0, 8)), 3) for q in value / base] for key, value in sorted(light.items())}
        # What an open, upward surface of the baked chair receives from the house lamps.
        lit = np.empty(len(self.run.data.vertices) * 4, dtype=np.float32)
        self.run.data.color_attributes["Irradiance_on"].data.foreach_get("color", lit)
        table["open"] = round(float(np.percentile(lit.reshape(-1, 4)[:, :3] @ np.array([.30, .59, .11]), 88)), 3)
        table["veneer"] = int(self.veneer)
        # The fine chair was baked with the next step close behind it, which leaves its back all but
        # black. Nothing stands behind the last row: this is what falls on the backs there, at the
        # floor and a metre up.
        heights = np.concatenate([h for h, _ in back])
        line = np.stack([1 - heights, heights], 1)
        level = [np.linalg.lstsq(line, np.concatenate([f[m] for _, f in back]), rcond=None)[0].clip(0) for m in range(len(modes))]
        level = [level[0], level[1], np.stack([q @ np.array([.2126, .7152, .0722]) for q in level[2:]], 1)]
        # A straight line through dark chairs can reach nothing at the floor; some light always does.
        table["rear"] = [[round(float(q), 4) for q in np.concatenate([np.maximum(a[0], a[1] * .2), a[1]])] for a in level]
        return table

    def _open_cheek(self, data, light, table):
        """Lights the row-end console's outer side as it stands in the aisle."""
        where, fields = self.aisle
        coded = {mode: np.sqrt(np.clip(values / self.lab.LIGHT_SCALE, 0, 1)) for mode, values in fields.items()}
        grey = np.array([.2126, .7152, .0722], dtype=np.float32)
        zones = [np.sqrt(np.clip(fields["zone%d" % k] @ grey / self.lab.LIGHT_SCALE, 0, 1)) for k in range(3)]
        for i, vertex in enumerate(data.vertices):
            share = min(1.0, max(0.0, vertex.normal.x / .6))
            if share == 0 or vertex.co.z > .60 or vertex.co.x < .02: continue
            far = ((where - np.array(vertex.co)) ** 2).sum(1)
            near = np.argsort(far)[:5]
            weight = 1 / (far[near] + 4e-4); weight = weight / weight.sum()
            on, off = weight @ coded["on"][near], weight @ coded["off"][near]
            screen = [weight @ z[near] for z in zones]
            mix = lambda old, new: old * (1 - share) + np.array(new) * share
            light[i] = mix(light[i], (*on, off[2]))
            table["LightOffRG"][i] = mix(table["LightOffRG"][i], (off[0], 1 - off[1]))
            table["ScreenLC"][i] = mix(table["ScreenLC"][i], (screen[0], 1 - screen[1]))
            table["ScreenR"][i, 0] = table["ScreenR"][i, 0] * (1 - share) + screen[2] * share

    def export(self, folder, gains):
        """Writes cinema_seat_near.glb and seat_light.json."""
        hall, seats = self.hall, self.seats
        self.lab.pack_chair_light(self.run)
        count = len(self.source.data.vertices)
        first = self.slot * count
        mesh = self.run.data
        colour = np.empty(len(mesh.vertices) * 4, dtype=np.float32); mesh.color_attributes["DualLight"].data.foreach_get("color", colour)
        colour = colour.reshape(-1, 4)[first:first + count]
        loops = np.empty(len(mesh.loops), dtype=np.int32); mesh.loops.foreach_get("vertex_index", loops)
        layers = {}
        for name in ("LightOffRG", "ScreenLC", "ScreenR"):
            uv = np.empty(len(loops) * 2, dtype=np.float32); mesh.uv_layers[name].data.foreach_get("uv", uv)
            table = np.zeros((len(mesh.vertices), 2), dtype=np.float32); table[loops] = uv.reshape(-1, 2)
            layers[name] = table[first:first + count]
        # The row-end console is the same console as the chair's own, on the other side.
        where = np.empty(count * 3, dtype=np.float32); self.source.data.vertices.foreach_get("co", where)
        tree = KDTree(count)
        for i, p in enumerate(where.reshape(-1, 3)): tree.insert(p, i)
        tree.balance()
        shift = Vector((seats.CONSOLE_X, 0, 0))
        # Points on top of each other share their light, or a seam or the middle of a cup's floor shows spokes.
        _, same = np.unique(np.round(where.reshape(-1, 3), 5), axis=0, return_inverse=True)
        same = same.ravel()
        level = lambda table: np.stack([np.bincount(same, table[:, k]) / np.bincount(same) for k in range(table.shape[1])], 1)[same].astype(np.float32)
        colour = level(colour); layers = {name: level(table) for name, table in layers.items()}
        # A fold's shadow belongs to the maps. In the vertices it runs out along the triangles' edges
        # as straight rays, so on the covers the light is evened out over a few centimetres.
        normals = np.empty(count * 3, dtype=np.float32); self.source.data.vertices.foreach_get("normal", normals)
        points, normals = where.reshape(-1, 3), normals.reshape(-1, 3)
        everything = np.concatenate([colour] + [layers[k] for k in ("LightOffRG", "ScreenLC", "ScreenR")], 1)
        even, bent = everything.copy(), normals.copy()
        for i in np.flatnonzero(points[:, 0] > seats.CONSOLE_X + seats.CONSOLE_HALF + .008):
            around = [(j, d) for _, j, d in tree.find_range(points[i], .078)]
            index, far = np.array([j for j, _ in around]), np.array([d for _, d in around])
            weight = np.exp(-(far / .036) ** 2) * (normals[index] @ normals[i] > .72) * (points[index, 0] > seats.CONSOLE_X + seats.CONSOLE_HALF + .008)
            if weight.sum() > 0: even[i], bent[i] = weight @ everything[index] / weight.sum(), weight @ normals[index]
        # The same goes for the form's own normals; the folds' are in the detail map.
        self.normals = bent / np.maximum(np.linalg.norm(bent, axis=1, keepdims=True), 1e-9)
        colour = level(even[:, :4]); layers = {name: level(even[:, 4 + 2 * k:6 + 2 * k]) for k, name in enumerate(("LightOffRG", "ScreenLC", "ScreenR"))}
        order = {"SeatNear": np.arange(count), "SeatNearEnd": np.array([tree.find(v.co + shift)[1] for v in self.end.data.vertices])}
        material = hall.unlit_material("SeatDual", color_attribute="DualLight")
        made = []
        for obj, name in ((self.source, "SeatNear"), (self.end, "SeatNearEnd")):
            data, index = obj.data, order[name]
            obj.name = data.name = name
            light, table = colour[index].copy(), {key: values[index].copy() for key, values in layers.items()}
            if name == "SeatNearEnd": self._open_cheek(data, light, table)
            attribute = data.color_attributes.new("DualLight", "FLOAT_COLOR", "POINT")
            attribute.data.foreach_set("color", light.ravel()); data.color_attributes.active_color = attribute
            corner = np.empty(len(data.loops), dtype=np.int32); data.loops.foreach_get("vertex_index", corner)
            # The spare number beside the right screen strip says how finely the part is drawn on the
            # maps, plus ten for the arm pad drawn left for right (cinema_near_seat.gdshader).
            over = np.empty(len(data.vertices), dtype=np.float32); data.attributes["Mirrored"].data.foreach_get("value", over)
            data.attributes.remove(data.attributes["Mirrored"])
            for layer, values in table.items():
                uv = values[corner]
                if layer == "ScreenR": uv = np.stack([uv[:, 0], 1 - over[corner]], 1)
                data.uv_layers.new(name=layer).data.foreach_set("uv", uv.astype(np.float32).ravel())
            if name == "SeatNear":
                facing = np.empty(len(corner) * 3, dtype=np.float32); data.corner_normals.foreach_get("vector", facing)
                facing, even = facing.reshape(-1, 3), self.normals[corner]
                # Creased edges keep both their faces.
                facing = np.where((facing * even).sum(1, keepdims=True) > .9, even, facing)
                data.normals_split_custom_set([tuple(float(q) for q in n) for n in facing])
            data.materials.clear(); data.materials.append(material)
            data.polygons.foreach_set("material_index", [0] * len(data.polygons))
            obj.hide_render = False; made.append(obj)
        hall.select_only(*made)
        bpy.ops.export_scene.gltf(filepath=str(folder / "cinema_seat_near.glb"), export_format="GLB", use_selection=True, export_texcoords=True, export_normals=True,
            export_tangents=False, export_materials="EXPORT", export_vertex_color="NAME", export_vertex_color_name="DualLight", export_cameras=False, export_lights=False,
            export_animations=False, export_yup=True)
        (folder / "seat_light.json").write_text(json.dumps(gains, separators=(",", ":")) + "\n", encoding="utf-8")
        print("NEAR_CHAIR_EXPORTED", sum(self.lab.triangle_count(o) for o in made), "triangles", len(gains) - 3, "seats", flush=True)
        for obj in made + [self.run]: bpy.data.objects.remove(obj, do_unlink=True)


FILES = ["cinema_seat_near.glb", "seat_light.json", "cinema_surroundings.png"]
