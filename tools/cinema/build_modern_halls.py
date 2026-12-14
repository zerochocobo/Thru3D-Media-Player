"""Bake the folded-wall Scope auditorium and timber Studio screening room.

From the project root, run each room in its own Blender process:
    blender --background --factory-startup --python-exit-code 1 --python tools/cinema/build_modern_halls.py -- scope_cinema --install
    blender --background --factory-startup --python-exit-code 1 --python tools/cinema/build_modern_halls.py -- studio_cinema --install

Inputs are the production seat model, scanned materials and the selected room's
manifest. Omit --install to preview in build/modern-cinema/<name> only.
Only the model and three lighting maps are installed. The standalone GLB
is kept in build/ and the app model references the shared architectural
scans in grand_cinema and the shared surround grille. Cycles bakes all architecture, upholstery and
three independent screen contributions.
speakers.json in the same build directory records the actual grille centres.
"""

import argparse
import json
import math
import sys
import time
from pathlib import Path

import bpy
import numpy as np
from mathutils import Vector

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import build_full_lighting as full
import build_hall as hall
import build_sample as study
import seat_model as seats
from modern_glb import install_model
from light_atlas import install_light_maps
import speaker_grille

ROOT = HERE.parents[1]
OUTPUT = ROOT / 'build' / 'modern-cinema'
ENVIRONMENTS = ROOT / 'app' / 'godot' / 'environments'


def finish(material, rgb):
    """Dye the original scan using its luminance and preserve seams and stitching."""
    tree = material.node_tree
    socket = tree.nodes['Principled BSDF'].inputs['Base Color']
    luminance = tree.nodes.new('ShaderNodeRGBToBW')
    tree.links.new(socket.links[0].from_socket, luminance.inputs[0])
    dye = tree.nodes.new('ShaderNodeVectorMath')
    dye.operation = 'SCALE'
    dye.inputs[0].default_value = rgb
    tree.links.new(luminance.outputs[0], dye.inputs[3])
    tree.links.new(dye.outputs[0], socket)


def upholstery(zone, dye):
    """Bake the grain, piping and broad reflected ceiling into the shared atlas."""
    material = study.scan('leather', 0.46)
    if zone == seats.FABRIC:
        full.tailored(material)
    finish(material, dye)
    tree = material.node_tree
    socket = tree.nodes['Principled BSDF'].inputs['Base Color']
    colour = socket.links[0].from_socket
    pos = tree.nodes.new('ShaderNodeSeparateXYZ')
    tree.links.new(tree.nodes.new('ShaderNodeTexCoord').outputs['Object'], pos.inputs[0])
    z = pos.outputs['Z']
    if zone == seats.PAD:
        # Rolled welt below the top of the leather-wrapped console.
        z_seam, z_roll = 0.646, 0.655
    else:
        z_seam = 0.852 + seats.HEADREST_LIFT
        z_roll = z_seam + 0.007
        # Soft highlights on the rolled shoulders. This stays proportional to
        # the same house and film lighting, including a completely black frame.
        normal = tree.nodes.new('ShaderNodeSeparateXYZ')
        tree.links.new(tree.nodes.new('ShaderNodeNewGeometry').outputs['Normal'], normal.inputs[0])
        bevel = seats._band(tree, normal.outputs['Z'], 0.62, 0.04, 0.43)
        colour = seats._mix(tree, bevel, colour, seats._scale_col(tree, colour, 2.4))
    for centre, factor in [(z_seam, 0.36), (z_roll, 1.85)]:
        line = seats._band(tree, z, centre, 0.0014, 0.002)
        colour = seats._mix(tree, line, colour, seats._scale_col(tree, colour, factor))
    tree.links.new(colour, socket)
    return material


def materials(scope):
    chair, walls = full.setup_materials()
    # This builder runs once per room in a fresh Blender process. Tuck the
    # standard into both console LODs (their undersides are at 600 / 612 mm)
    # and give the cup a wider, recessed satin metal lip, at the same face count.
    seats.LEG_RINGS[-1] = (0.620, -0.303, 0.300, 0.090)
    seats.CUP_R = 0.041
    seats.CUP_RIM_Z = seats.ARM_TOP_Z - 0.004
    dye = (1.37, 1.46, 1.57) if scope else (1.62, 1.55, 1.49)
    for part in [seats.FABRIC, seats.SHELL, seats.PAD]:
        chair[part] = upholstery(part, dye)
    chair[seats.METAL] = hall._principled('CupLip', (0.145, 0.15, 0.155), 0.36)
    return chair, walls


