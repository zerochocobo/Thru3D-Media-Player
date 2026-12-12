"""Offline vertex light for the observatory. No runtime lights or shadow maps."""
import bpy
import numpy as np


def bake_proxy(objects):
    """Pay Cycles scene setup twice, not twice for every interactive surface.
    Concatenate faces without welding or reordering corners. Keep the original
    materials for indirect light and the original smooth/flat shading."""
    verts, faces, smooth, slots = [], [], [], []
    data = bpy.data.meshes.new("Irradiance receiver")
    for slot, obj in enumerate(objects):
        obj.select_set(False)
        obj.hide_render = True
        source, matrix, offset = obj.data, obj.matrix_world, len(verts)
        data.materials.append(source.materials[0])
        verts.extend(matrix @ v.co for v in source.vertices)
        for poly in source.polygons:
            faces.append([i + offset for i in poly.vertices])
            smooth.append(poly.use_smooth)
            slots.append(slot)
    data.from_pydata(verts, [], faces)
    data.polygons.foreach_set("material_index", np.asarray(slots, np.int32))
    data.polygons.foreach_set("use_smooth", np.asarray(smooth, bool))
    data.update()
    obj = bpy.data.objects.new("Irradiance receiver", data)
    bpy.context.scene.collection.objects.link(obj)
    obj.select_set(True)
    bpy.context.view_layer.objects.active = obj
    return obj


def distribute(proxy, objects):
    for name in ("Baked light", "Baked light back"):
        data = np.empty(len(proxy.data.loops)*4, np.float32)
        proxy.data.color_attributes[name].data.foreach_get("color", data)
        start = 0
        for obj in objects:
            obj.hide_render = False
            target = obj.data.color_attributes.new(name, "FLOAT_COLOR", "CORNER")
            end = start + len(target.data)*4
            target.data.foreach_set("color", data[start:end])
            start = end
        assert start == len(data)
    bpy.data.objects.remove(proxy, do_unlink=True)


def paint(name, positions, shade):
    x,y,z = positions.T
    if name.startswith("Lamp honey"):
        # Backlit mica between the dark top and bottom castings.
        if x.min() > 3.7 and z.max() < 1: return shade
        middle = np.array([3.10, 3.86, 3.15, 2.47, 3.28, 4.02, 3.95, 2.2, 2.958])
        center = np.array([[-4.10,-1.86],[3.50,5.207],[-4.01,4.19],[-4.02,-.54],
                           [4.074,1.24],[4.074,2.94],[4.074,4.53],[4.074,-.57],[-4.012,2.867]])
        d = (np.abs(x[:,None])-np.abs(center[None,:,0]))**2 + (y[:,None]-center[None,:,1])**2
        h = z-middle[d.argmin(axis=1)]
        core = np.exp(-56*h*h)[:,None]
        return np.array([.91,.39,.105])+core*np.array([.09,.41,.36])
    if name.startswith(("Tincture","Elixir","Candle heart","Backlit dial")):
        return shade
    if name.startswith("Burnished gilt"):
        # Protect the inlay from the hot lantern light. Let cool skylight into
        # upward facing brass and let the room's shaded side stay bronze.
        return np.power(shade,.72)*np.array([.66,.74,.92]) + [.033,.026,.024]
    if name.startswith(("Walnut joinery","Smoked oak","Radial oak")):
        stain = np.power(shade,.69)*np.array([1.,1.05,1.22])+[.048,.066,.085]
        if name.startswith("Radial oak"):
            pool = np.exp(-.44*x*x-.28*(y-3.6)**2)
            stain += pool[:,None]*[.045,.112,.23]
            stain *= (1.-.61*np.clip((np.abs(x)-3.22)*1.3,0,1))[:,None]
        return stain
    # Recover lacquer and leather in the shadows of the upper shelves.
    return np.power(shade,.67)*[.88,.98,1.03]+[.018,.025,.045]
