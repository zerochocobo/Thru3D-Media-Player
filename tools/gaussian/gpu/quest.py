"""Run the offscreen GL comparison on an idle headset, without retaining the PLY."""
import argparse
import base64
import pathlib
import subprocess
import time
import uuid

ROOT = pathlib.Path(__file__).resolve().parents[3]
OUTPUT = ROOT / "build/gaussian/gpu"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("serial")
    parser.add_argument("source", type=pathlib.Path)
    parser.add_argument("poses", nargs="+")
    parser.add_argument("--width", type=int, default=1280)
    parser.add_argument("--height", type=int, default=1280)
    parser.add_argument("--samples", type=int, choices=(1, 4), default=4)
    parser.add_argument("--repeats", type=int, choices=range(1, 61), default=5)
    args = parser.parse_args()
    allowed = ("near", "open", "hand", "max", "mid", "far", "wide", "edge")
    if any(p.removeprefix("+") not in allowed for p in args.poses):
        parser.error("Invalid pose")
    if any(v % 8 or not 128 <= v <= 2048 for v in (args.width, args.height)):
        parser.error("Expected 8px multiples between 128 and 2048")
    if args.source.suffix.lower() != ".ply" or not 0 < args.source.stat().st_size <= 128 << 20:
        parser.error("Expected original SHARP fixture")

    def adb(*cmd, **options):
        return subprocess.run(["adb", "-s", args.serial, *cmd], check=True, timeout=480, **options)

    activity = adb("shell", "dumpsys", "activity", "activities", capture_output=True).stdout
    power = adb("shell", "dumpsys", "power", capture_output=True).stdout
    if not any(b"topResumedActivity=" in row and b"com.oculus.vrshell/" in row for row in activity.splitlines()
               ) or b"mProximityPositive=true" in power:
        raise RuntimeError("Headset in use or not at home")
    remote = "/data/local/tmp/gs_probe_" + uuid.uuid4().hex
    log = OUTPUT / time.strftime("quest-%Y%m%d-%H%M%S.txt")
    try:
        adb("push", str(OUTPUT / "gaussian_arm64"), remote)
        adb("shell", "chmod", "700", remote)
        print(log, flush=True)
        # Windows adb reads stdin in text mode (0x1a ends the stream).
        # Pass ASCII over USB and decode directly into the benchmark pipe.
        payload = base64.b64encode(args.source.read_bytes())
        with log.open("xb") as stream:
            adb("shell", "-T", "base64 -d |", remote, "-", str(args.width), str(args.height), str(args.samples),
                str(args.repeats), *args.poses, input=payload, stdout=stream, stderr=subprocess.STDOUT)
        text = log.read_text(encoding="utf8")
        if "Adreno" not in text or text.count(" lod=0 count=") != 2 * len(args.poses):
            raise RuntimeError("Missing GPU or stereo measurements")
        print(text)
    finally:
        adb("shell", "rm", "-f", remote)


if __name__ == "__main__":
    main()
