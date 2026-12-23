"""Compare the player's Dolby Vision Profile 5 frames with libplacebo's.

python -B tests/pcvr/test_dolby.py <stage or package's project> <file> [seconds]

There is no free Profile 5 clip to keep in the repository, so the file is the caller's. It is only read.
Needs an ffmpeg with libplacebo on the PATH.
"""
import os
import re
import shutil
import subprocess
import sys
from pathlib import Path

stage, film = Path(sys.argv[1]).resolve(), sys.argv[2]
seconds = float(sys.argv[3]) if len(sys.argv) > 3 else 300
out = stage / "logs"
out.mkdir(exist_ok=True)
reference = out / "dolby_reference.png"
# A seek lands on the frame that covers the time: ask ffmpeg for the one at or after half a frame earlier.
made = subprocess.run(["ffmpeg", "-nostdin", "-hide_banner", "-y", "-ss", f"{seconds - 0.045:.3f}", "-copyts", "-i", film,
    "-map", "0:v:0", "-frames:v", "1", "-vf", "showinfo,libplacebo=colorspace=gbr:color_primaries=bt2020:color_trc=smpte2084:"
    "range=pc:format=gbrp:tonemapping=clip:gamut_mode=clip:peak_detect=0:contrast_recovery=0:dithering=none", str(reference)],
    capture_output=True, text=True, encoding="utf-8", errors="replace")
time = re.search(r"pts_time:([0-9.]+)", made.stderr)
if made.returncode or not time:
    sys.exit("ffmpeg: " + made.stderr[-600:])
shown = float(time[1])
shutil.copy(Path(__file__).with_suffix(".gd"), stage / "app/godot/pcvr_tests/test_dolby.gd")
env = dict(os.environ, STAGE=str(stage), LIMIT="60")
runner = Path(__file__).resolve().parents[2] / "build/pcvr/devtools/run.py"
subprocess.run([sys.executable, str(runner), "test_dolby", "dolby", "--", film, f"{shown + 0.001:.3f}", str(reference),
    f"{shown * 1000:.3f}"], cwd=stage, env=env, stdout=subprocess.DEVNULL)
log = (out / "dolby.log").read_text(encoding="utf-8", errors="replace")
print("\n".join(line[:300] for line in log.splitlines() if "PCVR_" in line))
sys.exit(0 if "PCVR_DOLBY_OK" in log else 1)
