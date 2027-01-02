"""Reproducible companion staging. Only the allowlisted binaries/notices go to the player."""
from pathlib import Path
import io
import os
import shutil
import subprocess
import sys
import uuid
import zipfile

import cloud
import comic
import inference
import licenses
import pdf
import photo_codec
import rooms
import dvd
import airplay
import remote
import stereo
import vault, services
import web_adapters
import web_video
from isolation import ROOT, safe, git

VERSION = "1.0.2903.40"
SDK = ROOT / f"tmp/pcvr-webview2-{VERSION}.nupkg"
SHA = "ef128016dd1e51c59178c827ed5b8aa3322c57afa8675d930f8109505542ad74"
SOURCES = ROOT / "app/pcvr/windows"
CSC = Path(os.environ.get("SystemRoot", r"C:\Windows")) / "Microsoft.NET/Framework64/v4.0.30319/csc.exe"
FILES = {"Microsoft.Web.WebView2.Core.dll": "lib/net462/Microsoft.Web.WebView2.Core.dll",
         "Microsoft.Web.WebView2.WinForms.dll": "lib/net462/Microsoft.Web.WebView2.WinForms.dll",
         "WebView2Loader.dll": "runtimes/win-x64/native/WebView2Loader.dll",
         "WebView2-LICENSE.txt": "LICENSE.txt", "WebView2-NOTICE.txt": "NOTICE.txt"}
NOTICES = {"FFmpeg-Runtime-NOTICE.txt": "tools/pcvr/FFmpeg-Runtime-NOTICE.txt",
           "OpenList-LICENSE.txt": "third_party/openlist/LICENSE",
           "FidelityFX-FSR-LICENSE.txt": "third_party/fidelityfx-fsr/LICENSE.txt",
           "FidelityFX-FSR-NOTICE.md": "third_party/fidelityfx-fsr/NOTICE.md",
           "Unity-Scene-NOTICE.txt": "third_party/unity-scene/NOTICE.txt",
           "AssetStudio-LICENSE.txt": "third_party/unity-scene/AssetStudio-LICENSE.txt",
           "OpenList-NOTICE.md": "third_party/openlist/NOTICE.md",
           "OpenList-GO-LICENSE.txt": "third_party/openlist/GO_LICENSE"}
PROGRAMS = {stereo.NOTICE, remote.DLL, remote.NOTICE, airplay.DLL, airplay.NOTICE, dvd.PROGRAM, dvd.NOTICE, "Thru3D-PCVR.exe", "Thru3D-Login.exe", "Thru3D-Cloud.exe", services.PROGRAM, vault.PROGRAM, vault.NOTICE, pdf.PROGRAM}
EXPECTED = set(FILES) | set(NOTICES) | PROGRAMS | {"OpenList-Dependencies.zip"} | inference.EXPECTED | comic.EXPECTED
EXPECTED |= photo_codec.EXPECTED | {licenses.NOTICE}


LAUNCHER = "Thru3D-PCVR.exe"
EXTENSION_SCRIPTS = ("extension-page.js", "extension-store.js")


def host(dest):
    if not SDK.is_file() or cloud.digest(SDK) != SHA:
        raise ValueError(f"Place verified Microsoft.Web.WebView2 {VERSION} NuGet package in {SDK}")
    with zipfile.ZipFile(SDK) as archive:
        for name, src in FILES.items():
            (dest / name).write_bytes(archive.read(src))
    adapters = web_adapters.write(dest)
    for source, name in [("Login.cs", "Thru3D-Login.exe"), ("Launcher.cs", LAUNCHER)]:
        extra = ["/reference:" + str(dest / lib) for lib in FILES if lib.startswith("Microsoft.")] if source == "Login.cs" else []
        extra += ["/resource:%s,%s" % (path, path.name) for path in (*adapters, *(SOURCES / name for name in EXTENSION_SCRIPTS))] if source == "Login.cs" else []
        extra += ["/reference:System.IO.Compression.dll"] if source == "Login.cs" else []
        parts = ("Browser.cs", "Sites.cs", "SiteData.cs", "Extensions.cs", "Crx.cs") if source == "Login.cs" else ("PlayerJob.cs", "XrRuntime.cs")
        subprocess.run([str(CSC), "/nologo", "/optimize+", "/target:winexe", "/platform:x64", "/codepage:65001",
                        "/reference:System.Web.Extensions.dll", *extra, "/out:" + str(dest / name),
                        str(SOURCES / source), *(str(SOURCES / part) for part in parts)], cwd=dest, check=True)


