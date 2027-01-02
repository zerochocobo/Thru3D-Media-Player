"""Build only the Windows inference companion, with pinned, flat, offline assets."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import urllib.request
import zipfile
import uuid

from isolation import ROOT, safe
sys.path.insert(1, str(ROOT / "tools/environment"))
import narration
import portrait
import prepare_speech_features as speech_features
import voices

CACHE = ROOT / "tmp/pcvr-ai"
BASE = ROOT / "build/pcvr/inference"
ORT = "microsoft.ml.onnxruntime.directml.1.24.4.nupkg"
DML = "microsoft.ai.directml.1.15.4.nupkg"
NU = "https://api.nuget.org/v3-flatcontainer/"
ARCHIVES = {
    ORT: ("57e9f11b73437bef7a309496135d4c1f96b1a8e9ddba60013fa27bfc1d788681",
          NU + "microsoft.ml.onnxruntime.directml/1.24.4/" + ORT),
    DML: ("4e7cb7ddce8cf837a7a75dc029209b520ca0101470fcdf275c1f49736a3615b9",
          NU + "microsoft.ai.directml/1.15.4/" + DML),
}
MEMBERS = {
    ORT: {"pcvr-ort.dll": "runtimes/win-x64/native/onnxruntime.dll",
          "onnxruntime_providers_shared.dll": "runtimes/win-x64/native/onnxruntime_providers_shared.dll",
          "ORT-LICENSE.txt": "LICENSE", "ORT-NOTICE.txt": "ThirdPartyNotices.txt"},
    DML: {"DirectML.dll": "bin/x64-win/DirectML.dll", "DirectML-LICENSE.txt": "LICENSE.txt",
          "DirectML-NOTICE.txt": "ThirdPartyNotices.txt"}
}
TINY = ROOT / "third_party/tinyasr"
FEATURES = ROOT / "third_party/speech-features"
# English, Russian and Ukrainian share a model. The other languages are downloads.
BUNDLED = ("en-ru-uk", "ja", "zh")
SOURCE = ROOT / "app/pcvr/inference"
ZIP = "models/source/depth/nightfall-edgepad-20261008/"
MODELS = {
    "pcvr-vad.onnx": ("models/narration/silero-vad-be95df9152c0/silero_vad.onnx",
                      "1a153a22f4509e292a94e67d6f9b85e8deb25b4988682b7e174c65279d8788e3"),
    "pcvr-rvm.onnx": ("models/source/rvm_mobilenetv3_fp32.onnx",
                      "88d4531297118f595bf2fd60f6f566aec2e559393802d1f436c380f0cbbd2828"),
    "pcvr-p512.onnx": ("models/source/matte_k512.onnx", "a046d3c99ec33c4af152c61f4a3964e9d95894319493a01f924b26cf253c1a0a"),
    "pcvr-p640.onnx": ("models/source/matte_k640.onnx", "12432cd834179878ad41d92747230842d8df4c6a347d9577c6543653d07db68d"),
    "pcvr-p768.onnx": ("models/source/matte_k768.onnx", "e3890f1766c1b67b2efdbc385ee030313a32e04138c0ca8422bd4970a64ef528"),
    "pcvr-p320.onnx": ("models/source/matte_f320.onnx", "6066e9d9ea8fd79dcc52e6bbe589d9ba092a96ffabd915f725cfa0a13369ad25"),
    "pcvr-a256.onnx": ("models/source/matte_c256.onnx", "7db77371ba623fbadd5e57ba10f0031ee885c189dadca7ffcefb9be38aa367ed"),
    # Same frozen exports used by prepare_zipdepth_mnn --photo and prepare_depth_mnn.
    "pcvr-photo-fast.onnx": ("build/models/zipdepth-photo-512/zipdepth.onnx", "577d9609b68576fff8d5cc39a1921b1afeb2b9de358faff48fb4c53264df28a4"),
    "pcvr-photo-quality.onnx": ("build/depth/depth_518x518.onnx", "a422549b57675e0b5f433c7210d6548fd2117e090f5180eda6d27a3a9fd4b6c7"),
    # The frozen export pano_depth.mnn is made from (models/manifest/da360_panorama.json).
    "pcvr-panorama.onnx": ("build/depth/pano_depth_frozen.onnx", "f425059bd218ac7ca815a42a5c4b2167d15411583671d2d0b000f7881f19bec6"),
    "pcvr-depth.onnx": (ZIP + "zipdepth_wide_512x288.onnx", "197d598f50ee3270b12831096dbab260c6bd5979bab13b87f01a28fad0268274"),
    # The project's own video depth model, the default, with a memory of the frames before; ZipDepth above is the other choice (depth_model.gd).
    "pcvr-depth-thru3d.onnx": ("models/source/depth/thru3d/thru3d_memory_512x288.onnx", "36b3427c0c23b8c60a0526957ba3aee8b95c05e76d474a9c9b41560105964897"),
    "ZipDepth-LICENSE.txt": (ZIP + "LICENSE.txt", "1d4389fc42eef7a0c0feec87235720c7e1c0a9efc70f68ccdcB2715d451c37c3".lower())
}
for model in BUNDLED:
    for name, info in json.loads((TINY / "model.json").read_text(encoding="utf-8"))["models"][model]["files"].items():
        if Path(name).name != name:
            raise ValueError("Unexpected model file")
        MODELS[f"asr-{model}-{name}"] = (f"models/live-captions/{model}/{name}", info["sha256"])
EXPECTED = narration.EXPECTED | voices.EXPECTED | portrait.EXPECTED | set(MODELS) | {"Thru3D-Inference.exe", "Thru3D-Film.exe", "Thru3D-Scene.exe", "Inference-Notices.zip"} | set().union(*MEMBERS.values())


def verified(path, expected):
    with safe(path).open("rb") as stream:
        if hashlib.file_digest(stream, "sha256").hexdigest() != expected:
            raise ValueError("PCVR inference hash differs: " + str(path))
    return path


def feature_deps(download=False):
    """The pinned kaldi-native-fbank and kissfft sources: an isolated PC cache, or the headset build's copy, which is only read."""
    pins = json.loads((FEATURES / "source.json").read_text(encoding="utf-8"))["files"]
    own = safe(CACHE / "speech-features")
    for folder in (own, safe(ROOT / "tmp/speech-features")):
        if all(speech_features.matches(folder / name, sha) for name, sha in pins.items()):
            return folder
    if not download:
        raise ValueError("First run python -B tools/pcvr/inference.py --download to prepare the speech feature sources")
    speech_features.prepare(own)
    return own


