# Scenery and private panoramas

0.16.5 provides a unified scenery picker for cinema, bundled panoramas, dark and passthrough choices. The shared library supports previews, batch import, rename/remove and progress. Global and image modes reference shared assets but save separate choices; image mode defaults independently and excludes the cinema. The image settings can use the current panorama as a background. Reading-mode scaffolding in source is not an exposed new background feature.

Imported originals, generated previews and content-addressed bindings live under the application's private background library, outside public Git. Removing a caller asset and changing a mode selection are distinct operations. The built-in previews are runtime UI assets, not personal imports or store promotion. Belfast/Morning/Milky Way previews derive from the attributed originals; the Milky Way derivative retains CC BY4.0 and ESO/S. Brunier credit. The cinema preview comes from the project environment; actual generated scene/texture payloads remain separately prepared.

统一入口可预览与管理场景，全局／图片共享素材但独立保存选择；私人导入、预览缓存及绑定数据不公开。图片不继承影院；0.19.0 起阅读模式开放，详见[阅读源码范围](BOOK_SOURCE.md)。内置缩略图保留原背景许可与署名。

## 0.17.2 scene controls and distribution boundary

Distributed builds include beach cinema, loungers/free movement, sun/moon and day/night interaction and nighttime handheld fireworks. Scenery sections use four columns and compact dividers; the add-panorama card follows custom backgrounds. Quest 3 observations do not certify Quest 2/PICO Neo3; lower tiers limit refresh rate and dynamic shadows. Runtime source and shaders are public, while private models, textures, scene bundle and generated audio remain separately supplied. All build types now require those assets and fail if missing; the former Debug exclusion is removed. See [model and scenery preparation](MODELS.md).

0.17.3 adds lower-cost Adreno6xx beach shader paths, darker low-tier nighttime water, lounger adjustments and Traditional Chinese/Japanese labels. Low-tier compositor video sampling defaults to unfiltered. These changes do not establish Quest2/PICONeo3 scene/AI acceptance; external scenery payloads remain required and excluded from public Git.

0.17.4 adds beach interaction/prop and shoreline/celestial source updates, corrected panel/controller ownership and shared inexpensive sky rendering. Raw scene/model/texture/audio payloads, celestial generated audio and tools/beach studies remain excluded. The public runtime integration is not a standalone licensed asset bundle or low-tier performance guarantee.

0.17.5 retains beach teleport/tabletop/foley/meteor runtime updates without exporting model/scene/texture/audio payloads or modeling fixtures. External resources remain mandatory for complete builds; no personal audio samples are included.

## User scene import since 0.17.9

My scenes lists panoramas and compatible imported GLB and Unity scene bundles in Debug and Release. Supported scenes can be explored with free movement and flying. The importer budgets geometry and textures, can compress eligible textures to ETC2 and can use the playing screen as a light source. Supply scene bundles and scenery assets separately.

从 0.17.9 起，Debug 与 Release 均可在「我的场景」管理全景、导入兼容的 GLB 或 Unity 场景包，并在支持的 3D 场景中移动和飞行。场景包和场景资源需另行准备。

## Additional scene formats in 0.17.11

Experimental scene import accepts supported FBX files with embedded textures and compatible Unity .ab bundles. The scene picker remembers its last directory. Scenes without a spawn marker can use the widest qualifying floor for the initial position.

## Imported scene controls in 0.17.12

An imported scene can remember an entry point. The stance row offers posture and movement choices. Scenes without a sky can use a panorama in the background. Imported scenes can dim during film playback and remain visible beneath overlaid menus.

## Scene Gallery and atmosphere in 0.18.0

The Scene Gallery verifies downloaded files against their catalog size and SHA-256. The catalog and preview images ship with the source. Public-source builds ship with an empty origin list. To use your own scene server, set the Scene Gallery sites to rows of host, port, TLS and folder, serving files that match the catalog. Existing local scene import is available through My scenes.

公开源码保留场景目录、预览与本地导入，默认下载源为空。自行提供与目录校验信息相符的文件和下载源后，可使用场景馆下载。

