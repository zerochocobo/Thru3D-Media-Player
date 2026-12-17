"""Extend the reviewed study to the production hall with two baked light states.

Shared chair albedo, per-vertex chair irradiance, tiled architectural scans and
two architectural irradiance maps. One GLB contains both LODs and both states.
"""
import argparse
import hashlib
import json
import math
import struct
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
import seat_model as seats

LIGHT_SCALE = 8.0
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
    'Cloud': (.20, .205, .215),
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


def tailored(material):
    """Channel seams and stitching painted into the velour, as the original
    single-state seat bake had: without them cushions read as moulded foam."""
    nt = material.node_tree
    bsdf = nt.nodes.get('Principled BSDF')
    colour = bsdf.inputs['Base Color'].links[0].from_socket
    coord = nt.nodes.new('ShaderNodeTexCoord').outputs['Object']
    xyz = nt.nodes.new('ShaderNodeSeparateXYZ')
    nt.links.new(coord, xyz.inputs[0])
    nt.links.new(seats._seams(nt, xyz.outputs['X'], xyz.outputs['Y'], xyz.outputs['Z'], coord, colour), bsdf.inputs['Base Color'])
    return material


def walnut_armrest():
    """Dark walnut armrest tops. The scan's grain already runs along the armrest
    (chair Y); the leather scan baked into blotchy suede at this size."""
    return shaded_scan('wood', .4, ARMREST_SHADE, 'Study_armrest')


ARMREST_SHADE = .6


def kick_plate(material):
    """Brushed metal band with a shadow line at the foot of each standard. Painted
    into the shared albedo atlas: 4 mm of relief would cost a megabyte of chair
    vertices and is invisible at this scale."""
    nodes, links = material.node_tree.nodes, material.node_tree.links
    bsdf = nodes.get('Principled BSDF')
    source = bsdf.inputs['Base Color'].links[0].from_socket
    height = nodes.new('ShaderNodeSeparateXYZ')
    links.new(nodes.new('ShaderNodeTexCoord').outputs['Object'], height.inputs[0])
    colour = source
    for top, rgb in [(KICK_HEIGHT + KICK_LINE, (.008, .008, .009)), (KICK_HEIGHT, (.034, .035, .037))]:
        below = nodes.new('ShaderNodeMath'); below.operation = 'LESS_THAN'
        below.inputs[1].default_value = top
        links.new(height.outputs['Z'], below.inputs[0])
        mix = nodes.new('ShaderNodeMix'); mix.data_type = 'RGBA'
        mix.inputs[7].default_value = (*rgb, 1.0)
        links.new(below.outputs[0], mix.inputs[0]); links.new(colour, mix.inputs[6])
        colour = mix.outputs[2]
    links.new(colour, bsdf.inputs['Base Color'])
    return material


KICK_HEIGHT = .075
BACK_SHADE = .55
LEG_SHADE = .28
KICK_LINE = .006
# Crevice shadow baked into the chair albedo: chairs are lit per vertex, which
# cannot resolve seams, the cushion/back joint or the gaps around the consoles.
CREVICE_DISTANCE = .05
CREVICE_STRENGTH = .7


def setup_materials():
    # Velour front and back (the back darker, so the backs viewers study show a
    # real weave), dark leather side standards with brushed metal kick plates.
    chair = [tailored(study.scan('velour', .92)), shaded_scan('velour', .92, BACK_SHADE, 'Study_back'), walnut_armrest(),
             hall._principled('Study_dark_metal', (.040, .041, .043), .42),
             hall._principled('Study_cup', (.013, .015, .018), .42),
             kick_plate(shaded_scan('leather', .5, LEG_SHADE, 'Study_leg'))]
    scan_names = {'Carpet': 'carpet', 'Tread': 'carpet', 'Riser': 'carpet',
                  'Fabric': 'wall', 'FabricDeep': 'wall', 'Wood': 'wood', 'Door': 'wood'}
    scan_materials = {name: study.scan(name, .95 if name != 'wood' else .52) for name in set(scan_names.values())}
    materials = {key: scan_materials[scan_names[key]] if key in scan_names else hall._principled(key, **spec)
                 for key, spec in hall.SURFACES.items()}
    # Keep material keys stable for the runtime and existing authoring utilities.
    materials = {key: material.copy() for key, material in materials.items()}
    for key, material in materials.items(): material.name = key
    # Existing near-black/matte finishes retain the production CC0 texture set.
    data = json.loads((study.TEXTURES / 'sources.json').read_text())
    for key, name in scan_names.items():
        texture_key = 'study_' + name
        hall.TEXTURES[texture_key] = {'file': str(study.TEXTURES / (name + '_color.jpg')), 'tile_metres': data[name]['tile_metres']}
        # Darker risers separate each step from the tread above it.
        hall.HALL_FINISH[key] = (texture_key, {'FabricDeep': .65, 'Riser': .4, 'Door': .55}.get(key, 1.0))
    return chair, materials


