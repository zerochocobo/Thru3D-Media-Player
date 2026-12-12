"""Fixed holiday swags, velvet and chased brass in Godot world coordinates."""

import math

import numpy as np

UP = np.array([0.0, 1.0, 0.0])
EYE = np.array([0.0, 1.15, 1.82])
TAU = math.tau


def unit(v):
    return v / np.linalg.norm(v)


def bell(mesh, at, down, height):
    """Flared bell with a rolled rim, open mouth and small clapper."""
    down = unit(down)
    side = unit(np.cross(down, [0.0, 0.0, 1.0]))
    forward = np.cross(down, side)
    rows = []
    for j, (depth, r) in enumerate(
        [
            (0, 0.03),
            (0.07, 0.12),
            (0.14, 0.21),
            (0.22, 0.26),
            (0.55, 0.30),
            (0.78, 0.38),
            (0.86, 0.46),
            (0.91, 0.48),
            (0.95, 0.46),
            (0.91, 0.40),
            (0.78, 0.32),
        ]
    ):
        row = []
        for k in range(15):
            a = TAU * k / 14
            normal = side * math.cos(a) + forward * math.sin(a)
            highlight = max(0, math.cos(a - 1.3)) ** 9 + 0.46 * max(0, math.cos(a + 1.1)) ** 12
            shade = 0.54 + 0.23 * math.cos(a - 0.28) + 0.16 * (j in (1, 6, 8)) - 0.26 * (j > 8)
            color = np.array([0.93, 0.66, 0.30]) * shade + np.array([1.0, 0.90, 0.70]) * 0.50 * highlight
            row.append((at + height * (down * depth + normal * r), color))
        rows.append(row)
    mesh.rings(rows)
    mesh.ball(at + down * height * 0.90, [height * 0.11] * 3, (0.76, 0.55, 0.28), rings=3, sides=7)


def cone(mesh, at, scale):
    """Five spiral ranks of woody scales with pale edges."""
    color = np.array([0.50, 0.31, 0.16])
    for i in range(5):
        t = i / 5
        y = scale * 0.70 * t
        spread = scale * (0.21 + 0.08 * math.sin(math.pi * t) - 0.13 * t)
        for j in range(7):
            a = (j + i * 0.56) * TAU / 7
            r = np.array([math.cos(a), 0.0, math.sin(a)])
            side = np.cross(r, UP)
            base = at + r * spread * 0.53 - UP * y
            tip = at + r * spread * 1.17 - UP * (y + scale * 0.22)
            left = at + r * spread + side * scale * 0.113 - UP * (y + scale * 0.10)
            right = at + r * spread - side * scale * 0.113 - UP * (y + scale * 0.10)
            high = base * 0.30 + tip * 0.70 + r * scale * 0.04
            v = [
                mesh.solid.point(p, color * shade, (0.875, 0.75))
                for p, shade in [(base, 0.50), (left, 1.0), (tip, 1.20), (right, 0.81), (high, 1.06)]
            ]
            mesh.solid.data["index"].extend(
                [v[0], v[1], v[4], v[1], v[2], v[4], v[2], v[3], v[4], v[3], v[0], v[4]]
            )


def bauble(mesh, at, radius, color):
    mesh.ball(at, [radius, radius * 1.06, radius], color, rings=5, sides=9)
    mesh.round_body(
        at, [(radius * 0.28, radius * 0.97), (radius * 0.24, radius * 1.22)], 6, 7, (0.83, 0.66, 0.34)
    )


def velvet(mesh, path, normals, turns, half_width):
    """Continuous folded ribbon. Two narrow bias-cut gold hems catch the firelight."""
    last = []
    for i, (p, n) in enumerate(zip(path, normals)):
        t = i / (len(path) - 1)
        tangent = unit(path[min(len(path) - 1, i + 1)] - path[max(0, i - 1)])
        transverse = unit(np.cross(n, tangent))
        angle = 0.77 * math.sin(turns * TAU * t + 0.27)
        edge = transverse * math.cos(angle) + n * math.sin(angle)
        light = 0.77 + 0.22 * math.cos(turns * TAU * t - 0.46)
        crimson = np.array([0.75, 0.13, 0.16]) * light
        gold = np.array([0.89, 0.69, 0.38]) * light
        row = []
        for position, color in [
            (-1.0, gold),
            (-0.88, crimson * 0.74),
            (0.0, crimson),
            (0.88, crimson * 0.85),
            (1.0, gold),
        ]:
            v = p + edge * half_width * position + n * half_width * 0.17 * (1 - abs(position))
            row.append(mesh.solid.point(v, color, (0.875, 0.75)))
        if last:
            for k in range(4):
                mesh.solid.quad(last[k], last[k + 1], row[k + 1], row[k])
        last = row


