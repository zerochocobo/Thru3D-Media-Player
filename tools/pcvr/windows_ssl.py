"""Static MSVC build from the same locked OpenSSL archive as the headset."""
import hashlib
import json
from pathlib import Path
import subprocess
import tarfile
import uuid
import zipfile

import vault
from isolation import ROOT, safe

PERL = "strawberry-perl-5.42.3.2-64bit-portable.zip"
URL = "https://github.com/StrawberryPerl/Perl-Dist-Strawberry/releases/download/SP_54232_64bit/" + PERL
PIN = "102f1c85d0b12e3e03931e07bf755a12d556726fac2f1a5f18f64f09f74f1cca"
LOCK = "third_party/airplay/sources.json"


def extract(entry, work):
    archive = safe(ROOT/"build/airplay/sources"/(entry["root"]+".tar.gz"))
    if not archive.is_file() or vault.sha(archive) != entry["sha256"]:
        raise ValueError("Missing locked source archive " + entry["url"])
    with tarfile.open(archive) as t:
        t.extractall(work, filter="data")
    return work/entry["root"]


def digest(root):
    h = hashlib.sha256()
    for p in [root/"libcrypto.lib",root/"libssl.lib",*sorted((root/"include/openssl").glob("*.h"))]:
        h.update(p.name.encode()+bytes.fromhex(vault.sha(safe(p))))
    return h.hexdigest()


def build():
    entry = next(i for i in json.loads(safe(ROOT/LOCK).read_bytes())["sources"] if i["id"]=="openssl")
    key = hashlib.sha256((entry["sha256"] + PIN + vault.sha(Path(__file__))).encode()).hexdigest()
    cache = safe(ROOT/"build/pcvr/openssl"/key[:16])
    for marker in sorted(cache.glob("*/ready.sha256")):
        root = marker.parent/entry["root"]
        if safe(marker).read_text()==digest(root):
            return root
    bundle = safe(ROOT/"tmp/pcvr-toolchains"/PERL)
    if not bundle.is_file() or vault.sha(bundle)!=PIN:
        raise ValueError(f"Place {URL} ({PIN}) in {bundle}")
    work = safe(cache/uuid.uuid4().hex[:8])
    work.mkdir(parents=True)
    with zipfile.ZipFile(bundle) as z:
        for info in z.infolist():
            if info.filename.startswith(("perl/bin/", "perl/lib/")):
                z.extract(info, work)
    root = extract(entry, work)
    env = vault.build_env(work,work)
    env["PATH"] = str(work/"perl/bin")+";"+env["PATH"]
    env["CL"] = "/MP4"
    print("Compiling",entry["root"],flush=True)
    with (work/"compile.log").open("wb") as log:
        for cmd in ([str(work/"perl/bin/perl.exe"),"Configure","VC-WIN64A","no-shared","no-asm","no-tests","no-module","no-autoload-config"],
                    [str(Path(env["PATH"].split(";")[1])/"nmake.exe"),"/nologo","build_libs"]):
            subprocess.run(cmd, env=env, cwd=root, stdout=log, stderr=subprocess.STDOUT, check=True)
    (work/"ready.sha256").write_text(digest(root),encoding="ascii")
    return root


if __name__=="__main__":
    print(build())
