"""Look at a finished build the way the player shows it, lights on and during a film, without the player.

    blender -b --factory-startup -P tools/cinema/vhs_real/app_light.py -- --build build/vhs-real/room
"""
import argparse
import json
import math
import re
import sys
from pathlib import Path

import bpy
import numpy as np
from mathutils import Vector

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[2]
sys.path[:0] = [str(HERE), str(HERE.parent)]
from kit import G, WORK

APP = ROOT / 'app/godot'
EYE = (0, 1.12, 1.95)
# The review's own viewpoints (app/godot/tests/render_cinema_review.gd): eye, target, vertical angle, width, height.
VIEWS = {
    'seat-screen': (EYE, (0, 1.12, 0), 80), 'seat-down': (EYE, (0, .32, 1.2), 75), 'seat-left': (EYE, (-1.2, .77, 1.6), 80), 'seat-right': (EYE, (1.2, .77, 1.45), 80),
    'seat-behind': (EYE, (.5, .72, 2.95), 80), 'overview': ((1.23, 1.60, 2.52), (-.20, .96, .64), 80), 'opposite': ((-1.51, 1.50, 2.72), (.26, 1.01, .52), 80),
    'chair': ((-1.52, 1.19, 1.84), (0, .59, 1.7), 70), 'table': (EYE, (0, .40, .98), 45), 'ceiling': (EYE, (.2, 2.42, .3), 80),
    'near-tissue': ((-.30, .74, 1.46), (-.33, .44, 1.085), 40), 'near-table': ((.12, .78, 1.42), (.16, .41, 1.0), 48),
    'near-knob': ((-.48, .88, .46), (-.58, .74, 0), 34), 'near-panel': ((.34, .84, .50), (.38, .68, 0), 40),
    'near-recorder': ((.12, .66, .72), (.06, .40, .10), 48), 'near-lamp': ((1.02, 1.10, .34), (1.38, .92, -.24), 48),
    'near-arm': ((.12, 1.10, 1.95), (.52, .62, 1.78), 55)}
SPOTS = dict(tissue=(-.330, .43, 1.085), cassette=(-.150, .40, .900), remote=(.150, .40, 1.025), mug=(.349, .43, .942), ashtray=(-.020, .40, 1.085), volume=(-.60, .735, 0),
             strip=(.40, .67, 0), front=(-.45, .85, 0), recorder=(.05, .43, .16), tapes=(0, .19, .07), lamp=(1.254, .82, -.279), flask=(1.562, .86, -.181),
             plant=(-1.35, .72, 0), clock=(0, 2.083, -.85), sidetable=(1.30, .68, -.12), console=(-.55, .32, .08))


def linear(v):
    v = np.asarray(v, float)
    return np.where(v <= .04045, v / 12.92, ((v + .055) / 1.055) ** 2.4)


def film(photo, aspect=4 / 3):
    """Mean colour of the picture's thirds, as the player samples them, and how the photograph is cropped."""
    img = bpy.data.images.load(str(photo), check_existing=True)
    w, h = img.size
    px = np.empty(w * h * 4, np.float32)
    img.pixels.foreach_get(px)
    px = px.reshape(h, w, 4)[..., :3]
    if w / h > aspect:
        cut = round((w - h * aspect) / 2)
        fill, px = (h * aspect / w, 1), px[:, cut:w - cut]
    else:
        cut = round((h - w / aspect) / 2)
        fill, px = (1, w / aspect / h), px[cut:h - cut]
    reference = float(re.search(r'const REFERENCE := ([\d.]+)', (APP / 'scripts/environments/cinema_film_light.gd').read_text(encoding='utf8')).group(1))
    return img, fill, [linear(p.reshape(-1, 3).mean(0) * .85) / reference for p in np.array_split(px, 3, axis=1)]


