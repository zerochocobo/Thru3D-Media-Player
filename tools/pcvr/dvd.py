"""MSVC build for the player's unencrypted DVD reader, using the original title preflight."""
from pathlib import Path
import hashlib
import json
import re
import shutil
import subprocess
import tarfile
import uuid
import zipfile

from isolation import ROOT, safe
import vault
import bluray

PROGRAM = "Thru3D-DVD.exe"
NOTICE = "DVD-Dependencies.zip"
LOCK = "third_party/dvd/source-lock.json"
CORE = "native/mpv/mvc/ffmpeg_dvd_nav.c"
MAIN = "app/pcvr/native/dvd.c"


def section(text, start, end):
    first = text.index(start)
    return text[first:text.index(end, first)]


def header():
    src = safe(ROOT/CORE).read_text(encoding="utf8")
    # Use the original title, chapter, PGC and longest-title logic. Windows
    # cancels the isolated helper process instead of invoking AVIOInterruptCB.
    return """
#define AVERROR_INVALIDDATA -1
#define AVERROR_EXIT -2
#define AVERROR_STREAM_NOT_FOUND -3
#define ff_check_interrupt(p) 0
""" + section(src, "#define DVD_MAX_TITLES", "struct ThruDvd {") + """
typedef struct ThruDvd {
    dvd_reader_t *reader;
    ifo_handle_t *vmg;
    dvdnav_t *nav;
    DvdTitle titles[DVD_MAX_TITLES];
    int has_menu, count, selected;
} ThruDvd;
""" + section(src, "static int has_menu_entries", "    DvdTitle *t = &d->titles[d->selected];") + "return 0;\n}\n"


def generate(root, work, name, version):
    folder = work/name
    folder.mkdir()
    (folder/name).mkdir()
    (folder/"config.h").write_text('#define PACKAGE_VERSION "'+version+'"\n#define VERSION "'+version+
                                 '"\n#define HAVE_LIMITS_H 1\n#define HAVE_STDINT_H 1\n#define HAVE_INTTYPES_H 1\n'
                                 '#define HAVE_SYS_TYPES_H 1\n#define NOMINMAX 1\n')
    source = root/"src"
    template = (source/name/"version.h.in").read_text()
    parts = version.split(".")
    for key, number in zip(("MAJOR", "MINOR", "MICRO", "SUB"), parts+parts[2:]):
        template = re.sub("@DVD(?:READ_VERSION|NAV)_"+key+"@", number, template)
    (folder/name/"version.h").write_text(template)
    if name == "dvdread":
        # The Windows UTF-8 enumerator writes to the embedded name array.
        # Its bundled POSIX fallback uses an unallocated pointer instead.
        (folder/"dirent.h").write_text("#pragma once\nstruct dirent {char d_name[1044];};\n")
        f = source/"dvd_input.c"
        text = f.read_text(encoding="utf8")
        # Only the plain file backend is built. No optional runtime plugins.
        text = text[:text.index("\n{",text.index("int dvdinput_setup("))] + "\n{\n" + section(
            text, "    dvdinput_open  = file_open;", "    return 0;\n  }\n}") + "    return 0;\n}\n"
        a = text.index("static int file_seek(")
        f.write_text(text[:a]+text[a:].replace("off_t","int64_t").replace("lseek(","_lseeki64("),encoding="utf8")
    else:
        for file, old, new in [("dvdnav_internal.h",
                "#define printerrf(str) \\\n    do { if (this) snprintf(this->err_str, MAX_ERR_LEN, str); } while (0)",
                "#define printerrf(...) \\\n    do { if (this) snprintf(this->err_str, MAX_ERR_LEN, __VA_ARGS__); } while (0)"),
                ("read_cache.c", "dprintf(fmt, str) /* Nowt */","dprintf(...) /* Nowt */")]:
            f = source/file
            data = f.read_text(encoding="utf8")
            if data.count(old)!=1:
                raise ValueError("Review DVD MSVC compatibility " + file)
            f.write_text(data.replace(old,new),encoding="utf8")
    names = re.findall("'([\\w/.]+\\.c)'", (source/"meson.build").read_text())
    return folder,[str(source/n) for n in names]


