"""Compare the Android bridge, shared player and the reviewed Windows port.

A direct bridge entry only indicates a matching method signature. It never
implies that a device-specific implementation or real service has been tested.
"""
import argparse
from collections import Counter
import json
from pathlib import Path
import re
from isolation import ROOT, git, digest, safe

ANDROID = "android/player-plugin/src/main/java/org/vrpassthroughplayer/plugin/QuestPlayerPlugin.kt"
BASELINE = ROOT / "tools/pcvr/parity.json"
OUTPUT = ROOT / "build/output/pcvr"
INPUTS = ("android", "app/godot", "native", "cloud/openlist", "tools/Build-Player.ps1")
PROJECT = "app/godot/project.godot"
PRESETS = "app/godot/export_presets.cfg"
NOTES = "app/pcvr/release_notes.json"


def affects_build(path):
    # Only documentation-only edits may accompany a pinned public build.
    return path not in ("README.md", "README.zh-CN.md", "CHANGELOG.md", "CHANGELOG.zh-CN.md")


def verify_revision(revision, head):
    if revision == head:
        return
    # No rename detection: moving a source into docs must still block.
    changes = git("diff", "--no-renames", "--name-only", "-z", revision, head, "--")
    if any(affects_build(name) for name in changes.decode("utf-8").split("\0") if name):
        raise ValueError("Source revision changed during sync")
    print("Documentation-only change. Keeping pinned PCVR revision", revision)


def source(name):
    return safe(ROOT / name).read_text(encoding="utf-8-sig")


def versions(project, presets, notes):
    version = re.search(r'(?m)^config/version="([^"]+)"', project)[1]
    apk = re.findall(r'(?m)^version/name="([^"]+)"', presets)
    if len(apk) < 3 or set(apk) != {version} or notes["entries"][0]["version"] != version:
        raise ValueError("Godot, APK and PCVR notes must use one version")
    return version


def api(text):
    methods = {}
    for name, args, result in re.findall(r"@UsedByGodot\s+(?:@Synchronized\s+)?fun\s+(\w+)\s*\(([^)]*)\)(?:\s*:\s*([\w?.<>]+))?", text):
        params = [a.split(":", 1)[1].strip() for a in args.split(",") if ":" in a]
        if name in methods:
            raise ValueError("Overloaded platform API needs review: " + name)
        methods[name] = "(" + ",".join(params) + ")->" + (result or "Unit")
    if len(methods) != text.count("@UsedByGodot"):
        raise ValueError("Unrecognized Android bridge declaration")
    return methods


def arity(params):
    return 0 if not params else params.count(",") + 1


def bindings(data):
    return {name: arity(args.strip()) for name, args in
            re.findall(r"(?m)^func ((?:media_|account_|set_media_server_|network_|panorama_regions_|device_status|system_media_volume|set_system_media_volume|set_mpv_narration|set_mpv_disc_title|mpv_disc_titles|web_browser_|web_video_|co_watch_voice_|narration_supported|comic_reader_|archive_|external_playback_|translation_proxy_|translation_key_|favorites_vault_|clear_media_server_|phone_form_|pc_command|pc_status|pc_input|airplay_receiver_|dlna_receiver_|preview_background_|audio_preview_|control_audio_|stop_audio_|seek_audio_|book_|original_capture_|local_thumbnail_|background_resource_|total_memory_|mpv_danmaku_|bilibili_danmaku_|clear_playback_|set_playback_)\w*)\(([^)]*)\)", data)}


def compare(methods, pc):
    rows = {}
    for name, signature in methods.items():
        params = signature[1:signature.index(")")]
        if name in pc and pc[name] != arity(params):
            raise ValueError("Bridge arity differs: " + name)
        rows[name] = signature + (" direct" if name in pc else " indirect-or-missing")
    return rows


def snapshot():
    inputs = {}
    for entry in git("ls-tree", "-z", "HEAD", "--", *INPUTS).split(b"\0"):
        if entry:
            meta, key = entry.decode().split("\t", 1)
            inputs[key] = meta.split()[-1]
    if set(inputs) != set(INPUTS):
        raise ValueError("Incomplete Android input tree")
    pc = "\n".join(source("app/pcvr/godot/" + name + ".gd") for name in ("files", "network", "platform_services", "capture", "read_aloud", "device", "panorama", "rooms", "disc", "airplay", "remote"))
    methods = compare(api(source(ANDROID)), bindings(pc))
    library = source("app/pcvr/godot/library.gd")
    caps = source("app/pcvr/godot/capabilities.gd")
    return {
        "version": versions(source(PROJECT), source(PRESETS), json.loads(source(NOTES))),
        "reviewed_trees": inputs,
        "pc_navigation": re.findall(r"Section\.(\w+)", library.split("return [", 1)[1].split("]", 1)[0]),
        "pc_action_policy": digest(caps),
        "pc_blocks": re.findall('"([^"]+)"', caps.split("const UNAVAILABLE :=", 1)[1].split("]", 1)[0]),
        "pc_blocked_prefixes": re.findall('"([^"]+)"', caps.split("for prefix in [", 1)[1].split("]", 1)[0]),
        "methods": methods,
    }


def differences(reviewed, current):
    result = []
    for key in sorted(set(reviewed) | set(current)):
        if reviewed.get(key) == current.get(key):
            continue
        if key not in ("methods", "reviewed_trees"):
            result.append(key)
            continue
        for item in sorted(set(reviewed.get(key, {})) | set(current.get(key, {}))):
            if reviewed.get(key, {}).get(item) != current.get(key, {}).get(item):
                result.append(key + "." + item)
    return result


def check(candidate=False, pinned=False):
    if pinned or candidate:
        dirty = git("status", "--porcelain", "--", *INPUTS, NOTES, "app/pcvr/godot", "tools/pcvr/parity.json")
        if dirty and pinned:
            raise ValueError("Pinned sync check requires clean app sources and reviewed baseline")
        if candidate and git("status", "--porcelain", "--", *INPUTS):
            raise ValueError("Commit shared changes before generating a review candidate")
    current = snapshot()
    if candidate:
        target = safe(OUTPUT / "parity-candidate.json")
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text(json.dumps(current, indent=2, sort_keys=True) + "\n", encoding="utf-8")
        print("Review candidate only:", target)
    reviewed = json.loads(BASELINE.read_text(encoding="utf-8")) if BASELINE.is_file() else {}
    changes = differences(reviewed, current)
    if changes and not candidate:
        raise ValueError("PCVR sync review required: " + ", ".join(changes[:30]) +
                         ". See docs/PCVR.md")
    print("Version", current["version"], "Android bindings", len(current["methods"]),
          dict(Counter(v.split()[-1] for v in current["methods"].values())))
    return current


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--candidate", action="store_true")
    parser.add_argument("--pinned", action="store_true")
    parser.add_argument("--revision")
    args = parser.parse_args()
    if args.revision:
        verify_revision(git("rev-parse", "--verify", args.revision + "^{commit}").decode().strip(),
                        git("rev-parse", "HEAD").decode().strip())
    check(args.candidate, args.pinned)
