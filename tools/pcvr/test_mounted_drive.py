"""test_mounted_drive.py STAGE [LETTER] [writable|protected]: saving subtitles on a mounted drive, once as usual and once write-protected.

A folder of the stage is mounted by the mirror sample of Dokan (https://dokan-dev.github.io), which has to be installed
with its samples. To Windows it is what CloudDrive2's drives are: a local disk without paths to give back. Needs no
rights and leaves nothing behind. Never point test_mounted.gd's THRU3D_PCVR_TEST_WRITABLE at a user's drive."""
import os
import shutil
import subprocess
import sys
import time
import uuid
from pathlib import Path

HIDDEN = 0x08000000


def main(stage, letter="T", only=""):
    stage = Path(stage).resolve()
    drive = letter + ":\\"
    tools = sorted(Path(os.environ["ProgramFiles"], "Dokan").glob("Dokan Library-*/sample/mirror/mirror.exe"))
    if not tools:
        raise SystemExit("Install Dokan with its samples")
    if os.path.exists(drive):
        raise SystemExit("Drive letter in use: " + drive)
    samples = stage / "build/output/cinema-desktop-video/samples"
    failed = 0
    for protected in (False, True):
        if only and protected != (only == "protected"):
            continue
        root = stage / ("mounted-" + uuid.uuid4().hex[:8])
        (root / "Films").mkdir(parents=True)
        shutil.copyfile(samples / "synthetic-audio.mp4", root / "Films/film.mp4")
        (root / "Films/thru3d-test-drive.txt").write_text("Made by test_mounted_drive.py", encoding="ascii")
        mirror = subprocess.Popen([str(tools[-1]), "/r", str(root), "/l", letter + ":"] + (["/w"] if protected else []),
                                  stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, creationflags=HIDDEN)
        try:
            for _ in range(50):
                if os.path.exists(drive) or mirror.poll() is not None:
                    break
                time.sleep(0.2)
            if not os.path.exists(drive):
                raise SystemExit("The drive did not come up")
            profile = root / "profile"
            profile.mkdir()
            env = dict(os.environ, APPDATA=str(profile), LOCALAPPDATA=str(profile),
                       THRU3D_PCVR_TEST_WRITABLE=letter + ":/Films/film.mp4", THRU3D_PCVR_TEST_PROTECTED=str(int(protected)))
            env.pop("THRU3D_PCVR_TEST_MOUNTED", None)
            began = time.time()
            log = root / "test.log"
            with log.open("wb") as out:
                game = subprocess.Popen(["godot_console.exe", "--path", str(stage / "app/godot"), "--xr-mode", "off",
                                         "--audio-driver", "Dummy", "--position", "-2400,-1200", "--max-fps", "60",
                                         "--quit-after", "3600", "--script", "res://pcvr_tests/test_mounted.gd", "--",
                                         str(samples / "synthetic-audio.mp4")], env=env, stdout=out, stderr=subprocess.STDOUT)
                while game.poll() is None:
                    time.sleep(0.5)
                    if b"SCRIPT ERROR" in log.read_bytes() or time.time() - began > 75: # stuck otherwise
                        time.sleep(1)
                        subprocess.run(["taskkill", "/PID", str(game.pid), "/T", "/F"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
                        break
                game.wait(10)
        finally:
            mirror.terminate()
            mirror.wait(10)
        text = log.read_text("utf-8", "replace")
        print("protected" if protected else "writable", "exit", game.returncode, "%.0f s" % (time.time() - began), flush=True)
        for line in text.splitlines():
            if "PCVR_MOUNTED" in line or "SCRIPT ERROR" in line or "Parse Error" in line:
                print("  ", line[:600], flush=True)
        failed |= game.returncode != 0 or "SCRIPT ERROR" in text or "writable=true" not in text
        for _ in range(25):
            if not os.path.exists(drive):
                break
            time.sleep(0.2)
        if os.path.exists(drive):
            raise SystemExit("The drive did not go away")
        shutil.rmtree(root)
    return failed


if __name__ == "__main__":
    sys.exit(main(*sys.argv[1:]))
