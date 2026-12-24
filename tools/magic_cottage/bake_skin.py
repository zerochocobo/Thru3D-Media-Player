"""Build, light, pack and render one skin of the attic.

    python tools/magic_cottage/bake_skin.py <name>            everything, from the model up
    python tools/magic_cottage/bake_skin.py <name> --retone   keep the baked light; only the
                                                              json's colours, kinds and exposure changed
    python tools/magic_cottage/bake_skin.py <name> --render   only render again (view shader changed)
    python tools/magic_cottage/bake_skin.py <name> --repack   rebuild the landscape over a baked interior
    python tools/magic_cottage/bake_skin.py <name> --publish  put the baked skin into the player
    python tools/magic_cottage/bake_skin.py --publish <name> ...   publish several with a single import

A skin is tools/magic_cottage/skins/<name>.py (Blender builder), <name>.json (surfaces and light),
optionally <name>_textures.py, and app/godot/environments/magic_cottage/views/<name>.gdshader.
Everything it makes goes to build/magic-cottage-design/skins/<name>/; look at sheet.jpg there.
Publishing writes app/godot/environments/magic_cottage/skins/<name>/ (the packed room, its textures
at 512 px, a picture for the menu and the crystal ball) and renews skins/catalog.gd from titles.json.
"""
import json
import os
import shutil
import subprocess
import sys
from pathlib import Path

from PIL import Image

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
MASTER = HERE / "source/coastal-hall.blend"
VIEWS = ["front", "front-left", "front-right", "left", "right", "up", "hearth", "pot", "behind"]


def run(args, log, env=None):
    with open(log, "w", encoding="utf-8", errors="replace") as out:
        code = subprocess.run([str(a) for a in args], cwd=ROOT, stdout=out, stderr=subprocess.STDOUT, env=env).returncode
    text = Path(log).read_text(encoding="utf-8", errors="replace")
    for line in text.splitlines():
        if line.startswith(("SKIN ", "WORKSHOP ", "FAIL")) or "SHADER ERROR" in line or "SCRIPT ERROR" in line or "Traceback" in line:
            print(line[:300])
    bad = code != 0 or "SHADER ERROR" in text or "SCRIPT ERROR" in text
    if bad:
        print("\n".join(text.splitlines()[-25:]))
        raise SystemExit("%s failed (exit %d), see %s" % (Path(args[0]).name, code, log))


IMPORT = """[remap]

importer="texture"
type="CompressedTexture2D"

[deps]

source_file="%s"

[params]

compress/mode=%d
mipmaps/generate=true
"""


