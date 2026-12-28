"""Extend the reviewed study to the production hall with two baked light states.

Shared chair albedo, per-vertex chair irradiance, tiled architectural scans and
two architectural irradiance maps. One GLB contains both LODs and both states.
"""
import argparse
import hashlib
import json
import math
import shutil
import struct
import subprocess
import sys
import time
from pathlib import Path

import bmesh
import bpy
import numpy as np
from mathutils.bvhtree import BVHTree

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
sys.path.insert(0, str(HERE))
import build_hall as hall
import build_sample as study
import lounge_seat as seats
import near_chair

LIGHT_SCALE = 8.0
# The film lights the hall far more softly than its lamps. Its map has its own range, so the
# darkest walls still span dozens of codes instead of two or three visible steps.
SCREEN_LIGHT_SCALE = 8.0  # replaced by the manifest's screen_light_scale
# Left/centre/right screen strips; packed as R/G/B of the screen light map and
# as TEXCOORD_2.x, TEXCOORD_2.y, TEXCOORD_3.x on chairs (Godot CUSTOM0.xyz).
SCREEN_ZONES = 3
# Watts per zone for a white strip; runtime divides film linear colour by the
# reference grey the old fixed 14500 W bounce stood for.
SCREEN_ZONE_WATTS = 14500 / 3
OUT = ROOT / 'build/output/cinema-full-lighting'
SOURCE = HERE / 'full_hall'

# Linear reflectance multipliers for the production scans only. Neutral
# charcoal panels and carpet take their colour from the house lights or
# picture. Keep the existing darker panel/step ratios and warm wood trim.
FINISH_TINTS = {
    'Fabric': (.54, .64, .80),
    'FabricDeep': (.54, .64, .80),
    'Cloud': (.36, .33, .30),
    'Carpet': (.47, .60, .79),
    'Tread': (.59, .72, .88),
    'Riser': (.59, .72, .88),
}


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def shaded_scan(scan, roughness, shade, name):
    material = study.scan(scan, roughness)
    material.name = name
    nodes, links = material.node_tree.nodes, material.node_tree.links
    bsdf = nodes.get('Principled BSDF')
    source = bsdf.inputs['Base Color'].links[0].from_socket
    darker = nodes.new('ShaderNodeMix'); darker.data_type = 'RGBA'; darker.blend_type = 'MULTIPLY'
    darker.inputs[0].default_value = 1.0
    darker.inputs[7].default_value = (shade, shade, shade, 1.0)
    links.new(source, darker.inputs[6]); links.new(darker.outputs[2], bsdf.inputs['Base Color'])
    return material


# Shadow between the parts of a chair, baked into its colour: chairs are lit per
# vertex, which cannot resolve the joints under a headrest or beside a console.
CREVICE_DISTANCE = .11
CREVICE_STRENGTH = .82


def setup_materials(carpet=''):
    """`carpet` names the folder of this hall's own carpet (weave_carpet.py)."""
    scan_names = {'Carpet': 'carpet', 'Tread': 'carpet', 'Riser': 'carpet',
                  'Fabric': 'wall', 'FabricDeep': 'wall', 'Wood': 'wood', 'Door': 'wood'}
    scan_materials = {name: study.scan(name, .95 if name != 'wood' else .52) for name in set(scan_names.values())}
    own = study.TEXTURES / carpet / 'carpet_color.jpg'
    for node in scan_materials['carpet'].node_tree.nodes:
        if node.type == 'TEX_IMAGE': node.image = bpy.data.images.load(str(own), check_existing=True)
    materials = {key: scan_materials[scan_names[key]] if key in scan_names else hall._principled(key, **spec)
                 for key, spec in hall.SURFACES.items()}
    # Keep material keys stable for the runtime and existing authoring utilities.
    materials = {key: material.copy() for key, material in materials.items()}
    for key, material in materials.items(): material.name = key
    # Existing near-black/matte finishes retain the production CC0 texture set.
    data = json.loads((study.TEXTURES / 'sources.json').read_text())
    for key, name in scan_names.items():
        texture_key = 'study_' + name
        hall.TEXTURES[texture_key] = {'file': str(own if name == 'carpet' else study.TEXTURES / (name + '_color.jpg')), 'tile_metres': data[name]['tile_metres']}
        # Darker risers separate each step from the tread above it.
        hall.HALL_FINISH[key] = (texture_key, {'FabricDeep': .68, 'Riser': .5, 'Door': .40}.get(key, 1.0))
    return materials


def chair_maps(style):
    """Tailor the chair outside Blender (it needs SciPy) and load the results."""
    folder = ROOT / 'build' / 'cinema-seat' / style
    python = shutil.which('python') or shutil.which('python3')
    subprocess.run([python, str(HERE / 'lounge_seat.py'), style, str(folder)], check=True)
    return folder


