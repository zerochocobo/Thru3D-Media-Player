# Changelog

[简体中文](CHANGELOG.zh-CN.md)

Newest first, following product release milestones. Some development/source snapshots contained features before their product release. Original APK identifiers `0.2` and `0.4` are retained; `0.4` was also called `0.4.0` in release notes. Availability depends on device, server and media capabilities.

## 0.20.18 — 2027-01-02

### Standalone headsets

- The Modern layout adds Smoke gray and Mist gray. Choose the color and panel material separately. Pearl and Solid remain the defaults. Your saved color is preserved.
- In Modern, choose Frosted glass under Panel material with any color. It blurs the scene behind the panels in 3D environments. In passthrough, large panels become translucent without blurring the room. Classic keeps solid panels.
- Choose which eye’s image shifts during 2D-to-3D conversion. By default, both eyes share the shift equally. Choose left or right to keep the other eye’s image unchanged. The setting applies across the app.
- Video 3D strength now defaults to 100%. Adjust it from 0% to 200%, or up to 300% with the extended range. Saved settings stay unchanged. Photos still go up to 200%.
- PS5 streaming now supports six-axis motion from a connected DualSense controller, verified on Quest 3. In Settings → General, choose the external gamepad or right VR controller for motion input. Off by default.
- Compatible external gamepads now follow the PS5 vibration intensity setting. Light effects are softer, and faint continuous vibration while walking is filtered out. VR controller vibration is unchanged.
- Fixed incorrect button and trigger mappings for DualSense and DualSense Edge on some headsets during PS5 and PC streaming. Checked on PICO 4 with a virtual gamepad.
- The PS button and touch pad in the PS5 streaming menu now use icons and stay highlighted while held. Tap either side of the on-screen pad and see where you touched.
- Lightweight transcription now uses TinyASR and supports 74 languages. Download language packs as needed. High accuracy mode still uses SenseVoice.
- If a model download stalls or fails, it resumes from another source automatically.
- The Grand hall in the cinema has a more modern look and new lighting, and the railings in the Grand, Scope and Studio halls have been redone.
- With cinema lights off, only the step and exit lights stay on, even before playback starts.
- **PICO / OpenXR** · The built-in hands are now translucent, with light along the edges of the fingers and a gradual fade at the wrists. System hand models are unchanged.
- A progress bar shows startup progress while the default scene loads. The media library opens when the scene is ready. A message explains why the first launch may take longer.
- Nudge the stick to seek immediately during 2D-to-3D or HDR-to-SDR conversion, software decoding or picture-in-picture playback. With AI passthrough, subtitle narration or live translation, seeking still waits for release.
- Distant screens are easier to grab and move or resize faster. Videos and single photos share an option to enlarge the image as you push it away. It’s off by default.
- Set the current frame as the thumbnail during playback or pause. In Modern, use More or add the button to the playback bar. Both layouts support a grip + trigger shortcut. Unavailable for server posters, casting, web videos opened in the player and disc menus.
- Clearing playback history removes progress but keeps thumbnails. Clear the cache to remove automatic thumbnails. To remove a custom thumbnail, restore the automatic one or clear the video's individual settings.
- Video cards in the folder grid now show labels such as 4K and 8K. VR videos use the full frame width. Flat full side-by-side 3D videos use the width per eye.
- For videos without covers, the player tries frames at 20%, 35% and 50% of the running time in turn to avoid opening logos and black thumbnails.
- Direct switching keeps the current immersive photo in place until the next one is ready, with no placeholder or animation.
- The next photo is prepared in advance to reduce delays and flicker. The previous immersive photo stays visible until the next one is ready.
- Immersive photos preload in both directions. Originals viewed over SMB, cloud drives, media servers or DLNA can be cached on the headset. Adjust or disable the default 2 GB cache. Playback history privacy settings apply.
- When viewing a single flat or immersive photo, hands, controllers and rays disappear with the menu. Press grip to show them again on flat photos.
- On-screen comments keep playing without reloading when you change video quality or toggle 2D-to-3D. Recent searches appear in the comment source selector and are cleared with playback history.
- Search for on-screen comments on web videos opened in the player. Automatic matching requires an episode number in the title. Private windows skip automatic searches and do not save searches.
- Fixed stretched or squashed bitmap subtitles on Blu-ray 3D, full side-by-side and full top-and-bottom videos.
- Apply tags, genres and other filters directly from the media server filter list. Going back now keeps your selections.
- Choose among files for the same Stash video or play parts in sequence. Playing another file temporarily changes the primary file on the server. It is restored after normal playback, but a forced exit can leave it changed.
- Stash adds collections, recent videos and favorite performers. Resume from the newer position saved locally or on the server. Animated covers and seek previews appear when generated by Stash.
- Improved support for video links containing spaces or Chinese characters. You can disable opening videos from other apps in settings.
- Sort PikPak folders by modification time. Folders with over 1,000 items keep the order returned by PikPak.
- When deleting files on cloud drives such as 115, other folders on the same account show a waiting message while loading instead of looking empty.
- Software decoding is less likely to mistake a long still shot for stalled playback.
- The player retries requests for video links when a media server rate-limits them. SMB messages distinguish an unresponsive computer, a missing share and denied file access.
- The system keyboard handles long text more smoothly and keeps the last characters when you press Enter.
- Reduced dropped frames during hardware decoding of some 8K H.264 videos. Verified on PICO 4.
- Sliders, reset buttons and segmented controls are easier to see when targeted, especially with gaze. Fixed content overflowing the photo 3D effects panel.
- **PICO** · Improved window recovery when the system hides a window just after switching to window mode. Tested on PICO 4. PICO 4 Ultra remains unverified.
- **PICO** · Fixed the room showing through the entire screen on PICO Space Pro when rounded corners and picture enhancement were both enabled in passthrough.

### Windows PCVR beta

- The Modern layout adds Smoke gray and Mist gray. Choose the color and panel material separately. Pearl and Solid remain the defaults. Your saved color is preserved.
- In Modern, choose Frosted glass under Panel material with any color. It blurs the scene behind the panels in 3D environments. Panels stay solid in passthrough over a stream and in Classic.
- Play videos on your PC or an SMB share backwards: turn on Reverse playback on the playback bar or under More. Hold grip + trigger and push the stick down to reverse only while held. Sound, subtitles and on-screen comments are off in reverse.
- Play 5.1 and 7.1 films through the speakers connected to your PC, each channel from its own speaker. Choose 5.1 or 7.1 in the Windows sound settings, then turn on “Play through 5.1/7.1 speakers”.
- “Enhanced” is now available when turning a photo into a 3D model, with finer faces and folds of clothing. It downloads a 115 MB model the first time.
- MP4 files on cloud drives and servers that store picture and sound apart now play more smoothly, with less buffering.
- Fixed channels coming from the wrong side when Surround sound was set to “Match the scene”: voices leaned to one ear and left and right did not fit the picture.
- Choose which eye’s image shifts during 2D-to-3D conversion. By default, both eyes share the shift equally. Choose left or right to keep the other eye’s image unchanged. The setting applies across the app.
- Video 3D strength now defaults to 100%. Adjust it from 0% to 200%, or up to 300% with the extended range. Saved settings stay unchanged. Photos still go up to 200%.
- Lightweight transcription now uses TinyASR and supports 74 languages. Download language packs as needed. High accuracy mode still uses SenseVoice.
- If a model download stalls or fails, it resumes from another source automatically.
- The Grand hall in the cinema has a more modern look and new lighting, and the railings in the Grand, Scope and Studio halls have been redone.
- With cinema lights off, only the step and exit lights stay on, even before playback starts.
- The built-in hands are now translucent, with light along the edges of the fingers and a gradual fade at the wrists. System hand models are unchanged.
- Nudge the stick to seek immediately during 2D-to-3D or HDR-to-SDR conversion, software decoding or picture-in-picture playback. With AI passthrough, subtitle narration or live translation, seeking still waits for release.
- Distant screens are easier to grab and move or resize faster. Videos and single photos share an option to enlarge the image as you push it away. It’s off by default.
- Set the current frame as the thumbnail during playback or pause. In Modern, use More or add the button to the playback bar. Both layouts support a grip + trigger shortcut. Unavailable for server posters, casting, web videos opened in the player and disc menus.
- Clearing playback history removes progress but keeps thumbnails. Clear the cache to remove automatic thumbnails. To remove a custom thumbnail, restore the automatic one or clear the video's individual settings.
- Video cards in the folder grid now show labels such as 4K and 8K. VR videos use the full frame width. Flat full side-by-side 3D videos use the width per eye.
- For videos without covers, a black frame or an opening logo is no longer used as the preview picture. Frames at 35% and 50% of the running time are tried instead.
- Direct switching keeps the current immersive photo in place until the next one is ready, with no placeholder or animation.
- When viewing a single flat or immersive photo, hands, controllers and rays disappear with the menu. Press grip to show them again on flat photos.
- Immersive photos preload in both directions. Originals viewed over SMB, cloud drives, media servers or DLNA can be cached on this PC. Adjust or disable the default 2 GB cache. Playback history privacy settings apply.
- Fixed squashed bitmap subtitles on widescreen films with their black bars cropped off.
- Apply tags, genres and other filters directly from the media server filter list. Going back now keeps your selections.
- Choose among files for the same Stash video or play parts in sequence. Playing another file temporarily changes the primary file on the server. It is restored after normal playback, but a forced exit can leave it changed.
- Stash adds collections, recent videos and favorite performers. Resume from the newer position saved locally or on the server. Animated covers and seek previews appear when generated by Stash.
- Sliders, reset buttons and segmented controls are easier to see when pointed at. Fixed content overflowing the photo 3D effects panel.
- On-screen comments keep playing without reloading when you change video quality or toggle 2D-to-3D. Recent searches appear in the comment source selector and are cleared with playback history.
- Search for on-screen comments on web videos opened in the player. Automatic matching requires an episode number in the title. Private windows skip automatic searches and do not save searches.
- Sort PikPak folders by modification time. Folders with over 1,000 items keep the order returned by PikPak.
- When deleting files on cloud drives such as 115, other folders on the same account show a waiting message while loading instead of looking empty.
- The player retries requests for video links when a media server rate-limits them. SMB messages distinguish an unresponsive computer, a missing share and denied file access.

## 0.20.17 — 2027-01-01

### Standalone headsets

- Thru3D now uses previous frames to keep depth steadier when converting videos, web pages and streams to 3D. It starts fresh at each cut. Still photos and ZipDepth are unchanged.
- **Quest** · On Quest 2, GPU conversion of 60 fps video may run at a lower frame rate than before.
- Tap either side of the PS5 touch pad, swipe or press and drag. Hold PS, Create or Options for a long press. Hold PS to go home.
- To sprint automatically while streaming from PS5, choose the game's sprint button and push the left stick all the way.
- A paired PS5 stays paired when its IP address changes. You can put the console in rest mode when you end the stream.
- PS5 streaming now offers 540p and 360p, with bitrates as low as 2 Mbps. Fixed video errors that could occur after receiving about 34 GB in one session.
- The PS5 pairing page explains how the account ID differs from your PSN online ID and shows how to sign in to get it.
- You can now load external TTML and SBV subtitles. For flat videos, you can also load SUP and IDX+SUB image subtitles.
- Choose a language from a multilingual IDX+SUB file for flat videos. Emby and Jellyfin can also load SUP subtitles stored alongside the video.
- Switch between continuous scrolling and page turns in vertical comics. Set stick scrolling speed from 0.5× to 4×. In page mode, long pages advance one screen at a time.
- Switching videos is less likely to stall while searching for or loading on-screen comments. Dense comments scroll more smoothly, and comments and playback menus are easier to read.
- Live captions for AirPlay screen mirroring now use TinyASR. Download the Mandarin, English or Japanese model as needed. Transcription for videos and other casting modes is unchanged.
- You can click web pages while the built-in keyboard is open. Fixed the keyboard popping back up after dismissal.
- Cinema walls, ceilings and carpets now look cleaner.
- Web pages, picture-in-picture, small casting windows and books move with you when you change seats, walk or turn with the stick in a cinema. Spatially locked controls stay in place.
- Fixed concert light sticks disappearing after a grip press. Light sticks and the control panel also work during PC streaming.
- **PICO** · Fixed a disconnected controller appearing in front of you on PICO Space Pro when only one controller was connected.
- Fixed an issue that prevented some recordings and re-encoded clips from being saved.
- Reopening a video on 115 during full transcription is more reliable. Stalled reads retry over another connection. Fixed playback of the wrong cloud file when names match.
- Leaving a DLNA list while covers are still loading is less likely to cause a freeze.
- Opening a video on a USB drive now prompts for read access when needed. Messages distinguish a disconnected drive, a read error and a headset on the wrong network.

### Windows PCVR beta

- Thru3D now uses previous frames to keep depth steadier when converting videos, web pages and streams to 3D. It starts fresh at each cut. Still photos and ZipDepth are unchanged.
- You can now load external TTML and SBV subtitles.
- SUP and IDX+SUB image subtitles can now be loaded from shared folders and cloud drives. Emby and Jellyfin can also load SUP subtitles stored alongside the video. If an IDX+SUB file has several languages, you can choose one.
- Switch between continuous scrolling and page turns in vertical comics. Set stick scrolling speed from 0.5× to 4×. In page mode, long pages advance one screen at a time.
- Switching videos is less likely to stall while searching for or loading on-screen comments. Dense comments scroll more smoothly, and comments and playback menus are easier to read.
- Saved A–B loop clips now start at point A, without a few extra seconds. Clips from 3D and 180°/360° videos include format tags to help other players recognize them.
- When you play streamed PC games with the VR controllers, you can sprint automatically. Choose the game's sprint button, then push the left stick all the way.
- You can click web pages while the built-in keyboard is open.
- Cinema walls, ceilings and carpets now look cleaner.
- Web pages, picture-in-picture, small casting windows and books move with you when you change seats, walk or turn with the stick in a cinema. Spatially locked controls stay in place.
- Fixed concert light sticks disappearing after a grip press. Light sticks and the control panel also work during PC streaming.
- Stalled reads on 115 retry over another connection. Fixed playback of the wrong cloud file when names match.
- Leaving a DLNA list while covers are still loading is less likely to cause a freeze.
- Fixed DLNA casting to this PC not working when IPv6 is turned off on its network adapter.

## 0.20.16 — 2026-12-31

### Standalone headsets

- Read comics in a vertical strip or wrap the pages around you. Both layouts support read-aloud and translation.
- Move a book by dragging the white dot below the pages with gaze, hand tracking, head pointing or a mouse.
- Updated Thru3D’s video depth model to reduce parallax in distant scenes while preserving the 3D strength of close-ups.
- Use both VR controllers as one Xbox gamepad when streaming from a PC, or switch to an external gamepad. Each session starts in mouse mode.
- PS5 and PC streaming now offer a VR controller vibration toggle. Choose a separate right-hand button layout for each in Controller map. Fixed a false picture quality warning when PS5 video takes longer to start.
- When streaming from PS5, you can use the right VR controller to emulate the DualSense controller’s six-axis motion sensors. Off by default.
- Switch between Thru3D and ZipDepth in 2D-to-3D settings while streaming from a PC or PS5.
- Connecting to a PS5 in rest mode now wakes it and starts streaming automatically. The console list shows whether each one is powered on, in rest mode or not reachable.
- Fixed an issue where the selected external gamepad stopped responding after reconnecting to a PS5.
- Choose both eyes, the left eye or the right eye separately for screenshots and recordings. If the views cannot be separated, the player saves the full image and lets you know.
- Save your current view of a 180°, 360° or fisheye video as a flat 16:9 screenshot. This leaves recording settings unchanged.
- Screenshots, recordings and loop clips use the film title and playback time in their filenames by default. You can set your own naming rules.
- **Quest / PICO** · Window mode now uses the Modern layout and theme colors, with a seek bar that stays usable in smaller windows. It supports 5.1 and 7.1 surround sound and keeps the film’s audio settings when you switch.
- **Quest / PICO** · Switch between immersive and window modes while reading or listening to a supported TXT, EPUB, MOBI or AZW3 book. Your place, text size and reading speed carry over. PDFs and comics are not yet supported in window mode.
- **Quest / PICO** · Fixed cases where closing a window quit the app or stopped cast reception. The AirPlay receiver window appears again.
- Flip immersive photos horizontally or vertically. The player remembers each photo’s settings and swaps eyes when mirroring a 3D photo to preserve depth.
- Fixed reversed eye views after flipping over-under 3D photos and videos.
- Fixed the AI portrait passthrough button becoming unavailable in spatial photo view.
- Landscape videos rotated 90° now fit the screen like portrait videos.
- Fine-tune A and B directly in the loop list. Tap for 0.1-second steps or hold for 0.5-second steps. The video follows each change and saves the points on release.
- Reduced jumps when releasing the seek bar on the watch or playback controls. The watch now shows where to drag for finer adjustments.
- With eye tracking, button highlights are steadier and softer, and no longer flicker repeatedly as your gaze moves across them.
- Jellyfin now resumes from the more recent local or server position and adds Continue Watching to the home screen. Episodes play in order within a season, falling back to list order when numbers are missing.
- Favorite actors in Emby and Jellyfin and browse their films under Favorites → Performers.
- Stash and XBVR now use wider artwork and more readable text on home, grid and detail pages. Long text wraps more naturally in the library.
- Resize models with a slider in the model viewer. Bring a model to your hand with one tap and tap again to return it to its original position.
- The player remembers your casting preference across restarts. When idle, the AirPlay receiver pauses as you take off the headset and resumes when you put it back on.
- Improved playback on slow cloud drives. If an SMB server reaches its connection limit, the player releases idle connections and retries. Offline DLNA servers are now identified clearly.
- Fixed a crash when adjusting the seat tilt.
- **Quest** · Fixed an issue where some spatial video recordings opened as two flat images side by side on first playback.
- Fixed a conflict between picture quality mode and passthrough for videos with built-in alpha masks. The player explains why picture quality, gamma and saturation controls are unavailable during native passthrough.

### Windows PCVR beta

- Read comics in a vertical strip or wrap the pages around you. Both layouts support read-aloud and translation.
- Move a book by dragging the white dot below the pages with the mouse.
- Updated Thru3D’s video depth model to reduce parallax in distant scenes while preserving the 3D strength of close-ups.
- Use both VR controllers as one Xbox gamepad when streaming from another PC, with a vibration toggle and a choice of right-hand button layouts. Each session starts in mouse mode.
- Switch between Thru3D and ZipDepth in 2D-to-3D settings while streaming from a PC.
- Screenshots, recordings and loop clips use the film title and playback time in their filenames by default. You can set your own naming rules.
- New captures go to user_data/Captures. Existing files stay where they are.
- Choose both eyes, the left eye or the right eye separately for screenshots and recordings. If the views cannot be separated, the player saves the full image and lets you know.
- Save your current view of a 180°, 360° or fisheye video as a flat 16:9 screenshot. This leaves recording settings unchanged.
- Flip immersive photos horizontally or vertically. The player remembers each photo’s settings and swaps eyes when mirroring a 3D photo to preserve depth.
- Fixed the AI portrait passthrough button becoming unavailable in spatial photo view.
- Landscape videos rotated 90° now fit the screen like portrait videos.
- Fine-tune A and B directly in the loop list. Tap for 0.1-second steps or hold for 0.5-second steps. The video follows each change and saves the points on release.
- Reduced jumps when releasing the seek bar on the watch or playback controls. The watch now shows where to drag for finer adjustments.
- Jellyfin now resumes from the more recent local or server position and adds Continue Watching to the home screen. Episodes play in order within a season, falling back to list order when numbers are missing.
- Favorite actors in Emby and Jellyfin and browse their films under Favorites → Performers.
- Stash and XBVR now use wider artwork and more readable text on home, grid and detail pages. Long text wraps more naturally in the library.
- Restored previews and full-video transcription and translation on mounted drives such as CloudDrive2. Save new subtitles beside a video without overwriting files.
- Films on a DLNA server that is offline now say so.
- The player remembers your casting preference across restarts.
- Resize models with a slider in the model viewer. Bring a model to your hand with one tap and tap again to return it to its original position.
- Fixed a crash when adjusting the seat tilt.

## 0.20.15 — 2026-12-30

### Standalone headsets

- Try PS5 streaming (beta) in the Toolbox. Enable Remote Play on your PS5, sign in to PSN on your headset and pair with a console on the same local network. Stream at up to 1080p60.
- PS5 streaming starts in “No controller” mode so you can adjust the screen with your VR controllers. To play, select VR controllers or a gamepad connected to the headset via Bluetooth or USB. This version does not yet support VR controller vibration.
- The controller map opens the first time you choose VR controllers to play. Reopen it from the menu at any time. Point and click the D-pad, Create, touchpad, PS and Options shortcuts below the stream.
- For PC and PS5 streams, choose 4K upscaling on the headset in picture quality mode. The source resolution stays the same.
- Paste your full LogVar server address under Settings → Video → Danmaku. After a successful connection test, the first save enables automatic loading of scrolling comments for local, SMB, DLNA, cloud drive and media server videos.
- Pick an episode manually and the player uses the same provider for later episodes of that series. It asks you to confirm uncertain matches. Titles of hidden 115 files and locked favorites are never sent automatically to the danmaku service.
- Emby, Jellyfin, FN Media and Plex now show season and episode numbers on the home screen, in episode lists, on detail pages and in playback controls. Specials are labeled too.
- In window mode, videos opened from Jellyfin and Emby lists resume where you left off. Progress sync is more reliable when you pause, close right after seeking or switch back to immersive mode.
- Network videos are less likely to time out while data is still arriving. Improved cloud drive retries and initial reads on PikPak. When a drive denies playback, the player shows the reason it returns.
- When a video will not open, the player now says more clearly why: the download is incomplete, the file is a renamed archive, or the .iso is not a disc image. Ordinary videos named .iso now play.
- If a casting device sends a video address without a play command, the headset asks whether to start playback after about 3 seconds.
- Find CBZ and CBR comics under Books in both local library views. Filtering by Books no longer hides the pages inside a comic.
- The local library shows CBZ and CBR covers using a cover image named “cover” in the same or parent folder, or the first page in reading order. Encrypted and solid RAR archives have no preview. Drives offline during an update are scanned when reconnected.
- Santorini Terrace now offers soft screen edges and ambient lighting. The pool reflects your movie. Enjoy more natural waves, less shimmer on the horizon, boat reflections and updated ferries, rooftop flags and side streets.
- Each imported scene remembers your choice of sunlight, moonlight or warm light and the brightness you set. These settings are applied automatically when you return.
- Each scene remembers the fill light direction. Choose Auto, Front, Back, Left or Right. Lighting updates to account for walls and openings. Overlapping surfaces also flicker less.
- The library now holds up to 1000 imported scenes.
- Thru3D’s real-time 2D-to-3D conversion reduces depth flicker in still details.
- Improved AI passthrough reduces missing areas inside people in videos. For regular 2D photos, the player now checks two image scales to fill gaps in the cutout.
- Fixed the bottom options in 2D-to-3D settings extending past the panel during flat-screen playback.
- With eye tracking, buttons and media cards highlight when your gaze rests on them briefly, reducing flicker as you scan menus. Clicks still respond immediately.
- Improved startup logo clarity. QIYU keeps its existing startup display.

### Windows PCVR beta

- Paste your full LogVar server address under Settings → Video → Danmaku. After a successful connection test, the first save enables automatic loading of scrolling comments for local, SMB, DLNA, cloud drive and media server videos.
- Pick an episode manually and the player uses the same provider for later episodes of that series. It asks you to confirm uncertain matches. Titles of hidden 115 files and locked favorites are never sent automatically to the danmaku service.
- Emby, Jellyfin, FN Media and Plex now show season and episode numbers on the home screen, in episode lists, on detail pages and in playback controls. Specials are labeled too.
- When a video will not open, the player now says more clearly why: the download is incomplete, the file is a renamed archive, or the .iso is not a disc image. Ordinary videos named .iso now play.
- Fixed the keyboard not appearing for the verification code when signing in to Thunder Cloud Drive.
- Find CBZ and CBR comics under Books in both local library views. Filtering by Books no longer hides the pages inside a comic.
- The local library’s media server view shows CBZ and CBR covers using an image named “cover” in the same or parent folder, or the first page. Encrypted and solid RAR archives have no preview.
- Santorini Terrace now offers soft screen edges and ambient lighting. The pool reflects your movie. Enjoy more natural waves, less shimmer on the horizon, boat reflections and updated ferries, rooftop flags and side streets.
- Each imported scene remembers your choice of sunlight, moonlight or warm light and the brightness you set. These settings are applied automatically when you return.
- Each scene remembers the fill light direction. Choose Auto, Front, Back, Left or Right. Lighting updates to account for walls and openings. Overlapping surfaces also flicker less.
- The library now holds up to 5000 imported scenes.
- Thru3D’s real-time 2D-to-3D conversion reduces depth flicker in still details.
- Improved high-resolution cutouts and portrait video proportions in AI passthrough. Seeking is less likely to briefly misalign people and their outlines.
- Fixed the bottom options in 2D-to-3D settings extending past the panel during flat-screen playback.

## 0.20.14 — 2026-12-29

### Standalone headsets

- 2D-to-3D conversion for videos and web pages now defaults to Thru3D’s own depth model. It runs faster and gives people more natural contours. For landscapes and interiors, ZipDepth can better distinguish near from far. Switch back under “Depth model”. Photo conversion is unchanged.
- New scene: Santorini Terrace. Watch films by the Aegean Sea at dusk. Move the screen around your seat, resize or rotate it, and choose dusk or night.
- Choose Auto, Dusk or Night on the terrace and enjoy island music. Pool reflections are on by default and can be turned off in scene settings.
- With Virtual surround or Match the scene, sound now stays where it is when you turn your head, so dialogue keeps coming from the screen. You can turn off “Sound stays put when you turn” in Settings.
- You can now hear the bass channel of 5.1 and 7.1 videos. If sound from the front seems to come from behind, try other ears with the new setting “Fit surround sound to your ears”.
- Not sure which ears to choose? Let the player find them: in about two minutes you hear 28 knocks and only say whether each is in front or behind. Or choose yourself between Standard and the ears of four real people; press one to use it and hear it.
- Match the scene adjusts sound direction and distance to your cinema seat. Imported 3D scenes can now simulate reflections based on the room’s size and layout.
- Directional sound recorded in 360° videos (Ambisonics) now plays correctly and matches the picture. Subtitles can also be generated for these videos.
- The Grand hall now has gentler seating tiers and no low walls between rows, giving you a more natural view from the back.
- Disc audio now defaults to Automatic. It keeps the likely original soundtrack where possible, then tries English and your interface language. Existing preferences and manual track choices still take priority.
- Cinema walls, floors and ceilings are brighter with the lights on. The view during playback is unchanged.
- Imported indoor scenes that come without lights now get sunlight through the windows, shadows and reflections automatically.
- Select one file to select all deletable files that match the current filter in this folder. Hold for 2 seconds to confirm bulk deletion. You can stop it while it runs. Eligible local and SMB files move to Deleted by default and can be restored.
- Select all skips folders and only selects loaded files on cloud drives. Files moved to Deleted files can be restored and still take up space.
- Enable file management to rename files or permanently delete files and folders on USB drives mounted by the system. You may need to select the drive again to grant access. Drives managed directly by the player remain read-only.
- Sorting by name in Baidu, Aliyun Drive, 123, Thunder and PikPak now follows the numbers in file names: 1 is followed by 2 instead of 10.
- Fixed missing second-lens files when playing paired Insta360 originals from USB. Improved SMB read-ahead for both regular videos and Insta360 footage.
- Improved close-up stitching in Insta360 panoramas so nearby objects, such as the hand holding the camera, look less fragmented at the seam.
- Improved playback of fisheye videos with AI passthrough and VR180 videos with built-in masks. Fixed passthrough or 2D-to-3D conversion sometimes failing to activate when a video first opens.
- Taking snapshots of high-resolution videos now uses less memory to reduce crashes. Snapshots may have a lower resolution when memory is low.
- Lock super resolution is now a global switch for all videos that use super resolution. You no longer need to lock it per video.
- PC streaming requests low-latency Wi-Fi to reduce stutters caused by power saving.
- Fixed the exit menu closing unexpectedly and the disconnect reason being replaced by a generic message when a PC stream ended.
- With hand or eye tracking, pinch and hold + or − to adjust screen size or distance continuously. Menus and tooltips hide while you drag sliders or adjust picture quality.
- Floating lights and sparks no longer drift across the pages of books and comics.
- Gaussian splat models open with your last point count, capped for your device. The player reduces the count if the frame rate stays below 10 fps.

### Windows PCVR beta

- 2D-to-3D conversion for videos and web pages now defaults to Thru3D’s own depth model. It runs faster and gives people more natural contours. For landscapes and interiors, ZipDepth can better distinguish near from far. Switch back under “Depth model”. Photo conversion is unchanged.
- Watch movies by the pool overlooking the Aegean Sea on the new Santorini Terrace. Move the screen around your seat, resize it or rotate it while it stays upright.
- New installations start on Santorini Terrace. Existing users keep their current scene. Christmas Cabin is now on the second page of built-in scenes.
- Choose Auto, Dusk or Night on the terrace and enjoy island music. Pool reflections are on by default and can be turned off in scene settings.
- You can now use a mouse and keyboard. Click the player's window on the desktop to point and select in the headset with the mouse, and press Alt+Tab to release it. Change the keys and mouse speed in Settings → Controls → Key mapping.
- “Preferred audio language” and “Preferred subtitle language” in Settings now take effect as soon as a video opens. With audio set to Automatic, discs start in the original language or English where possible, instead of always playing the first track.
- With Virtual surround or Match the scene, sound now stays where it is when you turn your head, so dialogue keeps coming from the screen. You can turn off “Sound stays put when you turn” in Settings.
- You can now hear the bass channel of 5.1 and 7.1 videos. If sound from the front seems to come from behind, try other ears with the new setting “Fit surround sound to your ears”.
- Not sure which ears to choose? Let the player find them: in about two minutes you hear 28 knocks and only say whether each is in front or behind. Or choose yourself between Standard and the ears of four real people; press one to use it and hear it.
- Match the scene adjusts sound direction and distance to your cinema seat. Imported 3D scenes can now simulate reflections based on the room’s size and layout.
- Directional sound recorded in 360° videos (Ambisonics) now plays correctly and matches the picture. Subtitles can also be generated for these videos.
- The Grand hall now has gentler seating tiers and no low walls between rows, giving you a more natural view from the back.
- Cinema walls, floors and ceilings are brighter with the lights on. The view during playback is unchanged.
- Imported indoor scenes that come without lights now get sunlight through the windows, shadows and reflections automatically.
- Select one file to select all deletable files that match the current filter in this folder. Hold for 2 seconds to confirm bulk deletion. You can stop it while it runs. Files on this PC go to the Recycle Bin; eligible SMB files move to Deleted files by default and can be restored.
- Select all skips folders and only selects loaded files on cloud drives. Files moved to Deleted files can be restored and still take up space.
- Sorting by name in Baidu, Aliyun Drive, 123, Thunder and PikPak now follows the numbers in file names: 1 is followed by 2 instead of 10.
- Improved close-up stitching in Insta360 panoramas so nearby objects, such as the hand holding the camera, look less fragmented at the seam.
- Lock super resolution is now a global switch for all videos that use super resolution. You no longer need to lock it per video.
- Fixed the exit menu closing unexpectedly and the disconnect reason being replaced by a generic message when a PC stream ended.
- With hand or eye tracking, pinch and hold + or − to adjust screen size or distance continuously. Menus and tooltips hide while you drag sliders or adjust picture quality.
- Floating lights and sparks no longer drift across the pages of books and comics.

