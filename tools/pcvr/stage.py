"""Assemble a disposable Windows project. Shared files are never patched in place."""
import argparse
import controllers
import rooms
import hashlib
import io
import json
from pathlib import Path
import re
import shutil
import sys
import tarfile
from isolation import ROOT, PROJECT, git, tree, check_reference, digest, safe
from flat import portable_script, web_page_shader, video_pair_shader, chroma_shader, coordinates_shader

sys.path.insert(0, str(ROOT / "tools"))
from check_image_transfers import EXCEPTIONS, violations
from check_release_notes import check as check_notes

PC = "app/pcvr/"

# Extend the exact-call review list only inside the isolated Windows build.
# No runtime framebuffer transfers. Keep duplicate call detection in violations().
EXCEPTIONS.update({
    # One persistent reader paper file, sealed before replacing a prior selection.
    PC+"godot/scene_cache.gd": ["var data := texture.save_png_to_buffer()"],
    # Generated offline photo, archive and EPUB fixtures. None ship in Player.
    PC+"tests/test_volume.gd": ['z.write_file(img.save_png_to_buffer())'],
    PC+"tests/test_web_faults.gd": ['body = Image.create(16,16,false,Image.FORMAT_RGB8).save_png_to_buffer()'],
    PC+"tests/test_photo_next.gd": ['if image.save_png(path)!=OK:'],
    PC+"tests/test_player.gd": ['check(tile.save_png(sample)==OK,"Synthetic photo")',
                                '"OPS/art/book.png":picture.save_png_to_buffer()}'],
})

CONFIG = "project.godot"
MAP = "openxr_action_map.tres"
PRESETS = "export_presets.cfg"
TARGETS = ("scripts/", "shaders/", "scenes/", "assets/", "branding/", "audio/", "environments/",
           "models/", "book_fonts/", "i18n/", "backgrounds/", "input/", "scene_library/",
           "addons/gdgs/", "addons/tube/", "data/")
PROFILES = ("oculus/touch_controller", "khr/simple_controller")


