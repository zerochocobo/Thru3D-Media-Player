"""List what an APK's size is made of, and say so when it grows past the budget.

python -B tools/report_apk_size.py <apk> [--budget MB]
Only reports: it never fails a build. 1 MB = 1,000,000 bytes, as packed.
"""
import argparse
import zipfile

# The Meta store refuses an APK of 1 GB (VRC Quest Packaging 5); Debug packages are about 40 MB larger.
BUDGET = 900
GROUPS = (
    ("listening models", ("assets/listening/",)),
    ("narration models", ("assets/narration/",)),
    ("depth models", ("assets/depth-mnn/",)),
    ("portrait models", ("assets/rvm-mnn/",)),
    ("comic reading", ("assets/comic-ocr/", "assets/comic/")),
    ("native libraries", ("lib/",)),
    ("textures", (".etc2.ctex", ".ctex", ".res")),
    ("audio", (".oggvorbisstr", ".sample", ".mp3str")),
    ("dex", (".dex",)),
)


def group(name):
    for title, marks in GROUPS:
        if any(name.startswith(mark) if mark.endswith("/") else name.endswith(mark) for mark in marks):
            return title
    return "other"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("apk")
    parser.add_argument("--budget", type=float, default=BUDGET)
    args = parser.parse_args()
    sizes = {}
    with zipfile.ZipFile(args.apk) as archive:
        for item in archive.infolist():
            title = group(item.filename)
            sizes[title] = sizes.get(title, 0) + item.compress_size
    total = sum(sizes.values()) / 1e6
    for title, size in sorted(sizes.items(), key=lambda row: -row[1]):
        print(f"{size / 1e6:8.1f} MB  {title}")
    print(f"{total:8.1f} MB  total")
    if total > args.budget:
        print(f"Package size: {total:.0f} MB is past the {args.budget:.0f} MB budget. The Meta store refuses 1000 MB.")


if __name__ == "__main__":
    main()
