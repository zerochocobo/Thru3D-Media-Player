"""Cycles close-ups of the dense models in the room's own light.

    blender -b -P tools/cinema/vhs_real/look.py -- --items cassette,mug --views cassette
    ... --env        rebuild the room around them first (once)
"""
import argparse
import sys
from pathlib import Path

import bpy
from mathutils import Vector

HERE = Path(__file__).resolve().parent
sys.path[:0] = [str(HERE), str(HERE.parent)]
from kit import G, Item, WORK

ENV = WORK / 'env.blend'
EYE = (0, 1.12, 1.95)
SPOTS = dict(cassette=(-.150, .40, .900), remote=(.150, .40, 1.025), mug=(.349, .43, .942), ashtray=(-.020, .40, 1.085), tissue=(-.330, .43, 1.085),
             volume=(-.60, .735, 0), strip=(.40, .67, 0), presets=(-.42, .68, 0), front=(-.45, .85, 0), recorder=(.05, .43, .16), tapes=(0, .19, .07),
             lamp=(1.254, .82, -.279), flask=(1.562, .86, -.181), plant=(-1.35, .72, 0), clock=(0, 2.083, -.85), sidetable=(1.30, .68, -.12),
             console=(-.55, .32, .08))


def environment():
    """The room without anything that is being rebuilt: walls, art, curtain, door, lamps."""
    import build_vhs_room as room
    room.OUT = WORK
    bpy.ops.wm.read_factory_settings(use_empty=True)
    room.hall.setup_cycles(32)
    for builder in (room.shell, room.art_prints, room.picture_set, room.cabinets, room.curtain, room.lamps, room.entrance):
        builder()
    room.architecture()
    room.fixtures.to_object({k: room.hall._emitter(k, room.FIX[k], 1.0) for k in room.FIX})
    room.lights()
    bpy.ops.wm.save_as_mainfile(filepath=str(ENV), compress=True)
    print('ENVIRONMENT', ENV, flush=True)


def scene(mode='on', samples=96, room=ENV):
    bpy.ops.wm.open_mainfile(filepath=str(room))
    s = bpy.context.scene
    prefs = bpy.context.preferences.addons['cycles'].preferences
    prefs.compute_device_type = 'OPTIX'
    prefs.get_devices()
    for d in prefs.devices:
        d.use = d.type != 'CPU'
    s.render.engine = 'CYCLES'
    s.cycles.device = 'GPU'
    s.cycles.samples = samples
    s.cycles.use_adaptive_sampling = True
    s.cycles.adaptive_threshold = .02
    s.cycles.use_denoising = True
    s.cycles.denoiser = 'OPENIMAGEDENOISE'
    s.cycles.denoising_use_gpu = True
    s.cycles.max_bounces = 10
    s.cycles.diffuse_bounces = 4
    s.cycles.glossy_bounces = 4
    s.cycles.transmission_bounces = 8
    s.cycles.transparent_max_bounces = 12
    s.cycles.sample_clamp_indirect = 4
    s.cycles.caustics_reflective = False
    s.view_settings.view_transform = 'Standard'
    s.view_settings.look = 'None'
    power = {'Pendant': 58, 'Lamp up': 12, 'Lamp down': 6, 'Lamp side': 4, 'Ceiling bounce': 3.4, 'Pendant spill': 10, 'Wall bounce': 7}
    for o in s.objects:
        if o.type != 'LIGHT':
            continue
        if o.name.startswith('ScreenZone'):
            o.data.energy = 5 if mode == 'screen' else 0
        else:
            o.data.energy = power.get(o.name, 0) if mode == 'on' else 0
            if o.name.startswith('Pendant'):
                o.data.shape = 'DISK' if o.data.shape == 'SQUARE' else 'ELLIPSE'
    if mode == 'screen':
        for m in bpy.data.materials:
            if m.name.split('.')[0] in ('Sconce', 'Paper', 'PaperDark') and m.use_nodes:
                for n in m.node_tree.nodes:
                    if n.type == 'EMISSION':
                        n.inputs['Strength'].default_value = 0
    return s


