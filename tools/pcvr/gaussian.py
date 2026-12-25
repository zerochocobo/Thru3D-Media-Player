"""Build the same static-cloud renderer for the staged Windows player."""
import hashlib
import os
from pathlib import Path
import shutil
import subprocess
import uuid

from isolation import ROOT, git, safe

DLL = "ThruGaussian.dll"
CONFIG = "pcvr/decoder/gaussian.gdextension"
# Every warning in our own code is an error; what the library's templates do inside is not ours to change.
HEADERS = ("/external:anglebrackets", "/external:W0")
SOURCES = ("decode.cpp", "hierarchy.cpp", "visibility.cpp", "gd_binding.cpp")
INPUTS = tuple("native/gaussian/" + name for name in (*SOURCES, "cloud.h", "draw_tiles.h", "gd_binding.h")) + (
    "native/xr-layer/gdextension/gdextension_interface.h",)


def build(destination, revision=None):
    """Take all ABI headers and sources from the same revision as the scripts."""
    compiler = Path(shutil.which("cl.exe"))
    vc = compiler.parents[3]
    sdk = Path(os.environ["ProgramFiles(x86)"]) / "Windows Kits/10"
    version = max((p.name for p in (sdk / "Include").glob("10.*") if (p / "um/Windows.h").is_file()),
                  key=lambda v: tuple(map(int, v.split("."))))
    work = safe(ROOT / "build/pcvr/gaussian" / ("obj-" + uuid.uuid4().hex[:10]))
    work.mkdir(parents=True)
    for source in INPUTS:
        data = git("show", revision + ":" + source) if revision else safe(ROOT / source).read_bytes()
        (work / Path(source).name).write_bytes(data)
    env = dict(os.environ, TMP=str(work), TEMP=str(work),
               INCLUDE=";".join([str(vc / "include")] + [str(sdk / "Include" / version / k)
                                for k in ("ucrt", "shared", "um")]),
               LIB=";".join([str(vc / "lib/x64")] + [str(sdk / "Lib" / version / k / "x64") for k in ("um", "ucrt")]))
    target = safe(Path(destination)) / DLL
    # A name used again in an inner block (C4456) is no mistake, and the headset's compiler lets it pass.
    subprocess.run([str(compiler), "/nologo", "/O2", "/MT", "/LD", "/EHsc", "/std:c++17", "/utf-8",
                    "/W4", "/wd4456", "/WX", *HEADERS, "/guard:cf", *SOURCES, "/Fe:" + str(target), "/link", "/DYNAMICBASE",
                    "/NXCOMPAT", "/GUARD:CF", "/IMPLIB:" + str(work / "gaussian.lib")],
                   env=env, cwd=work, check=True)
    return hashlib.sha256(target.read_bytes()).hexdigest()


def stage(project, libs, revision=None):
    path = safe(project / CONFIG)
    libs[DLL] = build(path.parent, revision)
    path.write_text('[configuration]\nentry_symbol = "thru3d_gaussian_init"\ncompatibility_minimum = "4.7"\n\n'
                    '[libraries]\nwindows.x86_64 = "res://pcvr/decoder/'+DLL+'"\n', encoding="utf8")
    with safe(project / ".godot/extension_list.cfg").open("a", encoding="utf8") as entries:
        entries.write("res://" + CONFIG + "\n")
