"""Draws the distant chairs of an installed hall from the near ones.

A run of up to four chairs ships twice: `Seats_XXy_near`, and `Seats_XXy_far` for viewers some
rows away. Baked apart, the two never quite agreed, and the exchange showed whenever a head
moved. Here every point of the far chair takes its baked light from the near chair, so both look
the same where they meet. Plain Python: a changed far chair needs no new light bake.

    python tools/cinema/far_chairs.py grand scope studio
"""
import json
import struct
import sys
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parent))
import lounge_seat

HALLS = Path(__file__).resolve().parents[2] / "app/godot/environments"
KINDS = {5123: np.uint16, 5125: np.uint32, 5126: np.float32}
WIDTH = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4}
# How much a step across the texture counts beside a step across the chair, in metres.
CLOTH = 4.0


def chair(style, end):
    """Points, texture places and triangles of one far chair in glTF axes."""
    verts, faces, uvs = lounge_seat.raw_mesh(style, 1, end)
    known, points, places, triangles = {}, [], [], []
    for face, corners in zip(faces, uvs):
        ring = []
        for index, uv in zip(face, corners):
            key = index, round(uv[0], 7), round(uv[1], 7)
            if key not in known:
                known[key] = len(points)
                x, y, z = verts[index]
                points.append((x, z, -y)); places.append((uv[0], 1 - uv[1]))
            ring.append(known[key])
        for k in range(1, len(ring) - 1):
            a, b, c = ring[0], ring[k], ring[k + 1]
            if len({points[a], points[b], points[c]}) == 3: triangles.append((a, b, c))
    return np.array(points), np.array(places), np.array(triangles, dtype=np.int64)


def nearest(known, wanted, count=3):
    """Distances and numbers of the nearest known points. Blender's Python has no scipy."""
    square = (wanted ** 2).sum(1)[:, None] + (known.astype(np.float64) ** 2).sum(1)[None] - 2 * wanted @ known.T.astype(np.float64)
    pick = np.argpartition(square, count, axis=1)[:, :count]
    away = np.linalg.norm(known[pick] - wanted[:, None], axis=2)
    order = np.argsort(away, axis=1)
    return np.take_along_axis(away, order, 1), np.take_along_axis(pick, order, 1)


def compact(key, values):
    """Places on the texture and light in sixteen bits; TEXCOORD_3 also says which chair, in metres."""
    if key not in ("TEXCOORD_0", "TEXCOORD_1", "TEXCOORD_2"): return values
    assert values.min() > -1e-4 and values.max() < 1.0001, key
    return np.rint(np.clip(values, 0, 1) * 65535).astype(np.uint16)