def camera(s, eye, target, lens=50, width=1600, height=1067, fstop=None):
    cam = bpy.data.objects.get('LookCam') or bpy.data.objects.new('LookCam', bpy.data.cameras.new('LookCam'))
    if cam.name not in s.collection.objects:
        s.collection.objects.link(cam)
    s.camera = cam
    cam.data.lens = lens
    cam.data.clip_start = .01
    cam.location = G(*eye)
    cam.rotation_euler = (G(*target) - cam.location).to_track_quat('-Z', 'Y').to_euler()
    cam.data.dof.use_dof = fstop is not None
    if fstop:
        cam.data.dof.aperture_fstop = fstop
        cam.data.dof.focus_distance = (G(*target) - cam.location).length
    s.render.resolution_x, s.render.resolution_y, s.render.resolution_percentage = width, height, 100


def shot(s, name, exposure=0.0):
    s.view_settings.exposure = exposure
    s.render.image_settings.file_format = 'JPEG'
    s.render.image_settings.quality = 93
    s.render.filepath = str(WORK / 'look' / (name + '.jpg'))
    bpy.ops.render.render(write_still=True)
    print('SHOT', s.render.filepath, flush=True)


def near(target, distance=.45, rise=0.0):
    """A point that far from the object, on the line to the seated eye."""
    t, e = Vector(target), Vector(EYE)
    d = (e - t).normalized() * distance
    return tuple(t + d + Vector((0, rise, 0)))


def build(names):
    import table_items
    groups = [table_items]
    for extra in ('tissue', 'controls', 'deck', 'television', 'furniture', 'trim'):
        if (HERE / (extra + '.py')).exists():
            groups.append(__import__(extra))
    makers = {k: v for g in groups for k, v in g.ITEMS.items()}
    for n in names or makers:
        makers[n]()
        print('BUILT', n, 'high', sum(len(o.data.polygons) for o in Item.ALL[n].high), 'low', Item.ALL[n].tris, flush=True)
    return makers