def leather_bounce(mesh):
    """Retain soft reflected light above the headrest seam on the dark side.

    Cycles bakes diffuse irradiance only. Approximate the leather's broader
    reflection with a small fraction of the local illuminated face per strip.
    This folds into the existing three vertex weights, never the idle level.
    """
    points = np.empty((len(mesh.vertices), 3), dtype=np.float32)
    mesh.vertices.foreach_get('co', points.ravel())
    z = points[:, 2]
    shoulder = np.clip((z - 0.92) / 0.21, 0, 1) ** 2
    for zone in range(full.SCREEN_ZONES):
        data = mesh.color_attributes['Irradiance_zone%d' % zone].data
        values = np.empty((len(data), 4), dtype=np.float32)
        data.foreach_get('color', values.ravel())
        rgb = values[:, :3]
        bounce = np.percentile(rgb[z > 0.92], 95, axis=0) * 0.09
        rgb += shoulder[:, None] * bounce
        data.foreach_set('color', values.ravel())


def cycles(samples):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    hall.setup_cycles(samples)
    scene = bpy.context.scene
    scene.cycles.seed = 47
    scene.cycles.max_bounces = 5
    scene.cycles.diffuse_bounces = 3
    scene.cycles.glossy_bounces = 1
    scene.view_settings.view_transform = 'Standard'
    scene.view_settings.look = 'None'
    scene.view_settings.exposure = 0
    scene.view_settings.gamma = 1
    bpy.context.preferences.filepaths.save_version = 0
    return scene


def bake_tailoring(chair):
    source = full.chair_source('SeatSource', 0, chair)
    path = full.bake_albedo(source)
    bpy.data.objects.remove(source, do_unlink=True)
    for material in chair:
        for node in list(material.node_tree.nodes):
            if node.type == 'TEX_IMAGE' and node.image and node.image.name == 'SharedChairAlbedo':
                material.node_tree.nodes.remove(node)
    print('MODERN_UPHOLSTERY', path, flush=True)
    return path


