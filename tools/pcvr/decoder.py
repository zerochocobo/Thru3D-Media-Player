"""Build PCVR's FFmpeg extension with the existing verified tools in a private scratch tree."""
from pathlib import Path
import hashlib
import json
import shutil
import subprocess
import uuid

from isolation import ROOT, safe

RECORD = ROOT / "third_party/desktop-video"
OVERLAY = ROOT / "app/pcvr/native/overlay.py"
STEPS = ("Build-CinemaDesktopVideo.ps1", "Prepare-CinemaDesktopVideo.ps1")
EXTENSIONS = [OVERLAY.with_name(name) for name in (
    "pcvr_fill.h", "pcvr_share.h", "pcvr_speakers.h", "pcvr_reverse.h", "pcvr_reverse_picture.h", "pcvr_reverse.cpp", "pcvr_backwards.inc", "reverse_hook.py", "layered.py", "tracks.py", "gpu.py", "pcvr_gpu.h", "pcvr_gpu.cpp", "pcvr_dolby.h", "network.py", "demux.py", "pcvr_demux.inc", "stereo_hook.py", "stereo_api.h", "pcvr_stereo.h", "pcvr_stereo.cpp", "pcvr_stereo.inc", "opening.py", "fel_hook.py", "pcvr_fel.h", "pcvr_fel.cpp", "insv_hook.py", "pcvr_insv.h", "pcvr_insv.cpp", "pcvr_insv.inc", "picture_gl.py", "pcvr_gles.h", "pcvr_picture.h", "pcvr_picture.cpp", "pcvr_key.inc", "pcvr_io.h", "pcvr_io.cpp", "pcvr_browser.cpp", "pcvr_bitmap.cpp", "pcvr_voice.h", "pcvr_page.h", "pcvr_focus.h", "pcvr_identity.h", "pcvr_recycle.h", "pcvr_tree.h", "pcvr_live.h", "pcvr_music.h", "pcvr_ears.h", "pcvr_surround.h", "pcvr_room.h", "pcvr_sound.inc", "surround_hook.py", "pcvr_feed.h", "pcvr_web.inc",
)] + [ROOT / "native" / part for part in (
    "mpv/dovi/fel_packet.h", "mpv/insv/insv_format.h", "mpv/insv/insv_lens.h", "mpv/insv/insv_motion.h", "mpv/insv/insv_seam.h", "mpv/insv/osv_format.h", "mpv/reverse/reverse_plan.h",
    "mpv/headphone_surround.h", "mpv/room_stage.h", "mpv/room_sound.h", "mpv/scene_sound.h", "mpv/surround_ears.h", "mpv/surround_ears_people.h",
    "mpv/include/mpv/quest_subtitle.h", "mpv/pgs_bitmap.h", "mpv/embedded_cover_core.h", "mpv/pgs_tint.cpp",
    "render-bridge/render_bridge.cpp", "render-bridge/ease_fill_shaders.h",
    "xr-layer/frame_interp.cpp", "xr-layer/draw_strips.h", "xr-layer/interp_glsl.h", "xr-layer/layer_copy.h",
    "xr-layer/anime4k.cpp", "xr-layer/anime4k.h", "xr-layer/anime4k_glsl.h",
    "rvm/photo_rotation.h", "rvm/near_edge_fade.h", "rvm/near_foreground.h", "rvm/photo_depth.h",
)]


def fingerprint():
    sha = hashlib.sha256()
    for f in [OVERLAY, *EXTENSIONS, Path(__file__), *(ROOT / "tools" / n for n in STEPS),
              *sorted(p for p in RECORD.iterdir() if p.suffix in (".patch", ".py", ".json", ".txt"))]:
        sha.update(f.name.encode() + b"\0" + hashlib.sha256(f.read_bytes()).digest())
    return sha.hexdigest()[:16]


def attempts():
    return safe(ROOT / "build/pcvr/native" / fingerprint())


def film_inputs(work):
    source = safe(work / "tmp/desktop-video/native-sources/FFmpeg-b1a4534186ca51b0457579fc05a5739eb2cc45cd")
    libs = safe(work / "build/desktop-video/native-patch/import-libs")
    digest = hashlib.sha256()
    for folder in ("libavformat", "libavutil", "libavcodec", "libswresample", "libswscale"):
        if not safe(source / folder / (folder[3:] + ".h")).is_file():
            raise ValueError("Missing FFmpeg headers")
        for header in sorted((source / folder).glob("*.h")):
            digest.update(header.name.encode() + hashlib.sha256(safe(header).read_bytes()).digest())
    for name in ("avformat-60", "avcodec-60", "avutil-58", "swresample-4", "swscale-7"):
        digest.update(hashlib.sha256(safe(libs / (name + ".lib")).read_bytes()).digest())
    return digest.hexdigest()