def prepare(download=False):
    safe(CACHE).mkdir(parents=True, exist_ok=True)
    for name, (sha, url) in (ARCHIVES | narration.DEPS).items():
        dest = safe(CACHE / name)
        if name in narration.DEPS and not dest.exists():
            shared = safe(ROOT / "tmp/narration-deps" / name)
            if shared.is_file():
                shutil.copyfile(verified(shared, sha), dest)
        if download and not dest.exists():
            temp = safe(CACHE / (name + "." + uuid.uuid4().hex + ".partial"))
            with urllib.request.urlopen(url, timeout=240) as response, temp.open("xb") as f:
                shutil.copyfileobj(response, f)
            verified(temp, sha).rename(dest)
        verified(dest, sha)
    feature_deps(download)
    for source, sha in MODELS.values():
        verified(ROOT / source, sha)


def speech_sources(work):
    # Generate only MSVC path type adaptations in the private object directory.
    # No writes to the Android build inputs or shared sources.
    deps = feature_deps()
    files = [deps / name for name in json.loads((FEATURES / "source.json").read_text(encoding="utf-8"))["files"]]
    for name in ("sense_voice.h", "speech_segmenter.h", "voice_vad.h", "ort_environment.h"):
        header = (ROOT / "native/narration" / name).read_text(encoding="utf-8")
        header = header.replace("const char* path", "const wchar_t* path")
        header = header.replace("const std::string& model,const std::string& tokenFile",
                                "const std::filesystem::path& model,const std::filesystem::path& tokenFile")
        (work / name).write_text(header, encoding="utf-8")
    # The three bundled models lie flat beside the program, so a folder is whatever comes before the file's name.
    header = (ROOT / "native/narration/transducer.h").read_text(encoding="utf-8")
    for before, after in (("load(const std::string& path,", "load(const std::filesystem::path& path,"),
                          ("Transducer(const std::string& folder,", "Transducer(const std::filesystem::path& folder,"),
                          ('folder+"/encoder.onnx"', 'folder.wstring()+L"encoder.onnx"'),
                          ('folder+"/decoder.onnx"', 'folder.wstring()+L"decoder.onnx"'),
                          ('folder+"/joiner."+code+".onnx"', 'folder.wstring()+L"joiner."+std::wstring(code.begin(),code.end())+L".onnx"')):
        if header.count(before) != 1:
            raise ValueError("Review changes to the shared recognizer: " + before)
        header = header.replace(before, after)
    (work / "transducer.h").write_text(header.replace("#include <algorithm>", "#include <algorithm>\n#include <filesystem>", 1), encoding="utf-8")
    return ["/I" + str(deps), "/I" + str(deps/"kissfft"), "/D_USE_MATH_DEFINES",
            *[str(p) for p in files if p.suffix in (".cc", ".c")]]


