#!/usr/bin/env python3
"""The view ahead and the one-eye part of a composed still, against an independent numpy projection.
Build the host first (Test-PipScreenshotHost.sh)."""
from concurrent.futures import ThreadPoolExecutor
import importlib.util
import math
import os
from pathlib import Path
import subprocess
import numpy as np
from PIL import Image

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / 'build/output/pip-screenshot/look'
HOST = ROOT / 'build/output/pip-screenshot/pip-screenshot-host'
spec = importlib.util.spec_from_file_location('still', ROOT / 'tools/Test-PipScreenshot.py')
still = importlib.util.module_from_spec(spec)
spec.loader.exec_module(still)
WIDTH, HEIGHT, W, H = 480, 240, 160, 90


def host(*args):
    line = ' '.join(f"'{still.linux(a) if isinstance(a, Path) else a}'" for a in args)
    subprocess.run(['wsl.exe', '-e', 'bash', '-c', line] if os.name == 'nt' else ['bash', '-c', line], check=True, capture_output=True)


def region(flags, packed):
    _, stereo, tb, *_ = flags
    if not stereo: return 0, 0, WIDTH, HEIGHT
    return (0, packed * HEIGHT // 2, WIDTH, HEIGHT // 2) if tb else (packed * WIDTH // 2, 0, WIDTH // 2, HEIGHT)


def expected(data, flags, part, pose, origin, tangent, flip):
    geometry, stereo, _, half, _, fov = flags
    x, y, w, h = part
    yy, xx = np.mgrid[:H, :W]
    a, b = ((xx + .5) / W * 2 - 1) * tangent[0], (1 - (yy + .5) / H * 2) * tangent[1]
    ray = (pose @ np.stack((a, b, -np.ones_like(a)), axis=0).reshape(3, -1)).T.reshape(H, W, 3)
    # Where the ray from the viewer meets the unit sphere, as the quadratic's positive root.
    qa, qb, qc = (ray * ray).sum(-1), 2 * (ray @ origin), float(np.dot(origin, origin)) - 1
    hit = origin + ray * ((-qb + np.sqrt(qb * qb - 4 * qa * qc)) / (2 * qa))[..., None]
    hit = hit * np.array((-1 if flip[0] else 1, -1 if flip[1] else 1, 1))
    if geometry == 2:
        angle = np.arctan2(np.hypot(hit[..., 0], hit[..., 1]), -hit[..., 2])
        turn = np.arctan2(hit[..., 1], hit[..., 0])
        radius = .5 * angle / math.radians(fov / 2)
        sx, sy = (1, 1) if stereo and half else (min(w, h) / w, min(w, h) / h)
        u, v, seen = .5 + radius * np.cos(turn) * sx, .5 - radius * np.sin(turn) * sy, angle <= math.radians(fov / 2)
    else:
        lon, lat = np.arctan2(hit[..., 0], -hit[..., 2]), np.arctan2(hit[..., 1], np.hypot(hit[..., 0], hit[..., 2]))
        u, v = .5 + lon / (math.pi * (2 if geometry == 3 else 1)), .5 - lat / math.pi
        seen = np.ones((H, W), bool) if geometry == 3 else hit[..., 2] <= 0
    color = np.floor(still.bilinear(data[y:y + h, x:x + w], u, v) * 255 + .5)
    color[..., 3] = 255
    color[~seen] = (0, 0, 0, 255)
    return color.astype('u1'), seen


def look(index, data, flags, packed, yaw, pitch, origin, tangent, flip):
    pose, part = still.rotation(yaw, pitch), region(flags, packed)
    recipe, out = OUT / f'{index}.txt', OUT / f'{index}.rgba'
    values = [*pose[:, 0], *pose[:, 1], *(-pose[:, 2]), *origin, *tangent, *flip]
    recipe.write_text(' '.join(map(str, (*flags, *part, W, H, *values))))
    host(HOST, 'look', OUT / 'source.rgba', WIDTH, HEIGHT, recipe, out)
    actual = np.fromfile(out, 'u1').reshape(H, W, 4)
    wanted, seen = expected(data, flags, part, pose, np.array(origin), tangent, flip)
    # A ray on the very edge of the lens, or on the seam behind a 360 film, may round to the other side.
    off = np.abs(actual.astype(int) - wanted.astype(int)).max(-1) > 2
    assert off.mean() < .004, (index, flags, yaw, pitch, off.mean())
    return seen.mean()


def composed(index, data, flags, packed):
    part, windows = region(flags, packed), [still.window(eye=1), still.window(center=(-.3, .1, -1.4))]
    recipe, out = OUT / f'part-{index}.txt', OUT / f'part-{index}.rgba'
    recipe.write_text(' '.join(map(str, (*flags, *part, len(windows)))) + '\n' + '\n'.join(' '.join(map(str, still.flatten(w))) for w in windows))
    host(HOST, 'region', OUT / 'source.rgba', WIDTH, HEIGHT, recipe, out)
    x, y, w, h = part
    whole = still.oracle(data, None, flags, windows)[y:y + h, x:x + w]
    actual = np.fromfile(out, 'u1').reshape(h, w, 4)
    assert np.abs(actual.astype(int) - whole.astype(int)).max() <= 1, (index, flags)
    assert (actual != data[y:y + h, x:x + w]).any(), 'The windows are in the kept eye'


def straight():
    """What lies 30 degrees right and 10 up in the left eye's picture is in the middle when the head points there."""
    data = np.zeros((HEIGHT, WIDTH, 4), 'u1')
    data[..., 3] = 255
    x, y = round((30 / 180 + .5) * WIDTH / 2), round((.5 - 10 / 180) * HEIGHT)
    data[y - 3:y + 3, x - 3:x + 3, :3] = (255, 0, 0)
    data[:, WIDTH // 2:, 2] = 255
    data.tofile(OUT / 'mark.rgba')
    for name, yaw, flip in (('ahead', -30, 0), ('mirrored', 30, 1)):
        pose = still.rotation(math.radians(yaw), math.radians(10))
        values = [*pose[:, 0], *pose[:, 1], *(-pose[:, 2]), 0, 0, 0, .7673, .4316, flip, 0]
        recipe, out = OUT / f'{name}.txt', OUT / f'{name}.rgba'
        recipe.write_text(' '.join(map(str, (1, 1, 0, 0, 0, 180, 0, 0, WIDTH // 2, HEIGHT, W, H, *values))))
        host(HOST, 'look', OUT / 'mark.rgba', WIDTH, HEIGHT, recipe, out)
        picture = np.fromfile(out, 'u1').reshape(H, W, 4)
        assert picture[..., 2].max() == 0, 'The other eye is never seen'
        at = np.argwhere(picture[..., 0] > 128).mean(0)
        assert abs(at[0] - H / 2) < 2 and abs(at[1] - W / 2) < 2, (name, at)


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    yy, xx = np.mgrid[:HEIGHT, :WIDTH]
    data = np.stack((xx * 3 % 256, yy * 2 % 256, np.where(xx < WIDTH // 2, 32, 224), np.full_like(xx, 255)), axis=-1).astype('u1')
    data[..., 0] = 128 + 100 * np.sin(xx / 9)  # smooth: a jump in the pattern would hide a wrong place
    data[..., 1] = 128 + 100 * np.sin(yy / 7)
    data.tofile(OUT / 'source.rgba')
    rng, cases = np.random.default_rng(7), []
    for geometry in (1, 2, 3):
        for stereo, tb, half in ((0, 0, 0), (1, 0, 0), (1, 1, 0), (1, 0, 1), (1, 1, 1)):
            for packed in range(stereo + 1):
                flags = (geometry, stereo, tb, half, 0, int(rng.choice((180, 190, 220))) if geometry == 2 else 180)
                cases.append((flags, packed, rng.uniform(-1, 1), rng.uniform(-.7, .7), (0, 0, 0), (.7673, .4316), (0, 0)))
                cases.append((flags, packed, rng.uniform(-3, 3), rng.uniform(-1.2, 1.2), tuple(rng.uniform(-.45, .45, 3)),
                              (.7673, .4316), tuple(int(v) for v in rng.integers(0, 2, 2))))
    with ThreadPoolExecutor(6) as pool:
        seen = list(pool.map(lambda item: look(item[0], data, *item[1]), enumerate(cases)))
        parts = [(g, 1, tb, half, 0, 180) for g in (1, 2, 3) for tb, half in ((0, 0), (1, 1))]
        list(pool.map(lambda item: composed(item[0], data, item[1], item[0] % 2), enumerate(parts)))
        straight()
    assert min(seen) < .7 and max(seen) == 1, 'Both covered and uncovered views were looked at'
    print(f'{len(cases)} views, {len(parts)} composed eyes, marks in the middle: passed')


if __name__ == '__main__':
    main()
