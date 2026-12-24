"""Show independent headroom checks for each Gaussian device test. Never opens a scene."""
import argparse
import json
import math
from pathlib import Path


def assess(data):
    if data.get("refused"):
        return "refused"
    gpu = data.get("gpu", [])
    hz = data.get("hz", 0)
    fps = data.get("fps", 0)
    frames = data.get("frames", 0)
    runtime = data.get("runtime", {})
    actual = runtime.get("median")
    points = data.get("points")
    if not points or not math.isfinite(points[0]) or points[0] <= 0:
        return "unverified"
    if (not data.get("tracked") or not actual or len(gpu) < 2 or not frames or not 30 <= hz <= 240
            or not all(x is not None and math.isfinite(x) and x > .05
                       for x in (fps, actual, gpu[0], gpu[1], data.get("fraction"), data.get("min_fraction")))):
        return "unverified"
    slots = runtime.get("frames", [])
    stale = runtime.get("stale")
    # A partial log (or no repeat counter) cannot establish a steady run.
    expected = max(1, int(data.get("case", {}).get("seconds", frames / fps)) - 1)
    if (stale is None or not math.isfinite(stale) or stale < 0 or len(slots) < .8 * expected
            or not all(math.isfinite(n) and n >= 0 for n in slots) or not sum(slots)):
        return "unverified"
    reasons = []
    if data.get("video"):
        start, end = data.get("playback_ms", [0, 0])
        if end - start < 500 * frames / fps:
            reasons.append("playback?")
    if fps < hz * .985 or actual < hz - 1:
        reasons.append("fps")
    if data["late"] > .01 * frames:
        reasons.append("late")
    # VrApi samples a shorter steady interval than the app. Compare
    # repeats to the number of presentation slots in that same interval.
    if stale > .01 * (sum(slots) + stale):
        reasons.append("stale")
    if gpu[0] >= 900 / hz or gpu[1] >= 1000 / hz:
        reasons.append("gpu")
    if min(data["fraction"], data["min_fraction"]) < .999:
        reasons.append("scaled")
    return ",".join(reasons) if reasons else "ok"


def summarize(files):
    print("test                          fps  XR  late%   GPU50  GPU95  scale   drawn  resident  radius  state")
    for path in files:
        for line in path.read_text(encoding="utf8").splitlines():
            row = json.loads(line)
            if "test" not in row:  # e.g. a library state snapshot between two profiles
                continue
            state = assess(row)
            if state in {"unverified", "refused"}:
                print(f"{row['test']:27} {state}")
                continue
            print(f"{row['test']:27} {row['fps']:5.1f} {row['runtime']['median']:3.0f} "
                  f"{100 * row['late'] / row['frames']:6.2f}  {row['gpu'][0]:6.2f} {row['gpu'][1]:6.2f}  "
                  f"{min(row['fraction'], row.get('min_fraction', 1.)):5.2f} {row['points'][0]:7.0f} "
                  f"{row.get('resident_total', row.get('resident', 0)):9.0f} "
                  f"{row.get('radius', 0):7.2f}  {state}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("files", type=Path, nargs="+")
    summarize(parser.parse_args().files)
