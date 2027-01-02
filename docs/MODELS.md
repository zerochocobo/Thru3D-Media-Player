# Runtime models

No model weights are stored in this Git repository. `models/manifest/runtime-assets.json` records the exact runtime MNN files, their sizes, SHA256 and conversion manifests. Model licenses remain in `models/licenses`.

For video, web pages and streams, Thru3D uses recent frames to estimate depth. Scene changes reset that history. Still images use a single frame, and ZipDepth is available separately. Supply the model files listed in `models/manifest/runtime-assets.json`. See the [model notices](../third_party/player-licenses/thru3d-depth.txt) and the GPU and CPU manifests in `models/manifest/`.

## Version-matched assets

Normal playback expects:

```text
external-model-assets/
  rvm-mnn/rvm_lite.mnn  lightweight portrait model, P320
  rvm-mnn/rvm_lite256.mnn  lightweight portrait model, A256
  rvm-mnn/rvm.mnn       modified/distilled RVM, RGBA uint8-range input
  depth-mnn/thru3d_depth.mnn   default video and web graph for GPU inference, 384×224 input
  depth-mnn/thru3d_depth_cpu.mnn   default CPU graph, 320×192 input
  depth-mnn/depth_compat.mnn   ZipDepth video graph for GPU inference, 384×224 input
  depth-mnn/depth_cpu.mnn   the same network for CPU inference, 320×192 input
  depth-mnn/photo_depth.mnn   Independent still-photo Depth Anything V2 Small, 518×518 input
  depth-mnn/photo_fast.mnn   ZipDepth fast still-photo graph, 512x512 input
  depth-mnn/pano_depth.mnn   DA360 Small 360-panorama graph, 8-bit weights, 1036x518 input
  depth-mnn/pano_depth_vulkan.mnn  the same graph for Vulkan headsets (Quest 2)
```

Import without trusting the supplied files' own metadata:

```powershell
./tools/Import-ModelAssets.ps1 -FromDirectory ./external-model-assets
./tools/Import-ModelAssets.ps1 -VerifyOnly
```

The importer checks every model against the committed catalog before copying, reconstructs the model manifests, and installs the license notices. Models land in ignored Android assets. Do not commit them. The prepared-assets build mode supports ordinary Debug/Release builds; full numerical diagnostics require additional reference models and generated oracles.

**There is no hosted download for the project-distilled student in this initial source release.** A matching, independently obtained model directory is required for an APK build. Do not invent a release URL or substitute an upstream file while retaining the student's checksums. The importer fails explicitly if the files are missing or wrong. Source-only tests do not need these files.

## Source and transformations

