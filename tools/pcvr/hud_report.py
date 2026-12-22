"""Read a PCVR engine log locally. Print numeric aggregates only, never the raw log."""
from collections import Counter
import json
import math
from pathlib import Path
import re
from statistics import median
import sys

RUNTIME = "OpenXR: Running on OpenXR runtime:"
SIZES = re.compile(r"\((\d+)(?:\.0+)?,\s*(\d+)(?:\.0+)?\)")


def number(value):
    return type(value) in (int, float) and math.isfinite(value)


def idle(d):
    """No video is open: the scene alone, or a menu over it."""
    return not any(k in d for k in ("size", "frames", "video_fps"))


def reject(d, steam):
    if not steam:
        return "no_steam_runtime"
    if d.get("state") != "session_focussed" or d.get("tracked") is not True:
        return "inactive"
    if not number(d.get("draws")) or d["draws"] <= 0 or not number(d.get("fps")) or d["fps"] <= 0:
        return "no_draws_or_hud"
    if idle(d):
        return "" if type(d.get("menu")) is bool else "no_menu_state"
    size = SIZES.fullmatch(str(d.get("size")))
    if not size or int(size[1]) < 7680 or int(size[2]) < 3840 or d.get("projection") != 1 or d.get("stereo") is not True:
        return "not_8k_180_sbs"
    if not number(d.get("frames")) or not number(d.get("video_fps")) or d["video_fps"] <= 0:
        return "no_video"
    if type(d.get("menu")) is not bool:
        return "no_menu_state"
    return ""


def summarize(samples):
    fps = [r["fps"] for _, r in samples]
    row = {"samples": len(samples), "span_s": round((samples[-1][0]-samples[0][0])/1e6, 2),
           "xr_min": min(fps), "xr_median": median(fps), "xr_below_60": sum(i < 60 for i in fps)}
    if idle(samples[0][1]):
        return row
    return {**row, "video_median": median(r["video_fps"] for _, r in samples),
            "direct_gpu_samples": sum(r.get("direct") is True for _, r in samples),
            "hardware_decode_samples": sum(r.get("hardware") is True for _, r in samples)}


def analyze(lines):
    """Keep only the longest contiguous observed interval per menu state.

    HUD records are sparse. Even a long clean interval cannot certify every
    frame or the source frame rate. Never join a seek/reset or a runtime restart.
    """
    steam = False
    rejected = Counter()
    span = []
    winners = {}
    for line in lines:
        line = line.strip()
        if line.startswith("Godot Engine") or line.startswith(RUNTIME):
            steam = line.startswith(RUNTIME) and line[len(RUNTIME):].strip().split()[:1] == ["SteamVR/OpenXR"]
            span = []
            continue
        if not line.startswith("[VP_EVENT] "):
            continue
        try:
            entry = json.loads(line[11:])
        except (ValueError, RecursionError):
            span = []
            continue
        if not isinstance(entry, dict):
            continue
        if entry.get("event") in ("session_synchronized", "session_visible", "session_stopping", "app_started"):
            span = []
        if entry.get("event") != "pcvr_hud":
            continue
        d = entry.get("details")
        now = entry.get("monotonic_us")
        reason = reject(d, steam) if isinstance(d, dict) and number(now) else "invalid"
        if reason:
            rejected[reason] += 1
            span = []
            continue
        still = idle(d)
        key = ("idle_" if still else "")+("menu_open" if d["menu"] else "menu_closed")
        if span:
            stamp, prior = span[-1]
            if (not 0 < now-stamp < 5_000_000 or idle(prior) != still or (not still and d["frames"] <= prior["frames"])
                    or any(d.get(k) != prior.get(k) for k in ("menu", "size", "adapter", "mirror"))):
                span = []
        span.append((now, d))
        if len(span) >= 2 and len(span) > len(winners.get(key, ())):
            winners[key] = span
    rows = {k: summarize(v) for k, v in winners.items()}
    return {"rejected": dict(rejected),
            "intervals": {k: v for k, v in rows.items() if not k.startswith("idle_")},
            "idle": {k[5:]: v for k, v in rows.items() if k.startswith("idle_")}}


if __name__ == "__main__":
    if len(sys.argv) != 2:
        raise SystemExit("usage: python -B tools/pcvr/hud_report.py <engine.log>")
    with Path(sys.argv[1]).open(encoding="utf-8-sig", errors="replace") as log:
        report = analyze(log)
    print(json.dumps(report, indent=2))
    # Require thirty seconds per 8K case even to count coverage. This is not a
    # performance pass, and the idle intervals never decide it.
    raise SystemExit(0 if len(report["intervals"]) == 2 and all(
        row["span_s"] >= 30 for row in report["intervals"].values()) else 2)
