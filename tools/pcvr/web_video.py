"""Stage the shared page extractor for Windows: official Python, pinned yt-dlp, QuickJS-ng and CA roots."""
from pathlib import Path
import json
import shutil
import sys
import urllib.request
import uuid
import zipfile

from isolation import ROOT, safe
from vault import sha

FOLDER = "web-video"
CACHE = ROOT / "tmp/pcvr-web-video"
SHARED = ROOT / "third_party/web-video"
EXTRACT = "android/player-plugin/src/main/assets/web-video/extract.py"
OWN = ["app/pcvr/web-video/run.py", "app/pcvr/web-video/decoders.py"]
YTDLP = json.loads((SHARED / "runtime.json").read_text(encoding="utf8"))
PYTHON = "python-3.14.11-embed-amd64.zip"
QUICKJS = "qjs-windows-x86_64-0.18.0.exe"
ROOTS = "cacert-2026-12-03.pem"
LICENSE = "quickjs-ng-0.18.0-LICENSE"
BUNDLE = "yt-dlp-" + YTDLP["version"] + ".zip"
# Each from its publisher. python.org's SPDX record names the same Python digest.
PINS = {
    PYTHON: ("52b9775fe08eb7344068fb2ea161482cd78fdccbbe921603271cd60aaaec5964",
             "https://www.python.org/ftp/python/3.14.11/" + PYTHON),
    QUICKJS: ("ff03398d74ea6e6bd3a8e58058f7003225abcac229d7d57775b7aaae812a49c7",
              "https://github.com/quickjs-ng/quickjs/releases/download/v0.18.0/qjs-windows-x86_64.exe"),
    LICENSE: ("96f73f9d2a16c21a36b418f06073be26e7d6d5e7c1bc99756b21a4f2c74ef171",
              "https://raw.githubusercontent.com/quickjs-ng/quickjs/v0.18.0/LICENSE"),
    ROOTS: ("e356a5219f234da64b8589947e3a6f1ed9fc0906358c8d354d804bf3c0ff2f12", "https://curl.se/ca/" + ROOTS),
    BUNDLE: (YTDLP["sha256"], YTDLP["url"]),
}
INPUTS = [EXTRACT, "third_party/web-video"]
NOTICE = """Web video extractor for Windows. Unmodified files from their publishers:

Python 3.14.11 embeddable package, python.org (PSF License, Python-LICENSE.txt)
yt-dlp %s nightly, github.com/yt-dlp/yt-dlp-nightly-builds (Unlicense, yt-dlp-LICENSE.txt)
  source commit %s
  with yt-dlp-ejs inside the same file (EJS-NOTICE.txt)
QuickJS-ng 0.18.0, github.com/quickjs-ng/quickjs (MIT, QuickJS-ng-LICENSE.txt)
CA roots of 2026-12-03, curl.se/docs/caextract.html, from Mozilla (MPL 2.0, terms in cacert.pem)

""" % (YTDLP["version"], YTDLP["source_commit"])


def prepare(download=False):
    safe(CACHE).mkdir(parents=True, exist_ok=True)
    for name, (digest, url) in PINS.items():
        target = safe(CACHE / name)
        local = safe(ROOT / "build/web-video/yt-dlp.zip")
        if name == BUNDLE and not target.exists() and local.is_file() and sha(local) == digest:
            shutil.copyfile(local, target)
        if not target.exists():
            if not download:
                raise ValueError("Run python -B tools/pcvr/web_video.py --download first: " + name)
            part = safe(CACHE / (name + "." + uuid.uuid4().hex + ".partial"))
            with urllib.request.urlopen(url, timeout=120) as reply, part.open("xb") as out:
                shutil.copyfileobj(reply, out)
            if sha(part) != digest:
                raise ValueError("Unexpected download: " + name)
            part.rename(target)
        if sha(target) != digest:
            raise ValueError("Unexpected file: " + name)


def names():
    """What install() writes, for the package checks."""
    with zipfile.ZipFile(safe(CACHE / PYTHON)) as z:
        python = {"Python-LICENSE.txt" if name == "LICENSE.txt" else name for name in z.namelist()}
    return python | {"qjs.exe", "cacert.pem", "yt-dlp.zip", "QuickJS-ng-LICENSE.txt", "yt-dlp-LICENSE.txt",
                     "EJS-NOTICE.txt", "extract.py", "NOTICE.txt", *(Path(name).name for name in OWN)}


def install(runtime):
    """Everything lives in one folder beside the services; nothing is added to PATH or the registry."""
    prepare()
    target = safe(Path(runtime) / FOLDER)
    target.mkdir()
    with zipfile.ZipFile(CACHE / PYTHON) as z:
        for item in z.infolist():
            if Path(item.filename).name != item.filename:
                raise ValueError("Review the Python package layout")
            (target / ("Python-LICENSE.txt" if item.filename == "LICENSE.txt" else item.filename)).write_bytes(z.read(item))
    for name, source in {"qjs.exe": CACHE / QUICKJS, "cacert.pem": CACHE / ROOTS, "yt-dlp.zip": CACHE / BUNDLE,
                         "QuickJS-ng-LICENSE.txt": CACHE / LICENSE, "yt-dlp-LICENSE.txt": SHARED / "LICENSE.yt-dlp",
                         "EJS-NOTICE.txt": SHARED / "NOTICE.ejs.txt", "extract.py": ROOT / EXTRACT,
                         **{Path(name).name: ROOT / name for name in OWN}}.items():
        shutil.copyfile(safe(source), target / name)
    (target / "NOTICE.txt").write_text(NOTICE + "".join("%s  %s\n" % (d, n) for n, (d, _) in PINS.items()), encoding="utf8")
    if {p.name for p in target.iterdir()} != names():
        raise ValueError("Unexpected web video files")
    print("PCVR web video", YTDLP["version"], sum(p.stat().st_size for p in target.iterdir()) // 1024 ** 2, "MB")


if __name__ == "__main__":
    if sys.argv[1:] == ["--download"]:
        prepare(True)
    elif len(sys.argv) == 3 and sys.argv[1] == "--stage":
        stage = safe(Path(sys.argv[2]).resolve())
        if stage.parent != ROOT / "build/pcvr" or not (stage / "inference").is_dir():
            raise SystemExit("Expected a PCVR test stage")
        install(stage / "inference")
    else:
        raise SystemExit("web_video.py --download | --stage build/pcvr/<stage>")
