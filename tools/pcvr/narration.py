"""Run the headset's MOSS engine and tokenizer in an isolated Windows process."""
import json
import shutil
import subprocess
import tarfile
import zipfile
from pathlib import Path

from isolation import ROOT

CODE = ROOT / "native/narration"
NOTICE = ROOT / "third_party/narration"
MODEL = json.loads((NOTICE / "model.json").read_text(encoding="utf8"))
INPUT = ROOT / "models/narration" / MODEL["id"]
PROGRAM = "Thru3D-Speech.exe"
LICENSE = "MOSS-Dependencies.zip"
MANIFEST = json.loads((NOTICE / "dependencies.json").read_text(encoding="utf8"))
FILES = {d["file"]: d for d in MANIFEST["dependencies"]+MANIFEST["archives"]}
DEPS = {name: (FILES[name]["sha256"], FILES[name]["url"]) for name in ("sentencepiece.tar.gz", "json.hpp")}


def filename(name):
    return ("moss_a_" if "Audio-Tokenizer" in name else "moss_t_") + Path(name).name.replace("shared_", "")


EXPECTED = {PROGRAM, LICENSE} | {filename(k) for k in MODEL["files"]}


def assets(out, verify):
    for name, meta in MODEL["files"].items():
        source = verify(INPUT / name, meta["sha256"])
        target = out / filename(name)
        if name.endswith(".onnx"):
            # The two graphs refer to different external weights by the same
            # relative name. Keep all protobuf lengths, tensor offsets and data.
            old = b"shared_weights.data"
            new = filename(str(Path(name).with_name("shared_weights.data"))).encode("ascii")
            raw = source.read_bytes()
            if len(new) != len(old) or old not in raw:
                raise ValueError("Check MOSS external tensors")
            target.write_bytes(raw.replace(old, new))
        else:
            shutil.copyfile(source, target)
    with zipfile.ZipFile(out / LICENSE, "x", zipfile.ZIP_DEFLATED) as z:
        for f in sorted(NOTICE.iterdir()):
            if f.name.startswith(("LICENSE.MOSS", "LICENSE.nlohmann", "LICENSE.sentencepiece", "MODEL-NOTICE", "NOTICE.", "model.json", "clone_model.json")):
                z.write(f, f.name)
        z.writestr("Windows.txt", "MOSS Nano. ONNX external weight locations renamed for a flat distribution. Model coefficients unchanged.\n")


def adapted(work):
    header = (CODE / "moss_runtime.h").read_text(encoding="utf8")
    for include in ("sys/resource.h", "sys/system_properties.h", "unistd.h"):
        header = header.replace("#include <"+include+">", "")
    header = header[:header.index("J memory()")] + header[header.index("using Feeds="):]
    header = header.replace("env,path.c_str(),options", "env,std::filesystem::path(path).c_str(),options")
    # pcvr-ort.dll is loaded at run time. Do not call its API during CRT initialization.
    header = header.replace("Ort::AllocatorWithDefaultOptions allocator;", """inline auto& default_allocator(){
        static Ort::AllocatorWithDefaultOptions a; return a;
    }""").replace("(allocator, shape", "(default_allocator(), shape").replace("(i,allocator)", "(i,default_allocator())")
    (work / "moss_runtime.h").write_text(header, encoding="utf8")
    pcg = (CODE / "pcg64.h").read_text(encoding="utf8")
    pcg = pcg.replace("using Wide=unsigned __int128;", "using Wide=WindowsWide;")
    (work / "pcg64.h").write_text(pcg, encoding="utf8")
    engine = (CODE / "narration_jni.cpp").read_text(encoding="utf8")
    engine = engine[:engine.index("std::mutex engines_mutex;")] + "}\n"
    engine = engine.replace('#include "jni_text.h"', "")
    engine = engine.replace('/MOSS-TTS-Nano-100M-ONNX/', '/moss_t_').replace('/MOSS-Audio-Tokenizer-Nano-ONNX/', '/moss_a_')
    (work / "engine.h").write_text(engine, encoding="utf8")


def compile_worker(work, out, env, cc, verify):
    deps = ROOT / "tmp/pcvr-ai"
    for name, (sha, _) in DEPS.items():
        verify(deps / name, sha)
    shutil.copyfile(deps / "json.hpp", work / "json.hpp")
    with tarfile.open(deps / "sentencepiece.tar.gz") as source:
        source.extractall(work, filter="data")
    sp = work / FILES["sentencepiece.tar.gz"]["folder"]
    build = work / "sp"
    cmake = shutil.which("cmake")
    tools = Path(cc[0]).parents[3]
    sdk = Path(env["LIB"].split(";")[1]).parents[1]
    env = dict(env, PATH=str(tools / "bin/HostX64/x64")+";"+str(sdk.parents[1] / "bin" / sdk.name / "x64")+";"+env["PATH"])
    subprocess.run([cmake, "-S", str(sp), "-B", str(build), "-G", "Ninja", "-DCMAKE_BUILD_TYPE=Release",
                    "-DCMAKE_POLICY_DEFAULT_CMP0091=NEW", "-DCMAKE_MSVC_RUNTIME_LIBRARY=MultiThreaded",
                    "-DSPM_ENABLE_SHARED=OFF", "-DSPM_ENABLE_MSVC_MT_BUILD=ON", "-DSPM_ENABLE_TCMALLOC=OFF",
                    "-DCMAKE_C_COMPILER=cl", "-DCMAKE_CXX_COMPILER=cl"], cwd=work, env=env, check=True)
    subprocess.run([cmake, "--build", str(build), "--target", "sentencepiece-static", "-j", "5"], cwd=work, env=env, check=True)
    adapted(work)
    lib, = (build / "src").glob("sentencepiece*.lib")
    subprocess.run([*cc, "/I"+str(sp / "src"), str(ROOT / "app/pcvr/inference/speech.cpp"), str(lib),
                    "/Fe:"+str(out / PROGRAM), "/link", "/DYNAMICBASE", "/NXCOMPAT"], cwd=build, env=env, check=True)
    assets(out, verify)