| Model | Source | Project transformations |
| --- | --- | --- |
| RVM MobileNetV3 | [RVM v1.0.0](https://github.com/PeterL1n/RobustVideoMatting/releases/tag/v1.0.0); pinned ONNX in `rvm_mobilenetv3.json` | Ratio=1 specialization, unused output pruning, 0..255/RGBA input handling, operator fusion, sliced decoder and recurrent student distillation, MNN conversion. |
| ZipDepth base | Fixed revision `91f3fd21e131641f51e8d35736d1958350180e3a` of https://github.com/fabiotosi92/ZipDepth; checkpoint/source pins in `zipdepth_video*.json` | Video/portrait: FP16 384×224 on the GPU at LOW priority, 320×192 on CPU threads (the default on XR2 Gen 1 headsets); equivalent dense 1×1 projections and clamped convex upsample rewrite, retaining learned global context. |
| Depth Anything V2 Small | [ONNX model](https://huggingface.co/onnx-community/depth-anything-v2-small); source SHA256 in the runtime conversion manifest | Photos only: independent 518×518 model, aspect-preserving letterbox, content-only normalization. Folds input normalization, rewrite patch embedding/attention, and use MNN FP16 weights. |

Standard RVM uses four recurrent states independently for each eye. Runtime models are not generic arbitrary ONNX/MNN files; tensor names, dimensions, conventions and the patched MNN kernels are part of the interface contract.

Relevant tools:

- `Prepare-RvmReference.ps1`: retrieve/import the pinned upstream ONNX with hash verification.
- `specialize_rvm_ratio_one.py`, `fuse_rvm_graph.py`, `slim_rvm_decoder.py`: graph modifications.
- `distill_rvm_decoder.py`: train/export a student using explicitly supplied, licensed media. `data --sources` takes a JSON array of `{ "file": "path/to/your-video.mp4", "exclude_seconds": [[0, 5]] }`; no original training filenames are built in.
- `prepare_rvm_mnn.py`: convert the matching student and upstream quality graph using `MNNCONVERT`.
- `prepare_depth_mnn.py --photo --install`: prepare the independent photo graph with caller-supplied licensed sample images.
- `prepare_zipdepth_mnn.py` and `zipdepth_mobile.py`: prepare/verify the pinned ZipDepth graph from caller-supplied source/checkpoint and at least four licensed images. Supply `--source`, `--images`, `--mnn-python`, `--mnnconvert`; run the `--compatible` and `--cpu` profiles (the default 512×288 profile is for comparison only and cannot be installed). Matching checkpoint/source hashes and `reviewed-commit.txt` are required; the script does not download or include weights. `Assert-VideoDepthModels.ps1` verifies the two video runtime graph contracts.
- `tools/mnn/patch_mnn_vrpp.py`: reproduce the MNN OpenCL HardSwish changes required by the matting graph.

For example, graph preparation begins with:

```powershell
./tools/models/Prepare-RvmReference.ps1
./.venv/Scripts/python.exe tools/models/specialize_rvm_ratio_one.py
$env:MNNCONVERT = (Get-Command mnnconvert).Source
```

Re-training on other media will generally produce different student weights and cannot reproduce the pinned student checksum. Changing a model requires updating the contract/catalog, conversion evidence and runtime validation together. Do not disable hash checks to imply equivalence.

## Licenses

The upstream RVM code is GPL-3.0; the project records its reused/sliced student weights as GPL-derived. The actual weight grant and appropriate modifiable form must be considered when distributing them. Depth Anything V2 **Small** weights are Apache-2.0; Base/Large/Giant have different terms. Excluding weights from Git does not settle obligations for APKs that embed them. See [licensing scope](LICENSING.md).

## Runtime Alpha sizes

The global inference-size choice is 256/320/384/512 (default 320), using the version-matched modified RVM contract above. This is not a general model-weight selector. First use of a size can prepare for about a minute while the existing size remains usable. No weights or private preparation caches are published. New Alpha processing-limit settings default to 30 FPS; saved settings take precedence, and actual throughput depends on device and media.

## Subtitle narration

The Android player downloads the INT8 narration pack on demand. `third_party/narration/model.json` describes the 11 files, including data for the 12 voice presets. The download catalog is `app/godot/i18n/narration_packs.json`.

Runtime notices and model metadata do not grant rights to excluded voice inputs. The independent commercial-source audit of reference recordings remains unresolved. Build enablement and this source release are not copyright clearance for those recordings. Narration supports text subtitles; it does not imply bitmap-subtitle OCR or translation.

### Custom voices in 0.12.2

The voice-cloning reference encoder is a separate download. `third_party/narration/clone_model.json` pins its two files. The player checks the downloaded files before loading them.

The UI supports 19 text languages; the 12 preset voice origins are unchanged. Custom voice creation requires a suitable caller-provided audio reference and saves reference audio, codes and metadata in persistent app-private storage. None of these personal inputs/voices are published here, and runtime source/metadata do not confer rights to a person's voice or reference recording.

### Subtitle-free voice sampling in 0.13.3

`third_party/narration/vad_model.json` pins the MIT Silero VAD v6.2 model to its upstream revision, size and SHA-256; `SILERO_LICENSE.txt` retains the original notice. Supply the matching `silero_vad.onnx` with `tools/environment/Prepare-VoiceVadModel.ps1 -SourceDirectory <bundle>` or `THRU3D_VOICE_VAD_SOURCE`. The checked payload stays in ignored `models/narration/<vad-id>/`. Normal narration preparation and AAR/APK validation require this third bundle in addition to the INT8 narration and reference encoder files. No VAD weight is committed.

The unified sampling flow uses a caller-selected audio/video source and track, a bounded scan range, streaming speech activity detection, candidates, inline cropping and audition before saving a custom voice. Preview text covers the existing 19 text languages. Speech detection is not speaker diarization, separation or recording-rights clearance. References, cloned codes and personal voices remain app-private and excluded from public Git.

## Comic OCR

Two external PP-OCRv6 Small files are pinned in `third_party/comic-ocr/model.json`, separately from narration/reference/VAD. See [preparation/data boundaries](COMIC_READING.md). No OCR weight, training page or private transcript is published; existing voice provenance limitations remain.

## Live subtitle recognition

The Android player downloads TinyASR packs for 74 languages as needed. SenseVoice is a separate download. See [live subtitles](LIVE_SUBTITLES.md).

0.14.1 requires a third, pinned auxiliary manga detector alongside the original two OCR files; the runtime does not use the compared manga recognizer. See [comic preparation and reading dictionary](COMIC_READING.md). No new weight or private sample is published.

## ZipDepth and video strength in 0.16.0

The two ZipDepth video graphs are separate from still-photo Depth Anything V2: 384×224 for GPU sessions and 320×192 for CPU sessions. A 512×288 comparison graph was packaged until 0.19.12 and is no longer used. Relative inverse depth is normalized over content after edge-filled letterboxing. Inference and temporal stabilization overlap using bounded frame ownership. No universal FPS, fidelity or all-headset acceptance follows from source checks.

Video 2D-to-3D defaults to Stretch edges, with Fill gaps as an alternative. The video slider is linear 0–100%, recommended 50%; its new maximum corresponds to the former 50%, with a one-time capped migration for saved choices. Photo strength retains 0–200%. These are rendering preferences, not a model selector.

ZipDepth upstream is MIT; its deployment approach also references the GPL-3.0 xr-3d-viewer conversion, with retained attribution in `zipdepth_mobile.py` and third-party notices. Rewritten convex weights clamp centered logits at 8 for FP16 range; do not describe the whole deployment as bit-exact upstream inference. Public manifests retain contracts and hashes, excluding private sample evaluation records and weights. Reference assets and any APK distribution need their own matching input/license review.

## Video 3D boost (0.16.1)

The normal video rail remains 0–100%, with an explicit boost extending to 200%. A click enables/restores remembered strength; Off is separate. Frames can be retained while changing AI presentation paths, but the picture/audio may briefly pause. Photo range/mapping remains independent. No new weight is included.

0.16.5 retains the compiled video depth model across seek revisions, adds same-grade shot-cut handling and bounds burned-in letterbox detection/fill before depth inference. The visible source video is preserved; this is a depth-input preparation step, not removal of content bars or a guarantee for every encoded border. No new weight or private evaluation sample/result is included.

Private-beach scene models/textures/manifests, generated audio and tools/beach modeling studies remain excluded from public Git. Runtime integration and shader source are retained for source closure; new photo/Gaussian model investigations are not deployed replacements.

## 0.17.2 scenery preparation

Release, normal Debug and diagnostic Debug now all require the beach payload and expose its entry. Missing scenery must stop package validation; it is not silently removed. IncludePrivateBeach remains a compatibility argument without an inclusion/exclusion effect. This replaces the 0.17.1 exclusion policy. Public source does not provide the private models, textures, generated audio or scene bundle: obtain appropriately licensed version-matched assets separately before building. No personal backup, model weight, signing material or internal modeling record is published by this change.

0.17.2起各类构建均要求沙滩资源，缺失应停止；旧IncludePrivateBeach只保留参数兼容。公开仓库仍不含场景／模型／贴图／生成声音，须自行提供许可与版本匹配的资源，不能把源码接入视作完整可构建素材包。

## Historical 0.17.3 low-tier processing limit

In 0.17.3 an observed Quest 2 session could not initialize the MNN OpenCL backend for video depth/person passthrough and returns to ordinary2D. That historical all-unavailable observation is superseded for the scoped 0.17.4 GPU checks below. Minimum compatibility targets are not a claim that every AI path works on those devices; no weights, private performance samples or research records are exported.

## 0.17.4 GPU selection and cadence

OpenCL remains preferred; when runtime initialization fails, use MNN Vulkan and reject CPU execution. Runtime graph restoration removes the OpenCL-specific fused HardSwish representation for the fallback without distributing weights. The build requires an MNN archive with Vulkan symbols, schema/current and flatbuffers headers; the public Build-MnnAndroid.sh retains both backend flags. Reported Quest 2 checks cover video depth/base portrait and browser depth/portrait combinations, not every headset, photos, enhanced portrait or long thermal windows. Video capture stays28ms and browser depth keeps its prior strategy;120/180ms diagnostic experiments are not delivery settings. Scheduling/command reuse and lossless pixel handoffs improve processing without a universal72FPS/30Hz promise. No private benchmark samples, credentials or weights are exported.

## 0.17.5 required external beach audio

The refreshment runtime now loads `res://environments/private_beach/straw-sip.wav` and `res://environments/private_beach/skewer-chew.wav`. These generated audio inputs are deliberately not published with the source, alongside the rest of the private scenery payload. They are required external resources, not optional source files: provide version-matched licensed audio/import mappings before packaging. Assert-PrivateBeachPackaged.ps1 requires both entries; do not suppress that gate or add dummy sounds to claim a complete build. This Git tree alone does not supply the beach assets.

这两份拟音属于须另行提供的沙滩资源，继续排除；正常完整打包必须校验，不以假音频或关闭门禁代替。

## Vulkan photos in 0.18.2

A separate `depth-mnn/photo_depth_vulkan.mnn` graph supported photo depth on Vulkan from 0.18.2. It is no longer used: headsets whose GPU backend is Vulkan (Quest 2) convert photos with `depth-mnn/photo_fast.mnn` alone, and the photo menu offers no conversion choice there. Photo inference uses a lower-priority GPU queue. Previously viewed photo depth maps can be retained under the photo-cache setting. No weights or user photo caches are included in public Git. This extends the earlier video/browser fallback; support still requires device-specific validation.

## Fast photo depth in 0.18.6

Progressive photo 3D uses the separately supplied `depth-mnn/photo_fast.mnn` graph before the fine photo graph. Its MIT provenance and deployment contract are retained in `models/manifest/zipdepth_photo.json`; runtime-assets.json pins its bytes and SHA-256. No weights, private sample names or numerical sample-evaluation records are distributed. Import-ModelAssets verifies the sixth model and creates its deployment manifest.

360 panorama 3D uses `depth-mnn/pano_depth.mnn`: DA360 Small (code MIT, weights Apache-2.0), its padding rewritten as slices and the patch embedding as a 1x1 convolution for MNN's OpenCL backend, weights quantized to 8 bits. `models/manifest/da360_panorama.json` keeps the provenance and deployment contract; runtime-assets.json pins its bytes and SHA-256. Import-ModelAssets verifies it and installs its manifest and license. `depth-mnn/pano_depth_vulkan.mnn` is the same network and weights for headsets whose GPU backend is Vulkan: attention as per-head 2D products and LayerNorm written out as reductions, which MNN's Vulkan backend keeps on the GPU (`models/manifest/da360_panorama_vulkan.json`).

## 0.18.8 narration graph preparation

The exact external graph sizes and hashes are in third_party/narration/model.json. The install directory retains its older name for upgrades. tools/models/optimize_narration_kv.py transforms separately supplied MOSS Nano graphs to attention-layout KV caches, an extend graph and continuation-probability outputs. It does not distribute the input graphs, tensor payloads or voice recordings; existing model licensing and reference-recording provenance limits remain.

## 0.19.0 scene and experience payloads

Attic geometry/textures/audio and the offline experience.dat archive remain excluded. Runtime/build source is public; see [EXTERNAL_RESOURCES.md](EXTERNAL_RESOURCES.md) for additional required paths. Font/narration preparation and licensing remain separate.

## 0.19.9 panorama depth

DA360 Small uses the pinned upstream source revision and checkpoint recorded in da360_panorama.json / da360_panorama_vulkan.json. Supply those separately before running tools/models/export_pano_depth_onnx.py and prepare_pano_depth_mnn.py, each with caller-owned --samples. The OpenCL graph uses 1036×518 input; the Vulkan graph internally reduces the network to 728×364 for memory usage while retaining the same input/output contract. Conversion stores weights in 8 bits. Native pano_stereo.h generates continuous, longitude-wrapped ODS disparity with polar attenuation, not the planar layered-fill shader. Depth maps share the photo cache.

Only approximately 2:1 non-stereo, uncropped images in 360 mode expose manual conversion; it does not change automatic/progressive photo conversion. The full stereo base is capped at 4096 pixels per eye; since 0.19.10, eligible high-resolution originals also load view-dependent stereo detail over it. Changing photos returns to 2D. Quest 3 validation is not Quest 2/PICO visual acceptance. Vulkan-only ordinary photo conversion uses photo_fast.mnn, with no refinement choice; photo_depth_vulkan.mnn is no longer packaged and must not be restored. The external runtime catalog now has seven model files.

Preserve the [DA360 MIT notice](../third_party/player-licenses/da360.txt), the existing Apache-2.0 depth notice and [adaptation details](../third_party/player-licenses/model-adaptations.txt). No checkpoint, ONNX/MNN payload, panorama or private comparison capture is included.

## 0.19.10 stereo panorama detail

360 panorama strength is separate from ordinary photos, remembered per image and defaults to 25% (0–200%). The persistent 4096×2048-per-eye base is supplemented by high-resolution stereo detail in the current viewing direction for eligible whole 2:1 originals at least 8192 pixels wide and compatible region-reading conditions. Missing detail falls back to the full stereo base as the viewer turns. It remains manual per picture and returns to 2D on image change; background-edge stretching is used, not planar layered fill. No claim of instantaneous whole-panorama maximum detail is made.

## 0.19.12 CPU/GPU selection

The shared video/depth_backend preference is available in global, playback and browser 2D-to-3D settings and applies immediately. In 0.19.12–0.19.13, older Adreno GPUs defaulted to CPU and newer ones to GPU. Since 0.19.14, no saved choice means CPU except for Space Pro (swan), which defaults to GPU; explicit saved choices retain priority. GPU video uses 384×224, CPU video uses 320×192 FP16 on two threads. Fast photo conversion uses the same existing 512×512 graph with the selected processor; DA2, panorama and portrait relief retain GPU inference. The unused 512×288 depth.mnn is no longer packaged and must not be reintroduced. Both it and photo_depth_vulkan.mnn are rejected runtime inputs.

PICO 4 unattended tests showed better picture/depth pairing and sustained frame rates, but CPU use raised core temperatures in a ten-minute run. Longer sessions, worn use and other headsets were not verified by that test. There is no all-device thermal or performance guarantee. First-time video/web/photo depth and AI-passthrough preparation now show a preparation message; it does not mean weights are downloaded. Model weights and compile caches remain excluded from public source.

## 0.19.13 CPU/GPU portrait matting

AI portrait passthrough has an alpha/matte_backend preference independent of depth_backend: CPU or GPU, shared by video and web pages and changeable during playback. Older GPUs default to CPU; newer ones retain GPU unless explicitly selected. CPU uses the existing RVM contract on two FP16 threads; there is no new weight file or NPU path. Still-photo portrait processing stays on GPU.

On older headsets, CPU matting defaults to a 30 fps cap; manually selected GPU keeps the 15 fps default. Automatic reduction is restricted to older-GPU matting and ignores the first five seconds. A cap is not achieved mask/video/XR throughput: displayed video frames remain paired to their masks, so video and matting rates have not been decoupled. Quest 2 unattended tests showed improvements with costs in headset frame rate at the higher cap; worn use, longer thermal behavior, PICO 4/Neo3/4 Pro and newer-headset CPU selection lack equivalent validation. Do not infer universal smoothness or a thermal guarantee.

## 0.19.14 depth interpolation and defaults

Video/web depth interpolation offers Off, Follow motion, Fit outlines and Blend (default). It operates on depth maps, not video-frame interpolation or the separate matting model. CPU video takes prepared frames in order with bounded backlog; GPU retains its own path. The default processor changes only when no preference is saved: CPU on all headsets except Space Pro (swan), which keeps GPU. Web and fast-photo depth share that selection; still-photo detail/panorama/portrait limits remain.

Motion matching, outline guidance and their blend add work. Quest 2/3 unattended tests showed higher 60 fps delivery, but full-4K Blend can lower throughput and some frames display one frame later; worn use, audio/video timing and PICO acceptance are not established. Web depth interpolation uses a dedicated worker except when web portrait matting is active. The existing seven-model catalog and external weights are unchanged. Separate research/matte_net training candidates, teacher outputs, datasets and server credentials are not part of this release source.

## 0.19.16 portrait model selection

New (test) is the default for video, web and photo matting. The lightweight network starts from RVM encoder weights and uses the existing tensor interface. It can retain more of a person and may also keep some background. Standard selects the recurrent RVM model. The two graphs have different hashes. Normal builds require both, even when only one is selected.

The [deployment manifest](../models/manifest/matte_lite.json) identifies the graph and converted file. The prepared-assets path verifies all eight runtime files. For conversion-based preparation, supply both matching files at the paths recorded in the manifest. This repository contains neither model weights nor training data.

Motion-aware interpolation is enabled by default for CPU and GPU matting. The new 60 fps limit and 40 fps default on newer devices are caps. Check the mask rate on the information page to see actual throughput.

## 0.19.17 optional portrait conversion

Whole-photo conversion runs locally with the regular photo pipeline. Enhanced portrait conversion uses a separate [Microsoft DAViD Depth Base model](../third_party/player-licenses/david.txt) in addition to the eight prepared runtime files. Conversion runs on the headset. The downloader asks for confirmation before fetching the model and can resume a partial transfer.

Supply `david-base-ae3fc2900b52.mnn` in `user://portrait_models/` or configure your own mirrors for the `/models/` path in [portrait_model.gd](../app/godot/scripts/portrait_model.gd). The expected file is 114,637,484 bytes with SHA-256 `ae3fc2900b5227cd2b26110bf5ca8013988cde9a6ab0a8553e8caefe76abd832`. The public build hides the enhanced option until a file or a mirror is available. Both conversion modes support `.splat` export.

## Hosting optional model downloads

The source distribution leaves the download lists empty. Configure your own authorized mirrors in `app/godot/scripts/scene_import/scene_gallery.gd` before testing network installation. `WORLD` and `MAINLAND` are plain file servers. `HUB` and `HUB_MAINLAND` are optional model hubs that are asked first; one that redirects, is slow or lacks a file is skipped for the next server. The catalogs under `app/godot/i18n/` describe the required file sizes and checksums. Use `listening_packs.json` for TinyASR, `narration_packs.json` for narration and voice cloning, and `panorama_models.json` for 360° photo depth. The two panorama graphs in the reference inventory are downloaded at runtime on Android. Keep them out of the APK. Downloads can resume and reuse verified files.
