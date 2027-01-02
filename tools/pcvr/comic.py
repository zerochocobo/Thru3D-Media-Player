"""Run the headset's comic page reader in its own Windows process, with the same three models."""
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import uuid
import zipfile

from isolation import ROOT, safe
import inference
import narration

PROGRAM = "Thru3D-Comic.exe"
LICENSE = "Comic-Dependencies.zip"
SOURCE = "app/pcvr/comic/comic.cpp"
CODE = "native/narration/"
HEADERS = ["comic_ocr.h", "comic_regions.h", "comic_text.h", "ort_environment.h"]
NOTICE = "third_party/comic-ocr"
MODEL = json.loads((ROOT / NOTICE / "model.json").read_text(encoding="utf8"))
FOLDER = "models/" + MODEL["directory"] + "/"
INPUTS = [SOURCE, "app/pcvr/inference/pipe.h", NOTICE, "third_party/kuromoji", CODE + "comic_ocr.cpp", *(CODE + name for name in HEADERS)]
EXPECTED = {PROGRAM, LICENSE} | set(MODEL["files"])
BASE = ROOT / "build/pcvr/comic"


def compile_program(dest):
    compiler = Path(shutil.which("cl.exe"))
    vc = compiler.parents[3]
    sdk = Path(os.environ["ProgramFiles(x86)"]) / "Windows Kits/10"
    version = max((p.name for p in (sdk / "Include").glob("10.*")), key=lambda v: tuple(map(int, v.split("."))))
    work = safe(BASE / ("obj-" + uuid.uuid4().hex[:10]))
    work.mkdir(parents=True)
    sha = narration.DEPS["json.hpp"][0]
    source = next(p for p in (ROOT / "tmp/pcvr-ai/json.hpp", ROOT / "tmp/narration-deps/json.hpp") if p.is_file())
    shutil.copyfile(inference.verified(source, sha), work / "json.hpp")
    package = inference.verified(inference.CACHE / inference.ORT, inference.ARCHIVES[inference.ORT][0])
    with zipfile.ZipFile(package) as bundle:
        for name in bundle.namelist():
            if name.startswith("build/native/include/") and name.endswith(".h"):
                (work / Path(name).name).write_bytes(bundle.read(name))
    for name in HEADERS:
        # A program, not a library: nothing of it is exported.
        text = safe(ROOT / CODE / name).read_text(encoding="utf8")
        (work / name).write_text(text.replace("__declspec(dllexport)", ""), encoding="utf8")
    engine = safe(ROOT / CODE / "comic_ocr.cpp").read_text(encoding="utf8")
    for old, new in [
            # The player's copy has a name of its own: Windows brings an older onnxruntime.dll.
            ('L"onnxruntime.dll"', 'L"pcvr-ort.dll"'),
            # Two threads suit a headset. A page takes 5 to 7 processor seconds here.
            ("options.SetIntraOpNumThreads(2)", "options.SetIntraOpNumThreads(std::clamp(int(std::thread::hardware_concurrency())/2,2,4))"),
            ('#include "comic_ocr.h"\n', '#include "comic_ocr.h"\n#include <thread>\n')]:
        if engine.count(old) != 1:
            raise ValueError("Review the comic page reader: " + old)
        engine = engine.replace(old, new)
    (work / "comic_ocr.cpp").write_text(engine, encoding="utf8")
    env = dict(os.environ, TMP=str(work), TEMP=str(work),
               INCLUDE=";".join([str(vc / "include")] + [str(sdk / "Include" / version / k) for k in ("ucrt", "shared", "um")]),
               LIB=";".join([str(vc / "lib/x64")] + [str(sdk / "Lib" / version / k / "x64") for k in ("um", "ucrt")]))
    subprocess.run([str(compiler), "/nologo", "/O2", "/MT", "/EHsc", "/std:c++17", "/utf-8", "/I" + str(work),
                    str(safe(ROOT / SOURCE)), "comic_ocr.cpp", "/Fe:" + str(safe(Path(dest)) / PROGRAM),
                    "/link", "/DYNAMICBASE", "/NXCOMPAT"], env=env, cwd=work, check=True)


def build(dest):
    dest = safe(Path(dest))
    for name, info in MODEL["files"].items():
        shutil.copyfile(inference.verified(ROOT / FOLDER / name, info["sha256"]), dest / name)
    with zipfile.ZipFile(dest / LICENSE, "x", zipfile.ZIP_DEFLATED) as z:
        for name in ("LICENSE.PaddleOCR", "LICENSE.RapidOCR", "NOTICE.txt", "model.json"):
            z.write(safe(ROOT / NOTICE / name), name)
        z.write(ROOT / "third_party/narration/LICENSE.nlohmann-json", "LICENSE.nlohmann-json")
        # Japanese readings for the voice. The dictionary itself is inside the services program.
        for name in ("LICENSE.md", "NOTICE.md", "CONTRIBUTORS.md"):
            z.write(safe(ROOT / "third_party/kuromoji" / name), "kuromoji-" + name)
    compile_program(dest)


if __name__ == "__main__":
    build(Path(sys.argv[1]))