def build(package, head, mode):
    if mode not in ("Workspace","Revision"):
        raise ValueError("Unknown build source")
    # A concurrent commit to an unrelated project must not invalidate the sealed
    # stage. Compare the actual build inputs against the selected revision.
    inputs = (*stereo.INPUTS, *remote.INPUTS, *comic.INPUTS, *airplay.INPUTS, dvd.LOCK, dvd.CORE, dvd.bluray.LOCK, dvd.bluray.PATCH, rooms.SOURCE, "tools/pcvr", "tools/Build-PCVR.ps1", "tools/environment", "cloud/openlist",
              "app/pcvr", "third_party/openlist", "third_party/desktop-video", "third_party/fidelityfx-fsr", "third_party/unity-scene", "LICENSE",
              "third_party/tinyasr", "third_party/speech-features", "native/unity-scene", "native/xr-layer/picture_glsl.h", "native/mpv/original_frame_core.h", "native/mpv/original_clip_core.h", "native/mpv/eye_cut.h", "native/mpv/pip_screenshot_core.h", "native/mpv/json_quote.h", "native/rvm/picture_bars.h", "native/rvm/depth_stabilizer.cpp", "native/rvm/depth_stabilizer.h", "native/rvm/depth_growth.h", "native/mpv/include/mpv/quest_subtitle.h", "native/mpv/insv", "native/mpv/pgs_bitmap.h", "native/mpv/pgs_tint.cpp", "native/render-bridge/render_bridge.cpp", "native/render-bridge/ease_fill_shaders.h", "native/rvm/near_edge_fade.h", "native/rvm/near_foreground.h", "native/rvm/photo_rotation.h", "native/rvm/photo_depth.h", "native/rvm/photo_depth.cpp",
              "native/narration/sense_voice.h", "native/narration/voice_vad.h", "native/narration/speech_segmenter.h",
              "native/narration/ort_environment.h", "native/narration/moss_runtime.h", "native/narration/narration_jni.cpp",
              "native/narration/pcg64.h", "third_party/narration", "models/narration/moss-nano-int8-kv-penalty-20261204", *inference.voices.INPUTS,
              "third_party/player-licenses/rvm.txt", "third_party/player-licenses/depth.txt", "third_party/player-licenses/zipdepth.txt", "third_party/player-licenses/thru3d-depth.txt",
              "third_party/player-licenses/sensevoice.txt", "third_party/player-licenses/da360.txt", "app/godot/i18n/listening_packs.json", vault.APACHE, *vault.SHARED, *services.SHARED, *web_video.INPUTS, *photo_codec.INPUTS,
              *("android/web-browser/src/main/assets/web-browser/"+p.name for p in web_adapters.inputs() if p.parent==web_adapters.SHARED))
    if mode == "Revision" and (git("diff","--name-only",head,"--",*inputs) or
                               git("ls-files","--others","--exclude-standard","--",*inputs)):
        raise ValueError("Unpinned PC cloud dependencies")
    package = safe(package)
    runtime = safe(package / "runtime")
    if not runtime.is_dir():
        raise ValueError("Missing dedicated Windows runtime")
    web_video.prepare() # a missing download should not surface after the long builds
    rooms.notices(runtime)
    if (package / LAUNCHER).exists() or any((runtime / name).exists() for name in EXPECTED):
        raise ValueError("Companion destination must be new")
    scratch = safe(cloud.OUT / ("bundle-" + uuid.uuid4().hex[:10]))
    scratch.mkdir(parents=True)
    host(scratch)
    dvd.build(scratch)
    airplay.build(scratch)
    remote.build(scratch)
    vault.build(scratch)
    pdf.build(scratch)
    stereo.install(scratch, stereo.NOTICE)
    comic.build(scratch)
    services.build(scratch)
    inference.build(scratch)
    photo_codec.build(scratch)
    tree = cloud.prepare()
    cloud.build(tree)
    shutil.copyfile(tree.parent / "Thru3D-Cloud.exe", scratch / "Thru3D-Cloud.exe")
    for name, src in NOTICES.items():
        shutil.copyfile(safe(ROOT / src), scratch / name)
    licenses.build(scratch, licenses.reader(head))
    base = "third_party/openlist/dependencies"
    archive = git("archive", "--format=zip", head, "--", base)
    with zipfile.ZipFile(io.BytesIO(archive)) as pinned, zipfile.ZipFile(
            scratch / "OpenList-Dependencies.zip", "x", zipfile.ZIP_DEFLATED) as z:
        for item in pinned.infolist():
            if not item.is_dir():
                if not item.filename.startswith(base + "/") or not item.filename.endswith(".txt"):
                    raise ValueError("Review dependency notice")
                z.writestr(item.filename[len(base)+1:], pinned.read(item))
    for name in EXPECTED:
        target = package if name == LAUNCHER else runtime
        shutil.copyfile(safe(scratch / name), safe(target / name))
    web_video.install(runtime)


if __name__ == "__main__":
    if len(sys.argv)==3 and sys.argv[1]=="--test-host":
        dest = safe(Path(sys.argv[2])/"inference")
        if ROOT/"build/pcvr" not in dest.parents or not dest.is_dir() or any((dest/name).exists() for name in (*FILES,"Thru3D-Login.exe","Thru3D-PCVR.exe")):
            raise ValueError("Expected a fresh test stage")
        host(dest)
        dvd.build(dest)
        airplay.build(dest, local=True)
        remote.build(dest)
        pdf.build(dest)
        comic.build(dest)
        web_video.install(dest)
        photo_codec.build(dest)
        licenses.build(dest, licenses.reader())
    else:
        build(Path(sys.argv[1]), sys.argv[2],sys.argv[3])
