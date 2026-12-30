"""Prepare pinned LAN Remote Play dependencies. Requires git, protoc and Python protobuf."""
from pathlib import Path
import subprocess
import sys
import runpy
from google.protobuf import reflection, message_factory

ROOT = Path(__file__).resolve().parents[2] / "build/ps5"
SOURCES = {
    "core": ("chiaki-ng/chiaki-ng", "ece198419c0d83196ecd6362fa8194d44a731660"),
    "jerasure": ("ceph/jerasure", "de1739cc8483696506829b52e7fda4f6bb195e6a"),
    "gf": ("ceph/gf-complete", "a6862d10c9db467148f20eef2c6445ac9afd94d8"),
    "nanopb": ("nanopb/nanopb", "afc499f9a410fc9bbf6c9c48cdd8d8b199d49eb4"),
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
        git(ROOT / "core", "show", SOURCES["core"][1] + ":scripts/psn-account-id.py"), cwd=ROOT / "core")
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
    proto = ROOT / "core/lib/protobuf"
    generator = ROOT / "nanopb/generator/nanopb_generator.py"
    subprocess.run(["protoc", f"-I{proto}", "-otakion.pb", "takion.proto"], cwd=ROOT, check=True)
    if not hasattr(reflection, "MakeClass"):
        reflection.MakeClass = message_factory.GetMessageClass
    sys.path.insert(0, str(generator.parent))
    sys.argv = [str(generator), "-D", str(ROOT), str(ROOT / "takion.pb")]
    runpy.run_path(str(generator), run_name="__main__")
    # Opus exports its flat include directory. Chiaki uses the installed layout.
    include = ROOT / "opus"
    include.mkdir(exist_ok=True)
    (include / "opus.h").write_text("#include <opus.h>\n", encoding="ascii")


if __name__ == "__main__":
    prepare()
