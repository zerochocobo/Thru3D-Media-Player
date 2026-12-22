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

From the repository root on Windows with Python and Git, run these local checks before preparing dependencies.

```powershell
python -B tools/pcvr/check_shared.py --list
python -B tools/pcvr/parity.py --pinned
python -B tools/pcvr/test_parity.py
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

Preview staging exercises project assembly. Player mode builds the decoder and needs the complete dependencies. Extract the full output from `build/output/pcvr/<RunId>/`, keep `runtime/` beside `Thru3D-PCVR.exe`, start OpenXR and launch the executable. The Visual C++ x64 runtime and WebView2 are needed for the desktop components. Release uses the classic layout. Debug can switch layouts.

## Scope and privacy

The beta supports local libraries, stereo video, network sources and a WebView2 browser. Device-specific Android features, including the Quest Dolby Vision FEL path, are outside the Windows feature list. Hardware and site support vary. Test file operations with disposable media. Local deletions use the Recycle Bin. Remote deletions can be permanent.

Settings, browser state and caches live under `user_data/`. Keep it private. The public source ships with empty scene lists and diagnostic upload destinations. The Windows upload client returns a disabled result until a maintainer sets an endpoint. The upload test uses a loopback server. Review any exported diagnostics before sharing them.
