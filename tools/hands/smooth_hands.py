"""Rounds the bundled hand meshes: one Loop subdivision of the pinned Godot demo hands.

The translucent hand is drawn by its outline, where the 938 triangles of the original show as corners.
Bones, bind poses, UVs and material stay; the vertices, triangles, normals and weights are rebuilt, and the red
vertex colour holds the distance from the wrist (0 at its open edge, 1 from WRIST_FADE on), for the shader's fade.

    python -B tools/hands/smooth_hands.py --source <unmodified upstream gltf folder> --output app/godot/models/hands

Upstream revision and licence: app/godot/models/hands/NOTICE.txt.
"""
import argparse
import json
from pathlib import Path

import numpy as np

WRIST_FADE = 0.06  # metres from the open wrist over which the hand fades in
SOURCE_TRIANGLES = 938  # refuses to subdivide an already smoothed mesh again
COMPONENTS = {5121: np.uint8, 5123: np.uint16, 5125: np.uint32, 5126: np.float32}
WIDTHS = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4, "MAT4": 16}


def read(doc, blob, index):
    accessor = doc["accessors"][index]
    view = doc["bufferViews"][accessor["bufferView"]]
    if "byteStride" in view:
        raise SystemExit("interleaved source is not supported")
    start = view.get("byteOffset", 0) + accessor.get("byteOffset", 0)
    width = WIDTHS[accessor["type"]]
    data = np.frombuffer(blob, COMPONENTS[accessor["componentType"]], accessor["count"] * width, start)
    return data.reshape(-1, width) if width > 1 else data


def weld(points):
    _, first, inverse = np.unique(np.round(points, 5), axis=0, return_index=True, return_inverse=True)
    return first, inverse.reshape(-1)


def loop(points, weights, faces):
    """One Loop step. Returns new points, new weights and, per edge, the index of its new vertex."""
    count = len(points)
    edges, opposite = {}, {}
    for a, b, c in faces:
        for u, v, w in ((a, b, c), (b, c, a), (c, a, b)):
            key = (min(u, v), max(u, v))
            edges.setdefault(key, count + len(edges))
            opposite.setdefault(key, []).append(w)
    values = np.hstack([points, weights])
    new = np.zeros((count + len(edges), values.shape[1]))
    near, rim = [set() for _ in range(count)], [[] for _ in range(count)]
    for (u, v), at in edges.items():
        near[u].add(v)
        near[v].add(u)
        across = opposite[(u, v)]
        if len(across) == 2:
            new[at] = 0.375 * (values[u] + values[v]) + 0.125 * (values[across[0]] + values[across[1]])
        else:  # the open wrist
            new[at] = 0.5 * (values[u] + values[v])
            rim[u].append(v)
            rim[v].append(u)
    for i in range(count):
        if len(rim[i]) == 2:
            new[i] = 0.75 * values[i] + 0.125 * (values[rim[i][0]] + values[rim[i][1]])
        elif rim[i] or not near[i]:
            new[i] = values[i]
        else:
            n = len(near[i])
            beta = (0.625 - (0.375 + 0.25 * np.cos(2 * np.pi / n)) ** 2) / n
            new[i] = (1 - n * beta) * values[i] + beta * values[list(near[i])].sum(axis=0)
    return new[:, :3], new[:, 3:], edges


def normals_of(points, faces):
    a, b, c = (points[faces[:, i]] for i in range(3))
    face = np.cross(b - a, c - a)  # length = twice the area, so large faces weigh more
    result = np.zeros_like(points)
    for i in range(3):
        np.add.at(result, faces[:, i], face)
    return result / np.maximum(np.linalg.norm(result, axis=1, keepdims=True), 1e-12)


def volume(points, faces):
    a, b, c = (points[faces[:, i]] for i in range(3))
    return float(np.einsum("ij,ij->i", a, np.cross(b, c)).sum() / 6)


def area(points, faces):
    a, b, c = (points[faces[:, i]] for i in range(3))
    return float(np.linalg.norm(np.cross(b - a, c - a), axis=1).sum() / 2)


