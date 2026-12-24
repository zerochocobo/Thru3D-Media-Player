"""Run the high-tier decoration library regression on an empty diagnostic install.

Use the same scene_import actions as Test-ScenePropsDevice, exclusively in
the isolated Gaussian app. Leave other libraries and settings alone.
"""
import argparse
import hashlib
import json
from pathlib import Path
import subprocess
import time

from device import Device, OUTPUT, PACKAGE
from report import assess

ROOM = "gs_room.glb"
SCAN = "dense.splat"
SOURCES = ("varied.ply", "double.ply", "large.ply", SCAN)
EXTRA = "room.splat"


def require(ok, reason):
    if not ok:
        raise RuntimeError(reason)


def source_id(name):
    # Same key as GaussianFile.source_id, verified before the test can delete a row.
    digest = hashlib.sha256()
    with (OUTPUT / name).open("rb") as stream:
        for block in iter(lambda: stream.read(1 << 20), b""):
            digest.update(block)
    return digest.hexdigest()[:32]


def build_room(godot):
    root = Path(__file__).resolve().parents[2]
    OUTPUT.mkdir(parents=True, exist_ok=True)
    subprocess.run([godot, "--headless", "--xr-mode", "off", "--audio-driver", "Dummy",
                    "--path", str(root / "app/godot"), "--script", str(Path(__file__).with_name("room.gd")),
                    "--", str(OUTPUT / ROOM)], check=True, timeout=120)


