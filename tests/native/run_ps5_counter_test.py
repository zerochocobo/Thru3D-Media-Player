"""Build ps5_counter_test.c with the PS5 core's encryption and run it on this PC.

python -B tests/native/run_ps5_counter_test.py [--source gkcrypt.c] [--openssl DIR]
The core's own file is the default; --source takes the one a CMake build wrote instead.
"""
import argparse
import os
from pathlib import Path
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[2]
CORE = ROOT / "build/ps5/core-1.10.1/lib"
VSWHERE = Path(os.environ.get("ProgramFiles(x86)", "")) / "Microsoft Visual Studio/Installer/vswhere.exe"


def main():
    args = argparse.ArgumentParser()
    args.add_argument("--source", type=Path, default=CORE / "src/gkcrypt.c")
    args.add_argument("--openssl", type=Path, default=Path(r"C:\ProgramData\anaconda3\Library"))
    args = args.parse_args()
    studio = subprocess.check_output([VSWHERE, "-latest", "-products", "*", "-property", "installationPath"],
                                     text=True).strip()
    with tempfile.TemporaryDirectory(ignore_cleanup_errors=True) as out:
        config = Path(out) / "include/chiaki"
        config.mkdir(parents=True)
        (config / "config.h").write_text("#define CHIAKI_LIB_ENABLE_OPUS 0\n")
        sources = [Path(__file__).with_name("ps5_counter_test.c"), args.source.resolve(),
                   *(CORE / "src" / name for name in ("log.c", "thread.c", "time.c", "random.c"))]
        script = Path(out) / "build.cmd"
        script.write_text("\n".join([
            "@echo off", "set VSCMD_SKIP_SENDTELEMETRY=1", f'call "{studio}\\VC\\Auxiliary\\Build\\vcvars64.bat" >nul || exit /b 9',
            f'cl /nologo /std:c11 /O1 /MT /w /D_CRT_SECURE_NO_WARNINGS /I"{out}\\include" /I"{CORE}\\include" '
            f'/I"{CORE}\\src" /I"{args.openssl}\\include" ' + " ".join(f'"{s}"' for s in sources) +
            f' /Fe:test.exe /link /LIBPATH:"{args.openssl}\\lib" libcrypto.lib ws2_32.lib bcrypt.lib || exit /b 8',
            f'set "PATH={args.openssl}\\bin;%PATH%"', ".\\test.exe"]))
        return subprocess.run(["cmd", "/c", str(script)], cwd=out, stdin=subprocess.DEVNULL, timeout=90).returncode


if __name__ == "__main__":
    sys.exit(main())
