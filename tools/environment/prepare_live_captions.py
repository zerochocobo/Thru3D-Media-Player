"""Build the speech recognizer of screen mirroring: native/tinyasr for Android, as build/live-captions/libtinyasr.a.

python -I -B tools/environment/prepare_live_captions.py [--force]

Needs the rustc named in third_party/tinyasr/model.json. Its Android standard library is fetched once, checked and
kept under build/, so the Rust installation of this computer stays as it is. Nothing is rebuilt while the source,
the pins and this script are unchanged.
"""
import argparse
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tarfile
import urllib.request

ROOT = Path(__file__).resolve().parents[2]
MANIFEST = ROOT / "third_party/tinyasr/model.json"
SOURCE = ROOT / "native/tinyasr"
OUT = ROOT / "build/live-captions"


def digest(path):
    with path.open("rb") as source:
        return hashlib.file_digest(source, "sha256").hexdigest()


def inputs():
    """One hash over what decides the library."""
    total = hashlib.sha256()
    for path in [Path(__file__).resolve(), MANIFEST, *sorted(SOURCE.rglob("*.rs")), *sorted(SOURCE.rglob("*.h"))]:
        # Line ends depend on the checkout, not on the source.
        total.update(path.relative_to(ROOT).as_posix().encode() + b"\0" + path.read_bytes().replace(b"\r\n", b"\n") + b"\0")
    return total.hexdigest()


def compiler(version):
    for name in ("rustc", str(Path.home() / ".cargo/bin/rustc")):
        found = shutil.which(name)
        if found and subprocess.run([found, "--version"], capture_output=True, text=True).stdout.split()[1:2] == [version]:
            return found
    raise SystemExit(f"Install Rust {version} to build the live caption recognizer (https://rustup.rs).")


def standard_library(pin, target):
    """A sysroot holding only the Android library of the same compiler."""
    sysroot = OUT / "sysroot"
    library = sysroot / "lib/rustlib" / target / "lib"
    done = sysroot / (pin["sha256"] + ".ready")
    if done.is_file() and library.is_dir():
        return sysroot
    archive = OUT / pin["url"].rsplit("/", 1)[1]
    if not archive.is_file() or digest(archive) != pin["sha256"]:
        temporary = archive.with_suffix(".partial")
        with urllib.request.urlopen(pin["url"], timeout=60) as answer, temporary.open("wb") as file:
            shutil.copyfileobj(answer, file)
        if temporary.stat().st_size != pin["bytes"] or digest(temporary) != pin["sha256"]:
            temporary.unlink()
            raise SystemExit("The Rust standard library for Android failed its check.")
        os.replace(temporary, archive)
    library.mkdir(parents=True, exist_ok=True)
    with tarfile.open(archive) as source:
        for member in source:
            path = Path(member.name)
            # Only the libraries themselves, by name: no path of the archive is used.
            if member.isfile() and path.parent.parts[-4:] == ("lib", "rustlib", target, "lib"):
                with source.extractfile(member) as data, (library / path.name).open("wb") as file:
                    shutil.copyfileobj(data, file)
    done.write_text("")
    return sysroot


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--force", action="store_true")
    args = parser.parse_args()
    library, receipt, wanted = OUT / "libtinyasr.a", OUT / "receipt.json", inputs()
    if not args.force and library.is_file() and receipt.is_file():
        known = json.loads(receipt.read_text(encoding="utf-8"))
        if known == {"inputs": wanted, "sha256": digest(library)}:
            print("Live caption recognizer verified.")
            return
    OUT.mkdir(parents=True, exist_ok=True)
    pins = json.loads(MANIFEST.read_text(encoding="utf-8"))["compiler"]
    temporary = OUT / "libtinyasr.building.a"
    subprocess.run([compiler(pins["rustc"]), "--edition", "2024", "--crate-name", "tinyasr", "--crate-type", "staticlib",
                    "--target", pins["target"], "--sysroot", str(standard_library(pins["std"], pins["target"])),
                    "-C", "opt-level=3", "-C", "codegen-units=1", "-C", "panic=abort", "--cfg", 'feature="std"', "--cfg", 'feature="c-api"',
                    "--remap-path-prefix", f"{SOURCE}=tinyasr", "-A", "warnings", str(SOURCE / "src/lib.rs"), "-o", str(temporary)], check=True)
    os.replace(temporary, library)
    receipt.write_text(json.dumps({"inputs": wanted, "sha256": digest(library)}) + "\n", encoding="utf-8")
    print("Live caption recognizer built:", library.stat().st_size, "bytes")


if __name__ == "__main__":
    sys.exit(main())