def file_hash(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def actions(source):
    """Keep the shared action set, only hand paths and desktop interaction profiles."""
    parts = re.split(r"(?m)(?=^\[(?:sub_resource|resource)\b)", source)
    blocks = {re.search(r'id="([^"]+)"', part)[1]: part for part in parts[1:-1]}
    refs = re.compile(r'SubResource\("([^"]+)"\)')
    keep = []
    for name, part in blocks.items():
        if any(f'interaction_profile_path = "/interaction_profiles/{p}"' in part for p in PROFILES):
            keep.append(name)
    if len(keep) != len(PROFILES):
        raise ValueError("Unexpected controller profiles")
    for ident, part in blocks.items():
        if part.startswith('[sub_resource type="OpenXRActionSet"'):
            blocks[ident] = re.sub(r'SubResource\("OpenXRAction_mouse_\w+"\), ?', "", part)
        if "toplevel_paths =" in part:
            blocks[ident] = re.sub(r'(?m)^toplevel_paths = .+$',
                                   'toplevel_paths = PackedStringArray("/user/hand/left", "/user/hand/right")', part)
    controllers.extend(blocks, keep)
    profiles = ", ".join(f'SubResource("{k}")' for k in keep)
    end = re.sub(r"(?m)^interaction_profiles = .+$", "interaction_profiles = [" + profiles + "]", parts[-1])
    needed, queue = set(), refs.findall(end)
    while queue:
        ident = queue.pop()
        if ident not in needed:
            needed.add(ident)
            queue += refs.findall(blocks[ident])
    result = parts[0] + "".join(part for k, part in blocks.items() if k in needed) + end
    if "/user/mouse" in result or "android/" in result or "/user/eyes" in result:
        raise ValueError("Unexpected device in desktop action map")
    return result


def settings(source, entry, renderer, mode="Player", build="Debug"):
    if build not in ("Debug", "Release") or (build == "Release" and mode != "Player"):
        raise ValueError("Invalid PC build combination")
    replacements = {
        "config/name": '"Thru3D PCVR"',
        "run/main_scene": f'"res://{entry}"',
        # Godot cannot open a trailing slash as a cache or directory scan root.
        "config/custom_user_dir_name": '"user_data"' if mode == "Player" else f'"Godot/app_userdata/Thru3D-PCVR-{mode}/user_data"',
        "enabled": "PackedStringArray()",
        "renderer/rendering_method": f'"{renderer}"',
        "renderer/rendering_method.mobile": f'"{renderer}"',
        "openxr/extensions/hand_tracking": "false",
        "openxr/extensions/hand_interaction_profile": "false",
        "openxr/extensions/render_model": "false",
    }
    if mode == "Player":
        # Only the Windows spectator window. SteamVR chooses both eye sizes.
        # A full-size desktop blit costs time even while looking into the HMD.
        replacements.update({"window/size/viewport_width": "320", "window/size/viewport_height": "180"})
    lines, seen = [], set()
    for line in source.splitlines():
        key = line.partition("=")[0]
        if key.startswith("openxr/extensions/meta/") or key.endswith(".pico"):
            continue
        if key in replacements:
            if key in seen:
                raise ValueError("Ambiguous project setting: " + key)
            seen.add(key)
            line = key + "=" + replacements[key]
        if line.startswith("config/features=") and renderer == "mobile":
            line = line.replace("GL Compatibility", "Mobile")
        if key == "openxr/startup_alert":
            raise ValueError("Review existing OpenXR startup behavior")
        lines.append(line)
        if mode == "Player" and key == "config/custom_user_dir_name":
            lines.append('config/custom_user_dir_name.editor="Thru3D-PCVR-Editor"')
        if mode == "Player" and line == "[rendering]":
            lines.append("shader_compiler/shader_cache/enabled=true")
        # A modal before the main scene can wait forever without a headset.
        # Keep OpenXR enabled. The PC boot scene shows the failure and exits.
        if line == "openxr/enabled=true":
            lines.append("openxr/startup_alert=false")
    if seen != set(replacements) or lines.count("openxr/startup_alert=false") != 1:
        raise ValueError("Review changed Godot configuration")
    # Many sites answer on IPv4 and IPv6. The engine tries one address after the other and waits for
    # each this long: at its own 30 seconds a PC whose IPv6 leads nowhere never reaches the next one.
    if "[network]" in lines:
        raise ValueError("Review PC network limits")
    lines.extend(["", "[network]", "limits/tcp/connect_timeout_seconds=5"])
    if mode == "Player":
        if "[debug]" in lines:
            raise ValueError("Review PC logging overrides")
        lines.extend(["", "[debug]", "file_logging/enable_file_logging=true",
                      "file_logging/enable_file_logging.pc=true", "file_logging/max_log_files=3", 'file_logging/log_path="user://pcvr.log"'])
    return "\n".join(lines) + "\n"


def runtime(project, pcvr=False):
    record = ROOT / "third_party/desktop-video"
    base = safe(ROOT / "build/desktop-video/runtime-patched")
    if pcvr:
        from decoder import build_path
        work = build_path()
        if not work:
            raise ValueError("Run tools/pcvr/decoder.py first")
        base = safe(work / "build/desktop-video/runtime-patched")
    ready = json.loads((base / "prepared.json").read_text())
    inputs = json.loads((record / "manifest.json").read_text())
    if (ready["patch_sha256"] != file_hash(record / "native-fixes.patch")
            or ready["publisher_asset_sha256"] != inputs["asset_sha256"]
            or ready["source_commit"] != inputs["source_commit"]):
        raise ValueError("Run tools/Prepare-CinemaDesktopVideo.ps1 first")
    target = project / "pcvr/decoder"
    target.mkdir(parents=True, exist_ok=True)
    deps = {}
    hashes = {}
    if pcvr:
        import ffmpeg_runtime
        names = {item["name"] for item in inputs["files"]} - {"FFmpegPlayer.dll"}
        hashes = ffmpeg_runtime.install(target,names)
    for item in inputs["files"]:
        name = item["name"]
        if not re.fullmatch(r"[\w-]+\.dll", name):
            raise ValueError(name)
        out = target / name
        if name not in hashes:
            shutil.copyfile(safe(base / "win64" / name), out)
        expected = ready["dll_sha256"] if name == "FFmpegPlayer.dll" else hashes.get(name,item["sha256"])
        if file_hash(out) != expected:
            raise ValueError("Unexpected desktop dependency: " + name)
        hashes[name] = expected
        if name != "FFmpegPlayer.dll":
            deps["res://pcvr/decoder/" + name] = ""
    if pcvr:
        import stereo
        hashes[stereo.DLL] = stereo.install(target)
        deps["res://pcvr/decoder/" + stereo.DLL] = ""
    (target / "player.gdextension").write_text(
        '[configuration]\nentry_symbol = "ffmpeg_init"\ncompatibility_minimum = "4.1"\n\n'
        '[libraries]\nwindows.x86_64 = "res://pcvr/decoder/FFmpegPlayer.dll"\n\n'
        '[dependencies]\nwindows.x86_64 = ' + json.dumps(deps) + "\n", encoding="utf-8")
    return hashes


def destination(name, testing):
    if name == PROJECT + "data/release_notes.json":
        return None
    if name == PC + "release_notes.json":
        return "data/release_notes.json"
    if name.startswith(PROJECT):
        local = name[len(PROJECT):]
        if local.startswith(TARGETS) or local in (CONFIG, MAP, "icon.svg", "icon.svg.import"):
            return local
        if testing and local.startswith(("tests/", "media/")):
            return local
    if name.startswith(PC + "godot/"):
        return "pcvr/" + name[len(PC + "godot/"):]
    if testing and name.startswith(PC + "tests/"):
        return "pcvr_tests/" + name[len(PC + "tests/"):]
    if name == PC + "export/windows.cfg":
        return PRESETS
    return None


def materialize(project, files, revision):
    seen = set()
    shared = {}
    windows = {}
    transformed = []
    def write(name, payload):
        dest = files[name]
        if dest.casefold() in seen or ".." in Path(dest).parts:
            raise ValueError("Conflicting input: " + name)
        seen.add(dest.casefold())
        out = project / dest
        if out.suffix in (".gd", ".tscn", ".tres", ".godot", ".gdshader", ".gdshaderinc", ".cfg"):
            text = payload.decode("utf-8-sig")
            if name.startswith(PROJECT):
                check_reference(name, text)
                if dest == "shaders/video_rvm_pair.gdshader":
                    payload = video_pair_shader(text).encode("utf-8")
                elif dest == "shaders/video_chroma.gdshader":
                    payload = chroma_shader(text).encode("utf-8")
                elif dest == "shaders/web_browser_page.gdshader":
                    payload = web_page_shader(text).encode("utf-8")
                elif dest == "shaders/video_coordinates.gdshaderinc":
                    payload = coordinates_shader(text.replace("\r\n","\n")).encode("utf-8")
                if out.suffix == ".gd":
                    original = text.replace("\r\n","\n")
                    text = portable_script(dest, original)
                    if dest.startswith("scripts/"):
                        shared[dest] = digest(original.strip())
                        if text != original:
                            transformed.append(dest)
                    payload = text.encode("utf-8")
            # Tests write the pictures they open, and are never in a player. The shared scan leaves them out too.
            elif out.suffix == ".gd" and not dest.startswith("pcvr_tests/") and violations(name, text):
                raise ValueError("Unreviewed pixel transfer in " + name)
            elif out.suffix == ".gd" and dest.startswith("pcvr/"):
                windows[dest] = digest(text.replace("\r\n","\n").strip())
        out.parent.mkdir(parents=True, exist_ok=True)
        with out.open("xb") as handle:
            handle.write(payload)
    if revision:
        with tarfile.open(fileobj=io.BytesIO(git("archive", revision, "--", PROJECT, PC)), mode="r:") as archive:
            for item in archive:
                if item.isfile() and item.name in files:
                    write(item.name, archive.extractfile(item).read())
    else:
        for name in files:
            write(name, safe(ROOT / name).read_bytes())
    if len(seen) != len(files):
        raise ValueError("Incomplete PCVR project")
    copies = [name for name, fingerprint in windows.items() if fingerprint in shared.values()]
    if copies:
        raise ValueError("Use the original shared Godot script instead of vendoring it: " + repr(copies))
    print("PCVR shared Godot scripts", len(shared), "unchanged", len(shared)-len(transformed),
          "converted in staging", len(transformed), "Windows scripts", len(windows))
    return dict(shared_scripts=len(shared), unmodified=len(shared)-len(transformed),
                converted=sorted(transformed), windows_scripts=sorted(windows))


def cache_index(run):
    if not re.fullmatch(r"[a-zA-Z0-9_-]{1,32}", run):
        raise ValueError("Invalid cache id")
    base = safe(ROOT / "build/pcvr" / run)
    out = safe(ROOT / "build/output/pcvr" / run)
    build = json.loads(safe(out / "build.json").read_text(encoding="utf-8-sig"))
    imports = safe(base / "app/godot/.godot/imported")
    files = {p.name: file_hash(p) for p in imports.iterdir() if safe(p).is_file() and p.suffix in
             (".md5", ".ctex", ".scn", ".mesh", ".sample", ".oggvorbisstr", ".fontdata", ".mp3str")}
    with (out / "imports.json").open("x") as handle:
        json.dump(dict(input_hash=build["input_hash"], files=files), handle, sort_keys=True)


def check_import_inputs(prior, manifest, mode):
    old = prior["files"]
    for name in set(manifest) | set(old):
        if not name.endswith(".import"):
            continue
        asset = name[:-7]
        if (mode == "Test" and prior["mode"] == "Player" and name.startswith("media/")
                and name not in old and asset not in old and name in manifest and asset in manifest):
            # Only newly added test fixtures are absent from Player. Godot will
            # import them normally. Never reuse an asset with changed inputs.
            continue
        if old.get(name) != manifest.get(name) or old.get(asset) != manifest.get(asset):
            raise ValueError("Changed asset, request a cold import: " + name)


def reuse_imports(project, run, renderer, manifest, mode):
    """Only borrow regenerable texture/mesh imports. Never copy editor state or binaries."""
    if not re.fullmatch(r"[a-zA-Z0-9_-]{1,32}", run):
        raise ValueError("Invalid cache id")
    origin = safe(ROOT / "build/pcvr" / run)
    prior = json.loads(safe(origin / "inputs.json").read_text())
    build = json.loads(safe(ROOT / "build/output/pcvr" / run / "build.json").read_text(encoding="utf-8-sig"))
    if (prior["input_hash"] != build["input_hash"] or renderer != prior["renderer"]
            or build["engine"] != "4.7.2.stable.official.ed1daf0bf"):
        raise ValueError("Incompatible import cache")
    index = json.loads(safe(ROOT / "build/output/pcvr" / run / "imports.json").read_text())
    if index["input_hash"] != build["input_hash"]:
        raise ValueError("Mismatched import manifest")
    check_import_inputs(prior, manifest, mode)
    dest = project / ".godot/imported"
    dest.mkdir(parents=True, exist_ok=True)
    for name, sha in index["files"].items():
        if name != Path(name).name or ":" in name:
            raise ValueError("Invalid cached path")
        shutil.copy2(safe(origin / "app/godot/.godot/imported" / name), dest / name)
        if file_hash(dest / name) != sha:
            raise ValueError("Modified import: " + name)


def stage(run, mode, revision, renderer, imports=None, build="Debug"):
    if build == "Release" and (not revision or mode != "Player"):
        raise ValueError("Windows internal Release requires a pinned player revision")
    if not re.fullmatch(r"[a-zA-Z0-9_-]{1,32}", run):
        raise ValueError("Invalid run id")
    safe(ROOT / "build/output/pcvr" / run)
    base = safe(ROOT / "build/pcvr" / run)
    base.mkdir(parents=True, exist_ok=False)
    project = base / "app/godot"
    testing = mode != "Player"
    head = git("rev-parse", "HEAD").decode().strip()
    if revision:
        revision = git("rev-parse", "--verify", revision + "^{commit}").decode().strip()
        import parity
        import vault, services, airplay, remote, voices
        parity.verify_revision(revision, head)
        head = revision
        if git("status", "--porcelain", "--", rooms.SOURCE, "tools/pcvr", "tools/Build-PCVR.ps1", "third_party/desktop-video",
                                   "tools/Prepare-CinemaDesktopVideo.ps1", "tools/Build-CinemaDesktopVideo.ps1", "app/pcvr/native",
                                   "app/pcvr/vault", "app/pcvr/services", "app/pcvr/airplay", *airplay.INPUTS, "app/pcvr/remote", *remote.INPUTS, vault.APACHE, *vault.SHARED, *services.SHARED,
                                   "app/pcvr/portable", "app/pcvr/cloud", "app/pcvr/windows", "cloud/openlist", "third_party/fidelityfx-fsr", "third_party/unity-scene",
                                   "app/pcvr/inference", "third_party/moonshine", "native/unity-scene", "native/xr-layer/picture_glsl.h", "native/mpv/original_frame_core.h", "native/mpv/original_clip_core.h", "native/mpv/eye_cut.h", "native/mpv/pip_screenshot_core.h", "native/mpv/json_quote.h", "native/rvm/depth_stabilizer.cpp",
                                   "native/rvm/depth_stabilizer.h", "native/rvm/depth_growth.h", "native/mpv/include/mpv/quest_subtitle.h", "third_party/bluray/source-lock.json", "native/mpv/patches/libudfread-metadata-file-entry.patch", "native/mpv/insv", "native/mpv/pgs_bitmap.h", "native/mpv/pgs_tint.cpp", "native/render-bridge/render_bridge.cpp", "native/render-bridge/ease_fill_shaders.h", "native/rvm/near_edge_fade.h", "native/rvm/near_foreground.h", "native/rvm/photo_rotation.h", "native/rvm/photo_depth.h", "native/rvm/photo_depth.cpp",
              "native/narration/sense_voice.h", "native/narration/voice_vad.h", "native/narration/speech_segmenter.h",
              "native/narration/ort_environment.h", "native/narration/moss_runtime.h", "native/narration/narration_jni.cpp",
              "native/narration/pcg64.h", "third_party/narration", "models/narration/moss-nano-int8-kv-penalty-20261204", *voices.INPUTS,
              "third_party/player-licenses/rvm.txt",
              "third_party/player-licenses/sensevoice.txt", "app/godot/i18n/listening_packs.json",
                                   "third_party/openlist", "tools/environment", "tools/check_release_notes.py", "LICENSE"):
            raise ValueError("Use a clean matching checkout for revision builds")
    if mode == "Player" or revision:
        import parity
        parity.check(pinned=bool(revision))
    names = tree(revision or head, PROJECT, PC)
    dirty = []
    if not revision:
        extras = git("ls-files", "-z", "--cached", "--others", "--exclude-standard", "--", PC, PROJECT)
        current = set(extras.decode().strip("\0").split("\0"))
        dirty = sorted((current - names.keys()) | set(filter(None, git("diff", "--name-only", "-z", "HEAD", "--", PC, PROJECT).decode().split("\0"))))
        names = current
    files = {name: destination(name, testing) for name in names if destination(name, testing)}
    if mode == "Probe":
        files = {name: dest for name, dest in files.items()
                 if not dest.startswith("pcvr_tests/") or dest in ("pcvr_tests/xr_probe.gd", "pcvr_tests/xr_probe.tscn")}
    reuse = materialize(project, files, revision)
    from picture import shaders
    with (project / "pcvr/picture_glsl.gd").open("x",encoding="utf8") as generated:
        generated.write(shaders(revision))
    import licenses
    (project / "i18n/licenses.json").write_bytes(licenses.listing(licenses.reader(revision)))
    cfg = (project / CONFIG).read_text(encoding="utf-8-sig")
    if 'config/distribution_channel="standard"' not in cfg or 'config/name="Thru3D Media Player"' not in cfg:
        raise ValueError("Unexpected channel settings")
    entry = {"Probe": "pcvr_tests/xr_probe.tscn", "Preview": "scenes/main.tscn",
             "Player": "pcvr/main.tscn", "Test": "pcvr/main.tscn"}[mode]
    if not (project / entry).is_file():
        raise ValueError("Unavailable entry: " + entry)
    version = re.search(r'(?m)^config/version="([^"]+)"', cfg)[1]
    check_notes(project / "data/release_notes.json", version, debug=build == "Debug")
    (project / CONFIG).write_text(settings(cfg, entry, renderer, mode, build), encoding="utf-8")
    if mode == "Probe":
        preset = project / PRESETS
        preset.write_text(preset.read_text(encoding="utf-8").replace("pcvr_tests/*,", ""), encoding="utf-8")
    path = project / MAP
    path.write_text(actions(path.read_text(encoding="utf-8")), encoding="utf-8")
    dlls = runtime(project, mode in ("Test", "Player"))
    (project / ".godot").mkdir()
    rooms.stage(project, mode in ("Test","Player") and build=="Debug", dlls)
    if mode in ("Test", "Player"):
        import gaussian
        gaussian.stage(project, dlls, revision)
    manifest = {dest: file_hash(project / dest) for dest in files.values()}
    manifest["pcvr/picture_glsl.gd"] = file_hash(project / "pcvr/picture_glsl.gd")
    if imports:
        reuse_imports(project, imports, renderer, manifest, mode)
    key = digest([manifest, dlls])
    report = dict(mode=mode, build=build, renderer=renderer, head=head, revision=revision, input_hash=key,
                  files=manifest, libraries=dlls, dirty_paths=dirty, reuse=reuse)
    (base / "inputs.json").write_text(json.dumps(report, indent=2, sort_keys=True) + "\n")
    print(f"PCVR {mode} {len(files)} files  {key}  {project}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("run")
    parser.add_argument("mode", choices=["Preview", "Probe", "Test", "Player"])
    parser.add_argument("renderer", choices=["gl_compatibility", "mobile"])
    parser.add_argument("--revision")
    parser.add_argument("--imports")
    parser.add_argument("--build", choices=("Debug", "Release"), default="Debug")
    opts = parser.parse_args()
    stage(opts.run, opts.mode, opts.revision, opts.renderer, opts.imports, opts.build)
