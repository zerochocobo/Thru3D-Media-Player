"""The room imported models stand in: a neutral photo studio, worked out here so no one owns it.

Writes, into the directory given:
  studio.bin       a grey cubemap, half floats, faces +X -X +Y -Y +Z -Z, each with its full mip chain
  studio.json      its size, levels and its diffuse light: what a surface facing (x, y, z) receives is
                   d0 + d1 y + d2 z + d3 x + d4 xy + d5 yz + d6 zz + d7 xz + d8 (xx - yy)
  studio_pano.npy  the same light as a 1024x512 equirectangular picture, for reference renders

Mip m of LEVELS is what a surface of roughness m / (LEVELS - 1) sees along its mirror direction
(GGX, the split-sum approximation with the view along the normal). pack_studio_light.gd puts
studio.bin and studio.json into the resource scene_surface.gd loads.

    python tools/scene_import/build_studio_light.py build/scene_import/studio
"""
import concurrent.futures
import json
import pathlib
import sys

import numpy as np

SIZE = 128
LEVELS = 6  # 128, 64, 32, 16, 8, 4: rougher than the last is not a thing


def smooth(low, high, x):
    t = np.clip((x - low) / (high - low), 0.0, 1.0)
    return t * t * (3.0 - 2.0 * t)


def smooth_down(low, high, x):
    return 1.0 - smooth(low, high, x)


def box(d, azimuth, elevation, half_width, half_height, edge=0.06):
    """1 inside a rectangular light seen from the middle, 0 outside. Angles in degrees; azimuth 0
    is ahead (-Z), positive to the right."""
    a, e = np.radians(azimuth), np.radians(elevation)
    ahead = np.array([np.sin(a) * np.cos(e), np.sin(e), -np.cos(a) * np.cos(e)])
    right = np.array([np.cos(a), 0.0, np.sin(a)])
    up = np.cross(right, ahead)
    depth = d @ ahead
    safe = np.maximum(depth, 1e-4)
    x, y = np.abs(d @ right) / safe, np.abs(d @ up) / safe
    w, h = np.tan(np.radians(half_width)), np.tan(np.radians(half_height))
    inside = smooth_down(w - edge, w + edge, x) * smooth_down(h - edge, h + edge, y)
    return np.where(depth > 0.0, inside, 0.0)


def studio(d):
    """Radiance along unit directions (.., 3), before it is brought to a mean of one."""
    y = d[..., 1]
    # Pale floor darkening towards the feet, lighter walls, a ceiling a little brighter again.
    room = 0.26 + 0.24 * smooth(-0.55, 0.12, y) + 0.06 * smooth(0.2, 0.9, y)
    # The seam where floor meets wall is what gives a smooth body its line.
    room -= 0.14 * np.exp(-((y + 0.06) / 0.05) ** 2)
    light = room.copy()
    light += 2.4 * box(d, 0.0, 88.0, 26.0, 11.0)     # over the top, long side to side
    light += 3.0 * box(d, -62.0, 30.0, 14.0, 19.0)   # key, ahead and to the left
    light += 2.2 * box(d, 74.0, 24.0, 8.0, 30.0)     # strip on the right
    light += 2.4 * box(d, 158.0, 30.0, 24.0, 8.0)    # behind
    light += 1.4 * box(d, -140.0, 18.0, 7.0, 26.0)   # strip behind left
    return light


def face_directions(size, face, sub=1):
    """Directions through the texels of one cube face (OpenGL's layout), sub x sub samples each."""
    at = (np.arange(size * sub) + 0.5) / (size * sub) * 2.0 - 1.0
    s, t = np.meshgrid(at, at)
    one = np.ones_like(s)
    d = [(one, -t, -s), (-one, -t, s), (s, one, t), (s, -one, -t), (s, -t, one), (-s, -t, -one)][face]
    d = np.stack(d, -1)
    return d / np.linalg.norm(d, axis=-1, keepdims=True)


def texel_weights(size):
    at = (np.arange(size) + 0.5) / size * 2.0 - 1.0
    s, t = np.meshgrid(at, at)
    return 4.0 / (size * size) / (1.0 + s * s + t * t) ** 1.5