def chair_source(name, lod, materials, end=False):
    mesh = seats._make_mesh(name, lod, zones=True, parts=seats._end_parts(lod) if end else None)
    for material in materials: mesh.materials.append(material)
    for poly in mesh.polygons: poly.material_index = mesh.attributes['seat_zone'].data[poly.index].value
    obj = bpy.data.objects.new(name, mesh)
    bpy.context.scene.collection.objects.link(obj)
    seats.smooth_terminator(obj)
    return obj


def bake_albedo(obj):
    image = bpy.data.images.new('SharedChairAlbedo', 2048, 2048, alpha=False, float_buffer=True)
    for material in obj.data.materials:
        node = material.node_tree.nodes.new('ShaderNodeTexImage')
        node.image = image; material.node_tree.nodes.active = node
    hall.select_only(obj)
    bpy.ops.object.bake(type='DIFFUSE', pass_filter={'COLOR'}, margin=12, use_clear=True)
    albedo = np.empty(2048 * 2048 * 4, dtype=np.float32); image.pixels.foreach_get(albedo)
    world = bpy.context.scene.world or bpy.data.worlds.new('CreviceWorld')
    bpy.context.scene.world = world
    world.light_settings.distance = CREVICE_DISTANCE
    bpy.ops.object.bake(type='AO', margin=12, use_clear=True)
    occlusion = np.empty_like(albedo); image.pixels.foreach_get(occlusion)
    albedo = albedo.reshape(-1, 4); occlusion = occlusion.reshape(-1, 4)
    albedo[:, :3] *= 1 - CREVICE_STRENGTH * (1 - occlusion[:, :1])
    image.pixels.foreach_set(albedo.ravel())
    path = OUT / 'seat_albedo.png'
    image.save_render(str(path), scene=bpy.context.scene)
    return path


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
        watts = 52 * half_width
        light = study.area('HouseFelt', (x, y - 2.4, z), (x, y, z),
                           watts, 1.6 * half_width, (1., .81, .63), 2.8)
        light.data.spread = math.radians(85)
        light['house_watts'] = watts
    # Repeated ceiling bays use the reviewed study's warm, broad house lighting.
    for row in [2, 5, 8, 11, 14]:
        z = h.first_edge + (row - .5) * h.pitch
        floor = row * h.riser
        for x in [-10.4, 0, 10.4]:
            obj = study.area('HouseCeiling', (x, min(h.ceiling(z) - 1.3, floor + 5.6), z),
                             (x, floor, z), 1050, 4, (1, .76, .53), 4)
            obj['house_watts'] = 1050
        for side in [-1, 1]:
            for name, x, height, target_x, target_height, energy, size, color, size_y in [
                ('HouseAisle', 14.5, 4.4, 10, 1.0, 420, 3, (1, .84, .65), 3),
                ('HouseWash', 16.2, 3.6, 16.7, 2.0, 170, 1.2, (1, .57, .26), .2)]:
                obj = study.area(name, (side*x, floor+height, z), (side*target_x, floor+target_height, z), energy, size, color, size_y)
                obj['house_watts'] = energy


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


def bake_chairs(chunks, hidden, mode):
    for obj in hidden: obj.hide_render = True
    for obj in chunks:
        obj.hide_render = False
        attr = obj.data.color_attributes.new('Irradiance_' + mode, 'FLOAT_COLOR', 'POINT')
        obj.data.color_attributes.active_color = attr
    hall.select_only(*chunks)
    bpy.ops.object.bake(type='DIFFUSE', pass_filter={'DIRECT', 'INDIRECT'}, target='VERTEX_COLORS')
    print('FULL_CHAIRS_BAKED', mode, chunks[0].name, flush=True)