def shipped():
    import re
    POLISH_POWER = float(re.search(r'pow\(1\.0 - polish, ([\d.]+)\)', (HERE.parents[2] / 'app/godot/shaders/cinema_near_field.gdshaderinc').read_text(encoding='utf8')).group(1))
    """The light meshes with their printed maps, read the way the player's shader does."""
    with bpy.data.libraries.load(str(WORK / 'props.blend')) as (there, here):
        here.objects = ['Props', 'Furniture']
    for obj, key in zip(here.objects, ('props', 'furniture')):
        bpy.context.scene.collection.objects.link(obj)
        obj.hide_render = False
        # It would start the shadow rays of a crumpled sheet on the sheet's other side.
        obj.shadow_terminator_geometry_offset = 0
        m = bpy.data.materials.new('Shipped_' + key)
        m.use_nodes = True
        t, new = m.node_tree, m.node_tree.nodes.new
        b = t.nodes['Principled BSDF']

        def picture(file, data):
            n = new('ShaderNodeTexImage')
            n.image = bpy.data.images.load(str(WORK / file))
            n.image.colorspace_settings.name = 'Non-Color' if data else 'sRGB'
            n.image.alpha_mode = 'CHANNEL_PACKED'
            return n

        def math_(op, a, b_=0.0, clamp=False):
            n = new('ShaderNodeMath')
            n.operation, n.use_clamp = op, clamp
            for i, v in enumerate((a, b_)):
                if isinstance(v, (int, float)):
                    n.inputs[i].default_value = v
                else:
                    t.links.new(v, n.inputs[i])
            return n.outputs[0]
        colour, detail = picture('cinema_%s_color.jpg' % key, False), picture('cinema_%s_detail.png' % key, True)
        code = detail.outputs[1]
        metal = math_('GREATER_THAN', code, .90)
        # The map holds metal at four tenths of its brightness (compose.py).
        full = new('ShaderNodeVectorMath')
        full.operation = 'SCALE'
        t.links.new(colour.outputs[0], full.inputs[0])
        t.links.new(math_('ADD', math_('MULTIPLY', metal, 1.5), 1.0), full.inputs['Scale'])
        t.links.new(full.outputs[0], b.inputs['Base Color'])
        polish = math_('DIVIDE', math_('SUBTRACT', code, .40), .45, True)
        plain = math_('ADD', math_('MULTIPLY', math_('POWER', math_('SUBTRACT', 1.0, polish), POLISH_POWER), .75), .05)
        shiny = math_('SUBTRACT', .46, math_('MULTIPLY', math_('DIVIDE', math_('SUBTRACT', code, .92), .08, True), .39))
        rough = math_('ADD', math_('MULTIPLY', plain, math_('SUBTRACT', 1.0, metal)), math_('MULTIPLY', shiny, metal))
        t.links.new(rough, b.inputs['Roughness'])
        t.links.new(metal, b.inputs['Metallic'])
        # Godot axes back to Blender's.
        sep, com = new('ShaderNodeSeparateXYZ'), new('ShaderNodeCombineXYZ')
        t.links.new(detail.outputs[0], sep.inputs[0])
        side = lambda k, sign: math_('MULTIPLY', math_('SUBTRACT', sep.outputs[k], .5), 2.0 * sign)
        t.links.new(side(0, 1), com.inputs[0])
        t.links.new(side(2, -1), com.inputs[1])
        t.links.new(side(1, 1), com.inputs[2])
        t.links.new(com.outputs[0], b.inputs['Normal'])
        # The player does not draw the back of anything.
        away, clear, mix = new('ShaderNodeNewGeometry'), new('ShaderNodeBsdfTransparent'), new('ShaderNodeMixShader')
        t.links.new(away.outputs['Backfacing'], mix.inputs[0])
        t.links.new(b.outputs[0], mix.inputs[1])
        t.links.new(clear.outputs[0], mix.inputs[2])
        t.links.new(mix.outputs[0], t.nodes['Material Output'].inputs[0])
        obj.data.materials.clear()
        obj.data.materials.append(m)


def main():
    p = argparse.ArgumentParser()
    p.add_argument('--env', action='store_true')
    p.add_argument('--room', help='another saved room to look at, relative to build/vhs-real')
    p.add_argument('--shipped', action='store_true', help='show the printed light meshes instead of the dense ones')
    p.add_argument('--items', default='')
    p.add_argument('--views', default='')
    p.add_argument('--mode', default='on')
    p.add_argument('--samples', type=int, default=64)
    p.add_argument('--tag', default='')
    p.add_argument('--distance', type=float, default=.45)
    p.add_argument('--lens', type=float, default=50)
    p.add_argument('--exposure', type=float, default=0)
    p.add_argument('--width', type=int, default=1600)
    a = p.parse_args(sys.argv[sys.argv.index('--') + 1:])
    if a.env:
        return environment()
    (WORK / 'look').mkdir(parents=True, exist_ok=True)
    s = scene(a.mode, a.samples, WORK / a.room if a.room else ENV)
    if not (a.room or a.shipped):
        build([n for n in a.items.split(',') if n])
    if a.shipped:
        shipped()
    extra = {'group': (EYE, (0, .41, 1.00), 42), 'eye': (EYE, (0, .95, 0), 20)}
    if a.shipped or a.room:
        # The dense objects are not needed to know where to stand.
        extra.update({k: (near(t, a.distance), t, a.lens) for k, t in SPOTS.items()})
    for v in a.views.split(','):
        if v in extra:
            e, t, lens = extra[v]
            camera(s, e, t, lens, a.width, round(a.width / 1.5))
        else:
            it = Item.ALL[v]
            t = getattr(it, 'aim', None)
            if t is None:
                m = it.matrix.translation
                t = (m.x, m.z + .015, -m.y)
            camera(s, near(t, a.distance), t, a.lens, a.width, round(a.width / 1.5))
        shot(s, v + a.tag, a.exposure)


if __name__ == '__main__':
    main()