## 0.20.13 — 2026-12-28

### Standalone headsets

- All four theaters have new seating, lighting and carpets. Cinema screens keep the same fabric texture when playback starts. The VHS room has a redesigned leather armchair, TV and tabletop décor.
- Raised the seating so the center of the screen is near eye level from the default seat in the Grand hall. Seat numbers and saved seats are unchanged.
- Adjusted seating positions to give you more room to lean back. Nearby seats have more detailed folds and reflections. Fixed distant backrests and headrests flickering, disappearing or showing the wall behind them as you move.
- Virtual surround, on by default, lets you hear 5.1 and 7.1 sound from all around you. Match the scene plays sound from the screen and speakers of the cinema, cabin, attic, beach or concert you are in, for plain stereo too. You can also choose Stereo only. Set a global preference, override it per video in the audio panel or choose separately for music. Unavailable in window mode.
- Nearby fans in Galaxy Concert have more detailed outfits and more natural movements, from gripping glow sticks to relaxing their fingers. Eight new animal hoods bring the total to 17.
- Window mode on Quest and PICO Space Pro now plays MVC (MKV and progressive TS/MTS), frame-sequential 3D (FS3D) and spatial videos up to 1080p per eye in stereo. PICO OS 5 windows still show a single view in 2D.
- Fixed some 3D videos splitting in half when switching to a window. The window option is hidden for Insta360 and DJI originals that require stitching.
- Window mode adjusts network buffering to available memory and passes the video frame rate to the decoder. Improved streaming of older AVI and MPEG-4 MKV files up to 1080p on Android 10 headsets.
- View fisheye photos at up to 16K. A preview appears first, and full detail loads when you keep the photo open. The preview stays if memory or storage is low.
- Large PNG photos now load with less memory, and 360° panoramas show fine detail sooner. The same photo is also less likely to open at a different resolution each time.
- Turn pages in comics, magazines and PDFs by tapping the left or right side. Tap the middle to show the controls. Ordinary photos still show the controls by default. To switch them the same way, turn on “Tap photo sides to switch” in Adjust image → Photo browsing.
- With “Right to left” reading order, tapping, pinch swipes, the stick, page buttons and the page animation now all follow the same direction, including single pages of archived comics and PDFs. Custom stick assignments for turning pages stay as you set them.
- Updated the lightweight person segmentation models for AI passthrough. You can still switch to the standard model.
- On XR2 Gen 1 headsets, passthrough without composition layers now follows the output resolution setting. Auto caps the width at 4096 pixels. Choose original size to keep the source resolution.
- When Picture quality mode enlarges a video, the playback bar now shows “Super resolution” or “Anime4K” after the resolution. If super resolution stops because the headset can't keep up, a notice appears at the top left for 3 seconds.
- Fixed Blu-ray PGS and DVD bitmap subtitles appearing squashed or too narrow after cropping black bars.
- You can now delete Emby movies in their own folders and .strm entries. Review the files or folders before confirming. If another title could be deleted or the list can’t be verified, the player blocks deletion and explains why.
- Fixed some videos failing to open from folders with many files on 115 Cloud Drive.
- Reduced playback interruptions when seeking in Quark videos. If a cloud drive can’t refresh a playback link, the player tries to keep using the previous link.
- Selecting an .xpi link in the official Firefox Add-ons store now opens the installation prompt in the built-in browser. Other sites’ .xpi files are still saved as downloads.
- If the start of a file is empty, the player warns that the download or upload may be incomplete and suggests trying again.
- Fixed walls or entire scenes turning white when reopening some imported scenes.
- Complex scene imports now simplify and merge models first, so fewer objects such as walls and furniture go missing.
- Imported scenes now scale automatically to reduce size mismatches. The manual scale range has expanded from 0.05–20× to 0.01–100×.
- Fixed a thin dark seam that could appear directly behind the viewer in 360° videos and panoramic photos displayed through composition layers.
- Fixed a QIYU startup issue introduced in 0.20.11 that could leave websites, cloud sign-in pages and PC streams blank or cause a black passthrough view on some models.

### Windows PCVR beta

- All four theaters have new seating, lighting and carpets. Cinema screens keep the same fabric texture when playback starts. The VHS room has a redesigned leather armchair, TV and tabletop décor.
- Raised the seating so the center of the screen is near eye level from the default seat in the Grand hall. Seat numbers and saved seats are unchanged.
- Adjusted seating positions to give you more room to lean back. Nearby seats have more detailed folds and reflections. Fixed distant backrests and headrests flickering, disappearing or showing the wall behind them as you move.
- Virtual surround, on by default, lets you hear 5.1 and 7.1 sound from all around you. Match the scene plays sound from the screen and speakers of the cinema, cabin, attic, beach or concert you are in, for plain stereo too. You can also choose Stereo only. Set a global preference, override it per video in the audio panel or choose separately for music.
- Nearby fans in Galaxy Concert have more detailed outfits and more natural movements, from gripping glow sticks to relaxing their fingers. Eight new animal hoods bring the total to 17.
- Turn pages in comics, magazines and PDFs by tapping the left or right side. Tap the middle to show the controls. Ordinary photos still show the controls by default. To switch them the same way, turn on “Tap photo sides to switch” in Adjust image → Photo browsing.
- With “Right to left” reading order, tapping, pinch swipes, the stick, page buttons and the page animation now all follow the same direction, including single pages of archived comics and PDFs. Custom stick assignments for turning pages stay as you set them.
- Updated the lightweight person segmentation models for AI passthrough. You can still switch to the standard model.
- Added P512, a person segmentation model trained specifically for video at 512×512. Changing the resolution switches back to the adjustable lightweight model.
- When Picture quality mode enlarges a video, the playback bar now shows “Super resolution” or “Anime4K” after the resolution. If super resolution stops because the headset can't keep up, a notice appears at the top left for 3 seconds.
- Fixed Blu-ray PGS and DVD bitmap subtitles appearing squashed or too narrow after cropping black bars.
- You can now delete Emby movies in their own folders and .strm entries. Review the files or folders before confirming. If another title could be deleted or the list can’t be verified, the player blocks deletion and explains why.
- Fixed some videos failing to open from folders with many files on 115 Cloud Drive.
- Reduced playback interruptions when seeking in Quark videos. If a cloud drive can’t refresh a playback link, the player tries to keep using the previous link.
- If the start of a file is empty, the player warns that the download or upload may be incomplete and suggests trying again.
- Fixed walls or entire scenes turning white when reopening some imported scenes.
- Complex scene imports now simplify and merge models first, so fewer objects such as walls and furniture go missing.
- Imported scenes now scale automatically to reduce size mismatches. The manual scale range has expanded from 0.05–20× to 0.01–100×.
- Fixed choppy scrolling and video with high CPU use on web pages on some PCs, most noticeable with a monitor of 2560×1440 or smaller. Pages also stay smooth after a virtual display is added or removed.

## 0.20.12 — 2026-12-27

The Meta store build, 0.20.12.1, includes the same features and fixes as 0.20.12.

### Standalone headsets

- Watch your own flat videos in Galaxy Concert. The main and two side screens play in sync under a sky of shifting auroras and planets.
- Turn the crowd’s glow sticks on or off in scene settings. Pick one of eight colors or create your own. Enable “Lead the crowd” and wave from side to side to get everyone moving.
- Trigger flames, spark fountains, smoke jets and lasers from the console in front of you. Combine effects and adjust the volume of the crowd, cheers and stage sounds separately from the video.
- Use WebXR in the Quest browser built into Thru3D. Enable “VR websites” under General in browser settings and restart the app. It’s off by default. Approve each site on first use and press the left controller’s menu button to exit VR.
- Play original .osv files from DJI Osmo 360 and Osmo 360 II directly. Both lenses are stitched into a 360° view. Turn on stabilization to level the horizon and smooth out camera shake.
- Insta360 ONE X and ONE X2 .insp photos open directly, stitched into 360° panoramas.
- Select YouTube in playback modes for local YouTube 360° (EAC) files. Choose 2D, side-by-side 3D or top-and-bottom 3D. Your choice is saved per video.
- PC streaming now has separate sharpness, noise reduction and super resolution controls. Only sharpness and noise reduction are available with 2D-to-3D conversion or AI passthrough.
- Picture quality mode adds Lock super resolution, which keeps super resolution on even if the frame rate drops.
- The library loads several previews at once and prepares the next page, with no per-folder limit by default. If loading affects the frame rate, previews continue one at a time instead of repeatedly stopping.
- Brief frame drops within 3 seconds of using a menu no longer lower the scene resolution. This helps keep menu edges aligned with the text.
- Improved stitching for Insta360 X5 and X6 originals (.insv): the views from the two lenses line up more closely at the seams.
- Fixed a slight zoom in Insta360 ONE X footage recorded at 100 fps.
- Fine-tune either end of a loop in 0.1-second steps, or hold for 0.5-second steps. Release to preview. Loops can now be as short as one second.
- Point at a playback button with your controller or hand to keep the bar visible. It hides 5 seconds after you move away or after 20 seconds without movement.
- Keep your viewing direction as you flip through immersive photos. Switching from 180° to 360° preserves your horizontal heading.
- View side-by-side 3D photos in picture-in-picture with a new button. Side-by-side and top-and-bottom layouts are detected automatically when specified in the filename.
- Subtitle search recognizes the title, season and episode from more file and folder names, and lists the film from the matching year first. If the episode is unknown, it asks for it.
- Search for subtitles when opening a video from another app. Your selection applies only until you close the video.
- Fixed some Blu-ray titles staying in menu mode after selection, which prevented subtitle searches.
- Translate comics, live speech and full subtitle tracks into Thai, Vietnamese or Indonesian. Read-aloud voices are unavailable for these languages.
- Live translation now recommends the “High accuracy” speech model for Mandarin.
- If an Emby series or season opens with an empty list, the player tries another way to find seasons and episodes while keeping your sort order.
- If the server is busy when you cast from a phone or open a DLNA video, the player tries once more. When a 115 drive gives no download address, the message now says so.
- Network speed checks use a five-second average so a brief spike won’t mask a connection that’s too slow for playback.
- On Android 14 and later, fixed repeated thumbnail generation and false file change warnings when moving, deleting or renaming local files.
- Get clearer guidance when a spatial video lacks left and right eye information or Android blocks access to Android/data or Android/obb.
- Added a fallback for external mouse movement, clicks and scrolling in the player and during PC streaming on PICO 4 Ultra and similar headsets.
- The Quest app no longer requests permission to read phone status.
- Reduced rendering load with menus open during 2D-to-3D conversion on QIYU. Sustained frame drops trigger the highest performance mode.

### Windows PCVR beta

- Watch your own flat videos in Galaxy Concert. The main and two side screens play in sync under a sky of shifting auroras and planets.
- Turn the crowd’s glow sticks on or off in scene settings. Pick one of eight colors or create your own. Enable “Lead the crowd” and wave from side to side to get everyone moving.
- Trigger flames, spark fountains, smoke jets and lasers from the console in front of you. Combine effects and adjust the volume of the crowd, cheers and stage sounds separately from the video.
- Play original .osv files from DJI Osmo 360 and Osmo 360 II directly. Both lenses are stitched into a 360° view. Turn on stabilization to level the horizon and smooth out camera shake.
- Insta360 ONE X and ONE X2 .insp photos open directly, stitched into 360° panoramas.
- Select YouTube in playback modes for local YouTube 360° (EAC) files. Choose 2D, side-by-side 3D or top-and-bottom 3D. Your choice is saved per video.
- PC streaming now has a picture quality mode with sharpness, denoise and super resolution. Its button is at the top right of the PC control menu. Sharpness and denoise also work with 3D conversion and cutouts.
- Picture quality mode adds Lock super resolution, which keeps super resolution on even if the frame rate drops.
- The library loads several previews at once and prepares the next page, with no per-folder limit by default. If loading affects the frame rate, previews continue one at a time instead of repeatedly stopping.
- Brief frame drops within 3 seconds of using a menu no longer lower the scene resolution. This helps keep menu edges aligned with the text.
- Improved stitching for Insta360 X5 and X6 originals (.insv): the views from the two lenses line up more closely at the seams.
- Fixed a slight zoom in Insta360 ONE X footage recorded at 100 fps.
- Fine-tune either end of a loop in 0.1-second steps, or hold for 0.5-second steps. Release to preview. Loops can now be as short as one second.
- Point at a playback button with your controller or hand to keep the bar visible. It hides 5 seconds after you move away or after 20 seconds without movement.
- Keep your viewing direction as you flip through immersive photos. Switching from 180° to 360° preserves your horizontal heading.
- View side-by-side 3D photos in picture-in-picture with a new button. Side-by-side and top-and-bottom layouts are detected automatically when specified in the filename.
- Subtitle search recognizes the title, season and episode from more file and folder names, and lists the film from the matching year first. If the episode is unknown, it asks for it.
- Fixed some Blu-ray titles staying in menu mode after selection, which prevented subtitle searches.
- Translate comics, live speech and full subtitle tracks into Thai, Vietnamese or Indonesian. Read-aloud voices are unavailable for these languages.
- Live translation now recommends the “High accuracy” speech model for Mandarin.
- If an Emby series or season opens with an empty list, the player tries another way to find seasons and episodes while keeping your sort order.
- Network speed checks use a five-second average so a brief spike won’t mask a connection that’s too slow for playback.
- Fixed sorting by modified date having no effect on folders. Folders on this PC and on network shares now follow the date order too. WebDAV drives keep the chosen order when “Folders first” is off, and can also be sorted by size.
- Fixed clicks on web pages landing lower than the pointer on some PCs. Users, libraries and the play button on Emby’s web page now respond where you point. Clicks on cloud drive sign-in pages also stay accurate after zooming in.
- Fixed danmaku from a file beside the video sometimes stopping after you switch audio tracks.
- If the server is busy when you cast from a phone or open a DLNA video, the player tries once more. When a 115 drive gives no download address, the message now says so.

## 0.20.11 — 2026-12-26

### Standalone headsets

- New Window mode on Quest and PICO. Switch between immersive playback and a system window without losing your place. Browse local files, SMB shares, cloud drives and media servers, switch subtitles and play episodes in sequence.
- The Quest window supports stereo video and 2D-to-3D conversion with adjustable depth.
- PICO Space Pro supports stereo video and 2D-to-3D conversion in a window. On PICO 4, the window shows one eye of a 3D video. Return to immersive mode for stereo viewing.
- **Source update** After the 0.20.11 builds, we fixed a missing Window mode button on PICO 4 Ultra running Android 14. The source now uses the same window mode as PICO 4. The original 0.20.11 APKs do not include this fix.
- Compatible local and SMB videos can play backwards. Toggle continuous reverse playback with Reverse on the playback bar or in More. By default, hold grip + trigger + stick down to reverse temporarily; releasing restores the previous state.
- Reverse playback is muted and hides subtitles and danmaku. 8K videos are sampled at 15 fps with reduced detail. Reverse playback is unavailable for cloud drives, media servers, discs, casting and web videos, or while using 2D to 3D, AI people passthrough, transcription/translation or narration.
- Reverse playback also works in Compatible display mode. Reverse stays visible under More, with an explanation when unavailable.
- New Auto Vertical Alignment in Stereo View checks multiple frames before correcting height differences between the left and right views of stereo VR180 videos. Off by default. Adjusting the vertical offset manually turns it off.
- Shift primary and secondary subtitles independently by up to 60 seconds in either direction, in 0.1-second steps. Offsets are saved per video and subtitle track.
- A logo and loading animation appear at startup. Some features load later so the library can open sooner. QIYU still opens the player directly.
- To reduce app size, lightweight Japanese and English transcription, read-aloud, voice cloning and 360° photo-to-3D models now download as needed. Interrupted downloads can resume, and compatible models already on your device are reused.
- Subtitle controls, Subtitle Translation in the toolbox and Settings now share your transcription choices. Each language remembers its own model version.
- Fixed some 60 fps MP4 videos exported by frame interpolation tools playing at about 30 fps with video lagging behind audio. This affects H.264 and HEVC files missing frame presentation timing.
- Fixed a black screen when some videos were paused on the first frame on Quest.
- On PICO Space Pro, VR180 perspective correction stays visible but disabled in Compatible mode, with an explanation. Switching back to Standard restores your setting.
- Reduced repeated buffering over the network for MP4 files that store audio and video far apart.
- For network videos up to 1080p, the player tries software decoding if the hardware decoder fails to produce the first frame.
- Fixed silent recordings after pausing. A/B clip exports use the track you selected manually or prefer the film’s default audio track in Auto mode.
- If headset audio output fails during PC streaming, the player tries to restore sound without disconnecting the video.
- Play Beta now identifies HLS and MP4 streams more reliably, reducing playback failures and incorrect selections on pages with multiple videos or audio tracks.
- The hand gesture lock is always on the left of the browser’s bottom bar, even with the window frame visible and outside fullscreen.
- Reduced delays and timeouts when signing in to SMB with an email address, including Microsoft accounts.
- Improved playback on DLNA servers that listed videos but failed to return individual file details.
- Fixed missing subfolders and videos in some Thunder Cloud Drive folders.
- When a cloud drive refuses to open a video, its error code is now shown. If your sign-in has expired, you are asked to sign in again.
- After watching several episodes in a row, closing playback returns the list to the episode you just watched, even if restoring folder positions is off.
- Fixed “Media server view” in the local library showing nothing from a chosen folder that contains a .nomedia file.
- Added support for reading lens calibration data from Insta360 X4 originals. Not yet verified with X4 footage.
- Green and blue screen removal now starts new videos with the color and values you used last.
- Fixed an unexpected message that could appear when quickly toggling 2D-to-3D conversion.

### Windows PCVR beta

The shared source includes a subtitle slider adjustment, a Spanish text correction and related tests added after the Windows package was built.

- Install extensions in the built-in browser from Microsoft Edge Add-ons or a local folder. Review permissions before installing. Some extensions may not be compatible.
- Enable, disable or remove extensions and open their pop-ups and settings. Store extensions are checked daily for updates. New permissions require your approval.
- The hand gesture lock is always on the left of the browser’s bottom bar, even with the window frame visible and outside fullscreen.
- Fixed missing subfolders and videos in some Thunder Cloud Drive folders.
- After watching several episodes in a row, closing playback returns the list to the episode you just watched, even if restoring folder positions is off.
- Fixed adding a NAS on your network when Windows was already connected to it with another account.
- Fixed videos with built-in passthrough turning the background black after seeking, with the passthrough button left loading.
- Fixed glass, lamps, and leaves in a scene showing through 2D videos.
- Photos in Spatial stereo now appear in their final form when you switch, without the background jumping back and forth.
- On web pages that scroll, a slight hand movement while pressing the trigger still counts as a click. This fixes selecting a user when signing in to Emby on the web.
- Play Beta now identifies HLS and MP4 streams more reliably, reducing playback failures and incorrect selections on pages with multiple videos or audio tracks.
- Subtitle controls, Subtitle Translation in the toolbox and Settings now share your transcription choices. Each language remembers its own model version.
- Green and blue screen removal now starts new videos with the color and values you used last.
- When a cloud drive refuses to open a video, its error code is now shown. If your sign-in has expired, you are asked to sign in again.
- “Stereo viewing” adds “Auto vertical alignment”, which corrects height differences between the two eyes in VR180 videos to reduce double images. Off by default. Adjusting “Vertical” by hand turns it off.
- “Subtitle sync” now covers 60 seconds either way instead of 10, still in 0.1-second steps. Embedded subtitles also show correctly when moved much earlier.
- Fixed “Media server view” in the local library showing nothing from a chosen folder that contains a .nomedia file.
- Added support for reading lens calibration data from Insta360 X4 originals. Not yet verified with X4 footage.

## 0.20.10 — 2026-12-25

### Standalone headsets

- Modern is now the default layout. If you chose Classic before, it stays. Switch at any time in Settings → Display → Interface layout.
- In the Modern layout, the playback bar can hold buttons for seeking, single frames, mute, the next audio track or subtitles and more. The image bar can be arranged too. Open More → Edit playback bar.
- Unavailable custom buttons stay in place and dim. A dot shows when Picture Quality mode is on in either layout.
- View stereo 180° and 360° photos and mono 180° photos at up to 16K (JPEG, PNG, WebP, TIFF). Keep a photo open to load full detail. The preview stays if memory or storage is low.
- Hold grip + trigger and push the stick up to play at 1.5×, 2× (default) or 3×. Release to restore your previous speed. Custom buttons you already set stay as they are, and the shortcut can be changed.
- Set intro and outro skips of 0–5 minutes each in playback settings. Off by default, saved by folder or season and marked on the timeline. Resuming and opening bookmarks bypass intro skipping.
- The Gaussian splat viewer starts and resets at 100,000 points. Smaller models display in full. Drag the slider to see the point count and frame rate live. A warning appears if the frame rate stays low after raising the limit.
- Private windows leave no browsing history. Closing the last one clears private cookies and sign-ins. Delete individual history entries, clear all history or remove data for a single site.
- Install and manage Firefox extensions from the browser toolbar. Review permissions before installing. Some desktop extensions may be incompatible.
- Perspective correction under Picture Quality → Plugins straightens lines ahead when zooming out of full-width side-by-side VR180 videos. Edges may still curve. It defaults off and is saved per video. Turning it on enables Picture Quality mode. Conflicts with denoising, super-resolution upscaling or frame interpolation are explained when those options are disabled.
- Frame interpolation remains off by default. When enabled, it defaults to 60 fps. Turn off the cap to match the headset refresh rate. Saved per video.
- If pages or videos appear black, try Compatibility under Settings → Video → Quality and performance. It aims to keep web pages sharp. Videos and photos may look softer and GPU load may increase. Frame interpolation and Anime4K are unavailable.
- Emby now favors the more recent resume position across devices. Browse recognized series by season with episodes in numerical order.
- When an Emby server ignores sorting, the player tries to sort the full list locally. Large or incomplete lists keep the server order.
- Improved playback recovery after enabling 2D-to-3D or changing display modes on Emby servers with stream limits.
- Fixed some subtitles in VR videos suddenly changing size or line breaks, which reduces lines appearing doubled.
- Subtitle translation resumes when you return to the app unless you paused it manually. Pause All no longer blocks new jobs. If a video cannot be added, the app explains why.
- Fixed failures saving subtitles beside previously played videos on 115. If search fails, the player checks the original folder when possible.
- Improved metallic reflections and lighting on imported models to reduce overly bright or dark areas. Color textures retain more detail when texture memory is limited.
- The Gaussian splat viewer avoids redundant work when moving without turning, preserving image detail.
- Fixed models and the puzzle board appearing far away when the model viewer or a puzzle was opened in the cinema or on the beach. Closing them returns you to your seat.
- Improved network playback of older MPEG-4 MKV files up to 1080p on Android 10 headsets. Fixed premature stall detection after switching to software decoding.
- Reduced frame dropping on some hardware-decoded videos when the picture lags behind the audio. Slow decoding can still cause sync issues.
- Fixed Copy not working for selected text in the browser.
- Fixed the exit confirmation becoming unresponsive while casting content of unknown duration.
- The full offline update history is now available in all seven interface languages, including Spanish, Korean and German.

### Windows PCVR beta

- The Windows PCVR beta is now available. Connect your headset via OpenXR to watch VR videos and 3D movies and view spatial photos on your PC.
- A streamed PC desktop can be turned into 3D, have its people cut out, or both at once. Only the cropped part is processed.
- The web browser has private windows: they write no history and keep their sign-ins and cookies apart from the ordinary ones. These are cleared when the last private window closes.
- Settings now offer Video time positioning: Speed jumps to a nearby keyframe and shows the picture sooner, Precise goes to the very moment chosen. Speed is the default, and bookmarks can have their own choice.
- The current viewing mode, such as 180° or 3D, can be locked for the films and pictures opened after it. Files that state their format in the name, and files with a mode of their own, keep it.
- Modern is now the default layout. If you chose Classic before, it stays. Switch at any time in Settings → Display → Interface layout.
- In the Modern layout, the playback bar can hold buttons for seeking, single frames, mute, the next audio track or subtitles and more. The image bar can be arranged too. Open More → Edit playback bar.
- Hold grip + trigger and push the stick up to play at 1.5×, 2× (default) or 3×. Release to restore your previous speed. Custom buttons you already set stay as they are, and the shortcut can be changed.
- Set intro and outro skips of 0–5 minutes each in playback settings. Off by default, saved by folder or season and marked on the timeline. Resuming and opening bookmarks bypass intro skipping.
- Improved metallic reflections, textures and lighting on imported models. Models with baked lighting are less likely to appear too bright or dark.
- The Gaussian splat viewer now has a slider for the number of points and shows the frame rate. It starts with every point; lower it if your graphics card cannot keep up.
- Unencrypted Blu-ray images whose beginning or navigation files are damaged, but whose film is intact, now play the main film.
- Fixed jumps in TS and M2TS films landing later than chosen, and showing no picture near the end.
- Fixed some subtitles in VR videos suddenly changing size or line breaks, which reduces lines appearing doubled.
- In Subtitle translation, films added after Pause all now start as usual. A film that cannot be read says why, for example when it was moved, needs a new sign-in or its cloud drive did not respond.
- Fixed models and the puzzle board appearing far away when the model viewer or a puzzle was opened in the cinema or on the beach. Closing them returns you to your seat.
- Perspective correction, a new picture quality plugin, straightens lines such as door frames and rooflines in front of you when you zoom out in VR180. Lines near the edges may still curve. It is off by default, turns on the picture quality mode with it, and works together with denoise, super resolution and frame interpolation.
- Frame interpolation now goes up to 60 fps by default, which is easier on the graphics card. Turn off “Limit to 60 fps” to follow the headset’s refresh rate.
- Fixed 5.1 and 7.1 videos sounding louder in one ear, with voices coming only from the right. Both ears are also equal when the Windows output is set to 5.1 or 7.1, and live captions no longer hear the sound more than once there. Some videos with uncompressed audio are no longer silent.
- 2D to 3D and portrait passthrough now show that the model is being prepared. If the graphics card takes long, the CPU starts first and the card takes over when it is ready. Turning the effect off and on, or opening the next video, no longer means waiting again.
- Fixed Add scene seeming to return to the previous page. Scenes, panoramas, items to place, background music and picture-in-picture images are now chosen inside the headset. Scenes, items and music can also come from shared folders and cloud drives.
- Downloading the speech recognition model now shows when it is connecting and how much has arrived. If one address cannot be reached, the next is tried sooner.
- The seam between the two lenses of Insta360 panoramas looks more natural: people and objects close by no longer lose a slice, and both sides match in brightness.
- Portrait passthrough on web pages now uses the matting model and processor chosen in Settings. If the graphics card takes long to prepare, the CPU starts first.
- If the PC's default VR software cannot reach the headset while SteamVR is open, the player now switches to SteamVR by itself. If there is still no headset, a page says why and lets you retry instead of closing.
- DVD (VIDEO_TS) and Blu-ray (BDMV) folders on cloud drives and WebDAV now play as discs, with title selection and 3D Blu-ray. Encrypted discs are not supported.
- A shared (SMB) folder's server is found again automatically after its IP address changes, so you no longer need to add it again.
- When speech models, scenes or fonts cannot be downloaded directly, the player now tries again through the playback proxy or the Windows system proxy.
- The web browser can now have up to four windows open at once. Tabs can be moved to another window, and windows can be merged.
- VR pictures are now shown at their full size, up to 16384×16384. Fixed 8K side-by-side pictures on this PC showing at half their resolution.
- Dolby Vision Profile 7 films now use their FEL enhancement layer, in MKV, MP4, TS and UHD Blu-ray. This needs hardware decoding. The info page shows the Dolby Vision type and whether the enhancement layer is applied. Profile 20 spatial films no longer look green when played in 2D.
- With AI portrait passthrough on, the 3D button and 3D strength now work on flat films, so the person cut out has depth.
- Added Play Beta for Youku, iQIYI, CCTV and Tencent Sports (clips, live matches and replays) in the browser. The button appears once the adverts before the video are over.
- Fixed some web videos playing only sound for several seconds, with the picture frozen, after opening or seeking.
- Open source licenses now lists the components this Windows version really uses. Fixed most license texts not opening.
- Fixed pictures in shared folders and cloud drives reporting that they cannot be shown and needing a second press to turn. The next picture is now loaded ahead. Pictures on media servers can now be opened.
- On web pages that do not scroll, such as Emby's user selection, a button is now clicked even if your hand slips a little while pulling the trigger.
- Subtitle and XML comment files next to a video now load automatically, also for videos in shared folders, cloud drives, media servers and DLNA. M4A dubs named like the video can be chosen as audio tracks.
- For videos from a media server, pointing at the timeline now shows the picture and chapter at that point, if the server has made preview images.
- The photo wall now shows pictures from shared folders, cloud drives and media servers. Turning through pictures on a cloud drive or media server no longer stops at the first page.
- Play songs directly from the folders of shared drives, cloud drives and DLNA servers.
- DLNA lists now show covers and can open books, comics and 3D models. Folders use one of their pictures as a cover.
- Open .strm files. WebDAV videos with question marks, quotes and similar characters in their names are now listed.
- Delete single entries of the browsing history. A new Website data page clears cookies and sign-ins for one website or for all of them.

## 0.20.9 — 2026-12-24

### Standalone headsets

