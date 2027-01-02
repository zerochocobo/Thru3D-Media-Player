# Building from source

For Windows x64 with an OpenXR headset, follow the [PCVR beta guide](PCVR.md). The Android targets below do not require the PCVR tools.

The primary application build scripts target PowerShell 7 on Windows. The libmpv source build uses Linux. Paths are configurable; source and build output must remain separate. This repository does not bundle SDKs, compiled libraries or runtime model weights.

## PS5 streaming dependencies

The Android build runs `tools/environment/prepare_ps5_stream.py`. Install Git, `protoc` and the Python `protobuf` package first. The script prepares pinned dependencies under `build/ps5`. Keep generated login configuration and account data out of version control. See the [chiaki-ng AGPLv3 and dependency notices](../third_party/player-licenses/ps5-stream.txt).

## Source-only verification

Python 3.10+ is sufficient for `python tools/Check-PublicSource.py`. Godot host tests require the matching Godot executable but no Android toolchain. Tests that open the app, built-in scenes or experience folder also need separately supplied resources or clearly identified synthetic fixtures:

```powershell
$env:GODOT_EXE = (Get-Command godot).Source
./tools/Test-Source.ps1
```

## Pinned toolchain

The versions/hashes used by this source snapshot are in `tools/environment/toolchain.lock.json`, the Gradle wrapper, and third-party source locks. The application build checks Godot `4.7.2.stable.official.ed1daf0bf`; use its corresponding Android templates and Godot OpenXR Vendors `5.1.0`. Android plugin configuration uses Java 17, browser compile SDK android-37.2, build-tools 36.1.0, NDK 29.0.14206865 and CMake 3.31.6. The current Quest export uses min SDK 32 / target SDK 34; PICO and experimental standard OpenXR use 29 / 36. The separately built mpv dependency uses its own locked Linux NDK r30. Do not silently mix these toolchains.

Set your own paths:

```powershell
$env:THRU3D_TOOL_ROOT = Join-Path $HOME '.cache/thru3d-toolchain'
$env:GODOT_EXE = (Get-Command godot).Source
```

Prepare this layout beneath `THRU3D_TOOL_ROOT`:

```text
jdk/jdk-17.0.20.1+1/
android-sdk/                       platform 36, tools, NDK and CMake above
godot-templates/4.7.2.stable/       matching extracted templates incl. android_source.zip
openxr-vendors/5.1.0/asset/addons/godotopenxrvendors/
ncnn/20260526/ncnn-20260526-android-vulkan/arm64-v8a/
mnn/source-3.6.1/                  pristine MNN source
mnn/source-3.6.1-vrpp/             generated patched source
mnn/build-android-arm64-lib-vrpp/libMNN.a
mpv/source-frame/arm64-v8a/        eight rebuilt/exported libraries
```

The build is a dependency assembly workflow, not an unattended SDK installer. Download exact-version tools from their upstream projects, accept applicable terms yourself, and retain their notices. Godot template Android export configuration must point at your JDK/SDK; the scripts supply the release signing environment when building Release.

## MNN

The matting graph depends on project-patched MNN 3.6.1. In Git Bash, with `THRU3D_TOOL_ROOT` pointing at your tool directory:

```bash
bash tools/Build-MnnAndroid.sh
```

This uses `tools/mnn/patch_mnn_vrpp.py` to copy/patch the pristine source and build the static ARM64 library. The unmodified upstream MNN runtime cannot be assumed equivalent. Keep the upstream Apache-2.0 notice with redistributed outputs.

## libmpv / FFmpeg

`third_party/mpv/source-plan.json` and `source-lock.json` identify the dependencies; `native/mpv/patches` contains the source-frame extension. The player requires that extension, not an arbitrary stock `libmpv.so`.

