"""Build the same unencrypted Blu-ray and patched UDF reader used by the headset."""
import hashlib
import json
import os
import shutil
import subprocess
import sys
import tarfile
import zipfile
from pathlib import Path

from isolation import ROOT, safe

LOCK = "third_party/bluray/source-lock.json"
PATCH = "native/mpv/patches/libudfread-metadata-file-entry.patch"
MESON = "meson-1.9.1-py3-none-any.whl"
PIN = "f824ab770c041a202f532f69e114c971918ed2daff7ea56583d80642564598d0"


def unpack(work):
    """Verified sources with the headset's UDF fix; returns the tree and the Meson command."""
    wheel = safe(ROOT/"tmp/pcvr-toolchains"/MESON)
    if not wheel.is_file() or hashlib.sha256(wheel.read_bytes()).hexdigest()!=PIN:
        raise ValueError("Cache pinned " + MESON + " in tmp/pcvr-toolchains first")
    with zipfile.ZipFile(wheel) as f:
        f.extractall(work/"meson")
    sources = {}
    for entry in json.loads(safe(ROOT/LOCK).read_bytes())["libraries"]:
        path = safe(ROOT/"tmp/bluray-sources"/entry["archive"])
        if hashlib.sha256(path.read_bytes()).hexdigest()!=entry["sha256"]:
            raise ValueError("Expected verified disc sources")
        with tarfile.open(path) as f:
            f.extractall(work,filter="data")
        sources[entry["name"]] = work/(entry["name"]+"-"+entry["version"])
    bd = sources["libbluray"]
    udf = bd/"contrib/libudfread"
    udf.parent.mkdir(exist_ok=True)
    shutil.copytree(sources["libudfread"],udf,dirs_exist_ok=True)
    # Apply the single production hunk with no fuzz in the scratch copy.
    patch = safe(ROOT/PATCH).read_text(encoding="utf8").splitlines(keepends=True)
    if sum(line.startswith("@@") for line in patch)!=1:
        raise ValueError("Review UDF metadata patch")
    hunk = patch[next(i for i,line in enumerate(patch) if line.startswith("@@"))+1:]
    before,after = ["".join(line[1:] if line.strip() else "\n" for line in hunk if not line.strip() or line[0] in " "+sign) for sign in "-+"]
    f = udf/"src/udfread.c"
    source = f.read_text(encoding="utf8")
    if source.count(before)!=1:
        raise ValueError("Review libudfread preimage")
    f.write_text(source.replace(before,after),encoding="utf8",newline="\n")
    win = udf/"src/default_blockinput.c"
    win.write_text("#define ssize_t intptr_t\n"+win.read_text(encoding="utf8"),encoding="utf8")
    win = udf/"src/udfread.h"
    win.write_text("#ifndef ssize_t\n#define ssize_t intptr_t\n#endif\n"+win.read_text(encoding="utf8"),encoding="utf8")
    return bd,[sys.executable,"-B","-m","mesonbuild.mesonmain"],sources


def build(work,env):
    bd,meson,sources = unpack(work)
    env = dict(env,PYTHONPATH=str(work/"meson"),CC="cl",CXX="cl")
    out = work/"bd"
    subprocess.run([*meson,"setup",str(out),str(bd),"--wrap-mode=nodownload","--force-fallback-for=libudfread",
                    "--default-library=static","--buildtype=release","-Db_vscrt=mt","-Dbdj_jar=disabled",
                    "-Denable_tools=false","-Denable_examples=false","-Dfreetype=disabled","-Dfontconfig=disabled",
                    "-Dlibxml2=disabled"],check=True,cwd=work,env=env)
    subprocess.run(["ninja","-C",str(out),"-j4"],check=True,cwd=work,env=env)
    libs = [str(p) for p in out.rglob("*") if p.suffix in (".lib",".a") if p.stem.removeprefix("lib") in ("bluray","udfread")]
    if len(libs)!=2:
        raise ValueError("Expected both static libraries")
    return [bd/"src", out/"src"],libs,sources
