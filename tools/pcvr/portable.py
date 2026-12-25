"""Create and re-read an unsigned Windows preview archive from a pinned player build."""
import hashlib
import json
import re
import sys
import zipfile
from datetime import date

from isolation import ROOT, safe, git
from package import listing, check
import companions
import gaussian
import licenses
import rooms


def layout(name):
    return name if name in (companions.LAUNCHER, "README.txt") else "runtime/" + name


def members(folder):
    # Two levels and the one web video folder, including hidden entries. Never follow a junction or
    # pick up data from a previously used copy.
    if {safe(p).name for p in folder.iterdir()} != {companions.LAUNCHER, "README.txt", "runtime"}:
        raise ValueError("Unexpected portable root")
    runtime = safe(folder / "runtime")
    web = safe(runtime / companions.web_video.FOLDER)
    paths = [folder / companions.LAUNCHER, folder / "README.txt", *(p for p in runtime.iterdir() if p != web), *web.iterdir()]
    if not all(safe(p).is_file() for p in paths):
        raise ValueError("Expected regular portable files")
    return {p.relative_to(folder).as_posix() for p in paths}


def validate(build, inputs, names):
    if (build["mode"] != "Player" or build["source"] != "Revision"
            or build["build"] not in ("Debug", "Release") or inputs.get("dirty_paths")
            or inputs["revision"] != build["head"] or inputs["mode"] != build["mode"]
            or inputs["build"] != build["build"] or inputs["input_hash"] != build["input_hash"]):
        raise ValueError("Not a matching revision build")
    expected = companions.EXPECTED | {"Thru3D-Engine.exe", "Thru3D-Engine.pck", "LICENSE", "README.txt",
                "LICENSE-ffmpeg.txt", "LICENSE-EIRTeam-gdextension.txt", "LICENSE-godot-cpp.txt"}
    deps = json.loads((ROOT / "third_party/desktop-video/manifest.json").read_text())
    expected.update(entry["name"] for entry in deps["files"])
    expected.update((companions.stereo.DLL, gaussian.DLL))
    if inputs["build"]=="Debug":
        expected.update((rooms.DLL, rooms.NOTICE))
    expected.update(companions.web_video.FOLDER + "/" + name for name in companions.web_video.names())
    expected = {layout(name) for name in expected}
    if names != expected or len(build["files"]) != len(expected) or {entry["name"] for entry in build["files"]} != expected:
        raise ValueError("Unexpected portable files " + repr(names ^ expected))


def archive_name(build, project, day):
    """The headset releases' own style: Thru3D-<platform>-<version>-release-<yyyymmdd>."""
    version = re.search(r'(?m)^config/version="(\d+\.\d+\.\d+)"\s*$', project)
    if not version:
        raise ValueError("No version in the pinned project")
    return f'Thru3D-PCVR-{version[1]}-{build["build"].lower()}-{day:%Y%m%d}'


def pack(run):
    if not re.fullmatch(r"[a-zA-Z0-9_-]{1,32}", run):
        raise ValueError("Invalid run")
    out = safe(ROOT / "build/output/pcvr" / run)
    inputs = json.loads(safe(ROOT / "build/pcvr" / run / "inputs.json").read_text())
    build = json.loads(safe(out / "build.json").read_text(encoding="utf-8-sig"))
    folder = safe(out / "Thru3D-PCVR")
    names = members(folder)
    validate(build, inputs, names)
    entries = listing(folder / layout("Thru3D-Engine.pck"))
    check(entries, "Player")
    if (rooms.CONFIG in entries) != (build["build"] == "Debug"):
        raise ValueError("Mismatched room extension in PCVR package")
    for relative in names:
        name = relative.removeprefix("runtime/")
        if name == "README.txt" or name.startswith("LICENSE") or name in companions.NOTICES:
            source = (companions.NOTICES[name] if name in companions.NOTICES else
                      "app/pcvr/portable/START.txt" if name == "README.txt" else
                      name if name == "LICENSE" else "third_party/desktop-video/" + name)
            actual = (folder / relative).read_bytes().replace(b"\r\n", b"\n")
            if actual != git("show", build["head"] + ":" + source).replace(b"\r\n", b"\n"):
                raise ValueError("Notice differs from pinned source " + name)
    licenses.verify(folder / "runtime", licenses.reader(build["head"]))
    hashes = {entry["name"]: entry["sha256"].lower() for entry in build["files"]}
    title = archive_name(build, git("show", build["head"] + ":app/godot/project.godot").decode("utf-8"), date.today())
    archive = safe(out / (title + ".zip"))
    with zipfile.ZipFile(archive, "x", zipfile.ZIP_DEFLATED, compresslevel=4) as target:
        for name in sorted(names):
            target.write(folder / name, "Thru3D-PCVR/" + name)
    with zipfile.ZipFile(archive) as bundle:
        for name, expected in hashes.items():
            with bundle.open("Thru3D-PCVR/" + name) as stream:
                if hashlib.file_digest(stream, "sha256").hexdigest() != expected:
                    raise ValueError("Content mismatch " + name)
    with archive.open("rb") as stream:
        checksum = hashlib.file_digest(stream, "sha256").hexdigest()
    with safe(out / (archive.name + ".sha256")).open("x", encoding="ascii") as dest:
        dest.write(checksum + "  " + archive.name + "\n")
    print("Verified internal portable preview", archive, checksum)


if __name__ == "__main__":
    pack(sys.argv[1])
