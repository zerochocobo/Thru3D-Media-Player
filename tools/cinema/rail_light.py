"""Gives the thin parts of the handrails the light of the capping under them.

A face of the 45 mm tube is a fraction of a texel wide on the light map, so what it showed was
whatever lies next to it there: dark blots along the rail. The top of the capping is one long face a
side with light of its own. Tube, supports and edges read it at their own place along the aisle;
`cinema_metal.gdshader` adds the shape from their normals. Plain Python, run on the model before it
is installed; a second run changes nothing.

    python tools/cinema/rail_light.py <cinema.glb> [<cinema.glb> ...]
"""
import json
import struct
import sys
from pathlib import Path

import numpy as np

KINDS = {5123: "<u2", 5125: "<u4", 5126: "<f4"}
WIDTH = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4}
END = .15       # metres kept clear of the ends of the capping
ACROSS = .85    # of its width, beyond the flanges: their shadows would come back as a dark ring at every support


def steady(path):
    data = bytearray(Path(path).read_bytes())
    length = struct.unpack_from("<I", data, 12)[0]
    tree = json.loads(data[20:20 + length])

    def view(index):
        a = tree["accessors"][index]; v = tree["bufferViews"][a["bufferView"]]; kind = np.dtype(KINDS[a["componentType"]])
        assert v.get("byteStride", kind.itemsize * WIDTH[a["type"]]) == kind.itemsize * WIDTH[a["type"]], "interleaved model"
        start = 28 + length + v.get("byteOffset", 0) + a.get("byteOffset", 0)
        return np.frombuffer(data, kind, a["count"] * WIDTH[a["type"]], start).reshape(a["count"], -1)

    parts = [p for m in tree["meshes"] for p in m["primitives"]
             if tree["materials"][p["material"]]["name"].split(".")[0].removeprefix("Hall") == "Rail"]
    assert len(parts) == 1, f"{len(parts)} handrail surfaces"
    place, spot = view(parts[0]["attributes"]["POSITION"]), view(parts[0]["attributes"]["TEXCOORD_1"])
    triangles = view(parts[0]["indices"]).reshape(-1, 3).astype(int)
    a, b = spot[triangles[:, 1]] - spot[triangles[:, 0]], spot[triangles[:, 2]] - spot[triangles[:, 0]]
    area = np.abs(a[:, 0] * b[:, 1] - a[:, 1] * b[:, 0])
    changed = 0
    for side in (-1, 1):
        here = place[triangles[:, 0], 0] * side > 0
        top = np.unique(triangles[np.argsort(np.where(here, area, 0))[-2:]])    # two triangles, one face
        assert len(top) == 4, f"{len(top)} corners on the capping"
        # Flat and straight, so its place on the map is a plain function of x and z.
        rule = np.linalg.lstsq(np.c_[place[top][:, [0, 2]], np.ones(4)], spot[top], rcond=None)[0]
        mine = np.setdiff1d(triangles[here], top); changed += len(mine)
        z = np.clip(place[mine, 2], place[top, 2].min() + END, place[top, 2].max() - END)
        near, far = sorted(place[top, 0], key=abs)[::3]
        spot[mine] = np.c_[np.full(len(z), near + (far - near) * ACROSS), z, np.ones(len(z))] @ rule
    low, high = spot.min(0), spot.max(0)
    a = tree["accessors"][parts[0]["attributes"]["TEXCOORD_1"]]
    assert "min" not in a or (np.allclose(a["min"], low) and np.allclose(a["max"], high)), "bounds would change"
    Path(path).write_bytes(data)
    print("RAIL_LIGHT", Path(path).parent.name, changed, "of", len(place), "corners read the capping", flush=True)


if __name__ == "__main__":
    for name in sys.argv[1:]: steady(name)