1. Fetch the locked dependency archives with `python tools/environment/mpv-linux/fetch_sources.py --cache <downloads>`.
2. On Linux, set `THRU3D_MPV_WORK` and `THRU3D_MPV_DOWNLOADS`; run the included bootstrap script in a disposable build environment with permission to install its host packages. Obtain Android NDK r30 from the official Android NDK distribution and the mpv-android builder at revision `fdf74f6830c47dbaa8a22ac79726e8303f1db5af`. Name the archives `android-ndk-r30-linux.zip` and `mpv-android-fdf74f6.tar.gz`; the bootstrap script records and verifies their exact SHA256. The dependency source archives are a separate locked set.
3. Run `bash tools/environment/mpv-linux/build_source.sh`. The build applies and verifies the exact mpv patch.
4. Set `THRU3D_MPV_EXPORT` to your chosen output directory, then run `python3 tools/environment/mpv-linux/export_candidate.py`. It verifies the extension, ARM64 ELF, 16 KiB alignment and dependency closure, then writes a new `third_party/mpv/source-build.json` for your library hashes.
5. Place the eight outputs under your Windows tool root's `mpv/source-frame/arm64-v8a`. Build in the same source checkout, or transfer the generated receipt to it together with the libraries.

The 0.19.19 mpv build includes patches 0013 (audio layouts) and 0014 (stereo peak control). Keep their manifests in native/mpv/patches with the patches. To exercise the channel mappings on Linux, use FFmpeg with libopus to run `python3 tools/environment/mpv-linux/generate_audio_fixtures.py`, then run `bash tools/environment/mpv-linux/test_audio_layout.sh` against the patched source tree with THRU3D_MPV_WORK set. These commands generate test tones locally.

The committed source-build receipt records reference library bytes. A different machine/toolchain may produce different binaries; rebuild/export a valid receipt instead of bypassing integrity checks. WSL is not asserted to have upstream mpv build support.

## Runtime models and APK

Obtain the matching runtime models separately as explained in [MODELS.md](MODELS.md). The initial source release does not host the distilled matting weights.

```powershell
./tools/Import-ModelAssets.ps1 -FromDirectory ./external-model-assets
./tools/Build-Player.ps1 -ToolRoot $env:THRU3D_TOOL_ROOT -UsePreparedModelAssets -XrVendor Quest -BuildType Debug
./tools/Build-Player.ps1 -ToolRoot $env:THRU3D_TOOL_ROOT -UsePreparedModelAssets -XrVendor Pico -BuildType Debug
./tools/Build-Player.ps1 -ToolRoot $env:THRU3D_TOOL_ROOT -UsePreparedModelAssets -XrVendor OpenXR -BuildType Debug
```

The build creates/validates the Kotlin plugin AARs, imports/exports Godot, checks manifest/vendor settings, ELF/JNI linkage, model hashes, signing and 16 KiB packaging. These are build checks, not a headset playback acceptance test.

Compatibility targets start at Quest 2 and PICO Neo3. PICO/OpenXR retain min SDK 29 for older Android devices; Quest retains 32/34. Version 0.3.1 packaging checks preserve the legacy-storage flag and existing read/all-files declarations. Android 10 uses the runtime read grant with legacy storage; newer Android versions use the separate all-files access path.

Release builds use `-BuildType Release`. `Prepare-ReleaseSigning.ps1` validates your persistent PKCS12 identity. Missing, damaged or mismatched keys stop the normal build; it does not create a replacement or fall back to a Debug identity. Back up your own signing material separately. No distribution key, password or original user's settings are provided in this repository.

Distribution filenames identify platforms as `QUEST`, `PICO` and `OpenXR`, retaining the version and requested build date; for example `Thru3D-QUEST-0.3.1-release-20261009.apk`. Internal export-preset names and older debug fixture filenames can retain their existing names.

The historical full conversion/diagnostic path remains available without `-UsePreparedModelAssets`, but requires upstream/reference models, the pinned project student, converter tools and generated numerical oracles. It is not the minimal build path and does not fetch the missing student automatically.

