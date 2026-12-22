"""PC receiver. Compile the headset's existing receiver library and JNI callbacks unchanged in behavior."""
import json
from pathlib import Path
import shutil
import subprocess
import uuid
import zipfile

import vault
import windows_ssl
from isolation import ROOT, safe

DLL = "Thru3D-AirPlay.dll"
NOTICE = "AirPlay-Dependencies.zip"
INPUTS = ("native/airplay","third_party/airplay")
NATIVE = ROOT/INPUTS[0]
SHIM = ROOT/"app/pcvr/airplay"


def inputs(work):
    roots = {}
    for entry in json.loads(safe(ROOT/windows_ssl.LOCK).read_bytes())["sources"]:
        if entry["id"] not in ("uxplay","libplist"):
            continue
        dest = windows_ssl.extract(entry, work)
        for name in entry.get("patches",[]):
            patch = safe(NATIVE/"patches"/name)
            subprocess.run(["git","-c","safe.directory="+ROOT.as_posix(),"apply","--whitespace=nowarn",
                            "--directory="+dest.relative_to(ROOT).as_posix(),str(patch)],cwd=ROOT,check=True)
        for name, digest in entry.get("patched_files",{}).items():
            if vault.sha(safe(dest/name))!=digest:
                raise ValueError("AirPlay input mismatch: "+name)
        roots[entry["id"]] = dest
    return roots["uxplay"]/"lib",roots["libplist"]


def jni(local):
    # JDK's C++ JNI headers take void** for AttachCurrentThread.
    src = safe(NATIVE/"airplay_jni.cpp").read_text(encoding="utf8")
    edits = [
        ("#include <android/log.h>", "#include <winsock2.h>\n#include <windows.h>\n#define __android_log_write(...) ((void)0)"),
        ("namespace {", '#include "discovery.h"\nnamespace {'),
        ("struct Server {", "struct Server {\n    Advertisement air, raop_record;"),
        ("AttachCurrentThread(&value,", "AttachCurrentThread(reinterpret_cast<void**>(&value),"),
    ]
    if not local:
        slot = "    return reinterpret_cast<jlong>(s.release());"
        edits.append((slot, """
    auto service = env->GetStringUTFChars(name, nullptr);
    bool ready = service && s->air.publish(s->dns,true,port,service) &&
                 s->raop_record.publish(s->dns,false,port,service);
    if (service) env->ReleaseStringUTFChars(name,service);
    if (!ready) { destroy(s.release(),env); return 0; }
""" + slot))
    for old,new in edits:
        if src.count(old)!=1:
            raise ValueError("Review AirPlay platform adapter "+old)
        src = src.replace(old,new)
    return src


def build(out,local=False):
    if ROOT/"build/pcvr" not in safe(out).parents or any((out/f).exists() for f in [DLL,NOTICE]):
        raise ValueError("Fresh PCVR receiver destination required")
    ssl = windows_ssl.build()
    work = safe(ROOT/"build/pcvr"/("mirror-"+uuid.uuid4().hex[:10]))
    work.mkdir()
    sdk = ROOT/"tmp/pcvr-toolchains"/vault.SDK
    if not (sdk/"include/jni.h").is_file():
        raise ValueError("Extract the pinned PCVR JDK to "+str(sdk))
    env = vault.build_env(sdk,work)
    ux,pl = inputs(work)
    # Upstream's POSIX includes are supplied by the forced Windows compatibility header.
    for name in ("pthread.h","unistd.h","sys/time.h","arpa/inet.h","netinet/in.h","strings.h",
                 "netinet/tcp.h","sys/socket.h","sys/param.h","endian.h"):
        p = work/name
        p.parent.mkdir(exist_ok=True)
        p.touch()
    project = safe(NATIVE/"CMakeLists.txt").read_text(encoding="utf8")
    core = project.split("set(core ")[1].split(")")[0].split()
    groups = [
        ("plist",[pl/"include",pl/"src",pl/"libcnary/include"],
         [p for p in (pl/"src").glob("*.c") if p.stem not in ("plistutil","plutil")] + list((pl/"libcnary").glob("*.c"))),
        ("ux",[ux,ux/"llhttp",ux/"playfair",ssl/"include"],
         [ux/(n+".c") for n in core]+list((ux/"llhttp").glob("*.c"))+list((ux/"playfair").glob("*.c"))+
         [NATIVE/"android_dnssd_shim.c"])]
    cc = [str(Path(env["PATH"].split(";")[0])/"cl.exe"),"/nologo","/utf-8","/MT","/O2","/DNDEBUG",
          "/D_CRT_SECURE_NO_WARNINGS","/DWIN32","/DPLIST_210","/DLIBPLIST_STATIC","/DTARGET_RT_LITTLE_ENDIAN=1"]
    objects = []
    for name,includes,sources in groups:
        obj = work/name
        obj.mkdir()
        flags = ["/DPC_UX"] if name=="ux" else []
        if local: flags.append("/DPC_LOCAL_TEST")
        subprocess.run([*cc,"/c","/MP4","/std:c11","/W0",'/DPACKAGE_VERSION="2.6.0"',*flags,
                        "/FI"+str(SHIM/"win.h"),*["/I"+str(p) for p in [work,pl/"include",*includes]],
                        *map(str,sources)],cwd=obj,env=env,check=True)
        files = sorted(obj.glob("*.obj"))
        if len(files)!=len(sources):
            raise ValueError("AirPlay C object collision")
        objects.extend(files)
    (work/"receiver.cpp").write_text(jni(local),encoding="utf8")
    includes = [sdk/"include",sdk/"include/win32",NATIVE,SHIM,ux,ssl/"include",work]
    subprocess.run([*cc,"/LD","/std:c++17","/EHsc","/DNOMINMAX",*["/I"+str(p) for p in includes],
                    "receiver.cpp",*map(str,objects),str(ssl/"libcrypto.lib"),"ws2_32.lib","advapi32.lib",
                    "user32.lib","crypt32.lib","dnsapi.lib","bcrypt.lib","/Fe:"+DLL],cwd=work,env=env,check=True)
    shutil.copyfile(work/DLL,out/DLL)
    if local:
        (out/"airplay-loopback-only.sha256").write_text(vault.sha(out/DLL),encoding="ascii")
    with zipfile.ZipFile(out/NOTICE,"x",zipfile.ZIP_DEFLATED) as archive:
        for p in sorted((ROOT/INPUTS[1]).glob("*")):
            if p.suffix in (".txt",".json"):
                archive.write(safe(p),p.name)


if __name__=="__main__":
    path = safe(ROOT/"build/pcvr"/("mirror-local-"+uuid.uuid4().hex[:8]))
    path.mkdir()
    print(path,flush=True)
    build(path,local=True)
