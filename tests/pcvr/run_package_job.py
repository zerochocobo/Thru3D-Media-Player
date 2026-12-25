"""Test the exported Windows binaries with an isolated test PCK. Requires psutil."""
import _winapi
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import time
import uuid
import zipfile

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tools/pcvr"))
from isolation import safe
import package
import portable


def exercise(folder, mode):
    ready = folder / "user_data" / ("fixture-" + mode + ".json")
    log = folder / ("job-" + mode + ".log")
    env = dict(os.environ, PCVR_JOB_FIXTURE=str(folder), PCVR_JOB_CASE=mode)
    cmd = [folder / "Thru3D-PCVR.exe", "--headless", "--xr-mode", "off", "--audio-driver", "Dummy",
           "--log-file", log]
    proc = subprocess.Popen(cmd, env=env, cwd=folder.parent, creationflags=subprocess.CREATE_NO_WINDOW)
    handles = {}
    try:
        deadline = time.monotonic() + 110
        while not ready.is_file() or not ready.stat().st_size:
            if proc.poll() is not None or time.monotonic() > deadline:
                raise RuntimeError("Package probe failed, exit %s, see %s" % (proc.poll(), log))
            time.sleep(.05)
        pids = json.loads(ready.read_text(encoding="utf-8-sig"))
        if set(pids) != {"Engine", "Cloud", "Favorites", "Services", "Inference", "Film", "DVD", "Speech", "Login"}:
            raise RuntimeError("Missing companion")
        for name, pid in pids.items():
            handle = _winapi.OpenProcess(0x101000 | (1 if name == "Engine" else 0), False, int(pid))
            handles[name] = handle
            expected = folder / "runtime" / ("Thru3D-" + name + ".exe")
            if not expected.samefile(image_path(handle)):
                raise RuntimeError("Unexpected process image")
            if _winapi.WaitForSingleObject(handle, 0) != 258:
                raise RuntimeError("Fixture helper exited early " + name)
        # Keep wait-only handles to the browser descendants as well. No search by process name.
        import psutil
        browser = psutil.Process(int(pids["Login"]))
        webviews = browser.children(recursive=True)
        if not webviews:
            raise RuntimeError("Expected a WebView2 child")
        for item in webviews:
            try:
                handles["WebView-" + str(item.pid)] = _winapi.OpenProcess(0x100000, False, item.pid)
            except OSError:
                if item.is_running():
                    raise
        start = time.monotonic()
        if mode == "engine":
            _winapi.TerminateProcess(handles["Engine"], 17)
        else:
            proc.kill()
        code = proc.wait(timeout=8)
        if mode == "engine" and code != 17:
            raise RuntimeError("Unexpected exit " + str(code))
        for name, handle in handles.items():
            if _winapi.WaitForSingleObject(handle, 2000) != 0:
                raise RuntimeError("Process still active " + name)
        print("PACKAGE_JOB_OK", mode, sorted(handles), round(time.monotonic()-start, 3), flush=True)
    finally:
        if proc.poll() is None:
            proc.kill()
            proc.wait(timeout=5)
        for handle in handles.values():
            _winapi.CloseHandle(handle)


def image_path(handle):
    import ctypes
    size = ctypes.c_ulong(32768)
    buf = ctypes.create_unicode_buffer(size.value)
    if not ctypes.windll.kernel32.QueryFullProcessImageNameW(
            ctypes.c_void_p(handle), 0, buf, ctypes.byref(size)):
        raise ctypes.WinError()
    return buf.value


def fixture(work, source, files):
    # Never alter the extracted package or use an existing player profile.
    folder = work / "fixture"
    runtime = folder / "runtime"
    runtime.mkdir(parents=True)
    for name in files:
        if name != "runtime/Thru3D-Engine.pck":
            (folder / name).parent.mkdir(exist_ok=True)
            shutil.copyfile(source / name, folder / name)
    project = work / "project"
    project.mkdir()
    (project / "project.godot").write_text(
        'config_version=5\n[application]\nconfig/name="PCVR Job Test"\nrun/main_scene="res://job.tscn"\n'
        'config/use_custom_user_dir=true\nconfig/custom_user_dir_name="user_data"\n'
        '[debug]\nfile_logging/enable_file_logging=false\n', encoding="utf8")
    (project / "job.tscn").write_text(
        '[gd_scene load_steps=2 format=3]\n[ext_resource type="Script" path="res://job.gd" id="1"]\n'
        '[node name="Job" type="Node"]\nscript = ExtResource("1")\n', encoding="utf8")
    shutil.copyfile(Path(__file__).with_name("package_job.gd"), project / "job.gd")
    (project / "pcvr").mkdir()
    (project / ".godot").mkdir()
    (project / ".godot/global_script_class_cache.cfg").write_text("list=[]\n", encoding="utf8")
    for item in ("vault.gd", "portable.gd", "children.gd"):
        shutil.copyfile(ROOT / "app/pcvr/godot" / item, project / "pcvr" / item)
    env = dict(os.environ, APPDATA=str(work), LOCALAPPDATA=str(work))
    subprocess.run(["godot_console.exe", "--headless", "--xr-mode", "off", "--path", project,
                    "--script", Path(__file__).with_name("job_pack.gd").resolve(), "--",
                    runtime / "Thru3D-Engine.pck"], check=True, timeout=100, env=env, cwd=project)
    return folder


