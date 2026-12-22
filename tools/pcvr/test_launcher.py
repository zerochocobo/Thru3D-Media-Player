"""Exercise the compiled x64 launcher in fresh directories, including forced exit."""
import _winapi
import shutil
import subprocess
import sys
import time
import uuid
from pathlib import Path

from companions import CSC, LAUNCHER
from isolation import ROOT, safe


class Instance:
    def __init__(self, root, launcher, fixture):
        self.root = root
        runtime = root / "runtime"
        runtime.mkdir(parents=True)
        shutil.copyfile(launcher, root / LAUNCHER)
        shutil.copyfile(fixture, runtime / "Thru3D-Engine.exe")
        (runtime / "Thru3D-Engine.pck").touch()
        media = root / "Test 影片.mp4"
        media.touch()
        # Simulate an in-place upgrade from a flat installation and an unrelated file.
        (root / "player_settings.cfg").write_bytes(b"settings")
        (root / "pcvr-cloud.db").write_bytes(b"db")
        (root / "unrelated.cfg").write_bytes(b"external")
        extras = ["web_bookmarks.cfg", "browser_windows.cfg", "cloud_directory_modes.cfg",
                  "pc_depth.cfg", "translation_stats.json", "2af-pcvr-settings-file_modes_0.json",
                  "7-pcvr-photo_settings-photo_grades_1.json", "c-pcvr-atmosphere-file_modes_1.json"]
        for name in extras:
            (root / name).write_bytes(name.encode())
        (root / "test-pcvr-settings-file_modes_0.json").touch()
        if root.name == "独立 1":
            (root / "user_data").mkdir()
            (root / "user_data/player_settings.cfg").write_bytes(b"newer")
        self.process = subprocess.Popen([root / LAUNCHER, media], cwd=root.parent)
        self.handles = {}
        try:
            deadline = time.monotonic() + 12
            for role in ("engine", "helper", "grandchild"):
                path = root / (role + ".pid")
                while True:
                    if self.process.poll() is not None or time.monotonic() > deadline:
                        raise RuntimeError("Missing %s, exit %s" % (role, self.process.poll()))
                    try:
                        pid = int(path.read_text(encoding="utf-8-sig"))
                    except (OSError, ValueError):
                        time.sleep(.02)
                        continue
                    # Wait on the original kernel object even if the PID is reused.
                    rights = 0x100000 | (1 if role == "engine" else 0)
                    self.handles[role] = _winapi.OpenProcess(rights, False, pid)
                    break
            data = root / "user_data"
            assert (root / "player_settings.cfg").read_bytes() == b"settings"
            assert not (data / "unrelated.cfg").exists() and not (data / media.name).exists()
            if root.name == "独立 1":
                assert (data / "player_settings.cfg").read_bytes() == b"newer"
                assert not (data / "pcvr-cloud.db").exists()
            else:
                assert (data / "player_settings.cfg").read_bytes() == b"settings"
                assert (data / "pcvr-cloud.db").read_bytes() == b"db"
                for name in extras:
                    assert (data / name).read_bytes() == (root / name).read_bytes() == name.encode()
                assert not (data / "test-pcvr-settings-file_modes_0.json").exists()
        except BaseException:
            self.close()
            raise

    def check_alive(self):
        if self.process.poll() is not None or any(_winapi.WaitForSingleObject(h, 0) != 258
                                                 for h in self.handles.values()):
            raise RuntimeError("Independent process tree was interrupted")

    def stop(self, mode):
        self.check_alive()
        start = time.monotonic()
        if mode == "launcher":
            self.process.kill()
        elif mode == "engine":
            _winapi.TerminateProcess(self.handles["engine"], 17)
        else:
            (self.root / "finish").touch()
        result = self.process.wait(timeout=7)
        if mode != "launcher" and result != (17 if mode == "engine" else 12):
            raise RuntimeError("Engine exit code was lost")
        for role, handle in self.handles.items():
            if _winapi.WaitForSingleObject(handle, 1500) != 0:
                raise RuntimeError("Surviving test process " + role)
        print("PCVR_JOB_OK", mode, round(time.monotonic() - start, 3))

    def close(self):
        if self.process.poll() is None:
            self.process.kill()
            self.process.wait(timeout=5)
        for handle in self.handles.values():
            _winapi.CloseHandle(handle)


def run(launcher):
    folder = safe(ROOT / "build/pcvr" / ("launcher-" + uuid.uuid4().hex[:12]))
    folder.mkdir(parents=True)
    fixture = folder / "fixture.exe"
    subprocess.run([CSC, "/nologo", "/target:winexe", "/platform:x64", "/codepage:65001",
                    "/out:" + str(fixture), ROOT / "tools/pcvr/tests/JobFixture.cs"], check=True)
    other = Instance(folder / "独立 1", launcher, fixture)
    try:
        for mode in ("engine", "launcher"):
            current = Instance(folder / ("测试 " + mode), launcher, fixture)
            try:
                current.stop(mode)
                other.check_alive()
            finally:
                current.close()
        other.stop("graceful")
    finally:
        other.close()


if __name__ == "__main__":
    run(safe(Path(sys.argv[1])))