Model conversion additionally uses ONNX Runtime, NumPy, ONNX simplification, Pillow/OpenCV and the matching MNN converter/Python bindings; distillation uses PyTorch and onnx2torch. These tools belong in separate local environments. The small model-tools requirements lock covers reference conversion packages, not every optional training/analysis tool.

## OpenList Android core

Build-Player invokes tools/environment/Prepare-OpenList.ps1. It downloads checksum-pinned OpenList and Go archives, applies the recorded encrypted Storage.Addition tag, and binds the local cloud/openlist adapter as an arm64 AAR using the fixed gomobile revision and 16KiB linker alignment. The generated AAR is exported alongside the Kotlin plugin. Only its private JNI management API and loopback media router are enabled. Test-CloudCore.ps1 uses a local synthetic WebDAV server to check encryption, original-file ranges and fresh-process persistence without personal accounts.


## Portable signing

Use your own standard PKCS12 keystores in the persistent `keystore/signing/` directory. Keep aliases and public certificate/file SHA-256 fingerprints in `signing-identities.json` (schema_version 1, debug/release entries with keystore, alias, certificate_sha256 and keystore_sha256). Exported source does not contain official private keys or their backups.

Provide the ordinary password through `THRU3D_SIGNING_PASSWORD` or the signing helper prompt. Windows processes can also read the current user/system setting of that variable; macOS and Linux use their normal process environment and JAVA_HOME/PATH. Signing has no Windows credential-store dependency and never generates replacement keys during a normal build.

`build/` and `tmp/` are disposable. Keep signing material, unique source inputs and permanent backups outside them.

All public builds use caller-owned keys and identity metadata. No official signing identity, encrypted key archive, password or personal backup is included. Keep unique inputs and backups outside disposable build/tmp directories.

## Blu-ray/MVC source candidate

The updated FFmpeg build includes the adapters in native/mpv/mvc and pinned edge264-mvc/libbluray/libudfread sources. Their preparation and build scripts preserve source hashes and license texts; no compiled dependency is exported in Git. Rebuild with the Linux source workflow and export a matching receipt before assembling the Android plugin. See BLURAY.md for supported media and optional host checks.

## OpenXR extension export helper

The Windows application export now also requires Visual Studio 2022 Build Tools with the C++ toolset. Build-Player uses its vcvars64.bat and MSVC to create a disposable editor-only GDExtension stub; Android packages load the native layer library from the player AAR. The extension declaration is added only during export and removed afterward. Host source tests do not require this Android export step.

Supported Release outputs are QUEST, PICO, OpenXR and PICO China Store. Meta store is an additional explicit target: `-XrVendor Quest -BuildType Release -QuestStore`, application ID `com.thru3d.quest`, channel `quest_store`, and archive label `QUEST-META-STORE`. Ordinary three/four-target requests do not include it. Standard PICO keeps the browser entry. China uses `-XrVendor Pico -BuildType Release -PicoChinaStore -AndroidVersionCode 49` (49 is an example; select a new number above all uploads to either PICO channel). Both keep `com.wapok.thru3d` and the existing signature; they replace each other rather than installing side by side.

Software `versionName` is independent of upload `versionCode`. One ordinary upload consumes one code; adding China consumes a second. Always start from the highest used code plus one: ordinary48/China49, then ordinary50/China51. Additional ordinary PICO uploads can also set `-AndroidVersionCode`. Do not infer a new upload code from an unchanged source baseline.

The packaged `application/config/distribution_channel` is `pico_cn_store` for China, `quest_store` for Meta, and `standard` otherwise. China enables the browser and restricts featured sites to explicitly marked Chinese services in every UI language; account web login remains available. Build-Player verifies the compiled channel and Android build number, writes both to build.json and restores temporary source settings. PICO archive names include `vc<number>` and China uses `PICO-CN-STORE`. This provides packaging, not a store upload or approval guarantee. Test with `tools/Test-DistributionChannel.ps1`.

