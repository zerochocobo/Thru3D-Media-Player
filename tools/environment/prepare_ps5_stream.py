"""Prepare pinned LAN Remote Play dependencies. Requires git, protoc and Python protobuf."""
from pathlib import Path
import subprocess
import sys
import runpy
from google.protobuf import reflection, message_factory

ROOT = Path(__file__).resolve().parents[2] / "build/ps5"
# The folder carries the version: another build of an older checkout keeps its own sources.
# native/ps5-stream/CMakeLists.txt names the same one.
CORE = "core-1.10.1"
NANOPB = "nanopb-1.10.1"
SOURCES = {
    CORE: ("chiaki-ng/chiaki-ng", "f30da0aaeb96fc0026cc03683153f682352e7d7c"),
    "jerasure": ("ceph/jerasure", "de1739cc8483696506829b52e7fda4f6bb195e6a"),
    "gf": ("ceph/gf-complete", "a6862d10c9db467148f20eef2c6445ac9afd94d8"),
    NANOPB: ("nanopb/nanopb", "160d4f09e5fabb2b66aa2dea32d4f38ace2c4b3f"),
}


def git(dest, *args):
    # Another account's tool may have created these folders. Trust exactly the one in use,
    # for this command only: the pinned revision is checked below.
    return ["git", "-c", "safe.directory=" + dest.as_posix(), *args]


def prepare():
    ROOT.mkdir(parents=True, exist_ok=True)
    for name, (repo, revision) in SOURCES.items():
        dest = ROOT / name
        dest.mkdir(exist_ok=True)
        if not (dest / ".git").exists():
            subprocess.run(git(dest, "init"), cwd=dest, check=True)
        head = subprocess.run(git(dest, "rev-parse", "--verify", "HEAD"), cwd=dest,
                              capture_output=True, text=True)
        if head.stdout.strip() != revision:
            subprocess.run(git(dest, "fetch", "--depth=1", f"https://github.com/{repo}.git", revision),
                           cwd=dest, check=True)
            subprocess.run(git(dest, "checkout", "--detach", revision), cwd=dest, check=True)
    # Reuse the public Remote Play client configuration of the pinned chiaki-ng
    # account-ID helper. Never execute the downloaded Python script.
    import ast
    import json
    script = subprocess.check_output(
        git(ROOT / CORE, "show", SOURCES[CORE][1] + ":scripts/psn-account-id.py"), cwd=ROOT / CORE)
    config = {node.targets[0].id: ast.literal_eval(node.value) for node in ast.parse(script).body
              if isinstance(node, ast.Assign) and isinstance(node.targets[0], ast.Name)
              and node.targets[0].id in ("CLIENT_ID", "CLIENT_SECRET")}
    generated = ROOT / "login"
    generated.mkdir(exist_ok=True)
    (generated / "ChiakiClient.kt").write_text(
        "// Generated from chiaki-ng/scripts/psn-account-id.py (AGPL-3.0).\n"
        "package org.vrpassthroughplayer.plugin\n"
        "internal object ChiakiClient {\n"
        + "".join(f"    const val {key} = {json.dumps(config[key])}\n" for key in ("CLIENT_ID", "CLIENT_SECRET"))
        + "}\n", encoding="utf-8")
    proto = ROOT / CORE / "lib/protobuf"
    messages = ROOT / "proto-1.10.1"
    messages.mkdir(exist_ok=True)
    generator = ROOT / NANOPB / "generator/nanopb_generator.py"
    subprocess.run(["protoc", f"-I{proto}", "-otakion.pb", "takion.proto"], cwd=messages, check=True)
    if not hasattr(reflection, "MakeClass"):
        reflection.MakeClass = message_factory.GetMessageClass
    sys.path.insert(0, str(generator.parent))
    sys.argv = [str(generator), "-D", str(messages), str(messages / "takion.pb")]
    runpy.run_path(str(generator), run_name="__main__")
    # Opus exports its flat include directory. Chiaki uses the installed layout.
    include = ROOT / "opus"
    include.mkdir(exist_ok=True)
    (include / "opus.h").write_text("#include <opus.h>\n", encoding="ascii")


if __name__ == "__main__":
    prepare()
