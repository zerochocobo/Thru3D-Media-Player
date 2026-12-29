# External scene and experience resources

This is a source release. The 0.20.7 source omits production gallery and diagnostic upload endpoints. The earlier mixed-generation release retains its [0.19.7 source correspondence](source-snapshots/0.19.7.json). Full APK reproduction also needs separately supplied licensed assets, models, native dependencies and signing configuration.

The deep-sea vista needs the matching canyon, focus, room and surface textures. Beach fireworks use separate sound effects. The public tree contains the scene scripts and shaders. Supply licensed assets and imports locally for packaging.

## Wizard’s Attic

Scripts/shaders and tools/magic_cottage retain implementation and generation/packing code. Blender masters, packed meshes, textures and generated sounds are excluded. Build tools reuse separately supplied beach textures. Build output belongs in build/; modeling studies and design renders are not distributed. Supply matching licensed model/texture/material inputs before using the packer.

## Offline experience folder

builtin_experience.gd reads res://data/experience.dat as a ZIP containing catalog.json and its media/thumbnail files. Each files record supplies size and sha256. Items provide id, kind, localized title, file, thumbnail and optional experience; book editions provide locale and file. Build a compatible archive from your own licensed sample media. The product archive, media-source originals, generation prompts, photos, videos and sample books are excluded. Without a compatible archive the demo folder cannot be exercised as shipped. [Reading](BOOK_SOURCE.md) and regular media-source code remain public.

## Additional required paths excluded in 0.19.0

Earlier requirements in [MODELS.md](MODELS.md) still apply. Supply these payloads separately:

- `res://environments/magic_cottage/apparition_props.res`
- `res://environments/magic_cottage/coverlet.jpg`
- `res://environments/magic_cottage/flora/species-00.res`
- `res://environments/magic_cottage/flora/species-01.res`
- `res://environments/magic_cottage/flora/species-02.res`
- `res://environments/magic_cottage/flora/species-03.res`
- `res://environments/magic_cottage/flora/species-04.res`
- `res://environments/magic_cottage/flora/species-05.res`
- `res://environments/magic_cottage/flora/species-06.res`
- `res://environments/magic_cottage/flora/species-07.res`
- `res://environments/magic_cottage/flora/species-08.res`
- `res://environments/magic_cottage/flora/species-09.res`
- `res://environments/magic_cottage/ingredients.png`
- `res://environments/magic_cottage/sounds/attune.wav`
- `res://environments/magic_cottage/sounds/aurora.wav`
- `res://environments/magic_cottage/sounds/backward.wav`
- `res://environments/magic_cottage/sounds/bat_wing.wav`
- `res://environments/magic_cottage/sounds/brew_fail.wav`
- `res://environments/magic_cottage/sounds/bronze_bell.wav`
- `res://environments/magic_cottage/sounds/coffer.wav`
- `res://environments/magic_cottage/sounds/collapse.wav`
- `res://environments/magic_cottage/sounds/escaped.wav`
- `res://environments/magic_cottage/sounds/fire_air.wav`
- `res://environments/magic_cottage/sounds/fire_cast.wav`
- `res://environments/magic_cottage/sounds/fire_impact.wav`
- `res://environments/magic_cottage/sounds/forked_thunder.wav`
- `res://environments/magic_cottage/sounds/frost.wav`
- `res://environments/magic_cottage/sounds/gate_link.wav`
- `res://environments/magic_cottage/sounds/gate_open.wav`
- `res://environments/magic_cottage/sounds/ice_bloom.wav`
- `res://environments/magic_cottage/sounds/ingredient.wav`
- `res://environments/magic_cottage/sounds/ivy.wav`
- `res://environments/magic_cottage/sounds/koi_call.wav`
- `res://environments/magic_cottage/sounds/koi_swim.wav`
- `res://environments/magic_cottage/sounds/lanterns.wav`
- `res://environments/magic_cottage/sounds/meteors.wav`
- `res://environments/magic_cottage/sounds/moon_cast.wav`
- `res://environments/magic_cottage/sounds/moon_return.wav`
- `res://environments/magic_cottage/sounds/moths.wav`
- `res://environments/magic_cottage/sounds/page_vortex.wav`
- `res://environments/magic_cottage/sounds/pour.wav`
- `res://environments/magic_cottage/sounds/raven_wing.wav`
- `res://environments/magic_cottage/sounds/repelled.wav`
- `res://environments/magic_cottage/sounds/rose_bloom.wav`
- `res://environments/magic_cottage/sounds/scarab_wing.wav`
- `res://environments/magic_cottage/sounds/star_ink.wav`
- `res://environments/magic_cottage/sounds/ward_lost.wav`
- `res://environments/magic_cottage/sounds/ward_win.wav`
- `res://environments/magic_cottage/sounds/watcher.wav`
- `res://environments/magic_cottage/sounds/weightless.wav`
- `res://environments/magic_cottage/sounds/window_open.wav`
- `res://environments/magic_cottage/spell_surfaces.res`
- `res://environments/magic_cottage/star-atlas.jpg`
- `res://environments/magic_cottage/wall_ivy.res`
- `res://environments/magic_cottage/workshop.res`
- `res://data/experience.dat`

