"""The Windows page renderer for PDF. The renderer itself is part of Windows, so nothing else is packed."""
import os
from pathlib import Path
import shutil
import subprocess
import sys
import uuid

from isolation import ROOT, safe

PROGRAM = "Thru3D-Pdf.exe"
SOURCE = "app/pcvr/pdf/pdf.cpp"
INPUTS = [SOURCE, "app/pcvr/pdf/source.h", "app/pcvr/inference/pipe.h"]
BASE = ROOT / "build/pcvr/pdf"


def build(dest):
    compiler = Path(shutil.which("cl.exe"))
    vc = compiler.parents[3]
    sdk = Path(os.environ["ProgramFiles(x86)"]) / "Windows Kits/10"
    version = max((p.name for p in (sdk / "Include").glob("10.*") if (p / "cppwinrt/winrt/Windows.Data.Pdf.h").is_file()),
                  key=lambda v: tuple(map(int, v.split("."))))
    work = safe(BASE / ("obj-" + uuid.uuid4().hex[:10]))
    work.mkdir(parents=True)
    env = dict(os.environ, TMP=str(work), TEMP=str(work),
               INCLUDE=";".join([str(vc / "include")] + [str(sdk / "Include" / version / k)
                                for k in ("ucrt", "shared", "um", "winrt", "cppwinrt")]),
               LIB=";".join([str(vc / "lib/x64")] + [str(sdk / "Lib" / version / k / "x64") for k in ("um", "ucrt")]))
    subprocess.run([str(compiler), "/nologo", "/O2", "/MT", "/EHsc", "/std:c++17", "/utf-8", "/DNOMINMAX", "/DUNICODE",
                    str(safe(ROOT / SOURCE)), "/Fe:" + str(safe(Path(dest)) / PROGRAM), "/link", "/DYNAMICBASE", "/NXCOMPAT",
                    "/GUARD:CF", "windowsapp.lib", "winhttp.lib", "shlwapi.lib", "shcore.lib", "windowscodecs.lib", "ole32.lib",
                    "d3d11.lib", "d2d1.lib", "dxgi.lib", "windows.data.pdf.lib"],
                   env=env, cwd=work, check=True)


if __name__ == "__main__":
    build(Path(sys.argv[1]))
