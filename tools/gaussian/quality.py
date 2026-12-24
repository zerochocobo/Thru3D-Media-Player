"""Compare the actual rasterizers with an unthinned, full-precision reference in desktop OpenGL."""
import argparse
import json
import os
from pathlib import Path
import subprocess
import time

import numpy as np
from PIL import Image

from fixtures import OUTPUT, double_grid

ROOT = Path(__file__).resolve().parents[2]
VIEWS = ("front", "zoom", "side", "far")
DETAIL = ("portrait", "detail", "inspect_l", "inspect_r", "tilt", "framed", "open", "zoom_l", "zoom_r", "max_l", "max_r")
PLACED = ("placed", "enlarged", "left", "right", "aim_left", "aim_right", "eye_left", "eye_right")
DEFAULTS = (
    "exact:120000", "quad:120000", "point:120000", "point:300000",
    "point:120000:1.55", "point:120000:2.4:120000", "point:300000:2.4:300000",
)


def case(spec):
    """mode:draw_limit[:support[:placement_limit]]"""
    if spec == "full":
        return "full"
    try:
        fields = spec.split(":")
        mode, draw = fields[0], int(fields[1])
        radius = float(fields[2]) if len(fields) > 2 else 2.4
        placement = int(fields[3]) if len(fields) > 3 else 0
        if (len(fields) <= 4 and mode in ("point", "quad", "exact", "grid", "gridquad", "viewer") and .5 <= radius <= 3.5
                and 0 < draw <= 1_200_000 and (placement == 0 or draw <= placement <= 600_000)):
            return f"{mode}_{draw}_{radius:g}_{placement}"
    except (IndexError, ValueError):
        pass
    raise argparse.ArgumentTypeError("Expected point|quad|exact|grid|gridquad|viewer:draw[:radius[:placement_limit]]")


def read(path):
    with Image.open(path) as image:
        if image.mode != "RGBA":
            raise RuntimeError(f"{path.name} has no alpha channel")
        return np.asarray(image, dtype=np.float32)