def bake_screen_zones(architecture, near, far, size):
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
    for obj in zones: obj.data.energy = 0
    for key, value in glows.items():
        next(n for n in bpy.data.materials[key].node_tree.nodes if n.type == 'EMISSION').inputs['Strength'].default_value = value
    packed = bpy.data.images.new('ScreenZones', size, size, alpha=False, float_buffer=True)
    rgba = np.ones((size, size, 4), dtype=np.float32); rgba[..., :3] = np.stack(channels, axis=-1)
    packed.pixels.foreach_set(rgba.ravel())
    hall.LIGHT_SCALE = LIGHT_SCALE
    hall.encode_light(packed, str(OUT / 'cinema_screen_light.jpg'))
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
    for name, pair in [('ScreenLC', (zones[0], zones[1])), ('ScreenR', (zones[2], np.zeros(count, dtype=np.float32)))]:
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


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--samples', type=int, default=256)
    parser.add_argument('--atlas', type=int, default=4096)
    args = parser.parse_args(sys.argv[sys.argv.index('--')+1:] if '--' in sys.argv else [])
    started = time.time(); OUT.mkdir(parents=True, exist_ok=True); SOURCE.mkdir(exist_ok=True)
    manifest_path = ROOT / 'app/godot/environments/grand_cinema/manifest.json'
    manifest = json.loads(manifest_path.read_text())
    bpy.ops.wm.read_factory_settings(use_empty=True)
    scene = bpy.context.scene; hall.setup_cycles(args.samples)
    scene.cycles.max_bounces = 7; scene.cycles.diffuse_bounces = 5; scene.cycles.glossy_bounces = 2
    scene.cycles.seed = 23
    scene.view_settings.view_transform = 'Standard'; scene.view_settings.look = 'None'
    scene.view_settings.exposure = 0; scene.view_settings.gamma = 1
    chair_materials, hall_materials = setup_materials()
    near_source = chair_source('SeatSource', 0, chair_materials)
    albedo = bake_albedo(near_source)
    bpy.data.objects.remove(near_source, do_unlink=True)
    h = hall.Hall(manifest); h.build()
    architecture = h.hall.to_object(hall_materials)
    fixtures = h.fix.to_object({**{k: hall._emitter(k,c,e) for k,(c,e,_) in hall.GLOWS.items()},
                              **{k: hall._principled(k,c,1) for k,c in hall.FIXED.items()}})
    diffuser_clearances = verify_safety_diffusers(architecture, fixtures)
    hall.SEAT_PITCH = manifest['design']['seat_pitch']
    sets = []
    for lod, suffix in [(0,'near'), (1,'far')]:
        source = chair_source('SeatSource', lod, chair_materials)
        end = chair_source('EndSource', lod, chair_materials, True)
        sets.append(hall.build_seat_chunks(manifest, source, end, suffix))
        bpy.data.objects.remove(source, do_unlink=True); bpy.data.objects.remove(end, do_unlink=True)
    near, far = sets
    add_lights(h); unwrap_hall(architecture)
    for obj in far: obj.hide_render = True
    scene['dual_light_scale'] = LIGHT_SCALE
    scene['source_manifest_sha256'] = sha(manifest_path)
    bpy.context.preferences.filepaths.save_version = 0
    # Only original texture inputs are required to reconstruct; bake targets are unlinked.
    for material in chair_materials:
        for node in list(material.node_tree.nodes):
            if node.type == 'TEX_IMAGE' and node.image and node.image.name == 'SharedChairAlbedo': material.node_tree.nodes.remove(node)
    bpy.ops.wm.save_as_mainfile(filepath=str(SOURCE / 'study.blend'))
    bpy.ops.file.make_paths_relative(); bpy.ops.wm.save_as_mainfile(filepath=str(SOURCE / 'study.blend'))
    for mode in ['on', 'off']:
        lighting(h, mode)
        for obj in near: obj.hide_render = False
        for obj in far: obj.hide_render = True
        bake_hall(architecture, args.atlas, mode)
        bake_chairs(near, far, mode); bake_chairs(far, near, mode)
    bake_screen_zones(architecture, near, far, args.atlas // 2)
    # Shared base color; no second copy of geometry and no per-seat light textures.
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
              'manifest_sha256':sha(manifest_path), 'triangles':sum(seats.triangle_count(o) for o in [architecture,fixtures]+near+far),
              'chair_encoding':'COLOR_0.rgb=sqrt(on/8); TEXCOORD_1.rg,COLOR_0.a=sqrt(off/8); opaque custom shader',
              'lighting':'Independent Cycles direct+indirect solves; fixed screen and safety lights; warm house area lights on/off',
              'files':{name: {'bytes':(OUT/name).stat().st_size,'sha256':sha(OUT/name)} for name in ['cinema.glb','cinema_light.jpg','cinema_light_off.jpg','cinema_screen_light.jpg']}}
    (SOURCE/'build.json').write_text(json.dumps(result,indent=2)+'\n',encoding='utf-8')
    print('CINEMA_FULL_LIGHTING_OK',json.dumps(result),flush=True)


if __name__ == '__main__': main()