class Library:
    def __init__(self, device, gaussian=False):
        self.device = device
        self.gaussian = gaussian
        self.room = SCAN if gaussian else ROOM
        self.copies = 4 if gaussian else 3
        self.scene_id = None
        self.items = {}

    def source(self, filename):
        dev = self.device
        path = dev.shell("run-as", PACKAGE, "pwd") + "/files/" + filename
        require(path.startswith("/data/") and "/" + PACKAGE + "/files/" in path, "Not a private fixture")
        size = int(dev.shell("run-as", PACKAGE, "stat", "-c", "%s", path))
        require(size == (OUTPUT / filename).stat().st_size, "Re-upload the generated fixtures first")
        return dict(name=filename, uri="file://" + path, bytes=size)

    def scene(self, step="state", **params):
        return self.device.scene("library", step=step, **params)

    def prop(self, step="state", **params):
        return self.device.scene("prop", step=step, **params)

    def check(self, record, count, copies):
        decor = record["decor"]
        require(record["scene"] == self.scene_id and decor["place"] == "scene:" + self.scene_id
                and decor["available"] and decor["load"]["scene"] == (0 if self.gaussian else 79944), "Unexpected scene")
        require({w["name"]: w["id"] for w in decor["rows"]} == self.items and len(decor["rows"]) == len(self.items),
                "Decoration library changed")
        require(len(record["props"]) == len(record["saved"]) == count
                and all(p["id"] in self.items.values() for p in record["props"])
                and all(p["item"] in self.items.values() for p in record["saved"]), "Unexpected placement")
        require(sum(int(p["cached"]) for p in record["props"] if p["kind"] == "gaussian") == copies,
                "Wrong number of shared models")

    def prepare(self):
        state = self.scene()
        data = self.prop()
        require(not any(state[k] for k in ("active", "rows", "pending", "busy"))
                and data["background"] == "dark" and not data["scene"] and not data["decor"]["rows"]
                and not data["props"] and not data["saved"], "Need the dark background and two empty libraries")
        sources = {name: self.source(name) for name in (*SOURCES, EXTRA)}
        if not self.gaussian:
            self.device.upload_file(OUTPUT / ROOM)
            sources[ROOM] = self.source(ROOM)
        state = self.scene("add", **sources[self.room])
        for _ in range(12):
            if state["active"] and not state["pending"] and len(state["rows"]) == 1 and state["rows"][0]["thumb"]:
                break
            state = self.scene()
        require(len(state["rows"]) == 1 and state["rows"][0]["name"] == self.room and state["gaussian"] == self.gaussian
                and state["active"] == state["rows"][0]["id"] and state["rows"][0]["thumb"], "Room not ready")
        self.scene_id = state["active"]
        if self.gaussian:
            require(self.scene_id == source_id(self.room) and state["floor_ready"] and state["can_walk"],
                    "Unexpected scan or missing ground")
        self.check(self.prop(), 0, 0)
        for name, source in sources.items():
            record = self.prop("add", **source)
            rows = record["decor"]["rows"]
            self.items[name] = next(row["id"] for row in rows if row["name"] == name)
            if name != ROOM:
                require(self.items[name] == source_id(name), "Unexpected Gaussian source")
            if name == EXTRA:
                self.check(record, 4, 0)
                require("Too many Gaussian" in str(record["decor"]["notice"]), "Expected resident rejection")
            else:
                self.check(record, 5 if name == ROOM else len(self.items), 0)
        for index, filename in enumerate(SOURCES[:self.copies], 1):
            self.check(self.prop("put", title=Path(filename).stem), 8 - self.copies + index, index)
        self.prop("mode", on=False)
        record = self.prop("put", title="dense")
        self.check(record, 8, self.copies)
        require("Too many" in str(record["decor"]["notice"]), "Expected count rejection")
        require(all(w["thumb"] for w in record["decor"]["rows"] if w["placed"]), "Missing card")
        require(record["reserved_splats"] == (4 + self.copies) * 300000 and 4700000 <= record["resident_splats"] <= 4800000,
                "Unexpected placement or memory budget")
        return record

    def clear(self):
        # Only run after the whole setup has passed, and verify identities
        # again before removing anything created in this process.
        record = self.prop("menu", on=False)
        self.check(record, 8, self.copies)
        state = self.scene()
        require(state["active"] == self.scene_id and [x["id"] for x in state["rows"]] == [self.scene_id],
                "Room changed")
        self.prop("mode", on=False)
        cleared = self.prop("take", which="all")
        self.check(cleared, 0, 0)
        for row in cleared["decor"]["rows"]:
            name = row["name"]
            removed = self.prop("remove", title=Path(name).stem)
            self.items.pop(name)
            self.check(removed, 0, 0)
        state = self.scene("off")
        require(not state["active"] and [x["id"] for x in state["rows"]] == [self.scene_id], "Room changed")
        state = self.scene("remove", title=Path(self.room).stem)
        require(not state["rows"] and self.prop()["background"] == "dark", "Cleanup incomplete")

    def center(self, record):
        # The unworn headset can be facing sideways. Measure three room
        # displacements in head space and invert the orthonormal basis.
        def shift(vector):
            require(self.scene("shift", offset=vector)["active"] == self.scene_id, "Room not active")
            current = self.prop()
            self.check(current, 8, self.copies)
            return current["from_head"][0][:3]

        pos = record["from_head"][0][:3]
        basis = []
        for i in range(3):
            axis = [0., 0., 0.]
            axis[i] = .32
            nxt = shift(axis)
            row = [(x - y) / .32 for x, y in zip(nxt, pos)]
            require(abs(1 - sum(x*x for x in row)) < .08, "Headset moved during setup")
            basis.append(row)
            pos = nxt
        goal = [0., -.06, -.8]
        delta = [x - y for x, y in zip(goal, pos)]
        move = [sum(x*y for x, y in zip(row, delta)) for row in basis]
        require(max(abs(x) for x in move) < 2., "Fixture is too far away")
        end = shift(move)
        require(max(abs(a - b) for a, b in zip(end, goal)) < .12, "Centering failed")

    def measure(self, stream, seconds, require_video=False):
        initial = self.prepare()
        try:
            self.prop("mode", on=False)
            self.center(initial)
            for opened in (False, True):
                self.check(self.prop("menu", on=opened), 8, self.copies)
                if self.gaussian:
                    room = self.device.profile(active_scene=True, seconds=seconds, warmup=5,
                                               require_video=require_video, require_hidden=True)
                    room["test"] = "scan-menu" if opened else "scan"
                    print(json.dumps(room), file=stream, flush=True)
                    require(room["scenery_menu"] == opened and room["points"][0] > 0 and room["decor_drawn"] > 0
                            and room["native"] and room["video"] == require_video,
                            "Unexpected room, decorations or playback state")
                    print(room["test"], round(room["fps"], 1), "fps", int(room["points"][0]), "room points",
                          "stale", room["runtime"]["stale"], assess(room), flush=True)
                data = self.device.profile(placed=True, seconds=seconds, warmup=5,
                                           require_video=require_video, require_hidden=True)
                data["test"] = "decor-menu" if opened else "decor"
                print(json.dumps(data), file=stream, flush=True)
                require(data["video"] == require_video and data["scenery_menu"] == opened and data["points"][0] > 0
                        and len(data["models"]) == 4 + self.copies
                        and data["reused"] == self.copies and data["resident_total"] == initial["resident_splats"],
                        "Unexpected playback, menu, models or visible points")
                print(data["test"], round(data["fps"], 1), "fps", int(data["points"][0]), "points",
                      "stale", data["runtime"]["stale"], assess(data), flush=True)
        finally:
            self.clear()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("serial")
    parser.add_argument("--seconds", type=int, default=20, choices=range(4, 91), metavar="4-90")
    parser.add_argument("--godot", default="godot_console")
    parser.add_argument("--gaussian-room", action="store_true",
                        help="Use the dense walkable scan and eight Gaussian decorations instead of the GLB")
    parser.add_argument("--require-video", action="store_true",
                        help="Require an already playing test clip to advance throughout the run")
    parser.add_argument("--keep-awake", action="store_true",
                        help="Temporarily simulate wear on an unattended Quest")
    args = parser.parse_args()
    if not args.gaussian_room:
        build_room(args.godot)
    folder = OUTPUT.parent / "device"
    folder.mkdir(exist_ok=True, parents=True)
    path = folder / time.strftime("mixed-%Y%m%d-%H%M%S.jsonl")
    print(path, flush=True)
    device = Device(args.serial)
    with path.open("x", encoding="utf8") as stream, device.session(args.keep_awake, True):
        device.command("hide_menus")
        device.command("perf_tune", quiet=True)
        Library(device, args.gaussian_room).measure(stream, args.seconds, args.require_video)


if __name__ == "__main__":
    main()