## 0.19.1 wand payloads

Supply `res://assets/wands/wands.res` and `res://assets/wands/wands.png` separately. Public tools/wands/build_wands.py and pack_wands.gd retain the generation/packing source; Blender masters, mesh libraries and the material atlas are excluded. Five small menu pictures are runtime UI previews, separate from the full model/texture payload.

## 0.19.4 attic-style payloads

Supply the eleven catalogued styles under `res://environments/magic_cottage/skins/<style>/`: each needs `room.res`, its material JPG files and `preview.jpg`, with matching Godot imports. These 67 additional room, texture and preview files are excluded. The catalog, view shaders and procedural Blender/packing recipes are included. See [scenery preparation](SCENERY.md) for the build entry point, separately supplied master/texture requirements and CJK font selection. Imported personal models, pictures, layouts and source collections remain private runtime data.

## Optional Debug WebRTC

The source-only co-watch scaffold additionally lists three separately supplied Debug dependencies (two native libraries and their descriptor). They are optional for this Release snapshot, not substitutes for model/scene inputs. Exact input hashes and the source/data boundary are described in [optional Debug dependencies](OPTIONAL_DEBUG_ROOMS.md).

## 0.19.16 Christmas Cabin and attic updates

The text scene, runtime scripts, shaders and procedural build tools are included. Supply the following under `res://environments/christmas_cabin/` with matching Godot imports.

- Meshes and gifts use `interior.res`, `christmas_tree.res`, `christmas_wreath.res`, `christmas_stockings.res`, `stocking_rack.res`, `xmas_garlands.res` and `gifts.scn`.
- Textures and previews use `christmas_wrap.png`, `fir_boughs.png`, `hearth.webp`, `timber.webp`, `winter_view.webp`, `winter_village.webp`, `wool_runner.webp` and `preview.jpg`. The cabin also reuses the snow cabin’s oak, rock and fabric textures.
- Music uses `carol.ogg`. The updated tree house also requires `res://environments/magic_cottage/skins/tree_house/flax.jpg`.

The walnut TV cabinet reuses `res://environments/grand_cinema/cinema_wood_walnut.jpg` from the cinema. Supply the matching texture and Godot import separately. The small screen-style thumbnails and tuner markings are included with the UI source. Full scene payloads and production gallery endpoints are excluded.

## 0.19.17 beach, attic and downloads

Supply the following resources under `app/godot/environments/` before importing a full project into Godot.

- Private Beach uses `beach_v3/breaker.res`, `grove.res`, `hills.res`, `sand_sole144.res`, `sand_sole192.res`, `sand_wind.res` and `shore_models.res` in the same directory. The shared shaders in `layered_beach/` ship with the source.
- Wizard’s Attic uses 66 Ogg clips in `magic_cottage/ambience/` and the relief texture at `magic_cottage/vistas/relief.png`. See the [audio generator](../tools/magic_cottage/build_ambience.py) and [texture generator](../tools/magic_cottage/build_landscape_detail.py) for the required inputs.

Scene and [portrait model](MODELS.md) hosts and the diagnostic upload address are empty in this source distribution. About hides development builds until a distributor sets the four links in `development_shares` in `library_menu.gd` (`google`, `mobile`, `baidu` and `quark`). The optional `access_code` is visible to users and must be safe to publish. Tests use reserved example domains.

## 0.19.19 cinema and attic resources

Prepare the [cinema halls](EXPERIMENTAL_CINEMA.md) before Godot import. Supply the generated GLBs, manifests and lighting maps under the corresponding hall directories in app/godot/environments/, the shared grille texture in cinema_materials/ and the covers in app/godot/backgrounds/previews/halls/. The 66 attic clips include 15 additions for this release. Neither the generated scenes nor the audio recordings are bundled here.

## Lighting for imported GLB and FBX models

Generate the neutral studio light locally before running the shared project. From the repository root in PowerShell, use Python with NumPy and the Godot executable on your PATH.

```powershell
python tools/scene_import/build_studio_light.py build/scene_import/studio
New-Item -ItemType Directory -Force app/godot/environments/model_light | Out-Null
godot --headless --path app/godot --xr-mode off --script "$PWD/tools/scene_import/pack_studio_light.gd" -- "$PWD/build/scene_import/studio"
```

The packer writes `app/godot/environments/model_light/studio.res`. Keep this generated resource in your local build copy.

## Santorini Terrace

The default terrace uses `app/godot/environments/aegean_terrace/assets.tres` and its companion meshes, textures, preview and audio. Supply this matching resource set separately before building the full scene. The repository includes the scripts, shaders and [source credits](../third_party/player-licenses/aegean-terrace.txt).