The 53 bundled previews are rendered views of adapted scenes. The catalog records each original title, creator and source link. Both the underlying scene assets and these adapted previews are offered under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). See the [scene catalog](../app/godot/scene_library/catalog.json).

The Scene menu offers six environment themes and optional screen mood light. Ambient sound uses the separately supplied audio listed in the build documentation. Screen mood light starts off for new settings. Room tint requires passthrough color-LUT support. Thanks to [@ghanshyamv1](https://github.com/ghanshyamv1) for the initial screen mood light implementation in [PR #9](https://github.com/zerochocobo/Thru3D-Media-Player/pull/9).

## 0.19.0 Wizard’s Attic

Wizard’s Attic (魔法阁楼 / 魔法閣樓 / 魔法使いの屋根裏; internal ID magic_cottage) was the default for new profiles from 0.19.0 through 0.19.15. Seated wand interactions include the Star Mirror, plants, potions and window defense. Runtime scripts/shaders and source build/test tools are included. Full meshes, textures, audio and Blender masters remain outside public Git; see [external resources](EXTERNAL_RESOURCES.md). Room lighting is baked; device-specific observations do not establish untested headset acceptance.

## 0.19.2 scene decoration

Caller-supplied models and images can decorate imported scenes, panoramas, black and passthrough backgrounds with persistent per-context layouts. Built-in 3D scenes remain excluded. Imported scenes initially offered per-scene 25% to 200% sizing; 0.19.4 replaces this with coarse/fine controls spanning 1/40×–40× and a reset button. See [SCENE_DECOR.md](SCENE_DECOR.md) for controls, input formats and budget limits.

## 0.19.4 alternate attic styles

Eleven alternate room styles retain the seat, screen, planter and jug while changing the room shell, furnishings, lighting and outdoor view. Cycle them with the crystal ball, return to the attic with the small orb, or select a remembered style in Scene Settings. Point at the planter and hold the trigger to inspect it, then release to return it. The runtime catalog, view shaders and procedural build recipes are public. Packed rooms, material textures, previews and Blender masters remain separately supplied; these source files do not supply the complete scene payload.

Build an individual style with `python tools/magic_cottage/bake_skin.py <name>` and publish prepared assets with its `--publish` option. Use Blender, Godot, Pillow/NumPy and the separately prepared attic master and texture sources; generated intermediates stay under build/. Choose your own licensed CJK font with COTTAGE_CJK_FONT when generating the Jiangnan study; font files and baked glyph meshes are not included in this public source. See [external resources](EXTERNAL_RESOURCES.md).

## 0.19.5 scene browsing

Scene Gallery adds five categories and six movie-themed recommendation lists; My Scenes offers favorites, personal tags, an untagged filter and batch tag edits. Eligible JPG/PNG/WebP panoramas up to 16K on the longest side can be imported on compatible devices. Enlarged screens in alternate attic styles adjust position and displayed size to fit the roof without changing the saved size preference. Full scenery/material payloads and personal libraries remain external; public Scene Gallery server origins remain empty.

## 0.19.16 Christmas Cabin and screen styles

New profiles start in Christmas Cabin. Browse built-in scenes by page and use the bottom-bar marker to jump to newly available scenes. Christmas Cabin prepares effects on entry and supports snow, music, movable presents and screen adjustments. Clocktower Observatory is the default of the 12 redesigned Wizard’s Attic rooms.

In the Scene menu, Screen style controls the edge treatment, cabinet, backdrop and ambient lighting. Four TV cabinets fit flat screens. Hide the browser toolbar to apply the style to a compatible page. Built-in rooms can restrict these options and provide their own lighting controls.

## Picture extension and decorations

The screen mood light can extend the picture beyond the edges of flat videos and browser pages. Glow and picture extension each have their own 0°–180° wrap setting. Imported Gaussian splat files in SPLAT, SPZ, SOG and PLY format can be placed as decorations. Spatial drawings can be saved as drafts, placed in the scene or exported as GLB files.