def shared_clip(work):
    # Keep the original seek, packet selection, track validation, timestamp,
    # muxing and error policies. Only the Windows handles and libav ABI differ.
    src = safe(ROOT / "native/mpv/original_clip_core.h").read_text(encoding="utf8")
    a = src.index("        ctx = avformat_alloc_context();")
    b = src.index("        if (!ctx->pb", a)
    src = src[:a] + """        ctx = take_capture_input();
        if (!ctx) throw std::runtime_error("Invalid capture input");
        ctx->interrupt_callback = {Control::interrupt, &control};
""" + src[b:]
    # What tells other players how a film's eyes lie. This FFmpeg keeps such data on the stream, and knows only these two.
    at = [src.index("inline void mark(AVStream& target, const Marks&) {"), src.index("#else\ninline void mark(")]
    src = src[:at[0]] + (SOURCE / "clip_marks.h").read_text(encoding="utf8") + src[at[1]:]
    # Only handles reach this program, never a path.
    at = [src.index("    /** A file of our own by its path, or the one Kotlin holds open"), src.index("// A loop saved without encoding starts")]
    src = src[:at[0]] + "    void open(const std::string&) { throw ClipError(AVERROR(EINVAL)); }\n};\n" + src[at[1]:]
    for before, after in (("#include <unistd.h>", "#include <io.h>"),
                          ("::write(", "::_write("), ("struct stat info", "struct _stat64 info"),
                          ("fstat(fd,", "_fstat64(fd,"), ("lseek(fd,", "_lseeki64(fd,"),
                          ("AV_TIME_BASE_Q", "AVRational{1, AV_TIME_BASE}"),
                          ("write_bytes(void* opaque, const uint8_t*", "write_bytes(void* opaque, uint8_t*")):
        if before not in src:
            raise ValueError("Review changes to original clip adapter: " + before)
        src = src.replace(before, after)
    if "avformat_open_input" in src:
        raise ValueError("Unexpected secondary clip input")
    (work / "pc_original_clip.h").write_text(src, encoding="utf8")
    frame = safe(ROOT / "native/mpv/original_frame_core.h").read_text(encoding="utf8")
    frame = frame.replace('"original_clip_core.h"', '"pc_original_clip.h"').replace("AV_TIME_BASE_Q", "AVRational{1, AV_TIME_BASE}")
    (work / "pc_original_frame.h").write_text(frame, encoding="utf8")