def chair_material(path):
    material = bpy.data.materials.new('LoungeChair')
    material.use_nodes = True
    nodes, links = material.node_tree.nodes, material.node_tree.links
    texture = nodes.new('ShaderNodeTexImage')
    texture.image = bpy.data.images.load(str(path), check_existing=False)
    bsdf = nodes['Principled BSDF']
    bsdf.inputs['Roughness'].default_value = .9
    links.new(texture.outputs['Color'], bsdf.inputs['Base Color'])
    return material


def chair_source(name, style, lod, material, end=False):
    obj = seats.build(name, style, lod, end)
    obj.data.materials.append(material)
    return obj


def bake_albedo(style, folder):
    """Tailored colour times the shadow the chair's parts cast on each other."""
    size = seats.SIZE
    material = chair_material(folder / 'seat_color.png')
    target = bpy.data.images.new('SharedChairAlbedo', size, size, alpha=False, float_buffer=True)
    node = material.node_tree.nodes.new('ShaderNodeTexImage')
    node.image = target; material.node_tree.nodes.active = node
    chair = chair_source('SeatSource', style, 0, material)
    # The neighbour's console closes the right-hand gap; it only casts shadow.
    end = chair_source('EndSource', style, 0, material, True)
    end.location.x = seats.PITCH / 2
    scene = bpy.context.scene
    # Anything already modelled near the origin would print its shadow on the chair.
    others = [obj for obj in scene.objects if obj not in (chair, end) and not obj.hide_render]
    for obj in others: obj.hide_render = True
    scene.world.light_settings.distance = CREVICE_DISTANCE
    hall.select_only(chair)
    bpy.ops.object.bake(type='AO', margin=8, use_clear=True)
    occlusion = np.empty(size * size * 4, dtype=np.float32); target.pixels.foreach_get(occlusion)
    # The consoles share one drawing, so what the reclined back shades on the side next to it
    # would also lie across the open side at the end of a row. Theirs is measured standing alone.
    chair.hide_render = True
    hall.select_only(end)
    bpy.ops.object.bake(type='AO', margin=8, use_clear=True)
    alone = np.empty_like(occlusion); target.pixels.foreach_get(alone)
    # Only inside their own drawings: Blender's margin runs on into whatever lies next to them.
    rects, _ = seats.layout(seats.charts(style))
    own = np.zeros((size, size, 4), bool)
    for key in ('body', 'pad', 'deck', 'cup', 'foot'):
        if key in rects:
            x, y, w, h, _ = rects[key]
            own[max(0, y - 4):y + h + 4, max(0, x - 4):x + w + 4] = True
    own &= alone.reshape(size, size, 4)[..., :1] > 0
    occlusion = np.where(own.ravel(), alone, occlusion)
    colour = bpy.data.images.load(str(folder / 'seat_color.png'), check_existing=False)
    pixels = np.empty_like(occlusion); colour.pixels.foreach_get(pixels)
    pixels = pixels.reshape(-1, 4); occlusion = occlusion.reshape(-1, 4)
    rgb = pixels[:, :3]
    linear = np.where(rgb <= .04045, rgb / 12.92, ((rgb + .055) / 1.055) ** 2.4)
    covered = occlusion[:, 3:] > 0 if occlusion[:, 3].min() < 1 else np.ones((len(rgb), 1), bool)
    shade = np.where(covered, 1 - CREVICE_STRENGTH * (1 - occlusion[:, :1]), 1)
    # Unused texels never touched by the bake read as black; leave them alone.
    shade = np.where(occlusion[:, :1] <= 0, .3, shade)
    pixels[:, :3] = linear * shade; pixels[:, 3] = 1
    target.pixels.foreach_set(pixels.ravel())
    path = OUT / 'seat_albedo.png'
    target.save_render(str(path), scene=scene)
    # Full colour resolution: Blender's JPEG halves the chroma, which breaks red cloth into squares.
    # Exported untouched, because the file is already a JPEG.
    script = 'import sys; from PIL import Image; Image.open(sys.argv[1]).convert("RGB").save(sys.argv[2], quality=93, subsampling=0, optimize=True)'
    subprocess.run([shutil.which('python') or shutil.which('python3'), '-c', script, str(path), str(path.with_suffix('.jpg'))], check=True)
    path = path.with_suffix('.jpg')
    for obj in (chair, end): bpy.data.objects.remove(obj, do_unlink=True)
    for obj in others: obj.hide_render = False
    return path


def seat_sets(manifest, style, albedo):
    """Every chair in both levels of detail, joined into runs."""
    hall.SEAT_PITCH = manifest['design']['seat_pitch']
    material = chair_material(albedo)
    sets = []
    for lod, suffix in [(0, 'near'), (1, 'far')]:
        source = chair_source('SeatSource', style, lod, material)
        end = chair_source('EndSource', style, lod, material, True)
        sets.append(hall.build_seat_chunks(manifest, source, end, suffix))
        for obj in (source, end): bpy.data.objects.remove(obj, do_unlink=True)
    return sets