def span(mesh, start, end, normal, sag, thickness, detail):
    rng = mesh.rng
    start, end, normal = map(np.array, (start, end, normal))
    lateral = unit(end - start)
    length = np.linalg.norm(end - start)

    def point(t):
        return (
            start * (1 - t) + end * t - UP * sag * 4 * t * (1 - t) + normal * 0.035 * math.sin(t * math.pi)
        )

    count = max(7, round(length / (0.11 if detail else 0.165)))
    for j in range(count):
        root = point((j + 0.5) / count)
        for layer in range(3 if detail else 2):
            side = 1 if layer % 2 else -1
            direction = unit(
                lateral * side * rng.uniform(0.60, 1.08)
                - UP * rng.uniform(0.40, 0.85)
                + normal * rng.uniform(0.12, 0.74)
            )
            across = unit(np.cross(direction, normal + UP * 0.23))
            spread = thickness * rng.uniform(0.70, 1.26)
            offset = UP * thickness * (0.27 if layer == 2 else 0.05) + normal * thickness * (layer * 0.13)
            shade = np.array([0.96, 1.0, 0.93]) * rng.uniform(0.78, 1.06)
            mesh.bough(
                root + offset,
                direction * spread,
                across,
                normal,
                spread * 0.39,
                0.015,
                shade,
                (j + layer) % 2,
            )
    if detail:
        # Velvet rises in loops and disappears into the wire-bound bunches.
        n = max(16, round(length / 0.045))
        turns = length / 0.94
        knots = []
        for j in range(n + 1):
            t = j / n
            a = turns * TAU * t + 0.4
            knots.append(
                point(t)
                + normal * thickness * (0.45 + 0.29 * math.cos(a))
                + UP * thickness * (0.19 + 0.20 * math.sin(a))
            )
        velvet(mesh, knots, [normal] * len(knots), turns, 0.036)
    # A fine copper wire dips between the ties independently of the heavier greenery.
    bulbs = max(5, round(length / (0.158 if detail else 0.23)))
    cable = []
    for k in range(2 * bulbs + 1):
        t = k / (2 * bulbs)
        cable.append(
            point(t)
            + normal * thickness * 0.48
            - UP * (thickness * 0.23 + 0.065 * math.sin(3 * math.pi * t) ** 2)
        )
    mesh.wire(cable, 0.0032, (0.26, 0.23, 0.12), 4)
    for i in range(bulbs):
        p = cable[2 * i + 1] - UP * (0.021 + 0.016 * (i % 3))
        mesh.fairy_bulb(p, EYE, (0.017 if detail else 0.014) * rng.uniform(0.80, 1.16))
    groups = max(1, round(length / (0.57 if detail else 0.91)))
    for i in range(groups):
        p = point((i + 0.48) / groups) + normal * thickness * 0.57 - UP * thickness * 0.37
        if i % 3 == 0:
            cone(mesh, p, thickness * 0.85)
        else:
            bauble(
                mesh,
                p - UP * 0.034,
                thickness * (0.22 if detail else 0.18),
                [(0.65, 0.11, 0.11), (0.86, 0.63, 0.28), (0.50, 0.15, 0.17)][i % 3],
            )
            if detail and i % 2:
                bauble(mesh, p + lateral * 0.061 + UP * 0.020, thickness * 0.14, (0.85, 0.70, 0.43))


def make_garlands(factory):
    garland = factory(2512)
    front = np.array([0.0, 0.0, 1.0])
    right = np.array([1.0, 0.0, 0.0])
    for side in (-1, 1):

        def p(x, y):
            return [side * x, y, -4.59]

        span(garland, p(0.18, 4.16), p(2.89, 3.78), front, 0.37, 0.255, True)
        span(garland, p(2.89, 3.78), p(4.14, 3.49), front, 0.17, 0.21, True)
        at = np.array(p(2.95, 3.77)) + front * 0.13
        garland.bow(at, right, UP, front, 0.212, (0.74, 0.125, 0.133))
        bell(garland, at + np.array([-0.062, -0.08, 0.012]), np.array([-0.33, -1.0, 0.18]), 0.20)
        bell(garland, at + np.array([0.05, -0.11, 0.014]), np.array([0.36, -1.0, 0.12]), 0.17)
        garland.bow(np.array(p(4.11, 3.48)) + front * 0.10, right, UP, front, 0.141, (0.62, 0.105, 0.12))
        x = side * 4.28
        inward = -side * right
        sides = [(-4.12, 3.28), (-2.37, 3.30), (0.03, 3.29), (1.94, 3.25)]
        for (za, ya), (zb, yb) in zip(sides, sides[1:]):
            span(garland, [x, ya, za], [x, yb, zb], inward, 0.18, 0.177, False)
        for z in (-2.36, 0.04):
            garland.bow(
                np.array([x, 3.31, z]) + inward * 0.12, front, UP, inward, 0.116, (0.72, 0.13, 0.14)
            )
    back = [-4.20, -2.22, 0.0, 2.22, 4.20]
    for start, end in zip(back, back[1:]):
        span(garland, [start, 3.29, 2.12], [end, 3.29, 2.12], -front, 0.22, 0.158, False)
    for x in (-2.22, 0.0, 2.22):
        garland.bow(np.array([x, 3.24, 2.0]), right, UP, -front, 0.125, (0.68, 0.14, 0.16))
    return garland
