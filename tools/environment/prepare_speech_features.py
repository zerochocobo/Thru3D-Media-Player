"""The sound features of both listening recognizers: kaldi-native-fbank and kissfft sources, pinned file by file in
third_party/speech-features/source.json and kept in tmp/speech-features (Android and PC builds compile them).

python -I -B tools/environment/prepare_speech_features.py
"""
import hashlib
import json
from pathlib import Path
import urllib.request

ROOT = Path(__file__).resolve().parents[2]
TARGET = ROOT / "tmp/speech-features"


def matches(path, sha):
    return path.is_file() and hashlib.sha256(path.read_bytes().replace(b"\r\n", b"\n")).hexdigest() == sha


def prepare(target=TARGET):
    pins = json.loads((ROOT / "third_party/speech-features/source.json").read_text(encoding="utf-8"))
    for name, sha in pins["files"].items():
        path = target / name
        if matches(path, sha):
            continue
        with urllib.request.urlopen(pins["base"] + name, timeout=90) as response:
            data = response.read().replace(b"\r\n", b"\n")
        if hashlib.sha256(data).hexdigest() != sha:
            raise ValueError("A speech feature source differs from its pin: " + name)
        path.parent.mkdir(parents=True, exist_ok=True)
        partial = path.with_name(path.name + ".partial")
        partial.write_bytes(data)
        partial.replace(path)
    return target


if __name__ == "__main__":
    prepare()
    print("Pinned speech feature sources verified.")
