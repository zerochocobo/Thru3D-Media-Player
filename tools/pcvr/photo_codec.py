"""Build Thru3D-Photo.exe: moving pictures, camera RAW and very large stills for the Windows player.

The decoders are the headset's own (native/image, third_party/image). This step only adapts a private copy
to read the picture from memory, and links the FFmpeg DLLs the player already ships for GIF and APNG.
"""
import argparse
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import uuid
import zipfile

from isolation import ROOT, safe

PROGRAM = "Thru3D-Photo.exe"
NOTICE = "Photo-Codec-Licenses.zip"
EXPECTED = {PROGRAM, NOTICE}
OUT = ROOT / "build/pcvr/photo"
SOURCE = ROOT / "app/pcvr/photo"
CORE = ROOT / "native/image"
IMAGE = ROOT / "third_party/image"
JPEG = ROOT / "third_party/tiff/libjpeg-turbo-3.1.2.tar.gz"
JPEG_SHA = "560f6338b547544c4f9721b18d8b87685d433ec78b3c644c70d77adad22c55e6"
INSV = ROOT / "native/mpv/insv"
INPUTS = ("native/image/CMakeLists.txt", "native/image/image_core.cpp", "native/image/image_core.h", "native/image/insv_jpeg.h", "native/mpv/insv",
          "third_party/image", JPEG.relative_to(ROOT).as_posix(), "third_party/tiff/LIBJPEG-TURBO-LICENSE.md")


def swap(text, before, after, count=1):
    if text.count(before) != count:
        raise ValueError("Review the shared picture decoder: " + before[:80])
    return text.replace(before, after)


def core_text():
    text = (CORE / "image_core.cpp").read_text(encoding="utf-8")
    # After the FFmpeg headers, which it needs.
    text = swap(text, "namespace thru::image {\nnamespace {", '#include "memory_input.h"\nnamespace thru::image {\nnamespace {')
    text = swap(text, "std::ifstream input(", "thru::pc::Input input(", 2)
    text = swap(text, "avifDecoderSetIOFile(decoder,path.c_str())", "avifDecoderSetIOMemory(decoder,thru::pc::picture,thru::pc::picture_size)")
    text = swap(text, "raw.open_file(path.c_str())", "raw.open_buffer(const_cast<uint8_t*>(thru::pc::picture),thru::pc::picture_size)")
    text = swap(text, "avformat_open_input(&format,path.c_str(),nullptr,&options)", 'thru::pc::open_media(&format,&options,info.kind==Kind::Gif?"gif":"apng")')
    text = swap(text, "avformat_close_input(&format)", "thru::pc::close_media(&format)")
    return text + """
namespace thru::pc { void use(const uint8_t* data,size_t size) {picture=data;picture_size=size;} }
namespace thru::image { void orient_frame(Frame& frame,int orientation) {orient(frame,orientation);} }
"""


def cmake_text():
    text = (CORE / "CMakeLists.txt").read_text(encoding="utf-8")
    text = swap(text, "${CMAKE_CURRENT_LIST_DIR}/../../third_party/image", IMAGE.as_posix())
    text = swap(text, "list(APPEND IMAGE_DAV1D_OPTIONS -Denable_asm=false)", "list(APPEND IMAGE_DAV1D_OPTIONS -Denable_asm=false -Db_vscrt=mt)")
    text = swap(text, "    find_package(JPEG REQUIRED)\n    find_package(ZLIB REQUIRED)\n", "")
    # Rows of a large PNG are the headset's way to its own layers. Windows decodes the whole picture.
    text = swap(text, "STATIC image_core.cpp photo_rows.cpp)", "STATIC image_core.cpp)")
    at = text.index("    add_executable(image_probe ")
    if text[at:].count("endif()") != 1:
        raise ValueError("Review the shared picture decoder targets")
    return text[:at] + "endif()\n"


def fingerprint():
    sha = hashlib.sha256()
    for path in [Path(__file__), *sorted(p for p in SOURCE.iterdir() if p.is_file()), ROOT / "app/pcvr/inference/pipe.h",
                 CORE / "CMakeLists.txt", CORE / "image_core.cpp", CORE / "image_core.h", CORE / "insv_jpeg.h", IMAGE / "sources.json",
                 *sorted(INSV.glob("*.h"))]:
        sha.update(path.name.encode() + b"\0" + hashlib.sha256(safe(path).read_bytes().replace(b"\r\n", b"\n")).digest())
    return sha.hexdigest()[:16]


def archives():
    pins = {IMAGE / item["archive"]: item["sha256"] for item in json.loads((IMAGE / "sources.json").read_text(encoding="utf-8"))}
    for path, sha in (pins | {JPEG: JPEG_SHA}).items():
        if hashlib.sha256(safe(path).read_bytes()).hexdigest() != sha:
            raise ValueError("Unexpected picture decoder source: " + path.name)


