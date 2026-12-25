"""Opt-in: test_clicks.gd for some minutes on a copy of the test samples.
run_clicks.py <engine> <test project> <minutes> <seed> <file or folder ...>
Prints every script error with the presses before it."""
import os
import shutil
import subprocess
import sys
import tempfile
import time
from pathlib import Path


def main():
    engine, project, minutes, seed, *sources = sys.argv[1:]
    work = Path(tempfile.mkdtemp(prefix="clicks-", dir=Path(project).resolve().parents[1]))
    place = work / "samples"
    place.mkdir()
    for source in map(Path, sources):
        for file in [source] if source.is_file() else [f for f in source.iterdir() if f.is_file()]:
            shutil.copy(file, place)
    env = {k: v for k, v in os.environ.items() if not k.startswith("THRU3D_SIGNING")}
    env.update(APPDATA=str(work), LOCALAPPDATA=str(work))
    log = work / "clicks.log"
    with log.open("wb") as out:
        child = subprocess.Popen([engine, "--path", project, "--xr-mode", "off", "--audio-driver", "Dummy", "--position", "-2400,-1200",
                                  "--max-fps", "60", "--script", "res://pcvr_tests/test_clicks.gd", "--", minutes, seed, str(place)],
                                 env=env, stdout=out, stderr=subprocess.STDOUT)
        try:
            child.wait(float(minutes) * 60 + 90)
        except subprocess.TimeoutExpired:
            subprocess.run(["taskkill", "/T", "/F", "/PID", str(child.pid)], capture_output=True)
            print("CLICKS stopped: it hung")
    lines = log.read_text("utf8", "replace").splitlines()
    before, known, bad = [], set(), 0
    for at, line in enumerate(lines):
        if line.startswith(("PRESS ", "OPEN ")):
            before = [*before[-5:], line]
        if line.startswith(("SCRIPT ERROR", "ERROR", "SHADER ERROR")):
            where = next((x.strip() for x in lines[at + 1:at + 5] if "res://" in x), "")
            if (line, where) in known:
                continue
            known.add((line, where))
            bad += line.startswith("SCRIPT")
            print(line[:220], "\n    ", where[:200], *("\n        " + x for x in before[-4:]))
    print(next((x for x in lines if x.startswith("PCVR_CLICKS")), "no summary: it ended early, exit %s" % child.returncode))
    print("log", log)
    return 1 if bad or child.returncode else 0


if __name__ == "__main__":
    sys.stdout.reconfigure(encoding="utf8")
    raise SystemExit(main())