def look(folder, h, near, far, views, samples=48):
    """Path-traced stills of the finished geometry, before spending a full bake."""
    scene = bpy.context.scene
    folder = Path(folder); folder.mkdir(parents=True, exist_ok=True)
    camera = bpy.data.objects.new('Look', bpy.data.cameras.new('Look'))
    scene.collection.objects.link(camera); scene.camera = camera
    camera.data.clip_start = .05
    scene.render.resolution_x, scene.render.resolution_y = 1000, 750
    scene.cycles.samples = samples; scene.cycles.use_denoising = True
    for obj in far: obj.hide_render = True
    for name, eye, target, fov in views:
        a, b = hall.G(*eye), hall.G(*target)
        camera.location = a; camera.rotation_euler = (b - a).to_track_quat('-Z', 'Y').to_euler()
        camera.data.angle = math.radians(fov)
        scene.render.filepath = str((folder / (name + '.png')).resolve())
        bpy.ops.render.render(write_still=True)


def lighting(h, mode):
    enabled = mode == 'on'
    for obj in bpy.context.scene.objects:
        if obj.type == 'LIGHT' and obj.get('house_watts') is not None:
            obj.data.energy = obj['house_watts'] if enabled else 0
    for key in ['Sconce', 'Star', 'StageGlow']:
        material = bpy.data.materials[key]
        node = next(n for n in material.node_tree.nodes if n.type == 'EMISSION')
        node.inputs['Strength'].default_value = hall.GLOWS[key][1] if enabled else 0


def add_lights(h):
    # The screen is no longer a fixed light: three white zone emitters are baked
    # alone and scaled at runtime by the film's left/centre/right colour.
    width = h.screen_w / SCREEN_ZONES
    for zone in range(SCREEN_ZONES):
        x = -h.screen_w / 2 + (zone + .5) * width
        obj = study.area('ScreenZone%d' % zone, (x, h.screen_y, h.screen_z + .1), (x, h.screen_y, h.screen_z + 20),
                         0, width, (1, 1, 1), h.screen_h)
        obj['screen_zone'] = zone
    # A broad, shielded bounce on the felt shows the suspended shapes when
    # entering. Like the aisle wash it is absent from off and film-zone bakes.
    for x, z, half_width, drop in h.ceiling_panels():
        y = h.ceiling(z) - drop
        watts = 300 * half_width
        light = study.area('HouseFelt', (x, y - 3.4, z), (x, y, z),
                           watts, 2.1 * half_width, (1., .81, .63), 5.0)
        light.data.spread = math.radians(110)
        light['house_watts'] = watts
    # Light spilling over the rafts onto the roof lifts it out of pure black.
    for x, z, half_width, drop in h.ceiling_panels():
        y = h.ceiling(z) - drop + .42
        light = study.area('HouseHalo', (x, y, z), (x, y + 5, z), 26 * half_width, 1.75 * half_width, (1., .80, .60), 4.1)
        light['house_watts'] = 26 * half_width
    # Repeated ceiling bays use the reviewed study's warm, broad house lighting.
    for row in [2, 5, 8, 11, 14]:
        floor = h.level(row - 1)
        z = h.first_edge + (row - .5) * h.pitch
        for x in [-10.4, 0, 10.4]:
            obj = study.area('HouseCeiling', (x, min(h.ceiling(z) - 1.3, floor + 5.6), z),
                             (x, floor, z), 600, 4, (1, .84, .68), 4)
            obj['house_watts'] = 600
        for side in [-1, 1]:
            obj = study.area('HouseAisle', (side*12.5, floor+4.6, z), (side*12.5, floor, z), 300, 1.6, (1, .82, .62), 1.6)
            obj['house_watts'] = 300
    # A wash falling down either wall from above, so the panels read in one soft fade.
    # A lamp aimed at a side wall has its first side along the hall, the second across it.
    # End to end along the visible housing, or each length would print its own arch on the wall.
    off_wall, drop, a, b = h.washer
    lengths = 6
    for i in range(lengths):
        z = a + (b - a) * (i + .5) / lengths
        for side in [-1, 1]:
            top = h.ceiling(z) - drop - .05
            obj = study.area('HouseWall', (side*off_wall, top, z), (side*(h.W-.1), top-8.5, z), 560, (b - a) / lengths, (1, .78, .57), .5)
            obj['house_watts'] = 560
    # The tall dark front of the seating block and the floor before it.
    for x in [-7.5, -2.5, 2.5, 7.5]:
        obj = study.area('HouseFront', (x, 7.2, -2.2), (x, 1.0, h.first_edge), 640, 4.0, (1, .82, .62), 1.6)
        obj['house_watts'] = 640
    # A little of the house light reaches the drapery over the screen and the roof before it.
    # Without any, the empty screen hangs in a black hole.
    for x in [-9.5, 0, 9.5]:
        z = h.screen_z + 7.0
        obj = study.area('HouseHeader', (x, h.ceiling(z) - 5.5, z), (x, h.ceiling(h.screen_z) - 1.5, h.screen_z + .6), 300, 4.5, (1, .82, .62), 2.0)
        obj['house_watts'] = 300
    # The foyer in front of the block, by the exits.
    for side in [-1, 1]:
        obj = study.area('HouseFoyer', (side*13.2, 6.2, -.6), (side*13.6, 0, .4), 900, 2.6, (1, .82, .62), 2.6)
        obj['house_watts'] = 900
    # Every wall lamp throws one pool up and one down from its own column. The
    # long wash above the balustrade comes from the lit trough itself.
    for z, y in h.sconces():
        for side in [-1, 1]:
            for up in [-1, 1]:
                x = side * (h.W - .15)
                obj = study.area('HouseSconce', (x - side * .12, y + up * .40, z), (x + side * .12, y + up * 2.0, z), 15, .14, (1, .66, .36), .14)
                obj.data.spread = math.radians(165)
                obj['house_watts'] = 15