def basis(d):
    """The nine real spherical harmonics up to the second band."""
    x, y, z = d[..., 0], d[..., 1], d[..., 2]
    return np.stack([np.full_like(x, 0.282095), 0.488603 * y, 0.488603 * z, 0.488603 * x,
                     1.092548 * x * y, 1.092548 * y * z, 0.315392 * (3 * z * z - 1),
                     1.092548 * x * z, 0.546274 * (x * x - y * y)], -1)


def main(out):
    out.mkdir(parents=True, exist_ok=True)
    fine = SIZE
    sharp = [studio(face_directions(fine, f, 4)).reshape(fine, 4, fine, 4).mean((1, 3)) for f in range(6)]
    # What the blurs gather: half the size is still finer than the narrowest of them.
    half = fine // 2
    around = np.concatenate([face_directions(half, f).reshape(-1, 3) for f in range(6)]).astype(np.float32)
    weights = np.tile(texel_weights(half).ravel(), 6).astype(np.float32)
    light = np.concatenate([s.reshape(half, 2, half, 2).mean((1, 3)).ravel() for s in sharp]).astype(np.float32)
    mean = float((light * weights).sum() / weights.sum())
    light /= mean
    chain = [[(s / mean).astype(np.float32) for s in sharp]]
    size = fine

    def blurred(face, size, alpha2):
        d = face_directions(size, face).reshape(-1, 3).astype(np.float32)
        seen = np.empty(len(d), np.float32)
        for start in range(0, len(d), 32):
            n_l = np.clip(d[start:start + 32] @ around.T, 0.0, 1.0)
            n_h2 = (1.0 + n_l) * 0.5  # view = normal: the half vector is halfway to the light
            spread = 1.0 / (n_h2 * (alpha2 - 1.0) + 1.0) ** 2 * n_l * weights
            seen[start:start + 32] = (spread @ light) / spread.sum(1)
        return seen.reshape(size, size)

    # The arithmetic runs outside Python's lock, so a thread to a face is six at once.
    with concurrent.futures.ThreadPoolExecutor(6) as pool:
        for level in range(1, LEVELS):
            size //= 2
            alpha2 = (level / (LEVELS - 1)) ** 4
            chain.append(list(pool.map(lambda face: blurred(face, size, alpha2), range(6))))
    while size > 1:  # the chain has to end at one texel; nothing samples these
        size //= 2
        chain.append([f.reshape(size, 2, size, 2).mean((1, 3)) for f in chain[-1]])
    with open(out / "studio.bin", "wb") as file:
        for face in range(6):
            for faces in chain:
                file.write(faces[face].astype("<f2").tobytes())
    # Light falling on a surface: the bands weighted by the cosine lobe, over pi, so that white
    # shows as 1.0 on average.
    bands = np.array([np.pi] + [2 * np.pi / 3] * 3 + [np.pi / 4] * 5) / np.pi
    diffuse = (basis(around) * (light * weights)[:, None]).sum(0) * bands
    probe = {"up": [0, 1, 0], "down": [0, -1, 0], "right": [1, 0, 0], "left": [-1, 0, 0], "back": [0, 0, 1], "ahead": [0, 0, -1]}
    shown = {k: round(float(basis(np.array(v, float)) @ diffuse), 3) for k, v in probe.items()}
    # The basis' own factors folded in.
    flat = diffuse * np.array([0.282095] + [0.488603] * 3 + [1.092548] * 2 + [3 * 0.315392, 1.092548, 0.546274])
    flat[0] -= diffuse[6] * 0.315392
    json.dump({"size": fine, "levels": LEVELS, "mips": len(chain), "diffuse": [round(float(v), 5) for v in flat]},
              open(out / "studio.json", "w"), indent=1)
    v, u = np.meshgrid((np.arange(512) + 0.5) / 512, (np.arange(1024) + 0.5) / 1024, indexing="ij")
    # Blender's equirectangular layout: the middle of the picture is -Y there, ahead here.
    theta, phi = v * np.pi, (u - 0.5) * 2 * np.pi
    d = np.stack([np.sin(theta) * np.sin(phi), np.cos(theta), -np.sin(theta) * np.cos(phi)], -1)
    np.save(out / "studio_pano.npy", (studio(d) / mean).astype(np.float32))
    print("diffuse light on a surface facing", shown, "brightest", round(float(light.max()), 2))


if __name__ == "__main__":
    main(pathlib.Path(sys.argv[1]))