- The interface now supports Spanish, Korean and German and can follow your system language. Release notes appear in English for these three languages.
- The wider Modern menu (Beta) now shows 18 file cards per page, up from 12. The source bar and icons are larger, and settings categories are on the left.
- Drag any corner of the Modern main menu to resize it from 70% to 130%. The size persists after restart. Corner handles and percentages are easier to see.
- Under Settings → Video → Automatic mode matching, filename matching and frame analysis are on by default. The aspect ratio fallback is off by default. Manual choices take priority.
- If the opening is inconclusive, the player checks again during playback. For 2:1 videos it compares the two views at higher resolution. Unclear results default to flat playback. You can also select Recheck in Mode.
- Improved Insta360 .insv stitching to reduce missing detail at close range and match brightness and color across lenses. Hands very close to the camera and areas near the selfie stick may still be misaligned.
- Less buffering when Insta360 originals play over a network. Files that hold both lenses no longer download the same data twice.
- View JPEG, PNG, WebP and HEIC images at up to full 8K (8192×4096). Images are scaled down when memory is low.
- Select a picture with a controller in decoration mode to crop or soften its edges. Each copy keeps its own edits without changing the original. If any copy is cropped, the picture is excluded from online sharing in that scene.
- Convert scene photos to 3D and set the depth from 10% to 200% (default 60%). Settings are saved with the scene. Photos with transparent pixels are not supported.
- Resume individually favorited videos from Favorites even after their entries are deleted or expire from Recently Played. Favoriting a folder alone does not preserve progress for its videos.
- Built-in samples now use labels and static arrows for 2D-to-3D and AI person passthrough so flashing buttons no longer distract from gaze controls.
- The standalone Gaussian splat viewer preserves more visible detail and reduces diagonal streaks and gaps in dual-layer SHARP PLY models. Point limits for scene decorations are unchanged.
- Reduced periodic stutters caused by repeated writes of diagnostic data during playback.
- Fixed local library sort options being ignored or lost when reopening photo albums, music albums, series and folders. Numbers in titles now sort numerically.
- Fixed walls hiding people in the Wizard's Attic and Christmas Cabin when using AI person passthrough with the scene visible in VR180, 360° or fisheye videos.
- Fixed VR180 videos shifting vertically or horizontally when toggling AI person passthrough with space lock enabled.
- Fixed the loading spinner staying on after AI person passthrough was active.
- Fixed an incorrect wait time briefly appearing when network buffering starts.
- If a named SMB server is unreachable at its saved IPv4 address, the player tries to find it by name. It updates the address only after verifying the computer name and successfully reading from the server.
- Fixed series and folders failing to open from the Emby home carousel.
- Fixed authentication failures when opening some WebDAV videos from Recently Played.
- Improved video detection on 115 Cloud Drive when a folder has the same name as the video.
- SMB, WebDAV and cloud drives now hide macOS “._” companion files when the matching originals are found.
- Fixed long horizontal text subtitles getting cut off in VR. Lines shrink to fit when needed, and the next subtitle starts at your chosen font size.
- Fixed controller rays passing through the streamed desktop while the virtual keyboard was open.
- Fixed source icons and Komga bookshelf stars overlapping the bottom bar after their cards scrolled out of view in both Classic and Modern layouts.

### Windows PCVR beta

These notes cover the [Windows source snapshot](docs/PCVR.md). The 0.20.9 preview predates the fallback to SteamVR and the CPU start for 3D conversion. The source also includes direct playback of Insta360 originals introduced in the Windows 0.20.8 beta.

- Play DVD and Blu-ray ISO images from shared (SMB) folders, cloud drives and media servers, and choose their titles. Unencrypted DVD and Blu-ray discs now offer Disc menu, with buttons you can click with the ray. Menus of 3D Blu-ray discs and BD-J menus are not supported.
- Portrait passthrough can now show your real room: turn off Keep background during passthrough. Temporary passthrough, window passthrough and the Passthrough background work too. First turn on chroma key in your streaming app (Key Content in SteamVR with Steam Link 2.1 or later on the headset, RGB Chroma Key in ALVR, or VR passthrough in Virtual Desktop). The default key color is green.
- Fixed AI passthrough in VR videos with the scene kept: people were missing in the Wizard's Attic and Christmas Cabin, and the video background stayed in the giant-screen cinema.
- Added automatic stereo focus for 3D VR videos. It aligns the two eyes for the part you are looking at, so close subjects are easier to view.
- 2D to 3D and portrait passthrough now show that the model is being prepared. If the graphics card takes long, the CPU starts first and the card takes over when it is ready. Turning the effect off and on, or opening the next video, no longer means waiting again.
- Read e-books and comic archives from shared folders, cloud drives and media servers. Reading progress for EPUB, PDF and comics is synced with Komga. Books and comics show their covers in Recent.
- 3D models, scenes, pictures and music in shared folders, on cloud drives and on media servers can be added directly to My items, scenes and background music.
- Media servers can show animated covers. Turn on Auto-play animated covers in the media server settings. Videos on this PC use the cover stored in the file when there is one.
- Whole folders can be deleted on this PC and in shared folders. The number of files is shown first. Folders on this PC go to the Recycle Bin, while those in shared folders are deleted permanently.
- Subtitles made by Subtitle translation for films on cloud drives can now be saved beside the film too.
- The wider Modern menu (Beta) now shows 18 file cards per page, up from 12. The source bar and icons are larger, and settings categories are on the left.
- Drag any corner of the Modern main menu to resize it from 70% to 130%. The size is saved when you let go and restored on restart.
- New automatic video mode settings separately control filename matching, frame analysis, and aspect-ratio inference. Re-detect during playback while preserving manual choices.
- Select a picture with a controller in decoration mode to crop or soften its edges. Each copy keeps its own edits without changing the original. If any copy is cropped, the picture is excluded from online sharing in that scene.
- Turn photos in your scene into 3D, adjust the depth and save the settings with the scene. Photos with transparent pixels are not supported for 3D conversion.
- Resume individually favorited videos from Favorites even after their entries are deleted or expire from Recently Played. Favoriting a folder alone does not preserve progress for its videos.
- The Gaussian splat viewer preserves more detail when moving around or zooming in on SHARP models, with fewer diagonal streaks and gaps on some dual-layer PLY files.
- If the PC's default VR software cannot reach the headset while SteamVR is open, the player now switches to SteamVR by itself. If there is still no headset, a page says why and lets you retry instead of closing.

## 0.20.8 — 2026-12-23

### Standalone headsets

- Added the Modern (Beta) layout, with a top icon rail that expands to show labels on hover and a customizable playback toolbar. Switch via Settings > Display > UI layout. Classic is the default.
- Added direct playback of Insta360 .insv originals from X5, X6, ONE X and ONE RS 1-Inch. Place separate lens files in the same folder. Available on all headsets, with automatic stitching of up to 8K 360° panoramas, local and network playback, horizon leveling and stabilization (on by default), and .lrv previews when hardware decoding is insufficient. Improved SMB read speeds and fixed white flashes when seeking.
- Enabled Dolby Vision Profile 7 FEL dual-layer hardware decoding and enhancement-layer reconstruction by default on first-generation XR2 headsets. Verified on Quest 2 and PICO 4, with expanded model recognition for PICO 4 Ultra.
- Added spatial video recording on compatible headsets, saving full-width side-by-side 3D MP4 files with device-dependent resolution, 30/60 fps and optional audio. Photo and video settings are integrated into the camera panel, with direct playback of recordings.
- Added horizontal and vertical mirroring for VR videos, remembered per video. Horizontal mirroring swaps the eyes automatically to preserve stereo depth, with a customizable controller shortcut.
- Added independent last-picture settings for web videos opened in the built-in player. Quality, frame interpolation and other picture preferences can carry over between web videos, separately from regular videos. Off by default.
- Added a left-to-right reveal animation when manually enabling 2D-to-3D on videos and photos (on by default, optional). Guided sample media highlight 2D-to-3D and AI passthrough controls.
- Reorganized settings in both layouts into two levels. Playback, subtitles, picture quality and photo panels use tabs, reduced panel heights and consistent controls.
- Improved contrast in both layouts across light and dark themes, fixing white text on white cards, hard-to-read hover states and theme switching in picture-in-picture.
- Improved AI warm-up so CPU models no longer wait for unused GPU compilation. Reduced repeated compilation and prepared shaders and photo matting models earlier, reducing first-use 2D-to-3D and AI passthrough delays and photo browsing stalls.
- Improved Blu-ray title selection to prioritize complete stereoscopic features and avoid selecting short intros or extras. Matching 2D and 3D versions remain separately selectable.
- Improved Blu-ray 3D MVC compatibility, fixing startup, clip and layer transition stalls, seeking failures, and TrueHD/AC-3 audio issues across segments in some titles.
- Improved reading of problematic Blu-ray ISO and SSIF sources, including complete SSIFs without separate base-video files and recovery using verified UDF backup indexes on some damaged discs. Reduced redundant reads at damaged regions.
- Improved SMB connections by computer name. When a hostname resolves to multiple addresses, the player tries them concurrently to reduce directory-loading timeouts and suggests an IP address if connection fails.
- Improved initial playback retries when the 115 cloud drive limits concurrent connections, waiting up to about 20 seconds to reduce failures caused by temporary limits.
- Linking Baidu Netdisk now uses a private session so you no longer sign in automatically with an existing account.
- Fixed slashes and backslashes in filenames causing files to disappear or folder loading to fail on 115, Quark, Aliyun Drive and other supported cloud drives. Slashes are displayed as full-width characters, and files can be searched and opened.
- Fixed controllers being unable to interact with the streamed desktop while the virtual keyboard was open. Clicking, scrolling and dragging remain available outside the keyboard.
- Fixed local ISO files selected through the system file picker potentially failing to open without all-files access permission.
- Fixed saving subtitles to 115 cloud drive potentially reporting that a video had moved when search results omitted it. The player now rechecks the original folder.
- Fixed photo card selection marks sometimes being obscured by cover images.

### Windows PCVR beta

This [Windows source update](docs/PCVR.md) includes the shared layout changes and features introduced in later 0.20.7 beta builds. The latest packaged Windows beta is still 0.20.7. Some features require separate models, codecs or services.

- The shared player adds the Modern (Beta) layout and a customizable playback toolbar. Classic remains the default.
- Play unencrypted 3D Blu-ray images and folders, MTS files from Sony 3D camcorders, iPhone spatial videos and FS3D films in 3D automatically. If the PC cannot keep up, the film continues in 2D.
- Videos on YouTube and other sites can be opened in the built-in player from the page, or by pasting their address in Video URL.
- Automatic 3D and AI matting follow the picture more closely, with less trailing when people move. Alpha model size can be set from 256 to 512.
- Picture quality mode adds frame interpolation and Anime4K. Web pages can also be sharpened, denoised and colour adjusted.
- Open GIF, APNG, animated WebP, AVIF, RAW and HEIC pictures. Cut people out of photos, turn 360° panoramas 3D, view both eyes of spatial photos, and turn a photo into a Gaussian model.
- Read PDF files. Text in comic bubbles can be recognised, translated and read aloud.
- Clone a voice from your own recording or a clip of a film, and have it read subtitles, books and comics. Recordings and voices stay on this PC.
- Search for subtitles online and save them next to the film.
- The local media library adds a media server view that recognises films and series and shows them as posters.
- Network films reconnect after an interruption and continue after the PC sleeps. Dolby Vision Profile 5 films show their proper colours. When a film cannot be opened, the reason is shown.

## 0.20.7 — 2026-12-22

### Standalone headsets

- Added dual-layer hardware decoding and enhancement-layer reconstruction for Dolby Vision Profile 7 FEL (SDR output), including single-track MKV/MP4, dual-track MP4 and UHD Blu-ray ISO, BDMV and M2TS. Verified on Quest 3 and enabled by default on PICO 4 Ultra and Space Pro, pending device testing. Playback info identifies FEL/MEL and whether the enhancement layer is active.
- Added hand-tracked teleportation and flight in scenes with free movement. Hold a pinch to aim and release to teleport, or move your hand forward/backward to fly. With eye tracking, hold a pinch and look at the desired landing point.
- Added per-video Stereo size adjustment for binocular VR180 and fisheye videos. By default, hold the right grip and move the stick left or right. Custom shortcuts and finer horizontal alignment are also available.
- Added head-pose recentering for immersive videos, including lying down and lying on your side, with a dedicated controller shortcut. Horizontal recentering remains the default after restart.
- Added a Getting Started tab on the home screen with quick access to videos, 3D photos, environments, e-books, 3D models and your own media.
- Added 0–90° view tilt in the Wizard's Attic and Christmas Cabin for comfortable viewing while lying down.
- Added a custom Add bookmark controller shortcut for videos, saving the displayed position during playback or while paused.
- Added full-screen side-by-side 3D (full/half SBS and eye swapping), a 3840×1080 DFHD streaming profile, and a keyboard shortcut below the desktop. Pointer-ray mouse input is unavailable in SBS mode.
- Improved remote Chinese IME input and controller double-click assistance, with Windows Chinese/English switching. Left/right stick sends arrow keys, pressing it sends Space, and up/down can send wheel or arrow input.
- Improved default PC streaming bitrates using Moonlight's 60 fps recommendations. Hover to view resolution and bitrate, and manually adjust and remember each profile's bitrate.
- Improved headset following for the streamed PC desktop, standalone keyboards, picture-in-picture and AirPlay mirroring windows, including head rotation, translation and tilt.
- Improved cloud drive sign-in with a 25% smaller window, automatic repositioning when putting the headset back on, and recovery via the menu button.
- Updated the YouTube extractor and reduced redundant requests. Hardware-supported quality up to 8K, automatic lower-quality retry and fixes for binocular VR180 being treated as mono.
- Improved hand tracking on standard PICO headsets, aligning the visible ray with the pinch marker and making wrist aiming more responsive.
- Improved eye-tracked photo viewing. Look at the white move handle to reveal rotate, navigation and other controls, reducing accidental actions. Return to Photo Wall and Memory Wall is also available.
- Improved network messages with observed and required read speeds for slow sources. Repeatedly refused reads retry at longer intervals and report the server's reason.
- Improved direct-link playback from other apps with continuous reads and visible network read speed.
- Improved automatic software decoding recovery for repeated hardware-decoder freezes on videos up to 1080p. If headset audio output stops, playback can continue silently and prompt a headset restart.
- Fixed headset wake-up being misinterpreted as a playback stall and unnecessarily reopening the video.
- Fixed missing video in 8K Bilibili webpages on Quest 3, audio URL redirects causing Play Beta failures, and lost web playback position when exiting Beta.
- Fixed stereo comics and magazines losing 3D in two-page view, with SBS/top-bottom stereo spreads and eye-order adjustment.
- Fixed scene geometry obscuring the main menu, playback controls, web pages, and keyboard in cinemas, the Wizard's Attic and Christmas Cabin.
- Prevented automatic video playback refresh from switching to 60 Hz, which could cause flicker on Quest 2. Automatic selection starts at 72 Hz.
- Fixed TS, M2TS and other MPEG-TS videos potentially skipping the first few seconds when started from the beginning, reducing startup delays.
- Fixed incorrect episode navigation when resuming from Emby's Recently Opened or Latest lists. Previous/next and sequential playback follow episode order within the same season.

### Windows PCVR beta

The [Windows source](docs/PCVR.md) is now part of this repository. It shares the Godot player and keeps a separate Windows build and release history.

- Adjust Stereo size for binocular VR180 and fisheye videos. Each video keeps its own value. Hold the right grip and move the stick left or right, or assign your own shortcut.
- The local media library scans common folders such as Videos, Music, Pictures and Downloads on first use and updates itself when you return. Filter, sort and select multiple items.
- Files deleted from this PC now go to the Windows Recycle Bin.
- Auto 3D and AI matting are held while you seek, so the picture flashes flat less often.
- Added Play Beta to the web browser for sites including Bilibili, TED, TikTok and Instagram. Once a web video is playing, open it in the player, then return to the same page.
- Configured builds can send a diagnostic report from Settings → General → Report a problem or after playback fails, and show a reference code. Public builds have no upload destination by default.
- A page that hangs or crashes no longer affects the player or other pages. Web attachments can be saved to Downloads.
- Tilt the view in the Wizard's Attic and Christmas Cabin for watching while lying down.
- With headset follow on, web pages, picture-in-picture, cast windows and PC streams follow your head as it moves and tilts.
- Assign Add bookmark to a controller button. While streaming a PC, move the stick left or right for arrow keys, press it for Space, and choose the wheel or arrow keys for up and down.
- Objects in 3D environments no longer hide menus and web windows.

## 0.20.6 — 2026-12-21

- Added per-video volume (0.2–5×) and independent Quiet sound boost, remembered per video. Quiet dialogue is easier to hear, and background sounds may also become louder. System volume remains within 0–100%, with volume jumps and panel obstruction fixed.
- Live captions add automatic start (Off by default, If no subtitles / Always) for Microsoft and your own API. Translation-only is the default, with original text if unavailable. Turning it off stops immediately and is remembered per video. Automatic use of your API uses only the selected model. The panel is more compact.
- Custom LLM services must be verified before activation. Existing configurations require a new test. Microsoft requires no API key.
- The details page and playback bar in Picture quality mode show source/output resolution, frame rate, and per-eye dimensions. Quest maintains full rendering resolution while the playback bar is visible, and the frameless timeline is restored.
- Connect to PC can keep the session or end the Sunshine stream. Confirm ending the stream from the application list as well.
- Added compact Windows and Mac keyboards for PC streaming with layout preferences remembered per computer.
- PC streaming adds swappable trigger/A/X mouse buttons, steadier double-clicks, and a compact, sharp menu shortcut below floating and cinema screens.
- Added manual rotation to Upright screen and Christmas Cabin, keeping the screen bottom anchored and automatically fitting the cabin to avoid overlap, respectively. Flat video rotation is remembered per video.
- Horizontal surround danmaku adds Around, Above and below, Above only, and Below only placement choices when screen overlap is disabled.
- Both local media library modes can rescan from the top right and show progress. Covers appear and update in place without first playing the media.
- Added Sharp VR video (test) for YVR, off by default, with 180°/360°/fisheye composition layers, vertical flip and automatic fallback.
- Restored independent reflected screen light in cinemas, Private Beach, Wizard's Attic and compatible imported scenes. Cinemas and the beach suspend regular ambient glow and screen extension.
- Removed the fixed total limit on per-video settings, growing with available storage and supporting existing records.
- Expanded recent history to 256 items, prioritizing the 32 most recent videos and improving progress saving.
- Expanded the thumbnail cache to 1 GiB, protecting recent history and retaining previews when SMB listings are temporarily incomplete.
- PC streaming preserves full rendering resolution in the eye buffers.
- Improved YVR menu clarity with automatic performance boosts under load.
- Improved dark detail in video, photos, menus, web pages, PC streams and AirPlay on the stock QIYU runtime. Added Shadow lift to streaming.
- Passwordless SMB reads retry the alternate guest/anonymous login when denied, with clearer missing-file messages.
- Fixed difficulty recalling the cinema browser toolbar using the trigger outside the page, left menu button, or B when there is no previous page.
- Disabled and hid dynamic resolution on QIYU to fix stereo misalignment or distortion.
- Fixed audio timestamp jumps causing repeated reopening and video output failures.
- Fixed false decoder surface-release timeouts after resuming from sleep.
- Fixed external keyboard and gamepad seeking during HDR-to-SDR conversion or software decoding.
- Fixed misplaced compact library badges and missing playlist import Retry button text.

## 0.20.5 — 2026-12-20

- Added 0°–90° view tilt to ordinary downloaded and locally imported 3D scenes for reclining and lying down. Walking and flying restore a level view.
- Added a surf volume control to Private Beach, with independent muting and saved settings.
- Added hand tracking lock to PC streaming to prevent accidental input during games. The control and settings pages now show the shared footer for time, battery, scene and passthrough controls, and eye tracking on Space Pro.
- Added a movable, standalone PC streaming keyboard with arrow keys, F1–F12, and repeatable Ctrl/Alt/Win/Shift shortcuts. Compatible headsets can also switch to system or built-in Chinese text input.
- The local media library now checks for file changes in the background, preserving favorites, file edits and home page scroll position when updating. Opening a deleted internal-storage file shows a message and removes it from the list.
- Clarified PC setup instructions: install and run a streaming host such as Sunshine on the computer. Scene ambient audio is automatically muted during streaming and restored after disconnecting.
- Improved detection of unmarked 8K VR180 side-by-side videos, reducing incorrect use of flat 2D mode.
- Automatic 2D-to-3D conversion now applies only to videos up to 4K. For higher resolutions, enable it manually and the choice is remembered per video.
- Improved switching between landscape and portrait photos with steadier controls and curvature. Magazine controls and loading overlays now fit the pages.
- Improved the magnifier in single-photo and magazine modes. It starts on the right, faces the viewer, and stays open at the same zoom while navigating photos, comics and PDFs.
- Improved glowing glass borders, pointing feedback, expand/collapse animations, and transitions between photo batches in Memory fragments.
- Improved USB drive connections with automatic reconnection attempts and operation retries after connection errors. Canceling one read no longer disrupts other reads.
- Improved fnOS folder sorting. Folder views default to title order and fully loaded folders support natural numeric sorting.
- Improved PICO hand-only pointing. With eye tracking off, Space Pro prefers native hand aim, shows the beam between the fingertips, and better handles brief occlusion. PICO 4 series and other compatible models use wrist orientation to assist aiming.
- Reduced menu processing overhead for smoother menus during demanding playback, such as 2D-to-3D conversion with frame interpolation.
- Improved frame interpolation at faster playback speeds, up to 2× for 24/25 fps videos and 1.75× for 30 fps videos. An on-screen message indicates unsupported speeds, and interpolation automatically resumes at a supported speed.
- Fixed frame interpolation failing to resume after being stopped by menu load. It now attempts to resume automatically when the menu closes, with reduced interpolation overhead.
- Fixed unwanted tilt when opening or switching 360° panorama photos while looking up or down.
- Fixed some Spatial drawing wrist palette buttons being obscured by hands or controllers.

## 0.20.4 — 2026-12-19

- Major improvements to Connect to PC pairing reliability. Fixed some connection failures being incorrectly reported as a PC identity change. If a temporary verification failure occurs after the pairing PIN is accepted, retry without restarting the pairing process. Re-pair directly after host authorization is revoked, with clearer error messages.
- PC streaming adds full-resolution 4K 2D-to-3D and a pause-mouse option. External Bluetooth keyboards, mice and touchpads are forwarded automatically during streaming. The 1440p preset is labeled 2K.
- PC and web projections in cinema and beach scenes support corner dragging and grip-plus-stick resizing. Fixed missed controller trigger hits opening the PC controls unintentionally.
- The spatial camera has centrally positioned controls and takes one stereo photo per shutter press, with background saving and repeated manual capture. Adds blur, fill light, beauty adjustments, photo editing, and side-by-side JPG or spatial HEIC saving, with an option to save both. Open the thumbnail for 3D review, browse other captures including HEIC files, and return directly to the viewfinder when finished.
- Cloud drives now prefetch images named folder, cover, poster, and other supported cover names when opening a folder, providing image previews and folder covers. Covers load one at a time, with prefetching paused while viewing photos or playing media to reduce competition for bandwidth.
- Folder sorting adds a Follow default option. Only manually customized folders retain their own sort order and folders-first setting. Changing the sort order reloads the list from the top.
- 115 Client sign-in adds sorting by creation time. Source order in both Authorized and Client sign-in now follows the cloud drive's own sorting and grouping.
- Added sidecar XML danmaku support. For videos on local storage, SMB, cloud drives, USB and other supported sources, the danmaku button appears when a valid matching file is found. VR danmaku is off by default and can be toggled and adjusted.
- Floating browser windows can switch between landscape and portrait, remembering each layout's window size and zoom. Optional controller button combinations switch orientation or rotate web content 90° clockwise or counterclockwise.
- Flat photos and comics add customizable controller shortcuts for 90° clockwise and counterclockwise rotation.
- Flat and immersive videos add controller combinations for screenshots, previous frame and next frame, unassigned by default. The minimum skip interval is 1 second, with 1–2 second skips using precise seeking automatically.
- Spatial and panorama cameras now use the same high-resolution capture profiles, preferring 2048×2048 per eye on Space Pro and 1728×1728 per eye on Quest 3. Other compatible PICO headsets select a supported profile. Corrected the Space Pro spatial photo aspect ratio and added guidance to turn slowly and level during the first panorama pass.
- Regular photos now initially default to 2D and remember your manual 3D preference. Built-in sample photos temporarily default to 3D, restoring your personal preference when you leave.
- Space Pro adds a Smart photo 2D-to-3D mode, used by default if no mode was previously selected. It uses fine depth for viewing, switches to fast depth when rapidly browsing, and refines the image when you stop. Improved rapid browsing performance and fixed refined results not updating the display promptly.
- When frame interpolation cannot follow a movement reliably, such as a fast head turn, it briefly shows the original frames to reduce ghosted faces.
- Fixed ambient lighting and screen extensions briefly disappearing during forward or backward seeking. Lighting now stays visible with the held picture.
- Improved playback of Blu-ray ISOs recovered from missing or blank navigation indexes. Reads follow file order and retain prefetched data across requests to reduce repeated buffering.
- Improved Emby poster loading, including Zspace servers, with broader image URL compatibility and actual listed item counts for browsed folders.
- Fixed search pagination and missing series in favorites on Emby, Jellyfin and fnOS. Search and favorites now span server libraries, include series and collections, and allow browsing complete series.
- Fixed a potential resource extraction failure when opening built-in sample content for the first time.

## 0.20.3 — 2026-12-18

- The toolbox adds Connect to PC (beta), with LAN discovery, pairing and selectable streaming up to 4K from Sunshine or other Moonlight-compatible hosts. Supports mouse and keyboard, hand and eye input, gamepad forwarding, region selection, big screens, curved screens, 2D-to-3D, AI passthrough, streaming statistics, and a clearer composition-layer display for compatible 2D sessions.
- 115 adds Client sign-in. A security key unlocks hidden files until you hide them again or exit the app. Hidden videos stay out of history, regular videos follow normal history settings, and local files can be copied to the drive while unlocked.
- Black bar removal now supports 2D-to-3D and native side-by-side or top-bottom videos, with coordinated automatic or manual four-edge cropping for both eyes.
- Ambient lighting adds Radial stretch, extending the picture outward. Videos, web pages, and PC streams can have independent ambient lighting and screen appearance settings.
- Photos and videos share scenes and panoramic backgrounds. View photos in any scene, change cinema seats, and use Photo Wall and Memory Space.
- Komga adds series and book favorites, optional account sync, and random picks within the current filter.
- Recent playback adds 3D model viewing history and previews, along with covers, reading progress, and resume reading for books and comics.
- The browser recognizes more web VR players. With network sniffing enabled, supported videos can automatically open in the built-in player and return to the page with progress preserved.
- On compatible Quest headsets, the featured Netflix shortcut opens Meta Quest Browser for viewing. 2D-to-3D is unavailable in that window.
- The private beach adds handheld aerial fireworks with distinct visuals and sounds.
- Upgraded our in-house developed and trained lightweight AI person segmentation model to reduce missed people and limbs in group scenes such as stage performances, dancing, and variety shows.
- AI passthrough in PC streams, web pages, and video playback shares the Keep background setting, allowing you to see the real room or retain the current scene.
- Improved the underwater observation cabin with animated water caustics, coral, deck, nautical furnishings, and quiet whale patrols during movies.
- Improved whole-film subtitle translation using language models. Successful lines are kept, missing lines are retried individually, and you can inspect failure reasons and original model responses.
- The Bluetooth mouse wheel adjusts screen size by default and scrolls file lists or grids while browsing.
- Cinema view tilt is applied on slider release to reduce motion discomfort.
- Improved Blu-ray ISO compatibility. If navigation data is missing or blank, the player attempts to open the main movie and recover MVC stereo playback.
- Improved media server folder and video loading, including unusual Emby item IDs, servers without byte-range support, and failures to retrieve additional parts. Improved 115 startup timeouts and PikPak and Quark download errors.
- DLNA and other directly accessed HTTP videos retry automatically when the server is busy (503), with a clearer message if the retry fails.
- The featured Netflix shortcut on international PICO builds explains the DRM playback limitation.
- Fixed playback output stalling or timing out when opening very short videos or switching display modes near the end of a video.
- Fixed the favorites password interfering with normal playback. The password protects the favorites collection.
- Fixed returning to the wrong location after closing Komga comics. Resume reading restores the saved page, single-page or spread layout, and reading direction.
- Fixed controller triggers unintentionally rotating immersive photos. Use the grip button or a hand pinch to turn the view.
- Fixed unresponsive seek-bar taps and drags on Douyin web detail pages and the recommended feed.
- Fixed hardware decoding compatibility for some network AVI videos up to 1080p on Android 10 headsets by automatically using software decoding.

## 0.20.2 — 2026-12-17

- Remove black bars from regular 2D videos on standalone screens. Automatic mode tries to preserve burned-in subtitles and keeps the confirmed crop while seeking. Manual mode supports four-edge trimming and per-video memory. Ambient light follows the cropped picture. Off by default.
- PICO Space Pro adds hardware decoding of both views in MV-HEVC spatial videos, including SDR playback of Dolby Vision Profile 20 files. PICO 4 Ultra is expected to be compatible and is awaiting testing on the headset.
- Playback volume on PICO Space Pro now follows the headset. Adjustments show the system volume bar, and volume boost is still available.
- Set controller shortcuts to delete or undo deletion for videos and photos. With file management enabled, the shortcuts move local or SMB files to Deleted and advance to the next item. You can undo, restore files, or move multiple files to another folder. The shortcuts are unassigned by default. Folders beginning with a dot are hidden in regular browsing.
- Adjust horizontal screen curvature for flat videos in the Christmas Cabin and Magic Attic, including the attic dressing rooms.
- The redesigned Translation Service page offers an HTTP or HTTPS selector and model discovery, and saves settings after a successful test. Each service stores its own configuration and key. Tests for services such as Ollama now explain failures.
- Full-film subtitle translation can use reasoning models. The live translation panel shows the current service and model and lets you switch between saved services.
- Media server setup now has separate fields for protocol, host or IP address, and port, and still accepts pasted URLs. Emby, Jellyfin, and fnOS support a configurable client name and can show the server's reason when it refuses access.
- The Grand Cinema has suspended acoustic panels and warm side lighting. Felt texture and angled edges are clearer with the lights on.
- Spatial Drawing preloads brushes and handles quick hand strokes more reliably. Analog trigger travel adjusts stroke width and particle size. A single controller can draw and bring up the palette.
- Long subtitle task messages shrink to fit, and loading messages clear when the video picker closes. Finished tasks still show as complete after restarting.
- Large JPEG, PNG, and WebP images retain more resolution when memory allows.
- Improved HTC VIVE Wave compatibility with Focus 3 controller bindings, a hand-tracking declaration, and adjusted performance settings. Fixed upside-down browser and cloud sign-in pages.
- Improved network playback startup. MP4 files with audio stored before video get more time while data is still arriving. A media server probe retries once if it times out without a response.
- Playback shows specific errors for cloud drive timeouts, 115 connection limits, and unsupported HEVC Rext hardware decoding.
- Fixed forward skips staying at the same position in fast seek mode, including single and repeated controller stick skips. Playback jumps to a keyframe after the target, so the actual jump may be longer.
- Fixed some Emby folders, covers, and playback entries failing to open. Media server and cloud drive lists can skip invalid entries, and Plex keeps later pages available after filtering.
- Komga remembers the Books or Series view. Fixed repeated comic page pairing, and default stick navigation follows right-to-left reading order.
- Fixed playback sometimes returning to the home screen after closing a video from a cloud drive or media server. The app now returns to the source list or keeps your last browsing location.
- Corrected the eye-tracking declaration format in the PICO package.

## 0.20.1 — 2026-12-16

