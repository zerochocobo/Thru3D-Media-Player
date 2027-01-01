# Third-party components

This directory retains upstream license texts, source locks, checksums and provenance. The application's overall GPL v3 choice does not replace these components' existing terms. See [licensing scope](../docs/LICENSING.md) for the component inventory and binary-release requirements.

- `openxr`: Khronos OpenXR headers used by the native compositor-layer bridge; their Apache-2.0 license text and upstream header notices are retained. Godot supplies the runtime loader.
- `mpv`: headers/provenance, exact source archives, library reference receipt and GPL/LGPL texts. The project's source-frame modification is in `native/mpv/patches`.
- `p115rsacipher`: original MIT notice and provenance for the Kotlin 115 RSA adaptation.
- `gradle`: wrapper Apache-2.0 license and notice.
- `polyhaven`: CC0 source and attribution for Belfast Sunset and the derived Morning Sky background; image notices, provenance and the conversion recipe accompany the source.
- `eso`: [The Milky Way panorama](https://www.eso.org/public/images/eso0932a/) (eso0932a), credited to **ESO/S. Brunier** under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). The unmodified 6000 x 3000 image is the third panorama in global and photo background settings. Its [notice](eso/NOTICE.txt), full license and provenance retain this separate image license; both selection panels and the About reader include the credit.
- `openlist`: AGPL-3.0 upstream license, Go/gomobile and dependency notices; the local Go adapter is in `cloud/openlist`, with the checksum-pinned build and source modification in `tools/environment/Prepare-OpenList.ps1`.

Godot, Godot OpenXR Vendors, MNN, ncnn and Maven dependencies are prepared externally. Keep their exact-version notices with redistributed outputs. The MNN fork is built from upstream 3.6.1 plus `tools/mnn/patch_mnn_vrpp.py`; models use their separately recorded licenses.

The repository includes only synthetic test media. Private human-video fixtures and model weights are excluded.

The CodeLibs JCIFS jar is staged by Gradle with unused HTTP/HTTPS NTLM adapters removed. Retained classes/resources keep upstream bytes and notices; SMB functions remain available. The combined binary OpenList obligations are recorded in the licensing scope above.

- edge264-mvc: pinned BSD-3-Clause decoder source recipe and license under third_party/edge264-mvc; player adapters are in native/mpv/mvc.
- libbluray and libudfread: pinned upstream source recipes and LGPL-2.1-or-later texts under third_party/bluray, linked through the FFmpeg source candidate.
- USB storage: checksum-pinned FatFs R0.16 (BSD-style) and NTFS-3G 2026.9.28 (GPL-2.0-or-later) source archives, plus the Apache-2.0 notice for the libaums-derived BOT/SCSI adaptation, under `third_party/usb`. The read-only adapters and native build configuration are in `native/usb` and the Android plugin.
- Thru3D CJK punctuation: renamed bracket-only subset of Noto Sans CJK SC 2.004 under SIL OFL-1.1; exact source/hash, rebuild script and notices accompany the font under app/godot/assets/fonts.

- Godot GDExtension C interface: unmodified compile-time header from Godot 4.5-stable, core/extension/gdextension_interface.h. The original MIT text is retained at native/xr-layer/gdextension/LICENSE.txt; the local OpenXR registration bridge uses the forward-compatible C ABI without godot-cpp.

- Default narration runtime source: ONNX Runtime and nlohmann/json (MIT), SentencePiece and MOSS runtime semantics (Apache-2.0), with bundled subcomponent notices in `third_party/narration`. Only source recipes, notices and metadata are included; no narration weights, preset codes or reference recordings.

- Built-in music and ambient recordings are excluded. Only their version-matched file metadata accompanies the player source; the project GPL license does not grant rights to excluded sound recordings. See `docs/AUDIO.md`.

- Optional experimental Windows desktop video: checksum-pinned FFmpegPlayer source/dependency recipes, local native patch and MIT/LGPL notices in `third_party/desktop-video`. No DLLs or archives are included; see `docs/EXPERIMENTAL_CINEMA.md` for build scope.

- Capture bridge compile-time FFmpeg headers: copied from the already pinned FFmpeg source, with local Android ARM64 public-header configuration, an adjacent per-header catalog and LGPL v2.1 text under `native/mpv/include/ffmpeg`. The runtime dependency and its separate license/source records are unchanged.

- Image decoders: checksum-pinned libtiff 4.7.2, libjpeg-turbo 3.1.2, OpenEXR 3.3.14, Imath 3.1.12 and libdeflate 1.24 source archives with their original notices under `tiff` and `openexr`. BSD-style, IJG and other included component terms remain applicable; see [image formats](../docs/IMAGE_FORMATS.md). No prebuilt image libraries are included.

- PICO controller fallback meshes: unmodified MIT WebXR Input Profiles assets, supplied separately using the pinned metadata and adjacent notice. MRTK3-derived hand joint interaction retains its notice in third_party/player-licenses/mrtk3.txt. CC0 cinema scan metadata and preparation recipes retain original asset provenance; raw scans, generated scenes and bakes are excluded.

- Silero VAD v6.2: original MIT notice and revision/hash-pinned model metadata in `third_party/narration`; no model weight or reference recording is included.

- Comic translation protocol reference: plainheart/bing-translate-api, pinned revision and original MIT notice under `third_party/bing-translate-api`. Runtime sessions are excluded. Adapted Godot sky coordinates retain `third_party/player-licenses/godot-sky.txt`. OCR payloads stay separate; see `docs/COMIC_READING.md`.

- Live subtitle recognition: Moonshine v0.1.5 source pin, C API header and full upstream LICENSE in `third_party/moonshine`; source runtime patch/preparation in `tools/moonshine` and `tools/environment`. Tiny Streaming en/ja/zh/de/es/ar metadata only, no weights or runtime binaries. Screen mirroring captions: modified TinyASR source (Apache-2.0) in `native/tinyasr`, notices and model pins in `third_party/tinyasr`, no weights. OkHttp 4.12.0 and Okio 3.6.0 retain Apache-2.0 and public-suffix notices. Provider vectors retain source/modification credits in `provider-icons/SOURCES.md`, GPL/AGPL/CC license texts and packaged notices; trademark rights remain separate.

- Japanese comic synthesis uses Kuromoji/IPADIC 0.9.0, with Apache-2.0, IPADIC notice, contributor credits and exact artifact/dictionary checksums retained in `kuromoji`. No compiled jar/dictionary binary is published. The additional manga detector is metadata-only; see [comic resource preparation](../docs/COMIC_READING.md).

- Browser/web media: pinned GeckoView ARM64 source/artifact and MPL-2.0 in `geckoview`; yt-dlp/Android wrapper pins and original notices in `web-video`; ICU4J charset detection pin and Unicode/ICU notices in `icu-charset`. No engine/extractor binary, browser profile, account cookie or sample video is published. See [browser scope](../docs/WEB_BROWSER.md).

DVD ISO navigation: libdvdread 7.0.1 and libdvdnav 7.0.0 (GPL-2.0-or-later), pinned in `dvd/source-lock.json` with original license texts. Expanded runtime credits and notice provenance are in `player-licenses/additional-sources.json`; binary payloads are prepared separately.

Offline pinyin dictionary: pinned rime-pinyin-simp source, AUTHORS and Apache-2.0 LICENSE are retained in `third_party/pinyin_simp`; reproducible generated indices and modification notices are in `app/godot/input`. See `tools/Build-ChineseLexicon.py`. No user dictionary is included.

## Unity type-tree strings

The common string offsets in native/unity-scene/common_strings.inc were checked against the public AssetStudio table. The matching portion is accompanied by the [AssetStudio MIT license](unity-scene/AssetStudio-LICENSE.txt) and the [scene import notice](unity-scene/NOTICE.txt).

## AMD FidelityFX FSR 1

Picture quality mode adapts AMD FidelityFX FSR 1 EASU and RCAS under MIT. See the [source and modification notice](fidelityfx-fsr/NOTICE.md) and [full license](fidelityfx-fsr/LICENSE.txt).

## Frame interpolation

The player implements motion-compensated interpolation in GLES for ordinary and 2D-to-3D playback. MVTools informed the motion estimation design and provided an offline comparison. See the [algorithm attribution](thru3d/FRAME-INTERPOLATION.txt) and the [Thru3D license](thru3d/LICENSE).

## Anime4K

Picture plugins convert the pinned [Anime4K GLSL sources](anime4k/source-lock.json), including their unchanged coefficients, to GLES interfaces. Upstream is bloc97/Anime4K, revision 7684e9586f8dcc738af08a1cdceb024cc184f426. Preserve its [MIT license](anime4k/LICENSE) and packaged notice in player-licenses/anime4k.txt. Generated source is rebuilt with tools/anime4k/Generate-Anime4kGlsl.ps1; personal media and external model payloads are excluded.

## Project and importer notices

Thru3D frame interpolation has its own GPL-3.0 notice in thru3d/FRAME-INTERPOLATION.txt and project license in thru3d/LICENSE, with MVTools algorithm-reference attribution. The original AMD FidelityFX FSR and AssetStudio MIT notices are retained with their source references and Unity importer notice; preserve these together with the project root GPL license.

## DA360 and Gaussian splats

DA360 Small code is MIT (Insta360 Research Team), weights Apache-2.0; see player-licenses/da360.txt and player-licenses/model-adaptations.txt. External model contracts/pins are retained without weights. The Gaussian rasterizer/sorter adapts MIT ReconWorldLab GDGS revision c22024b33a24e06d8629c654825fabd0485b2dba; preserve [its license](../app/godot/addons/gdgs/LICENSE).

## Optional Debug co-watch dependencies

Tube source retains Koop Myers' MIT notice in [LICENCE.md](../app/godot/addons/tube/LICENCE.md). The optional native WebRTC dependency is not redistributed here; its upstream and component license notices are retained under app/godot/addons/webrtc_native. This is a Debug-only scaffold, outside the 0.20.7 Release feature set; see [dependency scope](../docs/OPTIONAL_DEBUG_ROOMS.md).

## Play For Dream OpenXR

The OpenXR build helper fetches YVR OpenXR Mobile SDK 2.0.0 separately and packages its license and notice with the device-specific loader. The SDK archive and loader are excluded from Git. See [build requirements](../docs/BUILD.md) and the [vendor agreement](https://developer.yvrdream.com/#/license).

## Optional portrait depth model

The portrait converter supports Microsoft DAViD Depth Base. See the [model attribution and MIT license](player-licenses/david.txt) for the source and conversion details. Weights are supplied separately.

## PC streaming

The Android streaming library uses Moonlight Common C with ENet and nanors, Expat for XML and Opus for audio. The [source preparation script](../tools/environment/prepare_pc_stream.py) pins revisions and archive checksums. See the [component license texts](player-licenses/pc-stream.txt). OpenSSL uses the existing AirPlay dependency. Sunshine runs separately on the host PC.

## Windows PCVR beta

The [Windows build](../docs/PCVR.md) uses the [desktop decoder notices](desktop-video/), [FFmpeg runtime notice](../tools/pcvr/FFmpeg-Runtime-NOTICE.txt) and the dependency inventory in [companions.py](../tools/pcvr/companions.py). Preserve the notices for every component included in your package.
