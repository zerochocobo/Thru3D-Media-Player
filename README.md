# Thru3D Media Player

[简体中文](README.zh-CN.md) · [Changelog](CHANGELOG.md) · [中文更新日志](CHANGELOG.zh-CN.md)

[Offline release note authoring guide (Chinese)](docs/PLAYER_RELEASE_NOTES_FORMAT_CN.md)

Thru3D plays flat and immersive media on standalone Android headsets and on Windows through OpenXR. Both editions share a Godot player. The Windows edition is in beta.

**0.20.18** · Android versionCode **206**

Both store builds are 0.20.18. The PICO China store uses versionCode 207 and the Meta store uses 206.

| Target | Start here | Source |
| --- | --- | --- |
| Standalone headsets | [Quest, PICO and experimental Android OpenXR builds](docs/BUILD.md) | [Shared player](app/godot), [Android](android), [native code](native) |
| Windows PCVR beta | [Run on a Windows x64 PC with an OpenXR headset](docs/PCVR.md) | [Windows adapters](app/pcvr), [tools](tools/pcvr), [host tests](tests/pcvr) |

The [Windows PCVR beta](CHANGELOG.md#windows-pcvr-beta) plays Insta360 originals and DVD or Blu-ray ISO images from SMB shares, cloud drives and media servers. Use the controller ray in supported disc menus. BD-J and 3D Blu-ray menus are unsupported. Automatic stereo focus aligns 3D VR video where you look. On supported streaming setups, chroma key can reveal the room behind the subject. Windows also supports VR photos up to 16384 × 16384, Dolby Vision Profile 7 FEL with GPU decoding, and unencrypted DVD and Blu-ray folders on cloud drives and WebDAV. Its WebView2 browser can open up to four windows and keeps private sessions separate. Install compatible Edge extensions from the Microsoft Edge Add-ons store or a local folder. Review permissions before installation. Windows also supports Virtual surround, Match the scene and P512, a person segmentation model trained for 512 × 512 video frames. Click the desktop player window to use the mouse and keyboard. Alt+Tab releases the mouse. Adjust sensitivity and shortcuts in the key mapping settings. The player applies your preferred audio and subtitle languages when a film opens. For higher-resolution cutouts, choose P640 or P768. Windows also supports LogVar comments, comic covers and per-scene fill lighting.

On Windows, play local and SMB videos in reverse. For discrete surround sound, select 5.1 or 7.1 in Windows and enable speaker output in the player. Choose Enhanced when turning a photo into a 3D model to retain more detail in faces and clothing.

Minimum compatibility targets are **Quest 2** and **PICO Neo3**. Source/build compatibility does not establish hardware performance or interaction acceptance on every device.

**Building from source?** Provide your own download sites for the scene gallery and [on-demand models](docs/MODELS.md) for transcription, narration, voice cloning and 360° photo conversion. Online subtitle search needs a [subtitle relay](docs/LIVE_SUBTITLES.md). Diagnostic uploads are disabled by default. Galaxy Concert includes scripts and shaders. The complete scene needs [separate assets](docs/BUILD.md#galaxy-concert).

## Standalone headset features

- **PS5 streaming (beta)** supports up to 1080p60 on the same LAN. Enable Remote Play on the console, then sign in to PSN and pair from the toolbox. Play with VR controllers and on-screen shortcuts or a gamepad connected to the headset. Connecting wakes a resting PS5. You can enable VR controller vibration and use the right controller for DualSense motion input. Motion input is off by default. The headset can upscale PC and PS5 streams to 4K without changing the source resolution.
- Use the PS5 touchpad for left and right clicks, swipes and drags. You can set auto-run at full stick deflection, stream at 360p or 540p on slower connections and put the console in rest mode when you disconnect. For motion controls, choose a connected DualSense or the right VR controller in Settings. Six-axis input is off by default.
- **LogVar scrolling comments** work with local, SMB, DLNA, cloud and media server videos. Test and save the full server address in **Settings → Video → Danmaku** to enable automatic loading. Pick an episode once to reuse its provider for the series. Titles of hidden 115 files and locked favorites are excluded from automatic searches.
- Browse CBZ and CBR comics under **Books** in the local library. Covers come from an image named `cover` in the same or parent folder, or from the first page in reading order.
- Read comics in a vertical strip or wrap pages horizontally around you. Both layouts support narration and translation.
- Switch between continuous scrolling and page turns in vertical comics. Adjust stick scrolling speed from 0.5× to 4× or advance one screen at a time on long pages.
- Keep up to 1,000 imported scenes, each with its own fill light type, direction and brightness. Santorini Terrace supports screen edge feathering, mood lighting and reflections of the video in the pool.
- **Virtual surround** is on by default for 5.1 and 7.1 tracks. Choose **Match the scene** to hear sound from the screen and speakers in your cinema, cabin, attic, beach or concert. This works with stereo tracks too. Set a global preference, override it in a film’s audio panel or choose separately for music. **Stereo only** is also available. Dialogue stays at the screen as you turn. Choose an ear profile or take a 28-sound listening test. The player also supports Ambisonic audio in 360° video and simulates echoes from the layout of imported rooms.
- All four cinemas have redesigned seats, lighting and carpets. The default Grand seat puts the screen center at eye level. Seat numbers and saved choices stay the same.
- Watch your own flat videos on three synchronized screens in **Galaxy Concert**. Wave a glow stick to lead the crowd or combine flames, spark fountains, smoke jets and lasers at the console in front of you. Also available on Windows PCVR.
- Use **WebXR** in the built-in Quest browser. Enable “VR websites” under General in browser settings and restart the app. Approve each site on first use and press the left controller’s menu button to exit VR. This option is off by default.
- Adjust sharpness, denoising and super resolution separately for PC streaming. Sharpness and denoising also work during 2D-to-3D conversion or AI passthrough.
- **Window mode** on Quest and PICO lets you move a video between immersive playback and a system window without losing your place. Open local files, SMB shares, cloud drives and media servers. Quest and PICO Space Pro support stereo and 2D-to-3D in a window. PICO 4 and PICO 4 Ultra show one eye until you return to immersive playback. Window mode on PICO 4 Ultra has not been verified on hardware. The generic OpenXR build has no window mode. Quest and PICO Space Pro windows also support MVC (MKV and progressive TS/MTS), frame-sequential 3D and spatial video up to 1080p per eye. Insta360 and DJI originals that require stitching play only in immersive mode.
- On Quest and PICO, switch between immersive and window modes while reading or listening to supported TXT, EPUB, MOBI and AZW3 books. Your place, font size and narration speed carry over.
- Play compatible local and SMB videos **in reverse** from the playback bar or More. To reverse temporarily, hold grip and trigger and push the stick down. Release to return to the previous state. Reverse playback mutes audio and hides subtitles and danmaku. At 8K it runs at reduced resolution and 15 fps.
- Enable **Auto Vertical Alignment** in Stereo View to correct height differences between the eyes in stereo VR180 videos. It is off by default. Adjusting vertical alignment manually turns it off.
- Switch between **Modern** and Classic in Settings → Display → UI layout. Modern is the default. Anyone who has chosen Classic keeps it after an update. Modern shows 18 file cards per page. Hover over source icons to see labels, customize the playback and photo toolbars, or drag a menu corner to resize it from 70% to 130%. The player remembers the menu size. Modern lets you select colors and panel materials independently. Pearl and Solid are the defaults. Frosted glass blurs the 3D scene behind panels. In passthrough, large panels become translucent without blurring the room.
- Configure **Automatic mode matching** in Settings → Video. Filename matching and frame analysis are on by default. Aspect ratio guessing is optional. Recheck the video during playback if the opening was inconclusive. Your manual selection takes priority.
- View JPEG, PNG, WebP and HEIC pictures at up to 8192 × 4096. Fisheye photos, stereo 180° and 360° photos and mono 180° photos can reach **16K**. Keep the photo open while the full image loads. The preview stays visible if memory or storage runs low.
- Choose both eyes, left or right separately for screenshots and recordings. Capture the current view of 180°, 360° or fisheye video as a flat 16:9 photo.
- Tap either side of a comic, magazine or PDF to turn pages in the selected reading direction. Tap the center for controls. For regular photos, enable **Tap photo sides to switch** in photo browsing settings.
- The scene importer simplifies and merges complex geometry to preserve walls and furniture. It scales scenes automatically and allows manual adjustments from 0.01× to 100×.
- Crop scene decorations and soften their edges without changing the original file. Convert opaque pictures to stereo with 10%–200% strength, saved per scene.
- Hold grip and trigger and push the stick up to play at 1.5×, 2× (default) or 3×. Release to resume normal speed. Set intro and credit skips separately for a folder or season, up to five minutes each.
- Install Firefox extensions from the browser toolbar after reviewing permissions. Some desktop extensions are incompatible. Private windows leave no history and clear their cookies and sign-ins when the last private window closes.
- Use perspective correction to straighten lines near the center of full-width side-by-side VR180 video when zoomed out. On headsets it cannot run alongside denoising, super-resolution or frame interpolation.
- Play original Insta360 **.insv** files from the X5, X6, ONE X and ONE RS 1-Inch locally or over the network. For two-file recordings, keep both lenses in the same folder. The player stitches up to 8K 360° video during playback. Horizon leveling and stabilization are on by default. A matching .lrv preview can help when the headset cannot decode both streams. The player aligns nearby objects along the seam and balances the two lenses. Very close objects can still appear misaligned.
- Play original **.osv** videos from DJI Osmo 360 and Osmo 360 II. The player stitches both lenses into a panorama and levels the horizon when stabilization is on. Open Insta360 ONE X and ONE X2 **.insp** photos as stitched panoramas. Both features also work on Windows PCVR.
- Select YouTube mode for local YouTube 360° (EAC) videos. The player remembers your choice of 2D, side-by-side 3D or top-and-bottom 3D for each video.
- Play Dolby Vision Profile 7 FEL with dual-layer hardware decoding and enhancement-layer reconstruction for SDR output. Enabled by default on first-generation XR2 headsets. Verified on Quest 2, Quest 3 and PICO 4. Media details show FEL or MEL and enhancement-layer status.
- Mirror VR video horizontally or vertically. The player remembers the choice for each video and swaps eyes automatically when mirroring horizontally to preserve stereo depth.
- Adjust stereo size per binocular VR180 or fisheye video. Hold the right grip and move the stick horizontally, or assign a shortcut. Recenter immersive video to your current head pose.
- Pinch to aim and release to teleport in supported scenes, or push and pull to fly. Tilt the view in Wizard’s Attic and Christmas Cabin by up to 90°.
- Stream full-screen side-by-side 3D with full or half width, eye swapping and a 3840 × 1080 option. Ray mouse control is unavailable in this mode.
- Enable head following for the current session to move the stream, standalone keyboard, picture-in-picture and AirPlay windows with you. It starts off each time you launch the player.
- In **Toolbox → Connect to PC (beta)**, pair with Sunshine or another Moonlight-compatible host on your LAN. Stream at up to 4K with full-resolution 2D-to-3D, select a region or use a curved screen. Bluetooth keyboards, mice and touchpads are forwarded automatically. Pause mouse control, use hands or gaze, or forward a gamepad. See [build dependencies](docs/BUILD.md#pc-streaming).
- Each PC streaming session starts in mouse mode. Use both VR controllers as one Xbox gamepad or switch to an external gamepad. PC and PS5 streams both support Thru3D and ZipDepth for 2D-to-3D conversion.
- Choose a compact Windows or Mac keyboard for each computer. The floating keyboard has arrow keys, F1–F12 and modifier keys for repeated shortcuts. Compatible headsets also offer system or built-in Chinese input. Swap the trigger and A/X mouse buttons or lock hand input while gaming. When you disconnect, keep the Sunshine session running or confirm that you want to end it. Scene audio resumes on disconnect.
- Resize projected PC and browser screens in cinemas and on the beach by dragging a corner or holding the grip button and moving the stick. Floating browser windows remember size and zoom separately for portrait and landscape.
- Place a matching XML file beside a video to enable optional scrolling comments (danmaku) on local storage, SMB shares, cloud drives and USB. For example, pair `Movie.mp4` with `Movie.xml`. Comments are off by default.
- Keep horizontal surround comments clear of the picture by placing them all around it, above and below it, or on just one side (top or bottom).
- Assign controller shortcuts for screenshots and stepping one frame forward or back in flat and immersive videos. One- and two-second skips automatically use precise seeking.
- Sign in to 115 using **Client** to unlock hidden files with your security key. Hidden videos stay out of playback history. Hide the files again or exit the app to end access.
- Remove black bars from 2D, converted 3D and native side-by-side or top-bottom videos. Automatic cropping tries to keep burned-in subtitles visible. Manual trimming remembers each edge per video. Both eyes use coordinated crops. The feature starts off.
- Set screen appearance and ambient lighting separately for videos, web pages and PC streams. **Radial stretch** extends colors outward from the picture. AI passthrough shares the **Keep background** setting across all three.
- Cinemas, Private Beach, Wizard’s Attic and compatible imported scenes support independent reflected screen light. Cinemas and the beach suspend regular ambient glow and screen extension.
- View photos in the same scenes and panoramas as videos, change cinema seats or use Photo Wall and Memory Space. Recent playback now includes 3D model previews, book and comic covers, and reading progress.
- With [file management](docs/LOCAL_FILE_MANAGEMENT.md) enabled, assign controller shortcuts to move local or SMB videos and photos to Deleted and undo the move. Both shortcuts start unassigned.
- Paste a [media server](docs/MEDIA_SERVERS.md) URL or enter the protocol, host and port separately. Emby, Jellyfin and fnOS also let you set a client name and see why a server declined a connection. Search and favorites span all libraries on the selected server, including series and collections.
- **Stash** supports collections, favorite performers and multi-file playback. Playing another file temporarily changes the primary file on the server. Normal playback restores it, but a forced exit can leave it changed.
- Set a frame as the video preview. Clearing playback history keeps the previews. Immersive photos preload in both directions. The adjustable 2 GB network photo cache respects history privacy settings and can be disabled.
- Mark actors as favorites in Emby or Jellyfin and browse their titles under Favorites → People. Jellyfin resumes from the more recent of the local and server positions.
- Experimental HTC VIVE Wave support in the OpenXR build includes Focus 3 controller bindings and a display fallback for browser and cloud sign-in pages. Headset verification is pending.
- Measure distances with the **Toolbox** spatial ruler. On compatible headsets, capture a 360° panorama (beta) or save stereo photos as side-by-side JPG, spatial HEIC or both. Take another shot while the last one saves. Adjust blur, fill light and skin smoothing, then open the thumbnail for 3D review and return to the viewfinder. Record full-width side-by-side 3D MP4 video with optional audio. Resolution and support for 30 or 60 fps depend on the headset.
- Regular photos start in 2D and remember your 3D preference. On PICO Space Pro, Smart mode uses fast depth while you flip through photos and refines the current image when you pause.
- Keep the magnifier open at the same zoom while turning pages in comics and PDFs or browsing photos. It starts on the right and faces you.
- Draw in space with your hands or controllers. Pick a brush on your wrist, resize or rotate with both hands, save drafts and export GLB files. You can also place Gaussian splat models (SPLAT, SPZ, SOG and PLY) in a scene.
- Find subtitles by title, season, episode and language, then use the downloaded files offline. [Live subtitles](docs/LIVE_SUBTITLES.md) can also transcribe speech locally in 74 languages with TinyASR or the optional 240 MB SenseVoice model.
- Live captions can start only when a video has no subtitles, or for every video. Auto-start is off by default. Translated captions show the original text when a translation is missing. Turn live captions off to remember that choice for the video.
- In **Toolbox → Subtitle translation**, queue local, SMB or cloud videos without starting playback. Pause, retry or translate again using the same transcript. Save downloaded subtitles or separate source and translated SRT files beside the video with file management enabled.
- Use Microsoft without an API key or verify your own OpenAI-compatible translation service, including Ollama. With automatic live captions, a custom service uses only the selected model. Full-video jobs can use a separate model and retry missing lines before falling back to Microsoft. See [what gets sent and how to clear records](docs/LIVE_SUBTITLES.md).
- Move, resize or curve a **Free screen** in the Private Beach or hidden screening room. Press or hold − and + for fine adjustments to flat-screen size and distance. Dynamic resolution and fixed foveated rendering for supported scenes can be switched independently.
- Rotate flat videos manually on the upright screen or in Christmas Cabin. The player remembers the rotation for each video. In Picture quality mode the playback bar shows source and output resolution, frame rate and per-eye dimensions.
- [Copy local files](docs/LOCAL_FILE_MANAGEMENT.md) to SMB, WebDAV, 115 Open, Baidu Netdisk, Aliyun Drive, 123 Cloud Drive or OneDrive. Create a destination folder as you copy.
- In [Settings → Network](docs/MEDIA_SERVERS.md), check connection speed and set separate HTTP proxies for web browsing and playback. You can bypass local networks or specify direct connections. Restart the app to apply proxy changes. Cloud drive downloads use a separate connection.
- Switch between **Grand**, **Scope** and **Studio** without interrupting playback. Pick a seat on the map in [Halls & seats](docs/EXPERIMENTAL_CINEMA.md). Each hall remembers your seat and screen settings. Tilt the view from 0° to 90° to watch sitting up, reclining or lying down.
- Find a [Komga bookshelf](docs/MEDIA_SERVERS.md) on your local network, browse series and reading lists, and sync your place in comics, PDFs and EPUBs. Choose comic or book mode. Save series or individual books as favorites, optionally sync them to your account, or pick a random book from the current results.
- Play common audio layouts up to 7.1 with reduced clipping on stereo downmix. The info panel shows both source channels and actual output. Videos can switch tracks if one is unsupported. Standalone playback includes `.opus`, `.mka`, `.ac3` and `.eac3` files.
- In 3D video, show subtitles in both eyes or just one. On a flat 3D screen, adjust how far the subtitles appear in front of the picture (up to 60%, default 30%). Preview high-contrast text styles and a translucent black background against light and dark scenes.
- Crop a picture-in-picture image by dragging any edge with the trigger or a pinch. Screenshots and recordings keep the crop. Choose **Restore full image** to undo it.
- Turn a whole photo into a 3D model on the headset, or use Gaussian splatting for a portrait with or without its background. Pick up the result in Model Viewer and export it as `.splat`. Portrait mode requires an [optional 115 MB model](docs/MODELS.md).
- Pick up shells and write in the sand on Private Beach. Waves wash away marks near the water. Adjust or mute the surf independently. The beach remembers your setting. Eleven Wizard’s Attic rooms feature changing skies, weather and spatial sound. Props move aside during playback. See [scene resources](docs/EXTERNAL_RESOURCES.md).
- Set separate primary and fallback languages for audio and subtitles from 27 choices. Prefer original audio or match subtitles to the app or system language. Manual selections and saved tracks for each video take priority.
- Drag the white dot below the controls to move a full-size flat photo, picture-in-picture window or AirPlay window. Push or pull to adjust its distance.

- Set up a flat screen for video or a browser window with its toolbar hidden. Choose rounded corners, feathered edges, outlines, neon, or one of four TV cabinets. Adjust the backdrop and ambient lighting in [Scene settings](docs/SCENERY.md).
- Cast photos over DLNA to open them directly in the photo viewer. For flat 2D videos and photos, you can enable wrist rotation and twist the controller while holding the grip.
- The experimental OpenXR build supports Play For Dream YVR 1, YVR 2 and MR. On YVR, opt into **Sharp VR video (test)** for 180°, 360° and fisheye video. It offers a vertical flip and falls back automatically if the runtime rejects the layer. See [OpenXR dependencies](docs/BUILD.md).

- Play complete Blu-ray folders (BDMV) in 2D or 3D through a disc entry, including SSIF fallback when paired M2TS files are empty. Local/SMB playback was verified on Quest 3; cloud support depends on the provider and 115 folder opening timed out under rate limits. See [disc/source limits](docs/MEDIA_SERVERS.md).
- Open web pages on the cinema/beach big screen by preference, and return to their original big screen after Play (Beta). See [browser display behavior](docs/WEB_BROWSER.md).
- On PICO Space Pro, switch between eye and hand pointing on the bottom bar for the current session. Pinch and move one hand toward or away from you to adjust screen distance, immersive depth or panel distance. Pinch with both hands to resize video. Use the white dot below movable panels and browser windows with hand tracking, head pointing or a mouse. See [input controls](docs/INPUT_AND_VIEWING.md).

- Depth interpolation for video and web 2D-to-3D: Follow motion, Fit outlines, Blend (default), or Off. This improves depth alignment rather than creating extra video frames, with a processing cost. See [depth behavior and limits](docs/MODELS.md).
- During network playback, see read speed, buffering and Wi-Fi status. Where available, the player shows upstream and local proxy reads separately.

- AI portrait passthrough defaults to a lightweight in-house model, **New (test)**. The latest version improves separation of people in group scenes. Switch back to **Standard** at any time. Video and web matting support CPU and GPU processing. Motion-aware mask interpolation is on by default. The adjustable limit goes up to 60 fps, with actual performance depending on the device and content. See [model requirements](docs/MODELS.md).
- Media-server and password-based cloud sign-in forms can switch to the headset's system keyboard, including Chinese input, where available. See [account input](docs/MEDIA_SERVERS.md).

- Choose CPU or GPU depth inference for video/web 2D-to-3D and quick photo conversion. With no saved choice, CPU is the default except on PICO Space Pro, which defaults to GPU. CPU video uses a smaller model; quality photo and panorama models retain their GPU paths. See [backend limits](docs/MODELS.md).
- Compatible VR700 runtimes on QIYU Dream Pro and MIX offer default-on Sharp Display and passthrough, with a restart after switching. MIX tries color and falls back to monochrome; color output has been reported, while image scale remains under investigation. See [runtime scope](docs/INPUT_AND_VIEWING.md).
- On the stock QIYU runtime, PC streaming offers Shadow lift for dark scenes. Dynamic resolution stays off to prevent stereo misalignment.
- The model viewer provides an interaction lock, horizontal one-hand rotation and two-hand move/scale; close one-hand pickup reduces accidental grabs. See [model controls](docs/SCENE_DECOR.md).

- Edit compatible GLB joints with a controller, pinch or sliders; save named poses and keep a separate pose for each placed decoration. Original model files stay unchanged. See [models and poses](docs/SCENE_DECOR.md).
- Lock bare-hand gestures while watching a floating browser page, then raise a hand to unlock; controllers remain available. See [browser controls](docs/WEB_BROWSER.md).
- Baidu Netdisk playback can read through up to three connections, falling back to one when rejected. Actual speed depends on service and network limits; verification so far is local. See [media sources](docs/MEDIA_SERVERS.md).

- Skeletal GLB animations in the model viewer and per-decoration actions: action selection, looping/shuffle, scrubbing/reset, 0.2×–4× speed and a 10:1 viewing scale. FBX and Gaussian files retain their separate support limits. See [models and animation](docs/SCENE_DECOR.md).
- Automatic 2D-to-3D conversion applies to videos up to 4K. For higher resolutions, turn it on manually and the player remembers your choice for that video.
- 4K full resolution for video 2D-to-3D (up to 3840×2160 per eye) defaults to on for Adreno 7xx and newer GPUs and off elsewhere. It may cause dropped frames or prevent frame interpolation. Rotated video screens keep horizontal stereo disparity. Immersive alignment/depth controls can swap controller hands. See [viewing controls](docs/INPUT_AND_VIEWING.md).
- 360 panorama stereo has its own remembered strength (25% default) and view-dependent high-resolution detail over a persistent full stereo base. See [panorama scope](docs/MODELS.md).

- 360 panorama photo-to-3D with cached DA360 depth maps and first-use preparation feedback; for eligible approximately 2:1 non-stereo pictures in 360 mode. OpenCL and a reduced-resolution Vulkan graph are supported; standard photos on Vulkan-only headsets use ZipDepth fast mode. Weights are external source-build inputs. See [model/backend scope](docs/MODELS.md).
- Gaussian splat viewing: open PLY (including compressed PLY), SOG, SPZ and SPLAT from supported local/SMB/cloud sources and rotate or resize in the model viewer. The product White Bear Store sample is an external experience asset. See [viewer limits and provenance](docs/SCENE_DECOR.md).

- Scan selected folders in **Local files** and browse videos, photos, music, books and models in a grid or a poster view with NFO metadata. The library checks for changes in the background and keeps your favorites and scroll position. Rescan from the top right in either view and follow progress as covers update in place. See [library details](docs/MEDIA_SERVERS.md).
- Recent history holds 256 items and prioritizes the last 32 videos. The 1 GiB thumbnail cache protects recent previews. Per-video settings grow with available storage and have no fixed item limit.
- GLB/FBX model viewer with actual-size references and its own line-drawn background; rotate/scale models or keep them in My Items. Compatible hand tracking supports pinch grabs and two-hand transforms in the viewer and decoration. Model payloads are supplied separately. See [models](docs/SCENE_DECOR.md).
- Use a Bluetooth mouse on compatible PICO headsets, including Space Pro. By default, left-click selects and right-click acts as Grip. Hold the right button to move a panel or flat screen and scroll while dragging to adjust its distance. Buttons can be remapped. Space Pro also supports gaze pointing with permission and PICO system pinch input. See [input controls](docs/INPUT_AND_VIEWING.md).

- PikPak (Beta): official in-headset OAuth/PKCE sign-in, folder browsing and original-file playback. Free accounts currently allow about 5 GB/day through third-party apps. See [cloud and media servers](docs/MEDIA_SERVERS.md).
- Frame-sequential 3D (FS3D) and compatible progressive Sony MVC transport streams, with source/frame-rate limits and 2D fallback for interlaced MVC. See [stereo codec scope](docs/BLURAY.md).
- Encrypted browser login storage/autofill, two-row toolbars for wide windows, and remembered cinema-toolbar placement. See [browser controls](docs/WEB_BROWSER.md).
- Emby/Jellyfin/fnOS Media featured banners and Latest rows, page-scrolling media details and lower-cost loading for large poster libraries; up to four compatible animated covers/chapter thumbnails play together.

- Optional green/blue-screen ChromaKey passthrough, with tolerance, edge smoothing and spill suppression; mutually exclusive with the built-in Alpha-mask mode. See [passthrough](docs/VR_PASSTHROUGH.md).
- VR video Space lock fixes the viewing sphere in space as you move. Position, zoom and focus controls show their locked state; it is off by default. See [viewing controls](docs/INPUT_AND_VIEWING.md).
- Emby/Jellyfin chapter thumbnails, seek-bar markers, chapter jumps and current-chapter information, plus Emby BIF/Jellyfin Trickplay seek previews with chapter-image fallback. See [media servers](docs/MEDIA_SERVERS.md).

- Window passthrough with a remembered frame in compatible video, library, browser and image modes. See [passthrough controls](docs/VR_PASSTHROUGH.md).
- Horizontally curved browser pages (0–180°) on compatible runtimes, a download list and selection mode for text, compatible media and links. Blob streams cannot be saved. See [browser controls](docs/WEB_BROWSER.md).
- Scene Gallery categories and movie-themed recommendations, My Scenes favorites/personal tags with batch editing, and up to 16K panorama scene import on compatible devices.

- Controller settings grouped by activity and left/right controller buttons, with separate layers for combinations and existing custom bindings preserved. Roaming and decoration pages show fixed controls.

- FN Media (fnOS) servers: local discovery or manual setup, sign-in, poster browsing, movies and season-based episodes, with compatible original-video playback. See [media servers](docs/MEDIA_SERVERS.md).

- Scene decoration: place your GLB/FBX models or JPG/PNG/WebP images in imported scenes, panoramas, black and passthrough backgrounds. Move, rotate and scale objects with the controllers; each context keeps its own layout. Built-in 3D scenes are excluded. See [decoration and model limits](docs/SCENE_DECOR.md).
- View compatible models, open them as a scene, or place them in the current scene from the library’s 3D Model filter. Imported scenes have remembered coarse and fine size controls spanning 1/40×–40×, with a reset button.

- Monochrome Film picture plugin with Standard, Film Noir and Soft styles, adjustable grain and per-video memory, including 2D-to-3D playback. See [picture plugins](docs/PICTURE_PLUGINS.md).
- Reading paper/image backgrounds, page-turn animation and sound options, narration voice preview and saved cloned voices. Five original wand choices are shared with Wizard’s Attic when reading there; model/material assets are supplied separately.
- Media-server poster hover previews and optional automatic animated-cover playback; VR180/360° zoom out to about 0.25× and an imported scene capacity of 256.

- Spatial reading for compatible EPUB, MOBI, AZW3, TXT and PDF from local, SMB, cloud and DLNA sources, with controller/hand page turns, bookmarks, search, read-aloud, typography and per-book reading time. See [reading source scope](docs/BOOK_SOURCE.md).
- New profiles start on the **Santorini Terrace**. Move the screen, switch between dusk and night, or toggle pool reflections. Find Christmas Cabin on the second page. Watch the snow, play music, arrange gifts and adjust the screen. Wizard’s Attic has 12 redesigned rooms, starting with Clocktower Observatory. Existing scene choices are retained. [Scene assets](docs/EXTERNAL_RESOURCES.md) are supplied separately.
- Play songs from library folders, add several songs to playlists, and filter Favorites by books or music.
- Screen-adjustment ground grids, interpolation frame-rate readouts, and independent cloud-account browsing and cancellation.
- Offline experience-folder implementation; demo videos, photos and sample books are separate assets. See [external resources](docs/EXTERNAL_RESOURCES.md).

- Library preview shape: crop to fill or preserve the whole picture in newly generated previews.
- Optional pause before URL-based web video resolution, with playback starting at the paused position; off by default.
- Grip-triggered playback pointer rays for moving or corner-resizing the screen, with idle fade.

- Anime4K picture plugins for compatible 2D animation, with per-video modes/tiers and load protection. See [picture plugins](docs/PICTURE_PLUGINS.md).
- **Frame Interpolation (Beta)** supports playback up to 2× for 24/25 fps video and 1.75× for 30 fps video. It resumes when you return to a supported speed and tries again after you close a demanding menu. Source size, depth processing and device load still matter. Choose either interpolation or Anime4K.
- Video/web 3D Convergence and Foreground Scale controls, plus direct sibling-folder navigation across supported storage sources.

- GuangYaPan cloud sign-in, browsing and compatible media playback directly on the headset.
- APNG and animated WebP media-server artwork, with hover playback, full-size previews and animated detail backgrounds.
- Flat frame edges for video and webpage 2D-to-3D in Stretch edges and Layered fill modes; on by default for new settings, without changing photos.

- Optional browser Picture Quality Mode for focused regions or whole pages, with sharpening and denoising settings independent of video playback.
- Optional Bilibili on-demand Playback Beta VR danmaku, with surround and vertical-text rain modes, transparency and picture-occlusion controls.

- Local/SMB/DLNA media preview prefetching, progressive photo 3D with fast/quality modes, and picture controls on compatible real-time 2D-to-3D video paths. Enhancement and upscaling remain subject to device capabilities and GPU load.

- Per-video picture quality and color settings: Settings and the control bar open the same current-video panel. New videos use factory values or optional reuse of the last picture settings, including across app restarts. Saving follows per-file privacy preferences.
- A media-library folder tree for deep paths, with account-specific sources in recent items and favorites.

- Browse offline release notes in all seven interface languages. The library and About filter entries by headset and distribution channel and mark unread updates.

- Picture quality mode for compatible video, including supported fisheye and AI person passthrough paths: adjustable sharpening, denoising and FSR 1 super resolution. See [picture controls](docs/INPUT_AND_VIEWING.md).

- Configurable external keyboard/gamepad controls with head aiming, improved OpenXR rendering and QIYU controller support. See [input and viewing controls](docs/INPUT_AND_VIEWING.md).
- Vulkan photo 3D with a dedicated depth graph and reusable photo depth maps. See [GPU/model scope](docs/MODELS.md).

- In [Scene settings](docs/SCENERY.md), let the picture extend beyond the screen or cast a soft glow around flat videos and web pages. Set a separate wrap angle from 0° to 180° for each effect.
- Library quick access and browser bookmark thumbnails.
- Thunder Cloud Drive (Beta) with original-quality playback for compatible media. Imported scenes can keep their own lights and remember a fixed screen position.

- Bilibili Play Beta for compatible live streams and on-demand quality selection. See [browser scope](docs/WEB_BROWSER.md).
- Automatic focus for supported immersive stereo video, view-following subtitles and per-photo color grading.

- Browser focus with free-region selection and page-based video framing. See [browser scope](docs/WEB_BROWSER.md).
- Current-folder filters and adjustable subtitle transparency, with external SRT and ASS on supported Blu-ray ISO and MVC MKV playback.
- External subtitles include TTML and SBV. For flat video, load SUP or IDX+SUB picture subtitles and choose a language from a multilingual IDX file. Emby and Jellyfin can also load a SUP file alongside the video.

- Import compatible GLB and Unity scenes from My scenes, with a customizable entry point, movement and flying in supported 3D environments. In standard downloaded or imported 3D scenes, tilt your view from 0° to 90° to watch while reclining or lying down. Walking or flying levels the view. See [scenery](docs/SCENERY.md).
- Open compatible ordinary webpage videos in the built-in player and resume the original page after returning. See [browser scope](docs/WEB_BROWSER.md).
- HDR-to-SDR playback control and manual focus distance for supported immersive stereo video.

- Photo slideshows with cut, crossfade, soft wipe and depth dissolve. A hand-model visibility setting is available for VR viewing.

- Expand AirPlay mirroring into the regular player with compatible 3D, person passthrough and live captions, then return to the original mirror window. See [AirPlay scope](docs/AIRPLAY.md).
- [Lightweight transcription](docs/LIVE_SUBTITLES.md) uses TinyASR for films and AirPlay mirroring. Download packs as needed for 74 languages.
- Real-time 2D-to-3D for supported animated photos and standalone VOB playback, including listings in 115 and OpenList.

- Session-only viewing-hand lock, independent photo default/last-mode memory and a 180-degree video rotation preset.
- Bounded Alpha mask scheduling and interpolation. XR eye-buffer sizing follows the startup display-quality setting.

- AI GPU compatibility with OpenCL preference and Vulkan fallback, lossless internal image transfers, linked flat-video screen-edit locking and optional passive status display. See [GPU/model scope](docs/MODELS.md).
- Shared browser/global controls. Quest-tested Featured Beta paths include Niconico, TikTok, Instagram Reels, Internet Archive, TED Talks and Dailymotion. Foreign-site Beta starts from supported in-page controls. See [current site status](docs/WEB_BROWSER.md).

- Browser history shortcuts and two-step restart/quit actions with session usage information.

- Photo autoplay from the final displayed image, continuous photo rotation/upright layouts and continuous screen curvature, including eligible horizontal/vertical/spherical video modes.
- Beach-cinema integration with day/night, sun/moon and handheld-firework controls. Public Git excludes scenery/model/media payloads; see [scenery preparation](docs/SCENERY.md).

- Pure-page browser view with preserved page interaction, browser fullscreen without automatic native handoff, and experimental in-page playback. Existing media-server manual buttons retain original-page return.
- Optional globally remembered AirPlay password requirement; pairing without a user-entered code is the default. See [AirPlay scope](docs/AIRPLAY.md).

- Experimental browser-page/focused-region 3D and person passthrough; independent AirPlay mirror windows and shared DLNA/AirPlay reception controls. See [browser effects](docs/WEB_BROWSER.md) and [AirPlay scope](docs/AIRPLAY.md).
- Scoped Bilibili, Weibo, Tencent, Mango and Douyin Play Beta routes; global playback-speed memory, corner rotation and cinema resizing.

- Six UI palettes plus custom background/accent/text colors, with preview, quick switching and remembered choices; media and subtitle colors stay independent. See [appearance](docs/APPEARANCE.md).
- 123 cloud drive through official OAuth, round-based video shuffle and adjustable comic narration/audition speed; earlier neighbour 3D preparation for photos and reading.

- Per-eye video aspect presets, independent cinema curvature and globally remembered video/photo 3D position; adjustable photo edge feathering.
- Optional offline Quest Chinese input with a reproducible Apache-2.0 pinyin dictionary; configurable seek steps and server playback-report intervals. See [input and viewing controls](docs/INPUT_AND_VIEWING.md).

- Unified scenery previews and a shared private panorama library with independent global/photo choices; optional default video 3D and last-mode reuse. See [scenery](docs/SCENERY.md).
- Live captions for eligible seekable DLNA casts, subtitle filename filtering and privacy-controlled Emby/Jellyfin playback reporting.

- Optional below-screen subtitles are off by default. Your choice carries over when you change videos or restart the player. Temporary immersive-video passthrough pauses playback in a single-source-eye globe with a head-following exit. See [temporary passthrough](docs/VR_PASSTHROUGH.md).
- A global switch controls filename-triggered passthrough.

- Optional dual text subtitles with independent timing/narration selection; compatible external Android video opening with scoped URI access. See [external playback](docs/EXTERNAL_PLAYBACK.md).
- Adaptive photo/portrait neighbour caching, bounded large-image processing and contextual photo controls; eligible mono/stereo 360° AI passthrough.
- Expanded still/animated image formats and camera RAW, plus Emby/Jellyfin photo albums; see [format and decoder scope](docs/IMAGE_FORMATS.md).
- Browser region focus and in-headset cloud login windows, PGS tint choices, optional VR gauges and a credited Milky Way panorama.
- Video 3D strength defaults to 100%. Adjust it from 0% to 200%, or up to 300% with the extended range. Photos still top out at 200%. Both eyes share the shift by default, or you can shift just one eye. Keep the background in passthrough and preserve the frame when switching modes.
- Video and web 2D-to-3D use the Thru3D depth model by default. Switch to ZipDepth for landscapes or interiors. Both support layered fill, edge stretching and stabilization within a shot. Photos use separate models. See [model preparation](docs/MODELS.md).
- For video, web pages and streams, Thru3D uses recent frames to reduce jumps in depth and resets at scene cuts. Still images and ZipDepth are unchanged. On Quest 2, GPU conversion of 60 fps video may run slower than in 0.20.16.
- Portrait passthrough for compatible flat stereo videos, continuous photo portrait navigation and stable stereo-photo page transitions.
- A separate Bilibili Play (Beta) route using the current logged-in browser session and observed media requests; account, site and format limits apply.
- Supported unencrypted DVD ISOs and local or SMB DVD-Video folders with title/chapter selection and controller-ray disc menus; pinned source recipes and limits are in [disc playback](docs/BLURAY.md).
- Browser peer windows (up to four on the higher tier), site/bookmark start pages and opt-in media detection with source-page-scoped handoff; unsupported/protected content stays in the website.
- Dedicated compositor layers for eligible flat text subtitles, immersive-picture alignment guidance and clearer PiP resize feedback.
- Built-in web browser (Beta), up to four tabs/four visible windows on the higher-performance tier (two windows on the lower tier), floating/cinema modes, bookmarks/history and optional temporary LAN management; eligible web video supports explicit manual handoff. Fullscreen stays in the browser. See [browser and channel scope](docs/WEB_BROWSER.md).
- Stereo person passthrough for eligible ordinary flat videos, with independent size/distance memory and optional enhanced depth; see [portrait scope](docs/VIDEO_PORTRAIT.md).
- External-subtitle encoding detection/per-track override, grip-based VR adjustment and ±10% horizontal stereo alignment.

- Full-film original/bilingual subtitle preparation queue with pause/resume, priority and retry, using privacy-aware caches; see [subtitle tasks](docs/LIVE_SUBTITLES.md).
- Emby/Jellyfin media-version selection with per-file progress and viewing settings.
- AI portrait passthrough memory saver, plus explicit diagnostic-log export/temporary Wi-Fi sharing; see [runtime settings](docs/RUNTIME_SETTINGS.md).

- SenseVoice supports Mandarin, Cantonese, Japanese, English and Korean. TinyASR downloads packs for 74 languages on demand, and languages that share a pack are downloaded once. The player remembers the transcription model for each language. Eligible videos support online translation, bilingual display and reuse of cached captions according to your privacy settings.

- Local/cloud PDF and paired magazine/comic reading, including RTL and PiP paging; see [document scope](docs/PDF_READING.md).
- Comic reading/translation: dwell speech, translated overlays and existing voices, with bounded OCR and 19 targets; [network/model limits](docs/COMIC_READING.md) apply.
- Saved bookmark-loop export and flat/VR live capture with supported PiP composition; see [capture output](docs/CAPTURE.md).

- Local-network DLNA video casting into the VR player, with explicit reception and active-media replacement confirmation; see [receiver scope](docs/DLNA_CASTING.md).
- Subtitle-free custom voice sampling, speech candidates and inline trimming; [VAD and voice assets](docs/MODELS.md) are prepared separately.

- Bookmark-based A–B repeat playback with unified bookmark/loop management.
- Blu-ray title switching and supported non-3D HDMV menus with ray selection; BD-J is identified but not executed. See [Blu-ray scope](docs/BLURAY.md).
- Compressed comic reading, including compatible encrypted archives and private password associations; see [archive scope](docs/ARCHIVE_COMICS.md).
- The Grand hall uses film-driven lighting and two baked lighting states. Prepare [cinema assets](docs/EXPERIMENTAL_CINEMA.md) and [controller models](docs/CONTROLLER_ASSETS.md) separately.

- Up to three shared-frame video PiP windows, region zoom, independent placement and optional static image windows; see [PiP scope](docs/PICTURE_IN_PICTURE.md).
- Hand-tracked wrist watch with time/battery/progress and projected playback controls.
- Remembered directory sorting and filter-specific browse positions, following playback-history privacy; provider-aware cloud page sizes and explicit load-all.
- Playback-control spatial locking/transparency, compatible 180° image backgrounds and Emby detail artwork.
- Runtime-dependent playback refresh choices of 72 Hz power saving (default), up to 90 Hz, or up to 120 Hz; saved choices are preserved, and AI/depth modes retain their bounded policy.

- Video and photo viewing: flat, 180° and 360° projections; mono and side-by-side stereo.
- Person matting and passthrough composition for supported 180° video projections.
- Depth-based 2D-to-3D viewing for flat mono videos and photos.
- Local Android document access, SMB, WebDAV, DLNA and media-server libraries; 115, Baidu, Aliyun Drive, Quark and OneDrive connections.
- Audio tracks, text subtitles and flat-video PGS bitmap subtitles; 0.25×–3× playback speed with pitch correction and per-file viewing preferences.
- Plex phone/computer pairing and original-file library playback.
- Dolby Vision Profile 5 color handling on compatible hardware; no blanket profile, certification or native HDR claim.
- Picture rotation, flat-screen distance/size/curvature and text subtitle sizing/position; subtitles remain upright when the picture rotates.
- Use a controller ray and trigger or hand tracking. The interface follows the system language and supports English, Simplified and Traditional Chinese, Japanese, Spanish, Korean and German. Spanish, Korean and German use English for release notes.
- Persistent timestamp bookmarks, source-frame previews for recent playback, and paged media navigation.
- Rendered hands/controllers and display-quality controls, including sharpness and flat-screen adjustments.
- VR-native account forms and in-app web login; speed-first and precise seek policies.
- Immersive photo presentation, pinch-drag navigation, adjacent-photo preload and cached 3D conversion; photo stereo strength is adjustable up to 200%.
- Media-server sections, filters, details, continuation pages and capability-dependent favorites; manual DLNA endpoints and exposed external subtitles.
- Photo distance/size controls and a separate 2–8× magnifier referenced to the displayed image; source-dependent file management.
- Efficient compositor-layer video/photo presentation and high-resolution menus on supported devices, with capability-dependent fallback. Slow frames retain menu layer resolution.
- Context-specific controller bindings, combinations, confirmed conflict swaps, interface movement and animated gesture guides.
- Remembered per-video audio/subtitle selections, eight text subtitle styles and anchored immersive stereo subtitles.
- Double-click 3D/volume shortcuts, persistent volume/mute state and full-filename hover hints.
- Direct main-feature playback of supported unencrypted standard/MVC 3D Blu-ray ISOs, including compatible multi-clip titles, with audio tracks and seeking.
- Development source adds compatible H.264 MVC 3D MKV (MVC MKV) stereo playback, separate from SBS/TB packed video. See [Blu-ray and MVC MKV scope](docs/BLURAY.md); released APK capabilities follow their version notes.
- Provider-dependent cloud keyword search, scope and media-type filters without background whole-drive scanning.
- Emby/Jellyfin poster walls, actor-related titles, detail artwork, multipart selection and home playback history.
- Individual slider resets, color-page reset, and Original/Warm/Cool/Custom color choices.
- List/icon directory browsing, per-server Emby/Jellyfin view/size preferences, full synopses and scrollable details.
- Compact/full library switching during playback with the control bar retained and grouped placement.
- Adjust subtitles up to 60 seconds earlier or later in 0.1-second steps. Each video remembers the offset for each track. Matching subtitle files load automatically. Flat-screen PGS subtitles have size and position controls.
- Supported STRM link playback, remote loading stages/measured read speed and accessible error details.
- Independent supersampling/sharpness, fixed-distance grip dragging and same-hand thumbstick distance control.
- Efficient color adjustments on supported devices: compatible exposure, contrast and white balance retain compositor presentation; gamma/saturation options offer performance tooltips.
- Compact playback settings, color and stereo-view panels above the controls, with trigger-tap menu dismissal outside the panel.
- Available file size alongside playback position, and retained year/duration details on media-server cards with viewing status.

- External-subtitle recovery and automatic filename/interface-language selection, with manual/saved choices taking priority.
- Contextual B/Y Back and right-controller library recovery; plain video playback can exit directly to the library, with triggers for controls and grip for picture movement.
- Emby full titles, eligible single-movie-folder landscape artwork, portrait cast cards and compact server-supported sorting.
- Efficient compositor paths for supported immersive text/flat PGS subtitles, photo magnifiers/portraits/spatial photos and flat rotated video.

- Alpha passthrough quality/frame-rate controls, edge feather/shrink and global model-size selection, with automatic eye-buffer Alpha fallback on unsupported headsets.
- Thumbstick target preview with return-to-center seeking, passive seek/buffering feedback and optional 360-degree half-turn/previous/next combinations.
- Independently oriented playback panels and grouped library placement, with explicit head following retained.
- Source-dependent opt-in file management, multi-select deletion, rename preview/confirmation and matching-basename companion updates, including 115 Open file/folder renaming. Select all matching files eligible for deletion in the current folder. Cloud selections cover loaded files only. Hold for two seconds to confirm a batch deletion and stop it at any time.

- Per-video selection of built-in Alpha masks for compatible full side-by-side fisheye videos, separate from AI portrait passthrough.
- Remembered main-library viewing distance, with app/system recentering toward your current gaze.

- Video, photo and folder favorites, source-folder navigation, batch record removal and undo without deleting original media.
- Playback-history privacy choices (all/local only/none), plus optional encrypted favorites with a four-digit PIN and configurable automatic locking.
- With file management enabled, rename files or permanently delete files and folders on system-mounted USB drives. You may need to grant access again. FAT32, exFAT and NTFS drives opened directly by the player remain read-only.
- Source-recommended stereo offsets and capture-FOV matching for spatial media with valid metadata.
- Controller rays outside menus, idle hiding and trigger corner-resizing for flat videos; adjustable thumbstick picture-size/immersive-zoom controls.

- Cross-folder subtitle selection from local, SMB and cloud sources, with remembered picker location, independent paging and per-subtitle timing memory.
- TIFF, Radiance HDR and OpenEXR photos/panoramas, with bounded decoding and display tone mapping; see [image formats](docs/IMAGE_FORMATS.md).
- 8K Morning Sky background, orientation/brightness controls and custom-background removal without deleting the source image.
- On-demand cloud directory pages and provider-supported sorting, with reused WebDAV directory snapshots.

- Global music playback, custom playlists, offline imports and MP3/OGG/WAV/FLAC/DTS support; music pauses for video by default, with an opt-in setting for simultaneous playback and separate music volume. Built-in recordings are separate assets: see [audio resources](docs/AUDIO.md).
- Remembered single-video, repeat-one, sequential and repeat-all playback, with bounded cross-page continuation on supported sources.

- Offline text-subtitle narration in 19 languages, 12 preset voices and reusable custom voices, with automatic timing up to 1.8× and per-video preferences. Models/preset payloads are supplied separately; see [model scope](docs/MODELS.md).
- Photo and mono-360° puzzles with saved sessions, reference images, piece rotation and completion effects.
- Cinema screen presets, 1–50 m distance and 100%–3000% size, with automatic or explicitly fixed flat-view defaults.
- Adjust each video’s volume from 0.2× to 5× independently of headset volume. **Quiet sound boost** can make dialogue easier to hear, but may also raise background noise. Both settings are remembered per video. Audio synchronization is adjustable per track.
- Seekable audio previews before import, hover music controls and multilingual system-keyboard search.

- Independent all/local/none policies and clearing for playback history and per-file settings; disabling history preserves settings memory by default.
- Head-tracked Spatial Stereo / Static 3D photo modes, global photo preferences and separately remembered global video/photo depth strengths. Native Apple static viewing retains the original stereo pair.
- Custom voice creation from suitable caller-selected media/audio references, with speech detection, trimming, audition, rename/delete and default-voice management. Personal voice data stays local and outside this source release.

- Compatible flat and immersive-video capture: full-resolution, maximum-quality JPEG screenshots and MKV clips with live app audio at 1× speed; VR PiP uses bounded SDR composition. JPEG remains lossy; keyframe/source limits apply. See [capture](docs/CAPTURE.md).

## Spatial media and photo layouts

- View stereo HEIC/HEIF photos in sRGB. Quest 3 and PICO Space Pro can decode both views of MV-HEVC spatial videos in hardware, including Dolby Vision Profile 20 files. Space Pro plays these files in SDR. PICO 4 Ultra still needs headset testing. Per-file memory lets recognized videos reopen in 3D.
- Side thumbnails, one-to-three-row Photo Wall and Memory Fragments, with asynchronous loading feedback, expanded-photo dragging and remembered layouts.
- AI portrait passthrough for compatible flat, VR180, fisheye and 360° panorama photos, including supported side-by-side/top-bottom images, with 0–200% stereo strength. Photo Wall and overview grids retain their own presentation.
- Session-scoped head following for flat videos, single photos/portraits and menus; an independent environment-passthrough footer control. No permanent spatial-anchor or full-wall head-lock claim.
- Stereo/left-view/right-view video display and per-video horizontal/vertical alignment. Both eyes display the selected logical view in single-view mode; it does not disable one panel or alter headset IPD.

[Source and controls guide](docs/SOURCE_GUIDE.md) · [Build](docs/BUILD.md) · [Licensing](docs/LICENSING.md)

## Community contributions

For QIYU Dream Pro running the community VR700 runtime, the menu rendering and video frame synchronization adaptations include contributions from [JZW5614 (姜二二)](https://github.com/JZW5614), from the [Dream Pro community fork](https://github.com/JZW5614/Thru3D-Media-Player-for-dream-pro). This credit applies to those Dream Pro (VR700) adaptations. Earlier contributions and subsequent changes are recorded in the [changelog](CHANGELOG.md).

[@tanlidoushen](https://github.com/tanlidoushen) contributed ideas and samples for media-server animated covers, chapter thumbnails and seek previews. See the [sample project](https://github.com/tanlidoushen/thru3d-animated-samples).

Wizard’s Attic also offers a shared Floating seat setting (0–60 cm). The product experience folder includes Star-Lantern Owl; the model and other experience media remain external to this source distribution.
