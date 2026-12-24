"""Every language of the UI must say everything before a Release is built.

A text without a translation is shown in English, which is fine while developing: a Debug build
only lists what is missing. Also run with no arguments to see it.
"""
import argparse
import json
import sys
from pathlib import Path

I18N = Path(__file__).resolve().parents[1] / "app/godot/i18n"


def missing(folder=I18N):
    """Per language, the English texts another language has and it lacks."""
    ids = [entry["id"] for entry in json.loads((folder / "languages.json").read_text(encoding="utf-8"))["languages"]]
    texts = {}
    for name in ids:
        if name != "en":
            path = folder / "ui" / (name + ".json")
            texts[name] = json.loads(path.read_text(encoding="utf-8")) if path.is_file() else {}
    everything = list(dict.fromkeys(key for table in texts.values() for key in table))
    lacking = {name: [key for key in everything if not table.get(key)] for name, table in texts.items()}
    return len(everything), {name: keys for name, keys in lacking.items() if keys}


def main():
    sys.stdout.reconfigure(encoding="utf-8")
    parser = argparse.ArgumentParser()
    parser.add_argument("--build-type", choices=("Debug", "Release"), default="Debug")
    parser.add_argument("--folder", type=Path, default=I18N)
    options = parser.parse_args()
    total, lacking = missing(options.folder)
    for name, keys in lacking.items():
        print(f"UI texts missing in {name}: {len(keys)}")
        for key in keys[:20]:
            print("   " + json.dumps(key, ensure_ascii=False))
    if lacking and options.build_type == "Release":
        raise SystemExit("Translate the texts above in app/godot/i18n/ui before building a Release.")
    if not lacking:
        print(f"UI texts complete: {total} in every language.")


if __name__ == "__main__":
    main()