def unwrap_hall(obj):
    hall.add_tile_uvs(obj)
    obj.data.uv_layers.active = obj.data.uv_layers.new(name='Bake')
    hall.select_only(obj)
    bpy.ops.object.mode_set(mode='EDIT'); bpy.ops.mesh.select_all(action='SELECT')
    # Below 45 degrees: panel chamfers get their own islands. Sharing one with the
    # face put a light-to-dark step along the rake, which texels render as stairs.
    bpy.ops.uv.smart_project(angle_limit=math.radians(40), island_margin=.001, area_weight=0)
    bpy.ops.uv.pack_islands(udim_source='CLOSEST_UDIM', rotate=True, margin_method='FRACTION', margin=.0015, shape_method='AABB')
    bpy.ops.object.mode_set(mode='OBJECT')


def bake_hall(obj, size, mode):
    obj.data.uv_layers.active = obj.data.uv_layers['Bake']
    image = bpy.data.images.new('Hall_' + mode, size, size, alpha=False, float_buffer=True)
    image.colorspace_settings.name = 'Non-Color'
    for material in obj.data.materials:
        node = material.node_tree.nodes.new('ShaderNodeTexImage'); node.image = image
        material.node_tree.nodes.active = node
    hall.select_only(obj)
    bpy.ops.object.bake(type='DIFFUSE', pass_filter={'DIRECT', 'INDIRECT'}, margin=12, use_clear=True)
    hall.LIGHT_SCALE = LIGHT_SCALE
    name = 'cinema_light.jpg' if mode == 'on' else 'cinema_light_off.jpg'
    hall.encode_light(image, str(OUT / name))
    print('FULL_HALL_BAKED', mode, flush=True)


def merged(chunks):
    """All runs as one object, vertices in order. Cycles rebuilds the whole scene for
    every object it bakes, which took far longer than the light itself."""
    name = 'Merged_' + chunks[0].name
    if name in bpy.data.objects: return bpy.data.objects[name]
    points, corners, sizes, uvs, base = [], [], [], [], 0
    for obj in chunks:
        mesh = obj.data
        co = np.empty(len(mesh.vertices) * 3, dtype=np.float32); mesh.vertices.foreach_get('co', co)
        loops = np.empty(len(mesh.loops), dtype=np.int32); mesh.loops.foreach_get('vertex_index', loops)
        count = np.empty(len(mesh.polygons), dtype=np.int32); mesh.polygons.foreach_get('loop_total', count)
        uv = np.empty(len(mesh.loops) * 2, dtype=np.float32); mesh.uv_layers[seats.UV_NAME].data.foreach_get('uv', uv)
        points.append(co.reshape(-1, 3) + np.array(obj.location, dtype=np.float32)); corners.append(loops + base)
        sizes.append(count); uvs.append(uv); base += len(mesh.vertices)
    corners, sizes = np.concatenate(corners), np.concatenate(sizes)
    mesh = bpy.data.meshes.new(name)
    mesh.vertices.add(base); mesh.vertices.foreach_set('co', np.concatenate(points).ravel())
    mesh.loops.add(len(corners)); mesh.loops.foreach_set('vertex_index', corners)
    mesh.polygons.add(len(sizes)); mesh.polygons.foreach_set('loop_start', np.cumsum(sizes) - sizes)
    mesh.uv_layers.new(name=seats.UV_NAME).data.foreach_set('uv', np.concatenate(uvs))
    mesh.polygons.foreach_set('use_smooth', [True] * len(sizes))
    mesh.update(calc_edges=True); mesh.set_sharp_from_angle(angle=seats.SHARP_ANGLE)
    mesh.materials.append(chunks[0].data.materials[0])
    obj = bpy.data.objects.new(name, mesh); bpy.context.scene.collection.objects.link(obj)
    obj.cycles.shadow_terminator_geometry_offset = .6; obj.cycles.shadow_terminator_offset = .1
    return obj


