# Windows PCVR beta

[简体中文](PCVR.zh-CN.md) · [Source layout](ARCHITECTURE.md) · [Bridge inventory](PCVR_BINDINGS.md)

Run the player on a Windows x64 PC with an active OpenXR runtime and a connected headset. For streaming from a PC to the Android player, use [Connect to PC](BUILD.md#pc-streaming).

## Source layout

| Directory | Role |
| --- | --- |
| [app/godot](../app/godot) | Shared player, scenes, shaders, input and translations |
| [app/pcvr](../app/pcvr) | Windows entry point, platform adapters, decoder overlays, launcher and Windows release notes |
| [tools/pcvr](../tools/pcvr) | Local checks, project assembly and packaging |
| [app/pcvr/tests](../app/pcvr/tests) and [tests/pcvr](../tests/pcvr) | In-engine cases and host tests |

The Windows build stages a copy under `build/pcvr/<RunId>/app/godot`, applies the rewrites in `flat.py` and mounts the Windows scripts at `res://pcvr/`. Keep Windows changes in the adapters. The standalone project must still work without the PC toolchain. In a Windows project, `app/pcvr/release_notes.json` replaces the standalone notes. Each platform maintains its own four-language history.

## Check a clean checkout

On Windows, run these commands at the repository root with Python and Git. The download step caches and verifies web video dependencies under `tmp/pcvr-web-video/`. The isolation test reads the embedded Python archive. Repeat the download step if the cache is cleared.

```powershell
python -B tools/pcvr/check_shared.py --list
python -B tools/pcvr/parity.py --pinned
python -B tools/pcvr/test_parity.py
python -B tools/pcvr/web_video.py --download
python -B tools/pcvr/test_isolation.py
```

After editing shared scripts, run `check_shared.py --base HEAD` and inspect any `REVIEW` cases in `flat.py`. Fix any `BROKEN` replacement before staging. The parity check pins the reviewed public source trees, version and Android bridge signatures. After committing a change to those inputs, `python -B tools/pcvr/parity.py --candidate` writes a proposed snapshot to `build/output/pcvr/parity-candidate.json`. Review the differences and update `tools/pcvr/parity.json` and the [bridge inventory](PCVR_BINDINGS.md) together. A matching argument count alone does not establish feature support.

## Build and run

Use Godot 4.7.2 stable with matching Windows x86_64 templates, PowerShell, Visual Studio 2022 C++ Build Tools and the Windows SDK. The player also needs the [desktop decoder sources](../third_party/desktop-video), FFmpeg, Windows service helpers and their pinned toolchains. See [decoder.py](../tools/pcvr/decoder.py), [companions.py](../tools/pcvr/companions.py) and [vault/toolchain.json](../app/pcvr/vault/toolchain.json). Review the [third-party notices](../third_party/README.md) before redistribution.

This is a source snapshot. Supply the [external resources](EXTERNAL_RESOURCES.md), [model inputs](MODELS.md) and native dependencies separately. The optional Debug co-watch path also expects a WebRTC extension. Git revision builds read tracked inputs from the selected commit. Prepare any required local inputs in an isolated checkout and keep credentials, weights and binaries out of public commits. Local checks alone do not produce a runnable package.

```powershell
./tools/Build-PCVR.ps1 -Mode Preview -StageOnly
./tools/Build-PCVR.ps1 -Mode Player -Source Revision -Revision HEAD -BuildType Release
```

Preview staging exercises project assembly. Player mode builds the decoder and needs the complete dependencies. Extract the full output from `build/output/pcvr/<RunId>/`, keep `runtime/` beside `Thru3D-PCVR.exe`, start OpenXR and launch the executable. The Visual C++ x64 runtime and WebView2 are needed for the desktop components. Debug and Release both start in Modern and offer Classic in Settings → Display → UI layout.

## Scope and privacy

Windows supports WebView2, poster browsing, PDF files and comics, Insta360 originals and network disc images. Disc menus work on supported unencrypted DVDs and Blu-rays. BD-J and 3D Blu-ray menus are unsupported. To see your room behind a subject, first enable chroma key in your streaming software. Windows supports Dolby Vision Profile 7 FEL with hardware decoding on the GPU. It can play unencrypted VIDEO_TS and BDMV folders over WebDAV or cloud drives. WebView2 supports private windows, per-site data removal and compatible Edge extensions installed from the store or a local folder. Review permissions before installing. Stereo VR180 videos support optional automatic vertical alignment. Window mode and reverse playback are specific to standalone builds. Firefox extensions and spatial camera recording are available only on standalone headsets. Use disposable files for testing. Windows moves local deletions to the Recycle Bin. Deleting from an SMB share can be permanent. Windows also supports Galaxy Concert, DJI Osmo 360 series .osv video, Insta360 ONE X and ONE X2 .insp panoramas and local YouTube 360° (EAC) files. WebXR is available only on Quest.

Click the desktop player window to use the mouse and keyboard. Alt+Tab releases the mouse. Adjust sensitivity and shortcuts in the key mapping settings. The player applies your preferred audio and subtitle languages when a film opens.

Settings, browser state and caches live under `user_data/`. Keep it private. The public source ships with empty scene lists and diagnostic upload destinations. The Windows upload client returns a disabled result until a maintainer sets an endpoint. The upload test uses a loopback server. Review any exported diagnostics before sharing them.

## Audio and person segmentation

Windows shares the surround filters and scene settings with standalone headsets. Virtual surround is the default for 5.1 and 7.1 tracks. Match the scene places sound at the screen and speakers and also works with stereo tracks. Set the default globally, override it per film or choose separately for music. See the [SADIE / Resonance Audio notice](../third_party/player-licenses/resonance-audio-ears.txt) for the ear response data. Audio can stay anchored in the room as you turn. Windows also supports ear profile selection and Ambisonic playback.

P512, P640 and P768 use square inputs of 512, 640 and 768 pixels respectively. Supply the weights separately. See `tools/pcvr/inference.py` for file names and checksums.

New screenshots, recordings and loop clips go to `user_data/Captures`. Existing files stay where they are. Mounted drives such as CloudDrive2 support previews and full-length transcription and translation. Saving subtitles alongside a video creates a new file and never overwrites an existing one.

Saved A–B clips start at point A. Clips from stereo or 180°/360° videos include format metadata so other players can recognize the layout.

Play local and SMB videos in reverse from the playback controls. Reverse playback mutes audio and hides subtitles and comments. For discrete surround output, configure Windows for 5.1 or 7.1 speakers first, then enable speaker output in the player.

For Enhanced photo-to-3D models, point `THRU3D_MNN_SOURCE` at the MNN 3.6.1 source tree and make CMake and Ninja available on PATH. See `tools/pcvr/portrait.py`. Supply the portrait model separately.
