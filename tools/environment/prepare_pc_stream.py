"""Restore the unmodified official GameStream client core and decoder dependencies."""
import hashlib
import shutil
import tarfile
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
CACHE = ROOT / "tmp/pc-downloads"
BUILD = ROOT / "build/pc-stream"
# ENet and nanors must match the gitlinks in this exact revision of moonlight-common-c.
SOURCES = [
    ("core", "moonlight-stream/moonlight-common-c", "97dd7dd7e84e733e4e8e618ccaef98a501f8e96c", "08643f48690bcd4f90f1c00864e089bc1171da26b5a45a6bb4ac428adee4a0d0"),
    ("enet", "cgutman/enet", "dc2b340ad5014bdda041b331a118410569475e04", "17b1fef4fd1f0d391fc44a4b88bedcf029fb0278e0f98cb8223d13f5b6f31a85"),
    ("nanors", "sleepybishop/nanors", "5438d0e7a3740edd3986b3d844a0988113bfa228", "401a2d9b4547608cf4bf627077ee954d05cc1dade593c1b673845413309e4a00"),
    ("expat", "libexpat/libexpat", "a76b1174c1ea52abb639a4c69d52b630a8a106a2", "88b8d8f48af53cb7f5b6bb5cf40d8e418f68e91246893a0510f71b76163b40d6"),
    ("opus", "xiph/opus", "22244de5a79bd1d6d623c32e72bf1954b56235be", "3267aa969b2b26542417f57819a5bc25d5079355300307dd2dddc7c704aed418"),
]


def prepare(name, repo, rev, sha):
    dest = BUILD / ("core" if name in ("enet", "nanors") else "") / name
    marker = dest / ".source-sha256"
    if marker.is_file() and marker.read_text() == sha:
        return
    CACHE.mkdir(exist_ok=True, parents=True)
    archive = CACHE / (name + ".tar.gz")
    if not archive.exists() or hashlib.sha256(archive.read_bytes()).hexdigest() != sha:
        with urllib.request.urlopen(f"https://codeload.github.com/{repo}/tar.gz/{rev}", timeout=90) as src, archive.open("wb") as out:
            shutil.copyfileobj(src, out)
    if hashlib.sha256(archive.read_bytes()).hexdigest() != sha:
        raise ValueError(f"{repo}: unexpected source digest")
    with tarfile.open(archive) as tar:
        tar.extractall(BUILD / "unpack", filter="data")
    source = BUILD / "unpack" / f"{repo.split('/')[-1]}-{rev}"
    shutil.copytree(source, dest, dirs_exist_ok=True)
    marker.write_text(sha)


if __name__ == "__main__":
    for source in SOURCES:
        prepare(*source)
