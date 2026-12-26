"""Inspect Git inputs and Android outputs. Never edit the source tree or an APK."""
import argparse
import hashlib
import json
from pathlib import Path
import re
import stat
import subprocess
import zipfile

ROOT = Path(__file__).resolve().parents[2]
PROJECT = "app/godot/"
PROTECTED = ("app/godot", "android", "native", "cloud", "models/manifest",
             "tools/Build-Player.ps1", "tools/check_image_transfers.py", "tools/environment",
             "tools/Check-PublicSource.py", "third_party/desktop-video")
FORBIDDEN = re.compile(r"(?:res://pcvr(?:_tests)?/|app[/\\]pcvr[/\\]|tools[/\\]pcvr[/\\]|build-pcvr\.ps1|FFmpegPlayer\.dll)", re.I)


def safe(path):
    path = Path(path).absolute()
    if not path.is_relative_to(ROOT) or ".." in path.parts:
        raise ValueError("Outside checkout: " + str(path))
    for p in (path, *path.parents):
        if p == ROOT:
            return path
        if p.is_symlink() or (p.exists() and getattr(p.lstat(), "st_file_attributes", 0) & stat.FILE_ATTRIBUTE_REPARSE_POINT):
            raise ValueError("Refusing linked path " + str(p))
    raise ValueError(path)


def git(*args):
    return subprocess.check_output(["git", "-c", "safe.directory=" + ROOT.as_posix(), *args], cwd=ROOT)


def tree(revision, *roots):
    result = {}
    for item in git("ls-tree", "-rz", revision, "--", *roots).split(b"\0"):
        if not item:
            continue
        meta, name = item.decode().split("\t", 1)
        mode, kind, sha = meta.split()
        if kind != "blob" or mode not in ("100644", "100755"):
            raise ValueError("Non-file in inputs: " + name)
        result[name] = sha
    return result


def digest(data):
    return hashlib.sha256(json.dumps(data, sort_keys=True, separators=(",", ":")).encode()).hexdigest()


def inspect_config(presets, project, builder, guard):
    targets = re.findall(r'(?m)^name="([^"]+)"', presets)
    if targets != ["Quest 3", "PICO 4", "OpenXR (Experimental)"] or presets.count('platform="Android"') != 3:
        raise ValueError("Unexpected Android presets")
    if presets.count('export_filter="all_resources"') != 3 or "ROOT / 'native'" not in guard:
        raise ValueError("Re-evaluate Android scanning boundaries")
    for option in ('run/main_scene="res://scenes/launch.tscn"', 'config/distribution_channel="standard"',
                   'renderer/rendering_method="gl_compatibility"', 'openxr/default_action_map="res://openxr_action_map.tres"'):
        if option not in project.splitlines():
            raise ValueError("Android defaults changed: " + option)
    channels = ["QUEST", "PICO", "OpenXR", "PICO-CN-STORE", "QUEST-META-STORE"]
    for name in channels:
        if name not in builder:
            raise ValueError("Missing distribution: " + name)
    return {"presets": targets, "distributions": channels, "codes": re.findall(r"version/code=(\d+)", presets)}


def check_reference(path, text):
    if FORBIDDEN.search(text):
        raise ValueError("PCVR dependency in Android input: " + path)


def baseline(revision):
    revision = git("rev-parse", "--verify", revision + "^{commit}").decode().strip()
    inputs = tree(revision, *PROTECTED)
    def read(name):
        return git("show", revision + ":" + name).decode("utf-8-sig")
    config = inspect_config(read(PROJECT + "export_presets.cfg"), read(PROJECT + "project.godot"),
                            read("tools/Build-Player.ps1"), read("tools/check_image_transfers.py"))
    return dict(revision=revision, android=config, count=len(inputs), sha256=digest(inputs), inputs=inputs)


def differences(before, after):
    return sorted(k for k in set(before) | set(after) if before.get(k) != after.get(k))


def apk(path):
    with zipfile.ZipFile(path) as archive:
        contents = {}
        for entry in archive.infolist():
            name = entry.filename
            if name in contents:
                raise ValueError("Duplicate APK entry " + name)
            check_reference(name, name)
            if name.lower().endswith(".dll") or name.lower().startswith(("assets/pcvr/", "assets/pcvr_tests/", "assets/app/pcvr/")):
                raise ValueError("Windows payload in APK " + name)
            contents[name] = [entry.file_size, entry.compress_type, hashlib.sha256(archive.read(entry)).hexdigest()]
        if not {"AndroidManifest.xml", "classes.dex", "assets/project.binary"} <= contents.keys():
            raise ValueError("Incomplete Godot Android package")
        return contents


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--base", default="HEAD")
    p.add_argument("--compare")
    p.add_argument("--apk", type=Path, nargs=2)
    p.add_argument("--report", required=True)
    args = p.parse_args()
    if not re.fullmatch(r"[\w.-]+", args.report):
        p.error("Use a report filename, not a directory")
    data = baseline(args.base)
    failed = []
    if args.compare:
        current = baseline(args.compare)
        changed = differences(data["inputs"], current["inputs"])
        data["comparison"] = {"revision": current["revision"], "changed": changed}
        print("Changed production inputs", changed)
        failed += changed
    if args.apk:
        a, b = map(apk, args.apk)
        changes = differences(a, b)
        data["packages"] = {"names": [f.name for f in args.apk], "sha256": [digest(a), digest(b)],
                            "changed": {k: [a.get(k), b.get(k)] for k in changes}}
        print("APK entries", len(a), len(b), "changed", len(changes), changes[:20])
        failed += changes
    out = safe(ROOT / "build/output/pcvr" / args.report)
    out.parent.mkdir(parents=True, exist_ok=True)
    with out.open("x", encoding="utf-8") as f:
        f.write(json.dumps(data, indent=2) + "\n")
    print(out, data["count"], data["sha256"], data["android"])
    if failed:
        raise SystemExit("Differences require review")


if __name__ == "__main__":
    main()