def shared_look(work):
    # The headset's own projection of the view ahead. What composes and packs its pictures needs zlib and is not used here.
    src = safe(ROOT / "native/mpv/pip_screenshot_core.h").read_text(encoding="utf8")
    marks = ["#include <zlib.h>\n", "class Png {", "// One packed eye of the source", "// The composed picture into a bitmap",
             "// The view ahead as an ordinary flat picture", "// Lossless host oracle"]
    if any(src.count(mark) != 1 for mark in marks) or sorted(marks, key=src.index) != marks:
        raise ValueError("Review changes to the shared picture projection")
    at = [src.index(mark) for mark in marks]
    src = src[:at[1]] + src[at[2]:at[3]] + src[at[4]:at[5]] + "} // namespace quest::pipshot\n"
    (work / "pc_look.h").write_text(src.replace(marks[0], ""), encoding="utf8")


def surroundings(work):
    """The environment the compiler needs."""
    compiler = Path(shutil.which("cl.exe"))
    vc = compiler.parents[3]
    sdk = Path(os.environ["ProgramFiles(x86)"]) / "Windows Kits/10"
    ver = max((p.name for p in (sdk / "Include").glob("10.*")), key=lambda v: tuple(map(int, v.split("."))))
    return dict(os.environ, INCLUDE=";".join([str(vc / "include")] +
               [str(sdk / "Include" / ver / k) for k in ("ucrt", "shared", "um", "winrt")]),
               LIB=";".join([str(vc / "lib/x64")] + [str(sdk / "Lib" / ver / k / "x64") for k in ("um","ucrt")]),
               TMP=str(work), TEMP=str(work))


def compile_worker(work, out):
    shared_clip(work)
    shared_look(work)
    compiler, env = Path(shutil.which("cl.exe")), surroundings(work)
    from decoder import build_path
    base = build_path()
    if base is None:
        raise ValueError("First run python -B tools/pcvr/decoder.py to prepare the pinned PC media runtime")
    ffmpeg = safe(base/"tmp/desktop-video/native-sources/FFmpeg-b1a4534186ca51b0457579fc05a5739eb2cc45cd")
    lib = safe(base/"build/desktop-video/native-patch/import-libs")
    speech = speech_sources(work)
    cc = [str(compiler), "/nologo", "/O2", "/MT", "/EHsc", "/std:c++17", "/utf-8", "/DNOMINMAX",
          "/I" + str(work), "/I" + str(ROOT / "native/rvm")]
    shutil.copyfile(ROOT / "native/narration/sound_field.h", work / "sound_field.h")  # also for voices.py
    narration.compile_worker(work, out, env, cc, verified)
    voices.compile_worker(work, out, env, cc, (ffmpeg, [safe(lib/(name+".lib")) for name in ("avformat-60", "avcodec-60", "avutil-58", "swresample-4")]), verified)
    portrait.compile_worker(work, out, env, cc)
    unity = ROOT / "native/unity-scene"
    (work / "unity").mkdir()
    subprocess.run([*cc, *[str(unity / name) for name in ("unity_scene_tool.cpp","unity_scene.cpp","etc2_encoder.cpp","scene_light.cpp")],
                    "/Fe:" + str(out / "Thru3D-Scene.exe"), "/link", "/DYNAMICBASE", "/NXCOMPAT"],
                   env=env,cwd=work / "unity",check=True)
    subprocess.run([*cc, *speech, str(SOURCE / "worker.cpp"), str(ROOT / "native/rvm/depth_stabilizer.cpp"), str(ROOT / "native/rvm/photo_depth.cpp"),
                    "/Fe:" + str(out / "Thru3D-Inference.exe"), "/link", "/DYNAMICBASE", "/NXCOMPAT"],
                   env=env, cwd=work, check=True)
    libs = ("avformat-60", "avcodec-60", "avutil-58", "swresample-4", "swscale-7")
    subprocess.run([*cc, *speech[:3], "/I"+str(ffmpeg), "/I"+str(ROOT/"native/mpv"), str(SOURCE/"film.cpp"),
                    *[str(obj) for obj in work.glob("*.obj") if obj.name!="worker.obj"],
                    "/Fe:" + str(out / "Thru3D-Film.exe"), "/link", "/DYNAMICBASE", "/NXCOMPAT", "winhttp.lib", "shlwapi.lib",
                    *[str(safe(lib/(name+".lib"))) for name in libs]], env=env, cwd=work, check=True)
    # In a test stage the player extension's DLLs live under res://pcvr/decoder.
    # A real portable build already places these files beside the launcher.
    if out.parent!=ROOT/"build/pcvr/cloud":
        import ffmpeg_runtime
        ffmpeg_runtime.install(out,{name+".dll" for name in libs})


