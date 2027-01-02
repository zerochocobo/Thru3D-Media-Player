"""python -B tests/pcvr/placed_sound.py [speaker_line]: build and run placed_sound.cpp, the check of pcvr_surround.h by
itself, or that of pcvr_speakers.h."""
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[2]


def main():
    name = sys.argv[1] if len(sys.argv) > 1 else "placed_sound"
    compiler = Path(shutil.which("cl.exe"))
    vc = compiler.parents[3]
    sdk = Path(os.environ["ProgramFiles(x86)"]) / "Windows Kits/10"
    version = max((p.name for p in (sdk / "Include").glob("10.*") if (p / "um/Windows.h").is_file()),
                  key=lambda v: tuple(map(int, v.split("."))))
    with tempfile.TemporaryDirectory() as folder:
        env = dict(os.environ, TMP=folder, TEMP=folder,
                   INCLUDE=";".join([str(vc / "include")] + [str(sdk / "Include" / version / k) for k in ("ucrt", "shared", "um")]),
                   LIB=";".join([str(vc / "lib/x64")] + [str(sdk / "Lib" / version / k / "x64") for k in ("um", "ucrt")]))
        made = subprocess.run([str(compiler), "/nologo", "/O2", "/MT", "/EHsc", "/std:c++17", "/utf-8", "/DNOMINMAX",
                               "/I" + str(ROOT / "app/pcvr/native"), "/I" + str(ROOT / "native/mpv"),
                               str(Path(__file__).with_name(name + ".cpp")), "/Fe:%s.exe" % name], env=env, cwd=folder, capture_output=True)
        if made.returncode:
            sys.exit(made.stdout.decode("utf8", "replace"))
        return subprocess.run([str(Path(folder) / (name + ".exe"))], cwd=folder).returncode


if __name__ == "__main__":
    sys.exit(main())
