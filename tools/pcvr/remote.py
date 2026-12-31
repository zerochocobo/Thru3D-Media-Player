"""Build the same Moonlight client as the headset, with a Windows output queue."""
import hashlib
import json
import re
from pathlib import Path
import shutil
import subprocess
import sys
import tarfile
import uuid
import zipfile
import vault
import windows_ssl
from isolation import ROOT, safe

sys.path.insert(0,str(ROOT/"tools/environment"))
from prepare_pc_stream import SOURCES

INPUTS = ("native/pc-stream","tools/environment/prepare_pc_stream.py")
SHIM = ROOT/"app/pcvr/remote"
DLL = "Thru3D-Remote.dll"
NOTICE = "Remote-Dependencies.zip"


def hashes(work):
    names = ["core/LICENSE.txt","core/nanors/LICENSE","core/enet/LICENSE","expat/expat/COPYING",
             "opus/COPYING","opus/LICENSE_PLEASE_READ.txt","out/"+DLL]
    return {name:vault.sha(safe(work/name)) for name in names}


def without_console(source):
    """The headset's PS5 streaming shares this file. The Windows player has none."""
    # What only Android compiles says nothing about this build: its statistics count PS5 sound frames.
    source=re.sub(r"(?m)^#ifdef __ANDROID__\n(?:(?!#).*\n)*#endif\n","",source)
    for line in ('#include "../ps5-stream/remote_play.inc"\n',
                 '    else if (psActive) v.byteCountReceived = video.psVideoBytes.load();\n',
                 ' : psActive ? psEcho.milliseconds()'):
        if source.count(line)!=1: raise ValueError("Review PS5 boundary "+line.strip())
        source=source.replace(line,"")
    pad="return psPad(op, flags, lt, rt, x, y, rx, ry); // -1 without a console either"
    if source.count(pad)!=1: raise ValueError("Review PS5 boundary "+pad)
    source=source.replace(pad,"return -1;")
    if left:=re.search(r".*(?:\bps[A-Z]|[Pp][Ss]5).*",source):
        raise ValueError("Review PS5 streaming in the PC client: "+left[0].strip())
    return source


def prepare(work):
    for key,repo,rev,pin in SOURCES:
        archive = safe(ROOT/"tmp/pc-downloads"/(key+".tar.gz"))
        if not archive.is_file() or vault.sha(archive)!=pin:
            raise ValueError("Missing official source "+repo+" at "+rev)
        directory = work/("core" if key in ("enet","nanors") else "")/key
        if directory.exists() and list(directory.iterdir()):
            raise ValueError("Populated submodule "+key)
        with tarfile.open(archive) as tar:
            for item in tar:
                prefix = repo.split("/")[-1]+"-"+rev+"/"
                if item.name==prefix[:-1]: continue
                if not item.name.startswith(prefix): raise ValueError("Unexpected archive path")
                item.name=item.name[len(prefix):]
                tar.extract(item,directory,filter="data")
    original = safe(ROOT/"native/pc-stream/pc_stream.cpp").read_text(encoding="utf8")
    def cut(start,stop):
        a=original.index(start)
        return original[a:original.index(stop,a)]
    # Keep native identity/pairing, encrypted connection startup, session stats,
    # controller and pointer events. No Android surfaces or audio APIs.
    source = ('#include <jni.h>\n#include "pad_shake.h"\n#define __android_log_print(...) ((void)0)\n' + cut('#include <opus_multistream.h>', 'struct Video {')
              + '#include "output.h"\n}\n' + cut("int64_t nowMs() {", "void closeCodec() {") + cut("API jobjectArray", "API jboolean JNICALL PC(attach)")
              + without_console(original[original.index("API jint JNICALL PC(start)"):]) + '\n#include "windows.h.inc"\n#include "discovery.h"\n')
    (work/"remote.cpp").write_text(source,encoding="utf8")
    shutil.copyfile(safe(ROOT/"native/pc-stream/pad_shake.h"),work/"pad_shake.h")
    src = safe(ROOT/"native/pc-stream/CMakeLists.txt").read_text(encoding="utf8")
    src = src[src.index("foreach(opt"):src.index("target_link_libraries(quest_pc_stream")]
    src = src.replace("pc_stream.cpp","remote.cpp").replace("quest_pc_stream","receiver")
    (work/"CMakeLists.txt").write_text("""cmake_minimum_required(VERSION 3.22)
project(Thru3DRemote LANGUAGES C CXX)
set(CMAKE_C_STANDARD 11)
add_compile_options(/utf-8)
set(CMAKE_CXX_STANDARD 17)
set(CMAKE_MSVC_RUNTIME_LIBRARY MultiThreaded)
set(BUILD_SHARED_LIBS OFF)
set(EXPAT_MSVC_STATIC_CRT ON CACHE BOOL "" FORCE)
set(OPUS_STATIC_RUNTIME ON CACHE BOOL "" FORCE)
set(PC_ROOT "${CMAKE_CURRENT_SOURCE_DIR}")
set(ML "${PC_ROOT}/core")
set(OPUS_BUILD_PROGRAMS OFF CACHE BOOL "" FORCE)
set(OPUS_BUILD_TESTING OFF CACHE BOOL "" FORCE)
set(OPUS_CHECK_ASM OFF CACHE BOOL "" FORCE)
""" + src + """
target_include_directories(receiver PRIVATE "${SHIM}" "${JDK}/include" "${JDK}/include/win32")
target_compile_definitions(receiver PRIVATE _CRT_SECURE_NO_WARNINGS NOMINMAX WIN32_LEAN_AND_MEAN UNICODE _UNICODE XML_STATIC)
target_compile_options(receiver PRIVATE "$<$<COMPILE_LANGUAGE:C>:/experimental:c11atomics>" /utf-8)
set_target_properties(receiver PROPERTIES OUTPUT_NAME "Thru3D-Remote")
target_link_libraries(receiver PRIVATE enet expat opus "${PC_CRYPTO}/libcrypto.lib"
                      dnsapi ws2_32 winmm crypt32 advapi32 user32 bcrypt iphlpapi)
""",encoding="utf8")