## USB filesystem sources

The two checksum-pinned upstream source archives under `third_party/usb` are required by `native/usb/CMakeLists.txt`; their licenses and source lock accompany them. They contain source, not a prebuilt filesystem library. CMake verifies the exact archive hashes and configures the player adapters for read-only access. On Linux, `bash tools/Test-UsbStorageHost.sh` builds synthetic filesystem fixtures and verifies unchanged image hashes; it requires the host C/C++ toolchain, CMake and fixture utilities and does not access a physical drive.

## Default subtitle narration

The Android build includes the narration runtime and ONNX Runtime. The app downloads the versioned narration and voice-cloning packs when needed. The model manifests describe the files expected by the runtime.

The public repository contains source, recipes, notices and manifests, with 12 voice choices in the UI; it contains no weights, voice-code payloads or reference recordings and does not host their download. Obtain and license your own matching inputs. The independent commercial-source audit of the reference recordings remains unresolved; build enablement is not a copyright clearance.

`Build-Player.ps1` runs `Assert-NarrationPackaged.ps1` on the AAR and APK. It checks the runtime, manifests, download catalog and bundled voice activity detector, and rejects packaged weights that should be downloaded. See [model inputs](MODELS.md).

## Built-in audio assets

This source snapshot keeps the music player and offline import implementation, but excludes the twelve built-in recordings, original downloads and private provenance records. [Audio resource instructions](AUDIO.md) describe the metadata-only catalog and optional version-matched import. These recordings are separate from the project's source license. Source verification that exercises packaged-track decoding needs caller-supplied audio assets.

## Source-capture headers

The clip bridge links the pinned libavformat/libavcodec/libavutil dependencies. Upstream version pins remain fixed, but live recording requires rebuilding mpv with `0004-mpv-live-capture.patch` and exporting a matching source receipt; seek recovery additionally requires `0005-mpv-aaudio-clock.patch` on that base. Older runtime libraries are insufficient. Public compile-time headers, their LGPL text and SHA-256 catalog are retained at `native/mpv/include/ffmpeg`; the catalog must match the existing FFmpeg archive pin. See [capture build/test scope](CAPTURE.md).

## Photo decoder sources

The native TIFF and HDR/OpenEXR targets use five exact-hash upstream source archives under `third_party/tiff` and `third_party/openexr`. Their original licenses accompany them, and CMake checks hashes before extraction. No binary decoder is shipped in Git. See [image formats and limitations](IMAGE_FORMATS.md).

## Required visual resources

Both normal Debug and Release now enable Grand cinema (Test), and Assert-CinemaPackaged verifies the full generated scene, navigation and dual lighting. Prepare the [cinema assets](EXPERIMENTAL_CINEMA.md) and [pinned controller fallbacks](CONTROLLER_ASSETS.md) before complete source/asset suites and APK builds; a fresh clone omits these models/images. Models, authoring snapshots and original inputs are external to public Git. Selected pure host suites do not need these payloads.

## 0.13.3 additional source inputs

Normal narration preparation also requires the separately supplied pinned Silero VAD payload; see [model preparation](MODELS.md). Current cinema resources include ten mobile textures and the film-driven screen-light mask; regenerate the full [cinema scene](EXPERIMENTAL_CINEMA.md) before a complete build. The source export supplies these preparation and verification recipes without model/scene payloads.

## Comic OCR inputs

Complete 0.13.5 builds also require two size/hash-pinned PP-OCRv6 Small files under ignored `models/comic-ocr/v6-small/`; see [OCR scope](COMIC_READING.md). Gradle and the packaging guard reject missing/corrupt files. Source-only tests use fake OCR. Rebuild the current mpv cadence patch with its manifest/recipe.

## Live subtitle runtime

