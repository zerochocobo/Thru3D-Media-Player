"""Check a non-embedded Godot 4.7.2 Windows PCK without running the player."""
from pathlib import Path
import json
import re
import struct
import sys


def listing(path, expected_notes=None):
    with path.open("rb") as stream:
        magic, version, major, minor, patch, flags, base, directory = struct.unpack("<4sIIIIIQQ", stream.read(40))
        if (magic, version, major, minor, patch, flags) != (b"GDPC", 4, 4, 7, 2, 2):
            raise ValueError("Review Windows PCK format")
        stream.seek(directory)
        count, = struct.unpack("<I", stream.read(4))
        found = set()
        for _ in range(count):
            size, = struct.unpack("<I", stream.read(4))
            if not 0 < size < 16384:
                raise ValueError("Invalid resource name")
            name = stream.read(size).rstrip(b"\x00").decode()
            offset, length, _, options = struct.unpack("<QQ16sI", stream.read(36))
            if name in found or ".." in name.split("/") or base + offset + length > directory or options:
                raise ValueError("Unexpected packed resource " + name)
            if expected_notes is not None and name == "data/release_notes.json":
                if length > 4 * 1024 * 1024:
                    raise ValueError("Oversized release notes")
                cursor = stream.tell()
                stream.seek(base + offset)
                if json.loads(stream.read(length)) != expected_notes:
                    raise ValueError("PCVR release notes do not match the staged PC snapshot")
                stream.seek(cursor)
            found.add(name)
    return found


def check(names, mode):
    required = {"project.binary", "pcvr/decoder/player.gdextension", ".godot/extension_list.cfg"}
    if mode in ("Test", "Player"):
        required.add("pcvr/decoder/gaussian.gdextension")
    if mode in ("Player", "Test"):
        required.update({"data/release_notes.json", "pcvr/main.tscn.remap", "pcvr/start.gdc", "pcvr/portable.gdc", "pcvr/main.gdc", "pcvr/video.gdc", "pcvr/airplay.gdc", "pcvr/remote.gdc",
                         "pcvr/display.gdc", "pcvr/library.gdc", "pcvr/captions.gdc", "pcvr/files.gdc",
                         "pcvr/network.gdc", "pcvr/sources.gdc", "pcvr/account_panel.gdc", "pcvr/cloud.gdc",
                         "pcvr/file_operations.gdc", "pcvr/inference.gdc", "pcvr/film_tasks.gdc", "pcvr/vault.gdc", "pcvr/services.gdc", "pcvr/subtitle_store.gdc", "pcvr/platform_services.gdc", "pcvr/move_store.gdc", "pcvr/music_preview.gdc", "pcvr/reader.gdc", "pcvr/pdf.gdc", "pcvr/comic.gdc", "pcvr/comic_voice.gdc", "pcvr/local_thumbnail.gdc", "pcvr/capture.gdc", "pcvr/picture.gdc", "pcvr/picture_glsl.gdc", "pcvr/scene_cache.gdc", "pcvr/texture_binding.gdc", "pcvr/vision.gdc", "pcvr/speech.gdc", "pcvr/language_packs.gdc", "pcvr/dual_captions.gdc", "pcvr/photo.gdc",
                         "pcvr/player_menu.gdc", "pcvr/capabilities.gdc", "pcvr/rooms.gdc", "pcvr/volume.gdc", "pcvr/music_decode.gdc",
                         "pcvr/read_aloud.gdc", "pcvr/voice_lab.gdc", "pcvr/voice_helper.gdc", "pcvr/web.gdc", "pcvr/web_surface.gdc", "pcvr/disc.gdc",
                         "pcvr/protected_file.gdc", "pcvr/device.gdc", "pcvr/panorama.gdc", "pcvr/photo_codec.gdc", "pcvr/motion.gdc", "pcvr/panorama_depth.gdc", "pcvr/photo_splat.gdc", "scripts/main.gdc"})
    if mode == "Probe":
        required.update({"pcvr_tests/xr_probe.tscn.remap", "pcvr_tests/xr_probe.gdc"})
    if required - names:
        raise ValueError("Missing " + str(required - names))
    for name in names:
        if (name.startswith(("addons/quest_player/", "addons/godotopenxrvendors/", "addons/webrtc_native/", "tests/", "media/"))
                or re.search(r"\.(?:so|aar|apk|keystore|jks|dll)$", name, re.I)
                or (name.startswith("pcvr_tests/") and (mode != "Probe" or not name.startswith("pcvr_tests/xr_probe.")))):
            raise ValueError("Unexpected Windows resource " + name)


if __name__ == "__main__":
    expected = json.loads(Path(sys.argv[3]).read_bytes()) if len(sys.argv) > 3 else None
    entries = listing(Path(sys.argv[1]), expected)
    check(entries, sys.argv[2])
    print("Windows PCK verified", len(entries), "entries")