class Modern(hall.Hall):
    def __init__(self, manifest):
        super().__init__(manifest)
        self.scope = manifest['id'] == 'scope_cinema'
        self.speakers = []
        self.mounts = []
        self.port_y = self.top + (3.15 if self.scope else 2.72)
        hall.BOOTH_PORT_X = 0.86 if self.scope else 0.68
        # The placement of the emitters changes, but each family still uses
        # one shared draw and the production on/off and film shaders.
        code = (0.14, 0.60, 1.0) if self.scope else (1.0, 0.59, 0.23)
        white = (0.58, 0.84, 1.0) if self.scope else (1.0, 0.82, 0.51)
        hall.GLOWS.update(
            Sconce=(code, 7.5, code),
            Star=(white, 5.0, white),
            StageGlow=(code, 3.2, code),
            StepLed=(white, 6.0, white),
            RowLetter=(white, 2.0, white),
        )
        # Screen zone flux scales with the emitting area.
        full.SCREEN_ZONE_WATTS = 14500 / 3 * (self.screen_w * self.screen_h) / (32 * 32 / 1.43)
        self.finish = {
            'Fabric': (0.45, 0.70, 0.95) if self.scope else (0.83, 0.79, 0.61),
            'FabricDeep': (0.27, 0.42, 0.75) if self.scope else (0.40, 0.34, 0.31),
            'Cloud': (0.8, 0.92, 1.0) if self.scope else (1.0, 0.92, 0.82),
            'Wood': (0.28, 0.46, 0.78) if self.scope else (1.0, 0.98, 0.85),
            'Metal': (0.42, 0.53, 0.66) if self.scope else (0.62, 0.41, 0.24),
            'Carpet': (0.42, 0.58, 0.85) if self.scope else (0.65, 0.57, 0.52),
            'Tread': (0.45, 0.57, 0.80) if self.scope else (0.75, 0.62, 0.5),
            'Riser': (0.38, 0.55, 0.78) if self.scope else (0.55, 0.5, 0.45),
        }

    def speaker(self, key, mount, normal, target):
        # Read the front face back from the actual cabinet so the future
        # spatial mix and the grille share exactly the same acoustic origin.
        self.surround_speaker(mount, normal, target)
        self.mounts.append((hall.G(*mount), hall.G(*normal)))
        index = self.hall.mats.index('Speaker')
        face = next(f for f, m in zip(reversed(self.hall.faces), reversed(self.hall.face_mats)) if m == index)
        centre = sum((self.hall.verts[i] for i in face), Vector()) / len(face)
        position = [centre.x, centre.z, -centre.y]
        self.speakers.append(dict(id=key, position=[round(v, 5) for v in position], target=list(target)))

    def fit_mounts(self, mesh):
        # Keep the grille aligned to the listener. The bracket begins at
        # the clearance plane of the acoustic folds. Stretch its outer ring
        # through the air gap to the slab, without adding a second draw.
        for mount, normal in self.mounts:
            width = next(i for i in range(3) if abs(normal[i]) > 0.5)
            edge = (self.W, self.back, self.H)[width]
            ring = [v for v in mesh.vertices if abs((v.co - mount).length - 0.035) < 1e-4]
            assert len(ring) == 6, (mount, len(ring))
            for vertex in ring:
                vertex.co[width] = -normal[width] * (edge + 0.015)
        mesh.update()

    def arrays(self):
        w = self.W
        for sign, side in [(-1, 'L'), (1, 'R')]:
            for i, row in enumerate(range(1, self.rows + 1, 2)):
                ear = min((s for s in self.m['seats'] if s['row'] == row), key=lambda s: s['eye_position'][0] * sign)[
                    'eye_position'
                ]
                y = row * self.riser + (3.14 if self.scope else 2.68)
                self.speaker('side_%s%d' % (side, i + 1), (sign * (w - 0.40), y, ear[2]), (-sign, 0, 0), ear)
            x = sign * (5.4 if self.scope else 2.7)
            s = min(self.m['seats'], key=lambda s: (s['row'], abs(s['eye_position'][0] - x)))
            self.speaker('rear_' + side, (x, self.port_y, self.back - 0.26), (0, 0, -1), s['eye_position'])
            # Overheads run through slots between suspended panels. Aim a
            # little across the room so the cabinet does not point vertically.
            for i, row in enumerate([1, 4, 7] if self.scope else [1, 4]):
                ear = next(s for s in self.m['seats'] if s['row'] == row and s['column'] == (self.d['seats_per_row'] + 1) // 2)[
                    'eye_position'
                ]
                x = sign * (3.9 if self.scope else 2.15)
                self.speaker('top_%s%d' % (side, i + 1), (x, self.H - 0.67, ear[2]), (0, -1, 0), (0.45 * x, ear[1], ear[2]))

    def build_rails(self):
        # Both compact floor plans have a single continuous stair per side.
        pass

    def build_drapes(self):
        # A shadow reveal, with deep black returns and a flush dark frame.
        # No bright trim around the picture when the house is dark.
        h, f = self.hall, self.fix
        e, z = self.screen_w * 0.5, self.screen_z
        for side in (-1.0, 1.0):
            a, b = sorted([side * (e + 0.025), side * self.W])
            h.box((a, 0, z - 0.06), (b, self.H, z), 'Speaker', faces='+x-x+z')
            wings = 6 if self.scope else 9
            for j in range(wings):
                x = side * (e + 0.31 + j * (self.W - e - 0.4) / wings)
                depth = 0.08 + 0.022 * j
                h.box(
                    (x - 0.036, self.screen_bottom, z),
                    (x + 0.036, self.H - 0.4, z + depth),
                    'Velvet' if self.scope else 'Door',
                    faces='+x-x+z-y+y',
                )
        h.box((-e, self.screen_top + 0.025, z - 0.06), (e, self.H, z), 'Speaker', faces='+z-y')
        if self.scope:
            for x in (-1, 1):
                for j in range(3):
                    a, b = sorted([x * (e - 0.22 - 0.72 * j), x * (e - 0.82 - 0.72 * j)])
                    y = self.screen_top + 0.72
                    f.quad_facing(
                        (a, y, z + 0.03),
                        (b, y, z + 0.03),
                        (b, y + 0.025, z + 0.03),
                        (a, y + 0.025, z + 0.03),
                        'Star',
                        (0, 0, 1),
                    )

    def build_rear(self):
        h, f = self.hall, self.fix
        y0, z, w = self.top, self.back, self.W
        half = 1.78 if self.scope else 1.48
        low, high = self.port_y - 0.54, self.port_y + 0.54
        niche = z + hall.BOOTH_DEPTH
        for xa, xb, ya, yb in [
            (-w, -half, y0, self.H),
            (half, w, y0, self.H),
            (-half, half, y0, low),
            (-half, half, high, self.H),
        ]:
            h.quad_facing((xa, ya, z), (xb, ya, z), (xb, yb, z), (xa, yb, z), 'FabricDeep', (0, 0, -1))
        h.quad_facing((-half, low, niche), (half, low, niche), (half, high, niche), (-half, high, niche), 'Reveal', (0, 0, -1))
        for y, normal in [(low, 1), (high, -1)]:
            h.quad_facing((-half, y, z), (half, y, z), (half, y, niche), (-half, y, niche), 'Metal', (0, normal, 0))
        for side in (-1, 1):
            x = side * half
            h.quad_facing((x, low, z), (x, high, z), (x, high, niche), (x, low, niche), 'Reveal', (-side, 0, 0))
            self.port(side * hall.BOOTH_PORT_X, self.port_y, 0.74, 0.54, niche, True)
            xc = side * (w - 1.72)
            self.double_door(lambda u, y, d: (u, y, z - d), xc, 1.80, y0, 0.12)
            f.quad_facing(
                (xc - 0.22, y0 + 2.8, z - 0.04),
                (xc + 0.22, y0 + 2.8, z - 0.04),
                (xc + 0.22, y0 + 3, z - 0.04),
                (xc - 0.22, y0 + 3, z - 0.04),
                'Exit',
                (0, 0, -1),
            )
            self.exit_mark(lambda a, b: (xc + side * (0.22 - a), y0 + 2.8 + b, z - 0.055), (0, 0, -1))
            # Alternating depths cast real shadows on the rear absorption bed.
            span = abs(xc) - 1.2 - half
            count = 24 if self.scope else 10
            for i in range(count):
                x = side * (half + span * (i + 0.5) / count)
                r = span / count * 0.35
                depth = 0.065 + 0.022 * (i * i % 13 if self.scope else i * i % 7)
                h.box(
                    (x - r, y0 + 0.25, z - depth),
                    (x + r, self.H - 0.3, z),
                    'Cloud' if self.scope else 'Wood',
                    faces='+x-x-z+y-y',
                )
        self.port(0, self.port_y, 0.36, 0.26, niche, False)
        # A staggered skyline diffuser above the rear aisle, below the ports.
        width = half * 2 / 15
        for col in range(15):
            x = (col - 7) * width
            for row in range(6):
                y = y0 + 0.42 + row * width
                d = 0.045 + 0.026 * ((col * col + row * row) % 7)
                h.box(
                    (x - width * 0.46, y, z - d),
                    (x + width * 0.46, y + width * 0.92, z),
                    'Fabric' if self.scope else 'Wood',
                    faces='+x-x-z+y-y',
                )

    def build_walls(self):
        h, f = self.hall, self.fix
        w = self.W
        door = 1.4 if self.scope else -1.26
        for side in [-1, 1]:
            n = (-side, 0, 0)
            wall = side * w
            h.quad_facing(
                (wall, -0.1, self.screen_z - 0.2),
                (wall, -0.1, self.back),
                (wall, self.H, self.back),
                (wall, self.H, self.screen_z - 0.2),
                'Reveal',
                n,
            )
            # Reuse the tested leaf, push-bar and pictogram mesh at the local landing.
            start = [(builder, len(builder.verts)) for builder in [h, f]]
            self.build_side_door(side)
            for builder, index in start:
                for v in builder.verts[index:]:
                    v.y -= door - 1.4
            start_z = door + 1.27
            for z0, z1 in [(self.screen_z, door - 1.27), (start_z, self.back)]:
                count = max(1, round((z1 - z0) / 0.8))
                length = (z1 - z0) / count
                for i in range(count):
                    a = z0 + i * length
                    b = a + length - 0.009
                    ya, yb = self.floor_line(a), self.floor_line(b)
                    x = side * (w - 0.095)
                    h.quad_facing((x, ya - 0.18, a), (x, yb - 0.18, b), (x, yb + 0.93, b), (x, ya + 0.93, a), 'Wood', n)
                    for y1, y2, d, key in [(0.92, 0.98, 0.12, 'Metal'), (1.02, 1.08, 0.14, 'Wood')]:
                        x = side * (w - d)
                        h.quad_facing((x, ya + y1, a), (x, yb + y1, b), (x, yb + y2, b), (x, ya + y2, a), key, n)
            # Above the front doors are the first bass traps. The deep folds
            # on the other side of the door follow the seating rake.
            x = side * (w - 0.09)
            h.quad_facing(
                (x, 3.18, self.screen_z),
                (x, 3.18, start_z),
                (x, self.H - 0.4, start_z),
                (x, self.H - 0.4, self.screen_z),
                'FabricDeep',
                n,
            )
            if self.scope:
                for a, b, bottom, count in [
                    (self.screen_z + 0.12, start_z - 0.05, 3.33, 3),
                    (start_z, self.back - 0.12, 1.23, 9),
                ]:
                    unit = (b - a) / count
                    for i in range(count):
                        left = a + i * unit
                        right = left + unit
                        self.prism(side, left + 0.03, right - 0.03, bottom, i)
                for i in range(8):
                    x = side * (w - 0.25)
                    z = self.screen_z + 0.16 + i * 0.36
                    h.box((x - 0.06, 1.2, z), (x + 0.06, 3.12, z + 0.15), 'Fabric')
            else:
                for a, b, bottom, count in [
                    (self.screen_z + 0.05, start_z - 0.05, 3.24, 21),
                    (start_z, self.back - 0.12, 1.22, 67),
                ]:
                    pitch = (b - a) / count
                    for i in range(count):
                        z = a + (i + 0.5) * pitch
                        height = self.floor_line(z) + bottom
                        wave = 0.5 + 0.5 * math.cos(z * 1.52)
                        crest = height + (0.5 + 0.53 * wave) * (self.H - 0.68 - height) * 0.86
                        # A skyline of staggered slotted oak fins on a fabric bed.
                        depth = 0.14 + 0.018 * (i * i % 7) + 0.095 * wave
                        x1, x2 = sorted((side * (w - 0.056), side * (w - depth)))
                        r = pitch * 0.32
                        h.box((x1, height, z - r), (x2, crest, z + r), 'Wood', faces='+y-y+z-z' + ('-x' if side > 0 else '+x'))
                        h.box(
                            (x1, crest + 0.075, z - r),
                            (x2, self.H - 0.42, z + r),
                            'Fabric',
                            faces='+y-y+z-z' + ('-x' if side > 0 else '+x'),
                        )
                        x = side * (w - depth - 0.009)
                        if i % 3 == 0:
                            f.quad_facing(
                                (x, crest - 0.01, z - r),
                                (x, crest - 0.01, z + r),
                                (x, crest + 0.05, z + r),
                                (x, crest + 0.05, z - r),
                                'Sconce',
                                n,
                            )
                for i in range(8):
                    x = side * (w - 0.18)
                    z = self.screen_z + 0.13 + i * 0.159
                    h.box((x - 0.09, 1.2, z), (x + 0.09, 3.14, z + 0.1), 'Wood')
            x = side * (w - 0.22)
            f.quad_facing(
                (x, self.H - 0.27, self.screen_z + 0.4),
                (x, self.H - 0.27, self.back - 0.44),
                (x, self.H - 0.22, self.back - 0.44),
                (x, self.H - 0.22, self.screen_z + 0.4),
                'Sconce',
                n,
            )

    def panel_face(self, points, key, normal):
        a, b, c = points
        if (b - a).cross(c - a).dot(Vector(normal)) < 0:
            b, c = c, b
        self.hall.poly([a, b, c], key)

    def prism(self, side, a, b, bottom, bay):
        """Split a bay into four bands of folded textile. Each triangular face
        and alternating bevel is real geometry, including the returns at the ends."""
        h, f = self.hall, self.fix
        w = self.W
        normal = (-side, 0, 0)

        def pt(z, t, d):
            base = self.floor_line(z) + bottom
            return Vector((side * (w - d), base + t * (self.H - 0.42 - base), z))

        bands = 4
        for j in range(bands):
            t0, t1 = j / bands + 0.006, (j + 1) / bands - 0.006
            peak = (bay + j) % 2 == 0
            corners = [pt(a, t0, 0.088), pt(b, t0, 0.088), pt(b, t1, 0.088), pt(a, t1, 0.088)]
            apex = pt(a + (b - a) * (0.68 if peak else 0.32), (t0 + t1) / 2, 0.39 if peak else 0.31)
            for k in range(4):
                p, q = corners[k], corners[(k + 1) % 4]
                cloth = 'FabricDeep' if (peak and k == 1) or (not peak and k == 3) else 'Fabric'
                self.panel_face([p, q, apex], cloth, normal)
                delta = Vector((side * 0.068, 0, 0))
                outward = (p + q) * 0.5 - apex
                outward.x = 0
                h.quad_facing(p, q, q + delta, p + delta, 'Metal', outward)
            # Narrow light grazes the fold without crossing the surround speaker.
            if j >= 2 and bay % 2 == 0:
                p = corners[0 if peak else 3].lerp(apex, 0.04)
                q = apex.lerp(p, 0.08)
                thick = Vector((0, 0.026, 0))
                d = Vector((-side * 0.019, 0, 0))
                f.quad_facing(p + d - thick, q + d - thick, q + d + thick, p + d + thick, 'Sconce', normal)

    def cloud(self, poly, level, material):
        # A suspended absorber with a reveal and a separate perimeter facing.
        h, f = self.hall, self.fix
        centre = sum([Vector((x, level, z)) for x, z in poly], Vector()) / len(poly)
        ring = [Vector((x, level, z)) for x, z in poly]
        for a, b in zip(ring, ring[1:] + ring[:1]):
            outward = (a + b) * 0.5 - centre
            self.panel_face([a, b, centre], material, (0, -1, 0))
            h.quad_facing(a, b, b + Vector((0, 0.18, 0)), a + Vector((0, 0.18, 0)), 'FabricDeep', outward)
            if not self.scope:
                top, low = Vector((0, 0.056, 0)), Vector((0, 0.02, 0))
                # Adjacent sides must share the same offset at a junction.
                p = a + (a - centre).normalized() * 0.01
                q = b + (b - centre).normalized() * 0.01
                f.quad_facing(p + low, q + low, q + top, p + top, 'Star', outward)
        for edge in (ring[0], ring[len(poly) // 2]):
            a = edge.lerp(centre, 0.32)
            h.tube(a + Vector((0, 0.01, 0)), (a.x, self.H, a.z), 0.011, 'Metal', segments=5)

    def build_ceiling(self):
        w, ht = self.W, self.H
        h, f = self.hall, self.fix
        h.quad_facing(
            (-w, ht, self.screen_z - 0.16),
            (w, ht, self.screen_z - 0.16),
            (w, ht, self.back),
            (-w, ht, self.back),
            'Ceiling',
            (0, -1, 0),
        )
        if self.scope:
            # Swept, clipped corner rafts in three runs. The cabinets have
            # their own continuous black service lanes between rafts.
            for i in range(9):
                z = -2.16 + i * 2.73
                y = ht - (0.44 if i % 2 == 0 else 0.60)
                for a, b in [(-w + 0.68, -4.58), (-3.21, 3.21), (4.58, w - 0.68)]:
                    mid = (a + b) * 0.5
                    d = 0.60 if abs(mid) > 0.01 else 1.04
                    self.cloud(
                        [
                            (a, z - 0.76),
                            (a + 0.5, z - 1.19),
                            (b - d, z - 1.19),
                            (b, z - 0.68),
                            (b, z + 0.87),
                            (b - 0.42, z + 1.19),
                            (a + d, z + 1.19),
                            (a, z + 0.64),
                        ],
                        y,
                        'Cloud',
                    )
                    # Linear pin lighting, concentrated at the edges of each raft.
                    for p, q in [(a + 0.52, mid - 0.41), (mid + 0.41, b - 0.52)]:
                        f.quad_facing(
                            (p, y - 0.022, z + 0.67),
                            (q, y - 0.022, z + 0.67),
                            (q, y - 0.022, z + 0.715),
                            (p, y - 0.022, z + 0.715),
                            'Star',
                            (0, -1, 0),
                        )
        else:
            # Oak cross battens, textile ellipses, and warm perimeter slots.
            for i in range(43):
                z = self.screen_z + 0.24 + i * 0.362
                d = 0.1 + 0.05 * (1 + math.cos(i * 0.64))
                h.box((-w + 0.36, ht - d, z - 0.05), (w - 0.36, ht, z + 0.05), 'Wood', faces='-y+z-z')
            for i in range(5):
                z = -2.03 + i * 3.06
                for x in (-3.96, 0, 3.96):
                    y = ht - (0.58 if x else 0.47)
                    self.cloud(
                        [(x + 1.37 * math.cos(j * math.tau / 20), z + 1.24 * math.sin(j * math.tau / 20)) for j in range(20)],
                        y,
                        'Cloud',
                    )
        self.arrays()

    def illuminate(self):
        width = self.screen_w / full.SCREEN_ZONES
        for i in range(full.SCREEN_ZONES):
            x = -self.screen_w * 0.5 + (i + 0.5) * width
            light = study.area(
                'ScreenZone%d' % i,
                (x, self.screen_y, self.screen_z + 0.1),
                (x, self.screen_y, self.screen_z + 20),
                0,
                width,
                (1, 1, 1),
                self.screen_h,
            )
            light['screen_zone'] = i

        def light(p, d, watts, size, rgb, depth):
            obj = study.area('House', p, d, watts, size, rgb, depth)
            obj['house_watts'] = watts

        for i in range(5 if self.scope else 3):
            z = 0.6 + i * (4.65 if self.scope else 4.83)
            floor = self.floor_line(z)
            y = min(self.H - 1.7, floor + 5.2)
            for x in (-self.W * 0.65, 0, self.W * 0.65):
                light(
                    (x, y, z),
                    (x, floor, z),
                    930 if self.scope else 430,
                    3.5,
                    (0.88, 0.92, 1.0) if self.scope else (1.0, 0.78, 0.55),
                    3.6,
                )
            for side in (-1, 1):
                w = self.W
                light(
                    (side * (w - 1.02), self.H - 1.12, z),
                    (side * (w - 0.18), floor + 1.4, z),
                    390 if self.scope else 230,
                    1.2,
                    (0.1, 0.48, 1.0) if self.scope else (1.0, 0.64, 0.30),
                    2.9,
                )
                light(
                    (side * (w - 1.42), floor + 1.47, z),
                    (side * (w - 0.07), floor + 3.4, z),
                    168 if self.scope else 125,
                    0.58,
                    (0.12, 0.54, 1.0) if self.scope else (1.0, 0.4, 0.11),
                    1.8,
                )
        for z in (4.0, self.back - 3.6):
            light(
                (0, self.H - 2.2, z),
                (0, self.H, z),
                540 if self.scope else 220,
                2.7,
                (0.37, 0.69, 1.0) if self.scope else (1.0, 0.68, 0.42),
                3.6,
            )


def build(args):
    start = time.time()
    src = ENVIRONMENTS / args.name
    full.OUT = OUTPUT / args.name
    full.OUT.mkdir(parents=True, exist_ok=True)
    manifest = json.loads((src / 'manifest.json').read_text(encoding='utf-8-sig'))
    scene = cycles(64)
    room = Modern(manifest)
    chair, walls = materials(room.scope)
    albedo = full.OUT / 'seat_albedo.png'
    if not args.reuse_albedo:
        albedo = bake_tailoring(chair)
    assert albedo.is_file()
    scene.cycles.samples = args.samples
    room.build()
    solids = room.hall.to_object(walls)
    fixtures = room.fix.to_object(
        {
            **{k: hall._emitter(k, c, e) for k, (c, e, _) in hall.GLOWS.items()},
            **{k: hall._principled(k, c, 1) for k, c in hall.FIXED.items()},
        }
    )
    full.verify_safety_diffusers(solids, fixtures)
    (full.OUT / 'speakers.json').write_text(json.dumps(room.speakers, indent=2))
    hall.SEAT_PITCH = manifest['design']['seat_pitch']
    levels = []
    for lod, suffix in [(0, 'near'), (1, 'far')]:
        source = full.chair_source('SeatSource', lod, chair)
        end = full.chair_source('EndSource', lod, chair, True)
        levels.append(hall.build_seat_chunks(manifest, source, end, suffix))
        bpy.data.objects.remove(source, do_unlink=True)
        bpy.data.objects.remove(end, do_unlink=True)
    near, far = levels
    room.illuminate()
    full.unwrap_hall(solids)
    print('MODERN_GEOMETRY', len(solids.data.polygons), 'faces', time.time() - start, flush=True)
    for mode in ['on', 'off']:
        full.lighting(room, mode)
        for obj in near:
            obj.hide_render = False
        for obj in far:
            obj.hide_render = True
        full.bake_hall(solids, args.atlas, mode)
        full.bake_chairs(near, far, mode)
        full.bake_chairs(far, near, mode)
    full.bake_screen_zones(solids, near, far, args.atlas // 2)
    image = bpy.data.images.load(str(albedo), check_existing=False)
    image.pack()
    material = hall.unlit_material('SeatDual', image=image, uv=seats.UV_NAME, color_attribute='DualLight')
    for obj in near + far:
        obj.hide_render = False
        leather_bounce(obj.data)
        full.pack_chair_light(obj)
        obj.data.materials.clear()
        obj.data.materials.append(material)
        for poly in obj.data.polygons:
            poly.material_index = 0
    images = {}
    for i, old in enumerate(solids.data.materials):
        key = old.name.split('.')[0]
        solids.data.materials[i] = hall.hall_export_material(key, images, room.finish.get(key, (1.0, 1.0, 1.0)))
    for i, old in enumerate(fixtures.data.materials):
        key = old.name.split('.')[0]
        fixtures.data.materials[i] = hall.unlit_material(
            key, color=hall.GLOWS[key][2] if key in hall.GLOWS else hall.FIXED[key]
        )
    for obj in list(scene.objects):
        if obj.type == 'LIGHT':
            bpy.data.objects.remove(obj, do_unlink=True)
    bpy.ops.wm.save_as_mainfile(filepath=str(full.OUT / 'export.blend'))
    room.fit_mounts(solids.data)
    full.export_glb(fixtures, image_quality=96)
    names = ['cinema.glb', 'cinema_light.jpg', 'cinema_light_off.jpg', 'cinema_screen_light.jpg']
    result = dict(
        samples=args.samples,
        atlas=args.atlas,
        seconds=time.time() - start,
        triangles=sum(seats.triangle_count(o) for o in [solids, fixtures] + near + far),
        files={n: full.sha(full.OUT / n) for n in names},
    )
    if args.install:
        speaker_grille.bake((src / speaker_grille.URI).resolve())
        install_model(full.OUT / 'cinema.glb', src / 'cinema.glb')
        result['installed_glb'] = full.sha(src / 'cinema.glb')
        install_light_maps(full.OUT, src)
    (full.OUT / 'build.json').write_text(json.dumps(result, indent=2))
    print('MODERN_COMPLETE', args.name, json.dumps(result), flush=True)


if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    parser.add_argument('name', choices=['scope_cinema', 'studio_cinema'])
    parser.add_argument('--samples', type=int, default=96)
    parser.add_argument('--atlas', type=int, default=2048)
    parser.add_argument('--reuse-albedo', action='store_true')
    parser.add_argument('--install', action='store_true', help='Copy final GLB and light maps to the app')
    build(parser.parse_args(sys.argv[sys.argv.index('--') + 1 :]))