def cache_probe(folder, work):
    # Use the unmodified game, engine and launcher from the verified ZIP.
    # XR is intentionally disabled. Its missing-runtime exit is expected.
    cache = folder / "user_data/shader_cache"
    baseline = None
    installed = {p.name for p in folder.iterdir()}
    for i in range(2):
        log = work / ("cache-%d.log" % i)
        cmd = [folder / "Thru3D-PCVR.exe", "--xr-mode", "off", "--audio-driver", "Dummy",
               "--position", "-2400,-1200", "--resolution", "320x180", "--log-file", log]
        proc = subprocess.run(cmd, env=dict(os.environ, APPDATA=str(work), LOCALAPPDATA=str(work)),
                              cwd=work, timeout=75, creationflags=subprocess.CREATE_NO_WINDOW)
        content = log.read_text(encoding="utf-8-sig")
        if proc.returncode not in (0, 2) or "SCRIPT ERROR:" in content or "Can't create shader cache" in content:
            raise RuntimeError("Release startup failed: %s (exit %d)" % (log, proc.returncode))
        files = {path: path.stat().st_mtime_ns for path in cache.rglob("*") if path.is_file() and path.stat().st_size}
        if not files or (baseline and not any(files.get(path) == stamp for path, stamp in baseline.items())):
            raise RuntimeError("No persistent shader cache: " + str(log))
        if set(p.name for p in folder.iterdir()) != installed | {"user_data"}:
            raise RuntimeError("Unexpected file outside user_data")
        print("Release shader cache", i + 1, len(files), "files", flush=True)
        baseline = files


def verify(run):
    source = safe(ROOT / "build/output/pcvr" / run)
    metadata = json.loads((source / "build.json").read_text(encoding="utf-8-sig"))
    inputs = json.loads(safe(ROOT / "build/pcvr" / run / "inputs.json").read_text())
    hashes = {entry["name"]: entry["sha256"].lower() for entry in metadata["files"]}
    portable.validate(metadata, inputs, set(hashes))
    work = safe(ROOT / "build/pcvr" / ("job-package-" + uuid.uuid4().hex[:12]))
    work.mkdir()
    print("Probe directory", work, flush=True)
    archive, = source.glob("Thru3D-PCVR-*.zip")
    with zipfile.ZipFile(archive) as bundle:
        if sorted(bundle.namelist()) != sorted("Thru3D-PCVR/" + name for name in hashes):
            raise RuntimeError("Unexpected archive paths")
        bundle.extractall(work)
    folder = work / "Thru3D-PCVR"
    portable.validate(metadata, inputs, portable.members(folder))
    pack = package.listing(folder / "runtime/Thru3D-Engine.pck")
    package.check(pack, "Player")
    verify_files(folder, hashes)
    cache_probe(folder, work)
    probe = fixture(work, folder, hashes)
    binaries = {name: sha for name, sha in hashes.items() if not name.endswith(".pck")}
    verify_files(probe, binaries)
    for mode in ("engine", "launcher"):
        exercise(probe, mode)
    verify_files(probe, binaries)
    verify_files(folder, hashes)
    print("Verified", len(hashes), "files and", len(pack), "PCK entries")


def verify_files(folder, hashes):
    runtime = folder / "runtime"
    expected = {name.removeprefix("runtime/") for name in hashes if name.startswith("runtime/")}
    if {p.relative_to(runtime).as_posix() for p in runtime.rglob("*") if not p.is_dir()} != expected | {"Thru3D-Engine.pck"}:
        raise RuntimeError("Unexpected data in runtime")
    for name, digest in hashes.items():
        with (folder / name).open("rb") as stream:
            if hashlib.file_digest(stream, "sha256").hexdigest() != digest:
                raise RuntimeError("Modified installation file " + name)


if __name__ == "__main__":
    verify(sys.argv[1])
