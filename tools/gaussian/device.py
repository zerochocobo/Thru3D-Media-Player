"""Profile the isolated Gaussian diagnostic package. No production data or settings."""
import argparse
from contextlib import contextmanager
import json
import re
import shlex
import statistics
import subprocess
import time
import uuid
from fixtures import OUTPUT, create

PACKAGE = "com.wapok.thru3d.gaussian"
RECEIVER = PACKAGE + "/org.vrpassthroughplayer.plugin.DebugDiagnosticsReceiver"
ACTION = "com.wapok.thru3d.DEBUG_PLAYER_MPV"
FIXTURES = ("room.splat", "dense.splat", "double.ply", "varied.ply", "large.ply")


class InactiveXR(RuntimeError):
    """The timed interval was interrupted. Never reuse any of its frames."""


class Device:
    def __init__(self, serial):
        self.prefix = ["adb", "-s", serial]

    def run(self, *args, stdin=None, check=True):
        result = subprocess.run([*self.prefix, *args], stdin=stdin or subprocess.DEVNULL,
                                capture_output=True, timeout=100, check=check)
        return result.stdout.decode("utf8", "replace").strip()

    def shell(self, *args):
        return self.run("shell", shlex.join(args))

    def upload(self):
        create()
        for name in FIXTURES:
            path = OUTPUT / name
            self.upload_file(path)

    def upload_file(self, path, name=None):
        # Some Windows adb builds treat 0x1a as EOF on stdin. Let the
        # device shell open the pushed file before switching to the app UID.
        name = name or path.name
        if not re.fullmatch(r"[A-Za-z0-9_-]+\.[a-z0-9]+", name):
            raise ValueError("Invalid fixture name")
        temp = "/data/local/tmp/gs-" + uuid.uuid4().hex
        self.run("push", str(path), temp)
        try:
            self.run("shell", f"run-as {PACKAGE} sh -c 'cat >files/{name}' < {temp}")
            size = self.shell("run-as", PACKAGE, "stat", "-c", "%s", "files/" + name)
            if int(size) != path.stat().st_size:
                raise RuntimeError("Incomplete test file " + name)
        finally:
            self.shell("rm", "-f", temp)

    @contextmanager
    def inspection_copy(self, path):
        """Use only in an active diagnostic session. Never replace a user's model."""
        if path.suffix.lower() != ".ply" or not path.is_file() or not 0 < path.stat().st_size <= 128 << 20:
            raise ValueError("Expected a viewer PLY within the file limit")
        name = "gs_" + uuid.uuid4().hex + ".ply"
        try:
            self.upload_file(path, name)
            yield name
        finally:
            self.shell("run-as", PACKAGE, "rm", "-f", "files/" + name)

    def command(self, operation, **params):
        out = self.shell("am", "broadcast", "-n", RECEIVER, "-a", ACTION,
                         "--es", "request", "gs_" + uuid.uuid4().hex, "--es", "operation", operation,
                         "--es", "params", json.dumps(params, separators=(",", ":")))
        if "Exception" in out:
            raise RuntimeError(out)

    def status(self):
        # Same debug-only private command channel as Test-QuestHybridDevice.
        folder = "files/store_capture/"
        key = "gs_" + uuid.uuid4().hex
        message = json.dumps(dict(id=key, operation="status"))
        self.shell("run-as", PACKAGE, "sh", "-c",
                   f"mkdir -p {folder} && printf %s {shlex.quote(message)} > {folder}next.json && "
                   f"mv {folder}next.json {folder}request.json")
        for _ in range(40):
            time.sleep(.25)
            raw = self.run("exec-out", "run-as", PACKAGE, "cat", folder + "response.json", check=False)
            try:
                response = json.loads(raw)
                if response.get("id") == key:
                    return response
            except ValueError:
                pass
        raise RuntimeError("No response from the isolated benchmark app")

    @contextmanager
    def session(self, awake=False, full_resolution=False, ignore_hands=False):
        active = self.shell("dumpsys", "activity", "activities")
        top = [line for line in active.splitlines() if "topResumedActivity=" in line]
        if not any(PACKAGE + "/" in line for line in top):
            # An unworn Quest can leave every activity paused between two
            # suites. Only resume when our app was the last foreground task.
            paused = next((line for line in active.splitlines() if "mLastPausedActivity:" in line), "")
            if (not awake or top or PACKAGE + "/" not in paused
                    or "mWakefulness=Asleep" not in self.shell("dumpsys", "power")):
                raise RuntimeError("Start the isolated Gaussian app and wait for its menu first")
        restore = {}
        try:
            if awake:
                self.shell("am", "broadcast", "-a", "com.oculus.vrpowermanager.prox_close")
                if not top:
                    for _ in range(10):
                        active = self.shell("dumpsys", "activity", "activities")
                        if any("topResumedActivity=" in line and PACKAGE + "/" in line
                               for line in active.splitlines()):
                            break
                        time.sleep(.4)
                    else:
                        raise RuntimeError("Isolated app did not resume")
            for _ in range(24):
                state = self.status()
                if state.get("head_tracked") and state.get("xr_state") == "session_focussed":
                    break
                time.sleep(.5)
            else:
                raise RuntimeError("No tracked XR session")
            options = {}
            if full_resolution:
                options["render_fraction"] = 1.
                restore["render_fraction"] = -1.
            if ignore_hands:
                options["ignore_hands"] = True
                restore["ignore_hands"] = False
            if options:
                self.command("perf_tune", quiet=True, **options)
            yield
        finally:
            try:
                if restore:
                    self.command("perf_tune", quiet=True, **restore)
            finally:
                if awake:
                    self.shell("am", "broadcast", "-a", "com.oculus.vrpowermanager.automation_disable")

    def scene(self, action, **params):
        token = "gs" + uuid.uuid4().hex[:12]
        self.command("scene_import", action=action, label=token, **params)
        # Each debug command reenables periodic player reports. Disable
        # those after the scene command so their stalls do not skew video.
        self.command("perf_tune", quiet=True)
        end = time.monotonic() + 130 + params.get("seconds", 6) + params.get("warmup", 3)
        path = f"files/diagnostics/scene_import_{token}.json"
        while time.monotonic() < end:
            text = self.run("exec-out", "run-as", PACKAGE, "cat", path, check=False)
            if text.startswith("{"):
                try:
                    record = json.loads(text)
                    break
                except json.JSONDecodeError:
                    pass
            time.sleep(.6)
        else:
            raise TimeoutError("No diagnostic response for " + token)
        return record

    def profile(self, *, require_video=False, require_hidden=False, **params):
        if require_video:
            position = int(self.status().get("video", {}).get("display_position_ms", -1))
            if position < 0:
                raise RuntimeError("No active playback position")
        start = int(self.shell("date", "+%s"))
        record = self.scene("gaussian_bench", **params)
        if record.get("error"):
            raise RuntimeError(record["error"])
        if params.get("inspection"):
            if record.get("video"):
                raise RuntimeError("Unexpected video playback during inspection")
            count = record.get("drawn", 0)
            eligible = record.get("candidates")
            if params["inspection"] in ("flow", "half", "q75"):
                limit = record.get("point_limit", 0)
                if eligible is None or not 0 < limit <= record["resident"] or count != min(eligible, limit):
                    raise RuntimeError("Invalid viewer point limit")
                eligible = count
            if params["inspection"] in ("distance", "balanced") and params.get("pose") in ("distant", "middle", "large_far"):
                if eligible is None or count > eligible or count * 2 < eligible:
                    raise RuntimeError("Invalid distance selection")
                eligible = record.get("eligible")
            if (record.get("variant") != params["inspection"] or not record.get("order_sha")
                    or count <= 0 or eligible != count or record.get("changes") != 0
                    or not record.get("points") or any(x != count for x in record["points"])):
                raise RuntimeError("Missing or incomplete frozen inspection")
            if params.get("capture") and not all(record.get("pixels", {}).get(eye) for eye in ("left", "right")):
                raise RuntimeError("Missing stereo readback")
        # Startup can reopen the library after the hide command. This is
        # independent of the scene menu deliberately opened by mixed.py.
        if require_hidden and record.get("menu") is not False:
            raise RuntimeError("The main menu was not hidden during the requested test")
        if not record.get("tracked", False) or (record["gpu"] and record["gpu"][0] < .05 and record["points"][-1]):
            raise InactiveXR("Inactive XR rendering, discard this sample")
        pid = self.shell("pidof", PACKAGE).split()[0]
        if params.get("inspection"):
            errors = self.run("logcat", "-d", "--pid=" + pid, "-v", "epoch", "-s", "godot")
            for line in errors.splitlines():
                if (re.match(r"\d+\.", line) and float(line.split()[0]) >= start and
                        re.search(r"SHADER ERROR|SCRIPT ERROR|[Ss]hader.*(?:failed|error)", line)):
                    raise RuntimeError("Shader or script failed during inspection")
        raw = self.run("logcat", "-d", "--pid=" + pid, "-v", "epoch", "-s", "VrApi")
        lines = [line for line in map(str.strip, raw.splitlines()) if re.match(r"\d+\.", line) and
                 float(line.split()[0]) >= start and "FPS=" in line]
        recent = lines[-max(1, int(params.get("seconds", 6))-1):]
        actual = [int(m[1]) for row in recent if (m := re.search(r"FPS=(\d+)", row))]
        stale = [int(m[1]) for row in recent if (m := re.search(r"\bStale=(\d+)", row))]
        runtime_stale = sum(stale) if actual and len(stale) == len(actual) else None
        record["runtime"] = {"stale": runtime_stale, "frames": actual,
                             "median": statistics.median(actual) if actual else None, "log": lines}
        if params.get("active_scene") and not record.get("active_scene"):
            raise RuntimeError("The app did not measure the current Gaussian scene")
        if require_video:
            end = int(self.status().get("video", {}).get("display_position_ms", -1))
            if not record.get("video") or end - position < params.get("seconds", 6) * 500:
                raise RuntimeError("Playback was absent or did not advance")
            record["playback_ms"] = [position, end]
        record["case"] = params
        return record


