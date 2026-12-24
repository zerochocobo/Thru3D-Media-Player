"""Exercise the compiled x64 launcher in fresh directories: forced exit, and the choice of the OpenXR runtime."""
import _winapi
import ctypes
import os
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
                    rights = 0x101000 | (1 if role == "engine" else 0)
                    self.handles[role] = _winapi.OpenProcess(rights, False, pid)
                    level = ctypes.windll.kernel32.GetPriorityClass(ctypes.c_void_p(self.handles[role]))
                    if level != (0x80 if role == "engine" else 0x20):
                        raise RuntimeError("Unexpected priority of the %s: %#x" % (role, level))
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


def runtimes(folder, launcher):
    """Which OpenXR runtime each start of the player is given, and when it is started again."""
    fixture = folder / "runtime-fixture.exe"
    subprocess.run([CSC, "/nologo", "/target:winexe", "/platform:x64", "/codepage:65001",
                    "/out:" + str(fixture), ROOT / "tools/pcvr/tests/RuntimeFixture.cs"], check=True)
    if b"vrserver.exe" in subprocess.run(["tasklist", "/fi", "imagename eq vrserver.exe"], capture_output=True, check=True).stdout:
        print("PCVR_RUNTIME skipped: SteamVR is open on this PC")
        return
    if ctypes.windll.shell32.IsUserAnAdmin():
        print("PCVR_RUNTIME skipped: administrator rights, the OpenXR loader ignores the choice")
        return
    steam = folder / "Steam VR" / "steamxr_win64.json"
    server = steam.parent / "bin/win64/vrserver.exe"
    server.parent.mkdir(parents=True)
    steam.write_text('{"runtime":{"name":"SteamVR"}}')
    shutil.copyfile(fixture, server)
    other = folder / "其他" / "other.json"
    other.parent.mkdir()
    other.write_text('{"runtime":{"name":"Other"}}')

    def play(name, plan, code, standard, again=False):
        root = folder / ("runtime " + name)
        (root / "runtime").mkdir(parents=True)
        shutil.copyfile(launcher, root / LAUNCHER)
        shutil.copyfile(fixture, root / "runtime/Thru3D-Engine.exe")
        (root / "runtime/Thru3D-Engine.pck").touch()
        (root / "plan.txt").write_text("\n".join(plan))
        (root / "user_data").mkdir()
        mark = root / "user_data/pcvr-waiting"
        mark.touch()  # left by a player that was killed
        env = {k: v for k, v in os.environ.items() if not k.startswith("THRU3D_PCVR_")}
        env["XR_RUNTIME_JSON"] = str(standard)
        process = subprocess.Popen([root / LAUNCHER, "--", "--test"], env=env, cwd=folder)
        try:
            if again:
                end = time.monotonic() + 8
                while not (root / "runs.txt").exists() or not mark.exists():
                    if time.monotonic() > end:
                        raise RuntimeError("The message did not appear")
                    time.sleep(.02)
                assert subprocess.run([root / LAUNCHER], cwd=folder, timeout=8).returncode == 0
            result = process.wait(timeout=20)
        finally:
            if process.poll() is None:
                process.kill()
        lines = (root / "runs.txt").read_text(encoding="utf-8").splitlines()
        if result != code or any(line.split("|")[3] != "-- --test" for line in lines):
            raise RuntimeError("%s: exit %s, %s" % (name, result, lines))
        return [line.split("|")[:3] for line in lines]

    default, chosen = [str(other)] * 2, [str(steam)] * 2
    assert play("closed", ["2"], 2, other) == [[*default, ""]]
    # Without an open SteamVR the player would not ask for it. It must not loop if it did.
    assert play("again", ["wait", "0"], 0, other, True) == [[*default, ""]] * 2
    process = subprocess.Popen([server])
    try:
        assert play("switch", ["20", "0"], 0, other) == [[*default, "switch"], [*chosen, "used"]]
        # Every try starts with the PC's own choice, in case that headset is there by now.
        assert play("retry", ["20", "21", "20", "2"], 2, other) == [[*default, "switch"], [*chosen, "used"]] * 2
        assert play("fine", ["0"], 0, other) == [[*default, "switch"]]
        assert play("steam", ["21", "2"], 2, steam) == [[*chosen, ""]] * 2
        assert play("stuck", ["20", "20"], 20, other) == [[*default, "switch"], [*chosen, "used"]]
    finally:
        process.kill()
        process.wait(timeout=5)
    print("PCVR_RUNTIME_OK")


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
    runtimes(folder, launcher)


if __name__ == "__main__":
    run(safe(Path(sys.argv[1])))
