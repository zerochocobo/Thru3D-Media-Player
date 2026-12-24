"""Check the player and toolbox entries in a Godot 4.7 Android APK before installing."""
import argparse
import hashlib
from pathlib import Path
import struct
from zipfile import ZipFile


def check(apk: Path) -> None:
    # The runtime uses the sparse pack directory, even for files in assets/.
    # A valid ZIP/signature alone cannot catch a stale compiled script length.
    scripts = ["scripts/main"] + [
        f"scripts/toolbox/tool_{tool}" for tool in (
            "capture", "cards", "finder", "frames", "panorama_map", "probe",
            "ruler", "scan", "scan_preview", "scan_guide", "scan_map", "scan_mini", "scan_crop", "scan_focus", "session",
        )
    ]
    scripts += [
        f"scripts/toolbox/doodle_{part}"
        for part in (
            "session", "panel", "swatches", "wrist", "grab", "guides", "canvas",
            "mesh", "effects", "glb", "store", "space", "output",
        )
    ]
    expected = {"scripts/toolbox/tool_panorama_map.gdshader", "i18n/languages.json", "i18n/ui/zh.json"}
    for name in scripts:
        expected.update((name + ".gdc", name + ".gd.remap"))
    with ZipFile(apk) as package:
        index = package.read("assets/assets.sparsepck")
        if index[:4] != b"GDPC" or struct.unpack_from("<I", index, 4)[0] != 4:
            raise ValueError("Expected a Godot 4.7 sparse pack (format 4)")
        pos, = struct.unpack_from("<Q", index, 32)
        count, = struct.unpack_from("<I", index, pos)
        pos += 4
        for _ in range(count):
            length, = struct.unpack_from("<I", index, pos)
            pos += 4
            name = index[pos:pos + length].rstrip(b"\0").decode("utf-8")
            pos += length
            _, size, digest, _ = struct.unpack_from("<QQ16sI", index, pos)
            pos += 36
            if name not in expected:
                continue
            blob = package.read("assets/" + name)
            if len(blob) != size or hashlib.md5(blob, usedforsecurity=False).digest() != digest:
                raise ValueError(f"Stale Godot asset index for {name} ({size} vs {len(blob)} bytes)")
            if name.endswith(".gdc") and not blob.startswith(b"GDSC"):
                raise ValueError(f"Expected a compiled script for {name}")
            if name.endswith(".gd.remap") and (name[:-6] + "c").encode() not in blob:
                raise ValueError(f"Missing script remap for {name}")
            expected.remove(name)
    if expected:
        raise ValueError(f"Missing Godot entries: {sorted(expected)}")
    print(f"Verified {len(scripts)} scripts, remaps, panorama shader and translations in {apk.name}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("apk", type=Path)
    check(parser.parse_args().apk)
