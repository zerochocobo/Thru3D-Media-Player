"""Compare the full viewer in the isolated QUEST Debug app. Temporarily
copies one PLY to that app, keeps only measurements and image hashes.
"""
import argparse
import json
from pathlib import Path
import re
import statistics
import time

from device import Device, InactiveXR, PACKAGE
from fixtures import OUTPUT

COST_ONLY = ("projection", "blend", "nostore")
TILED = ("grouped", "spread")


def verify(baseline, sample):
    if sample.get("variant") in TILED:
        if not sample.get("scheduled_sha") or sample["scheduled_sha"] == sample.get("order_sha"):
            raise RuntimeError("Missing or ineffective tile schedule")
        if sample.get("batch_size") != 2048:
            raise RuntimeError("Unexpected tile batch size")
        if sample.get("outside_pose") != 0:
            raise RuntimeError("Tile experiment outside its guarded camera envelope")
    if baseline.get("cost_only") or baseline.get("variant", "original") != "original":
        raise RuntimeError("Need a normal viewer baseline")
    if bool(sample.get("cost_only")) != (sample.get("variant") in COST_ONLY):
        raise RuntimeError("Unexpected cost-only mode")
    fields = ("order_sha", "drawn", "resident", "scale", "msaa", "eye_size", "hz", "pixels")
    manual = sample.get("variant") in ("half", "q75", "flow")
    if manual or sample.get("variant") in ("distance", "balanced"):
        ref = sample.get("reference", {})
        if (sample.get("batch_size") != 2048 or ref.get("pixels") != baseline["pixels"]
                or ref.get("order_sha") != baseline["order_sha"] or sample.get("candidates") != baseline["drawn"]):
            raise RuntimeError("Wrong full-detail reference")
        if manual:
            limit = sample["point_limit"]
            if sample["variant"] == "flow":
                # Older captures calibrated at the fixed readback origin,
                # before the model had been moved in front of the XR camera.
                cal = sample.get("calibration", {})
                if (cal.get("limit") != limit or not 0 < cal.get("start", 0) <= baseline["resident"]
                        or not 0 < cal.get("frame_ms", 0) <= 250 or baseline["case"]["pose"] != sample["case"]["pose"]):
                    raise RuntimeError("Missing or inconsistent XR calibration")
            fraction = {"half": .5, "q75": .75}.get(sample["variant"])
            if (not 0 < limit <= baseline["resident"] or sample["drawn"] != min(limit, baseline["drawn"])
                    or (fraction and limit != int(.5 + baseline["resident"] * fraction))):
                raise RuntimeError("Wrong viewer budget")
            if sample["drawn"] < baseline["drawn"]:
                if (baseline["case"]["pose"] != sample["case"]["pose"] or sample["order_sha"] == baseline["order_sha"]
                        or any(not sample["difference"][eye]["covered"] for eye in ("left", "right"))):
                    raise RuntimeError("Invalid slider comparison")
                # Reduced-budget diagnostics report deltas, never certify lossless quality.
                fields = ("resident", "scale", "msaa", "eye_size", "hz")
        elif sample["drawn"] < baseline["drawn"]:
            pose = sample["case"]["pose"]
            quarters = 3 if sample["variant"] == "balanced" else 2
            if (pose not in ("distant", "middle", "large_far") or baseline["case"]["pose"] != pose
                    or 4 * sample["drawn"] < quarters * baseline["drawn"] or sample["order_sha"] == baseline["order_sha"]):
                raise RuntimeError("Unexpected density reduction")
            for eye in ("left", "right"):
                d = sample.get("difference", {}).get(eye, {})
                if d.get("holes") != 0 or not 0 <= d.get("rmse", -1) <= 2 or not d.get("covered"):
                    raise RuntimeError("Distant image regression: " + eye)
            fields = ("resident", "scale", "msaa", "eye_size", "hz")
    for field in fields:
        if field not in baseline or baseline[field] != sample.get(field):
            raise RuntimeError(f"Inspection mismatch in {field}")
    if any(row.get("min_fraction") != 1 or row.get("fraction") != 1 for row in (baseline, sample)):
        raise RuntimeError("Render resolution changed")
    if sample["msaa"] != 2 or not 71.5 <= sample["hz"] <= 72.5:
        raise RuntimeError("Expected the 72 Hz, 4x MSAA viewer baseline")
    if sample["pixels"]["left"] == sample["pixels"]["right"]:
        raise RuntimeError("Stereo readback returned identical views")


def gpu_samples(runtime, seconds):
    count = len(runtime["frames"])
    if count < seconds - 2:
        raise RuntimeError("Incomplete VrApi samples")
    # Use the exact same tail as Device.profile. A missing App value
    # must not pull an earlier loading or warm-up sample into the mean.
    rows = runtime["log"][-count:]
    gpu = [float(m[1]) for row in rows if (m := re.search(r",App=([0-9.]+)ms", row))]
    if len(gpu) != count or any(ms <= 0 for ms in gpu):
        raise RuntimeError("Incomplete App GPU samples")
    return gpu