def smooth(source, output, side):
    name = f"{side}HandHumanoid"
    doc = json.loads((source / f"{name}.gltf").read_text(encoding="utf-8"))
    blob = (source / f"{name}.bin").read_bytes()
    primitive = doc["meshes"][0]["primitives"][0]
    slots = primitive["attributes"]
    faces = read(doc, blob, primitive["indices"]).astype(int).reshape(-1, 3)
    if len(faces) != SOURCE_TRIANGLES:
        raise SystemExit(f"{name}: expected the unmodified upstream mesh, found {len(faces)} triangles")
    points = read(doc, blob, slots["POSITION"]).astype(float)
    normals = read(doc, blob, slots["NORMAL"]).astype(float)
    uvs = read(doc, blob, slots["TEXCOORD_0"]).astype(float)
    joints = read(doc, blob, slots["JOINTS_0"]).astype(int)
    shares = read(doc, blob, slots["WEIGHTS_0"]).astype(float)
    bones = len(doc["skins"][0]["joints"])
    full = np.zeros((len(points), bones))
    for i in range(4):
        np.add.at(full, (np.arange(len(points)), joints[:, i]), shares[:, i])
    first, welded = weld(points)
    solid = welded[faces]
    keep = np.array([len(set(f)) == 3 for f in solid])
    solid, corners = solid[keep], faces[keep]
    base = points[first]
    new_points, new_weights, edges = loop(base, full[first], solid)
    triangles, corner_uvs = [], []
    for f, c in zip(solid, corners):
        mid = [edges[(min(f[i], f[(i + 1) % 3]), max(f[i], f[(i + 1) % 3]))] for i in range(3)]
        uv = [uvs[i] for i in c]
        half = [(uv[i] + uv[(i + 1) % 3]) / 2 for i in range(3)]
        for ids, coords in (((f[0], mid[0], mid[2]), (uv[0], half[0], half[2])), ((mid[0], f[1], mid[1]), (half[0], uv[1], half[1])),
                            ((mid[2], mid[1], f[2]), (half[2], half[1], uv[2])), ((mid[0], mid[1], mid[2]), (half[0], half[1], half[2]))):
            triangles.append(ids)
            corner_uvs.append(coords)
    triangles = np.array(triangles)
    new_normals = normals_of(new_points, triangles)
    # Loop pulls a closed shape inwards, and thin fingers show it: give back the lost thickness.
    lost = (abs(volume(base, solid)) - abs(volume(new_points, triangles))) / area(new_points, triangles)
    outward = np.sign(np.einsum("ij,ij->i", normals_of(base, solid), normals[first]).sum())
    new_points = new_points + new_normals * lost * outward
    new_normals = new_normals * outward
    # Split again where the texture has a seam.
    table, index = {}, []
    for ids, coords in zip(triangles, corner_uvs):
        for i, uv in zip(ids, coords):
            index.append(table.setdefault((int(i), round(float(uv[0]), 6), round(float(uv[1]), 6)), len(table)))
    rows = list(table)
    at = np.array([r[0] for r in rows])
    order = np.argsort(-new_weights[at], axis=1, kind="stable")[:, :4]
    top = np.take_along_axis(new_weights[at], order, axis=1)
    top = top / top.sum(axis=1, keepdims=True)
    order = np.where(top > 0, order, 0)
    # Fingers point along -Z at rest, so the open wrist is the largest Z.
    inside = np.clip((new_points[:, 2].max() - new_points[:, 2]) / WRIST_FADE, 0, 1)[at]
    colours = np.stack([inside, inside, inside, np.ones_like(inside)], axis=1).astype("<f4")
    parts = {"POSITION": new_points[at].astype("<f4"), "NORMAL": new_normals[at].astype("<f4"),
             "TEXCOORD_0": np.array([r[1:] for r in rows], "<f4"), "JOINTS_0": order.astype("u1"), "WEIGHTS_0": top.astype("<f4")}
    binds = read(doc, blob, doc["skins"][0]["inverseBindMatrices"]).astype("<f4")
    accessors, views, data = [], [], bytearray()

    def add(values, kind, component, **extra):
        while len(data) % 4:
            data.append(0)
        views.append({"buffer": 0, "byteLength": values.nbytes, "byteOffset": len(data)})
        data.extend(values.tobytes())
        accessors.append({"bufferView": len(views) - 1, "componentType": component, "count": len(values), "type": kind, **extra})
        return len(accessors) - 1

    spot = parts["POSITION"]
    primitive["attributes"] = {
        "POSITION": add(spot, "VEC3", 5126, min=spot.min(axis=0).tolist(), max=spot.max(axis=0).tolist()),
        "NORMAL": add(parts["NORMAL"], "VEC3", 5126), "TEXCOORD_0": add(parts["TEXCOORD_0"], "VEC2", 5126),
        "COLOR_0": add(colours, "VEC4", 5126),
        "JOINTS_0": add(parts["JOINTS_0"], "VEC4", 5121), "WEIGHTS_0": add(parts["WEIGHTS_0"], "VEC4", 5126)}
    primitive["indices"] = add(np.array(index, "<u2"), "SCALAR", 5123)
    doc["skins"][0]["inverseBindMatrices"] = add(binds, "MAT4", 5126)
    doc["accessors"], doc["bufferViews"] = accessors, views
    doc["buffers"] = [{"byteLength": len(data), "uri": f"{name}.bin"}]
    output.mkdir(parents=True, exist_ok=True)
    (output / f"{name}.bin").write_bytes(bytes(data))
    (output / f"{name}.gltf").write_bytes((json.dumps(doc, indent="\t") + "\n").encode("utf-8"))
    print(f"{name}: {len(faces)} -> {len(triangles)} triangles, {len(points)} -> {len(rows)} vertices, "
          f"thickness given back {lost * 1000:.2f} mm, {len(data)} bytes")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--source", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    options = parser.parse_args()
    for hand in ("Left", "Right"):
        smooth(options.source, options.output, hand)