def notices(path):
    with zipfile.ZipFile(path, "w", zipfile.ZIP_DEFLATED) as z:
        for file in sorted(IMAGE.glob("*.txt")):
            if not file.name.startswith("meson"):
                z.write(safe(file), file.name)
        z.write(ROOT / "third_party/tiff/LIBJPEG-TURBO-LICENSE.md", "libjpeg-turbo-LICENSE.md")
        z.write(IMAGE / "sources.json", "sources.json")
        z.writestr("NOTICE.txt", "Thru3D-Photo.exe contains libavif, dav1d, libwebp, LibRaw (used under CDDL 1.0), Little CMS,\n"
                   "libjpeg-turbo 3.1.2 and zlib. Versions, addresses and digests are in sources.json.\n"
                   "This software is based in part on the work of the Independent JPEG Group.\n"
                   "GIF, animated PNG and HEIC are read by the FFmpeg libraries beside the player; see FFmpeg-Runtime-NOTICE.txt.\n")


def compile(media):
    archives()
    media = safe(media)
    ffmpeg = safe(media / "tmp/desktop-video/native-sources/FFmpeg-b1a4534186ca51b0457579fc05a5739eb2cc45cd")
    libs = safe(media / "build/desktop-video/native-patch/import-libs")
    work = safe(OUT / fingerprint() / ("try-" + uuid.uuid4().hex[:8]))
    image = work / "image"
    image.mkdir(parents=True)
    (image / "image_core.cpp").write_text(core_text(), encoding="utf-8", newline="\n")
    (image / "CMakeLists.txt").write_text(cmake_text(), encoding="utf-8", newline="\n")
    shutil.copyfile(CORE / "image_core.h", image / "image_core.h")
    compiler, cmake, ninja = (shutil.which(name) for name in ("cl.exe", "cmake", "ninja"))
    if not compiler or not cmake or not ninja:
        raise ValueError("cl.exe, cmake and ninja are needed on PATH")
    vc = Path(compiler).parents[3]
    sdk = Path(os.environ["ProgramFiles(x86)"]) / "Windows Kits/10"
    ver = max((p.name for p in (sdk / "Include").glob("10.*")), key=lambda v: tuple(map(int, v.split("."))))
    env = dict(os.environ, INCLUDE=";".join([str(vc / "include")] + [str(sdk / "Include" / ver / k) for k in ("ucrt", "shared", "um", "winrt")]),
               LIB=";".join([str(vc / "lib/x64")] + [str(sdk / "Lib" / ver / k / "x64") for k in ("um", "ucrt")]),
               PATH=os.pathsep.join([str(Path(compiler).parent), str(sdk / "bin" / ver / "x64"), str(Path(cmake).parent), os.environ["PATH"]]),
               CC="cl", CXX="cl")
    low = subprocess.BELOW_NORMAL_PRIORITY_CLASS if os.name == "nt" else 0
    build = work / "o"
    subprocess.run([cmake, "-G", "Ninja", "-S", SOURCE.as_posix(), "-B", build.as_posix(), "-DCMAKE_BUILD_TYPE=Release",
                    "-DCMAKE_MAKE_PROGRAM=" + Path(ninja).as_posix(), "-DPython3_EXECUTABLE=" + Path(sys.executable).as_posix(),
                    "-DTHIRD_PARTY=" + (ROOT / "third_party").as_posix(), "-DIMAGE=" + image.as_posix(),
                    "-DFFMPEG=" + ffmpeg.as_posix(), "-DFFMPEG_LIBS=" + libs.as_posix()], env=env, check=True, creationflags=low)
    subprocess.run([cmake, "--build", build.as_posix(), "--target", "Thru3D-Photo", "--parallel", "4"], env=env, check=True, creationflags=low)
    shutil.copyfile(build / PROGRAM, work / PROGRAM)
    notices(work / NOTICE)
    (work / "complete").touch(exist_ok=False)
    return work


def ready():
    return next((safe(p.parent) for p in sorted((OUT / fingerprint()).glob("try-*/complete"))
                 if all((p.parent / name).is_file() for name in EXPECTED)), None)


def build(dest, media=None):
    work = ready()
    if not work:
        if media is None:
            from decoder import build_path
            media = build_path()
        if media is None:
            raise ValueError("First run python -B tools/pcvr/decoder.py to prepare the pinned PC media runtime")
        work = compile(media)
    for name in EXPECTED:
        with (work / name).open("rb") as src, safe(Path(dest) / name).open("xb") as out:
            shutil.copyfileobj(src, out)
    print("PCVR photo decoder", work.parent.name)


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("stage", type=Path)
    parser.add_argument("--media", type=Path, help="A completed tools/pcvr/decoder.py work folder")
    args = parser.parse_args()
    folder = safe(args.stage.resolve() / "inference")
    if folder.parent.parent != ROOT / "build/pcvr":
        parser.error("Expected a PCVR test stage")
    for name in EXPECTED:
        (folder / name).unlink(missing_ok=True)
    build(folder, args.media and args.media.resolve())
