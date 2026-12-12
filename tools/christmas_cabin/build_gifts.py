"""Bake lacquered stocking gifts and the cabinet in centimetres.
Run python tools/christmas_cabin/build_gifts.py. From the main Godot project run
pack_gifts.gd for toys and pack_decor.gd with the absolute path to
build/christmas-cabin/shelf.json and res://environments/christmas_cabin/stocking_rack.res.
"""

import json
from math import cos, sin, tau

import numpy as np
from build_decor import Decoration, ROOT, WHITE, Y, Z

X = np.array([1.0, 0.0, 0.0])
RED = (1, 0.17, 0.16)
CREAM = (1, 0.956, 0.855)
BRASS = (1, 0.69, 0.25)
PINE = (0.06, 0.48, 0.34)
BLUE = (0.17, 0.48, 0.8)
BLACK = (0.116, 0.082, 0.109)
ROSE = (1, 0.53, 0.5)
BROWN = (0.69, 0.36, 0.19)
INK = (0.11, 0.19, 0.27)
BISCUIT = (0.97, 0.62, 0.31)


class Toy(Decoration):
    def sphere(self, at, size, dye, detail=5):
        self.ball(np.array(at), size, dye, rings=detail, sides=detail * 2)

    def box(self, at, size, dye, tilt=0, swatch=7):
        w, h, d = np.array(size) / 2.0
        x = (X * cos(tilt) + Y * sin(tilt)) * w
        y = (Y * cos(tilt) - X * sin(tilt)) * h
        z = Z * d
        for a, b, c, high, low in [(x, y, z, 0.92, 0.68), (y, z, x, 0.82, 0.64), (z, x, y, 1.0, 0.55)]:
            for side, shade in ((1, high), (-1, low)):
                center = at + side * c
                self.solid.face(
                    [center - a - b, center + a - b, center + a + b, center - a + b],
                    np.array(dye) * shade,
                    swatch,
                )

    def turn(self, at, profile, dye, sides=14):
        self.round_body(np.array(at), profile, sides, 7, dye)

    def eyes(self, half, height, depth, size=0.42):
        for s in (-1, 1):
            self.sphere((half * s, height, depth), size, BLACK, 4)
            self.sphere((half * s + 0.08, height + 0.12, depth + size * 0.9), size * 0.31, CREAM, 3)

    def scarf(self, height, radius, dye):
        self.sphere((0, height, 0), (radius, 1.35, radius * 0.91), dye)
        self.box((radius * 0.43, height - 2.2, radius * 0.92), (1.65, 4.5, 0.98), dye, 0.12)
        self.box((radius * 0.47, height - 3.68, radius * 0.92), (1.7, 0.39, 1.04), CREAM, 0.12)

    def snowman(self):
        self.sphere((0, 6, 0), (6.6, 6.4, 6.2), CREAM, 7)
        self.sphere((0, 15, 0), 5.12, CREAM, 7)
        self.scarf(11.1, 4.8, RED)
        self.eyes(1.75, 15.82, 4.72)
        self.sphere((0, 14.7, 5.85), (0.64, 0.62, 1.84), (1, 0.37, 0.04))
        for s in (-1, 1):
            self.wire([(s * 4, 7, 0), (s * 8, 10, 0), (s * 10, 13, 0)], 0.32, BROWN)
            self.wire([(s * 8, 10, 0), (s * 11, 11, 0)], 0.22, BROWN)
        for x in range(-2, 3):
            self.sphere((x * 0.84, 13.05 + 0.18 * x * x, 4.77), 0.185, BLACK, 3)
        for h in (4, 6, 8):
            self.sphere((0, h, 6.19 - 0.074 * (h - 6) ** 2), 0.47, INK, 4)
        self.turn(
            (0, 18, 0), [(0.01, 0), (5.7, 0), (5.7, 0.64), (3.4, 0.68), (3.4, 5.4), (0.01, 5.41)], INK
        )
        self.turn((0, 18, 0), [(3.46, 0.8), (3.46, 2)], RED)

    def bear(self):
        self.sphere((0, 7, 0), (5.8, 6.4, 5.1), BROWN)
        self.sphere((0, 6, 3.3), (4.1, 4.5, 2.2), BISCUIT)
        for s in (-1, 1):
            self.sphere((4.65 * s, 19, 0), 2.63, BROWN)
            self.sphere((4.65 * s, 19, 1.75), 1.57, ROSE)
            self.sphere((4.75 * s, 2.6, 3), (3.24, 3.2, 4), BROWN)
            self.sphere((4.75 * s, 2.6, 6.7), (2, 2, 0.5), BISCUIT)
            self.sphere((5.6 * s, 8, 1.5), (2.38, 4, 2.48), BROWN)
        self.sphere((0, 15, 0), (6.25, 5.72, 5.55), BROWN, 7)
        self.sphere((0, 13.6, 4.6), (3.6, 2.2, 1.7), BISCUIT)
        self.sphere((0, 14.55, 6.2), (1.17, 0.78, 0.6), BLACK)
        self.eyes(2.32, 15.96, 5, 0.58)
        self.scarf(10.38, 4.88, PINE)

    def penguin(self):
        self.sphere((0, 10, 0), (6.9, 9.7, 6.3), INK, 7)
        self.sphere((0, 7.5, 3.5), (5.55, 6.25, 3.6), CREAM)
        for s in (-1, 1):
            self.sphere((7 * s, 9, 0), (1.34, 5.0, 2.86), INK)
            self.sphere((3.3 * s, 1, 2.6), (3, 1.36, 4), BRASS)
            self.sphere((2 * s, 15, 3.7), (2.67, 2.97, 2), CREAM)
        self.eyes(2, 15.4, 5.57, 0.54)
        self.sphere((0, 14, 6.12), (1.41, 0.79, 1.32), BRASS)
        self.scarf(11.87, 6.95, RED)
        self.turn((0, 17, 0), [(5.58, 0), (5.2, 2), (3.6, 4), (0.1, 6)], RED)
        self.sphere((0, 17.6, 0), (6, 1.2, 5.78), CREAM)
        self.sphere((0, 23, 0), 1.72, CREAM)

    def deer(self):
        self.sphere((0, 7, 0), (4.7, 5.65, 4.5), BROWN)
        self.sphere((0, 15, 0), (6, 5.42, 5.5), BISCUIT, 7)
        for s in (-1, 1):
            for z in (-2.45, 2.45):
                self.sphere((s * 2.65, 3, z), (1.56, 3.7, 1.67), BROWN)
                self.sphere((s * 2.65, 1, z), (1.74, 1.7, 1.8), BLACK)
            self.sphere((s * 6, 17, 0), (2.43, 1.14, 1.58), BROWN)
            self.wire([(s * 3, 18, 0), (s * 6, 22, 0), (s * 6, 26, 0)], 0.57, BROWN)
            self.wire([(s * 6, 23, 0), (s * 9, 24, 0), (s * 9, 25, 0)], 0.47, BROWN)
        self.eyes(2.2, 15.55, 5.03, 0.56)
        self.sphere((0, 13.8, 5), (3, 2.2, 1.52), CREAM)
        self.sphere((0, 14.46, 6.5), 1.55, RED)
        self.scarf(10.3, 4.38, RED)
        self.sphere((0, 9.6, 4.33), 1, BRASS)

    def gingerbread(self):
        self.sphere((0, 17, 0), (5.33, 5.15, 2.5), BISCUIT)
        self.sphere((0, 9, 0), (4.4, 5.82, 2.4), BISCUIT)
        for s in (-1, 1):
            for x, h, dx, dy in [(3, 11, 4.57, 1.7), (1.8, 6.5, 2.33, -5)]:
                self.wire([(x * s, h, 0), ((x + dx) * s, h + dy, 0)], 2, BISCUIT, 10)
                self.sphere(((x + dx) * s, h + dy, 0), 2, BISCUIT)
                self.wire([((x + dx * t) * s, h + dy * t, 0) for t in (0.71, 0.83)], 2.12, CREAM, 10)
        self.eyes(1.9, 18.3, 2.24, 0.5)
        self.wire([(i * 0.55, 15.32 + 0.08 * i * i, 2.34) for i in range(-4, 5)], 0.24, CREAM)
        for i, color in enumerate((PINE, RED)):
            self.sphere((0, 6.4 + i * 2.62, 2.4), 0.77, color)
        self.bow(np.array([0, 12.3, 2.61]), X, Y, Z, 2.67, RED)

    def toy_train(self):
        self.box((0, 4, 0), (20, 2, 8), RED)
        self.box((-5.7, 9, 0), (7.8, 9, 7.8), PINE)
        self.box((-5.7, 13.77, 0), (9, 0.94, 9), RED)
        self.box((4.0, 7, 0), (11, 5.3, 6), BLUE)
        self.turn((7, 9.57, 0), [(1, 0), (1, 2), (1.84, 3), (1.84, 3.7), (0.01, 3.71)], INK)
        self.sphere((10, 7.2, 0), (1.0, 1.7, 1.7), BRASS)
        for s in (-1, 1):
            self.box((-5.7, 10.2, 3.97 * s), (4.63, 3.48, 0.29), BRASS)
            self.box((-5.7, 10.2, 4.18 * s), (0.45, 3.48, 0.33), BROWN)
            for x in (-6, 1, 7):
                self.sphere((x, 2.8, s * 4.17), (2.87, 2.87, 1), INK)
                self.sphere((x, 2.8, s * 4.8), (2.22, 2.22, 0.7), RED)
                self.sphere((x, 2.8, s * 5.39), 0.82, BRASS)
            self.box((0.5, 2.65, 5.99 * s), (13, 0.42, 0.48), BRASS)

    def nutcracker(self):
        self.turn((0, 0, 0), [(4, 0), (4, 0.9), (0.01, 0.91)], BRASS)
        for s in (-1, 1):
            self.box((s * 1.56, 5, 0), (2.43, 9, 2.8), BLUE)
            self.box((s * 1.56, 3, 0.49), (2.72, 4.6, 3.92), INK)
            self.box((s * 4.4, 12.0, 0), (2, 7, 2.57), RED)
            self.sphere((s * 4.4, 8.6, 0), 1.17, CREAM)
            self.sphere((s * 4.4, 15, 0), (1.6, 0.86, 1.72), BRASS)
        self.box((0, 12.0, 0), (6.74, 8, 4.88), RED)
        self.box((0, 9.0, 0), (7, 1.45, 5), BLACK)
        for h in (11, 12.8, 14.6):
            self.box((0, h, 2.55), (4.69, 0.41, 0.43), BRASS)
        self.sphere((0, 19, 0), (4.04, 4.43, 3.92), BISCUIT)
        self.eyes(1.55, 19.53, 3.57, 0.51)
        for s in (-1, 1):
            self.box((s * 1.21, 17.69, 3.86), (2.56, 0.72, 0.56), BLACK, 0.23 * s)
        self.turn((0, 21, 0), [(4.19, 0), (4.57, 5.65), (0.01, 5.66)], INK)
        self.turn((0, 21, 0), [(4.4, 0.15), (4.44, 1)], BRASS)
        self.star(np.array([0.0, 24.0, 4.5]), 1.87)

    def chalet(self):
        self.box((0, 6.0, 0), (14, 11, 12), BROWN)
        self.box((0, 0.64, 0), (18, 1.3, 15), CREAM)
        self.box((0, 4.0, 6.11), (3, 6, 0.4), RED)
        self.box((-5, 14, -2), (2.6, 6, 2.3), BROWN)
        self.box((-5, 17, -2), (3, 1.3, 3), CREAM)
        for s in (-1, 1):
            self.box((4 * s, 13, 0), (11, 1.67, 15), CREAM, -s * 0.56)
            self.box((4.42 * s, 6.0, 6.14), (3.45, 4.0, 0.3), BRASS)
            self.box((4.42 * s, 6.0, 6.36), (0.36, 4.0, 0.35), BROWN)
            self.box((4.42 * s, 6.0, 6.36), (3.45, 0.4, 0.35), BROWN)
        self.box((0, 11, 0), (7.04, 7.04, 12), BROWN, 0.7854)
        self.star(np.array([0.0, 11.0, 6.5]), 2.07)

    def music_tree(self):
        self.turn((0, 0, 0), [(6.9, 0), (7.2, 0.64), (6.65, 1), (6.65, 3.61), (7, 4), (0.01, 4.1)], RED)
        self.turn((0, 0, 0), [(6.74, 0.96), (6.74, 1.78)], BRASS)
        for tier, r in enumerate([8, 6.44, 5.02]):
            h = tier * 4.8 + 4.2
            self.turn((0, h, 0), [(0.01, 0), (r, 0.4), (0.11, 10)], PINE)
            self.turn((0, h, 0), [(r - 0.64, 1.3), (r - 1.16, 2.3)], CREAM)
            for i in range(10):
                a = i * tau / 10 + tier
                self.sphere(
                    ((r - 0.2) * cos(a), h + 0.92, (r - 0.2) * sin(a)), 0.78, (RED, BRASS, BLUE)[i % 3], 3
                )
        self.star(np.array([0.0, 24.0, 0.0]), 3.16)

    def rabbit(self):
        self.sphere((0, 7, 0), (5.56, 6.77, 5.2), CREAM)
        self.sphere((0, 15, 0), (6.28, 5.92, 5.9), CREAM, 7)
        for s in (-1, 1):
            self.sphere((s * 2.54, 23, 0), (2.24, 6.24, 2), CREAM)
            self.sphere((s * 2.54, 23.7, 1.5), (1.57, 4.41, 0.78), ROSE)
            self.sphere((s * 3.22, 1.67, 2.83), (2.88, 2, 3.8), CREAM)
            self.sphere((s * 4.4, 7, 2.88), (1.78, 3.28, 2), CREAM)
        self.eyes(2.33, 15.9, 5.43, 0.61)
        self.sphere((0, 14.27, 5.91), (0.84, 0.62, 0.55), ROSE)
        self.scarf(10.77, 5.09, BLUE)

    def StockingRack(self):
        green = (0.102, 0.259, 0.218)
        wood = (0.44, 0.235, 0.142)
        for s in (-1, 1):
            for z in (-16, 16):
                self.box((s * 58, 46, z), (6, 92, 6), green)
                self.box((s * 58, 5, z), (7.4, 3.5, 7.4), wood)
        # Recessed cedar lining, inset panels, thin brass beadwork.
        for i in range(-4, 5):
            self.box((12.4 * i, 49, -18), (12.18, 80, 1.8), (0.225, 0.133, 0.081))
        self.box((0, 49, -19.6), (112, 80, 1.8), (0.058, 0.042, 0.03))
        for s in (-1, 1):
            self.box((s * 58, 48, 19), (4.7, 70, 0.6), (0.125, 0.30, 0.246))
            self.box((s * 58, 48, 19.31), (2.7, 67, 0.5), (0.08, 0.17, 0.155))
            for y in (15, 81):
                self.box((s * 58, y, 19.4), (5.94, 1, 0.95), (0.74, 0.451, 0.21))
        self.box((0, 90, 0), (121, 11.8, 38), green)
        self.box((0, 97, 0), (132, 3.6, 46), wood)
        self.box((0, 95, 0), (129, 1, 44), (0.74, 0.451, 0.21))
        self.box((0, 85, 0), (120, 1, 39), (0.74, 0.451, 0.21))
        self.box((0, 10, 0), (119, 4, 40), wood)
        for x in (-12.3, 14.1):
            self.wire([(x, 90, 18), (x, 90, 27)], 0.97, BRASS)
            self.sphere((x, 90, 27), 1.66, BRASS)
        for x in (-51, 0, 51):
            self.star(np.array([float(x), 90.0, 19.6]), 3.4)
        for swatch, (x, w, h) in enumerate([(-35, 23, 11), (-8, 24, 12), (34, 32, 14)]):
            self.box((x, 12 + h / 2, 0), (w, h, 24), WHITE, swatch=swatch)
            self.box((x, 12 + h / 2, 0), (3, h + 0.1, 24.34), BRASS)
            self.box((x, 12 + h, 0), (w + 0.4, 2.72, 24.52), WHITE, swatch=swatch)
            self.bow(np.array([x, 12.0 + h, 12.78]), X, Y, Z, 5, BRASS)
        lamp = (-54, 98.8, 0)
        self.turn(lamp, [(10, 0), (10, 2), (8, 3), (8, 5)], INK, 8)
        self.turn(lamp, [(7, 4), (7, 22)], (1, 0.81, 0.43), 8)
        self.turn(lamp, [(10, 22), (10, 23), (4, 29), (0.01, 29)], INK, 8)
        self.wire(
            [(-54 + 5 * cos(t * tau / 12), 129 + 5 * sin(t * tau / 12), 0) for t in range(13)], 0.58, BRASS
        )
        for s in (-1, 1):
            for z in (-5.4, 5.4):
                self.box((-54 + 5.4 * s, 112, z), (1.4, 19, 1.4), INK)

        self.halo(np.array([-54.0, 112.0, 9.0]), np.array([0.0, 115.0, 320.0]), 24, (1.0, 0.56, 0.17))
        # Faceted highlights mark the interactive stockings without floating labels.
        for side in (-1, 1):
            for x, y, r in ((34, 88, 3.3), (39, 92, 1.52), (37, 83, 1.19)):
                pos = np.array([side * x, y, 32.0])
                self.halo(pos, np.array([0.0, 115.0, 320.0]), r * 2.48, (1.0, 0.6, 0.21))
                for u in (X, -X):
                    for v in (Y, -Y):
                        flare = [pos, pos + u * r * 0.69, pos + (u + v) * r * 0.16, pos + v * r]
                        self.solid.face(flare, (1, 0.92, 0.68))
        # Bake the cabinet's shadows and lantern falloff in its vertex colors.
        data = self.solid.data
        vertices = np.array(data["xyz"]).reshape(-1, 3)
        colors = np.array(data["color"]).reshape(-1, 4)
        x, y, z = vertices.T
        glow = np.exp(-((x + 54) ** 2 + (y - 110) ** 2 + z**2) / 1230)
        shade = np.clip(0.57 + y * 0.0029 + z * 0.005, 0.32, 0.93)
        colors[:, :3] *= np.where(y > 100, 1.0, shade)[:, None]
        colors[:, :3] += (glow * 0.27)[:, None] * (1.0, 0.58, 0.21)
        data["color"] = colors.clip(0, 1).round(4).flatten().tolist()

    def build(self, name):
        getattr(self, name)()
        data = self.solid.data
        if name == "StockingRack":
            self.resize(0.01)
            return {"solid": data, "glow": self.glow.data}
        del data["uv"]
        vertices = np.array(data["xyz"]).reshape(-1, 3)
        # Rest on the surface and keep the complete turning circle inside the aiming ring.
        vertices[:, 1] -= vertices[:, 1].min()
        radius = np.hypot(vertices[:, 0], vertices[:, 2]).max()
        vertices *= min(0.133 / radius, 0.288 / vertices[:, 1].max())
        data["xyz"] = vertices.round(5).flatten().tolist()
        return data


if __name__ == "__main__":
    names = (
        "snowman",
        "bear",
        "penguin",
        "deer",
        "gingerbread",
        "toy_train",
        "nutcracker",
        "chalet",
        "music_tree",
        "rabbit",
    )
    output = ROOT / "build/christmas-cabin/toys.json"
    output.parent.mkdir(exist_ok=True, parents=True)
    rack = output.with_name("shelf.json")
    rack.write_text(json.dumps(Toy(25).build("StockingRack")), encoding="utf-8")
    output.write_text(json.dumps({name: Toy(25).build(name) for name in names}), encoding="utf-8")