def build(out):
    prepare()
    safe(out).mkdir(parents=True, exist_ok=True)
    if any((out / f).exists() for f in EXPECTED):
        raise ValueError("New inference destination required")
    work = safe(BASE / ("obj-" + uuid.uuid4().hex[:10]))
    work.mkdir(parents=True)
    for key, members in MEMBERS.items():
        with zipfile.ZipFile(CACHE / key) as bundle:
            for name, src in members.items():
                (out / name).write_bytes(bundle.read(src))
            if key == ORT:
                for hdr in bundle.namelist():
                    if hdr.startswith("build/native/include/") and hdr.endswith(".h"):
                        (work / Path(hdr).name).write_bytes(bundle.read(hdr))
    with zipfile.ZipFile(out / "Inference-Notices.zip", "x", zipfile.ZIP_DEFLATED) as z:
        for path in sorted(FEATURES.glob("*.txt")):
            z.write(safe(path), path.name)
        for name in ("LICENSE", "NOTICE.txt", "model.json"):
            z.write(TINY / name, "TinyASR-" + name)
        z.write(ROOT / "third_party/narration/SILERO_LICENSE.txt", "SILERO_LICENSE.txt")
        for name in ("sensevoice.txt", "rvm.txt", "thru3d-depth.txt", "zipdepth.txt", "depth.txt", "da360.txt"):
            z.write(ROOT / "third_party/player-licenses" / name, name)
        z.write(ROOT / "app/godot/i18n/listening_packs.json", "listening_packs.json")
        z.writestr("model-adaptations.txt",
                   "Thru3D Windows x64, ONNX Runtime (DirectML or CPU).\n"
                   "Robust Video Matting / MobileNetV3 by Shanchuan Lin, Linjie Yang and contributors.\n"
                   "https://github.com/PeterL1n/RobustVideoMatting\n"
                   "The standard model is rvm_mobilenetv3_fp32.onnx. Thru3D also provides its own\n"
                   "trained video models (256 through 768). See rvm.txt (GPL-3.0).\n"
                   "Thru3D depth 512x288 is trained by the project. See thru3d-depth.txt.\n"
                   "ZipDepth wide 512x288 uses the license in ZipDepth-LICENSE.txt beside the EXE.\n"
                   "Photo depth uses ZipDepth 512 and Depth Anything V2 Small 518. See zipdepth.txt and depth.txt.\n"
                   "360 pictures use DA360 Small by the Insta360 Research Team, 1036x518, exported to ONNX.\n"
                   "https://github.com/antigravity-tech/DA360  https://huggingface.co/hljiang/DA360\n"
                   "Code MIT (da360.txt), weights Apache-2.0 (text in depth.txt).\n"
                   "Silero VAD uses SILERO_LICENSE.txt. Optional SenseVoice uses sensevoice.txt.\n\n"
                   + "".join(f"{key}  {value[1]}\n" for key,value in sorted(MODELS.items())))
    compile_worker(work, out)
    for name, (src, sha) in MODELS.items():
        shutil.copyfile(ROOT / src, out / name)
        verified(out / name, sha)
    print("PCVR inference runtime", len(EXPECTED), out)


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--download", action="store_true")
    parser.add_argument("--build")
    parser.add_argument("--stage", type=Path)
    args = parser.parse_args()
    if args.stage:
        root = safe(args.stage.resolve())
        if root.parent != ROOT / "build/pcvr" or not (root/"inputs.json").is_file():
            parser.error("Expected a PCVR test stage")
        build(root/"inference")
    elif args.build:
        if not args.build.isalnum():
            parser.error("Use a new alphanumeric build identifier")
        build(BASE / args.build)
    else:
        prepare(args.download)