Supply a short English speech sample you have permission to share at `android/player-plugin/src/main/assets/listening/test.wav` before building Android. Use 16 kHz mono, 16-bit PCM WAV. The connection test sends this clip to the transcription server you select. The public checkout omits the recording.

`Prepare-Listening.ps1` fetches the audio feature sources (kaldi-native-fbank and KISS FFT). TinyASR models run on the bundled ONNX Runtime and need no build step. `Assert-ListeningPackaged.ps1` checks the pack metadata and that no speech model is packaged. All language packs are downloads. See [live subtitles](LIVE_SUBTITLES.md).

0.14.1 also stages the externally obtained Kuromoji/IPADIC 0.9.0 reader/dictionary and validates its exact resources/notices with Assert-ComicJapanesePackaged.ps1. Three OCR model files are now required. See [comic resources](COMIC_READING.md).

## Browser runtime and distribution channels

The pinned browser toolchain in third_party/geckoview/runtime.json uses compile SDK android-37.2, AGP 9.3.3, Kotlin 2.4.21, Gradle 9.5.0 and Media3 1.11.1. The source pin supplies the public toolchain lock; platform runtime min/target SDK remain controlled by export presets. Prepare-WebBrowserToolchain.ps1 validates this compile API and patches the generated Godot export consistently. Prepare-WebVideo.ps1 verifies the separately downloaded pinned extractor; no browser AAR/extractor or Python runtime is bundled in Git.

Release targets are QUEST, PICO, OpenXR and optional PICO-CN-STORE. Three-target requests exclude the China channel; four include it. PICO China uses Build-Player.ps1 -XrVendor Pico -BuildType Release -PicoChinaStore -AndroidVersionCode <new-code>. Normal PICO can also receive an explicit upload code. Display version is separate: choose a code strictly above the highest already delivered/uploaded across both PICO channels, allocate two successive codes when both channels are needed, and do not mechanically increment an old source preset. The reference preset is not the next-upload allocator. Source channel must remain standard; the build restores temporary channel/code changes. Same package/signing identity replaces the other channel. PICO archive names include channel and vc; no new signing identity is supplied. See [channel scope](WEB_BROWSER.md).

Optional QUEST Release comparison builds can use -UncompressedNativeLibraries. The included alignment/signing/compression checks use caller-prepared signing environment variables; they generate no replacement key and publish no identity. This option is separate from normal release defaults.

Meta `-QuestStore` builds temporarily use the application display name `Thru3D Media Player XR` in project and Android package labels, verified through APK metadata and recorded in build.json. Other channels keep `Thru3D Media Player`; original source settings are restored. This does not change package identity or signing requirements.

0.16.2 complete builds still prepare/verify the separately supplied Tiny text-detector payload through `Prepare-TextProtection.ps1` and `Assert-TextProtectionModel.ps1`. The feature is disabled/hidden in both Godot and Android for this release; retained packaging is not permission to reopen it. No detector weight is stored in Git. External-video entry/host intent guards are verified by `Assert-ExternalPlaybackPackaged.ps1`.

## 0.17.4 source/package correspondence

This source snapshot includes the latest committed0.17.4 source. Four delivered packages shared the recorded build inputs; the existing signed OpenXR package was accepted with two changed source inputs(main.gd/xr_display.gd), so inclusion of the later seek-performance change was not guaranteed. A subsequent MPV closing-source wait is also included in current source and was not rebuilt into that batch. Do not claim identical content for all delivered APKs. Model/scenery payloads and original signing identities remain separately supplied; missing resources must stop builds.

## 0.17.5 release input cut

This source follows the fixed release input records, not temporary channel overrides or later experiments. TED manifest/script/test inputs match the recorded release hashes; this establishes source correspondence, not site acceptance. Required source metadata is retained. Build completion/progress is recorded independently; source-only checks do not create an APK, signing identity or headset acceptance.

## Dated release archives

Release APK archives default to the build completion date. Use the optional PowerShell parameter -ReleaseDate YYYYMMDD with Release builds to choose the archive date. Standard 0.20.7 Android source uses versionCode 184. The PICO China store configuration reserves 185.

