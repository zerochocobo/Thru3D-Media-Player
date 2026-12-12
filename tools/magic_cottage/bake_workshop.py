"""Build and install the default attic. Keep the eleven skins' source hall intact.

--repack uses the previously exported glb. --retone uses the baked lighting.
--source also regenerates the shared source hall, charts, textiles and flora.
"""
import argparse
import os
from pathlib import Path
import shutil

from PIL import Image

from bake_skin import run

HERE=Path(__file__).resolve().parent
ROOT=HERE.parents[1]
OUT=ROOT/"build/magic-cottage-design"
RUNTIME=ROOT/"app/godot/environments/magic_cottage"
MASTER=HERE/"source/coastal-hall.blend"
ATTIC = OUT / "skins/attic"
SPEC = HERE / "skins/attic.json"


def rebuild_source():
    from star_charts import build
    from coverlet import textile
    build()
    textile()
    # The packer points the settle cloth at this imported copy (mipmapped, VRAM compressed).
    shutil.copyfile(OUT/"coverlet.jpg",RUNTIME/"coverlet.jpg")
    for name,source in [("rock","rock_boulder_dry_diff_2k.jpg"),("oak","wood_table_001_diff_2k.jpg")]:
        with Image.open(ROOT/"tools/beach/source/textures"/source) as im:
            im.resize((512,512),Image.Resampling.LANCZOS).save(OUT/(name+".jpg"),quality=86)
    run(["blender", "--background", "--factory-startup", "--threads", "8", "--python-exit-code", "1",
         "--python", HERE / "build_hall.py"], OUT / "build-source.log")
    shutil.copyfile(OUT/"great-hall.blend",MASTER)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group()
    for option in ("source", "retone", "repack"):
        mode.add_argument("--" + option, action="store_true")
    args = parser.parse_args()
    ATTIC.mkdir(parents=True, exist_ok=True)
    godot = shutil.which("godot_console") or shutil.which("godot")
    if not godot:
        raise SystemExit("Godot not found")
    engine = [godot, "--xr-mode", "off", "--path", ROOT / "app/godot", "--audio-driver", "Dummy"]

    def script(name, *extra, render=False):
        run([*engine, "--minimized" if render else "--headless", "--script", HERE / (name + ".gd"),
             "--quit-after", "600", "--", *extra], ATTIC / (name + ".log"))

    if args.source:
        rebuild_source()
    blender = ["--threads", "8", "--python-exit-code", "1", "--python"]
    if not args.repack:
        if not args.retone:
            run(["blender", "--background", MASTER, *blender, HERE / "skins/attic.py"], ATTIC / "build.log")
        source = ATTIC / ("baked-light.blend" if args.retone else "hall.blend")
        env = dict(os.environ, COTTAGE_SKIN=str(SPEC))
        env.setdefault("COTTAGE_BAKE_SAMPLES", "64")
        run(["blender", "--background", source, *blender, HERE / "export_workshop.py"], ATTIC / "export.log", env)
    candidate = ATTIC / "workshop.res"
    script("pack_workshop", (ATTIC / "workshop.glb").as_posix(), candidate.as_posix(), SPEC.as_posix())
    script("test_room_envelope", candidate.as_posix())
    shutil.copyfile(candidate, RUNTIME / candidate.name)
    script("bake_spell_surfaces")
    if args.source:
        script("bake_flora")
    script("bake_room_ivy")
    script("bake_apparition_props")
    script("render_attic", (ATTIC / "render").as_posix(), "--publish", render=True)
    run([*engine, "--headless", "--import"], ATTIC / "import.log")
    print("Attic installed. Review the views in", ATTIC / "render")

if __name__=="__main__":
    main()