def build(out):
    if ROOT/"build/pcvr" not in safe(out).parents or (out/PROGRAM).exists() or (out/NOTICE).exists():
        raise ValueError("Expected a fresh DVD destination")
    work = safe(ROOT/"build/pcvr"/("disc-"+uuid.uuid4().hex[:12]))
    work.mkdir()
    env = vault.build_env(work,work)
    inttypes = next(str(Path(i)/"inttypes.h") for i in env["INCLUDE"].split(";") if (Path(i)/"inttypes.h").exists())
    cl = ["cl.exe","/nologo","/O2","/MT","/std:c11","/W0","/D_CRT_SECURE_NO_WARNINGS","/D_DEFAULT_SOURCE",
          "/DHAVE_CONFIG_H=1","/DHAVE_STATIC_ASSERT=1","/DHAVE_STRERROR_S=1","/FIwinsock2.h","/FIstdint.h",
          "/FI"+inttypes,"/DUNUSED=","/D_CRT_NONSTDC_NO_WARNINGS"]
    archives = json.loads(safe(ROOT/LOCK).read_bytes())["libraries"]
    libraries = {}
    for entry in archives:
        tar = safe(ROOT/"tmp/dvd-sources"/entry["archive"])
        if not tar.is_file() or hashlib.sha256(tar.read_bytes()).hexdigest()!=entry["sha256"]:
            raise ValueError("Run tools/environment/Prepare-DvdSources.py for pinned DVD archives")
        with tarfile.open(tar) as t:
            t.extractall(work,filter="data")
        key = entry["name"].removeprefix("lib")
        libraries[key] = work/(entry["name"]+"-"+entry["version"])
        if key!="dvdread" and key!="dvdnav":
            raise ValueError("Unexpected DVD inputs")
    for entry in archives:
        key = entry["name"].removeprefix("lib")
        root = libraries[key]
        folder,files = generate(root,work,key,entry["version"])
        paths = [folder,folder/key,root,root/"src",root/"src/vm",root/"src"/key,
                 root/"msvc/include",libraries["dvdread"]/"src",work/"dvdread"]
        subprocess.run([*cl,"/c",*["/I"+str(n) for n in paths],*files],cwd=folder,env=env,check=True)
    paths = [work,work/"dvdread",work/"dvdnav",libraries["dvdread"]/"src",libraries["dvdnav"]/"src",
             libraries["dvdnav"]/"msvc/include",libraries["dvdread"]/"msvc/include"]
    (work/"scan.h").write_text(header(),encoding="utf8")
    objects = [str(p) for name in libraries for p in (work/name).glob("*.obj")]
    includes,libs,bd_sources = bluray.build(work,env)
    paths.extend(includes)
    objects.extend(libs)
    subprocess.run([*cl,*["/I"+str(n) for n in paths],str(safe(ROOT/MAIN)),*objects,
                    "ws2_32.lib","advapi32.lib","user32.lib","shell32.lib","ole32.lib","shlwapi.lib","bcrypt.lib","/Fe:"+PROGRAM],cwd=work,env=env,check=True)
    shutil.copyfile(work/PROGRAM,out/PROGRAM)
    with zipfile.ZipFile(out/NOTICE,"x",zipfile.ZIP_DEFLATED) as archive:
        for name,folder in libraries.items():
            archive.write(folder/"COPYING",name+"/COPYING")
        archive.write(ROOT/LOCK,"source-lock.json")
        for name,folder in bd_sources.items():
            archive.write(folder/"COPYING",name+"/COPYING")
        archive.write(ROOT/bluray.LOCK,"bluray/source-lock.json")
        archive.write(ROOT/bluray.PATCH,"bluray/udf.patch")