def build(out):
    if ROOT/"build/pcvr" not in safe(out).parents or any((out/f).exists() for f in (DLL,NOTICE)):
        raise ValueError("Fresh PCVR remote destination required")
    ssl=windows_ssl.build()
    key=hashlib.sha256()
    for p in [Path(__file__),ROOT/INPUTS[1],ROOT/"native/pc-stream/CMakeLists.txt",
              ROOT/"native/pc-stream/pc_stream.cpp",ROOT/"native/pc-stream/pad_shake.h",*sorted(SHIM.glob("*")),ssl/"libcrypto.lib"]:
        key.update(bytes.fromhex(vault.sha(safe(p))))
    cache=safe(ROOT/"build/pcvr/remote"/key.hexdigest()[:16])
    for marker in cache.glob("*/ready.json"):
        work=marker.parent
        if json.loads(safe(marker).read_bytes())==hashes(work): break
    else:
        work=safe(cache/uuid.uuid4().hex[:8])
        work.mkdir(parents=True)
        sdk=ROOT/"tmp/pcvr-toolchains"/vault.SDK
        env=vault.build_env(sdk,work)
        prepare(work)
        subprocess.run(["cmake","-S",".","-B","out","-G","Ninja","-DCMAKE_BUILD_TYPE=Release",
                        "-DSHIM="+SHIM.as_posix(),"-DJDK="+sdk.as_posix(),"-DPC_CRYPTO="+ssl.as_posix()],
                       env=env,cwd=work,check=True)
        subprocess.run(["cmake","--build","out","--target","receiver","-j","4"],env=env,cwd=work,check=True)
        (work/"ready.json").write_text(json.dumps(hashes(work)))
    shutil.copyfile(work/"out"/DLL,out/DLL)
    with zipfile.ZipFile(out/NOTICE,"x",zipfile.ZIP_DEFLATED) as z:
        for name in hashes(work):
            if not name.endswith(".dll"): z.write(work/name,name)
        z.writestr("sources.json",json.dumps(SOURCES,indent=2))


if __name__=="__main__":
    dest = safe(ROOT/"build/pcvr"/("remote-test-"+uuid.uuid4().hex[:8]))
    dest.mkdir()
    print(dest,flush=True)
    build(dest)