def bake_chairs(chunks, hidden, mode):
    for obj in hidden + chunks: obj.hide_render = True
    for obj in bpy.data.objects:
        if obj.name.startswith('Merged_'): obj.hide_render = True
    targets = [merged(chunks)] if len(chunks) > 3 else chunks
    for obj in targets:
        obj.hide_render = False
        attr = obj.data.color_attributes.new('Irradiance_' + mode, 'FLOAT_COLOR', 'POINT')
        obj.data.color_attributes.active_color = attr
    hall.select_only(*targets)
    bpy.ops.object.bake(type='DIFFUSE', pass_filter={'DIRECT', 'INDIRECT'}, target='VERTEX_COLORS')
    if targets is not chunks:
        source = targets[0].data.color_attributes['Irradiance_' + mode].data
        values = np.empty(len(source) * 4, dtype=np.float32); source.foreach_get('color', values)
        first = 0
        for obj in chunks:
            attr = obj.data.color_attributes.new('Irradiance_' + mode, 'FLOAT_COLOR', 'POINT')
            size = len(attr.data) * 4
            attr.data.foreach_set('color', values[first:first + size]); first += size
        targets[0].hide_render = True
    for obj in chunks: obj.hide_render = False
    print('FULL_CHAIRS_BAKED', mode, chunks[0].name, flush=True)


def drop_merged():
    for obj in [o for o in bpy.data.objects if o.name.startswith('Merged_')]:
        mesh = obj.data
        bpy.data.objects.remove(obj, do_unlink=True); bpy.data.meshes.remove(mesh)


def bake_screen_zones(architecture, near, far, size, fine=None):
    """Each zone alone, everything else dark: house lights, sconces, safety and step glows."""
    lighting(None, 'off')
    glows = {}
    for key in hall.GLOWS:
        node = next(n for n in bpy.data.materials[key].node_tree.nodes if n.type == 'EMISSION')
        glows[key] = node.inputs['Strength'].default_value; node.inputs['Strength'].default_value = 0
    zones = [obj for obj in bpy.context.scene.objects if obj.type == 'LIGHT' and obj.get('screen_zone') is not None]
    channels = []
    for zone in range(SCREEN_ZONES):
        for obj in zones: obj.data.energy = SCREEN_ZONE_WATTS if obj['screen_zone'] == zone else 0
        for obj in near: obj.hide_render = False
        for obj in far: obj.hide_render = True
        image = bake_irradiance(architecture, size, 'Zone%d' % zone)
        pixels = np.empty(size * size * 4, dtype=np.float32); image.pixels.foreach_get(pixels)
        channels.append(pixels.reshape(size, size, 4)[..., :3] @ np.array([.2126, .7152, .0722], dtype=np.float32))
        bake_chairs(near, far, 'zone%d' % zone); bake_chairs(far, near, 'zone%d' % zone)
        if fine: fine.bake('zone%d' % zone)
    for obj in zones: obj.data.energy = 0
    for key, value in glows.items():
        next(n for n in bpy.data.materials[key].node_tree.nodes if n.type == 'EMISSION').inputs['Strength'].default_value = value
    packed = bpy.data.images.new('ScreenZones', size, size, alpha=False, float_buffer=True)
    rgba = np.ones((size, size, 4), dtype=np.float32); rgba[..., :3] = np.stack(channels, axis=-1)
    packed.pixels.foreach_set(rgba.ravel())
    hall.LIGHT_SCALE = SCREEN_LIGHT_SCALE
    hall.encode_light(packed, str(OUT / 'cinema_screen_light.jpg'))
    hall.LIGHT_SCALE = LIGHT_SCALE
    print('FULL_SCREEN_ZONES_BAKED', flush=True)


def bake_irradiance(obj, size, name):
    obj.data.uv_layers.active = obj.data.uv_layers['Bake']
    image = bpy.data.images.new('Hall_' + name, size, size, alpha=False, float_buffer=True)
    image.colorspace_settings.name = 'Non-Color'
    for material in obj.data.materials:
        node = material.node_tree.nodes.new('ShaderNodeTexImage'); node.image = image
        material.node_tree.nodes.active = node
    hall.select_only(obj)
    bpy.ops.object.bake(type='DIFFUSE', pass_filter={'DIRECT', 'INDIRECT'}, margin=12, use_clear=True)
    return image