def split(path):
    """Colour and alpha of a map as two files: the renderer would multiply one by the other."""
    import OpenImageIO as oiio
    out = [WORK / 'unpacked' / (path.stem + k) for k in ('_rgb.tif', '_a.tif')]
    out[0].parent.mkdir(exist_ok=True)
    plain = oiio.ImageSpec()
    plain['oiio:UnassociatedAlpha'] = 1
    buf = oiio.ImageBuf(str(path), 0, 0, plain)
    for file, channels in zip(out, ((0, 1, 2), (3,))):
        oiio.ImageBufAlgo.channels(buf, channels).write(str(file))
    return [str(f) for f in out]


def blurred(path):
    """The mirrored room at the eight sizes the player picks from, one above the other: Cycles has no mipmaps."""
    img = bpy.data.images.load(str(path), check_existing=True)
    img.colorspace_settings.name = 'Non-Color'
    n = img.size[0]
    px = np.empty(n * n * 4, np.float32)
    img.pixels.foreach_get(px)
    px = px.reshape(n, n, 4)
    sheet, small = np.ones((n * 8, n, 4), np.float32), px
    for level in range(8):
        k = len(small)
        at = np.clip((np.arange(n) + .5) * k / n - .5, 0, k - 1)
        a = np.minimum(at.astype(int), k - 2)
        f = (at - a)[:, None]
        rows = small[a] * (1 - f[..., None]) + small[a + 1] * f[..., None]
        sheet[level * n:(level + 1) * n] = rows[:, a] * (1 - f[None]) + rows[:, a + 1] * f[None]
        small = small.reshape(k // 2, 2, k // 2, 2, 4).mean((1, 3))
    out = bpy.data.images.new('Blurred', n, n * 8, float_buffer=True)
    out.colorspace_settings.name = 'Non-Color'
    out.pixels.foreach_set(sheet.ravel())
    out.filepath_raw, out.file_format = str(WORK / 'unpacked/surroundings.exr'), 'OPEN_EXR'
    out.save()
    return out.filepath_raw


def dress(folder, mode, strips, manifest, grained):
    power = float(re.search(r'pow\(1\.0 - polish, ([\d.]+)\)', (APP / 'shaders/cinema_near_field.gdshaderinc').read_text(encoding='utf8')).group(1))
    # The player's own figure, read each time: a stale copy here once showed metal as two flat greys.
    haze = float(re.search(r'"haze", ([\d.]+)\)', (APP / 'scripts/environments/cinema_loader.gd').read_text(encoding='utf8')).group(1))
    screen = manifest['screen']
    parts = []
    for m in bpy.data.materials:
        if not m.node_tree or not m.users:
            continue
        t = m.node_tree
        name = m.name.split('.')[0]
        picture = next((n.image for n in t.nodes if n.type == 'TEX_IMAGE'), None)
        tint = next((n.inputs[0].default_value[:3] for n in t.nodes if n.type in ('EMISSION', 'BACKGROUND') and not n.inputs[0].links),
                    next((n.inputs['Base Color'].default_value[:3] for n in t.nodes if n.type == 'BSDF_PRINCIPLED'), (1, 1, 1)))
        for n in list(t.nodes):
            if n.type == 'MIX' or n.type == 'MIX_RGB':
                for s in n.inputs:
                    if s.type == 'RGBA' and not s.links and sum(s.default_value[:3]) not in (0, 3):
                        tint = s.default_value[:3]
        out = next(n for n in t.nodes if n.type == 'OUTPUT_MATERIAL')
        if name in ('ArtLeft', 'ArtRight'):
            # The two posters are put in by the player.
            n, e = t.nodes.new('ShaderNodeTexImage'), t.nodes.new('ShaderNodeEmission')
            n.image = bpy.data.images.load(str(APP / 'environments/vhs_cinema' / ('sci_fi.png' if name == 'ArtRight' else 'drama.png')), check_existing=True)
            e.inputs[1].default_value = .35 if mode == 'on' else .02
            c, x = t.nodes.new('ShaderNodeTexCoord'), t.nodes.new('ShaderNodeMapping')
            x.inputs['Scale'].default_value = (.5, 1, 1)
            t.links.new(c.outputs['UV'], x.inputs[0])
            t.links.new(x.outputs[0], n.inputs[0])
            t.links.new(n.outputs[0], e.inputs[0])
            t.links.new(e.outputs[0], out.inputs[0])
            continue
        s = t.nodes.new('ShaderNodeScript')
        s.mode, s.filepath = 'EXTERNAL', str(HERE / 'near_field.osl')
        s.update()
        put = lambda **kw: [setattr(s.inputs[k], 'default_value', v) for k, v in kw.items()]
        near = name.startswith('SeatDual')
        for k, layer in (('UV', 'UVMap'), ('UV2', 'UVMap.001'), ('UV3', 'UVMap.002'), ('UV4', 'UVMap.003')):
            if near or k in ('UV', 'UV2'):
                n = t.nodes.new('ShaderNodeUVMap')
                n.uv_map = layer
                t.links.new(n.outputs[0], s.inputs[k])
        if near:
            n = t.nodes.new('ShaderNodeVertexColor')
            n.layer_name = 'Color'
            t.links.new(n.outputs[0], s.inputs['Col'])
            t.links.new(n.outputs[1], s.inputs['ColA'])
        level = 1.0 if mode == 'on' else 0.0
        put(house_level=level, polish_power=power)
        if mode == 'film':
            put(**{k: (*c, 1) for k, c in zip(('film_left', 'film_center', 'film_right'), strips)})
        if near:
            stem = dict(SeatDual='seat', SeatDualProps='props', SeatDualFurniture='furniture')[name]
            colour = folder / ('seat_albedo.jpg' if stem == 'seat' else 'cinema_%s_color.jpg' % stem)
            detail, grain = split(folder / ('cinema_%s_detail.png' % stem)), split(APP / 'environments/cinema_materials/near_grain.png')
            put(kind='near', surface_texture=str(colour), detail_texture=detail[0], code_texture=detail[1], surroundings=blurred(folder / 'cinema_surroundings.png'),
                grain_texture=grain[0], grain_alpha=grain[1], grain_scale=dict(seat=21.5, props=8, furniture=20)[stem], grain_depth=1 if stem == 'seat' else grained,
                room_glow=.015 if stem != 'seat' else .0055, metal_gain=2.5 if stem != 'seat' else 1, haze=haze if stem != 'seat' else 0, screen_half_x=screen['width'] / 2, screen_half_y=screen['height'] / 2, screen_center=screen['position'])
        elif picture:
            file = WORK / 'unpacked' / (picture.name.split('.')[0] + '.jpg')
            file.parent.mkdir(exist_ok=True)
            # Always from this build: a copy left by an earlier one would show its old patterns.
            file.write_bytes(picture.packed_file.data if picture.packed_file else Path(bpy.path.abspath(picture.filepath)).read_bytes())
            put(kind='hall', surface_texture=str(file), light_texture=str(folder / 'cinema_light.jpg'), screen_texture=str(folder / 'cinema_screen_light.jpg'),
                tint=(*tint, 1), room_glow=float(manifest['screen_light_scale']))
        else:
            glow = name in ('Paper', 'PaperDark', 'Sconce')
            put(kind='flat', tint=(*[c * (level if glow else 1) for c in tint], 1))
        parts.append((name, 'near' if near else 'hall' if picture else 'flat', tuple(round(c, 2) for c in tint)))
        t.links.new(s.outputs[0], out.inputs[0])
        s.inputs['eye'].default_value = EYE
    return parts


def main():
    p = argparse.ArgumentParser()
    p.add_argument('--build', default='build/vhs-real/room')
    p.add_argument('--views', default='seat-screen,table')
    p.add_argument('--modes', default='on,film')
    p.add_argument('--distance', type=float, default=.45)
    # One sample a pixel shows what the headset shows: thin lines and glints that break up are smoothed away by more.
    p.add_argument('--samples', type=int, default=16)
    p.add_argument('--width', type=int, default=1600)
    p.add_argument('--tag', default='app')
    p.add_argument('--grain', type=float, default=0, help='how much of the leather grain the props get; the player gives them none')
    a = p.parse_args(sys.argv[sys.argv.index('--') + 1:])
    folder = ROOT / a.build
    manifest = json.loads((folder / 'manifest.json').read_text(encoding='utf8'))
    img, fill, strips = film(APP / 'backgrounds/previews/belfast.jpg')
    for mode in a.modes.split(','):
        bpy.ops.wm.read_factory_settings(use_empty=True)
        scene = bpy.context.scene
        scene.world = bpy.data.worlds.new('Black')
        scene.world.color = (0, 0, 0)
        scene.render.engine = 'CYCLES'
        c = scene.cycles
        c.device, c.shading_system, c.samples, c.use_adaptive_sampling, c.use_denoising = 'CPU', True, a.samples, False, False
        c.max_bounces, c.transparent_max_bounces = 0, 16

        scene.view_settings.view_transform, scene.view_settings.look = 'Standard', 'None'
        bpy.ops.import_scene.gltf(filepath=str(folder / 'cinema.glb'))
        img, fill, strips = film(APP / 'backgrounds/previews/belfast.jpg')
        print('DRESSED', dress(folder, mode, strips, manifest, a.grain), flush=True)
        if mode == 'film':
            screen = manifest['screen']
            w = min(screen['width'], screen['height'] * 4 / 3) / 2
            x, y, z = screen['position']
            mesh = bpy.data.meshes.new('Picture')
            mesh.from_pydata([G(x + sx * w, y + sy * w * .75, z + .02) for sx, sy in ((-1, -1), (1, -1), (1, 1), (-1, 1))], [], [(0, 1, 2, 3)])
            uv = mesh.uv_layers.new(name='UVMap')
            for l, (u, v) in zip(uv.data, ((0, 0), (1, 0), (1, 1), (0, 1))):
                l.uv = (.5 + (u - .5) * fill[0], .5 + (v - .5) * fill[1])
            m = bpy.data.materials.new('Picture')
            m.use_nodes = True
            t = m.node_tree
            t.nodes.clear()
            tex, em, out = t.nodes.new('ShaderNodeTexImage'), t.nodes.new('ShaderNodeEmission'), t.nodes.new('ShaderNodeOutputMaterial')
            tex.image = img
            em.inputs[1].default_value = .85 ** 2.2
            t.links.new(tex.outputs[0], em.inputs[0])
            t.links.new(em.outputs[0], out.inputs[0])
            mesh.materials.append(m)
            scene.collection.objects.link(bpy.data.objects.new('Picture', mesh))
        cam = bpy.data.objects.new('Camera', bpy.data.cameras.new('Camera'))
        scene.collection.objects.link(cam)
        scene.camera = cam
        cam.data.clip_start = .02
        for name in a.views.split(','):
            if name in VIEWS:
                eye, target, angle = VIEWS[name]
                size = (a.width, a.width * 3 // 4)
            else:
                target = SPOTS[name]
                d = Vector(EYE) - Vector(target)
                eye, angle = tuple(Vector(target) + d.normalized() * a.distance), 27
                size = (a.width, a.width * 2 // 3)
            cam.location = G(*eye)
            cam.rotation_euler = (G(*target) - G(*eye)).to_track_quat('-Z', 'Y').to_euler()
            cam.data.sensor_fit, cam.data.angle = 'VERTICAL', math.radians(angle)
            for m in bpy.data.materials:
                for n in m.node_tree.nodes if m.node_tree else ():
                    if n.type == 'SCRIPT':
                        n.inputs['eye'].default_value = eye
            scene.render.resolution_x, scene.render.resolution_y = size
            scene.render.image_settings.file_format, scene.render.image_settings.quality = 'JPEG', 94
            scene.render.filepath = str(WORK / 'look' / ('%s_%s_%s.jpg' % (a.tag, name, mode)))
            bpy.ops.render.render(write_still=True)
            print('SHOT', scene.render.filepath, flush=True)


if __name__ == '__main__':
    main()