- In Toolbox → Subtitle translation, select multiple videos from local storage, SMB, or cloud drives in a dedicated picker and generate full-length subtitles without playing them first. Pause or retry jobs, or translate again while keeping the recognized text. Choose a speech recognition model or download the recommended SenseVoice model when adding videos for the first time.
- Use your own API key with an OpenAI-compatible translation service. DeepSeek is the default provider in Simplified and Traditional Chinese. Choose separate models for live speech and full-length subtitles, configure the service from your phone, set a translation style or proxy, view statistics, and clear source and translated text from the log. Failed requests fall back to Microsoft translation.
- Save downloaded subtitles or the SRT files generated for a full video beside the video, with separate source and translated files. Enable Allow file management and use private folders for remote destinations. On local storage and SMB, a task can update its own translated file. On cloud drives, generated subtitles get a timestamp when the name is taken.
- Add hardware decoding of both views in MV-HEVC spatial video, including Dolby Vision Profile 20 files. It is supported on Quest 3; PICO support is in development. With per-file memory enabled, recognized videos reopen directly in 3D.
- Free screen is available in the Private Beach and the hidden screening room. Move and resize the screen, adjust its distance and horizontal curvature, and reset it while keeping its original orientation.
- Turn on Reuse last picture settings to apply your most recent photo color adjustments to photos you have not adjusted individually. This option is off by default.
- Display settings add Dynamic resolution and, for supported scenes, Fixed foveated rendering. Both are on by default and can be turned off separately.
- Fine-tune flat-screen distance and size with the − and + buttons. Hold either button to keep adjusting.
- Improved stitching for 2D 360° panoramas, reducing misalignment and uneven brightness when sweeping up and down, reversing direction, or returning to fill gaps.
- Flat text subtitles are sharper on and below the screen in rendering modes such as passthrough with feathered screen edges.
- The active subtitle track now appears near the top of the list. Downloaded subtitles have clearer delete controls, and you can remove an active download after switching tracks.
- After you change proxy settings, the restart reminder stays visible as you switch between Settings tabs.
- Improved web playback for Tencent Video, Youku, and Hongguo. Tencent Video can play in 4K on the web and through Play Beta when the membership and video support it. Hongguo can play at 720p on the web, and its Play Beta entry is temporarily unavailable.
- Improved sign-in compatibility for Emby and Emby-compatible media libraries. Certain server rejections now trigger a retry using a compatible sign-in format.
- The scene decoration warning now explains when a model is above the recommended polygon count but can still be placed with a possible drop in frame rate.
- Remote media-server sources and direct playback links, including DLNA, now report more specific network errors for failed connections, unknown hosts, timeouts, or secure connection failures.
- Fixed the controller B button failing to return to the folder while viewing photos. Enlarged photos return to the Photo Wall first. Also fixed deleting and renaming files from the library opened through the photo toolbar.

## 0.20.0 — 2026-12-15

- The new Toolbox includes a spatial ruler. On compatible headsets, take spatial photos and capture 2D 360° panoramas (beta).
- Draw with your hands or controllers. Switch brushes from the wrist palette, resize and rotate drawings with both hands, save drafts, place artwork, and export GLB files.
- Place .splat, .spz, .sog, and .ply Gaussian splat models as decorations.
- Search for subtitles by title, season, episode, and language, then download them for offline use.
- Download the on-device SenseVoice transcription model (about 240 MB) for Mandarin, Cantonese, Japanese, English, and Korean. Moonshine adds German, Spanish, and Arabic packs. Mandarin is now an on-demand download.
- Network settings include a speed test. Set separate unauthenticated HTTP proxies for browsing and playback, with local-network bypass and a direct connection list. Restart the app to apply changes. Cloud drive downloads use a separate connection.
- Copy local files to SMB, 115 Open, Baidu Netdisk, Aliyun Drive, 123 Cloud Drive, OneDrive, or WebDAV, with an option to create the destination folder. Fixed lingering progress bars and improved 115 upload verification.
- Ambient light settings add Picture extension. Glow and picture extension have separate wrap angles from 0° to 180°. Feathered edges stay smooth at low strengths. Fixed dark bands and flickering edges in passthrough.
- Screen reflections in the Cinema, Beach, and other scenes respond faster to cuts on newer chipsets. Use buttons to adjust reflection strength in the Cinema and Beach.
- Sidebar spacing now aligns the cast receiver with the other entries. The model menu prioritizes viewing, and a single button exits imported scenes.
- Improved the Emby home screen and cover preloading. Long seasons support grouped episode lists and direct jumps. The player retries once if its first read from a media server times out before any data arrives.
- Open image-only MOBI comics from the Images filter. Komga offers comic and book modes.
- Improved downloads for models, scenes, and reading fonts in mainland China.
- If an SMB server rejects passwordless guest access, the app tries an anonymous connection and remembers the working method.
- Fixed full-screen flicker on some older Quest and PICO headsets when Edge Stretch uses CPU depth processing.
- Fixed subtitle and picture edge artifacts during frame interpolation, and gray tint in the Pure Black background.
- Fixed incorrect page order in some combined-format MOBI comics.
- Fixed audio-only playback on some Douyin live streams by trying H.264 after a confirmed HEVC decoding error.
- Fixed some WebDAV search results that would not open. Xunlei retries interrupted reads, and unreadable files from the system file picker display a clearer message.

## 0.19.19 — 2026-12-14

- The Cinema adds the Scope and Studio halls. Switch halls from “Halls & seats.”
- Connect to a Komga bookshelf to browse series and reading lists, read PDFs, EPUBs, and comics, and sync reading progress. You can find servers on your local network.
- Choose a seated, reclined, or lying position. After taking a cinema seat, use the 0°–90° view tilt to keep the screen in front of you when lying down. Downloaded scenes support reclining.
- Added support for standalone .opus, .mka, .ac3, and .eac3 music files.
- On PICO Space Pro, switch between eye and hand pointing from the bottom bar for the current session.
- PICO headsets that offer 120 Hz in their system software can now select up to 120 Hz for playback.
- Improved multichannel video and music for common layouts up to 7.1, with less clipping when downmixed to stereo. The info panel shows source channels and actual output. Video playback tries another track when the current one is unsupported.
- Set separate primary and fallback languages for audio and subtitles, with 27 languages to choose from. You can prefer original audio and automatically match subtitles to your app or system language.
- Subtitle adjustments are grouped into quick controls, position and depth, and color and backdrop. One group opens at a time.
- Flat-screen 3D subtitles can now pop out up to 60%. The default is 30%, and saved preferences take priority.
- 2D-to-3D conversion on Quest and PICO uses higher per-eye resolution for web pages. Select older headsets now prefer composition layers for Edge Stretch when depth runs on the CPU.
- Browse halls with in-room previews, then select a seat directly on the map and confirm. Each hall remembers its seat and screen settings, and playback carries over when switching halls.
- Improved cinema lighting and detail on walls, seats, and speaker grilles. The Grand hall’s projector lenses light up and cast visible beams during playback.
- All eleven themed Magic Attic rooms have updated props, lighting, and sounds, plus two new events per room.
- Improved seating alignment in the Christmas Cabin and Magic Attic, with fine forward or backward adjustment and a recenter option.
- Gaussian splat portraits show fewer dark seams when viewed at an angle. Reconvert the original photo to update an existing model.
- Quark setup and hover tips explain possible speed limits for non-SVIP accounts. The player prompts you to retry if a cloud drive takes too long to provide a playback link.
- Fixed cases where redirects, cached requests, or tagged segments broke Play Beta for some web videos. The player also identifies the main video more reliably.
- Fixed frame interpolation failing after HDR-to-SDR conversion on flat video, and horizontal offsets in some interpolated frames.
- Fixed false stall errors after audio sync adjustments, background music dropping too low during narration, and preview issues with some DLNA tracks.
- Fixed gray masking in the Grand hall so the area outside widescreen films stays black.

## 0.19.18 — 2026-12-13

- Choose to display subtitles in both eyes, the left eye only, or the right eye only in 3D video. Adjust how far subtitles pop out on a flat 3D screen.
- Text subtitles have an optional translucent black backdrop and new high-contrast color schemes. Preview each style against light and dark backgrounds.
- Crop pictures in picture-in-picture by dragging any edge with the controller trigger or a pinch. At least 20% of the original width and height is kept. Choose Restore full image to undo the crop. Screenshots and recordings preserve the crop.
- Added Bluetooth mouse support on compatible headsets such as PICO Space Pro, with pointing, clicking, and scrolling. By default, the left mouse button maps to the controller trigger and the right mouse button maps to the controller grip button.
- The mouse pointer stays visible while browsing media. Use the drag handle below a panel with the mouse or head controls. Hold the right mouse button to move a panel or flat screen, and scroll while dragging to adjust its distance.
- The browser toolbar on the Cinema and Beach big screens hides after three seconds of inactivity, or immediately in full-screen or video focus mode. Point below the screen to bring back the bottom bar.
- Ambient sounds in the Beach, Attic, and ambience themes fade out during web media playback and return when playback is paused or ends.
- Feathered video and browser edges blend into the surrounding ambient light for a smoother transition.
- Full 4K resolution is on by default for video 2D-to-3D conversion on headsets with Adreno 7xx or newer GPUs, including Quest 3, PICO 4 Ultra, and PICO Space Pro. Saved preferences take priority.
- The floating gaze unlock icon on PICO Space Pro is smaller and sits lower and to the side, covering less of the picture.
- YVR 1, YVR 2, and Play For Dream MR can request more processing power during spatial video playback and show more specific messages when log uploads fail.
- Addressed upside-down or flickering 360° photos on YVR 1, YVR 2, and Play For Dream MR.
- Fixed washed-out menus and thumbnails on the QIYU factory runtime.
- Fixed a case where hiding the main playback controls could make the picture-in-picture video disappear during immersive playback.
- Fixed a case where MKV files with crop metadata could fail to display with HDR-to-SDR, 2D-to-3D, or picture quality mode enabled. These videos display the full frame.

## 0.19.17 — 2026-12-13

- The Private beach has new surf, cliffs, and vegetation. Pick up and toss shells, interact with crabs, and write in the sand. Waves wash away footprints and writing near the waterline. Fireworks and sparklers keep going after you let go. The scene warms up on entry.
- Turn photos into enhanced 3D portraits with Gaussian splatting. The first use asks you to confirm a roughly 115 MB download. Mainland China profiles prefer Alibaba Cloud OSS with resumable downloads. Whole photos can convert directly. Results open at handheld size in Model Viewer and can be exported as .splat.
- Set your preferred and second-choice audio and subtitle languages under Settings → Video → Subtitles. Choose Chinese, English, or Japanese. The default follows the video, with manual and saved choices taking priority. Language preferences also apply when playback reopens for HDR-to-SDR conversion.
- Address, link, and account fields now show the caret and selection. Long text scrolls with the caret. Tap the eye icon to reveal a password in supported in-app fields, or change the default in Privacy settings.
- Full-size flat photos, picture-in-picture, and AirPlay windows have a white dot below their controls. Drag it to move the image or window, or push and pull to adjust its distance. The dot follows the controls’ visibility.
- Open the latest development build share links from About in the in-app browser. Google Drive is listed first where available. The PICO China Store build shows mainland cloud drives.
- Eleven Wizard’s Attic room styles add animated scenery, time of day, weather, room-specific interactions, and spatial audio. Interactive props tuck away and ambient motion eases during playback.
- Photo pinch navigation is more forgiving, and automatic refinement waits after you switch photos. Bottom buttons keep a consistent apparent size and are easier to select with gaze. Fixed controller models sometimes appearing during hand tracking.
- Network playback waits for buffering and shows a timeout if data still does not arrive. Cloud-drive link lookups and download connections can retry after a delay on DNS or connection errors, including downloads whose connection is reset.
- Emby, Jellyfin, and FN Media retry when the playback info request times out, with clearer error messages. If the server fallback returns only a placeholder file, the player reports the original connection failure.
- Diagnostics include the installed package type and the connection error when a media server redirects playback to another host.
- Improved flat-video edge feathering in passthrough on affected devices. The compatible rendering path keeps the center opaque and disables compositor frame interpolation while active.
- Fixed some photos failing to convert with portrait passthrough enabled and some exported Gaussian splat models failing to reopen.
- Fixed A–B clip writes failing. When exporting a clip from the current 115 Netdisk video, the export can share playback connections and cache.
- Opening a USB drive through the system file picker now retries if the storage service unexpectedly stops.
- If an XBVR scene has multiple videos and one returns 404, the player tries another file for that scene.
- YVR 1, YVR 2, and Play For Dream MR now render immersive video and the zero-disparity playback bar through the eye buffers. This addresses audio-only VR180 playback reported on YVR 1.
- If passthrough is unavailable because the generic OpenXR package is installed on Quest, the passthrough button points you to the Quest build.
- Corrected an inward shift in QIYU VR700 passthrough to improve alignment for both eyes.

## 0.19.16 — 2026-12-12

- Added an in-house AI portrait matting model designed and trained by Thru3D. In a matched Quest 3 GPU test, processing time per stereo mask pair fell from 34 to 19 ms, nearly halving inference cost. New (test) is the default, and Standard remains available.
- The new Christmas Cabin is the default scene for new profiles. Watch the snow, listen to Christmas music, take gifts from stockings and place them around the room, or adjust the screen size and distance. The scene warms up on first entry.
- The scene menu now has a Screen style section with rounded corners, transparent feathering, outlines, and neon for compatible videos and web pages with toolbars hidden. Choose from four TV cabinets for flat screens and adjust backdrops and ambient lighting.
- Eye control on Space Pro adds pinch-and-push gestures. Use one hand to adjust screen distance, immersive depth, or panel distance. Pinch with both hands to resize the video.
- Hold the grip button and twist your wrist to rotate flat 2D videos and photos. This option is off by default. Video screen settings and photo settings each open one group at a time.
- Photos cast via DLNA now open directly in photo mode.
- The shared OpenXR package adds startup and controller support for Play For Dream YVR 1, YVR 2, and MR headsets.
- Redesigned all 12 Wizard’s Attic rooms, with Clocktower Observatory as the default. Screen placement and interactions are consistent across rooms, spell effects have been reworked, and effects are prepared on entry.
- AI portrait passthrough supports a frame rate limit of up to 60 fps, with a 40 fps default on newer headsets. Mask interpolation now follows motion by default with CPU and GPU matting. See the mask frame rate on the information page.
- AI portrait passthrough uses a compositor layer for compatible videos on recent Space Pro system software. A 4K30 VR180 test clip played at 30 fps. PICO 4, 4 Pro, and Neo3 render portrait passthrough in the eye buffers.
- Refreshed menu panels, icons, and thumbnails using the existing layouts and custom color settings.
- Browse built-in scenes by page. The bottom bar marks newly available scenes and opens the page where you can find them.
- Hand tracking, head pointing, and mouse input can use the white dot to drag panels and move browser windows with their toolbars hidden. The browser move icon is now a four-way arrow.
- Improved navigation within Bilibili. On higher-performance headsets with enough memory, a browser window can keep up to four tabs active as needed. Error messages are more specific.
- Headsets with an existing Widevine certificate can try higher-quality playback via Youku’s desktop player.
- On all headsets, the standalone media library opens 2 m away unless you’ve saved a different distance.
- On Space Pro, pinches target highlighted buttons more reliably. The browser toolbar gives direct access to hand lock, and the gaze dot stays visible on cloud sign-in pages and the controls of picture-in-picture and AirPlay windows.
- Tooltips appear after a short dwell for gaze, head pointing, and mouse input. Covered buttons stay selectable, and the tooltip you are reading stays in place.
- Emby, Jellyfin, and FN Media retry through the media server when a remote source returns a gateway error.
- Diagnostics now report nonsequential network reads, MP4 audio/video interleaving, and Thunder request failure categories.
- Playback can reopen when a seek crosses a resolution change. When no picture appears after a switch, eligible videos can reopen after as little as 12 seconds. Some sources up to 1080p reopen with software decoding after hardware decoding fails.
- If the system denies access to a local file, the player now prompts you to grant file access.
- Fixed switching to certain files on 115 Netdisk.
- Improved long-press handling on regular web pages to avoid unintended context menus when holding a pinch or trigger.
- Corrected washed-out color passthrough and overly bright shadows on QIYU MIX with the VR700 runtime.

## 0.19.15 — 2026-12-11

- Play Blu-ray folders (BDMV) in 2D or 3D. Select the disc entry in a movie folder on local storage, USB, SMB, or a compatible cloud drive. Complete SSIF files can be used when the left- and right-eye M2TS files are empty. Blu-ray folders on 115 Netdisk timed out in testing due to rate limits.
- VR video now has a Lock distance slider under Screen in playback settings. Set it between 0.3 and 3 m, with a default of 1 m. Shorter distances make space lock more responsive to head movement.
- Enable “Open pages on the big screen” to open web pages there by default in the cinema and on the Private beach. Pages already on the big screen return there after Play (Beta), even if the setting is off. Verified in the cinema on Quest 3.
- The Gestures / Eyes tab on PICO Space Pro adds a Show eye dot switch, off by default. Web content keeps its existing pointer rules. Look at the white dot beneath a movable panel and pinch with either hand to drag it.
- Gaze selection on Space Pro uses where you were looking when your fingers started closing. Small buttons are easier to select, and the gaze dot is steadier. With eye control on, pinch to open the clock and battery panel. Palm-swipe page turns are disabled while reading to prevent accidental turns when you move your head.
- Improved 3D Blu-ray ISO compatibility. Some dual-layer discs now stay in 3D across the layer break, verified on Quest 3. Playback falls back to 2D if the left- and right-eye video cannot be paired.
- Web settings now open on the General tab, with a separate 2D to 3D tab. The panel is narrower and stays clear of the bottom buttons.
- Further reduced color passthrough brightness on QIYU MIX with the VR700 runtime.
- If a remote media URL gives no response, Emby, Jellyfin, and FN Media playback can retry through the media server.
- In Single image mode, hands, controllers, and pointers stay hidden while viewing 180°, fisheye, and 360° images. They reappear when you open the menu or magnifier. Photo wall and Memory fragments hide other thumbnails as soon as you open a panorama. Side previews also hides thumbnails while a panorama is open.
- Expanding 2D-to-3D or AI portrait passthrough in playback settings collapses the other group. Text is clearer on tall panels.
- Diagnostic logs now include Blu-ray fallback to 2D, web-video handoffs, cloud-drive playback attempts, remote media connections, and media-server folder loading. They also record the position and orientation of the Wizard’s Attic screen.
- Thunder Netdisk now prompts you to sign in again if session renewal requires verification.
- Fixed space lock and manual stereo focus failing on some VR videos with AI portrait passthrough enabled.
- Fixed playback when some DLNA servers return unreachable media addresses, and improved loading of affected thumbnails.
- Fixed a playback interruption that could occur when switching from hardware to software decoding.
- Fixed wand effects sometimes appearing in front of your eyes in the Wizard’s Attic when the wand is hidden.
- Fixed media information card backgrounds sometimes remaining visible after switching tabs.

## 0.19.14 — 2026-12-10

- Depth interpolation is now available for 2D-to-3D video and web pages. Choose Follow motion, Fit outlines, Blend, or Off. Blend is the default and helps the depth follow moving content.
- Network playback now shows read speed, buffering, and Wi-Fi status on the Info page. Settings → General adds Test internet speed. Network read statistics are also included in diagnostic logs.
- Featured sites now include Hongguo Short Drama and Tencent Sports. Play (Beta) opens compatible episodes, live matches, replays, and highlights in the built-in player. On-demand videos support seeking and keep their position when you return to the page.
- On PICO Space Pro, Eye pointing has its own On and Off row in Settings → Controls → Gestures. Selecting Off starts a 20-second countdown. Use a hand or controller to select Confirm off and save the choice for the next launch. Eye pointing resumes if the countdown expires.
- 2D-to-3D depth inference defaults to CPU when no choice has been saved. PICO Space Pro defaults to GPU. With CPU inference, video frames are taken in order to reduce dropped frames on 60 fps sources. Tested on Quest 2 and Quest 3.
- Photo settings are grouped by function. Upright photo is now under Picture. Fixed overlapping touch targets for the depth slider and the Turn off 3D button in magazine mode.
- The Wizard’s Attic now prepares the first pages of its three books on first entry to reduce stutter when you first open them.
- Updated support for the new GuangYaPan Open Platform API, including token renewal and rate-limit handling, to reduce repeated sign-ins.
- Improved image scale and red/blue color accuracy for QIYU MIX color passthrough. Reduced brightness and added camera exposure diagnostics.
- The player retries once after a cloud-drive read timeout or certain remote disc preflight failures. If the cloud-drive connection drops before playback starts, the retry requests a fresh download URL.
- Fixed some cloud-drive folders failing to load when they contained items with the same name.
- Fixed a potential crash on PICO Space Pro when fallback parsing starts after a cloud or network video fails to open. Headset retesting is pending.
- Fixed previous playback sessions occasionally blocking a new video from opening.
- Fixed some local files failing to open or being reported missing when storage is full. The player now reports when space runs out.
- Fixed a possible black screen when first entering an imported scene. Re-enter affected scenes after updating to restore their display.
- Diagnostic logs now include DLNA error codes, free storage space, clues when a video fails to open, and the display state of imported scenes. When 115 Netdisk or Quark refuses a download URL request, the log also includes the provider’s error code.

## 0.19.13 — 2026-12-09

- AI portrait passthrough adds Matting model runs on. Choose CPU or GPU for videos and web pages. Older headsets such as Quest 2 and PICO 4 default to CPU, with a 30 fps matting cap instead of 15 fps. Adjusted automatic throttling to avoid lowering the cap too soon after enabling passthrough.
- On headsets with a system keyboard, you can switch to it for Chinese input when linking a media server or signing into a cloud drive with a username and password. Full-width colons in server addresses are converted automatically.
- On PICO Space Pro, Eye pointing (beta) in Settings → Controls → Hand tracking temporarily turns off eye pointing. It resumes automatically if no menu button is selected within 20 seconds or when the app restarts.
- On QIYU with Sharp display enabled, sharpening, denoising, upscaling, and the black-and-white film effect are available. Frame interpolation and Anime4K still require a compatible composition layer.
- Web settings add a Window size slider for resizing floating browser windows in real time. The maximum size has increased from 4.5 to 6.75 m, and each window remembers its size.
- Hardware-decoded video on a composition layer can now show slightly late frames, reducing stutter on demanding sources. Tested with high-frame-rate HEVC on Quest 2. Space Pro 8K60 AV1 still awaits device testing.
- To address black screens when mirroring a Mac over AirPlay, the receiver now offers up to 1080p. If the first connection fails to negotiate video, follow the prompt to restart screen mirroring.
- Improved playback compatibility with fnOS Media and other media servers. The player can try playing videos labeled as text by the server. Rejected responses now show their content type for troubleshooting.
- On PICO Space Pro, the gaze dot is hidden over focused web pages and appears while you hold a pinch. Look at the toolbar area to reveal the toolbar. With Focus free region, look at one corner and hold a pinch, then look at the opposite corner and release.
- PICO Space Pro now requires looking at the hand-lock button throughout the pinch hold. To unlock with your hand resting in your lap, pinch twice or hold a pinch to show the marker, then look at it and pinch and hold.
- Improved filtering of brief gaze tracking glitches on PICO Space Pro, reducing sudden jumps in the pointer and hover highlight.
- Improved VR video rendering on newer PICO Space Pro system builds when picture-in-picture and AI passthrough are both enabled.
- QIYU Sharp display now turns off automatically only after two consecutive early startup crashes. Crash logs are kept for diagnosis.
- Fixed a possible black screen on QIYU MIX color passthrough when lens calibration is missing. If color cannot start, passthrough falls back to monochrome. Color output has been reported on a headset. Image scale is still being investigated, with lens and projection details now included in diagnostics.

## 0.19.12 — 2026-12-08

- Choose where the depth model runs. Video and web 2D-to-3D can use a larger model on the GPU or a smaller one on the CPU. Quick photo conversion follows the same setting. Older headsets such as PICO 4 and Quest 2 default to CPU, and newer ones default to GPU.
- Local files → Try Thru3D adds Studio Mannequin, an original 3D model with editable joints and three animations: waving, marching in place, and balancing on one foot.
- The top of playback settings now offers direct access to play one, repeat one, play in order, repeat the list, and shuffle.
- The model viewer adds an interaction lock and removes the blue hover outline. Pinch and drag with one hand to rotate horizontally, or use both hands to move and scale the model. One-handed pickup requires reaching close to the model to prevent accidental grabs.
- Sharp display is on by default on QIYU Dream Pro and MIX with a compatible VR700 runtime and enables passthrough. Restart after switching. More VR700 runtime builds are recognized. MIX tries color and falls back to monochrome if needed. Color still awaits headset verification.
- Video, web, and photo 2D-to-3D and AI passthrough now show a first-use message when preparing the model for the first time.
- Text subtitles on flat video composition layers are sharper at the same display size.
- Improved depth synchronization for 2D-to-3D video so the 3D effect follows the picture more closely. Tested on PICO 4.
- When AV1 decoding falls behind on demanding videos, such as some 8K60 sources, the player can skip eligible frames to reduce stutter.
- Gaze, mouse, and head-pointing cursors now use a smaller, translucent white dot.
- Filtered brief gaze-pointer jumps on PICO Space Pro to reduce accidental selections.
- Improved remote media URL compatibility. If direct access fails, the player tries reading through Emby, Jellyfin, or fnOS.
- The player reports an incomplete file when it confirms an MP4 is missing its index. Diagnostic logs include more details when a disc check fails or a video frame times out.
- The browser converts full-width colons and similar characters in addresses and defaults to HTTP for local-network addresses with no scheme. Fixed menus sometimes disappearing after an address fails to open.
- Fixed Jellyfin web playback failing to switch to the built-in player. When switching from Emby or Jellyfin in the browser, external text subtitles such as ASS and SRT can now be loaded.
- Fixed some 115 Netdisk files failing to play because their filenames were represented differently. Playback failures now show a more specific reason.
- Fixed occasional playback failures when changing video processing settings quickly, false video timeouts after the headset wakes, and the 4K full resolution switch not taking effect during playback.
- Fixed a possible crash when closing the model viewer.
- Fixed blank pages in the browser and cloud drive web sign-in on QIYU while Sharp Display is on.

## 0.19.11 — 2026-12-07

- Added GLB joint editing to the model viewer. Drag joints with a controller or a pinch, fine-tune with sliders, or reset. Save multiple named poses per model. Each scene decoration keeps the pose it was placed with.
- Settings → Display now offers a global Show adjustment guides switch for the gauges and center markers shown while adjusting immersive videos.
- After hiding the browser menu, use the toolbar’s hand lock to prevent accidental gestures during web video playback. Raise a hand to show the unlock marker. Controllers remain available.
- The Wizard’s Attic books Potion Recipes, Herbal, and Star Atlas now follow the app language in Simplified Chinese, Traditional Chinese, English, and Japanese.
- Baidu Netdisk video reads can use up to three connections and fall back to one if the service rejects multiple connections. Speeds depend on service limits and network conditions. Verified in local tests.
- Emby, Jellyfin, and fnOS Media can play more video links that redirect to another server. Emby can also open STRM sources with spaces or square brackets in the address.
- Playback refresh-rate options follow the headset’s maximum. For example, choosing Up to 90 Hz on PICO Space Pro lets standard 60 fps videos play at 90 Hz.
- On PICO, using a controller pauses bare-hand gestures to prevent accidental clicks. Gestures resume when the controllers are put down. Fixed some button releases being lost when switching to hand tracking.
- On newer PICO Space Pro system builds, AI portrait passthrough for stereo video uses a compatibility rendering path to address the original background showing through and the room appearing too faint.
- With eye tracking, a mouse, or head pointing, menu tips stay visible when you point at the text and briefly after you move away.
- Gaze, mouse, and head-pointing dots are hidden while watching videos or viewing photos with the menu closed. These dots are also hidden on book pages while reading.
- Click the main area of a Favorites or Recents card to open it. Secondary actions sit in the upper-right corner.
- Diagnostic logs now include this session’s casting history, including DLNA commands, AirPlay connections, and mirror frame counts.
- Reduced the click targets for screen lock and rotation. During playback, they respond when the controls or pointing ray are visible, reducing accidental clicks.
- Fixed controllers and pointer rays appearing when using Grip to adjust an immersive video with the menu hidden.
- Fixed some SMB photos and media failing to load when a Wi-Fi proxy is configured. The app now reports access denied when the share refuses the read.
- Fixed some small video files and thumbnails failing to load from MiniDLNA servers.
- Fixed some external SRT subtitles being rejected when the first cue lacked a number.

## 0.19.10 — 2026-12-06

- The model viewer now plays skeletal GLB animations. Choose an action, loop or shuffle, scrub or reset, and adjust speed from 0.2× to 4×. A 10:1 scale is available. Each placed decoration can play its own action.
- Flip flat videos and photos horizontally or vertically, or reset the flip. Each video or photo remembers its settings. Flip horizontally can be assigned to a shortcut.
- Added an optional 4K full resolution setting for video 2D-to-3D, up to 3840×2160 per eye. It is off by default and may make frame interpolation unavailable.
- Stereo alignment and depth/zoom in immersive video can be switched to the left controller. Position controls move to the other hand.
- Access Keep background during passthrough in Settings → Display. Videos and photos share this setting.
- On PICO OS 5, click outside the system keyboard to dismiss it. Verified on PICO 4. PICO OS 6 prompts you to press B.
- 360 panoramas remember a separate 3D strength, defaulting to 25%. High-resolution panoramas load stereo detail where you are looking while keeping the full 3D view as you turn.
- A preparation prompt appears the first time you enter a 3D scene, reducing stalls as it opens.
- PICO adjusts scene resolution to the rendering load for smoother menus in the cinema, Private beach, and Wizard’s Attic.
- Render scale settings show per-eye resolution on your headset for every option, including Auto.
- Improved denoising, Super Resolution, and sharpening stability. Fixed black lines flashing across the view when denoising or Super Resolution is enabled on PICO 4, as confirmed in retesting.
- Screen mood lighting follows video played in a composition layer more closely. Room tint and screen glow change together.
- The built-in player can open YouTube videos up to 4K, including compatible HDR sources. At the same resolution and frame rate, SDR is preferred. Fixed washed-out color in some VP9 HDR videos.
- Improved HLS stream and casting compatibility. Larger segments are supported, and the app shows guidance if it cannot reach the sender’s segments.
- The player downmixes multichannel audio to stereo for clearer left and right separation. Recorded source audio is also stereo.
- Hardware decoding now reports the source frame rate to the system for PICO’s video enhancement to use.
- Fixed 2D-to-3D after rotating the video screen so stereo disparity stays horizontal. Edge Stretch was verified with a 90° turn on PICO 4.
- Improved messages for damaged files, decoding limits, and read timeouts. If a server stops sending data after a seek, the player retries once at the requested position.
- Fixed animated media server backgrounds taking a card’s playback slot. The background and up to four animated cards can play together.
- Fixed duplicate external subtitle tracks sometimes appearing when reopening a video.
- Fixed the wand blocking the view in the Wizard’s Attic. Gaze, mouse, and head pointing show just a cursor dot.
- Fixed system-initiated closes being saved as crashes. Diagnostic log settings let you choose whether crash reports are saved to Download.

