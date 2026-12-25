"""Opt-in: test_soak.gd for some minutes, with what Windows says of the process after every round.
run_soak.py <engine> <test project> <minutes> <seed> <films and pictures ...>
Uses its own profile folder beside the project. Growth from round to round is a leak."""
import os
import re
import subprocess
import sys
import tempfile
import time
from pathlib import Path

import psutil


def numbers(process):
    tree = [process, *process.children(recursive=True)]
    own = process.memory_full_info()
    video = 0
    try:
        rows = subprocess.run(["nvidia-smi", "--query-gpu=memory.used", "--format=csv,noheader,nounits"], capture_output=True,
                              text=True, timeout=10, creationflags=subprocess.CREATE_NO_WINDOW).stdout.split()
        video = int(rows[0])
    except (OSError, IndexError, ValueError, subprocess.TimeoutExpired):
        pass
    return {"private_mb": own.private // 2**20, "handles": process.num_handles(), "threads": process.num_threads(),
            "children": len(tree) - 1, "children_mb": sum(p.memory_info().private for p in tree[1:]) // 2**20, "gpu_mb": video}


def main():
    engine, project, minutes, seed, *files = sys.argv[1:]
    profile = Path(tempfile.mkdtemp(prefix="soak-", dir=Path(project).resolve().parents[1]))
    env = {k: v for k, v in os.environ.items() if not k.startswith("THRU3D_SIGNING")}
    env.update(APPDATA=str(profile), LOCALAPPDATA=str(profile))
    log = profile / "soak.log"
    print("log", log, flush=True)
    with log.open("wb") as out:
        child = subprocess.Popen([engine, "--path", project, "--xr-mode", "off", "--audio-driver", "Dummy", "--position", "-2400,-1200",
                                  "--max-fps", "72", "--script", "res://pcvr_tests/test_soak.gd", "--", minutes, seed, *files],
                                 env=env, stdout=out, stderr=subprocess.STDOUT)
        # The console engine starts the real one.
        seen, limit = 0, time.time() + float(minutes) * 60 + 240
        while child.poll() is None and time.time() < limit:
            time.sleep(.5)
            text = log.read_text("utf8", "replace")
            for line in text[seen:].splitlines(keepends=True):
                if not line.endswith("\n"):
                    break
                seen += len(line)
                if re.match(r"PCVR_SOAK round|.*(ERROR|CrashHandler|leaked)", line):
                    print(line.strip()[:420], flush=True)
                if line.startswith("PCVR_SOAK round"):
                    top = psutil.Process(child.pid)
                    real = max([top, *top.children()], key=lambda p: p.memory_info().private)
                    print("   ", numbers(real), flush=True)
        if child.poll() is None:
            for p in psutil.Process(child.pid).children(recursive=True):
                p.kill()
            child.kill()
            print("SOAK stopped: it hung")
            return 2
    print("SOAK exit", child.returncode)
    return child.returncode


if __name__ == "__main__":
    sys.stdout.reconfigure(encoding="utf8")
    raise SystemExit(main())