def pack_chair_light(obj):
    mesh = obj.data
    count = len(mesh.vertices)
    values = {}
    for mode in ['on', 'off']:
        pixels = np.empty(count * 4, dtype=np.float32)
        mesh.color_attributes['Irradiance_' + mode].data.foreach_get('color', pixels)
        values[mode] = np.sqrt(np.clip(pixels.reshape(count, 4)[:, :3] / LIGHT_SCALE, 0, 1))
    zones = []
    for zone in range(SCREEN_ZONES):
        pixels = np.empty(count * 4, dtype=np.float32)
        mesh.color_attributes['Irradiance_zone%d' % zone].data.foreach_get('color', pixels)
        rgb = pixels.reshape(count, 4)[:, :3]
        zones.append(np.sqrt(np.clip((rgb @ np.array([.2126, .7152, .0722], dtype=np.float32)) / LIGHT_SCALE, 0, 1)))
    for attr in list(mesh.color_attributes): mesh.color_attributes.remove(attr)
    packed = mesh.color_attributes.new('DualLight', 'FLOAT_COLOR', 'POINT')
    rgba = np.ones((count, 4), dtype=np.float32)
    rgba[:, :3] = values['on']; rgba[:, 3] = values['off'][:, 2]
    packed.data.foreach_set('color', rgba.ravel()); mesh.color_attributes.active_color = packed
    layer = mesh.uv_layers.new(name='LightOffRG')
    indices = np.empty(len(mesh.loops), dtype=np.int32); mesh.loops.foreach_get('vertex_index', indices)
    uv = values['off'][indices, :2].copy()
    # glTF flips Blender UV V; encode so exported TEXCOORD_1 contains R,G directly.
    uv[:, 1] = 1 - uv[:, 1]; layer.data.foreach_set('uv', uv.ravel())
    # Screen zones: TEXCOORD_2 = (left, centre), TEXCOORD_3 = (right, 0); Godot reads
    # both as CUSTOM0.xyzw. V is flipped by the exporter like TEXCOORD_1 above.
    # The spare number says which chair of its run a vertex belongs to (cinema_lounge_seat.gdshader).
    slot = np.zeros(count, dtype=np.float32)
    if 'Slot' in mesh.attributes:
        mesh.attributes['Slot'].data.foreach_get('value', slot); mesh.attributes.remove(mesh.attributes['Slot'])
    for name, pair in [('ScreenLC', (zones[0], zones[1])), ('ScreenR', (zones[2], slot))]:
        layer = mesh.uv_layers.new(name=name)
        uv = np.stack([pair[0][indices], 1 - pair[1][indices]], axis=1).astype(np.float32)
        layer.data.foreach_set('uv', uv.ravel())


def verify_safety_diffusers(architecture, fixtures):
    bpy.context.view_layer.update()
    tree = BVHTree.FromObject(architecture, bpy.context.evaluated_depsgraph_get())
    clearances = []
    for face in fixtures.data.polygons:
        name = fixtures.data.materials[face.material_index].name.split('.')[0]
        if name not in ['Exit', 'StageGlow']: continue
        _, _, _, distance = tree.ray_cast(face.center, -face.normal, .2)
        assert distance is not None and distance >= .025, (name, 'coplanar or missing backing', distance)
        clearances.append({'fixture': name, 'backing_clearance_metres': distance})
    assert len(clearances) == 5, 'Expected four exits and one stage diffuser'
    return clearances


def projection_ports(mesh, slots):
    # Keep the baked emitters. At export the discs belong with their glass,
    # independent of the wall sconces. Removing the centre of each triangle
    # fan saves exactly the two triangles needed by its shaft of light.
    bm = bmesh.new()
    bm.from_mesh(mesh)
    lenses = [v for v in bm.verts if abs(v.co.x) < hall.BOOTH_HALF_WIDTH and len(v.link_faces) == 16
              and all(f.material_index == slots['Sconce'] for f in v.link_faces)]
    assert len(lenses) == 2 and all(abs(abs(v.co.x) - hall.BOOTH_PORT_X) < .001 for v in lenses)
    centres = [v.co.copy() for v in lenses]
    for v in lenses:
        for face in v.link_faces:
            face.material_index = slots['Booth']
    bmesh.ops.dissolve_verts(bm, verts=lenses)
    for centre in centres:
        # Vertical ribbon. cinema_projector.gdshader turns it about the
        # optical axis towards the viewer and tapers it at the lens.
        verts = [bm.verts.new(centre + hall.G(0, height, -depth))
                 for depth, height in [(.04, -.06), (.04, .06), (10, 1.8), (10, -1.8)]]
        bm.faces.new(verts).material_index = slots['Booth']
    bm.to_mesh(mesh)
    bm.free()


def pack_panel_fill(architecture):
    """Broad house-only fill on Grand's felt, including its individual bevels.

    Use the same exported attribute name as the chairs but store per corner.
    The bevel and the underside share positions, not light. Keep the original
    Cycles bakes untouched: all three viewing levels still use them as-is.
    """
    mesh = architecture.data
    slot = next(i for i, mat in enumerate(mesh.materials) if mat.name.split('.')[0] == 'HallCloud')
    colors = mesh.color_attributes.new('DualLight', 'BYTE_COLOR', 'CORNER')
    mesh.color_attributes.active_color = colors
    # Other architecture keeps its unmodified white vertex colour.
    values = np.ones((len(mesh.loops), 4), dtype=np.float32)
    panels = [p for p in mesh.polygons if p.material_index == slot]
    faces = [p for p in panels if p.loop_total == 8]
    assert len(faces) == 15 and len(panels) == 15 * 9
    underside = faces[0].normal.copy()
    # Raking light from the rear favours the lip facing the seated viewer.
    key = hall.G(-.30, 0., 1.)
    for poly in panels:
        if poly.loop_total == 8:
            fill = 1.0
        else:
            facing = (poly.normal - underside).dot(key)
            fill = min(1.9, max(.16, .62 + 1.85 * facing))
        # Linear irradiance in half units. Leave a little headroom for the
        # brightest bevel and a subtle distinction between the higher centre
        # and the two lower rows of lamps.
        strength = fill * (.46 if abs(poly.center.x) < 6 else .5)
        values[poly.loop_start:poly.loop_start + poly.loop_total, :3] = (
            strength, strength * .84, strength * .69)
    colors.data.foreach_set('color', values.ravel())