Media-server animation and preview ideas/samples: thanks to [@tanlidoushen](https://github.com/tanlidoushen), [sample project](https://github.com/tanlidoushen/thru3d-animated-samples). Playback/control follow-ups also address [issue #18](https://github.com/zerochocobo/Thru3D-Media-Player/issues/18).

## 0.19.9 — 2026-12-05

- Added 3D conversion for non-stereo panorama photos with an approximately 2:1 aspect ratio. Select 3D in 360 mode. A prompt appears while the model is prepared on first use, and depth maps are cached. Verified on Quest 3.
- Added Gaussian splat viewing. Often reconstructed from photos taken at different angles, these files use many translucent colored points to show a 3D object or scene from different viewpoints. Open PLY (including compressed PLY), SOG, SPZ, and SPLAT files from local storage, SMB, or cloud drives, then rotate or resize them in the model viewer. Try the White Bear Store sample in Try Thru3D.
- Added file recognition for 3GP, RMVB, RM, F4V, and ASF. Open compatible videos directly from the file list. Verified on Quest 3.
- On Vulkan-only headsets such as Quest 2, standard photo-to-3D conversion now uses ZipDepth’s fast mode.
- Smoothed screen halo transitions during standard 2D and 2D-to-3D playback, reducing flicker and brief pauses in color changes.
- Smoothed the eye-gaze pointer on PICO Space Pro to reduce jitter while looking at one area and keep it responsive when you look farther away.
- Improved texture compression for imported models to reduce block artifacts and color shifts on smooth surfaces.
- Improved diagnostic note entry to reduce UI stutter during frequent updates from voice input.
- Fixed an issue where seeking across a resolution change could return playback to the old position. The player now attempts to resume at the seek target.
- Fixed issues that prevented some local files from being renamed or temporarily hid them from the local media library after a failed rename.
- Fixed reopening USB files from Recents and Favorites after restarting the app or reconnecting the drive. Entries saved after updating can reconnect to the same drive if access is granted. If an older entry no longer opens, use the prompt to reopen it from Local files.

## 0.19.8 — 2026-12-04

- Added a local media library in Local files. Scan common or selected folders, browse videos, photos, music, books, and models in a grid, and filter or delete files in bulk.
- Switch the local library to the media server view for posters, NFO metadata, and the latest additions by library. The app remembers your view. Cover generation runs in the background, pauses during playback, and can be stopped or resumed manually.
- Added a model viewer. Choose View when opening a GLB or FBX file to rotate, resize, and check its real-world dimensions in a wireframe space, or add it to My Items.
- Added bare-hand model handling in the viewer and scene decoration. Pinch to grab and move a model, and use both hands to resize or rotate it.
- Added the original 3D model Star-Lantern Owl to Try Thru3D. Open it in the model viewer or place it in a scene.
- Added external mouse controls. Move to aim. By default, left click selects, right click acts as Grip, and the wheel moves the right stick up or down. Mouse buttons can be remapped.
- Open Scene settings directly from the Wizard’s Attic toolbar. The new Floating seat raises your seated viewpoint by up to 60 cm and keeps the height when switching styles.
- Added eye-gaze controls for PICO Space Pro. With eye-tracking permission, look to aim, pinch to select, and move your hand while pinching to drag. Pinches use PICO’s system detection. Hand rays remain available if eye tracking is declined.
- Improved file lists and Info pages. Lists show available resolutions and rounded frame rates. Info pages group media details and show the exact frame rate. Local files in Recents and Favorites no longer show a source badge.
- Improved media server browsing. The featured carousel follows your drag and scrolling cards stay within their rows. fnOS Media now also shows the carousel and a Latest row for each library.
- Up to four animated covers and chapter thumbnails can play at once on media server pages.
- Improved book narration. Speech breaks at more natural pauses, reducing split words, abrupt pitch changes, and repeated passages.
- Improved portrait passthrough for high-frame-rate video, with more evenly paced output frames.
- Improved depth stability in 2D-to-3D video, reducing depth drift in dark and low-texture areas.
- Fixed bare-hand pinch input for picking up pages, opening the reading menu, selecting disc menu buttons, and drawing a passthrough window.
- Fixed viewpoint drift in the cinema and Private beach after taking off and putting the headset back on. While moving freely, return to your seat in the cinema or your previous viewing spot on the beach.
- Fixed crashes that could occur when closing the app from the headset’s system menu or receiving an invalid response from a DLNA server.

## 0.19.7 — 2026-12-03

- Added PikPak (Beta). Sign in, browse, and play files in your headset. Free accounts have about 5 GB per day for third-party app usage.
- Added frame-sequential 3D (FS3D) playback with auto detection and a manual video layout option. Compatible sources use a fixed frame rate and up to 1920×1088 per eye. Progressive MVC footage from compatible Sony camcorders plays in stereo in MTS, M2TS, and TS files. Interlaced MVC plays in 2D.
- The browser can save logins securely and autofill them. Wide windows have a two-row toolbar. In cinema mode the toolbar remembers its position when you return, even if you have turned your head. It stays visible in front of seats and other scenery.
- Emby and Jellyfin home pages have a draggable featured banner and Latest rows. Media server details scroll as one page. Covers load as you browse, and large libraries scroll more smoothly. Quest 3 testing reached 65–73 fps while scrolling poster and list views in a 6,644-video Emby library.
- Point at a media server chapter card to play compatible animated thumbnails. Playback controls stay visible while you preview the seek bar. Chapter and preview ideas and samples: thanks to [@tanlidoushen](https://github.com/tanlidoushen), [sample project](https://github.com/tanlidoushen/thru3d-animated-samples).
- Added CCTV.com to Featured Sites. Play (Beta) supports some public on-demand videos and embedded news videos. Fixed scrambled video in some streams and improved resume after seeking on the web page.
- Improved Play (Beta) for some Migu sports highlights and iQIYI short videos. The built-in player can also open some web MP4s without audio tracks.
- Improved book narration to reduce repeated sentences and lines that take too long to finish.

Source/build note: the default source includes the latest PICO hand-trial fixes. QUEST, Meta store and OpenXR APKs retain the earlier 0.19.7 source generation; see the [source correspondence and patch](docs/source-snapshots/0.19.7.json). The recoverable native-hand trial is experimental, off by default, and offered only in PICO builds on Android 16.

## 0.19.6 — 2026-12-02

- Added chroma key passthrough. Select ChromaKey under Native passthrough in the playback mode menu to remove green or blue backgrounds and adjust tolerance, edge smoothing, and spill suppression. Alpha and ChromaKey are mutually exclusive.
- Added Space lock for VR videos. The image stays fixed in space as you walk, and position, zoom, and focus controls show that they are locked. It is off by default. Enable it in screen settings or assign a controller shortcut. Verified on Quest 3.
- AI portrait passthrough on supported headsets now works with VR180, fisheye, and 360° panorama photos, plus side-by-side and top-bottom stereo images.
- Emby and Jellyfin now show chapter thumbnails, markers on the seek bar, and a chapter list. See the current chapter and jump directly to another.
- Point at the seek bar to preview Emby BIF or Jellyfin Trickplay images, with server chapter images as a fallback. Thanks to [@tanlidoushen](https://github.com/tanlidoushen) for the ideas and samples behind chapter thumbnails, seek previews, and media-server animated covers; see the [sample project](https://github.com/tanlidoushen/thru3d-animated-samples).
- Added Migu Video to Featured Sites. Play (Beta) supports compatible Migu on-demand videos and public sports highlights, along with more iQIYI long-form and feed videos.
- Improved AirPlay mirroring. Select Player to open it as soon as the image is ready, or select it again to cancel. A successful switch is remembered for the next mirror while the headset is idle. Closing the player restores the small window for next time. Returning to the small window also takes less time. Verified in local tests.
- The app can prepare the next photo's 3D effect when performance allows, reducing the wait when turning pages.
- Emby and Jellyfin setup accepts host addresses and addresses copied from the web app. Connection errors give more specific feedback.
- Adjusted regular video output on QIYU Dream Pro (VR700) to address frame drops on some videos. Retesting on this headset is pending.
- Fixed playback buttons appearing for incompatible web videos, freezes on some long iQIYI videos, and unexpected episode changes when returning to the page.
- Fixed some videos getting stuck loading after seeking back to the beginning.
- Fixed a thin line along the edge of some videos during 2D-to-3D conversion or casting.
- Fixed some MVC 3D Blu-ray ISO images failing to open.

## 0.19.5 — 2026-12-01

- Added Window passthrough. Hover over Temporary passthrough to switch modes, then press it to draw a window. The app remembers its position. Available on supported headsets in video playback, the media library, the browser, and image modes.
- The browser now supports horizontally curved pages on compatible headsets. Adjust the angle from 0° to 180° with Screen curve in web settings.
- Open web settings directly from the new button beside Bookmarks and History on the browser home page.
- Scene Gallery now has five scene categories and six movie-themed recommendation lists.
- My Scenes now supports favorites and personal tags. Filter untagged scenes and edit tags for multiple scenes at once.
- On compatible headsets, import JPG, PNG, or WebP panoramas up to 16K on the longest side as scenes.
- Bind 90° clockwise or counterclockwise rotation for flat videos to a single button or a grip + trigger combination. Rotation is remembered per video.
- The browser download list shows progress and lets you cancel downloads or open compatible downloaded media. Files are saved to Download/Thru3D.
- Browser selection mode lets you select and copy text, save compatible media, and open or copy links. Blob streams cannot be saved.
- Fisheye videos with a built-in passthrough mask can use a compositor layer in compatible modes to reduce rendering load. Tested on Quest 3.
- Regular video playback can use decoded frames directly when the output limit does not require downscaling, reducing copy overhead. Tested on Quest 3.
- Compatible spatial videos can open in the built-in player from their web cover, keeping their 180° or 360° projection and stereo layout.
- Media server cover autoplay now applies only to animated posters. Point at a still poster to preview its animated backdrop.
- Network video reads now retry if the server first returns an inconsistent byte range.
- Open virtual videos from Thru3D Media Server over DLNA with less startup delay.
- Improve QIYU Dream Pro (VR700) compatibility through the in-app keyboard, menu rendering, and video frame synchronization. Browser clarity defaults to Medium. The menu rendering and video frame synchronization adaptations for this runtime were contributed by [JZW5614 (姜二二)](https://github.com/JZW5614), from the [Dream Pro community fork](https://github.com/JZW5614/Thru3D-Media-Player-for-dream-pro).
- Fix display issues with web menus and prompts by opening them in dialogs over the page. The window resize hit areas are smaller to prevent accidental resizing.
- Canceling a handoff from the browser no longer reports a failure. Reopen compatible web videos from Recently Played to resolve them again.
- Fix roofs clipping enlarged screens in Wizard's Attic styles. The screen automatically adjusts its position and displayed size to fit.
- Fix screen shortcuts while roaming a scene. You can also grip the screen directly while the controls are hidden.

## 0.19.4 — 2026-11-30

- Wizard’s Attic adds eleven styles, including Starship, Snow Cabin, and a Jiangnan study. Use the crystal ball by your seat to cycle through them and the small orb to restore the original attic. You can also pick a style in Scene Settings. Your last choice is saved.
- Point at the planter and hold the trigger to bring it closer for a look. Release the trigger to return it to its spot.
- Choose Layered fill for 2D-to-3D video and photos. Filled areas blend more naturally at the outer edge while preserving the depth difference around foreground objects.
- QIYU adds a Shadow Lift switch under Display → Rendering and Performance. It is off by default.
- Controller settings now start with the activity. Select a button on either controller to assign an action. Individual buttons and combinations have separate layers. Existing custom bindings are preserved, and the roaming and decoration pages show their fixed controls.
- Video 3D Strength can now reach 250% in the playback controls, using the same slider space for the boost range.
- Flat frame edges is now on by default for both Stretch edges and Layered fill in 2D-to-3D video and web playback.
- Improve 2D-to-3D depth stability in videos and web pages. Depth stays more consistent within a shot, reducing drift in areas that stay still.
- Imported scenes now offer coarse and fine size controls. Together they span 1/40× to 40× of the original size. A reset button restores the original size.
- The below-screen subtitles setting now carries over when you change videos or restart the player.
- Improve WebDAV playback startup, seeking, and reopening. If a reused connection stops responding, the player tries a fresh connection. A timeout with an empty buffer is now reported as a read timeout.
- When AirPlay mirroring cannot switch from the small window to the player, the prompt tells you to restart mirroring on your phone and try again.
- Fix resetting and dragging the attic screen. It returns to the arch at its standard size in one step, stays steady at the drag limits, and clears the front wall when you change styles.
- Fix jagged edges on the attic planter and cauldron opening, and stop the cauldron from taking aim focus when you’re not holding an ingredient.
- Fix a thin line at the right edge of some videos in 2D-to-3D mode, including some portrait AirPlay streams.
- Fix 115 cloud drive sign-in refresh getting stuck. If the server does not respond, the refresh times out after 30 seconds so it cannot block later requests for that account indefinitely.
- Fix Previous and Next jumping to another title when a multi-part Emby movie was opened from Continue Watching or the playback menu.
- Fix book read-aloud getting stuck on individual paragraphs. It retries a failed paragraph and continues with the next one if the retries fail.
- Fix the verification page sometimes failing to open during Thunder Cloud Drive sign-in.

## 0.19.3 — 2026-11-29

- Add FN Media (fnOS) under Media Servers. Discover it on your local network or add it manually, then sign in to browse posters, movies, and TV seasons and play compatible original videos.
- Improve AirPlay and DLNA picture quality in 2D casting. On devices that support composition layers, the picture avoids an extra scaling step that can make it look soft.
- Fix opening PDFs on USB drives and card readers managed by the player. Browse the PDF by page or select it under Books to open it in the book reader.
- Fix Wizard’s Attic scene menu entries for Atmosphere and Screen mood light triggering screen placement or reset. Both entries now open their own settings pages.

## 0.19.2 — 2026-11-29

- Decorate imported scenes, panoramas, black backgrounds and passthrough with GLB or FBX models and JPG, PNG or WebP images. Use the controllers to move, rotate and resize objects. Each scene or background saves its own layout.
- The decoration menu shows triangle counts for individual models, the scene and its placed objects. You can still place objects above the recommended count, with a warning about possible frame drops. The app explains when a model exceeds the loading limit.
- Select a GLB or FBX file in the library to open it as a scene or place it in the current scene if it supports decoration. The dialog explains each option and why it may be unavailable.
- Resize imported scenes from 25% to 200% of their original size in Scene Settings. The size is saved per scene.
- Use the new 3D Model filter in library folders to find GLB, FBX and other scene files.
- File-type filters use icons with hover labels, with All shown as text. The list updates in place when switching types, and books use a book icon throughout.
- When a disc image fails its initial check, the player rechecks the header and volume identification data to help diagnose the issue from logs.
- Fixed Wizard’s Attic lighting briefly brightening when seeking or buffering after a jump. The room stays dim until playback stops.
- Fixed the Wizard’s Attic screen tipping when dragged against walls or the floor. The screen stays upright when dragged. Severely tilted saved placements are restored to face the seat.
- Fixed a black screen when trying to expand some AirPlay streams. If the stream is temporarily unable to switch to the player, playback stays in the small window and the expand button flashes.
- Fixed misplaced edits when moving the cursor within a file name, web address or other text in the system keyboard. Confirming now keeps the text shown in the keyboard’s field.

## 0.19.1 — 2026-11-28

- Add the Monochrome Film picture plugin with Standard, Film Noir and Soft styles and adjustable grain. Settings are saved per video and work with 2D-to-3D playback.
- Choose from five original wands in Wizard’s Attic scene settings and reading settings. Reading in the attic uses the wand selected for the scene.
- Add five paper colors for reading. For text-based ebooks, choose an image from the library to use as a subtle page background.
- Choose a full page curl, a low page turn or no animation. Page-turn sounds can be switched on or off separately.
- Preview a narration voice before reading aloud. Your saved cloned voices are also available for book narration.
- Point at a static media server poster to preview a compatible animated backdrop. The poster returns when you point away. To play visible animated covers automatically, enable Auto-play Animated Covers in media server settings.
- Recenter the book at eye level in your line of sight and see your tracked hands while reading. Hand-swipe turns are easier, a narrower margin is available, and read-aloud turns the page as the narration crosses the page break.
- The Wizard’s Attic herb book now shows estimated bloom times and how long blooms take after watering. Koi, meteor showers and frost on the floor have updated effects.
- Keep the selected file type as you navigate folders in the same source. Switching file types triggers fewer full-page refreshes in local, SMB and DLNA folders, Recently Played, and cloud storage.
- The navigation bar and edit button stay in place while paged cloud listings load.
- Zoom VR180 and 360° videos out to about 0.25×.
- The imported scene library now holds up to 256 scenes, up from 64.
- Fix the Add WebDAV card in the cloud storage list failing to open its setup form.
- Show a missing file or account message when a cloud file or folder has moved or been deleted. Previously this could appear as a connection error.
- Fix premature first-frame timeouts when the model takes longer to initialize after enabling video passthrough. The loading screen indicates that the model is being prepared.
- Fix a case where some recoverable video output interruptions skipped the automatic reopen attempt.
- Fix the yellow pointer dot lagging behind the ray on the zero-parallax playback controls. (Quest / OpenXR)

## 0.19.0 — 2026-11-27

- Added spatial reading mode. Open compatible EPUB, MOBI, AZW3, TXT and PDF files from Books in the library. Use controllers or hand gestures to turn pages. The reading menu includes contents, search, bookmarks, read-aloud, auto page turning, day and night paper colors, type size and line spacing, and downloadable fonts. Hold Grip to move the book.
- The reading ring shows progress and time spent reading each book. Save books and songs played from folders to Favorites, and filter Favorites by Books or Music.
- Added Wizard’s Attic, a seated scene where you can use a wand to watch videos on the Star Mirror, grow plants, brew potions and defend the windows. The attic appears first among built-in scenes and opens by default on fresh installs. Existing users start in their previously selected scene.
- An offline experience folder is pinned at the top of Local files. It contains two videos, two images and a sample book in the interface language, so you can try 2D-to-3D video, person passthrough, 3D photos and spatial reading.
- Play individual songs directly from library folders or add them to a playlist. Use the Music filter to select and add multiple songs at once.
- Picture settings show the source frame rate and measured output frame rate for frame interpolation. Once interpolation is active, closing the menu can show the readout in the upper left for 10 seconds.
- Added a ground grid for adjusting freely placed and upright screens. Choose Off, Videos, or Videos and photos, with Videos as the default. It can appear in non-3D scenes or all scenes and stays visible while dragging with Grip.
- The video placement option is now called Upright screen. Its bottom edge stays in place when resizing, and you can push or pull to adjust the distance.
- Open books from local storage, SMB, cloud drives and DLNA. Long TXT books lay out the current chapter first and paginate the rest in the background, so you can start reading sooner.
- With file management enabled, rename music, books, subtitles and other files in writable locations while keeping their original extensions.
- Improved responsiveness when using multiple cloud drive accounts. Other accounts can still browse files and open videos while one account is slow or times out. Closing a view, changing videos or switching accounts cancels pending browsing or playback preparation for the previous selection.
- Fixed unwanted indentation in some EPUBs converted from PDF, getting stuck after a network book fails to open, and a black block below the reading ring in the cinema scene.
- Fixed the bottom row of folder items overlapping Rename and Delete in file management mode.

## 0.18.11 — 2026-11-26

- Added Preview shape. Library previews crop to fill by default. Choose Whole picture to show the full image in newly generated previews.
- Added Pause web video while resolving, off by default. When enabled, the web video pauses before URL-based resolution, and the built-in player starts at that position.
- Tap the grip button during playback to show that controller’s pointer ray. Use it to move the screen or resize it by dragging a corner. The ray fades after a short idle period.
- Refined panel edges, selection styling and rounded thumbnails. Text is larger where space allows, and custom color schemes are supported. Library names align left under cover art and center under standalone icons.
- Reduced rendering overhead for regular video playback and some flat 2D-to-3D modes. Comparison tests were completed on Quest 2.
- Improved 120 Hz playback. The refresh rate steps down when playback persistently falls behind. Briefly showing the controls no longer triggers a step down, and the zero-parallax controls redraw less often.
- When decoding falls behind, compatible H.264 and HEVC videos can skip some non-reference frames to limit audio and video drift. The original clip still needs retesting on the QIYU A091.
- Fixed a false video-changed error on YouTube and other webpages when the same video reloads during URL-based handoff. Tested on Quest 3.
- Fixed playback stopping when some spliced videos change resolution midstream. The player attempts to reload and continue.
- Fixed some DLNA videos failing to open when the server returns empty metadata for the requested item. The player checks the item's parent folder when it is known.
- Fixed the puzzle reference thumbnail floating above the picture when only the other controller is tracked.

## 0.18.10 — 2026-11-25

- The picture panel adds a Plugins tab with Anime4K for 2D animation. Choose a mode and tier after enabling it. Settings are remembered per video. While Anime4K is enabled, the picture panel opens on Plugins. Anime4K turns off under excessive load and cannot run alongside frame interpolation.
- Add Frame interpolation (Beta) to regular video playback in Picture Quality Mode, off by default and remembered per video. Supports compatible sources up to 4K and 33fps, excluding person passthrough and fisheye, and stops interpolating when device load is too high. This is its first release on PICO: if motion is not smooth, please report it with Send log. If it stops automatically, you can turn it on again without reopening the video.
- Add Frame interpolation (Beta) for 2D-to-3D in Picture Quality Mode, off by default and remembered per video. Requires compatible video at up to 33fps and an output pixel count per eye no greater than 2560×1440. Person passthrough and fisheye are unsupported; if the load is too high or depth updates fall behind, interpolation stops and the video keeps playing.
- 3D Position is now 3D Convergence. The new 3D Foreground Scale adjusts nearby depth. Both are available in video, web and global settings. In video and web views, holding and dragging the 3D Strength, Convergence or Foreground Scale slider temporarily hides the menu. Browser settings add a 3D Strength slider and group the related options under 2D to 3D.
- Reuse Last Picture Settings now survives app restarts. Icons in the picture panel distinguish this video’s saved settings from carried settings.
- Restore the previous system volume when boosted playback ends. If an interrupted exit leaves system volume at maximum, the next launch attempts to restore it.
- Switch directly to the previous or next sibling folder in local, SMB, DLNA and cloud locations, with the destination name in a tooltip. Source icons and the favorite button are also repositioned.
- Open individual videos shared from UGREEN NAS and similar Android apps in Thru3D. External playback also handles servers that return the full file or a byte range larger than requested.
- Fix DLNA shared images that showed thumbnails but failed to open at full size, and improve opening DLNA audio items.
- Add a compatibility workaround for noisy audio on Douyin webpages, using the original video’s audio output instead of the site’s loudness equalization.
- Update the YouTube web video extractor for recent changes to the web player. Extraction while signed in still needs headset verification.
- Add a timeout safeguard when a decoder produces no video frames, ending the wait and attempting a fallback decoding path.
- Improve playback failure messages when a source’s frame rate exceeds hardware decoding capacity, showing the cause and available device-limit information.
- Improve decoded-frame recycling and handoff in eye-buffer playback to reduce skipped picture updates in some regular videos.
- When returning to the player from the system home screen, wait for graphics to be ready before updating the picture.
- Show a clear membership-required message when GuangYaPan sign-in or browsing lacks membership access, instead of an ambiguous network error.
- Fix the Send logs button in floating browser windows being mistaken for a resize action and failing to respond to clicks.
- When you send a log after a web video fails to open in the built-in player, it can include the sanitized public page address and relevant media IDs to help reproduce the issue.
- On OpenXR, fix the in-app keyboard closing and interrupting cloud web sign-in when the page replaces or changes the focused input field.
- On QIYU, optimize regular video rendering and use a 4096-pixel output width when set to Auto. A width of 5760 and the original width remain available. Performance on the QIYU A091 still needs headset verification.

## 0.18.9 — 2026-11-24

- Add GuangYaPan: sign in, browse files and play compatible media directly on the headset.
- Support compatible APNG and animated WebP covers, posters, actor portraits, episode images and stills from media servers. Point at an image to animate it, open a full-size preview for automatic playback, or use animated detail backgrounds.
- Add Flat frame edges for video and webpage 2D-to-3D, easing depth back to the screen plane at the left and right picture edges. Off by default; works only with Stretch edges and does not affect photos.
- Choose cloud services from a new icon grid that displays service icons and names together.
- Improve live and whole-film subtitle translation: prioritize captions that are about to appear to reduce waiting, and retain completed translations after seeking to avoid repeated translation.
- Detect baked-in black bars faster in videos and webpages to reduce their interference with 2D-to-3D depth estimation.
- Fix webpage 2D-to-3D briefly flashing flat when the page updates, improving continuity of the stereo display.
- Show the most recently added scenes first in Scene Gallery so new entries are easier to find.
- Fix purple output in some Douyin webpage videos and restore the original video display. Verified on Quest 3.
- Improve USB card-reader compatibility and error recovery, with a clear no-media message for empty slots.
- Fix folder-loading errors when returning to Thunder Cloud Drive through recent items, Open containing folder from favorites and similar entries.

## 0.18.8.1 — 2026-11-24

- Add a safeguard against unintended controller input loss: prioritize a held controller to reduce hand-tracking misclassification taking over controller input.
- Fix VR video Alpha cutout subjects being incorrectly hidden by glass, foliage and other blended materials in imported scenes. In this display mode, subjects appear in front of scene objects.
- Fix a significant Quark cloud read-speed regression in recent versions, improving video startup, recovery after seeking and image loading.
- Fix misleading expired-cloud-location errors when opening Quark videos or images directly from recent items and similar entries, without first browsing their folder. The first open from a deep folder may take a few extra seconds.
- A bare “3D” in a web video title no longer determines stereo packing, reducing incorrect playback format selection.

## 0.18.8 — 2026-11-23

- Add a folder tree to the media library for navigating deep directory paths.
- Show specific account sources in recent items and favorites to distinguish accounts on the same storage service.
- Both Settings and the control bar now open the same picture panel for the current video, unavailable when no video is open. New videos use factory values or the reuse-last-picture option instead of global player defaults. Web picture settings remain independent.
- Use speech segments for Japanese look-ahead and whole-film captions to improve dialogue detection and filter breath-only or invalid segments.
- Reduce repeated live-caption restarts caused by briefly delayed playback position updates, and reduce repeated captions.
- Optimize subtitle narration generation and voice prompt reuse. Stop retrying sentences past their speech deadline so failed sentences do not hold the generation queue for as long.
- Restore the puzzle button on the image toolbar so you can open puzzles directly while viewing images.
- Fix some VR cutout subjects being completely hidden behind imported scene walls. In this display mode, scene objects no longer occlude the VR subject.
- Fix the browser picture menu not appearing after activation while the page frame is hidden or person passthrough is enabled.
- Offer direct open from PICO USB file failure panels with clearer guidance in error messages.
- Apply display brightness correction to video, photos, web pages and AirPlay on QIYU to improve dark pictures.

## 0.18.7 — 2026-11-22

- Add Steady Edges for real-time 2D-to-3D, on by default. With Stretch Edges, object contours follow the original picture more closely to reduce shimmer, with slightly softer depth around edges. Toggle it in global or player settings.
- Add Picture quality mode at the right of the browser footer, off by default. Enable it immediately to adjust sharpness and denoising for the focused region or whole page.
- Add VR danmaku to Bilibili on-demand Playback Beta, with 360-degree surround and vertical-text rain modes, original colors, density, transparency and Allow Covering the Picture. Flat videos also offer Show Only Outside the Picture. Placement follows the viewer and scene changes. Off by default. (Inspired by Bilibili creator @Ao_Lei.)
- Fix streaks and jagged edges in photo 3D gap filling (a bug introduced by changes in 0.16.7) and add an edge-stretching option. Process magazine spread depth separately for each page, reducing cross-page artifacts. Reuse decoded color images during refinement and strength changes.
- Locate cloud photos, videos and playback sessions by object, reducing reliance on full directory listings. Show a clear message when a saved folder location expires.
- Fix the dark rectangle around cut-out people and occlusion or translucency in affected scenes. Improve cases where scene pinning blocks portrait dragging, resizing or recentering. Cinema, beach and ordinary backgrounds remember separate portrait distances and sizes, making people easier to locate after scene changes.
- Improve picture recovery after seeking in affected videos by automatically retrying the first frame, making paused and resumed playback more reliable.
- Discover episode subtitles in Subs subfolders on local storage and SMB.
- Improve compatibility with decrypted Blu-ray images that still retain an AACS folder.
- Fix some Thunder Cloud Drive photos failing to open and improve photo-loading compatibility.
- Show a clear reason and Retry button when a webpage fails to load. The address bar can identify network, certificate, proxy and HTTP errors, helping explain otherwise blank pages.

## 0.18.6 — 2026-11-21

- Speed up photo 3D stereo-image generation and display to reduce the first photo's conversion wait. Faster decoding and orientation of portrait photos with EXIF rotation also reduce the wait for 3D.
- Use Picture Quality Mode with real-time 2D-to-3D on compatible 1080p and 4K videos, including sharpness, denoising, Super Resolution and color controls. Upscaling follows device capabilities, and enhancement increases device load.
- Automatically fill missing video and photo previews for local storage, SMB and DLNA, reusing existing artwork and caches first. Prefetch settings are grouped together. Prefetching can pause when frame timing worsens and retry after recovery; manual refresh can retry visible entries with missing previews.
- Photo 3D offers Fast, then fine, Best quality and Fastest conversion modes. The default shows a fast result first and refines it afterward, reusing a cached quality result when available.
- Real-time 2D-to-3D briefly waits for each processed frame to receive its own depth map, up to 80 ms. Slower devices stop waiting automatically, and audio delay follows the measured wait.
- Reduce repeated false scene-cut resets in the video depth stabilizer during moving shots.
- Temporarily hide other menu content while holding supported picture or subtitle sliders and display options, then restore it on release. Value refreshes no longer bring the hidden menu back, and tooltips interfere less while a trigger is held.
- Keep ambient light outside the picture edge and offer an optional soft picture edge. Outside menus, the ray ends where it reaches the screen, with the pointer dot at its tip.
- Recheck the parent DLNA listing before playback to improve video matching after directory changes. Problem reports include preview and query diagnostics.
- Show a loading state during USB or system file picker access checks instead of temporarily reporting playback failure.
- On QIYU, add dithering on compatible linear eye-buffer paths to reduce dark gradient banding. Retry with a fallback decoder when system frame capture returns an all-black image.
- Reorganize General, Video and Display settings into collapsible groups for file management, privacy, output and performance, 3D, passthrough and subtitles. Appearance, watch style, control bar transparency and scene height stay at the top of Display; an Adjust button opens transparency controls.
- The library's file-management entry takes you directly to its setting. Returning preserves the source, folder and browsing position.
- Preserve the media service's HTTP error details when a network video fails to open, making causes such as service unavailability and access restrictions clearer.

## 0.18.5 — 2026-11-20

- Open the new picture controls popup to adjust Picture Quality Mode, sharpness, Super Resolution, denoising and color. Default Picture in playback settings controls the global defaults.
- Save picture quality and color settings separately for each video and restore them when reopening it. Clear the current video's settings from the popup footer. Saving follows your per-file privacy settings.
- Enable Reuse Last Picture Settings to carry settings to videos without their own saved adjustments. A video's saved settings take priority. The previous settings are retained only for the current app session.
- Reposition bookmark, undo-delete and music actions to reduce overlapping floating buttons and accidental clicks.
- Fix system keyboard input and Backspace repeatedly appending the entire field contents.
- Super Resolution now works up to the output size limit instead of giving up. The information page shows the actual processed picture size.
- Improve playback of some videos without audio tracks by automatically trying another playback path when hardware decoding is incompatible.
- Adjust panorama background direction with a slider and one-degree steps, saved separately for global and photo modes.
- Fix ISO disc title controls accidentally toggling the screen lock when opening or closing the title list.
- Fix scene menu button flicker and stutter caused by frequent redraws during video playback.
- Hide navigation controls attached to immersive photos.
- Open the website release notes from About in the built-in browser.
- On QIYU, automatic output width keeps the source width instead of capping 8K video at 4096. A manually selected width still takes priority.

## 0.18.4.1 — 2026-11-20

- Fix the screen being pinned automatically and becoming impossible to drag when entering an imported scene. The default placement only sets its starting position; pinning is enabled by the user.

## 0.18.4 — 2026-11-20

- Picture quality mode supports more compatible fisheye videos and AI person passthrough modes, including keeping the background and placing the person separately. Adjust sharpness, denoising and Super Resolution. Restrictions still apply to real-time 2D-to-3D and AI person passthrough in memory-saving mode. Denoising and Super Resolution increase device load.
- Sharpness now ranges from 0% to 200%, with a 50% default, for easier adjustment. Saved values above 200% are reduced to 200%.
- View bundled release notes offline from the media library or About. Entries follow the current headset and distribution channel, with an unread indicator after upgrades.
- Improve default screen placement in imported scenes. On first entry, place the screen ahead of the entry point while avoiding detected walls. Reposition unpinned screens in front when switching scenes.
- Fix automatic cinema lights turning on and the private beach switching to daytime while holding the stick to seek.
- Official builds add diagnostic-log submission from playback failures and webpage Play Beta errors. Public-source builds have no upload endpoint configured; local saving and Wi-Fi sharing remain available.

## 0.18.3 — 2026-11-19

- Add Picture quality mode for compatible hardware- and software-decoded video, with 0–500% sharpness, selectable denoising and FSR 1 super resolution. The setting is offered across runtimes; availability depends on the playback path. Gamma and saturation controls are unlocked when the mode is active.
- Use native compositor-layer edge stretching for real-time 2D-to-3D by default on Adreno 7xx and newer GPUs. Older GPUs retain the shader path. Paused video redraws when picture settings or the viewing direction change.
- Offer ×1.33 and ×1.5 eye-buffer render scales on every headset. QIYU keeps sharp menus and colour correction enabled automatically. Rename the dark background to Pure black.
- Improve in-app keyboard input for QIYU text fields and generic OpenXR web sign-in. Prefer a controller in active use over optical hands in PICO mixed interaction, and keep the DLNA receiver running when Android logging is unavailable.

## 0.18.2 — 2026-11-19

- Rewrite the screen mood light's halo, room colour, smoothing and floor shadow with formulas written for this project, tuned to stay close to the earlier look. The contributor of [PR #9](https://github.com/zerochocobo/Thru3D-Media-Player/pull/9) reported in [PR #11](https://github.com/zerochocobo/Thru3D-Media-Player/pull/11) that those parts of the 0.18.0 implementation were derived from another player's decompiled shaders; they have been removed.
- Add configurable external keyboard and gamepad controls, with head aiming when tracked controllers are unavailable. Keep the head cursor responsive while turning.
- Improve QIYU controller input and OpenXR eye-buffer rendering for compatible videos, photos, browser effects and AirPlay. Without a tracked floor, beach and imported scenes use standing height; basic-profile controllers support trigger movement and controls.
- Add a Vulkan-specific photo depth graph and lower-priority GPU scheduling. Reuse saved depth maps for previously viewed photos under the photo-cache setting, and validate the Vulkan model once per installation.
- Improve precise seeking and held-stick scrubbing for ordinary compositor video playback, including fallback when paused-frame capture fails. Handle larger Bilibili collection data and defer XR lifecycle work until EGL resumes.

## 0.18.1 — 2026-11-17

- Add Thunder Cloud Drive (Beta) with one-time sign-in, directory browsing, and original-quality playback. Improve pagination and link renewal for supported media.
- Add 26 Scene Gallery entries. Imported scenes can retain a limited number of their own lights and remember a fixed screen position per scene.
- Disable browser AV1 on Android devices without a hardware AV1 decoder, including WebRTC codec selection. On OpenXR runtimes without Android-surface swapchains, browser pages can use the eye-buffer rendering path.
- Expand playback diagnostics for slow frames, model execution, mode switches, and Bilibili Play Beta format rejection. Update the bundled web-video extractor pin.

## 0.18.0 — 2026-11-16

- Add an optional screen mood light that lets the picture's colours glow around flat videos and browser pages, and tints the room over passthrough. Turn it on and adjust its range and brightness in the Scene menu. The initial implementation is a contribution from @ghanshyamv1 in [PR #9](https://github.com/zerochocobo/Thru3D-Media-Player/pull/9).
- Add a Scene Gallery for curated 3D scenes. Downloads in public-source builds require a configured origin. The Scene menu brings together scene selection, scene settings, environment themes and screen mood light.
- Choose from six environment themes with adjustable particle density and optional ambient sound. The app can remember photo themes by folder.
- Add quick access to library locations and a thumbnail view for browser bookmarks. Improve Bilibili Play Beta visibility when opening compatible videos from lists or bookmarks.
- Official builds can send a masked diagnostic log when explicitly requested. Public-source builds offer local saving and Wi-Fi sharing.

## 0.17.12 — 2026-11-15

- Play supported unencrypted DVD-Video folders from local storage and SMB through the disc player, with title, chapter and disc-menu controls. Both storage paths were tested with sample media on Quest 3.
- Set an entry point and choose a posture or movement mode in imported 3D scenes. Use a panorama behind scenes without a sky, dim the scene during playback and keep it visible beneath menus.
- Improve discovery of Windows SMB shares that do not answer WS-Discovery.
- Keep the beach screen adjustable while playback is paused and display clearer screen-lock feedback.
- Show a clearer unsupported-format message for Bilibili Play Beta and include playback stages in standard Release diagnostics. PICO Neo3 8K playback remains unresolved.

## 0.17.11 — 2026-11-15

- Add Play Beta for compatible Bilibili live streams, with quality switching in the built-in player. Improve quality selection for supported Bilibili on-demand videos. The recorded playback checks cover selected Quest 3 paths.
- Add automatic focus for supported immersive stereo video and fixed-position or view-following subtitles. Keep the viewer's place when combining stereo focus with immersive zoom.
- Adjust and save color settings per photo. Manual photo switching now uses the selected transition. Photo and video grading share brightness and shadow-lift controls.
- Expand experimental 3D scene import to supported FBX files with embedded textures and compatible .ab bundles. Remember the picker directory and improve the default starting point in scenes without a spawn marker.
- Fix controller models being obscured by the main menu in the cinema and improve the appearance of translucent controls over video and browser layers.

## 0.17.10 — 2026-11-14

- Select a free rectangle in browser focus mode or use Focus video to frame the video detected on the page. The free-region implementation includes a contribution from @ghanshyamv1. The Focus video feature was inspired by their proposal and implemented using page structure. See [PR #10](https://github.com/zerochocobo/Thru3D-Media-Player/pull/10).
- Choose browser page clarity, resize the floating window with Grip and the stick, and reveal resize handles by pointing at a frameless window's edges. Improve webpage fullscreen sizing.
- Improve Bilibili Play Beta for compatible 8K and 4K streams and restore the paused position on the original page. Both Beta entry points were verified on selected videos on Quest 3.
- Adjust subtitle transparency. Fix external SRT and ASS subtitles for supported Blu-ray ISO and MVC stereoscopic MKV playback.
- Filter the current folder, shuffle Emby library results, and confirm the exact target before deleting a supported single-file entry. Hide the redundant managed USB entry when the system already mounts the drive on applicable devices.
- Resize photos with Grip and the stick, improve repeated beach-screen grabs, detect supported external VR180 files, and make the scene importer available through its Android plugin in Release.

## 0.17.9 — 2026-11-13

- Import compatible GLB and Unity scenes in Release builds. My scenes groups imported 3D scenes and panoramas, with movement and flying controls for compatible 3D scenes.
- Open compatible ordinary webpage videos with the existing built-in player button when it becomes available. The original page pauses during native playback and offers explicit resume after returning. Browser windows reopen in view when their saved placement would be out of sight.
- Add an HDR-to-SDR On/Off setting. It defaults to Off on Meta and On on other runtimes. Add manual focus distance for supported immersive stereo video.
- Resize flat video and the beach screen with Grip and horizontal stick movement. Improve animated-photo menu hover and reduce dark menu edges over opaque scenery.
- Keep AirPlay multicast discovery active independently of DLNA.

## 0.17.8 — 2026-11-13

- Fix a Quest freeze when repeatedly switching between 8K videos and seeking. XR eye buffers now keep the size chosen at startup, avoiding the GPU memory leak triggered by resizing them during playback.
- Release archives use the build completion date by default. Use -ReleaseDate to set a specific archive date.

## 0.17.7 — 2026-11-12

- Choose cut, crossfade, soft wipe or depth dissolve for photo slideshows. Keep the current image visible while autoplay waits for the next one.
- Add a hand-model visibility setting and keep hands visible over cinema menu cutouts. Reduce menu redraws while scrolling and fix stale controls on recycled rows.
- Reduce aliasing on distant in-scene video screens and use tiered eye-buffer multisampling to smooth scene edges.
- Make short webpage trigger taps more tolerant of hand movement. Preserve the default video 2D-to-3D choice when starting playback, including external opens.
- Try SMB guest access before asking for credentials and isolate folder requests so a stalled server does not block another listing. Improve PICO 4 controller bindings on older runtimes.
- Add AirPlay startup and network discovery details to exported diagnostics.

## 0.17.6 — 2026-11-11

- Expand an AirPlay mirror from picture-in-picture into the regular player for compatible 2D-to-3D, person passthrough, live captions and mute controls. Returning restores the original mirror window within the same session.
- Add real-time 2D-to-3D for supported animated photos using the video depth pipeline. Still photos retain their existing depth processing.
- Play standalone VOB video files and recognize them in storage listings, including 115 and OpenList. Show the video resolution and device decoder limits when an oversized video fails to play.
- Keep configured subtitles upright below rotated video and size them to the rotated picture. Restore curvature options on dark backgrounds.
- Add system keyboard options for SMB forms, use the system keyboard by default for file and playlist names, and offer in-app Pinyin on generic OpenXR. Preserve literal characters such as # and % in media names. Improve cloud sign-in errors, directory loading and refresh feedback.
- Add Featured Beta badges for the Quest-tested TED Talks and Dailymotion playback paths, and add a Naver Clip entry to the international catalog. Improve browser trigger taps, add right A as a secondary webpage click, and update site adapters. The PICO China store retains its seven domestic Featured sites.
- Include controller input and routing decisions in exported diagnostics to help trace missed or blocked shortcuts.

## 0.17.5 — 2026-11-10

- Restore Featured Beta badges for Niconico, TikTok, Instagram Reels and Internet Archive after the recorded Quest ordinary featured-entry/video-selection/page-button/audio-video/seek/retained-return journeys. Scope remains limited to those paths and formats; this does not establish all-content or PICO acceptance. Keep foreign manual playback and fullscreen behavior, without restoring URL-only foreign toolbar Beta entries. Other overseas badges and pending iQIYI/Youku badges remain withheld; China-store Featured stays seven CN sites.
- Add a session-only viewing-hand lock with guarded recovery, distinct from persistent screen-edit locking; improve lock input ownership and close conflicting submenus. Add independent photo default/last-mode preferences and an explicit 180-degree video-rotation preset.
- Pipeline bounded Alpha mask capture and schedule masks against their video frames, with a cut-out interpolation option. Reduce XR eye-buffer work when only the compositor video layer is visible and keep the reduced buffers stable through menus/seeks. Preserve the existing video/depth cadence; measured scope is not a universal smoothness, memory or thermal guarantee.
- Improve Niconico SPA/long-playlist ownership, ordinary TikTok/Instagram rendered-player selection and audio-tail handling, Archive file identity, bounded large MP4 sample tables and complete iQIYI playlist transport. iQIYI headset readiness/1080p validation remains incomplete; Naver/Reddit have no accepted Featured-entry chain and are not promoted to Featured acceptance; other adapters retain their own validation limits.
- Stop repeatedly retrying a failed layer return while preserving later valid recovery. Improve PICO projected-control handling, offer direct USB access when its system provider cannot play a file, and request QIYU passthrough only through available platform capability. Beach interaction/foley/meteor source updates are included; model/scene/texture/audio payloads remain separately supplied and excluded from Git.
- Keep private keys, credentials, user backups/media, weights, internal development records and promotion excluded. Miracast remains hidden/detached. Current source follows the recorded release input cut, including exact pinned TED files; that inclusion is not TED headset acceptance or a new badge.

## 0.17.4 — 2026-11-09

- Expand AI GPU compatibility with a Vulkan fallback when OpenCL cannot initialize, plus portable RVM activation restoration and Vulkan scheduling/transfer improvements. Keep the existing video 28 ms capture policy and browser cadence; do not trade fewer depth updates for XR frame rate. Reported Quest 2 video/base-portrait and browser-effect checks do not establish all-device, photo/enhanced-portrait or sustained 72 FPS/30 Hz acceptance.
- Replace internal PNG image handoffs with lossless, bounded and versioned pixel transfers for photos, reading and related previews, and process the newest captured browser frame without waiting for another callback. Original file formats and explicit user exports remain separate.
- Add a persistent linked screen-edit lock for flat video, with corner/menu controls and feedback; playback, seeking, volume, subtitles and depth strength remain usable. Add a global option to hide passive playback status while keeping actionable errors and confirmations.
- Share the global footer with browser windows/projected controls and tighten its vertical layout. Improve scene playback-panel placement and controller ownership; add beach leisure/prop interactions and shoreline/celestial details. Public Git still excludes the private scene/model/texture/audio payloads and modeling studies.
- Retire failed SMB connection contexts and retry eligible reads; the current source also waits for closing MPV sources before opening another after rapid presentation switches. Seek CPU/GPU performance levels stay sustained-high. The last two changes are not guaranteed in every previously delivered APK; actual network/seek and presentation behavior needs matching package validation.
- Withdraw foreign featured-list Beta badges and toolbar Beta play entries; preserve manual playback and experimental in-page buttons. Withdraw iQIYI/Youku directory badges pending required validation, without disabling the validated domestic routes. The China-store channel keeps exactly seven CN featured sites. Earlier fixed-sample success does not override current Instagram/Niconico/TikTok/Archive user failures or establish ordinary browsing compatibility.

## 0.17.3 — 2026-11-09

- Add Play Beta routes and featured entries for compatible Twitch public clips, TikTok detail pages, TED talks and Dailymotion. Preserve the legacy manual player action alongside Beta on foreign sites, explicit playback, source-scoped requests and retained-page return. Reported clip/detail validation does not imply all content, accounts or devices.
- Add browser history shortcuts and improve recovery when an external app launch is rejected. Bind iQIYI to the active SDK quality/full timeline and improve source-reset/seek recovery and escaped Youku identifiers; remaining site challenges and unverified branches are not advertised as resolved.
- Add restart/quit actions at the footer with two-step confirmation and session usage information. Improve compact action layout, oblique-angle icon visibility and initial photo-menu placement.
- Skip repeated per-frame audio/subtitle restore work while its inputs stay unchanged; release menu-layer viewports when an XR session stops. Improve system-keyboard fallback/selection for generic Android OpenXR without changing the Quest/PICO compatibility targets.
- Add lower-cost beach shaders and darker nighttime water for lower GPU tiers, improve lounger placement and finish Traditional Chinese/Japanese beach labels. Low-end compositor video layers default to unfiltered sampling. These source optimizations do not establish that Quest 2 OpenCL depth/person processing works; the observed failure remains documented.
- Hide the abandoned Miracast experiment in every build and disconnect it from the reception switch; keep DLNA and AirPlay. Technical dormant source remains, without a user-facing Miracast feature or claim of successful phone mirroring. Private models/scenery payloads, keys, credentials, personal backups and internal development/promotion remain excluded; known AirPlay authentication limits remain in the technical guide.

## 0.17.2 — 2026-11-08

- Add the private-beach cinema to distributed builds, with loungers, free movement, day/night controls, draggable sun/moon and nighttime handheld fireworks. Reorganize the scenery picker into compact four-column sections with the add-panorama card next to custom backgrounds. Public Git retains integration/shader source; scene/model/texture/audio payloads remain separately supplied and are not included here. Lower-tier hardware acceptance is not established by the Quest 3 observations.
- Add photo autoplay with a 3–30 second interval (5 seconds by default), timed from the final displayed image without waiting for neighbour preparation. Improve continuous rotation, 90-degree snapping, upright/ground layouts and contextual picture controls.
- Add continuous video/photo screen curvature and horizontal, vertical or spherical curve modes for eligible ordinary videos with a panorama-image background; preserve horizontal curvature after content rotation and independent cinema settings.
- Add compatible iQIYI, Douyin and Niconico Play Beta routes with current-media/request binding and retained-page/playhead return. Keep the legacy manual player button alongside Beta on foreign sites; domestic-site presentation remains separate. Niconico restores absolute position through the bound page player. These routes do not establish all-content, membership or headset compatibility.
- Improve browser keyboard visibility controls, address-field paste actions, focus-region aspect matching and the option to enable 3D when hiding browser controls. Keep browser Back separate from dismissing playback controls and improve source/library switching and pure-page rendering. Fullscreen continues to stay in the browser.
- Retry eligible hardware decoding while the retained webpage releases its decoder, and identify software fallback for affected 4K-and-larger sources. Model weights, private scenery/media, keys, passwords, profiles/backups and internal development/promotion material remain excluded. 3D text protection remains off; the known AirPlay optimized-host authentication issue remains documented in the technical guide.

## 0.17.1 — 2026-11-07

- Add a pure-page browser view that hides menus, borders and resize handles while keeping page clicks, scrolling and region focus available; toggle again to restore chrome. Keep the 3D strength popup above the lower frame so it remains visible and usable.
- Leave webpage fullscreen and media-server playback events in the browser, including browser 3D. Remove automatic native handoff and its speculative background pre-resolution; only explicit playback actions enter the player. Retain existing Emby/Jellyfin/Plex manual buttons and original-document return, without adding the withdrawn server Beta experiment.
- Add compatible Youku Play Beta with observed current-media binding and retained-page/playhead return. Account, source, entitlement and site verification limits remain; local acceptance does not bypass a headset verification challenge. iQIYI adaptation remains work in progress and is not advertised as available Beta.
- Default AirPlay reception to pairing without a user-entered code, with a persistent global “require password” option that displays a fresh verification code when enabled. Keep encrypted pairing in both modes. Preserve decoder parameter sets across configuration/frame timestamps to improve first-connect picture/audio readiness, including affected iPad sessions; not a universal phone/OS acceptance claim.
- Exclude private-beach resources from all Release and default Debug builds, hide the entry and fall back saved selections to the cinema. The explicit include option is Debug-only and rejected for Release; retained runtime/shader scaffolding is not a published usable scenery. Model/media payloads, keys, passwords, profiles/backups, private settings and internal development/promotion remain excluded. Douyin and 3D text protection remain unavailable.

## 0.17.0 — 2026-11-07

- Add experimental browser-page/focused-region 2D-to-3D and person passthrough, separately or combined, with depth strength/position/render controls. Improve focused picking, lower-page control placement, sharpness, cold-start feedback and automatic collapse of idle strength popups. Device, page, protection and performance limits apply.
- Add experimental AirPlay mirror reception in an independent movable/resizable window with distance and audio controls. Improve PIN pairing validation, image clarity, audio, persisted reception state, portrait/landscape surface transitions and initial placement. Collect DLNA/AirPlay reception switches and statuses at the bottom of the library sidebar; no certification, DRM or universal phone compatibility claim.
- Add compatible Weibo, Tencent Video and Mango TV Play Beta handoffs alongside Bilibili, prefer Beta on adapted sites and provide larger in-page actions. Bind actually observed current-media responses, including supported HEVC/transport-stream/inline initialization, retain original browser documents where supported and restore playhead on return. This does not establish support for all programmes, subscription/region/protected streams or unchanged-URL cases. Douyin remains temporarily unavailable.
- Add a hover-only lower-left flat-video rotation control: drag or hold either arrow and release to the nearest 90°; the other three corners resize. Allow cinema picture resizing from corners with concise blocked-operation feedback; improve film-light sampling and cut response.
- Remember playback speed globally across videos/restarts and apply last/fixed projection preferences when opening external videos. Explain panorama format/aspect/size requirements and surface individual/batch import failures.
- Project intermittent AAudio timestamps to the current clock to improve video pacing after the Quest v29 update; retain bounded reset waits. Tested observations do not establish all-device, all-speed, headset-audio or absolute lip-sync acceptance, and high-load 8K accelerated playback remains limited.
- Fall back to ordinary playback when bounded MKV header inspection fails, retaining the possibility that an unidentified MVC file opens as 2D; read eligible UDF metadata stored as a plain File Entry in Blu-ray images. Reduce panorama texture growth across background changes and release player-owned keyboard callbacks on exit.
- Version 0.16.9 was skipped. Private-beach modeling/desktop studies, scene/texture payloads and new photo-model research are not advertised released features or included assets. Model weights, signing material, credentials, private media/backups/settings and internal development/promotion material remain excluded; 3D text protection remains off.

## 0.16.8 — 2026-11-05

- Add six UI palettes and custom background/accent/text colors, with preview, apply/cancel, quick switching and saved preferences. Improve light-theme text, icons, swatches and footer-logo grayscale; retain media/subtitle colors and the classic palette. Glass menus remain research, not a released feature.
- Reduce photo/comic/PDF 3D and page-turn waits through earlier neighbour preparation, overlapped color/depth work, bounded measured-memory caching and grouped GPU copies. Improve photo hole bridging and video stretch lookup at strong depth settings; this does not guarantee instant loads or artifact-free reconstruction on every device/source.
- Keep ordinary flat/curved video upright during sideways dragging, and make grip-plus-stick photo/video distance adjustments radial to the headset without introducing roll, pitch or yaw. Preserve explicit content rotation, supported follow behavior and cinema/immersive route boundaries.
- Add 123 cloud drive through official OpenList OAuth, browsing/search/range playback where supported, and accepted official login redirects to avoid a blank authorization page. Source tests use intercepted requests, not distributed accounts/tokens; account permissions and provider restrictions still apply.
- Add video shuffle with round-based repeat avoidance and actual previous-play history. Add remembered 0.5–2.0× comic narration and audition speed, with an independent accessible audition button for available voices; narration/model/translation prerequisites remain.
- Double the maximum PiP window size and improve hover, pressed and selected feedback. Honor opt-in default video 3D for eligible flat DLNA casts as soon as format/first-frame readiness is known; a missing duration/seek flag alone no longer blocks it. Preserve native stereo, partial-cast and explicit manual-choice gates.
- Restore Android HTTP(S) video chooser eligibility for compatible external apps while retaining URI/source validation. Keep the browser Beta label on the title line across languages. Douyin Beta remains temporarily unavailable and 3D text protection remains off; private media, personal settings, credentials, keys, weights and development/promotion material remain excluded.

## 0.16.7 — 2026-11-04

- Reduce per-frame menu/compositor work during eye-buffer playback and restore optimized native render-bridge compilation in Debug builds. Add GPU-fenced decoder-image return to prevent reuse before sampling completes, addressing intermittent future-frame flashes under depth inference; device/content limits remain.
- Add separate globally remembered 3D position controls for videos and photos. Video controls live in playback settings; photo controls are independent. Expand photo distance to 0.1–50 m and size to 5–3000%, correct sideways-drag roll and add remembered edge-feather strength including hard edges.
- Add configurable shared controller seek steps, media-server playback-report intervals and fresh resume-position lookup when returning to server libraries. Keep ray/trigger file selection; the experimental A-button confirmation was reverted.
- Allow live-subtitle/narration preferences to be configured while their features are off, retain runtime readiness gates, and improve detail expansion and cue/wait feedback. Audio processing lead is no longer described as completed subtitle coverage; this does not claim to repair recognition omissions or change the recognition/translation engine.
- Correct rotated flat/VR PiP orientation, aspect and cropping. Use a single source eye for both eyes in the paused temporary VR globe. Restore visible playback controls when leaving the cinema through a new source and refresh hidden menu-layer placement.
- Extend opt-in Quest Chinese input to supported naming/configuration/password forms. Reduce redundant browser hover events and compatible danmaku outline work. Bound abnormal audio reset waits; if playback freezes again at the same recovered position, stop reopening it indefinitely and show an error instead. Underlying system-audio failures are not claimed fixed.
- Preserve paused Douyin/Mango/Youku research, temporarily unavailable Douyin Beta and disabled 3D text protection. No model weights, personal dictionary/history, private media, credentials, signing material or development records are included.

## 0.16.6.1 — 2026-11-04

- PICO standard test release: add explicit user-triggered USB takeover for system-held disks, independent cinema curvature with a matching curved border, GPU-completion-safe decoder-image release and bounded AAudio reset waits. Automatic USB discovery does not force takeover; system remount/eject behavior and hardware acceptance are not established by source/build checks.
- Retain matching mpv patch generators, input receipts and source notices. This test release is distinct from the five-channel 0.16.6 release and is not a claim that every PICO playback or system-audio failure is resolved.

## 0.16.6 — 2026-11-04

- Add per-eye aspect-ratio presets and fine adjustment for flat/curved video, including cinema, remembered per video; immersive video and photos keep their independent behavior.
- Add opt-in offline simplified-Chinese pinyin input on Quest, with candidate paging, English/symbol input, a compact draggable keyboard and a pinned Apache-2.0 dictionary. Default off; PICO/OpenXR retain their existing input paths. Address bars use the system keyboard after the layout revision; compatible webpage text fields and app search remain supported.
- Improve cinema seat targeting, gold selection/seat feedback and light haptics; restore lighting/movement shortcuts beside Scene. Add configurable video volume and playback-library shortcuts without overwriting existing bindings.
- Keep browser chrome sharper on tall windows. Preserve minimum compatibility targets and existing paused-feature boundaries; build/startup checks do not establish acceptance on every headset.

## 0.16.5 — 2026-11-03

- Add a unified scenery picker and shared private panorama library with previews, batch import, rename/remove, progress and an action to use the current panorama as a background. Global and image modes share assets but remember choices independently; image backgrounds do not inherit the cinema. Improve menu placement after scenery transitions.
- Add optional default 2D-to-3D for eligible flat video and reuse of the last projection/stereo mode for unrecognized files without per-file settings. Both default off, per-file/recognized-format choices take precedence and photo settings remain independent. Cycle playback order directly from its icon.
- Expand manual native Alpha passthrough to compatible full-SBS 180° masked video while retaining fisheye support. Retain compiled video depth models across seek revisions, improve same-grade shot-cut handling and fill eligible burned-in letterbox bars before depth inference; these do not imply universal media or device compatibility.
- Add manual live captions/translation for eligible seekable DLNA cast audio. New cast sessions default off and retain only ephemeral cues; mode/decoder revisions preserve the same cast session without turning it into file history or a persistent subtitle task. Improve missing-cue recovery and entry state after 3D/passthrough changes.
- Add filename filtering to the external-subtitle picker, seeded from the media title and using directory search when supported. Add Emby/Jellyfin playback/progress/stop reporting under existing privacy controls, improve Plex library presentation and preserve server directory/detail/scroll state when returning from settings.
- Improve browser resizing from small/portrait windows to larger screens: retain nominal layout bounds, zoom beyond them and preserve independent edge dragging within pixel budgets. Lower compatible flat-screen distance/size minima to 0.1 m/5% and cap menu distance at 4 m. Repair panorama-photo conversion state and legacy GBK ZIP file/directory names while preserving valid Unicode and path checks.
- Douyin Play Beta is temporarily unavailable after the featured-entry regression; its ordinary/diagnostic source gates remain off and paused research is not restored. Jellyfin/Plex browser adapters remain technical source, not an advertised completed feature of this release. 3D text protection remains hidden/off; weights, personal backgrounds, credentials, logs and development material remain excluded.

## 0.16.4 — 2026-11-03

- Fix a native VR picture-in-picture timing-cache key overflow that could corrupt the caller's GL state, causing repeated image shaking, frozen playback or black menus on some VR videos. Store all common shader parameters separately from output dimensions/eye count/texture type; derive uniform and window capacities from their production descriptors.
- Improve stability when displaying the main video and up to three PiP windows together, retaining the existing compositor and source routes. Add a production-JNI GLES memory/state regression with ASan/UBSan and a pre-fix negative control; host checks do not establish headset-driver, lifecycle or background-resume acceptance.
- Keep 3D text protection and Douyin native/Beta handoff unavailable in the public export. Private logs, device captures, development records, model weights, signing material and personal backups remain excluded.

## 0.16.3 — 2026-11-02

- Add opt-in below-screen text/bitmap subtitle placement for eligible flat/curved 2D, SBS/TB and spatial video, with per-file memory across flat-video modes. Keep it off by default and at the end of subtitle style controls; immersive projection keeps its existing subtitle path.
- Add temporary passthrough while watching immersive video: pause the source into a small stereo globe, use a head-following exit control and short transitions, then restore the original view/play state. This is a session-only preview, not continued background video or a saved projection change.
- Decode compatible H.264 MVC MKV with validated MVC configuration and bounded/cancellable header inspection; recognize MK3D in browsing and cloud search. Preserve full-resolution left-first stereo and ordinary AVC/HEVC/SBS/TB decoder selection. Seeking/range access and existing MVC format limits apply.
- Add a global switch for filename-triggered passthrough. Improve media-server card icons, cloud-login font visibility and desktop/mobile retry behavior. Decode valid ZIP Unicode Path metadata while preserving archive path validation and legacy fallback.
- Stabilize photo/comic/reading caches by separating mutable image ownership and reserving composition memory headroom. Keep bounded allocations and explicit failures; no unlimited image size or uniform device-performance claim.
- Improve mounted-USB discovery, permission-aware reversible fallback, typed provider-failure handling and PICO system-eject/retry guidance. The in-app action stops this app's USB access; it does not unmount hardware. Some PICO provider/OS paths still fail, so this is not a universal USB playback fix.
- Retain redacted crash breadcrumbs/evidence across restarts and offer eligible next-launch log saving under the existing privacy policy; no automatic upload. Keep 3D text protection and Douyin native/Beta playback unavailable in the public export, with model weights, private logs/media and development records excluded.

## 0.16.2 — 2026-11-01

- Add opt-in dual text subtitles with independent selection/timing and narration choice. PGS/bitmap subtitles and active live-subtitle paths retain their supported boundaries. 3D text protection is disabled and hidden in this release, including saved enabled settings; detector source/contracts remain for future review, but weights are excluded from Git.
- Add adaptive photo/portrait neighbour caching and GPU preparation under measured frame/memory headroom, reuse prepared stereo textures and improve contextual photo controls, curved-surface clicks and rotation/disparity. Bound large-image/animation allocations and allow compatible previews or explicit failure instead of unbounded memory use; do not infer unlimited image sizes or uniform headset performance.
- Add Android external-video opening for eligible VIEW/SEND content, transient URI leases and original-source streaming. Validate incoming launch controls before Godot starts, bound resources and strip playlist credentials across media origins. The caller must grant source access; arbitrary apps, DRM and every URI/provider are not guaranteed. See external playback scope.
- Enable AI passthrough for eligible mono/stereo 360° video. Pace depth by source time and reduce repeated contours at strong stereo settings; preserve source stereo and existing fallback limits.
- Improve controller ray edges/target feedback, menu-layer repaint scheduling and browser placement across cinema transitions. Fix Emby assigned-folder artwork while keeping movie walls film-only.
- Keep Douyin native/Beta handoff unavailable in the current release despite retained adapter/diagnostic source. Do not advertise it as supported playback. Retain the Tiny detector package validation for complete builds while both Android detection and Godot 3D text protection remain forced off.

## 0.16.1 — 2026-10-31

- Add video 3D boost up to 200%, click-to-enable/restore strength and a separate Off action. Retain frames while AI 2D/3D paths change to reduce black gaps; a short still frame/audio pause can remain. Preserve the picture's background during Alpha passthrough when requested, including panorama/cinema placement, with independent photo backgrounds and saved preferences.
- Expand photos to static/animated AVIF, APNG, GIF, animated WebP and supported camera RAW families; animations can pause before compatible effects. Add Emby/Jellyfin original-photo browsing/album navigation. Preserve photo portrait intent across navigation, remove rectangular/feather rims and background flashes, and use transparent departure/loading presentation.
- Add browser region focus, clearer loading/click feedback, persistent playback actions and compact toolbar ray reveal. Isolate retired Gecko sessions and release their media before native playback; improve Bilibili primary-media/part/episode association, readiness gating, cancellation, retry and restored capture. Website/account/format restrictions still apply.
- Move supported cloud OAuth/login pages to in-headset Gecko windows with region focus and provider-specific desktop/touch modes. Retain authentication sessions and block ordinary controls behind them; improve refresh/input lifecycle and menu clarity. This does not establish that every real OneDrive authentication step or provider flow is fixed.
- Add PGS foreground tint swatches while retaining outlines/colored content, optional VR adjustment gauges and controller hints. Support Japanese kana reading in subtitle narration, fix split web-audio input for live subtitles and add independently seekable SMB PDF access with filename fixes.
- Add the ESO/S. Brunier Milky Way panorama as the third background, with retained CC-BY-4.0 attribution; keep photo viewing open after selecting a global background. Improve compatible HDR passthrough input, fallback input buffers, cinema cutout visibility and near placement. Do not infer native HDR output or all-headset acceptance.
- Publish pinned image-decoder source/build recipes and notices without personal test media. Meta store builds temporarily use “Thru3D Media Player XR”; other channels retain the standard display name and source defaults are restored. Research plans for hard-subtitle protection, shared cinema and fully continuous transitions are not implemented features.

## 0.16.0 — 2026-10-30

- Replace video/portrait depth with ZipDepth GPU models, keeping still-photo depth independent. Default to the 384×224 FP16 graph at low GPU priority on all headsets; pipeline inference/stabilization, reduce readback work and use mobile-friendly model operators. Publish source recipes, pins and MIT/GPL attribution without weights or private evaluation inputs. Performance remains device/content dependent.
- Add Fill gaps and Stretch edges modes for video 2D-to-3D, with Stretch edges as default and controls in playback/settings. Use a linear 0–100% video strength scale with a 50% recommendation, migrate saved strength once and correct depth letterbox/content normalization. Photo strength retains its separate range.
- Enable AI portrait passthrough for compatible flat side-by-side/top-bottom stereo videos, preserving source-eye stereo and independent size/distance adjustment. Resume photo portrait processing when navigating eligible pictures within the album and across layouts.
- Add a separate Bilibili Play (Beta) action alongside the existing route. Use the logged-in browser session, current UGC part/PGC episode metadata and actually observed video/audio requests; pause the source page before resolving. Improve cold-start, quality, CDN/header association and episode switching, without promising all member/region/DRM content or replacing the existing extractor.
- Wait for final photo stereo presentation before reveal and retain the complete old stereo frame during page departure, avoiding early flat reveals and cut-out holes. Keep settings choice tiles free of overlapping value captions.
- Further reduce cinema shader conversion work. Restore the explicit Meta store build target (`quest_store`, separate application ID), retaining the full browser/catalog. Update ZipDepth in-app notices and preparation guards; no store approval or fresh all-device acceptance is claimed by this source sync.

## 0.15.2 — 2026-10-30

- Add supported unencrypted DVD ISO playback, title/chapter selection and interactive disc menus with controller rays and return-to-menu controls. Include pinned libdvdread/libdvdnav source recipes and notices; encrypted discs and universal disc compatibility are outside this scope.
- Upgrade the browser to peer windows: up to four visible windows on the higher-performance tier and two on the lower tier, with four total tabs. Add explicit close/merge/tab transfer, bounded viewport resizing, featured-site/bookmark start pages, cinema controls and improved ray/drag behavior. Multiple windows do not imply simultaneous native video playback.
- Add per-site, opt-in network media detection for eligible browser streams, retaining the website-selected quality when transferable; unsupported/protected streams stay in the browser. Scope handoff progress/cancellation/errors to the source page and keep other browser windows available. Native handoffs no longer add global playback history. Improve Emby/Jellyfin web direct-play/resume handoff and Emby bookmark feedback.
- Improve interrupted HTTP/TLS recovery and unavailable-video feedback; fix missing Emby folders when media-type filters are active. Site/account/region/codec restrictions still apply; native iQIYI/Douyin handoff is not advertised.
- Render eligible flat text subtitles on a dedicated compositor layer for clearer edges, retaining size/position/style and fallback. Refine PiP edge/corner resizing, hover and drag feedback.
- Add fading center-alignment rings/crosshairs and gentle alignment feedback when moving immersive VR180/360/fisheye pictures. Reduce redundant cinema shader work and default playback to 72 Hz power saving while preserving saved refresh choices.
- Enable the browser in the PICO China channel; curated recommendations show only explicitly marked Chinese sites in every language. Add native-playback compatibility badges and expand in-app third-party credits/notices. No browser profiles, cookies, tokens, media, model weights, keys or personal backups are distributed.

## 0.15.1 — 2026-10-29

- Add up to four browser tabs and two visible windows, split/merge, dragging/resizing, floating/cinema modes and system-keyboard editing. Refine titled tab navigation, nearby draggable cinema controls, paused/inactive-session recovery and bounded background work.
- Automatically hand off eligible fullscreen web video to native playback, retaining manual handoff and return to its original tab. Use actual stream projection for flat/VR180/360° playback; add pre-resolution, network retries, recovered Bilibili page context and additional supported site adapters. Subscription/DRM playback is not native extraction support; Douyin stays in the browser, and Twitch/Niconico availability remains unreliable.
- Add optional temporary LAN bookmark/history management for phone/computer: search, edit, batch import/export of bookmarks, copy/remove history, optional pairing code and confirmed access closure. No library/cookies/credentials or share tokens are included in source.
- Add fixed grip/thumbstick VR picture adjustments, recenter/per-file memory, ±10% horizontal stereo alignment and live numeric/scale guidance. Refine mutually exclusive subtitle side panels, retained collapse/status, task access and sync controls.
- Add automatic external-subtitle charset detection and per-track overrides for common UTF/Chinese/Japanese/Korean/Western encodings. Convert a bounded copy for playback/narration without rewriting the original file.
- Extend voice-sampling/music format support, including MP3 and M4A, and verify long preview clauses finish before playback. The reference-sampling precision experiment was reverted; this release does not claim all cloned-voice failures are fixed.
- Add a PICO China store build channel with browser entry/direct-open disabled; normal channel retains it and account web login is independent. Separate display version from explicit upload versionCode, preserve the same package/signing identity and validate channel metadata. Source defaults to standard; no store-acceptance claim.

## 0.15.0 — 2026-10-28

- Add stereo person passthrough for eligible ordinary flat 2D videos, adjustable depth strength, independent remembered size/distance and continuity from cinema placement. Optional enhanced depth is device dependent and can reduce frame rate; automatic distance starts disabled.
- Add the GeckoView browser (Beta): address/navigation, ray keyboard and website login, bookmarks/history search/edit/batch removal, and improved normal shutdown/restart persistence. Clearing history does not clear website login; no guarantee against forced-termination data loss.
- Add native YouTube/Bilibili web-video handoff with eligible passthrough/2D-to-3D playback, stream-authored YouTube VR180/360°/EAC and bounded up-to-4K SDR selection. Format, site, account and device limits apply.
- Improve AI passthrough compatibility/fallback, lighter low-end defaults, sustained-frame-drop adaptation, bounded mask/depth work and paused portrait redraws. Do not infer acceptance on every PICO headset.
- Correct live-subtitle status when reusable cues exist, so model-checking messages do not hide translation progress.

## 0.14.1 — 2026-10-27

- Add app-wide full-film original/bilingual subtitle preparation with queue management, pause/resume, priority, cancellation and retry. Reuse shared original/translated cue caches under per-file privacy rules; scheduling favors foreground playback or explicitly waits for idle resources. Saved eligible jobs can be restored; transient sessions remain session-only.
- Allow live subtitles with existing subtitle tracks/files. Fix stalled 0% progress and repeated audio-source reopening, identify prepared-task results, explain untranslated lines and automatically retry visible translation failures. Accuracy, cloud service limits and first-cue delays still apply.
- Add Emby/Jellyfin media-version selection in film details, retaining source-specific playback progress and viewing settings for each selected file.
- Add Automatic/Standard/Memory saver choices, mainly reducing AI portrait passthrough's additional buffers and limiting Auto output to 4096 pixels in saver mode. 2D-to-3D retains its frame slots and mainly receives a smaller network cache; plain playback is unchanged. Bound mask waits and improve passthrough recovery. Hide the experimental precision control and run FP16 for existing choices.
- Add diagnostic log settings: recent warnings/errors, compact/full detail, export to Download/Thru3D/logs and explicit temporary Wi-Fi sharing. Redact known sensitive fields, reduce periodic noise and show saved-log location. Logs are not automatically uploaded.
- Improve comic balloon selection, guarded missed-text recovery and complete speech requests; add Japanese word-boundary/reading preparation using Kuromoji/IPADIC. Package a separately supplied auxiliary manga detector, retaining conservative budgets and uncertainty limits. Reading errors and variable device cost remain possible.
- Preserve complete page edges only in magazine/comic layouts; ordinary single-image PDF/archive viewing retains its existing edge treatment. Fix music-hover actions unexpectedly changing the file-browser panel size/placement.
- Improve cancellation/timeouts and subsequent playback recovery after a failed Blu-ray ISO preflight. This does not add encrypted-disc or BD-J support.

## 0.14.0 — 2026-10-26

- Add live subtitles for videos without existing subtitle tracks/files: on-device Chinese, English and Japanese speech recognition, optional online translation, bilingual lines and existing subtitle styles. Playback continues during preparation with progress feedback. Recognition is not guaranteed accurate; some sources and seeks still have substantial first-subtitle delays. This feature does not add interpreted speech.
- Reuse recognized original cues per video under the independent per-file privacy policy, including backward seeks; keep the model loaded across seeks, restart recognition at the new target and retry translation failures.
- Improve shared cloud/115 range reads, cancellation, stalled-connection handoff, bounded pre-read and audio/video cache coordination when enabling live subtitles or seeking. Source concurrency limits can still apply.
- Improve comic bubble grouping, dense/mixed-script text and selective OCR recovery; retain generated 3D while paging with speech/translation, and enter paired reading directly from the magazine action. Remove Beta labels from comic reading/translation.
- Request real-time MediaCodec priority and source frame rate for compatible hardware decoding, retrying without those hints if configuration is rejected. Actual 8K/high-bitrate performance remains device/content dependent.
- Refine cinema seat steps, screen height, seated viewpoint and landing alignment. Enlarge video/photo top-bar hit regions and correct zero-parallax pointer alignment.
- Add consistent media-server/cloud provider icons and refine account/library headings, collection-return placement, footer clock/battery branding and collapsible AI portrait/subtitle settings.

## 0.13.5 — 2026-10-25

- Add Comic reading (Beta): on-device OCR of eligible dialogue bubbles, dwell speech with preset/custom voices, cancellation and bounded next-page OCR/audio preparation. Enable it per reading batch; other preferences persist. Conservative source-language/layout coverage can skip uncertain content; this is not full-page transcription.
- Add Comic translation (Beta): online batched Bing translation with Edge fallback, 19 narration-language targets (Simplified/Traditional Chinese separately), translated-text speech, text size and remembered light/dark appearance, defaulting to light. Non-reading ray hover reveals original text. Improve fitting, opaque page-edge coverage and overlays across supported generated 2D-to-3D viewing. Selected recognized dialogue is sent to providers; no offline translation or universal availability/accuracy claim.
- Add saved left/right/both hand selection for picture pinch gestures and menu invocation, defaulting to the right hand.
- Add recording-save progress/cancellation, improve multichannel original audio and narration capture, and fix image-PiP screenshot/recording cases. Flat/VR output limits remain explicit.
- Reduce PDF rendering/encoding work and reuse bounded page/spread caches. Prepare neighboring decoded pages/OCR/audio within memory budgets; remove neighboring photo-3D caching.
- Extend DLNA preset/next URI handling, Previous/Next navigation and continuation when the sender provides the next item; show the enabled green Receiving casts state with localized connection hints, and improve folder-toolbar placement.
- Make Grand cinema the new-user global background and remove its test label, retaining saved choices. Photos independently default to Belfast Sunset. Refine hall details/lighting, controls locking/dragging and background restoration after reading.
- Default video compositor sharpening to Off, preserving saved choices and the independent gentle photo default. Improve cloud range continuation/cache reuse and non-interleaved multi-audio MP4 reads.
- Fix zero-parallax pointer/icon alignment and scope experimental menu depth to VR video. Improve sample-time controls, voice naming, photo-background save feedback and panorama continuity when menus toggle.

## 0.13.4 — 2026-10-24

- Add local/supported cloud PDF reading, single/two-page and right-to-left layouts, PiP paging, and history/favorite reopening without whole-directory rescans. Retain bounded range/cache behavior and explicit unsupported/password errors.
- Add magazine/comic paired-image reading with pairing offsets, separate PDF/archive/photo layout memory and supported generated 3D/portrait paths. Restore archive inner directories and eligible folder favorites.
- Export saved bookmark A–B loops as named keyframe clips with progress, duplicate-save feedback and cancellation. Improve endpoint guidance, timeline bookmark selection and stale-frame protection; cuts are not frame-exact.
- Add flat-video screenshots/live recording and VR PiP clip composition. Full-resolution screenshots use quality-100 JPEG; live clips include actually heard audio/narration/music. Fix PTS-only MKV muxing and prefer eligible embedded thumbnail covers. JPEG remains lossy; PiP clips use bounded SDR H.264 composition.
- Add independent photo backgrounds/orientation/brightness and recoverable conversion failures; experimental VR menu depth, settings scroll hints, wrist-watch palettes and a thumbstick seek-feedback toggle.
- Add independent subtitle display-line selection and two-axis centers, legacy migration and separate horizontal/vertical memories. Simplify narration controls and add a shortcut with remembered preferences.
- Align supported video-layer release timing to compositor cadence, default the refresh preference to up to 120 Hz and reduce menu/ray/diagnostic work. Actual refresh/performance remains device/content dependent.
- Add cinema viewing-brightness tiers, last-seat memory, position preservation on recenter, movement/control occlusion fixes and automatic house lights after film close. Improve bounded legacy-RAR reads and small-archive caching.

## 0.13.3 — 2026-10-23

- Receive compatible DLNA HTTP(S) video casts on the local network in the existing VR player. Enable reception explicitly; replacing active media requires confirmation, and ended casts can return to the previous media. Support transport/volume feedback and keep cast links out of ordinary history, favorites and per-file memory. This is video casting, not phone-screen mirroring or universal app/DRM support.
- Harden sender compatibility and lifecycle: accept vendor SOAP arguments, HTTP/1.0 and absolute seeks; keep newer offers after Stop, restore audible unmute volume, suspend network reception in the background and retain active transport state. Defer offers during text entry and restrict literal headset-local addresses.
- Add subtitle-free custom voice sampling from caller-selected media/audio tracks, bounded speech detection and candidate selection, inline trimming/audition, and preview text in 19 languages. Silero VAD metadata, MIT notice and preparation recipe are included; weights, reference recordings and personal voices remain excluded.
- Add film-driven three-zone baked screen illumination, automatic/manual house-light controls, a faint idle screen glow and chair-target seating in Grand cinema (Test). Improve screen-wall darkness, screen size, fixture/row visibility and floor/seat teleport checks; keep Debug/Release resource validation.
- Improve large non-solid RAR indexing with bounded Quick Open handling, including encrypted-data cases, and fix conditional ZIP64 size/offset parsing without modifying shared upstream module caches.
- Fix ray-keyboard Shift feedback and prevent inactive editors/web panels from requesting the system keyboard; retain the normal system-input path for searches. Host checks do not establish all headset IME behavior.
- Keep up to five menu planes sharp when tooltips coexist, regroup after tooltip dismissal, and show the four render-scale choices inline. Move server background settings into the server browser and cap video 2D-to-3D strength at 100% with the 50% default retained; photo strength remains independent.

## 0.13.2 — 2026-10-23

- Unify bookmarks and A–B repeat management, with bookmark-based endpoints, clickable seek times, per-video storage and playback controls.
- Add Blu-ray ISO title selection with separate main-feature/extra resume handling. Supported non-3D HDMV menus offer ray selection and a sharp dedicated toolbar, menu return and language carry-over. BD-J menus are identified explicitly; Java menu execution is unsupported.
- Read ZIP/CBZ, RAR/CBR and 7z comics as folders with thumbnails/navigation memory, compatible encryption, password entry and a private password book. Solid archives and some codecs are unsupported; remote sources need bounded random reads. Provider-side extraction is not used.
- Include current video/image PiP windows in supported original-format VR screenshots while retaining source projection/stereo packing. Screenshot and clip capabilities remain separately documented.
- Refine inward PiP feathering, pinch dragging, initial placement and remembered image-picker directories; remove the unrelated puzzle entry from that picker.
- Make Grand cinema (Test) available in Debug and Release, with automatic/manual dual baked lighting and movement. Hold right A to aim, release to teleport, and use trigger for menus. Improve stairs/landings, footwells, fixture depth and restored control placement. This source release supplies the generation pipeline; scene/model assets are prepared separately.
- Fix local Quest delete/rename using search-only ancestor directory handles, retaining no-follow, no-replace and real write-permission enforcement.
- Improve ISO/range caching, coalesce rapid comic page requests and fix archive address reuse; refine disc-menu toolbar and tooltip clarity.

## 0.13.1 — 2026-10-22

- Improve PICO controller visuals: prefer runtime-provided geometry, then use interaction-profile-specific Neo3, PICO 4-family or 4 Ultra fallbacks with existing trigger/grip/stick/button animation.
- Keep controller feedback visible when runtime geometry is unavailable. OpenXR still owns poses and input mappings; this is not hardware acceptance on every PICO model.
- Retain joint-based ray/pinch fallback code and upstream notices. The final PICO interaction profile follows the current compatibility policy; this does not claim universal PICO hand-tracking enablement.

## 0.13.0 — 2026-10-22

- Add up to three picture-in-picture windows sharing the current video frame, with region selection, 1–8× zoom, movement/distance, window shapes and individual closing. Zoom is remembered per numbered window.
- Allow a window to show a static image through the existing source picker, with image scaling and return to video mode. A bounded asynchronous loader releases resources on close/replacement.
- Improve supported compositor layers, the shared atlas and transparent/fisheye projection caches. Refine stereo zoom disparity, upright placement and main-video-first quality budgeting; performance remains device/content dependent.
- Resume directory browsing per source/account, directory and All/Video/Photo filter. The setting is enabled by default; disabling it starts ordinary re-entry at the top while explicit parent navigation retains its context.
- Directory positions follow playback-history privacy: All can survive restart, Local Only keeps network positions in memory, and None keeps all positions only for the current run. Clearing history clears positions; private-session positions are never backfilled after recording is enabled.
- Remember directory sorting, fix 115 folder-first ordering and improve bounded cloud paging/parent return. Restoring a position does not trigger an automatic full-directory crawl.
- Improve library ray feedback, Emby favorites/artwork and crisp filenames on translucent controls. Still-image navigation yields to playback shortcuts while a video session exists.
- Fix routing of the control-bar watch toggle and refine image-window controls, corner scaling, source-change cleanup and closing behavior.
- Rebuild the experimental auditorium as a locally generated baked hall. Entry, loading and actions remain Debug-only; generated scene models and textures are excluded from this source release.

## 0.12.7 — 2026-10-21

- Add a hand-tracked wrist watch with time, battery and playback progress. Touch the face for projected playback/timeline/subtitle controls; toggle it from the video control bar.
- Add provider-aware cloud page sizes and an explicit load-all option, remembered per account. Loading remains bounded by provider capabilities and cancellation; it is not a background scan.
- Remember video and photo 2D-to-3D strengths separately across files while retaining per-file mode enablement and native-stereo source settings.
- Add one controlled recovery attempt when playback stops advancing unexpectedly, without repeated player restart loops.
- Remove the redundant capture-entry tooltip and refine stick recenter submission and menu input isolation.

## 0.12.6 — 2026-10-21

Playback controls can now be locked in space and use adjustable panel transparency. Compatible 180° photos/screenshots can be used as front-hemisphere backgrounds, and Emby details can show server-provided artwork with optional rotation.

- Add playback refresh choices: up to 120 Hz, up to 90 Hz (default) and 72 Hz power saving, subject to runtime support and playback mode.
- Fix repeated seeks leaving video frozen while audio continues, including multiple paused timeline drags; add the pinned AAudio clock recovery patch.
- Reduce repeated buffering for affected poorly interleaved MP4 files on SMB using the bounded playback view.
- Fix stale preview buttons/sliders while scrolling cloud audio import folders.
- Improve long-title tooltips, stationary menu stability and idle rendering overhead.
- Improve compatible fisheye compositor presentation and refresh switching. AI passthrough and depth conversion retain the 72 Hz policy to limit additional load; this is not a universal performance claim.

## 0.12.5 — 2026-10-21

This update fixes missing cloud subtitles and external audio, restores bounded provider paging, and improves AI passthrough initialization.

- Restore same-folder SRT discovery and manual selection on affected 115, Quark and other cloud directories when sorting by name.
- Preserve raw provider metadata so M4A external audio tracks are recognized and loaded.
- Restore provider-supported sorting and paging instead of scanning an entire directory just to sort it. Name order follows each provider's returned results.
- Give the subtitle picker its own page offset and restore the media browsing position when returning.
- Keep unsupported optional GPU optimizations from failing the entire AI passthrough initialization.
- Classify AI failures separately from network/media reading failures and provide clearer recovery guidance.

## 0.12.4 — 2026-10-20

This update adds more image formats, subtitle browsing across folders, and live audio for VR recordings, while improving photo browsing, subtitle recovery, and playback of affected videos on 115.

- **TIFF, HDR and EXR image support**: Open images and large panoramas in these formats from local storage, SMB shares and cloud drives.
- **Browse for subtitles across folders**: Use the folder icon in the subtitle panel to choose subtitles from other local, SMB or cloud folders. The picker remembers your last location.
- **Live audio for VR recordings**: Record compatible VR videos at 1× speed while preserving the original video quality and capturing the audio actually played by the app, including original audio, subtitle narration and background music. Also fixed cases of popping and gaps in recorded audio.
- **New Morning Sky background and custom-background deletion**: Enjoy an 8K sky with adjustable orientation and brightness. Remove a custom background without deleting the original image.
- **Easier access to file management**: A locked entry now leads directly to the relevant setting when file management is disabled. Returning restores your browsing position.
- **More consistent browsing order**: File lists, photo walls and previous/next navigation follow a consistent order. Improved cloud-folder paging and returning to the file you were viewing.
- **More stable photo galleries**: Reduced resource usage in photo walls, memory fragments and large-image switching, improving reliability when browsing comics and photo collections.
- **Static stereo by default for photo 2D-to-3D**: First-time use now starts with static 3D. Spatial mode remains available, and saved preferences are retained.
- **Smoother custom panorama backgrounds**: Compatible 360° PNG screenshots can now be used as backgrounds. Fixed an unavailable close button after setting a background and delayed brightness updates while menus were open.
- **More reliable subtitle loading and recovery**: Improved automatic subtitle selection on media servers and subtitle recovery from cloud playback history. Fixed subtitles and narration turning off unexpectedly after switching to person passthrough.
- **Less repeated buffering with affected 115 videos**: Improved reading of certain MP4 files that repeatedly buffered after playback began, helping continuous playback and recovery after seeking.
- **Clearer voice-cloning controls**: Sample tracks have clearer labels, with selection available for multiple tracks. The lower close button now closes the cloning panel first while it is open.
- **Fixed controllers, hands and pointing rays disappearing during photo viewing**: Restored their visibility while viewing photos, making navigation, zooming and pointing easier.
- **Interface refinements**: Fixed background leakage and flickering around tooltips. Full filenames appear on hover only when truncated, and music settings have moved to the upper-right corner.

## 0.12.3 — 2026-10-20

This update adds original VR screenshots and lossless clip exports, fixes voice cloning from 115 and DLNA sources, and improves network recovery and menu presentation.

- **Original VR screenshots**: Capture compatible VR180, fisheye and 360° videos during playback or while paused. Save full-resolution source images as PNG files with stereo-layout information retained.
- **Lossless clip exports**: Save a selected video segment as MKV, preserving the original video quality and selected audio track. Clip boundaries may vary slightly with keyframe placement.
- **Persistent recording indicators**: Recording status, elapsed time and a stop control remain visible when playback controls are hidden. Press right-controller B to stop, then find saved images and clips in the local library.
- **115 voice-cloning fixes**: Improved original-audio sampling and cloned-voice auditions for affected MP4 files, reducing failures and unnecessary waiting across different segments.
- **DLNA candidate-search fixes**: Fixed positioning failures before the first cue in some external subtitles, improving candidate discovery and original/cloned voice auditions.
- **Better cloud-read recovery**: Improved recovery from temporary read errors, expired links and interrupted connections when resuming playback or sampling audio.
- **More consistent menu clarity**: Lower playback frame rates alone no longer trigger a reduction in menu display quality.
- **Smoother return from cinema-style placement**: Restore the ordinary screen toward your current gaze while retaining fixed viewing preferences, reducing unexpected position or distance changes.

Source scope: screenshots use decoded source images rather than the headset view; clips copy compressed video and the selected source audio, without compositing menus, effects, background music or narration. Current locked Android builds use MKV; keyframe-aligned boundaries and unsupported-source limits apply. See [capture scope](docs/CAPTURE.md).

## 0.12.2 — 2026-10-19

This update adds custom cloned voices, 19 narration languages and head-tracked spatial photo viewing, alongside optional music during videos and separate controls for history and per-file settings.

- **Custom cloned voices**: Pause a video, create a voice from a suitable original-audio segment, audition it and save it for subtitle narration in other videos.
- **My Voices manager**: Audition, select, rename and delete personal voices from subtitle controls or global settings, and choose a default voice for new videos. Narration remains manually enabled for each new video.
- **19 narration languages**: Read existing subtitle text in languages including Chinese, English, Japanese, Korean, French, German and Spanish. Select a language or follow subtitle metadata, with matching audition samples.
- **Head-tracked spatial photo viewing**: Apple spatial photos and completed 2D-to-3D photos offer depth changes with small head movements. Switch between Spatial Stereo and Static 3D; Apple's static mode retains the native stereo image.
- **Music alongside video**: An optional setting allows music during video playback, with music controls on the video bar and separate music volume. Video retains priority by default.
- **Separate history and per-file settings controls**: Keep subtitle, audio, stereo-alignment and narration preferences without recording playback history. Disable or clear each category independently.
- **More stable spatial photos**: Fixed frame deformation, sudden snap-back during head movement and small mesh gaps in affected photos, with clearer viewing-mode selection.
- **Voice audition and narration refinements**: Unified play/stop controls, clearer preparation feedback and reused audition caches. Local timing adjustments reduce some drawn-out openings and long pauses while retaining saved voices and original caches. Fixed voice restoration after reopening a video.
- **Unobstructed viewing**: Hands, controller models and rays hide when no control panel is open and return with the controls. Gesture recognition and playback shortcuts remain available.
- **More reliable stereo-alignment memory**: Fixed lost settings after USB reconnection and when entering the background before an adjustment was finished.
- **Cleaner music pages**: Music options and storage details move into settings, while quick playback controls remain available. Returning restores the playlist and browsing position.
- **More consistent interface**: Unified selection controls, typography and dropdown arrows, plus a landscape launcher card to improve readability and reduce icon cropping in affected launchers.
- **Current source refinements**: Remember photo viewing mode/strength globally and video depth strength per file. Scale spatial-photo relief with its actual display size, and condition cloned references with shared narration playback-level handling and independent narration volume. These changes do not establish a universal listening-quality or headset-performance guarantee.
- **Source/build scope**: The experimental auditorium, seating, movement and desktop prototype are Debug-only; Release rejects stale cinema settings while retaining cinema-style screen placement. Online panorama entries remain hidden. Voice models, preset payloads, reference recordings and personal voices are excluded from Git; see [models](docs/MODELS.md).

- **Latest screen/menu fixes**: Leaving cinema placement restores the ordinary screen toward the current view without overwriting fixed defaults. Slow frames no longer disable menu composition layers or reduce capture density; native capability fallback remains.

## 0.12.1 — 2026-10-18

- **Narration remembered per video**: New videos start with narration off. Reopening a video restores its saved on/off state, language, voice and other narration preferences; controls released after switching videos no longer change the new video's settings.
- **Visible subtitles by default**: Narration leaves subtitles visible unless you explicitly hide them. The language selector remains available while narration is off; Chinese, English or Japanese defaults follow the interface language, with an explicit follow-subtitles option retained.
- **More reliable narration language selection**: Your selected language takes priority over subtitle metadata, including untagged external subtitles. Older automatic defaults migrate without overriding an explicit automatic-language choice.
- **Flat-screen defaults follow your adjustments**: Distance, size and placement become the next viewing defaults unless explicitly fixed. Fixed defaults survive temporary changes; releasing the lock saves the current layout. App and system recentering use the same defaults, with an initial 2 m / 100% layout.

## 0.12.0 — 2026-10-18

- **Offline subtitle narration**: Normal Debug and Release builds enable Chinese, English and Japanese text-subtitle narration with 12 preset voices, previews, line selection, volume, original-audio ducking and optional subtitle hiding. Timing adapts automatically up to 1.8×, with pause/resume and seek handling. Public source includes runtime recipes and metadata, while weights, preset payloads and reference recordings remain excluded; the independent commercial-source audit of reference recordings remains unresolved.
- **Photo puzzles**: Production Release entry points support ordinary, depth-converted and spatial photos, plus mono 360° panoramas, with seated/standing placement, piece-count choices, wrist rotation, a movable frame and off-hand reference. Save/resume separate sessions, browse unfinished/completed history and remove records without deleting originals. Procedurally generated cues and completion fireworks accompany play.
- **Cinema screen placement**: Added 100-inch, 150-inch and two giant-screen presets, eye-level placement, a temporary alignment grid and saved flat-view defaults. Flat screens support 1–50 m distance, 100%–3000% size and direct Off/Light/Medium/Wrap curvature selection.
- **Audio timing and dialogue controls**: Remember sync offsets per video and audio track, show full external-track names, follow headset media volume and save continuous quiet-dialogue enhancement per video.
- **Music previews and quick controls**: Preview supported local, USB and network audio before importing, including seeking. Hover controls show the current track and play/pause; storage details show audio usage/free space. No fixed library-wide quota; Android retains a 512 MB per-file limit.
- **System keyboard search**: Use available multilingual system input methods with paste, clear and retained search drafts. Broad 115 folder searches preserve found results and suggest narrowing the query.
- **Network playback**: Reuse nearby MP4 upstream reads and Blu-ray ISO preparation/playback data to reduce redundant loading on supported sources.
- **Panorama background**: Fixed bright seams and pole artifacts in affected display paths while retaining the source detail and orientation.

## 0.11.2 — 2026-10-18

This update adds a global music player, offline audio imports and video playback modes, alongside improvements to 115 startup, large libraries and controller pointers.

- **Global music player**: Use the same player from the home screen and photo viewer, with playback, track, seek and volume controls. Audio continues while changing photos or returning home and pauses when video playback begins.
- **Built-in music and ambience**: Choose from six calm, joyful and focus music tracks, plus six ambient recordings: stream, ocean, forest breeze, rain, summer night and distant city.
- **Custom playlists and playback queues**: Create, rename and organize playlists, with sequential, repeat-all, repeat-one and shuffle modes. The compact player shows the current track and its playlist source.
- **Offline audio imports**: Batch-import from supported local, USB, SMB, cloud and WebDAV sources. Completed imports play from a local copy without keeping the original source online. Removing an app copy leaves the original file untouched.
- **More audio formats**: Play MP3, OGG, WAV, FLAC and DTS audio, with multichannel tracks downmixed to stereo on the headset.
- **Four video playback modes**: Choose single-video playback, repeat-one, sequential playback or repeat-all, with a remembered preference. Supported cloud and media-server sources can continue across pages.
- **Less waiting when opening 115 videos**: Fixed redundant full-directory reads during playback preparation. The main video starts before external subtitles and audio tracks are prepared.
- **Smoother large libraries**: Improved scrolling, selection, sorting and editing in folders containing hundreds or thousands of files.
- **Keep your browsing position after file changes**: Deleting or renaming items better preserves the current page and nearby position, reducing jumps to the start and repeated reloads.
- **Less intrusive controller feedback**: Stationary hovering no longer keeps ordinary playback controls visible indefinitely. Fewer unnecessary rays during VR180/360 viewing, with feedback retained for active adjustments.
- **Correct pointer hits on menu backgrounds**: Rays retain a visible hit point over blank areas inside panels, with improved feedback on bookmarks, dropdowns and playback-mode popups.
- **Spatial-video playback fix**: Fixed some spatial videos incorrectly reporting no playable audio/video tracks, with automatic fallback when the initial video output is incompatible.

## 0.11.1 — 2026-10-17

This update adds same-folder subtitle selection, per-subtitle sync memory and on-demand cloud browsing, with improvements to 115 startup, 2D-to-3D conversion and network playback.

- **Choose other subtitles from the same folder**: Select differently named files or alternate subtitle versions on supported local, USB, SMB, cloud and WebDAV sources. Manual cloud choices use the directory page from which the video was opened.
- **Per-subtitle sync memory**: Different subtitles for the same video keep separate timing offsets. Your selected subtitle and its settings can be restored on the next opening.
- **On-demand cloud pages and sorting**: Browse 115, Baidu, Aliyun Drive, Quark and OneDrive page by page, with provider-supported sorting, without first loading the entire directory.
- **Improved 2D-to-3D conversion**: More detailed video depth and adjusted temporal smoothing balance responsiveness and stability, with processing optimizations for videos and photos.
- **Less waiting in 115**: Reduced redundant folder lookups and subtitle/audio preparation, with improved subfolder navigation and target verification for deletion and renaming.
- **Smoother WebDAV browsing**: Reuse directory results to reduce repeated requests when paging or changing sort order.
- **Network playback fixes**: Improved playback of some MP4 files with prolonged buffering and WMV files that failed to display video, with automatic fallback for incompatible video output.
- **Fewer accidental controller wakeups**: Head movement, light touches and tracking jitter are less likely to reveal hidden pointers. Deliberate controller movement or a button press wakes them, with the first press taking effect.
- **Favorites and recent-history fixes**: Recent playback follows global privacy settings independently of the favorites lock. Fixed favorite icons obstructing 2D-to-3D and volume popups, and clarified the privacy-settings entry.
- **Stable photo-wall rows**: Browse multi-row photo walls by column while keeping photos in their original rows, including wraparound and incomplete final columns. Expanded photos retain individual navigation.
- **Clearer file browsing**: DLNA entries show file extensions when reliably available, with more compact folder-toolbar grouping.
- **Accurate Alpha FPS display**: The readout now reflects frames actually drawn, making frame-rate limits easier to assess.

## 0.11.0 — 2026-10-16

This update adds favorites, privacy controls and read-only USB playback, improves spatial media viewing, and refines controller interaction and subtitles.

- **Video, photo and folder favorites**: Save favorites during playback and switch between Recent and Favorites on the home screen for quick access to frequently viewed content and folders.
- **Return to the source folder**: Open the original location from recent items or favorites on supported sources to browse the same folder or a show's season.
- **Easier collection management**: List checkboxes, batch removal, hover actions and a brief undo window make organizing easier. Removing records or favorites leaves original files untouched.
- **Playback-history privacy controls**: Choose to record everything, local media only, or nothing. Separately clear existing network or all playback records while keeping account connections and explicitly saved favorites.
- **Favorites PIN and automatic locking**: Protect favorites with a four-digit PIN, encrypted storage, manual locking and configurable automatic locking. Locked favorites hide their contents and close protected playback. Clearer two-step PIN setup.
- **Read-only USB playback**: Browse supported FAT32, exFAT and NTFS drives, including compatible multi-partition devices, with videos, photos and same-folder subtitles. Improved read-only folder authorization for system-mounted partitions.
- **Stop using all USB drives at once**: A global library toolbar action stops this app's playback and access across USB drives and partitions without visiting each partition or opening system settings.
- **Better spatial media viewing**: Compatible spatial videos can use the source's recommended stereo offset, with a per-video switch. Spatial videos and photos with valid capture data offer capture-FOV matching to help set the display size.
- **Controller rays without open menus**: Move a controller or press a button to reveal its ray and hit point. Idle feedback hides with the playback controls.
- **Easier picture resizing**: Point at a flat video's corner and hold the trigger to resize proportionally. By default, the right stick adjusts flat-picture size or immersive zoom. Fixed reverse zoom with custom bindings while preserving saved controls.
- **Smoother photo-to-3D transitions**: Keep the original photo visible until the stereo image is ready, reducing temporary distortion and sudden picture changes.
- **PGS subtitles during 2D-to-3D playback**: Fixed disappearing bitmap subtitles when conversion is enabled, while retaining subtitle size and position controls.
- **More readable Emby/Jellyfin details**: Larger detail titles and expanded synopsis text, with more spacing for easier reading.

## 0.10.2 — 2026-10-16

This update adds manual use of built-in Alpha masks, restores automatic video covers and speeds up 115 folder deletion.

- **Built-in Alpha mask toggle**: For compatible full side-by-side fisheye videos, enable “Use the video's own Alpha mask” in the video mode panel to use the embedded mask without live AI matting. Your choice is saved per video and takes priority over filename detection.
- **Automatic video covers restored**: Fixed missing library covers after playing some videos, with improved stereo-video framing and orientation.
- **Faster 115 deletion**: Reduced waiting before deletion and processing time after confirmation for files and folders through 115 Open, while retaining confirmation and failure safeguards.
- **Clearer passthrough naming**: The playback bar's live matting control is now called “AI portrait passthrough” to distinguish it from a video's built-in Alpha mask.

- **Custom panorama guidance**: Global background settings now explain how to set a viewed 360° panorama as the player's background.

## 0.10.1 — 2026-10-16

This update improves menu responsiveness during playback, fixes playback-browser and flat-video recentering issues, and remembers your preferred library viewing distance.

- **Smoother menus during playback**: Reduced the extra load from playback controls and the media library to reduce stuttering when opening menus.
- **Faster settings navigation**: Reduced pauses when opening settings and switching tabs for more responsive interaction.
- **Playback-browser fixes**: Fixed cases where the browser became unclickable after changing videos or reappeared with the controls after being closed, covering compact and full library layouts.
- **Reliable flat-video recentering**: App and system recentering restore the default picture position and distance after grip movement or distance adjustments, preventing old offsets from returning after a video change. Picture size, curvature and content rotation are preserved.
- **Remembered library viewing distance**: Adjust the main library's distance with grip and thumbstick, and keep it when returning from playback, reopening the library or restarting the app. Recentering brings it to the center of your current gaze while retaining the saved distance.

## 0.10.0 — 2026-10-16

This update focuses on better Alpha passthrough quality and smoothness, alongside improved thumbstick seeking, panel placement, file management and playback error messages.

- **Major Alpha passthrough quality and default-FPS improvements**: Improved portrait cutout quality and viewing smoothness, with the default Alpha frame-rate limit raised from 20 to 30 FPS. The limit remains adjustable and existing saved preferences are retained. Headsets that do not support the updated Alpha path automatically fall back to eye-buffer Alpha.
- **Alpha edge controls**: Adjust Alpha Feather and Alpha Edge Shrink from playback or library settings to refine portrait outlines.
- **Alpha model-size selection**: Choose 256, 320, 384 or 512 with a remembered global preference to balance cutout detail and performance. First use of a size may take about a minute to prepare; the current size stays active meanwhile.
- **Preview thumbstick seeks before committing**: Default steps are 20 seconds on the left controller and 10 seconds on the right. Hold to accumulate, then return the stick to center to seek. Target-time feedback fades after the new picture appears.
- **Less intrusive buffering feedback**: With controls hidden, a small independent indicator shows loading stages, elapsed time and measured read speed without opening the playback bar. Visible controls use their existing status area.
- **More natural panel placement**: Playback, settings, subtitle, bookmark and library panels face the viewing position when opened or placed, making stacked panels easier to read. Improved menu-edge rendering.
- **Return directly to the library with B/Y**: Exit ordinary video playback and return to the library without opening the controls first. Popups, folders and active drags retain their contextual Back or cancel priority.
- **Improved controller combinations**: Added optional 180-degree turning for 360-degree media and previous/next-video actions. Grip and trigger modifiers work in either order, with fixes for blank-space grip captures blocking combinations.
- **Optional file-management mode**: List checkboxes support multi-select deletion, with preview and confirmation for file operations and renaming. Matching-basename companion files can be updated together; supported sources now include file/folder renaming through 115 Open.
- **More stable 3D Blu-ray seeking**: Fixed picture corruption after seeking in some MVC titles and improved decoder recovery and multi-clip transitions.
- **Restored exact 2:1 detection**: Unspecified videos with an exact 2:1 aspect ratio default to VR180 side-by-side stereo. Explicit filename tags, media metadata and saved manual settings take precedence.
- **Clearer playback failures**: Errors automatically open a concise dialog with expandable details. Reopen it from the playback bar after dismissal, with more accurate network-source and decoder failure information.

## 0.9.2 — 2026-10-15

This update improves multi-clip Blu-ray playback, subtitle and photo rendering, controller navigation, external subtitles and Emby browsing.

- **Improved multi-clip 3D Blu-ray playback**: Added support for compatible multi-clip MVC Blu-ray ISOs, with better clip transitions, cross-clip seeking and end-of-title handling. Fixed failures when opening some titles.
- **More efficient subtitle rendering**: Optimized immersive VR subtitles and flat-screen PGS bitmap subtitles to reduce rendering overhead, while retaining existing position and size controls.
- **Improved photo viewing**: Sharper magnifier details and optimized portrait passthrough and native spatial-photo presentation in supported viewing modes.
- **Better portrait-video presentation**: Optimized supported flat videos with rotation metadata, maintaining the correct orientation with less rendering overhead.
- **Clearer trigger and grip controls**: Video triggers select controls and show/hide the playback bar, preventing accidental picture movement when dismissing it. Use grip to move the picture or reorient VR video. Photo dragging and hand interaction remain available.
- **More natural Back navigation**: B/Y first closes the current popup or returns to the parent folder before hiding playback controls. Improved library recovery when using only the right controller.
- **Keep the current file visible**: Reopening the playback browser locates the playing file, including after previous/next navigation, with better positioning across large lists and compact layouts.
- **Correct per-video effect memory**: 2D-to-3D is remembered separately for each video and defaults to Off for new files; photos retain their separate global preference. Manually enabled video portrait passthrough no longer carries over to the next opening; filename-based detection remains available.
- **Less intrusive thumbstick seeking**: Fixed the playback bar unexpectedly appearing during network-video seeking and subsequent buffering when controls were hidden.
- **Better external-subtitle recovery and selection**: Fixed missing external subtitles for some DLNA videos opened from recent playback. Matching filenames take priority, followed by a subtitle matching the interface language. Manual choices and saved Off settings take precedence.
- **Improved Emby browsing and details**: Lists prioritize full movie titles, with filenames in hover hints. Eligible single-movie folders can show landscape artwork; cast cards place portraits above names, with improved still-image layouts.
- **Compact sorting popup**: Choose server-supported sorting by date added, title, release date, duration or rating, with ascending/descending order and remembered preferences. The list stays in place while editing your choice; applying a new server sort reloads from the first page.

Compatibility notes: MVC retains the existing software decoder and requires compatible clip layouts; this is not hardware MVC support or a whole-disc compatibility guarantee. Rotation layers cover supported flat, uncurved mono video. Subtitle-layer improvements cover immersive text and flat PGS; ordinary flat text retains its existing path. Language fallback selects external subtitles only, after manual/saved choices; old DLNA history without server/object identity may require one opening from the original folder.

## 0.9.1 — 2026-10-14

This update improves color-adjustment performance, streamlines playback settings and menus, and keeps media-card information visible alongside viewing progress.

- **More efficient color adjustments**: On supported devices, compatible adjustments such as exposure, contrast and color temperature reduce rendering overhead for high-resolution video playback.
- **Compact playback settings**: Settings, color adjustments and stereo-view controls now open in small panels above the playback bar, keeping playback controls available. Settings opens on the Playback tab for easier access to color adjustments.
- **Color-adjustment performance hints**: Indicators beside settings such as gamma and saturation explain their potential GPU cost when pointed at, helping you choose settings for your headset.
- **Simpler menu controls**: Removed duplicate floating actions and the shared close-menu button. Point outside a menu and press the trigger to dismiss it; recenter remains on the playback bar.
- **File size stays visible after playback**: File icons can show available file size and playback position together, while retaining progress bars for easy resuming and comparison.
- **Richer media-server cards**: Movie cards retain available details such as year and total duration alongside playback progress or watched status.

## 0.9.0 — 2026-10-14

This update adds STRM playback and remote loading feedback, and improves interface movement, menu placement and picture-quality controls.

- Added compatible STRM link-file playback from local, SMB and cloud sources, retaining history, viewing preferences and sidecar-subtitle association with the original index file.
- Remote videos and photos show loading stages, elapsed time and measured read speed; improved compatibility for some HTTPS, Emby remote streams and network ISO inputs.
- Playback failures show their reasons and allow recovery to the full library. Cloud-folder failures offer sanitized underlying reasons and codes; diagnostic improvements do not establish universal account-access fixes.
- Grip dragging retains viewing distance; grip or trigger plus the same controller's vertical thumbstick moves supported panels or flat pictures nearer/farther. Placement memory is session-only.
- Standard menus stay upright, while head-following mode uses head tilt. Fixed unwanted roll and behind-you flips; app/system recentering restores default menu placement.
- Single-photo and side-thumbnail layouts keep their picture position across image changes with following off; explicit recentering restores the picture to the current view.
- The full playback library retains the control bar and moves with it. Emby/Jellyfin internal pages use consistent larger layouts, with direct source-sidebar access and clearer filter/server-option icons.
- Supersampling and sharpness independently offer Off/Normal/Quality. Display Quality becomes Render Scale, with explanatory hints and migration of earlier sharpness levels to distinguishable effects.

## 0.8.1 — 2026-10-14

This update improves file browsing and media selection during playback, upgrades library details, and adds per-video subtitle synchronization.

- Added list/icon browsing with remembered preferences, existing metadata and playback progress, and retained browsing positions.
- Added a compact browser above playback controls for browsing, sorting and switching media; it can expand into the full library while retaining playback state and browsing context.
- Added Emby/Jellyfin poster, landscape-thumbnail and small-image filename views, three item sizes and per-server display preferences.
- Improved detail layouts with full synopses, scrollable parts/cast/artwork and content-tag queries for related titles.
- Both grip buttons are reserved for interface/photo-magnifier movement while advanced combinations remain available. Fixed ray feedback and coplanar browser/control-bar movement.
- Added subtitle synchronization within ±10 seconds, 0.1-second fine adjustment and reset, saved per video. Positive values delay subtitles; negative values advance them.
- Track selection keeps the adjustment panel open and empty areas intercept clicks. Matching-filename auto-loading prioritizes SRT, then ASS; manual and saved choices take precedence.
- Added flat-screen PGS size and vertical-position controls with individual resets and original colors retained.
- Reduced unnecessary VR picture/subtitle rendering work and prevented brief frame-rate dips from prematurely disabling high-resolution menus.

## 0.8.0 — 2026-10-13

This update adds Blu-ray ISO playback and cloud-drive search, improves media-server browsing, and refines display adjustments and file navigation.

- **Blu-ray ISO playback**: Play compatible unencrypted standard and MVC 3D Blu-ray ISOs directly, without extracting or converting them first. Supports audio-track selection, pausing and seeking. See [Blu-ray scope](docs/BLURAY.md).
- **Improved cloud ISO playback**: Fixed some 115 ISOs failing to open or showing a blank screen, reduced repeated folder requests, improved network reading and seeking, and refined ISO detection for media-server sources.
- **Cloud-drive search**: Search by keyword and filter videos, photos or folders. Available scopes include the current folder, subfolders or the entire drive, depending on the provider, with paged results and access to their locations.
- **Upgraded Emby/Jellyfin browsing**: Added poster walls, multiple detail images and actor-related titles. Home screens show libraries and a horizontal Recently Opened row. Select multipart videos directly in their details, ordered by numeric markers such as cd1 and cd2.
- **Stereo alignment fixes**: Addressed disappearing pictures and reopening failures after alignment adjustments. Existing alignment settings remain usable, with invalid fields reset independently.
- **Better navigation and menu visibility**: Preserve page and scroll positions when returning to a parent folder, reduce some cloud-folder browsing stalls, restore missing filename brackets, and fix close-up portrait 3D pictures covering settings.
- **Individual reset controls**: Restore individual color, screen, subtitle, photo and stereo-alignment sliders. Color adjustments also support resetting the current page; resetting strength does not enable a disabled 3D effect.
- **Simplified color presets**: Keep Original, Warm, Cool and Custom, removing the redundant Daylight preset. Existing Daylight settings return to Original while retaining custom adjustments.

## 0.7.0 — 2026-10-13

This release collects improvements since 0.6.1, including the 0.7.0 Alpha features and subsequent fixes.

- **More efficient playback and photo viewing**: Reduced GPU overhead for ordinary video playback and improved display efficiency for supported 2D-to-3D content and large photos, reducing loading and switching stalls.
- **Clearer, more stable menus**: Improved text and icon sampling, added high-resolution menus on supported devices with automatic fallback when frame rates drop, and fixed menu-switching crashes and mirrored backgrounds.
- **Custom controls and gesture demonstrations**: Assign controller buttons and combinations by media context, restore defaults, and confirm swaps when bindings conflict. Animated guides demonstrate pinching and zooming. Video play/pause defaults to the right A button; menu exit controls remain available.
- **Configurable interface movement**: Bind a held controller input to move the current panel, the picture with its control bar, or all application panels. Placement is retained within the current session.
- **Multi-row Photo Wall**: Choose and remember one, two or three rows while retaining photo proportions and continuous groups. Multi-row walls remain centered around the view with a limit on downward placement.
- **Improved photo browsing and loading feedback**: Added white frosted loading sweeps and soft reveals. Expanded photos support dragging at a constant viewing distance, remembered headset-relative placement and closing with the right A button. Fixed overlapping thumbnails, unavailable adjustment sliders and seams at 3D photo edges.
- **Double-click shortcuts**: Click the 3D icon to adjust strength or double-click to toggle the effect while retaining its strength. Click the volume icon to adjust or double-click to mute/restore. Volume and mute state persist between launches, with a red muted indicator.
- **Text subtitle styles**: Choose from five text/outline color presets, expand a compact subtitle appearance section, and find global subtitle options under Video. PGS subtitles retain their source colors and layout.
- **Improved immersive stereo subtitles**: Updated per-eye projection for VR180, fisheye and other immersive modes, keeping subtitles anchored when you turn your head. Distance is adjustable from 0.1 to 5 meters; near-field comfort depends on the headset and viewing conditions.
- **Per-video subtitle and audio preferences**: Keep selections when switching between person passthrough, 2D-to-3D and ordinary playback, and restore them when reopening the same video, including subtitles off and automatic audio selection.
- **Playback fixes**: Addressed missing pictures in some rotated, portrait and fisheye videos, blanking during seeking, opening-time restarts, transient Dolby Vision display errors and paused 3D updates. Undoing an opening-time display setting can restore the more efficient render path. The FPS overlay can identify the active path for troubleshooting.
- **Library and subtitle compatibility**: Hover over truncated names to read the full filename; connection/account management stays at the appropriate root. Improved DLNA external-subtitle retention when metadata is incomplete or playback addresses change.

## 0.6.1 — 2026-10-11

- Fixed some videos streamed from Thru3D Media Server stopping after a few seconds, improving continuous playback and seeking.
- Improved connection compatibility for Thru3D Media Server live transcoded streams.
- Videos with built-in person masks now activate the passthrough background when the video appears, avoiding a premature switch to only your surroundings during loading.

## 0.6.0 — 2026-10-11

- Added native stereo HEIC/HEIF spatial photos and iPhone MOV/MV-HEVC spatial-video decoding, including supported person-Alpha passthrough. Output is sRGB; compatibility and performance depend on media and device.
- Added side thumbnails, grouped Photo Wall and randomized Memory Fragments, with hand-driven overview browsing, expand/return placement and remembered layouts.
- Improved large-photo loading feedback, asynchronous switching and stable photo placement.
- Added one-button 3D/person preparation for selected ordinary flat photos, with 0%–200% depth strength and synchronized color/mask updates. Native stereo, panoramas and photo overviews retain their own presentation.
- Added session-scoped head following for flat video, individual/portrait photos and menus; it starts disabled at launch.
- Added a temporary environment-passthrough footer control, independent of media mode; person-Alpha playback keeps passthrough enabled.
- Added stereo/left-eye/right-eye video views and saved per-video horizontal/vertical alignment corrections (±5%, 0.05% steps). Monocular views display the selected logical eye to both headset eyes.
- Simplified menu closing/back controls, stopped treating every 2:1 video as VR180, and locked native spatial-video format to prevent repeated depth conversion.
- Updated portable signing validation and public-source export boundaries: caller-owned keys and identity metadata remain private, missing/mismatched keys stop packaging, and export state uses persistent storage.

## 0.5.2 — 2026-10-11

- Added live 10–40 FPS person-Alpha processing controls (default 20) and an optional video/engine FPS overlay; actual throughput depends on device, media and load.
- Added device-dependent automatic quality defaults while preserving saved manual overrides.
- Fixed H.264 startup stalls/exits and cleaned stray photo-3D edges around hair, faces and arms.
- Raised photo 3D strength to 200% and added animated preparation feedback.
- Fixed DLNA directories with external subtitle metadata and 115 directory failures caused by duplicate names; ambiguous names now request renaming.

## 0.5.1 — 2026-10-11

- Added Plex phone/computer pairing, library browsing and original-file playback, with improved LAN connection selection.
- Corrected Dolby Vision Profile 5 green-tinted playback on compatible hardware; no blanket profile support, Dolby certification or native HDR claim.
- Added embedded PGS bitmap subtitles for flat-screen video, including switching while paused. Immersive projections continue to use text subtitles.
- Added 0.25×–3× playback speed, audio pitch correction and one-button return to 1×.
- Reorganized Screen/Playback/Info settings. Added flat-screen distance, size and curvature controls, and −90°–90° picture rotation while subtitles stay upright.
- Added 50%–200% text subtitle sizing, independent flat-video vertical position and filename guidance. Text controls do not change PGS layout.
- Improved modification-time sorting with folders first for local/SMB/cloud libraries, and ascending/descending DLNA name sorting.
- Fixed screen percentages and slider positions, straightened settings panels, and placed conditional speed/rotation resets beside their sliders.

## 0.5.0 — 2026-10-10

- Upgraded media-server sections, Continue Watching, Recently Added, categories, details, continuous loading and restored navigation/scroll state.
- Added capability-dependent favorites: server-backed where supported, otherwise local; no playback-progress writeback promise.
- Added Aliyun Drive, Quark and remote WebDAV connections. The 115 Open display name became 115.
- Added manual DLNA addresses and server-exposed external subtitles.
- Added photo adjustment controls and a separate 2×–8× magnifier referenced to actual displayed image size; flat-photo distance is 0.3–10 m and size 40%–600%.
- Fixed immersive opening alignment, stale mode locks and Quest passthrough clarity while retaining selected display quality.
- Improved embedded web-login scaling/input and reauthentication entry points.
- Removed unused JCIFS HTTP adapters and strengthened package checks while retaining required HTTP media compatibility.

## 0.4.2 — 2026-10-10

- Added horizontal/vertical immersive text subtitles with improved first-character alignment, multiline/bilingual layouts and long-line wrapping.
- Added live directional placement and extended subtitle distance to 0.1–10 m.
- Improved cloud-folder external-subtitle matching, including language suffixes and paged directories.
- Added text subtitles exposed by supported Emby, Jellyfin, Stash and XBVR servers.
- Extended external dubbing/audio discovery to supported cloud/media-server sources, including `movie.si.mix.m4a` naming.

## 0.4.1 — 2026-10-09

- Rebuilt the QUEST release as application version 0.4.1 / versionCode 8.
- No separate user-facing feature additions were recorded for this packaging revision; it retains the 0.4 feature set.

## 0.4 — 2026-10-09

Also called **0.4.0** in release notes; actual APK versionName was **0.4**.

- Improved photo-to-3D processing reuse, landscape/portrait depth and stable placement after zoom/reset.
- Added half-width SBS and half-height top-bottom stereo layouts, improved format detection and corrected some fisheye proportions.
- Simplified mode controls and moved eye swapping into playback settings.
- Added 115 Open/OneDrive authorization and switched Baidu sign-in to authorization. Existing Baidu accounts need reauthorization; saved legacy 115 accounts remain compatible.
- Added persistent name/modification-time/size sorting for local, SMB and cloud libraries.
- Added optional, confirmation-based file management, disabled by default: supported local/SMB deletion and 115 Open recycle-bin operations.
- Added bundled local/SMB video/subtitle/dubbing renaming, preserving history/bookmark links after complete success.
- Added removable-storage shortcuts, volume-change refresh and a control to stop app reads/preloading; this is not system-level safe eject.
- Added live subtitle distance/position controls, improved long track lists and refreshed About links.

## 0.3.1 — 2026-10-09

- Stabilized VR subtitles relative to video and improved PICO controller compatibility.
- Improved older-Android storage authorization, status/error feedback and directory refresh after permission changes.
- Distinguished charging from connected-but-not-charging power; showed red battery state below 20% when not charging.
- Moved 115 SMS send/verify actions above the keyboard.
- Enlarged launcher artwork while preserving the Thru3D / Media Player wordmark.

## 0.3.0 — 2026-10-09

- Added persistent timestamp bookmarks with timeline/list navigation, deletion and undo; no ratings or editing.
- Added larger immersive photo presentation, softer edges and slide/fade transitions.
- Added single-hand pinch-drag photo navigation and two-hand zoom; capped photo 3D strength at 100%, independently of video.
- Improved portrait depth, edge completion, adjacent-photo preload, looping and conversion-cache reuse/cleanup.
- Moved cloud/media-server forms and web login into VR and improved input layout/hand response.
- Added faster seeking with separate bookmark precision preferences and audio-track selection on the control bar.
- Allowed thumbstick playback shortcuts with ordinary video controls while retaining list/pointer-capture isolation.
- Improved subtitle placement/distance, Jellyfin connections, settings and near-hand/menu/background rendering.

## 0.2.1 — 2026-10-08

- Retained the displayed frame while seeking and corrected timeline targets jumping back before completion.
- Added recent-playback source-frame previews, poster fallback, bounded preview caches and paged history.
- Added controller/hand visual models and improved input/profile handling.
- Added separate QUEST/PICO and experimental standard OpenXR exports while retaining Quest 2 compatibility.

## 0.2 — 2026-10-07

- Upgraded SMB2/3 compatibility, encryption and direct share/subfolder access without enabling SMB1.
- Added global display-quality presets and live sharpness for videos/photos.
- Reorganized settings and added real restart/exit controls.
- Improved PICO panel/input integration and controller fallbacks, keeping accounts/media links compatible.

## 0.1.0 — 2026-10-07

- Initial standalone Android VR/MR video/photo test release.
- Added flat/180°/360° and stereo viewing, supported person-matting passthrough and depth-based 2D-to-3D rendering.
- Provided local/LAN/media-library access, audio tracks, subtitles and controller-ray/hand interaction.
- Supplied separate Quest/PICO builds with multilingual UI and dependency notices.