def gpu_context(runtime):
    """Report every clock and power state in the timed tail, even brief changes."""
    count = len(runtime["frames"])
    rows = runtime["log"][-count:] if count else []

    def values(pattern):
        samples = [float(m[1]) for row in rows if (m := re.search(pattern, row))]
        if not count or len(samples) != count:
            return "?"
        return "/".join(f"{v:g}" for v in sorted(set(samples)))

    return dict(mhz=values(r"/(\d+)MHz"), pls=values(r",PLS=(\d+)"),
                temp=values(r",Temp=([0-9.]+)C"), fov=values(r",Fov=(\d+)"))


def measure(dev, retries, **params):
    for attempt in range(retries + 1):
        if attempt:
            # Never steal focus from another app. Only restart the whole
            # measurement if the original diagnostic session has returned.
            active = dev.shell("dumpsys", "activity", "activities")
            if not any("topResumedActivity=" in line and PACKAGE + "/" in line for line in active.splitlines()):
                raise InactiveXR("Diagnostic app is no longer in the foreground")
            status = dev.status()
            if not status.get("head_tracked") or status.get("xr_state") != "session_focussed":
                raise InactiveXR("Diagnostic session has not recovered")
        dev.command("hide_menus")
        try:
            data = dev.profile(**params, capture=True, require_hidden=True, warmup=5)
            data["discarded_intervals"] = attempt
            return data
        except InactiveXR:
            if attempt == retries:
                raise
            print("Discarded interrupted interval", params["pose"], params["inspection"], flush=True)


def series(dev, name, seconds, rounds, poses, modes, log, retries=0):
    first = {}
    for iteration in range(rounds):
        for pose in poses:
            for mode in modes if iteration % 2 == 0 else reversed(modes):
                data = measure(dev, retries, file=name, inspection=mode, pose=pose, seconds=seconds)
                data["iteration"] = iteration
                context = gpu_context(data["runtime"])
                data["gpu_context"] = context
                print(json.dumps(data), file=log, flush=True)
                verify(first.setdefault(pose, data), data)
                runtime = data["runtime"]
                gpu = gpu_samples(runtime, seconds)
                print(iteration + 1, pose, mode, "COST ONLY" if mode in COST_ONLY else "viewer", data["drawn"], "splats",
                      round(statistics.mean(runtime["frames"]), 2), "FPS",
                      round(statistics.mean(gpu), 2), "ms App",
                      data["pack_us"], "us pack", context, flush=True)


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("serial")
    ap.add_argument("source", type=Path)
    ap.add_argument("--seconds", type=int, choices=range(5, 91), default=30)
    ap.add_argument("--rounds", type=int, choices=range(1, 5), default=3)
    ap.add_argument("--pose", action="append", choices=("open", "hand", "max", "distant", "middle", "large_far", "close"))
    group = ap.add_mutually_exclusive_group()
    group.add_argument("--candidate", action="append", choices=("original", "specialized", "stream", "wide", "pairs", "fused", "live", "distance", "balanced", "flow", "half", "q75", "unorm", *TILED),
                       help="Use original to check baseline repeatability first")
    group.add_argument("--baseline-only", action="store_true", help="Profile the original at every pose")
    group.add_argument("--cost-only", action="store_true",
                       help="Time degenerate quads and constant alpha after stereo preflight, never use as viewer FPS")
    ap.add_argument("--include-controls", action="store_true",
                    help="Append cost-only controls to the selected candidates, sharing each pose's baseline")
    ap.add_argument("--nostore", action="store_true", help="Append only the control without color writes")
    ap.add_argument("--keep-awake", action="store_true")
    ap.add_argument("--retry-inactive", type=int, choices=range(4), default=0,
                    help="Discard interrupted XR intervals and start a fresh measurement after focus returns")
    args = ap.parse_args()
    if (args.include_controls or args.nostore) and not args.candidate:
        ap.error("Appending controls requires at least one --candidate")
    folder = OUTPUT.parent / "device"
    folder.mkdir(exist_ok=True, parents=True)
    out = folder / time.strftime("inspection-%Y%m%d-%H%M%S.jsonl")
    print(out, flush=True)
    dev = Device(args.serial)
    with dev.session(args.keep_awake, full_resolution=True, ignore_hands=True), dev.inspection_copy(args.source) as name:
        try:
            modes = ["original"]
            if args.cost_only:
                modes.extend(COST_ONLY)
            elif not args.baseline_only:
                modes.extend(args.candidate or ["original", "specialized", "stream"])
                if args.include_controls:
                    modes.extend(COST_ONLY)
                elif args.nostore:
                    modes.append("nostore")
            with out.open("x", encoding="utf8") as log:
                series(dev, name, args.seconds, args.rounds, args.pose or ("hand", "open", "max"), modes, log,
                       args.retry_inactive)
        finally:
            dev.command("scene_import", action="clear")


if __name__ == "__main__":
    main()