def export_glb(fixtures, image_quality=75):
    # Blender 5.2 reads export_image_quality. Keep Grand's previous effective
    # quality, and let the dark leather in the modern rooms opt in to 96.
    # Keep both authored faces and their depths, but submit opaque black
    # only once. The backing and the surround have identical export colours.
    slots = {mat.name.split('.')[0]: i for i, mat in enumerate(fixtures.data.materials)}
    assert hall.FIXED['ScreenIdle'] == hall.FIXED['Masking']
    for face in fixtures.data.polygons:
        if face.material_index == slots['ScreenIdle']:
            face.material_index = slots['Masking']
    projection_ports(fixtures.data, slots)
    bpy.ops.export_scene.gltf(filepath=str(OUT/'cinema.glb'), export_format='GLB', export_texcoords=True,
        export_normals=False, export_tangents=False, export_materials='EXPORT', export_image_format='JPEG', export_image_quality=image_quality,
        export_vertex_color='NAME', export_vertex_color_name='DualLight', export_cameras=False, export_lights=False, export_animations=False, export_yup=True)


def triangle_count(obj):
    return sum(len(p.vertices) - 2 for p in obj.data.polygons)


def install_detail(style, folder, destination):
    """Normals and finish for the chairs within reach, at the colour map's full size."""
    shutil.copyfile(folder / 'seat_normal.png', destination)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--samples', type=int, default=256)
    parser.add_argument('--atlas', type=int, default=4096)
    parser.add_argument('--look', default='', help='Only render stills of the geometry into this folder')
    parser.add_argument('--views', default='')
    parser.add_argument('--install', action='store_true', help='Copy the model and finished light maps to the app')
    args = parser.parse_args(sys.argv[sys.argv.index('--')+1:] if '--' in sys.argv else [])
    started = time.time(); OUT.mkdir(parents=True, exist_ok=True); SOURCE.mkdir(exist_ok=True)
    manifest_path = ROOT / 'app/godot/environments/grand_cinema/manifest.json'
    manifest = json.loads(manifest_path.read_text())
    global SCREEN_LIGHT_SCALE
    SCREEN_LIGHT_SCALE = manifest['screen_light_scale']
    bpy.ops.wm.read_factory_settings(use_empty=True)
    scene = bpy.context.scene; hall.setup_cycles(args.samples)
    scene.cycles.max_bounces = 7; scene.cycles.diffuse_bounces = 5; scene.cycles.glossy_bounces = 2
    scene.cycles.seed = 23
    scene.view_settings.view_transform = 'Standard'; scene.view_settings.look = 'None'
    scene.view_settings.exposure = 0; scene.view_settings.gamma = 1
    hall_materials = setup_materials()
    maps = chair_maps('grand')
    albedo = bake_albedo('grand', maps)
    h = hall.Hall(manifest); h.build()
    # Hidden under their nosings the lamps left warm blots on the treads that looked like stains.
    warm, strength, seen = hall.GLOWS['StepLed']
    hall.GLOWS['StepLed'] = (tuple(.5 * c + .5 * .78 for c in warm), strength * .5, seen)
    architecture = h.hall.to_object(hall_materials)
    fixtures = h.fix.to_object({**{k: hall._emitter(k,c,e) for k,(c,e,_) in hall.GLOWS.items()},
                              **{k: hall._principled(k,c,1) for k,c in hall.FIXED.items()}})
    diffuser_clearances = verify_safety_diffusers(architecture, fixtures)
    (OUT / 'speakers.json').write_text(json.dumps(h.speakers, indent=2))
    near, far = seat_sets(manifest, 'grand', albedo)
    coarse = len(near[0].data.vertices) // len([k for k in manifest['seats'] if k['row'] == 1][:hall.SEATS_PER_CHUNK])
    fine = near_chair.NearChair(sys.modules[__name__], hall, seats, manifest, 'grand', albedo, near, far)
    add_lights(h)
    if args.look:
        half, last = h.platform, h.d['room_back']
        seat = next(s for s in manifest['seats'] if s['id'] == manifest['default_seat'])['eye_position']
        stand = lambda x, z, y: (x, y + 1.65, z)
        views = [
            ('seat', seat, (0, 11.9, -4), 85), ('down', seat, (0, seat[1] - 1.1, seat[2] - 1.5), 80),
            ('left', seat, (-9, seat[1] - 1.5, seat[2] - 1), 80), ('behind', seat, (2, seat[1], seat[2] + 5), 85),
            ('pit', stand(3, -2.6, 0), (2, 8, 14), 85), ('foyer', stand(15.2, -2.4, 0), (12.6, 2.6, 6), 80),
            ('cross', stand(-10.4, 3.6, h.front_level), (3, 6, 9), 85), ('aisle', stand(12.4, 12, h.level(4) - .1), (12.6, 14.5, 26), 80),
            ('aisle_down', stand(12.4, 25, h.level(11)), (13.4, 4, 4), 80), ('rear', stand(-12, 31, h.top), (4, 9, -4), 88),
            ('wall', stand(6, 14.5, h.level(5)), (17, 11, 12), 75), ('front_row', (0, 4.92, 5.7), (0, 3, -4), 95)]
        wanted = [v for v in args.views.split(',') if v]
        look(args.look, h, near, far, [v for v in views if not wanted or v[0] in wanted])
        return
    unwrap_hall(architecture)
    for obj in far: obj.hide_render = True
    scene['dual_light_scale'] = LIGHT_SCALE
    scene['source_manifest_sha256'] = sha(manifest_path)
    bpy.context.preferences.filepaths.save_version = 0
    bpy.ops.wm.save_as_mainfile(filepath=str(SOURCE / 'study.blend'))
    bpy.ops.file.make_paths_relative(); bpy.ops.wm.save_as_mainfile(filepath=str(SOURCE / 'study.blend'))
    for mode in ['on', 'off']:
        lighting(h, mode)
        for obj in near: obj.hide_render = False
        for obj in far: obj.hide_render = True
        bake_hall(architecture, args.atlas, mode)
        bake_chairs(near, far, mode); bake_chairs(far, near, mode); fine.bake(mode)
        if mode == 'on': fine.surroundings(OUT / 'cinema_surroundings.png')
    bake_screen_zones(architecture, near, far, args.atlas // 2, fine)
    drop_merged()
    fine.export(OUT, fine.gains(coarse))
    # Shared base color; no second copy of geometry and no per-seat light textures.
    install_detail('grand', maps, OUT / 'cinema_seat_detail.png')
    image = bpy.data.images.load(str(albedo), check_existing=False); image.pack()
    seat_material = hall.unlit_material('SeatDual', image=image, uv=seats.UV_NAME, color_attribute='DualLight')
    for obj in near+far:
        obj.hide_render = False; pack_chair_light(obj)
        obj.data.materials.clear(); obj.data.materials.append(seat_material)
        for poly in obj.data.polygons: poly.material_index = 0
    images = {}
    for i, material in enumerate(architecture.data.materials):
        key = material.name.split('.')[0]
        architecture.data.materials[i] = hall.hall_export_material(key, images, FINISH_TINTS.get(key, (1., 1., 1.)))
    for i, material in enumerate(fixtures.data.materials):
        key = material.name.split('.')[0]
        fixtures.data.materials[i] = hall.unlit_material(key, color=hall.GLOWS[key][2] if key in hall.GLOWS else hall.FIXED[key])
    for obj in list(scene.objects):
        if obj.type == 'LIGHT': bpy.data.objects.remove(obj, do_unlink=True)
    # Re-exportable checkpoint is disposable; editable source/inputs stay in tools/.
    bpy.ops.wm.save_as_mainfile(filepath=str(OUT/'export.blend'))
    pack_panel_fill(architecture)
    export_glb(fixtures)
    raw = (OUT/'cinema.glb').read_bytes()
    document = json.loads(raw[20:20+struct.unpack_from('<I',raw,12)[0]])
    for mesh in document['meshes']:
        if not mesh['name'].startswith('Seats_'): continue
        primitive = mesh['primitives'][0]
        assert document['accessors'][primitive['attributes']['COLOR_0']]['type'] == 'VEC4', 'Off-blue channel omitted'
        assert 'TEXCOORD_1' in primitive['attributes'], 'Off red/green channels omitted'
        assert 'TEXCOORD_2' in primitive['attributes'] and 'TEXCOORD_3' in primitive['attributes'], 'Screen zone channels omitted'
    result = {'samples': args.samples, 'atlas': args.atlas, 'light_scale': LIGHT_SCALE, 'seconds':time.time()-started,
              'safety_diffusers': diffuser_clearances,
              'manifest_sha256':sha(manifest_path), 'triangles':sum(triangle_count(o) for o in [architecture,fixtures]+near+far),
              'chair_encoding':'COLOR_0.rgb=sqrt(on/8); TEXCOORD_1.rg,COLOR_0.a=sqrt(off/8); opaque custom shader',
              'lighting':'Independent Cycles direct+indirect solves; fixed screen and safety lights; warm house area lights on/off',
              'files':{name: {'bytes':(OUT/name).stat().st_size,'sha256':sha(OUT/name)} for name in ['cinema.glb','cinema_light.jpg','cinema_light_off.jpg','cinema_screen_light.jpg','cinema_seat_detail.png']}}
    if args.install:
        from light_atlas import install_light_maps, place
        install_light_maps(OUT, manifest_path.parent)
        import far_chairs
        far_chairs.redraw(OUT / 'cinema.glb', 'grand')
        for name in ['cinema.glb', 'cinema_seat_detail.png'] + near_chair.FILES: place(OUT / name, manifest_path.parent / name)
    (SOURCE/'build.json').write_text(json.dumps(result,indent=2)+'\n',encoding='utf-8')
    print('CINEMA_FULL_LIGHTING_OK',json.dumps(result),flush=True)


if __name__ == '__main__': main()