def stage_skin(name, out, spec, project):
    home = "res://environments/magic_cottage/skins/"
    dest = project / "environments/magic_cottage/skins" / name
    dest.mkdir(parents=True, exist_ok=True)
    skin = json.loads(spec.read_text(encoding="utf-8"))
    for slot, file in skin.get("textures", {}).items():
        with Image.open(out / file) as picture:
            picture.convert("RGB").resize((512, 512), Image.Resampling.LANCZOS).save(dest / file, quality=88)
        sidecar = dest / (file + ".import")
        if not sidecar.exists():
            sidecar.write_text(IMPORT % (home + name + "/" + file, 2), encoding="utf-8")
        skin["textures"][slot] = home + name + "/" + file
    with Image.open(out / "render/front.png") as shot:
        side = shot.height
        shot.convert("RGB").crop(((shot.width - side) // 2, 0, (shot.width + side) // 2, side)).resize((256, 256), Image.Resampling.LANCZOS).save(dest / "preview.jpg", quality=86)
    if not (dest / "preview.jpg.import").exists():
        (dest / "preview.jpg.import").write_text(IMPORT % (home + name + "/preview.jpg", 0), encoding="utf-8")
    staged = out / "published.json"
    staged.write_text(json.dumps(skin), encoding="utf-8")
    return home + name + "/room.res"


def publish(names, godot, project):
    titles = json.loads((HERE / "skins/titles.json").read_text(encoding="utf-8"))
    base = ROOT / "build/magic-cottage-design/skins"
    for name in names:
        if name not in titles or not (base / name / "workshop.glb").is_file() or not (base / name / "render/front.png").is_file():
            raise SystemExit(f"Build and review {name} before publishing")
    staged = [(base / name, stage_skin(name, base / name, HERE / "skins" / (name + ".json"), project)) for name in names]
    run([godot, "--headless", "--xr-mode", "off", "--path", project, "--import"], staged[0][0] / "import.log")
    for out, destination in staged:
        run([godot, "--headless", "--xr-mode", "off", "--path", project, "--script", HERE / "pack_workshop.gd", "--",
             (out / "workshop.glb").as_posix(), destination, (out / "published.json").as_posix()], out / "publish.log")
        print("SKIN PUBLISHED", destination)
    lines = ["## The attic's skins, in menu order. Written by tools/magic_cottage/bake_skin.py --publish", "## from tools/magic_cottage/skins/titles.json and each skin's json; do not edit by hand.", "const SKINS := {"]
    for each, names in titles.items():
        folder = project / "environments/magic_cottage/skins" / each
        if not (folder / "room.res").exists():
            continue
        other = json.loads((HERE / "skins" / (each + ".json")).read_text(encoding="utf-8"))
        entry = {"view": other["view"], "targets": other.get("targets", ["Jug", "Plant"]),
                 "titles": {{"zh-CN": "zh", "zh-TW": "zh_Hant"}.get(tag, tag): title for tag, title in names.items()}}
        lines.append(chr(9) + "%s: %s," % (json.dumps(each), json.dumps(entry, ensure_ascii=False)))
    lines.append("}")
    (project / "environments/magic_cottage/skins/catalog.gd").write_text(chr(10).join(lines) + chr(10), encoding="utf-8")


def main():
    godot = shutil.which("godot_console") or shutil.which("godot")
    project = ROOT / "app/godot"
    name = sys.argv[1]
    if name == "attic":
        raise SystemExit("Build the default attic with bake_workshop.py")
    if name == "--publish" and len(sys.argv) > 2:
        return publish(sys.argv[2:], godot, project)
    mode = sys.argv[2] if len(sys.argv) > 2 else ""
    out = ROOT / "build/magic-cottage-design/skins" / name
    out.mkdir(parents=True, exist_ok=True)
    spec = HERE / "skins" / (name + ".json")
    if mode == "--publish":
        return publish([name], godot, project)
    if mode == "":
        textures = HERE / "skins" / (name + "_textures.py")
        if textures.exists():
            run([sys.executable, textures], out / "textures.log")
        run(["blender", "--background", MASTER, "--threads", "8", "--python-exit-code", "1", "--python", HERE / "skins" / (name + ".py")], out / "build.log")
    if mode not in ("--render", "--repack"):
        source = out / ("baked-light.blend" if mode == "--retone" else "hall.blend")
        run(["blender", "--background", source, "--threads", "8", "--python-exit-code", "1", "--python", HERE / "export_workshop.py"],
            out / "export.log", dict(os.environ, COTTAGE_SKIN=str(spec)))
    if mode != "--render":
        run([godot, "--headless", "--xr-mode", "off", "--path", project, "--script", HERE / "pack_workshop.gd", "--",
             (out / "workshop.glb").as_posix(), (out / "workshop.res").as_posix(), spec.as_posix()], out / "pack.log")
    run([godot, "--xr-mode", "off", "--rendering-method", "gl_compatibility", "--minimized", "--audio-driver", "Dummy",
         "--path", project, "--script", HERE / "render_skins.gd", "--",
         (out / "render").as_posix(), spec.as_posix(), (out / "workshop.res").as_posix()], out / "render.log")
    w, h, gap = 640, 360, 6
    sheet = Image.new("RGB", (3 * (w + gap) - gap, 3 * (h + gap) - gap), (12, 12, 14))
    for i, view in enumerate(VIEWS):
        with Image.open(out / "render" / (view + ".png")) as shot:
            sheet.paste(shot.convert("RGB").resize((w, h), Image.Resampling.LANCZOS), ((i % 3) * (w + gap), (i // 3) * (h + gap)))
    sheet.save(out / "sheet.jpg", quality=88)
    print("SKIN SHEET", out / "sheet.jpg", "(rows: front, front-left, front-right / left, right, up / hearth corner, planter, behind)")


if __name__ == "__main__":
    main()