def cases(sequence, seconds):
    if sequence in ("placed", "active"):
        # Observe live content without overriding a pose or draw budget.
        source = "placed" if sequence == "placed" else "active_scene"
        yield sequence, {source: True, "seconds": seconds, "warmup": 3}
        return
    if sequence == "compare":
        # Compare the shipping fallback to the native path. A fixed native
        # cap counts visible centres, while the fallback cap covers the file.
        motion = dict(seconds=seconds, sweep=22, walk=.15, warmup=5)
        for name, source, cap in (("grid", "double.ply", 120000), ("varied", "varied.ply", 120000),
                                  ("room", "room.splat", 120000), ("dense", "dense.splat", 300000)):
            for label, settings in (("compat", {"baseline": cap}), ("native-fixed", {"budget": cap}),
                                    ("native-auto", {})):
                if name == "room" and label == "native-fixed":
                    continue
                yield f"{label}-{name}", dict(motion, file=source, **settings)
                if name == "room":
                    yield f"{label}-room-near", dict(motion, z=1.1)
        return
    if sequence == "approach":
        for name, source, distance in (("double", "double.ply", .72), ("varied", "varied.ply", .5),
                                       ("room", "room.splat", 1.1), ("dense", "dense.splat", 1.1)):
            yield "front-" + name, dict(file=source, seconds=seconds, warmup=5)
            yield "approach-" + name, dict(seconds=seconds, dolly=distance, walk=.1, sweep=12, warmup=5)
            yield "back-" + name, dict(seconds=seconds, warmup=4)
        return
    if sequence == "placements":
        # Real limits. Vary one thing at a time, keeping the same camera
        # geometry and source file for the shared vs independent comparison.
        for name, options in (
                ("one", {}),
                ("four", {"copies": 4}),
                ("four-unique", {"copies": 4, "distinct": True}),
                ("eight", {"copies": 8}),
                ("eight-moving", {"copies": 8, "sweep": 24, "walk": .15}),
                ("eight-near", {"copies": 8, "z": 1.15}),
                ("eight-small", {"copies": 8, "size": .4}),
                ("eight-around", {"copies": 8, "around": True, "sweep": 155, "walk": .15}),
                ("eight-sparse", {"file": "room.splat", "copies": 8, "distinct": True}),
                ("four-dense", {"file": "dense.splat", "copies": 4, "distinct": True}),
                ("six-low", {"file": "large.ply", "copies": 6, "low": True}),
                ("four-low-unique", {"copies": 4, "low": True, "distinct": True})):
            params = dict(file="double.ply", copies=1, size=1.35, seconds=seconds, warmup=5)
            params.update(options)
            yield name, params
        return
    if sequence == "props":
        for n, cap in [(1, 150000), (1, 300000), (1, 600000), (2, 150000), (2, 300000),
                       (3, 300000), (4, 300000), (6, 240000), (8, 180000)]:
            yield f"prop-{n}x{cap}", dict(file="double.ply", copies=n, prop_cap=cap, seconds=seconds, warmup=4)
            yield f"prop-{n}x{cap}-moving", dict(sweep=21, walk=.15, seconds=seconds, warmup=2)
        yield "around", dict(file="double.ply", copies=6, prop_cap=240000, around=True,
                             sweep=155, seconds=seconds, warmup=3)
        return
    for source, label in (("room.splat", "room"), ("double.ply", "double"), ("dense.splat", "dense"),
                          ("varied.ply", "varied")):
        if sequence not in ("all", label):
            continue
        yield "legacy-" + label, dict(file=source, baseline=300000, seconds=seconds)
        fixed = [69280] if label == "room" else [120000, 300000, 600000, 1200000]
        for index, cap in enumerate(fixed):
            case = dict(budget=cap, seconds=seconds)
            if not index:
                case["file"] = source
            yield f"{label}-{cap}", case
        yield "adaptive-" + label, dict(file=source, seconds=seconds, warmup=5)
        yield "motion-" + label, dict(sweep=24, walk=.15, seconds=seconds, warmup=3)
        if label == "room":
            yield "near-room", dict(z=1.1, seconds=seconds, warmup=4)
        if label in ("double", "varied"):
            yield "near-" + label, dict(z=.5, seconds=seconds, warmup=4)


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("serial")
    ap.add_argument("suite", choices=("room", "double", "dense", "varied", "props", "placements",
                                      "compare", "approach", "placed", "active", "all", "one", "clear", "upload"))
    ap.add_argument("--seconds", type=float, default=8)
    ap.add_argument("--file", choices=FIXTURES)
    ap.add_argument("--inspection", choices=("original", "specialized", "stream", "wide", "pairs", "fused", "storage", "flat", "sprite", "compactpoint", "compactquad"))
    ap.add_argument("--pose", choices=("open", "hand", "max"))
    ap.add_argument("--capture", action="store_true", default=None, help="Hash two fixed on-device renders before timing")
    ap.add_argument("--budget", type=int, default=0)
    ap.add_argument("--baseline", type=int, default=0)
    ap.add_argument("--copies", type=int)
    ap.add_argument("--distinct", action="store_true")
    ap.add_argument("--kernel", type=int, choices=(0, 1, 2, 3, 4))
    ap.add_argument("--quality", type=float)
    ap.add_argument("--radius", type=float)
    ap.add_argument("--prop-cap", type=int)
    ap.add_argument("--around", action="store_true")
    ap.add_argument("--size", type=float, default=1.35)
    ap.add_argument("--warmup", type=float, default=3.)
    for key in ("sweep", "walk", "dolly", "x", "y", "z", "yaw"):
        ap.add_argument("--" + key, type=float, default=0.)
    ap.add_argument("--hide-menu", action="store_true")
    ap.add_argument("--keep-awake", action="store_true",
                    help="Temporarily simulate headset wear on an unattended Quest and restore it on exit")
    ap.add_argument("--full-resolution", action="store_true",
                    help="Disable the eye-buffer downshift only for this test")
    ap.add_argument("--require-video", action="store_true",
                    help="Fail if video is absent, paused or stops advancing")
    ap.add_argument("--low", action="store_true")
    ap.add_argument("--tag", default="bench")
    args = ap.parse_args()
    if not re.fullmatch("[A-Za-z0-9_-]+", args.tag):
        ap.error("Use an alphanumeric tag")
    if args.inspection or args.pose or args.capture:
        if (args.suite != "one" or not args.inspection or not args.file or args.copies or args.baseline or
                args.kernel is not None or args.budget or args.radius or args.quality or args.walk or args.sweep or args.dolly):
            ap.error("Inspection requires a single file and a frozen unmodified viewer pose")
    dev = Device(args.serial)
    if args.suite == "upload":
        dev.upload()
        return
    if args.suite == "clear":
        dev.command("scene_import", action="clear")
        return
    if not .2 <= args.seconds <= 90 or not .1 <= args.warmup <= 30:
        ap.error("Use 0.2–90 seconds and 0.1–30 warmup seconds")
    if args.suite != "one" and any((args.file, args.copies, args.distinct, args.kernel is not None, args.radius,
                                    args.quality, args.prop_cap, args.low, args.budget, args.baseline, args.around,
                                    args.walk, args.sweep, args.dolly, args.x, args.y, args.z, args.yaw,
                                    args.size != 1.35, args.warmup != 3.)):
        ap.error("Use the one suite to supply a custom test case")
    with dev.session(args.keep_awake, args.full_resolution):
        run_suite(args, dev)


