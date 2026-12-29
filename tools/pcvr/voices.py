"""Voices made from the user's own recordings: the headset's reader and encoder as a short-lived Windows process."""
import json
import shutil
import subprocess
from pathlib import Path

from isolation import ROOT, safe

CODE = ROOT / "native/narration"
NOTICE = ROOT / "third_party/narration"
MODEL = json.loads((NOTICE / "clone_model.json").read_text(encoding="utf8"))
VAD = json.loads((NOTICE / "vad_model.json").read_text(encoding="utf8"))
PROGRAM = "Thru3D-Voice.exe"
EXPECTED = {PROGRAM} | set(MODEL["files"])
SHARED = ("voice_encoder.cpp", "voice_scan.cpp", "voice_segment.cpp", "subtitle_reader.cpp")
INPUTS = ["app/pcvr/pdf/source.h", "third_party/narration/clone_model.json", "third_party/narration/vad_model.json",
          *("native/narration/" + name for name in (*SHARED, "voice_io.h", "voice_jobs.h", "voice_vad.h", "sound_field.h"))]


def change(text, old, new, count=1):
    if text.count(old) != count:
        raise ValueError("Review the Windows voice sources: " + old)
    return text.replace(old, new)


def adapted(work):
    """Only paths differ: recordings stay in memory, model names are wide."""
    for name in SHARED:
        text = (CODE / name).read_text(encoding="utf8")
        if name in ("voice_encoder.cpp", "voice_scan.cpp"):
            text = change(text, "narration_utf8(e,model).c_str()", "voice_path(narration_utf8(e,model)).c_str()")
        (work / name).write_text(text, encoding="utf8")
    text = (CODE / "voice_io.h").read_text(encoding="utf8")
    text = change(text, "std::ofstream f(path,std::ios::binary|std::ios::trunc)", "VoiceOut f(path)", 2)
    text = change(text, "std::ifstream f(path,std::ios::binary)", "VoiceIn f(path)")
    (work / "voice_io.h").write_text('#include "jni_text.h"\n' + text, encoding="utf8")
    shutil.copyfile(CODE / "voice_jobs.h", work / "voice_jobs.h")
    for name in ("voice_vad.h", "ort_environment.h"):
        shutil.copyfile(work.parent / name, work / name)  # Wide model paths already, see inference.speech_sources().
    shutil.copyfile(work.parent / "json.hpp", work / "json.hpp")
    shutil.copyfile(ROOT / "app/pcvr/inference/voice_jni.h", work / "jni_text.h")
    (work / "reader_network.h").write_text('#include "jni_text.h"\n', encoding="utf8")
    rows = [(name, info, "true") for name, info in MODEL["files"].items()] + [("pcvr-vad.onnx", *VAD["files"].values(), "false")]
    (work / "voice_models.h").write_text("#pragma once\nstruct VoiceModel { const char *name; uint64_t bytes; const char *sha256; bool encoder; };\n"
        "static const VoiceModel voice_models[] = {\n" + "".join('    {"%s", %d, "%s", %s},\n' % (name, info["bytes"], info["sha256"], encoder)
        for name, info, encoder in rows) + "};\n", encoding="utf8")


def compile_worker(parent, out, env, cc, media, verify):
    """media: the FFmpeg headers and import libraries the other helpers use."""
    work = safe(parent / "voice")
    work.mkdir()
    adapted(work)
    subprocess.run([*cc, "/bigobj", "/DUNICODE", "/DORT_API_MANUAL_INIT", "/I" + str(work), "/I" + str(ROOT / "app/pcvr/inference"),
                    "/I" + str(media[0]), str(ROOT / "app/pcvr/inference/voice.cpp"), *[str(work / name) for name in SHARED],
                    "/Fe:" + str(out / PROGRAM), "/link", "/DYNAMICBASE", "/NXCOMPAT", "/GUARD:CF", "winhttp.lib", "shlwapi.lib", "bcrypt.lib",
                    *[str(lib) for lib in media[1]]], env=env, cwd=work, check=True)
    for name, info in MODEL["files"].items():
        shutil.copyfile(verify(ROOT / "models" / MODEL["directory"] / name, info["sha256"]), out / name)
