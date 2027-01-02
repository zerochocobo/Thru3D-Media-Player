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
import lounge_seat as seats
import near_chair
import rail_light
from modern_glb import install_model
from light_atlas import install_light_maps, place
import speaker_grille

ROOT = HERE.parents[1]
OUTPUT = ROOT / 'build' / 'modern-cinema'
ENVIRONMENTS = ROOT / 'app' / 'godot' / 'environments'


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


class Modern(hall.Hall):
    # Warm lamps under the capping and along the foot of the walls, in one shared draw.
    lip_lamp = trough = washer_lamp = 'Star'
    shelf = 'FabricDeep'
    step_line = False

    def __init__(self, manifest):
        super().__init__(manifest)
        self.scope = manifest['id'] == 'scope_cinema'
        self.mounts, self.rafts = [], []
        self.port_y = self.top + (3.15 if self.scope else 2.72)
        hall.BOOTH_PORT_X = 0.86 if self.scope else 0.68
        # The placement of the emitters changes, but each family still uses
        # one shared draw and the production on/off and film shaders.
        # Warm 3000 K lamps in both rooms; the scope hall keeps one line of blue
        # along the top of its walls.
        if self.scope: self.washer_lamp = 'Sconce'
        self.speaker_scale = speaker_grille.SCALE[manifest['id']]
        accent = (0.16, 0.42, 1.0) if self.scope else (1.0, 0.62, 0.30)
        warm = (1.0, 0.76, 0.50)
        hall.GLOWS.update(
            Sconce=(accent, 2.6 if self.scope else 4.0, (0.05, 0.20, 0.72) if self.scope else (0.95, 0.60, 0.30)),
            Star=(warm, 7.0, (1.0, 0.78, 0.55)),
        )
        # Screen zone flux scales with the emitting area.
        full.SCREEN_ZONE_WATTS = 14500 / 3 * (self.screen_w * self.screen_h) / (32 * 32 / 1.43)
        self.finish = {
            'Fabric': (0.52, 0.57, 0.64) if self.scope else (0.82, 0.72, 0.62),
            'FabricDeep': (0.34, 0.375, 0.43) if self.scope else (0.42, 0.36, 0.32),
            'Cloud': (0.62, 0.64, 0.67) if self.scope else (0.95, 0.86, 0.76),
            'Wood': (0.42, 0.40, 0.39) if self.scope else (1.0, 0.95, 0.85),
            'Door': (0.42, 0.40, 0.39) if self.scope else (0.9, 0.85, 0.76),
            'Metal': (0.42, 0.45, 0.49) if self.scope else (0.62, 0.41, 0.24),
            'Carpet': (0.46, 0.55, 0.70) if self.scope else (0.68, 0.56, 0.47),
            'Tread': (0.50, 0.60, 0.76) if self.scope else (0.78, 0.64, 0.54),
            'Riser': (0.44, 0.53, 0.67) if self.scope else (0.62, 0.52, 0.44),
        }
        # Everything within this distance of the picture is black, so it cannot
        # light up around the film.
        self.dark_until = self.screen_z + (5.5 if self.scope else 4.6)

    def speaker(self, key, mount, normal, target):
        self.surround_speaker(mount, normal, target, key)
        self.mounts.append((hall.G(*mount), hall.G(*normal)))

    @property
    def washer(self):
        return self.W - 1.02, .78, self.dark_until + .2, self.back - .6

    def wall_washers(self):
        """One continuous lamp housing hung along either wall; the light on the panels is its."""
        x, drop, a, b = self.washer
        for side in (-1.0, 1.0):
            y = lambda z: self.ceiling(z) - drop
            x0, x1 = self.across(side, x - 0.045, x + 0.045)
            corner = lambda px, py, z: (px, y(z) + py, z)
            for (pa, qa), (pb, qb), normal in (((x0, .09), (x0, 0), (-1, 0, 0)), ((x1, 0), (x1, .09), (1, 0, 0)), ((x0, 0), (x1, 0), (0, -1, 0))):
                self.hall.quad_facing(corner(pa, qa, a), corner(pb, qb, a), corner(pb, qb, b), corner(pa, qa, b), 'Stage', normal)
            l0, l1 = side * (x - 0.012), side * (x + 0.030)
            self.fix.quad_facing(corner(l0, -.012, a + .05), corner(l1, -.012, a + .05), corner(l1, -.012, b - .05), corner(l0, -.012, b - .05), self.washer_lamp, (0, -1, 0))
            for i in range(6):
                z = a + (b - a) * (i + .5) / 6
                self.hall.tube((side * x, y(z) + .09, z), (side * x, self.ceiling(z), z), .010, 'Metal', segments=4)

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
                y = self.level(row - 1) + (3.14 if self.scope else 2.68)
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
                    'Velvet',
                    faces='+x-x+z-y+y',
                )
        h.box((-e, self.screen_top + 0.025, z - 0.06), (e, self.H, z), 'Speaker', faces='+z-y')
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
            for a, b, floor in [(self.screen_z, door - 1.27, 0.0), (start_z, self.stair_start, 0.0), (self.stair_end, self.back, self.top)]:
                if b - a > 0.05:
                    self.dado(side, a, b, floor)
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
            above = lambda z: self.wall_base(z) + 0.14
            if self.scope:
                for a, b, base, count in [
                    (self.screen_z + 0.12, start_z - 0.05, lambda z: 3.33, 3),
                    (start_z, self.back - 0.12, above, 9),
                ]:
                    unit = (b - a) / count
                    for i in range(count):
                        left = a + i * unit
                        right = left + unit
                        self.prism(side, left + 0.03, right - 0.03, base, i, right < self.dark_until)
                for i in range(8):
                    x = side * (w - 0.25)
                    z = self.screen_z + 0.16 + i * 0.36
                    h.box((x - 0.06, 1.0, z), (x + 0.06, 3.12, z + 0.15), 'Velvet')
            else:
                for a, b, base, count in [
                    (self.screen_z + 0.05, start_z - 0.05, lambda z: 3.24, 21),
                    (start_z, self.back - 0.12, above, 67),
                ]:
                    pitch = (b - a) / count
                    def crest(z):
                        height = base(z)
                        return height + (0.5 + 0.53 * (0.5 + 0.5 * math.cos(z * 1.52))) * (self.H - 0.68 - height) * 0.86
                    for i in range(count):
                        z = a + (i + 0.5) * pitch
                        height, top = base(z), crest(z)
                        wave = 0.5 + 0.5 * math.cos(z * 1.52)
                        dark = z < self.dark_until
                        # A skyline of staggered slotted oak fins on a fabric bed.
                        depth = 0.14 + 0.018 * (i * i % 7) + 0.095 * wave
                        x1, x2 = sorted((side * (w - 0.056), side * (w - depth)))
                        r = pitch * 0.32
                        inner = '-x' if side > 0 else '+x'
                        h.box((x1, height, z - r), (x2, top, z + r), 'Velvet' if dark else 'Wood', faces='+y-y+z-z' + inner)
                        h.box((x1, top + 0.10, z - r), (x2, self.H - 0.42, z + r), 'Velvet' if dark else 'Fabric', faces='+y-y+z-z' + inner)
                        # One unbroken thread of light follows the crest behind the fins.
                        if not dark:
                            x = side * (w - 0.075)
                            for part in range(4):
                                za, zb = z + pitch * (part / 4 - 0.5), z + pitch * ((part + 1) / 4 - 0.5)
                                ya, yb = crest(za), crest(zb)
                                f.quad_facing((x, ya + 0.035, za), (x, yb + 0.035, zb), (x, yb + 0.065, zb), (x, ya + 0.065, za), 'Sconce', n)
                for i in range(8):
                    x = side * (w - 0.18)
                    z = self.screen_z + 0.13 + i * 0.159
                    h.box((x - 0.09, 1.0, z), (x + 0.09, 3.14, z + 0.1), 'Velvet')
            if self.scope:
                x = side * (w - 0.22)
                y, a, b = self.H - 0.27, self.dark_until, self.back - 0.44
                f.quad_facing((x, y, a), (x, y, b), (x, y + 0.04, b), (x, y + 0.04, a), 'Sconce', n)

    def panel_face(self, points, key, normal):
        a, b, c = points
        if (b - a).cross(c - a).dot(Vector(normal)) < 0:
            b, c = c, b
        self.hall.poly([a, b, c], key)

    def prism(self, side, a, b, floor, bay, dark):
        """Split a bay into four bands of folded textile. Each triangular face
        and alternating bevel is real geometry, including the returns at the ends."""
        h = self.hall
        w = self.W
        normal = (-side, 0, 0)

        def pt(z, t, d):
            base = floor(z)
            return Vector((side * (w - d), base + t * (self.H - 0.42 - base), z))

        bands = 4
        for j in range(bands):
            t0, t1 = j / bands + 0.006, (j + 1) / bands - 0.006
            peak = (bay + j) % 2 == 0
            corners = [pt(a, t0, 0.088), pt(b, t0, 0.088), pt(b, t1, 0.088), pt(a, t1, 0.088)]
            apex = pt(a + (b - a) * (0.68 if peak else 0.32), (t0 + t1) / 2, 0.39 if peak else 0.31)
            for k in range(4):
                p, q = corners[k], corners[(k + 1) % 4]
                cloth = 'Velvet' if dark else ('FabricDeep' if (peak and k == 1) or (not peak and k == 3) else 'Fabric')
                self.panel_face([p, q, apex], cloth, normal)
                delta = Vector((side * 0.068, 0, 0))
                outward = (p + q) * 0.5 - apex
                outward.x = 0
                h.quad_facing(p, q, q + delta, p + delta, 'Velvet' if dark else 'FabricDeep', outward)

    def cloud(self, poly, level, material):
        # A suspended absorber with a reveal and a separate perimeter facing.
        h, f = self.hall, self.fix
        centre = sum([Vector((x, level, z)) for x, z in poly], Vector()) / len(poly)
        ring = [Vector((x, level, z)) for x, z in poly]
        if material != 'Velvet':
            size = [max(p[k] for p in poly) - min(p[k] for p in poly) for k in (0, 1)]
            self.rafts.append((centre.x, centre.z, size[0] * .8, size[1] * .8, level))
        for a, b in zip(ring, ring[1:] + ring[:1]):
            outward = (a + b) * 0.5 - centre
            self.panel_face([a, b, centre], material, (0, -1, 0))
            h.quad_facing(a, b, b + Vector((0, 0.10, 0)), a + Vector((0, 0.10, 0)), material if material == 'Velvet' else 'FabricDeep', outward)
        for edge in (ring[0], ring[len(poly) // 2]):
            a = edge.lerp(centre, 0.32)
            h.tube(a + Vector((0, 0.01, 0)), (a.x, self.H, a.z), 0.011, 'Metal', segments=5)

    def downlight(self, x, y, z):
        down = lambda r, lift: [(x + r * math.cos(k * math.tau / 10), y - lift, z + r * math.sin(k * math.tau / 10)) for k in range(10)]
        self.hall.poly(down(.085, .004), 'Reveal')
        self.fix.poly(down(.055, .008), 'Star')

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
                        'Velvet' if z < self.dark_until else 'Cloud',
                    )
                    # Recessed downlights: a warm lens in a black ring.
                    for x in (a + (b - a) * .28, a + (b - a) * .72):
                        if z > self.dark_until: self.downlight(x, y, z)
        else:
            # Oak cross battens, textile ellipses, and warm perimeter slots.
            for i in range(43):
                z = self.screen_z + 0.24 + i * 0.362
                d = 0.1 + 0.05 * (1 + math.cos(i * 0.64))
                h.box((-w + 0.36, ht - d, z - 0.05), (w - 0.36, ht, z + 0.05), 'Velvet' if z < self.dark_until else 'Wood', faces='-y+z-z')
            for i in range(5):
                z = -2.03 + i * 3.06
                for x in (-3.96, 0, 3.96):
                    y = ht - (0.58 if x else 0.47)
                    self.cloud(
                        [(x + 1.37 * math.cos(j * math.tau / 32), z + 1.24 * math.sin(j * math.tau / 32)) for j in range(32)],
                        y,
                        'Velvet' if z < self.dark_until - 1 else 'Cloud',
                    )
                    if z > self.dark_until - 1:
                        self.downlight(x, y, z)
        self.wall_washers()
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
                light((x, y, z), (x, floor, z), 440 if self.scope else 230, 3.5, (1.0, 0.86, 0.72) if self.scope else (1.0, 0.82, 0.63), 3.6)
        # Down the folds or fins, end to end along the lamp housing that hangs there.
        off_wall, drop, a, b = self.washer
        lengths = 6 if self.scope else 4
        for i in range(lengths):
            z = a + (b - a) * (i + .5) / lengths
            for side in (-1, 1):
                light((side * off_wall, self.H - drop - .05, z), (side * (self.W - .18), self.floor_line(z) + 1.0, z), 300 if self.scope else 210,
                      (b - a) / lengths, (0.90, 0.95, 1.0) if self.scope else (1.0, 0.70, 0.42), .5)
        # A trace over the screen and on the roof before it, or the empty screen hangs in a black hole.
        for x in (-self.W * .45, self.W * .45):
            light((x, self.H - 3.0, self.screen_z + 5.0), (x, self.H - .4, self.screen_z + .5), 260 if self.scope else 130, 3.0, (1.0, 0.84, 0.66), 1.2)
        # The front of the seating and the open floor before it.
        for x in (-self.W * .42, self.W * .42):
            light((x, 4.4 if self.scope else 3.6, self.first_edge - 3.4), (x, .3, self.first_edge), 210 if self.scope else 90, 2.4, (1.0, 0.84, 0.66), .9)
        if self.scope:
            # The accent grazes only the top of the walls.
            for i in range(6):
                z = self.dark_until + 1.6 + i * 3.4
                for side in (-1, 1):
                    light((side * (self.W - .30), self.H - .30, z), (side * (self.W - .12), self.H - 2.6, z), 60, 3.4, (0.16, 0.42, 1.0), .10)
        full.lip_lights(self, (1.0, 0.78, 0.54))
        # Lamps on top of the rafts wash the roof; from below only their glow shows.
        for x, z, width, depth, y in self.rafts:
            light((x, y + 0.14, z), (x, y + 5, z), 22 if self.scope else 30, width, (1.0, 0.78, 0.54), depth)
            # A shielded bounce shows the underside, as in the giant hall.
            felt = study.area('HouseFelt', (x, y - 2.2, z), (x, y, z), 34 * width, width * 1.3, (1.0, 0.82, 0.64), depth * 1.6)
            felt.data.spread = math.radians(110)
            felt['house_watts'] = 34 * width


def look(args, h, manifest, near, far):
    seat = next(s for s in manifest['seats'] if s['id'] == manifest['default_seat'])['eye_position']
    w, side = h.W, (h.platform + h.aisle) / 2
    last = h.level(h.rows - 1) + 1.12
    views = [
        ('seat', seat, (0, h.screen_y, h.screen_z), 85), ('down', seat, (0, seat[1] - 1.1, seat[2] - 1.5), 80),
        ('left', seat, (-w * .55, seat[1] - 1.1, seat[2] - 1), 80), ('behind', seat, (2, seat[1], seat[2] + 5), 85),
        ('front', (w * .25, 1.65, -1.2), (0, last * .55, h.back * .5), 85), ('aisle', (side, h.level(1) + 1.6, h.first_z + 1.6), (side, last, h.back), 80),
        ('rear', (w - 2, h.top + 1.65, h.back - 1.2), (-w * .25, last * .45, h.screen_z), 85), ('ceiling', seat, (0, h.H, seat[2] - 5), 85),
        ('rail', (-side, h.level(3) + 1.5, h.first_z + 3 * h.pitch), (-h.aisle - .1, h.level(2) + .6, h.first_z + 1.2 * h.pitch), 62),
        ('rail_foot', (-side + .2, 1.62, h.stair_start - 1.4), (-h.aisle, 1.0, h.stair_start + 1.0), 62)]
    wanted = [v for v in args.views.split(',') if v]
    full.look(args.look, h, near, far, [v for v in views if not wanted or v[0] in wanted])


def install(src):
    speaker_grille.bake((src / speaker_grille.URI).resolve())
    rail_light.steady(full.OUT / 'cinema.glb')
    install_model(full.OUT / 'cinema.glb', src / 'cinema.glb')
    install_light_maps(full.OUT, src)
    for name in ['cinema_seat_detail.png'] + near_chair.FILES:
        place(full.OUT / name, src / name)
    print('CINEMA_INSTALLED', src, flush=True)


def build(args):
    start = time.time()
    src = ENVIRONMENTS / args.name
    full.OUT = OUTPUT / args.name
    full.OUT.mkdir(parents=True, exist_ok=True)
    if args.install_only:
        return install(src)
    manifest = json.loads((src / 'manifest.json').read_text(encoding='utf-8-sig'))
    full.SCREEN_LIGHT_SCALE = manifest['screen_light_scale']
    scene = cycles(64)
    room = Modern(manifest)
    walls = full.setup_materials(args.name.split('_')[0])
    style = args.name.split('_')[0]
    maps = full.chair_maps(style)
    albedo = full.bake_albedo(style, maps)
    full.install_detail(style, maps, full.OUT / 'cinema_seat_detail.png')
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
    near, far = full.seat_sets(manifest, style, albedo)
    room.illuminate()
    if args.look:
        look(args, room, manifest, near, far)
        return
    coarse = len(near[0].data.vertices) // len([k for k in manifest['seats'] if k['row'] == 1][:hall.SEATS_PER_CHUNK])
    fine = near_chair.NearChair(full, hall, seats, manifest, style, albedo, near, far)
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
        fine.bake(mode)
        if mode == 'on':
            fine.surroundings(full.OUT / 'cinema_surroundings.png')
    full.bake_screen_zones(solids, near, far, args.atlas // 2, fine)
    full.drop_merged()
    fine.export(full.OUT, fine.gains(coarse))
    image = bpy.data.images.load(str(albedo), check_existing=False)
    image.pack()
    material = hall.unlit_material('SeatDual', image=image, uv=seats.UV_NAME, color_attribute='DualLight')
    for obj in near + far:
        obj.hide_render = False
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
    hall.rail_normals(solids)
    full.export_glb(fixtures, image_quality=96)
    names = ['cinema.glb', 'cinema_light.jpg', 'cinema_light_off.jpg', 'cinema_screen_light.jpg']
    result = dict(
        samples=args.samples,
        atlas=args.atlas,
        seconds=time.time() - start,
        triangles=sum(full.triangle_count(o) for o in [solids, fixtures] + near + far),
        files={n: full.sha(full.OUT / n) for n in names},
    )
    if args.install:
        install(src)
        result['installed_glb'] = full.sha(src / 'cinema.glb')
    (full.OUT / 'build.json').write_text(json.dumps(result, indent=2))
    print('MODERN_COMPLETE', args.name, json.dumps(result), flush=True)


if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    parser.add_argument('name', choices=['scope_cinema', 'studio_cinema'])
    parser.add_argument('--samples', type=int, default=96)
    parser.add_argument('--atlas', type=int, default=2048)
    parser.add_argument('--look', default='', help='Only render stills of the geometry into this folder')
    parser.add_argument('--views', default='')
    parser.add_argument('--install', action='store_true', help='Copy final GLB and light maps to the app')
    parser.add_argument('--install-only', action='store_true', help='Copy what the last run baked, without baking')
    build(parser.parse_args(sys.argv[sys.argv.index('--') + 1 :]))