Public-source builds support saving diagnostic logs locally and sharing them on Wi-Fi. Remote diagnostic upload is disabled in this export.

## Optional Gecko diagnostics

Normal builds retain the pinned official GeckoView artifact. The optional -DouyinPlaybackLog -GeckoProbeAar build requires a separately rebuilt ARM64 AAR and the published [probe source and staging helper](GECKOVIEW_DIAGNOSTICS.md). It is a diagnostic tool, not a supported browser color fix or device-acceptance claim.

## Anime4K source generation

The pinned MIT Anime4K shaders, their license and embedded coefficients are source, not an external model payload. Run tools/anime4k/Generate-Anime4kGlsl.ps1 to recreate native/xr-layer/anime4k_glsl.h. The converter and optional numerical/GPU harnesses use user-supplied images/frames; no test media, model binary or benchmark capture is included. The project GPL license and upstream MIT notice remain separate.

Version 0.20.7 adds Dolby Vision Profile 7 FEL reconstruction with SDR output, stereo sizing and a separate Windows beta source tree. Check the source revision when comparing builds. Build completion and archive availability remain channel-specific; this source synchronization does not publish an APK or establish headset acceptance. The earlier mixed-generation 0.19.7 builds retain their [source correspondence](source-snapshots/0.19.7.json).

0.19.10 includes MPV patch 0011 (HLS loopback rebasing), FFmpeg patch 0012 (MediaCodec frame rate and VP9 transfer metadata), their source helpers and the frame-rate manifest. Keep patch hashes and input source receipts together; the existing licensing profile remains GPL mpv/FFmpeg with version3 enabled. PICO builds compile the source-only native/pico-input adapter and use the runtime library already on the headset.

## 0.19.11 source scope

The project-owned native/sxr-layer and Qiyu JNI/Godot adapters were included as build inputs in 0.19.11 while the experimental sharp-display/camera path was disabled. In 0.19.12 it returns for recognized compatible VR700 runtimes. No vendor SXR binary, vendor SDK, signing material, private calibration, test capture or private investigation record is included. The adapters use libraries supplied by the device runtime; source inclusion alone does not establish compatibility with every runtime or device acceptance.

## 0.19.12 dependency inputs

The common MPV/FFmpeg receipt includes the revised 0010 non-reference-frame skip patch (AV1 catch-up where eligible) and 0012 MediaCodec frame-rate patch rebased on it. Disc-check diagnostics are retained separately in the disc/MVC source inputs. Keep their generation manifests, source helpers and exact hashes together; source and local tests do not establish 8K60 playback acceptance on Space Pro. The runtime model catalog still has seven files: depth_cpu.mnn replaces the unused depth.mnn and is supplied externally. Original signing material and production scene/log service endpoints remain excluded.

## 0.19.13 source scope

The existing seven-file model catalog is unchanged; CPU portrait matting reuses the version-matched RVM graph. Native matting, embedded-video frame policy and AirPlay sender negotiation changes are included as project source. Production scene/download and diagnostic upload endpoints remain removed. Local syntax/fixture checks and the matching release input records do not replace headset, live-server or Mac acceptance.

## 0.19.14 build scope

Runtime source matches the common recorded release inputs; optional co-watch scripts are present because main/scene recovery references them, but co-watch is Debug-only and is not a 0.19.14 Release feature. Native WebRTC libraries, the GDExtension descriptor and private signaling deployment are not distributed; see [optional Debug dependencies](OPTIONAL_DEBUG_ROOMS.md). Public availability checks avoid initializing an absent extension, and room endpoints are local examples. Normal Release export excludes the WebRTC directory. Matting training experiments remain private and do not replace the shipped model.

## 0.19.15 source/dependency scope