def run_suite(args, dev):
    if args.hide_menu:
        dev.command("hide_menus")
    dev.command("perf_tune", quiet=True)
    options = {key: value for key, value in vars(args).items() if key not in
               {"serial", "suite", "tag", "hide_menu", "keep_awake", "full_resolution", "require_video"}
               and value is not None}
    items = [(args.tag, options)] if args.suite == "one" else cases(args.suite, args.seconds)
    folder = OUTPUT.parent / "device"
    folder.mkdir(exist_ok=True, parents=True)
    out = folder / (args.tag + "-" + time.strftime("%Y%m%d-%H%M%S") + ".jsonl")
    print(out, flush=True)
    with out.open("x", encoding="utf8") as f:
        for label, params in items:
            data = dev.profile(require_video=args.require_video, require_hidden=args.hide_menu, **params)
            if args.full_resolution and (data.get("fraction") != 1 or data.get("min_fraction", 1) != 1):
                raise RuntimeError("Render fraction changed during a fixed resolution test")
            data["test"] = label
            print(json.dumps(data), file=f, flush=True)
            print(label, round(data["fps"], 2), "fps", data["runtime"]["median"], "VrApi", data["late"],
                  "late", round(data["points"][0]), "pts", [round(x, 2) for x in data["gpu"][:2]], "gpu",
                  "scale", round(data["fraction"], 3), "support", round(data["radius"], 2), flush=True)


if __name__ == "__main__":
    main()
