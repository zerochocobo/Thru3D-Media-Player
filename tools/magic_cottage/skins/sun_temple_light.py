"""Vertex paint for the terrace, applied in world metres before indexing."""
import numpy as np


def paint(name, positions, shade):
    x, y, z = positions.T
    if name == "Stone flag":
        # Long shadows of the west colonnade cross several flagstones.
        ray = x - .43 * (6.2 - y)
        pool = np.clip((y + 1.4) * .22, 0, 1) * np.clip((ray + 4.4) * 1.8, 0, 1)
        gain = .48 + .42 * pool
        for column in (-1.75, 1.48, 4.78):
            gain *= 1. - .43 * np.exp(-((ray + 4.72 + .43 * (6.2 - column)) / .58)**4)
        for cx, cy, w, d in [(4.22, 3.35, .56, .91), (-4.63, 2.48, .69, .61),
                             (-3.62, 5.60, .49, .51), (3.62, 5.60, .49, .51)]:
            gain *= 1. - .49 * np.exp(-((x-cx)/w)**2 - ((y-cy)/d)**4)
        return shade * gain[:, None] + pool[:, None] * np.array([.092, .044, .012])
    if name.startswith("Sandstone"):
        gain = .42 + .32 * np.clip(y / 6., 0, 1)
        if name == "Sandstone column":
            gain *= .92 - .27 * np.cos((x - np.sign(x) * 4.72) * 4. + 1.1)
        return shade * gain[:, None] + np.array([.01, .002, .009])
    if name.startswith("Flame"):
        core = np.clip(1 - (z-1.42)*2.2, 0, 1)
        return np.array([.71, .135, .022]) + core[:, None] * np.array([.18, .56, .19])
    if name in ("Gilding", "Bronze", "Throne gold", "Basalt"):
        return shade * .78
    return shade * .72
