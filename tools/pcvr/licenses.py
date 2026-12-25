"""The components the Windows package really carries, for the licence page in About.

app/pcvr/licenses.json sorts every entry of the shared list into used and not used here, so a new one stops the
build until somebody has looked at it, and adds what only Windows has.
"""
from fnmatch import fnmatchcase
import json
import sys
import zipfile

from isolation import ROOT, safe, git

SHARED = "app/godot/i18n/licenses.json"
OWN = "app/pcvr/licenses.json"
NOTICE = "Thru3D-Notices.zip"


def reader(revision=None):
    if revision:
        return lambda name: git("show", revision + ":" + name)
    return lambda name: safe(ROOT / name).read_bytes()


def rows(read):
    shared = {entry["id"]: entry for entry in json.loads(read(SHARED).decode("utf-8-sig"))}
    own = json.loads(read(OWN).decode("utf-8-sig"))
    used, absent = own["shared"], own["absent"]
    if sorted(used + absent) != sorted(shared):
        raise ValueError("Review app/pcvr/licenses.json: " + repr(sorted(set(used + absent) ^ set(shared))))
    result = list(own["own"])
    for name in used:
        entry = dict(shared[name])
        assets = entry.pop("assets", [])
        result.append(dict(entry, files=[NOTICE + "/" + name + ".txt"] if assets else []))
    if len({entry["id"] for entry in result}) != len(result):
        raise ValueError("Repeated licence entry")
    return result


def listing(read):
    return (json.dumps(rows(read), ensure_ascii=False, indent=1) + "\n").encode("utf-8")


def build(dest, read):
    """The texts that have no file of their own in the package."""
    shared = json.loads(read(SHARED).decode("utf-8-sig"))
    used = json.loads(read(OWN).decode("utf-8-sig"))["shared"]
    with zipfile.ZipFile(safe(dest / NOTICE), "x", zipfile.ZIP_DEFLATED) as archive:
        for entry in shared:
            if entry["id"] in used and entry.get("assets"):
                texts = [read("third_party/" + name).decode("utf-8-sig").strip() for name in entry["assets"]]
                if not all(texts):
                    raise ValueError("Empty notice for " + entry["id"])
                info = zipfile.ZipInfo(entry["id"] + ".txt", (2026, 1, 1, 0, 0, 0))
                info.compress_type = zipfile.ZIP_DEFLATED
                archive.writestr(info, "\n\n".join(texts) + "\n")


def verify(folder, read):
    """Every text the page refers to is in the package. The player skips .json and .patch in whole archives."""
    for entry in rows(read):
        for name in entry["files"]:
            archive, found, member = name.partition(".zip")
            if not found:
                texts = [safe(folder / name).read_bytes()]
            else:
                with zipfile.ZipFile(safe(folder / (archive + ".zip"))) as z:
                    texts = [z.read(item) for item in z.namelist() if not item.endswith(("/", ".json", ".patch"))
                             and (not member or fnmatchcase(item, member[1:]))]
            if not texts or not all(text.strip() for text in texts):
                raise ValueError("Missing notice " + entry["id"] + ": " + name)
            for text in texts:
                text.decode("utf-8-sig")


if __name__ == "__main__":
    target = safe(sys.argv[1])
    (target / NOTICE).unlink(missing_ok=True) # of a test stage
    build(target, reader())
