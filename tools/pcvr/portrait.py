"""Thru3D-Portrait.exe, the fine depth of a person in a photograph. It runs the model the headsets download, which is in
MNN's format, so the MNN they use (Build-MnnAndroid.sh) is compiled here for a Windows processor, once per checkout."""
import hashlib
import os
from pathlib import Path
import shutil
import subprocess
import sys
import uuid

ROOT = Path(__file__).resolve().parents[2]
SOURCE = ROOT / "app/pcvr/inference/portrait.cpp"
ENGINE = Path(os.environ.get("THRU3D_MNN_SOURCE", Path(os.environ.get("THRU3D_TOOL_ROOT", Path.home() / ".cache" / "thru3d-toolchain")) / "mnn/source-3.6.1"))
REVISION = "d407447ed56c4121a11ccbd266dc184ca1ead0c2"  # 3.6.1
OPTIONS = ["-DCMAKE_BUILD_TYPE=Release", "-DMNN_BUILD_SHARED_LIBS=OFF", "-DMNN_SEP_BUILD=OFF", "-DMNN_WIN_RUNTIME_MT=ON",
           "-DMNN_USE_LOGCAT=OFF", "-DMNN_BUILD_TOOLS=OFF", "-DMNN_BUILD_BENCHMARK=OFF", "-DMNN_BUILD_TEST=OFF",
           "-DMNN_BUILD_CONVERTER=OFF", "-DMNN_KLEIDIAI=OFF", "-DMNN_ARM82=OFF"]
CACHE = ROOT / "build/pcvr/mnn"
EXPECTED = {"Thru3D-Portrait.exe"}
GENTLE = getattr(subprocess, "BELOW_NORMAL_PRIORITY_CLASS", 0)


def tool(name):
    found = shutil.which(name)
    if not found:
        found = Path(os.environ.get("THRU3D_TOOL_ROOT", Path.home() / ".cache" / "thru3d-toolchain")) / "android-sdk/cmake/3.31.6/bin" / (name + ".exe")
        if not found.is_file():
            raise ValueError(name + " is needed to build the portrait engine")
    return str(found)


def engine(env):
    """The folder with MNN.lib."""
    revision = subprocess.run(["git", "-C", str(ENGINE), "rev-parse", "HEAD"], capture_output=True, text=True).stdout.strip()
    if revision != REVISION:
        raise ValueError(f"Expected MNN {REVISION[:12]} at {ENGINE}")
    compiler = shutil.which("cl.exe")
    key = hashlib.sha256("\n".join([REVISION, compiler, *OPTIONS]).encode()).hexdigest()[:16]
    done = CACHE / key
    if (done / "MNN.lib").is_file():
        return done
    work = CACHE / f"try-{uuid.uuid4().hex[:8]}"
    work.mkdir(parents=True)
    with (work / "build.log").open("wb") as log:
        for command in ([tool("cmake"), "-S", str(ENGINE), "-B", str(work), "-G", "Ninja", "-DCMAKE_MAKE_PROGRAM=" + tool("ninja"),
                         "-DCMAKE_C_COMPILER=" + Path(compiler).as_posix(), "-DCMAKE_CXX_COMPILER=" + Path(compiler).as_posix(), *OPTIONS],
                        [tool("cmake"), "--build", str(work), "--target", "MNN", "--parallel", "6"]):
            if subprocess.run(command, env=env, stdout=log, stderr=subprocess.STDOUT, creationflags=GENTLE).returncode:
                raise ValueError("The portrait engine did not build. See " + str(work / "build.log"))
    ready = CACHE / f"ready-{uuid.uuid4().hex[:8]}"
    ready.mkdir()
    shutil.copyfile(next(work.rglob("MNN.lib")), ready / "MNN.lib")
    os.replace(ready, done)
    return done


def compile_worker(work, out, env, cc, _verified=None):
    kit = Path(os.environ["ProgramFiles(x86)"]) / "Windows Kits/10/bin"
    version = max((p.name for p in kit.glob("10.*")), key=lambda v: tuple(map(int, v.split("."))))
    tools = dict(env, PATH=";".join([str(kit / version / "x64"), str(Path(shutil.which("cl.exe")).parent), os.environ["PATH"]]))
    lib = engine(tools)
    folder = work / "portrait"
    folder.mkdir()
    subprocess.run([*cc, "/I" + str(ENGINE / "include"), "/DMNN_BUILD_STATIC_LIBS", "/I" + str(SOURCE.parent), str(SOURCE),
                    "/Fe:" + str(out / "Thru3D-Portrait.exe"), "/link", "/DYNAMICBASE", "/NXCOMPAT", str(lib / "MNN.lib")],
                   env=env, cwd=folder, check=True)


if __name__ == "__main__":  # portrait.py OUT: only this program, for a test stage
    target = Path(sys.argv[1]).resolve()
    sys.path.insert(0, str(Path(__file__).parent))
    import inference
    temp = CACHE / f"obj-{uuid.uuid4().hex[:8]}"
    temp.mkdir(parents=True)
    surroundings = inference.surroundings(temp)
    compile_worker(temp, target, surroundings, ["cl.exe", "/nologo", "/O2", "/MT", "/EHsc", "/std:c++17", "/utf-8", "/DNOMINMAX"])
    print("PCVR portrait", (target / "Thru3D-Portrait.exe").stat().st_size)