def redraw(path, style):
    raw = path.read_bytes()
    length = struct.unpack_from("<I", raw, 12)[0]
    data = json.loads(raw[20:20 + length])
    blob = raw[28 + length:]
    views, accessors = data["bufferViews"], data["accessors"]

    def read(index):
        a = accessors[index]; view = views[a["bufferView"]]; kind, wide = KINDS[a["componentType"]], WIDTH[a["type"]]
        assert "byteStride" not in view or view["byteStride"] == kind().nbytes * wide
        values = np.frombuffer(blob, kind, a["count"] * wide, view.get("byteOffset", 0) + a.get("byteOffset", 0)).reshape(-1, wide)
        return (values / 65535.0).astype(np.float32) if a.get("normalized") and wide == 2 else values

    seat, console = chair(style, False), chair(style, True)
    meshes = {mesh["name"]: mesh for mesh in data["meshes"]}
    fresh, worst, drawn = {}, 0.0, 0
    for name, mesh in meshes.items():
        if not name.endswith("_far"): continue
        near = meshes[name[:-4] + "_near"]["primitives"][0]["attributes"]
        source = {key: read(index) for key, index in near.items()}
        at, cloth, slots = source["POSITION"], source["TEXCOORD_0"], source["TEXCOORD_3"][:, 1]
        # One point can carry several lights: a board's hanging edge is black under its lit face, and
        # so is one side of some seams. The highest and then brightest of them speaks for the place.
        _, group = np.unique(np.hstack([at[:, ::2], cloth]).round(5), axis=0, return_inverse=True)
        light = source["COLOR_0"].astype(np.int64)[:, :3].sum(1)
        order = np.lexsort((light, at[:, 1].round(4), group.ravel()))
        last_of = np.append(np.diff(group.ravel()[order]) != 0, True)
        face = np.zeros(len(at), dtype=bool); face[order[last_of]] = True
        parts = [(seat, float(x)) for x in np.unique(slots.round(4))]
        last = max(x for _, x in parts)
        if at[:, 0].max() - last > lounge_seat.PITCH / 2 - .05: parts.append((console, last))
        out = {key: [] for key in source}; indices, count = [], 0
        for (points, places, triangles), x in parts:
            ended = points is console[0]
            placed = points + (x + (lounge_seat.PITCH / 2 if ended else 0), 0, 0)
            own = np.abs(slots - x) < 1e-3
            wanted = np.hstack([placed, places * CLOTH])
            owned = np.flatnonzero(own & face)
            away, pick = nearest(np.hstack([at[owned], cloth[owned] * CLOTH]), wanted)
            pick = owned[pick]
            worst = max(worst, float(np.linalg.norm(at[pick[:, 0]] - placed, axis=1).max()))
            share = 1 / np.maximum(away, 1e-6) ** 2
            # A point of the near chair itself, the brightest where several coincide.
            owned = np.flatnonzero(own)
            away, twin = nearest(np.hstack([at[owned], cloth[owned] * CLOTH]), wanted)
            twin = owned[twin]
            best = np.where(away < 2e-4, light[twin], -1).argmax(1)
            exact = away[:, 0] < 2e-4
            pick[exact, 0] = twin[exact, best[exact]]
            share[exact] = (1, 0, 0)
            share /= share.sum(1, keepdims=True)
            for key, values in source.items():
                if key == "POSITION": new = placed
                elif key == "TEXCOORD_0": new = places
                else:
                    new = (values[pick].astype(np.float64) * share[..., None]).sum(1)
                    if key == "TEXCOORD_3": new[:, 1] = slots[owned[0]]
                    if values.dtype == np.uint16: new = np.rint(new)
                out[key].append(new.astype(values.dtype))
            indices.append(triangles + count); count += len(points)
        primitive = mesh["primitives"][0]
        indices = np.concatenate(indices).astype(np.uint16)
        assert count < 65536
        for key, index in primitive["attributes"].items(): fresh[index] = compact(key, np.concatenate(out[key]))
        for key, index in near.items(): fresh[index] = compact(key, source[key])
        fresh[primitive["indices"]] = indices.reshape(-1, 1)
        drawn += len(indices)

    # Everything else keeps its bytes; the exporter gives each accessor a view of its own.
    owner = {a["bufferView"]: i for i, a in enumerate(accessors)}
    assert len(owner) == len(accessors)
    packed = bytearray()
    for number, view in enumerate(views):
        index = owner.get(number)
        start = view.get("byteOffset", 0)
        content = blob[start:start + view["byteLength"]]
        if index in fresh:
            values, a = fresh[index], accessors[index]
            content = values.tobytes()
            a["count"] = len(values)
            a["componentType"] = {np.dtype(kind): code for code, kind in KINDS.items()}[values.dtype]
            if a["type"] == "VEC2" and values.dtype == np.uint16: a["normalized"] = True
            if "min" in a: a["min"], a["max"] = values.min(0).astype(float).tolist(), values.max(0).astype(float).tolist()
        view["byteOffset"], view["byteLength"] = len(packed), len(content)
        packed += content + bytes(-len(content) % 4)
    data["buffers"][0]["byteLength"] = len(packed)
    header = json.dumps(data, separators=(",", ":")).encode()
    header += b" " * (-len(header) % 4)
    ready = path.with_name("far_" + path.name + ".tmp")
    ready.write_bytes(struct.pack("<4sIII4s", b"glTF", 2, 28 + len(header) + len(packed), len(header), b"JSON") + header
                      + struct.pack("<I4s", len(packed), b"BIN\0") + packed)
    ready.replace(path)
    print("FAR_CHAIRS %s: %d triangles, light taken from at most %.1f mm away" % (style, drawn, worst * 1000))


if __name__ == "__main__":
    for style in sys.argv[1:] or ("grand", "scope", "studio"):
        redraw(HALLS / (style + "_cinema") / "cinema.glb", style)