The existing seven-model catalog and optional Debug WebRTC boundaries are unchanged. Co-watch voice/media-sharing source is still Debug-only; no recordings, relay/deployment secrets or native optional libraries are added. Matting candidate comparison is guarded by QUEST_RVM_DISTILL_AB in Debug, with Release explicitly false; research models, labels, datasets and training credentials are excluded. The updated disc/MVC input hashes are preserved in the common decoder source receipt, without publishing reference discs or library binaries.

## 0.19.16 model and OpenXR inputs

Both portrait models are required, bringing the [runtime model catalog](MODELS.md) to eight files. Supply the [Christmas Cabin and attic resources](EXTERNAL_RESOURCES.md) before importing the project.

For the shared OpenXR build, `tools/environment/prepare_yvr_openxr.py` obtains the pinned YVR Mobile SDK 2.0.0 archive, checks its SHA-256 and prepares the YVR controller map. Only the OpenXR package includes the device-specific loader and vendor notice. The standard OpenXR loader remains in place. Check the [YVR SDK terms](https://developer.yvrdream.com/#/license) before building or distributing that dependency.

## Testing the playback layout

Debug and Release both default to Modern, whose playback toolbar can be customized. A saved choice of Classic is kept. Switch in Settings → Display → UI layout. Switching to Classic keeps the saved toolbar configuration. Both layouts require the scripts in `app/godot/scripts/modern_ui/`.

With the Godot desktop engine, Windows release template and external project resources in place, run `tools/Test-GodotBuildGate.ps1 -Gate second_ui` to check both build types.

## PC streaming

The standard build prepares AirPlay dependencies first, then runs [prepare_pc_stream.py](../tools/environment/prepare_pc_stream.py). The script downloads the pinned Moonlight client core, ENet, nanors, Expat and Opus archives and verifies their SHA-256 hashes. For a manual build, run the same steps before configuring [the native streaming library](../native/pc-stream/CMakeLists.txt). It uses the OpenSSL headers and library prepared for AirPlay.

For testing, pair with a Moonlight-compatible host on your own LAN. Pairing credentials belong to the device. Keep them out of source control. Resolution and latency depend on the host, network and headset.

If the host accepted the pairing PIN but verification timed out, retry verification before starting a new pairing. If the host revoked access, pair again. The headset can forward input from a connected Bluetooth keyboard, mouse or touchpad automatically during a session.

## Standalone startup and system windows

Quest and PICO include the system window in Debug, Release and store builds. Generic OpenXR omits it. The shared Android entry points live in `android/player-plugin/src/main`. For PICO, `Build-Player.ps1` builds the separate [PICO window library](../android/pico-window) before packaging. The system splash uses `com.oculus.ossplash` on Quest and `pvr.app.splash` on PICO.

The Android decoder includes [patch 0017](../native/mpv/patches/0017-ffmpeg-mov-display-order.patch) for H.264 and HEVC MP4 files with missing composition timestamps. Use the [display order test](../tools/Test-DisplayOrder.sh) when rebuilding that decoder.

## Galaxy Concert

The standalone and Windows builds share the venue scripts and shaders in `app/godot/environments/galaxy_concert/` and the player controls in `app/godot/scripts/environments/galaxy_concert/`. The repository omits the generated meshes, textures, audio, preview and `assets.tres` bundle. To run the complete venue and its scene tests, supply a matching bundle under the first directory before importing the project in Godot. Keep the paths used by `assets.gd`, including the `audio/`, `cosmos/`, `mid/` and `people/` subdirectories.

### System audio decoder patches

Patches 0019 and 0020 add a path for the headset’s own E-AC-3 JOC decoder. To regenerate the patches, pass the prepared directory containing both FFmpeg and mpv to `create_atmos_patch.py`. To run the host test, set `FFMPEG_TREE` to the absolute path of that FFmpeg source tree and run `bash tools/environment/mpv-linux/test_atmos.sh`. The test checks stream detection. It does not test a headset decoder.
