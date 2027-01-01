# Licensing scope

SPDX-License-Identifier: GPL-3.0-only

Copyright (C) 2026 FFSky Studio and contributors.

Unless a file or the provenance records identify a different license, project-owned application source, build tools and technical documentation in this repository are available under the GNU General Public License, version 3 only. The complete, unmodified license text is in the root `LICENSE` file. No warranty is provided, as described in that license.

## Why GPL v3

The native player bridge directly links libmpv and libavcodec. The recorded dependency build uses GPL mpv and FFmpeg with GPL/version3 enabled. Publishing the combined application under GPL v3 is the chosen route for the current implementation. This is a deliberate license choice for project-owned work, not a claim that the mere presence of an external model automatically determines the entire application's license.

Sources: [mpv Copyright](https://github.com/mpv-player/mpv/blob/master/Copyright), [FFmpeg legal information](https://ffmpeg.org/legal.html), and GPL v3 sections 1, 5 and 6 in [LICENSE](../LICENSE). The recorded revisions and build options, rather than an upstream repository's current default alone, determine the actual binary dependency profile.

## Third-party material

The project license does not replace third-party notices or claim ownership of upstream files.

| Component | License / treatment |
| --- | --- |
| libmpv / FFmpeg | Recorded GPL build; source revisions, build scripts and the project mpv patch are included/referenced. Upstream headers retain their notices. |
| Robust Video Matting | Upstream code is GPL-3.0. The project records its modified student weights as GPL-derived; no separate permissive grant for the actual weights is asserted. Keep its full license and modification provenance. |
| Depth Anything V2 Small | Upstream Small weights are Apache-2.0. The ONNX export and graph/MNN modifications are recorded separately. Other Depth Anything model sizes can have different licenses. |
| MNN / ncnn | Upstream Apache-2.0 / BSD-3-Clause respectively; preserve exact-version notices and the MNN modification record. |
| Godot | MIT engine and corresponding template notices. |
| Hand fallback meshes and texture | Unmodified MIT Godot OpenXR hand demo assets; full license and pinned upstream provenance in `app/godot/models/hands`. These glTF buffers are runtime visuals, not AI weights. |
| Godot OpenXR Vendors | External addon; preserve the addon and each vendor component's actual license. No vendor SDK binaries are vendored here. |
| AndroidX Media3 | Apache-2.0; retain applicable dependency/transitive notices when distributing an APK. |
| CodeLibs JCIFS | LGPL-2.1; keep its source/license obligations and those of transitive dependencies. |
| p115rsacipher adaptation | MIT; source and attribution in `third_party/p115rsacipher`. |
| Gradle wrapper | Apache-2.0; license and notice in `third_party/gradle`. |
| Belfast Sunset (Pure Sky) | Unmodified Poly Haven background, CC0-1.0; source and attribution are kept with the image. |
| Morning Sky / Kloppenheim 06 Pure Sky | Derived Poly Haven CC0 background; conversion recipe, attribution and derived-file hash accompany the image. |
| [The Milky Way panorama / ESO eso0932a](https://www.eso.org/public/images/eso0932a/) | Unmodified 6000 x 3000 image, [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/); full credit **ESO/S. Brunier** is shown in the background panels and About reader. The [image notice](../third_party/eso/NOTICE.txt), full license and provenance accompany the image. |
| TIFF / HDR / OpenEXR decoders | Original libtiff, libjpeg-turbo (including IJG notices), OpenEXR, Imath and libdeflate terms retained with five pinned source archives in `third_party/tiff` and `third_party/openexr`. |
| edge264-mvc | BSD-3-Clause; pinned source and original notice in `third_party/edge264-mvc`. |
| libbluray / libudfread | LGPL-2.1-or-later; pinned sources, adapter/build modifications and original license texts are retained. |
| USB filesystem backend | FatFs BSD-style notice, NTFS-3G GPL-2.0-or-later, and Apache-2.0 libaums BOT/SCSI adaptation notice; pinned archives and source lock in `third_party/usb`, native configuration and read-only adapters in `native/usb`. |
| CJK punctuation font subset | SIL OFL-1.1; renamed Noto Sans CJK SC bracket subset with source hash and notice in `app/godot/assets/fonts`. |
| Project-generated test fixtures | Synthetic images, patterns and audio; no private source media is included. |

RVM source: <https://github.com/PeterL1n/RobustVideoMatting>. Depth Anything source/model license: <https://github.com/DepthAnything/Depth-Anything-V2#license>. Model conversion and slimming scripts are retained in `tools/models`; excluded weights are not relicensed by this repository's declaration.

Names and branding identify this project. The software license does not promise trademark permission or endorsement by the project, device vendors or upstream authors.

## Source publication versus APK distribution

This repository is an application source snapshot. Model weights and compiled third-party libraries are excluded from Git. A clean clone cannot reproduce the current distributed APK until the required modified model and its appropriate modification form are made available separately. The original private media used during training is not distributed; this statement does not conclude what model-related corresponding source must include.

When distributing a covered binary, GPL v3 requires corresponding source through an applicable delivery method. A root license file and links to upstream projects are not, by themselves, a complete binary source offer. Supply the relevant preferred forms for modification, required modifications, interfaces, build/install scripts, exact dependency sources and applicable installation information. Keep each binary release associated with its source tag and model/dependency versions.

Vendor SDK terms, the actual combined binary, distribution-channel terms and any GPL exceptions must also be checked before claiming complete binary-distribution compliance. GPL permissions do not grant rights to third-party SDKs or private media. This source publication does not declare the existing store/testing APK fully compliant.

## Embedded OpenList

OpenList v4.2.6 and the JNI adapter are distributed with their AGPL-3.0 obligations. The original project-owned source remains GPL-3.0-only; the combined application must also satisfy AGPL requirements applicable to its OpenList component. GPL v3 section 13 permits combination with AGPL v3. Replacing the frontend does not remove those obligations. Keep the exact upstream revision, modified Storage.Addition serializer, adapter, Go module manifests, dependency notices and build/install scripts with the binary's corresponding source. See third_party/openlist/NOTICE.md and tools/environment/Prepare-OpenList.ps1.

The read-only BitQiu adapter incorporates code from [AList v3.68.0](https://github.com/AlistGo/alist/tree/v3.68.0/drivers/bitqiu) under AGPL-3.0-only. The China Mobile personal drive adapter uses the pinned OpenList drivers/139 package. Include both modified sources, their notices and the AGPL text in third_party/openlist with the corresponding source.

## Additional 0.14.0 components

Moonshine v0.1.5 retains its full upstream license; the selected Tiny Streaming en/ja/zh/de/es/ar models are explicitly covered by its MIT section, while enumerated legacy and TTS data have separate terms. The Git source publishes only preparation code, header and metadata. TinyASR source and models are Apache-2.0. The modified source is in `native/tinyasr` and its notices are in `third_party/tinyasr`, without weights. OkHttp/Okio retain Apache-2.0 notices, including the public-suffix attribution. Provider icon sources/derivatives retain GPL-3.0, AGPL-3.0, CC BY/CC BY-SA and original attributions under third_party/provider-icons; these terms apply to the respective assets and do not replace project-owned code GPL-3.0-only. Marks do not imply endorsement or a trademark grant.

Kuromoji/IPADIC 0.9.0 source/dependency metadata retain Apache-2.0 and the full IPADIC/NAIST notice in third_party/kuromoji. The reader/dictionary binaries are external build inputs; no license is replaced by project GPL. The auxiliary manga detector remains an excluded model with pinned provenance; see [comic resources](COMIC_READING.md).

## Browser and text decoding components

GeckoView retains MPL-2.0 and its pinned corresponding-source reference. yt-dlp and youtubedl-android retain their own notices, including applicable upstream/transitive terms; their presence does not grant website/media rights. ICU4J charset detection retains the Unicode/ICU license bundle. Project-owned source remains GPL-3.0-only; preserve exact third-party source/notices and model obligations for binary distribution. This source sync is not a completed store/APK distribution audit.

DVD navigation uses the pinned GPL-2.0-or-later libdvdread/libdvdnav sources and retained notices in `third_party/dvd/`. The root GPL-3.0 license text is unchanged. Additional in-app credits retain their upstream notices and provenance; TIFF IJG terms are published as `LIBJPEG-TURBO-IJG.txt`, without exporting internal README files.

Video and portrait depth and the fast still-photo depth model use pinned ZipDepth (MIT), with model attribution and a reference to the GPL-3.0 deployment approach. Still-photo refinement uses Depth Anything V2 Small (Apache-2.0). See `models/licenses/ZipDepth_MIT.txt`, `third_party/player-licenses/zipdepth.txt`, and [model transformations](MODELS.md). No model weight or private sample is included.

PP-OCRv6 Tiny text-detector metadata and the PaddleOCR/RapidOCR Apache-2.0 notices are retained under `third_party/text-protection` and `third_party/comic-ocr`. Weights are separately supplied and excluded. The 3D text-protection feature is disabled in 0.16.2; packaging does not grant rights to caller media or reopen the feature.

DA360 Small preserves MIT code attribution to the Insta360 Research Team and Apache-2.0 model terms through the retained depth/model notices. Weights are not published here. Gaussian raster/sort code adapted from ReconWorldLab GDGS retains its full MIT license under app/godot/addons/gdgs/LICENSE; project-owned integration remains GPL-3.0-only.