def compare(ref, sample):
    if ref.shape != sample.shape:
        raise ValueError("Reference and sample must use the same viewport")
    mask = ref[:, :, 3] >= .98 * 255
    if not mask.any():
        raise ValueError("Reference has no opaque area")
    alpha = sample[:, :, 3][mask] / 255.
    delta = sample[:, :, :3] - ref[:, :, :3]
    rgb = delta[mask]
    # The central fifth of the view covers the eyes in the 1.6x stereo
    # pair. Changes in the surrounding background must not hide lost detail.
    h, w = mask.shape
    centre = np.s_[2*h//5:(3*h+4)//5, 2*w//5:(3*w+4)//5]
    central = delta[centre][mask[centre]]
    centre_rmse = round(float(np.sqrt(np.mean(central * central))), 4) if central.size else None
    # Enlarging every ellipse can hide holes while filling the transparent
    # background. Measure the other direction and the whole silhouette too.
    original = ref[:, :, 3].astype(np.float32, copy=False) / 255.
    drawn = sample[:, :, 3].astype(np.float32, copy=False) / 255.
    return dict(pixels=int(mask.sum()), holes=int((alpha < .5).sum()),
                holes_percent=round(100 * float((alpha < .5).mean()), 5),
                spill_pixels=int(((original <= .02) & (drawn >= .5)).sum()),
                alpha_mae=round(float(np.abs(original - drawn).mean()), 6),
                alpha_mean=round(float(alpha.mean()), 5),
                centre_rgb_rmse=centre_rmse,
                rgb_rmse=round(float(np.sqrt(np.mean(rgb * rgb))), 4))


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("source", type=Path, nargs="?", help="Local camera-facing PLY up to 1.2M points")
    ap.add_argument("--godot", default="godot_console")
    host = OUTPUT.parent / "host" / "Release" / "gaussian.gdextension"
    ap.add_argument("--extension", type=Path, default=host if host.is_file() else
                    OUTPUT.parent / "native" / "gaussian.gdextension")
    ap.add_argument("--case", type=case, action="append",
                    help="Use full for standalone inspection, or point|quad|exact|grid|gridquad|viewer:draw[:radius[:placement_limit]]")
    ap.add_argument("--zoom-limit", type=float, help="Fail when any zoomed case exceeds this percent of holes")
    mode = ap.add_mutually_exclusive_group()
    mode.add_argument("--headset-views", action="store_true",
                    help="Also simulate a standing model, enlargement and two closer eye positions")
    mode.add_argument("--detail-views", action="store_true", help="Compare camera-aligned views, detail, stereo and a displaced view")
    ap.add_argument("--profile", action="store_true", help="Collect desktop timings and actual draw counts")
    ap.add_argument("--size", type=int, default=960, help="Square viewport width and height in pixels")
    args = ap.parse_args()
    source = args.source
    if source is None:
        OUTPUT.mkdir(parents=True, exist_ok=True)
        source = OUTPUT / "double.ply"
        if not source.exists():
            double_grid(source)
    cases = args.case or [case(spec) for spec in DEFAULTS]
    if not args.extension.is_file() or not source.is_file():
        ap.error("Missing source or native extension. Build tests/gaussian in build/gaussian/host first.")
    folder = OUTPUT.parent / "quality" / time.strftime("%Y%m%d-%H%M%S")
    folder.mkdir(parents=True)
    print(folder, flush=True)
    env = dict(os.environ, THRU_GAUSSIAN_EXTENSION=args.extension.resolve().as_posix())
    if not 256 <= args.size <= 4096 or (args.detail_views and args.zoom_limit is not None):
        ap.error("Use 256–4096 pixels and reserve --zoom-limit for views that include zoom")
    views = DETAIL if args.detail_views else VIEWS
    env["THRU_GAUSSIAN_DETAIL"] = str(int(args.detail_views))
    env["THRU_GAUSSIAN_PROFILE"] = str(int(args.profile))
    if args.headset_views:
        views += PLACED
        env["THRU_GAUSSIAN_PLACED"] = "1"
    else:
        env.pop("THRU_GAUSSIAN_PLACED", None)
    command = [args.godot, "--path", str(ROOT / "app/godot"), "--xr-mode", "off", "--audio-driver", "Dummy",
               "--rendering-method", "gl_compatibility", "--position", "-5000,-5000", "--resolution", f"{args.size}x{args.size}",
               *(["--disable-vsync"] if args.profile else []),
               "--log-file", (folder / "godot.log").as_posix(), "--script", "res://tests/render_gaussian_quality.gd",
               "--", source.resolve().as_posix(), folder.as_posix(), *cases]
    with (folder / "console.log").open("wb") as stream:
        subprocess.run(command, env=env, cwd=ROOT, check=True, stdout=stream, stderr=subprocess.STDOUT, timeout=600)
    log = (folder / "godot.log").read_text(encoding="utf8", errors="replace")
    if any(msg in log for msg in ("ERROR:", "SCRIPT ERROR:", "SHADER ERROR:")):
        raise RuntimeError("Godot reported errors, see " + str(folder / "godot.log"))
    result = {}
    if args.profile:
        profile = {}
        for line in log.splitlines():
            if line.startswith("PROFILE "):
                _, key, view, data = line.split(" ", 3)
                profile.setdefault(view, {})[key] = json.loads(data)
        if any(key not in profile.get(v, {}) for key in cases for v in views):
            raise RuntimeError("Incomplete timing data")
        (folder / "profile.json").write_text(json.dumps(profile, indent=2) + "\n", encoding="utf8")
    for view in views:
        ref = read(folder / f"reference_{view}.png")
        result[view] = {}
        for key in cases:
            sample = read(folder / f"{key}_{view}.png")
            row = compare(ref, sample)
            result[view][key] = row
            print(f"{view:6} {key:30} {row['holes_percent']:8.4f}% holes  {row['rgb_rmse']:6.2f} RMSE  "
                  f"{row['spill_pixels']:6} spill  {row['alpha_mae']:.4f} alpha MAE")
    (folder / "metrics.json").write_text(json.dumps(result, indent=2) + "\n", encoding="utf8")
    if args.zoom_limit is not None and any(r["holes_percent"] > args.zoom_limit for r in result["zoom"].values()):
        raise SystemExit("Zoom regression")


if __name__ == "__main__":
    main()