def complete(work):
    base = safe(work / "build/desktop-video/runtime-patched")
    try:
        if safe(work / "film-inputs.sha256").read_text() != film_inputs(work):
            return False
        ready = json.loads(safe(base / "prepared.json").read_text())
        manifest = json.loads((RECORD / "manifest.json").read_text())
        for item in manifest["files"]:
            name = item["name"]
            sha = ready["dll_sha256"] if name == "FFmpegPlayer.dll" else item["sha256"]
            if hashlib.sha256(safe(base / "win64" / name).read_bytes()).hexdigest() != sha:
                return False
        return ready["publisher_asset_sha256"] == manifest["asset_sha256"]
    except (OSError, ValueError, KeyError, TypeError):
        return False


def build_path():
    return next((safe(p) for p in sorted(attempts().glob("try-*")) if safe(p / "complete").is_file() and complete(p)), None)


def build():
    work = build_path()
    if work:
        print("PCVR decoder already prepared", work)
        return
    work = safe(attempts() / ("try-" + uuid.uuid4().hex[:8]))
    work.mkdir(parents=True)
    (work / "tools").mkdir()
    for name in STEPS:
        shutil.copyfile(ROOT / "tools" / name, work / "tools" / name)
    rec = work / "third_party/desktop-video"
    rec.mkdir(parents=True)
    for f in RECORD.iterdir():
        if f.suffix in (".patch", ".py", ".json", ".txt"):
            shutil.copyfile(f, rec / f.name)
    # Apply Windows-only extensions AFTER the original pinned source hashes and fixes were verified.
    generator = rec / "build_native_patch.py"
    marker = "libs = BUILD / 'import-libs'"
    text = generator.read_text(encoding="utf-8")
    classes = "classes = lock['binding_classes']"
    if text.count(classes)!=1:
        raise ValueError("Review audio playback bindings")
    text = text.replace(classes, classes+" + ['audio_stream','audio_stream_playback','audio_stream_playback_resampled','audio_effect','audio_effect_instance','audio_server']")
    # Only the private PC build needs the SDK's C++/WinRT projection.
    sdk = "sdk_tools = pathlib.Path(os.environ['CINEMA_NATIVE_SDK_TOOLS'])"
    if text.count(sdk) != 1:
        raise ValueError("Review Windows SDK include setup")
    text = text.replace(sdk, sdk + "\nos.environ['INCLUDE'] += os.pathsep + str(sdk_tools.parents[2] / 'Include' / sdk_tools.parent.name / 'cppwinrt')")
    for exe in ("rc.exe", "mt.exe"):
        text = text.replace(f"str(sdk_tools / '{exe}')", f"(sdk_tools / '{exe}').as_posix()")
    if text.count(marker) != 1:
        raise ValueError("Review desktop decoder generation order")
    shutil.copyfile(OVERLAY, rec / OVERLAY.name)
    for extension in EXTENSIONS:
        shutil.copyfile(extension, rec / extension.name)
    hook = "subprocess.run([sys.executable, '-B', str(RECORD / 'overlay.py'), str(SOURCE / 'src')], check=True)\n"
    generator.write_text(text.replace(marker, hook + marker), encoding="utf-8", newline="\n")
    cache = work / "tmp/desktop-video"
    cache.mkdir(parents=True)
    names = [json.loads((rec / "manifest.json").read_text())["asset_name"]]
    names += [a["name"] for a in json.loads((rec / "native-build-inputs.json").read_text())["archives"]]
    for name in names:
        if Path(name).name != name:
            raise ValueError("Unexpected archive path")
        shutil.copyfile(safe(ROOT / "tmp/desktop-video" / name), cache / name)
    subprocess.run(["pwsh", "-NoProfile", "-File", str(work / "tools" / STEPS[0]), "-Offline"], cwd=work, check=True)
    (work / "film-inputs.sha256").write_text(film_inputs(work))
    if not complete(work):
        raise ValueError("Incomplete PCVR build")
    (work / "complete").touch(exist_ok=False)
    print("Built isolated PCVR decoder", work)


if __name__ == "__main__":
    build()
