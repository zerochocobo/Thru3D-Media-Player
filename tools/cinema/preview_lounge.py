"""Studio-lit look at the lounge chair before it goes near a hall bake.
blender --background --factory-startup --python tools/cinema/preview_lounge.py -- grand <maps folder> <out folder> [views]
"""
import math
import os
import sys

import bpy
import numpy as np
from mathutils import Vector

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import lounge_seat as seat

style, maps, out = sys.argv[sys.argv.index("--") + 1:][:3]
wanted = sys.argv[sys.argv.index("--") + 4:]
bpy.ops.wm.read_factory_settings(use_empty=True)
scene = bpy.context.scene
scene.render.engine = "CYCLES"
prefs = bpy.context.preferences.addons["cycles"].preferences
prefs.compute_device_type = "OPTIX"; prefs.get_devices()
for d in prefs.devices: d.use = d.type == "OPTIX"
scene.cycles.device = "GPU"; scene.cycles.samples = 48; scene.cycles.use_denoising = True
scene.view_settings.view_transform = "Standard"
scene.render.resolution_x, scene.render.resolution_y = 1100, 825

mat = bpy.data.materials.new("Lounge"); mat.use_nodes = True
nt = mat.node_tree; bsdf = nt.nodes["Principled BSDF"]
tex = nt.nodes.new("ShaderNodeTexImage"); tex.image = bpy.data.images.load(os.path.abspath(os.path.join(maps, "seat_color.png")))
nt.links.new(tex.outputs[0], bsdf.inputs["Base Color"])
nrm = nt.nodes.new("ShaderNodeTexImage"); nrm.image = bpy.data.images.load(os.path.abspath(os.path.join(maps, "seat_normal.png")))
nrm.image.colorspace_settings.name = "Non-Color"; nrm.image.alpha_mode = "CHANNEL_PACKED"
sep = nt.nodes.new("ShaderNodeSeparateColor"); nt.links.new(nrm.outputs[0], sep.inputs[0])
inv = nt.nodes.new("ShaderNodeMath"); inv.operation = "SUBTRACT"; inv.inputs[0].default_value = 1; nt.links.new(sep.outputs[2], inv.inputs[1])
com = nt.nodes.new("ShaderNodeCombineColor"); nt.links.new(sep.outputs[0], com.inputs[0]); nt.links.new(inv.outputs[0], com.inputs[1]); nt.links.new(sep.outputs[1], com.inputs[2])
nm = nt.nodes.new("ShaderNodeNormalMap"); nm.space = "OBJECT"; nt.links.new(com.outputs[0], nm.inputs["Color"]); nt.links.new(nm.outputs[0], bsdf.inputs["Normal"])
rough = nt.nodes.new("ShaderNodeMapRange"); nt.links.new(nrm.outputs[1], rough.inputs[0]); rough.inputs[1].default_value = .4; rough.inputs[2].default_value = 1
rough.inputs[3].default_value = .85; rough.inputs[4].default_value = .25; nt.links.new(rough.outputs[0], bsdf.inputs["Roughness"])

for i in (-1, 0, 1):
    o = seat.build("Chair%d" % i, style, 2); o.data.materials.append(mat); o.location.x = i * seat.PITCH
end = seat.build("End", style, 2, True); end.data.materials.append(mat); end.location.x = 1.5 * seat.PITCH
far = seat.build("Far", style, 1); far.data.materials.append(mat); far.location = (3.2, 0, 0)

floor = bpy.data.meshes.new("Floor"); floor.from_pydata([(-6, -6, 0), (6, -6, 0), (6, 6, 0), (-6, 6, 0)], [], [(0, 1, 2, 3)])
fo = bpy.data.objects.new("Floor", floor); scene.collection.objects.link(fo)
fm = bpy.data.materials.new("F"); fm.use_nodes = True; fm.node_tree.nodes["Principled BSDF"].inputs["Base Color"].default_value = (.05, .05, .055, 1); floor.materials.append(fm)

def area(loc, target, watts, size, colour):
    l = bpy.data.lights.new("L", "AREA"); l.energy = watts; l.size = size; l.color = colour
    o = bpy.data.objects.new("L", l); o.location = loc
    o.rotation_euler = (Vector(target) - Vector(loc)).to_track_quat("-Z", "Y").to_euler(); scene.collection.objects.link(o)
area((1.5, 2.5, 4.2), (0, 0, .5), 260, 1.6, (1, .82, .62)); area((-2.5, -1.5, 4), (0, 0, .5), 120, 1.6, (1, .82, .62)); area((0, 9, 3), (0, 0, 1), 220, 6, (.75, .85, 1))
scene.world = bpy.data.worlds.new("W"); scene.world.use_nodes = True; scene.world.node_tree.nodes["Background"].inputs[0].default_value = (.02, .02, .022, 1)

cam = bpy.data.cameras.new("C"); co = bpy.data.objects.new("C", cam); scene.collection.objects.link(co); scene.camera = co
eye = Vector((0, .20, 1.12))
views = {"front": ((1.1, 2.0, 1.25), (0, 0, .55), 50), "side": ((-2.0, 1.1, 1.0), (-.2, 0, .5), 45), "rear": ((-.6, -1.7, 1.75), (0, -.2, .7), 45),
         "lap": (eye, (0, .62, .25), 75), "arm": (eye + Vector((0, .1, 0)), (-.42, .32, .62), 50), "neighbour": (eye, (1.2, .15, .62), 70),
         "gap": ((-1.0, -1.0, 1.65), (-.25, -.15, .6), 38),
         "top": ((0.35, .95, 1.35), (0, -.12, .75), 40), "far": ((3.6, 3.2, 1.6), (3.1, 0, .5), 32)}
os.makedirs(out, exist_ok=True)
for name, (loc, target, fov) in views.items():
    if wanted and name not in wanted: continue
    co.location = loc; co.rotation_euler = (Vector(target) - Vector(loc)).to_track_quat("-Z", "Y").to_euler()
    cam.angle = math.radians(fov); cam.clip_start = .02
    scene.render.filepath = os.path.abspath(os.path.join(out, name + ".png")); bpy.ops.render.render(write_still=True)
