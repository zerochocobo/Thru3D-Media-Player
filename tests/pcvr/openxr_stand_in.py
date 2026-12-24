"""python openxr_stand_in.py FOLDER: build the stand-in OpenXR runtime there. Prints what XR_RUNTIME_JSON must be."""
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[2]


def build(folder):
    folder = Path(folder).resolve()
    folder.mkdir(parents=True, exist_ok=True)
    compiler = Path(shutil.which("cl.exe"))
    vc = compiler.parents[3]
    sdk = Path(os.environ["ProgramFiles(x86)"]) / "Windows Kits/10"
    version = max((p.name for p in (sdk / "Include").glob("10.*") if (p / "um/Windows.h").is_file()),
                  key=lambda v: tuple(map(int, v.split("."))))
    env = dict(os.environ, TMP=str(folder), TEMP=str(folder),
               INCLUDE=";".join([str(vc / "include"), str(ROOT / "third_party/openxr/include")] +
                                [str(sdk / "Include" / version / k) for k in ("ucrt", "shared", "um")]),
               LIB=";".join([str(vc / "lib/x64")] + [str(sdk / "Lib" / version / k / "x64") for k in ("um", "ucrt")]))
    subprocess.run([str(compiler), "/nologo", "/O2", "/MT", "/LD", "/EHsc", "/std:c++17", "/utf-8", "/W3",
                    str(Path(__file__).with_suffix(".cpp")), "/Fe:openxr_stand_in.dll", "/link", "opengl32.lib"],
                   env=env, cwd=folder, check=True, stdout=subprocess.DEVNULL if __name__ != "__main__" else sys.stderr)
    manifest = folder / "openxr_stand_in.json"
    manifest.write_text(json.dumps({"file_format_version": "1.0.0", "runtime": {
        "name": "Thru3D stand-in", "library_path": str(folder / "openxr_stand_in.dll")}}), encoding="utf8")
    return manifest


if __name__ == "__main__":
    print(build(sys.argv[1]))
