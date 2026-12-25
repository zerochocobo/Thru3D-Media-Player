"""Apply the Windows staging rewrites to the standalone scripts in memory. Writes nothing.

Run after editing app/godot/scripts. A rewrite whose original text is gone stops
here with the script and the missing text, instead of in the next Windows build.
Rewrites done with a plain replace do not raise: for a script listed below,
read its part of flat.py as well.
"""
import argparse
from pathlib import Path
import sys

from isolation import ROOT, PROJECT, git
from flat import coordinates_shader, portable_script, web_page_shader


def rewritten():
    result = {}
    for path in sorted((ROOT / PROJECT / "scripts").rglob("*.gd")):
        name = path.relative_to(ROOT / PROJECT).as_posix()
        text = path.read_text(encoding="utf-8-sig").replace("\r\n", "\n")
        try:
            if portable_script(name, text) != text:
                result[name] = ""
        except (ValueError, LookupError) as error:
            result[name] = str(error) or type(error).__name__
    return result


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--list", action="store_true", help="print every script the Windows build rewrites")
    parser.add_argument("--base", default="HEAD", help="name the rewritten scripts changed since this commit")
    args = parser.parse_args()
    scripts = rewritten()
    # Both streamed desktops and WebView2 depend on this additional staging rewrite.
    for page, rewrite in (("shaders/web_browser_page.gdshader", web_page_shader),
                          ("shaders/video_coordinates.gdshaderinc", coordinates_shader)):
        try:
            rewrite((ROOT / PROJECT / page).read_text(encoding="utf-8-sig"))
        except (ValueError, LookupError) as error:
            print("BROKEN", page, "|", error)
            sys.exit(1)
    if args.list:
        print("\n".join(scripts))
    failed = {name: reason for name, reason in scripts.items() if reason}
    for name, reason in failed.items():
        print("BROKEN", name, "|", reason)
    changed = git("diff", "--name-only", "-z", args.base, "--", PROJECT + "scripts").decode().split("\0")
    touched = [name[len(PROJECT):] for name in changed if name[len(PROJECT):] in scripts]
    for name in touched:
        print("REVIEW", name, "| changed since", args.base, "and rewritten by tools/pcvr/flat.py")
    print(len(scripts), "scripts rewritten for Windows,", len(failed), "broken,", len(touched), "to review")
    sys.exit(1 if failed else 0)
