# Input and viewing controls

## Playback and streaming

The headset volume stays within 0–100%. Set the current video to 0.2–5× and enable Quiet sound boost separately. Both settings follow the video. Boosting quiet dialogue can also amplify background noise.

The PC keyboard remembers the Windows or Mac layout for each host. Swap the trigger and A/X assignments for left and right mouse clicks. Disconnect to keep a Sunshine session available, or confirm that it should end. The application list also offers an end-session command.

On YVR, Sharp VR video is experimental and off by default. It uses composition layers for 180°, 360° and fisheye playback. Use the vertical flip option if needed. The regular rendering path remains available if the runtime rejects the layer.

## PC controls and hand pointing

During PC streaming, lock hand input to avoid unintended clicks. Drag the floating keyboard into reach and use its arrows, F1–F12 and Ctrl, Alt, Win or Shift keys for repeated shortcuts. Compatible headsets can switch between system and built-in Chinese input. The control and settings pages share the footer for time, battery, scene and passthrough controls.

With eye tracking off, PICO Space Pro prefers the system hand ray between the thumb and index finger. On PICO 4 series and other compatible headsets, wrist orientation helps steer the pointer.

Quest simplified-Chinese input is opt-in and offline. Its compact pinyin keyboard uses the fixed rime-pinyin-simp dictionary retained in third_party/pinyin_simp, plus the explicit project vocabulary in app/godot/input/pinyin_overrides.json. No user typing, learned dictionary, account or history is distributed. Candidate data and little-endian offsets are reproducible with `python tools/Build-ChineseLexicon.py --check`; source AUTHORS, Apache-2.0 LICENSE and modification notices are retained. This is app input UI, not an Android system IME. Address bars use the system keyboard; compatible webpage fields and app naming/search/configuration inputs use the optional keyboard. PICO and OpenXR keep their existing input routes.

Video aspect settings adjust one eye's displayed ratio for supported flat/curved videos and save per video. Cinema curvature is stored separately from ordinary screen curvature and follows a matching bent border. Video and photo 3D position are separately global, not per-file overrides. Photo distance spans0.1–50m, size5–3000%, with separately remembered edge feathering including hard edges. These ranges are controls, not a guarantee of comfort or rendering quality at every extreme/device.

Controller seek steps are shared between hands and configurable; ray/trigger selection remains authoritative. Media-server playback-report intervals are independent of privacy permission, which still decides whether reporting is allowed. Returning to a supported server library refreshes resume state rather than assuming the old list snapshot is current.

听译／朗读关闭时可配置偏好，启动仍遵循资源、来源与互斥条件。音频提前处理和当前／后续字幕句数分别显示；配置与反馈改进不改变识别、翻译或朗读核心引擎。视频与照片的立体位置分别全局保存，影院曲面不覆盖普通曲面。

0.16.8 adds round-based video shuffle and grip-plus-stick radial photo/video distance adjustment relative to the headset, preserving explicit content rotation. Eligible flat DLNA casts can apply default 3D at format/first-frame readiness even if duration or seekability metadata is missing; native stereo, partial-source and manual-choice boundaries remain.

0.17.0 remembers playback speed globally and applies last/fixed format preferences to external video opens. Hovering the lower-left flat-video corner reveals bidirectional rotation; release snaps to 90 degrees, other corners still resize. Cinema corners resize within limits. Public Git retains beach integration without its separately supplied scenery assets.

## 0.17.2 photos and curvature

Photo autoplay uses3–30seconds(default5), starting when the final current image is presented rather than waiting for neighbour conversion. Continuous rotation/90-degree snapping and upright/ground layouts complement continuous video/photo curvature. Eligible ordinary videos with a panorama-image background offer horizontal, vertical and spherical curves; cinema configuration stays independent. Browser Back and playback-control dismissal remain separate.

## 0.17.3 application actions

Footer restart/quit use a second confirmation and show session usage; action icons remain visible at oblique viewing angles. Audio/subtitle restore work is skipped per frame when its inputs are unchanged, preserving mandatory recovery on source/track changes. Menu-layer viewports retire on XR session stop. These controls and source checks are not a new device performance guarantee.

## 0.17.4 editing lock and status

Persistent screen/edit_locked defaults off, links the flat-video corner and screen-menu controls, and applies to free/cinema/beach flat screens, independently of control-bar spatial locking or saved recenter settings. It blocks user geometry edits while allowing explicit rescue recenter, playback/seek/volume/subtitles/depth strength; photos, immersive projections, browser/PiP own operations are outside its scope. Feedback/haptics are rate-limited. Passive playback status can be hidden globally without suppressing actionable errors/confirmations. Browser floating/projected controls reuse the compact global footer.

## 0.17.5 viewing-hand and photo defaults

Viewing-hand lock is session-only with guarded recovery and separate gesture ownership; it is distinct from persistent screen/edit_locked. Locking can close conflicting submenus without lifting unrelated locks. Photos independently select a fixed default or last playback mode, with format/native-result gates preserved. Video settings add an explicit180-degree preset. PICO projected controls/direct USB fallback and capability-gated QIYU passthrough do not establish every device/provider behavior.

## 0.17.9 video controls

HDR to SDR can be enabled or disabled globally. The initial setting is Off on Meta and On on other runtimes. Supported immersive stereo video also offers a manual focus distance in the stereo viewing panel. For flat video and the beach screen, hold Grip and move the stick horizontally to resize the screen.

## Stereo focus, captions and photo grading in 0.17.11

Supported immersive stereo video offers automatic focus. Captions can stay fixed or follow the view with a movement threshold. Photo color settings can be saved for individual images and follow the per-file settings privacy preference.

## External controls in 0.18.2

External keyboards and gamepads can map actions to standard controller controls in Settings > Controls. Head aiming provides a cursor without tracked controllers. QIYU controller bindings and floorless OpenXR standing height are supported; availability depends on the runtime.

## Picture controls

Picture quality mode adds 0-200% sharpening (50% default), denoising levels and FSR 1 super resolution for compatible video, including supported hardware and software decoding. It is offered on every runtime; the current playback path determines availability. Gamma and saturation controls unlock when the mode is on. Super resolution has its own level and depends on the source and display size. This does not guarantee recovery of source detail or support in every 3D/Alpha mode.

Eye-buffer render scales now include x1.33 and x1.5 across headsets. Higher scales cost GPU time. Native compositor edge stretching for real-time 2D-to-3D is enabled by default on Adreno 7xx and newer; older GPUs retain the shader path. Paused video redraws after picture-setting or view-direction changes.

Compatible fisheye and AI person passthrough paths support picture controls, including retained backgrounds and separately placed people. Compatible real-time 2D-to-3D paths now support picture controls, including 4K; memory-saving AI person passthrough paths retain restrictions. Denoising and super resolution increase GPU load. Imported scenes choose an initial screen position without enabling pinning; users control pinning explicitly.

## Per-video picture controls in 0.18.5

The picture-controls popup combines quality mode, sharpness, Super Resolution, denoising and color. As of 0.18.8, the Settings entry opens the same current-video panel as the control bar and is unavailable without a video. New videos start from factory values or the optional reuse-last-picture setting; player-wide picture defaults are no longer used. Browser picture settings remain independent. Saved per-video adjustments take priority when reopening a video and can be cleared in the popup footer; saving follows the per-file privacy preference. Optional Reuse Last Picture Settings applies only to videos without their own adjustments and as of 0.18.10 also survives app restarts. Super Resolution respects the output-size cap, and the information page shows the processed size. Panorama direction supports one-degree steps, saved independently for global and photo backgrounds.

## Photo 3D and previews in 0.18.6

Photo 3D offers Fast then fine (default), Best quality and Fastest; an existing fine result is reused first. Runtime stereo generation and EXIF orientation handling are faster. Local, SMB and DLNA preview prefetching reuses artwork/caches, pauses under frame-time pressure and retries after recovery. Video 3D can wait for its own depth map for up to 80 ms, stop waiting on slower devices and adjust audio delay to the measured wait. Picture enhancement adds GPU load; source/build checks do not establish headset frame rate, depth refresh rate or visual acceptance.

## 0.18.7 viewing changes

Steady Edges is enabled by default for Stretch Edges in real-time video 3D; it fits depth contours to the picture with slightly softer local depth. Photo gap filling and edge stretching support separate processing of magazine pages. Portrait positions and sizes can be retained separately for cinema, beach and ordinary backgrounds. These source changes do not establish device frame rate or visual acceptance. The withdrawn hard-subtitle protection feature remains hidden and disabled.

## 0.18.8 viewing and library changes

The library folder tree navigates deep paths without changing account binding. Recent items and favorites identify their source account. The image toolbar again offers puzzles. VR cutout subjects are no longer occluded by imported-scene objects in that display mode. PICO USB failure panels offer direct open where supported. QIYU applies display brightness correction to video, photos, browser pages and AirPlay; this runtime-specific correction is not applied to every headset.

## 0.18.8.1 safeguards

A held controller retains priority over nearby optical hand tracking. VR Alpha cutout subjects appear in front of imported-scene blended materials such as glass and foliage in that display mode. Quark cloud startup, seek recovery and image reads address recent regressions; direct opens can recover their location without first browsing the folder, with extra time possible for a first open in a deep path. A bare 3D in a webpage video title no longer determines stereo packing. These fixes do not establish universal provider or headset acceptance.

## 0.18.9 depth controls

Flat frame edges is off by default and eases left/right video or webpage depth toward the screen plane only in Stretch edges mode. It does not affect photos and is separate from the withdrawn hard-subtitle protection, which remains disabled. Faster baked-in black-bar detection reduces bars entering depth estimation. Source/host tests do not establish headset frame rate or visual acceptance.

## 0.18.10 stereo controls and recovery

3D Position is now 3D Convergence; Foreground Scale controls nearer depth. Video, web and global settings provide both. Holding and dragging the video/web strength, convergence or foreground slider temporarily hides its menu. The previous picture settings can survive restarts, with icons separating saved-per-file from carried values. Boosted playback restores system volume when it ends and can attempt recovery on the next launch after an interrupted exit. Feature availability follows the current video and runtime.

## 0.18.11 preview and interaction changes

New library previews can crop to fill (default) or preserve the whole picture. Grip briefly reveals a playback pointer for moving/corner-resizing the screen, then fades when idle. Panel edges, selections, thumbnail rounding and text adapt to the current palette. Render-path, 120 Hz recovery and zero-parallax control redraw changes preserve the release's stated device scope; QIYU A091 decoder behavior still requires the recorded retest.

## 0.19.4 controls and layered fill

Controller settings start with an activity, then a left/right controller button and an individual/combo layer. Existing custom bindings keep their storage format; roaming and decoration pages show fixed controls. Selecting an action replaces that button's prior action, with confirmation when another video context would also lose a binding.

Video and photo conversion offer Layered fill alongside Stretch edges. Video playback controls reach 250%, with the same boost-slider space. Video/web Flat frame edges now works in both modes and defaults on for new settings; saved choices are retained. Shot-based video/web depth stabilization reduces drift in still areas. QIYU alone exposes an off-by-default Shadow Lift switch under Display > Rendering and Performance; other runtimes retain their brightness path. Host checks do not establish visual quality, comfort or frame rate on every device.

## 0.19.6 VR video Space lock

Space lock is off by default and available in VR screen settings or an unassigned controller shortcut. It holds the viewing sphere at its anchor rather than following head translation, using whole-image parallax at a fixed radius. Position, zoom and focus adjustments are suspended with their saved values retained; locked controls show a lock icon and interaction feedback. Recentering or changing the video establishes a new anchor. Quest 3 observations do not certify every runtime.

## 0.19.7 PICO recoverable native-hand trial

The experimental entry is off by default, is offered only in a PICO build on Android 16, and applies for one launch after a confirming restart. Requests expire after two minutes; a trial without a valid selection in 20 focused seconds restarts to the default joint recognizer. PICO relaunch uses a separate process after the old one exits. PICO float pinches use 0.8/0.25 hysteresis; joint-recognizer release/repress debounce is 250 ms. Later launches use the default path. PICO controller/hand manifest entries are retained for all PICO launches by the release decision. This is a recoverable experiment, not a claim that PICO hand interaction is fixed, and it does not add eye-tracked pointing. See [source correspondence](source-snapshots/0.19.7.json) for mixed-generation APKs.

## 0.19.8 input and viewing

An external mouse controls a head-origin right-hand pointer; it stays within 48° of view. Defaults are left click = trigger, right click = grip, wheel = right-stick up/down (150 ms per notch); buttons can be remapped and a physical right controller takes back control. Bare-hand input also works for book pages/menus, disc menus and passthrough-window drawing.

PICO Space Pro (PICO Android 16 / OS 6) now requests eye-gaze and hand-interaction support on launch. With permission, gaze aims and PICO system trigger_click pinches select; hand motion while holding drags after a 3 cm dead zone. If gaze permission is declined, hand rays remain available; other PICO models retain their existing path. The earlier experimental restart toggle is hidden on Space Pro. This supersedes the 0.19.7 trial behavior above on Space Pro only and is not an all-PICO hand-tracking fix or device acceptance claim.

Wizard’s Attic Floating seat spans 0–60 cm, shared between styles. Cinema recentering/large tracking jumps return seated viewing to the seat; its free-move button returns to the previous seat. Beach tracking jumps restore the prior position and free movement can return to the prior viewing spot.

## 0.19.9 recovery and input refinements

Space Pro gaze smoothing acts in head coordinates for small movements and follows large changes immediately; it remains scoped to that device path. Newly saved USB Recents/Favorites entries carry drive identity for reconnection when the original drive is authorized. Older stale entries can return to Local files for reopening. Local rename failures preserve library visibility. Legacy 3GP/RMVB/RM/F4V/ASF detection does not guarantee every codec variant. Screen mood-light colors are smoothed in standard and 2D-to-3D playback; local diagnostic note entry is more responsive while remote upload stays disabled in public source.

## 0.19.10 video, controls and recovery

Optional video 2D-to-3D full 4K raises the native per-eye pair cap from 2560×2160 to 3840×2160 while retaining source aspect ratio. It is off by default, applies to the next prepared frame and may exceed interpolation or GPU limits. Playback settings show it for sources wider than 2560. Turned screens use world-horizontal disparity; the eye-buffer path supports arbitrary angles/mirroring, while native Stretch/Layered fill pairs use the closest quarter turn. PICO 4 90° Stretch verification is not a guarantee for all angles, modes and devices.

Immersive grip+stick position and alignment/depth groups can swap hands as a whole; the other hand swaps automatically and a displaced stick must return to center first. This is not independent four-direction remapping. Flat videos/photos also remember horizontal/vertical flips and reset; horizontal flip can be assigned to a shortcut. Keep background during passthrough is shared by video/photo display settings.

Multichannel playback is downmixed to stereo; recorded source audio is stereo too. Remote seek stalls with insufficient cached data retry once at the target using a new connection, then report a read stall; local/cached output failures retain their own messages. System-initiated closes are not treated as crashes, and saving crash copies to Download is an independent, default-on preference. Process-log content in that copy is capped at 256 KiB; switching it off does not disable all diagnostics. Public source still disables remote log upload.

PICO OS 5 (Android 10–14) outside-keyboard dismissal calibrates against a tracking-client library already supplied by the device, through the project JNI adapter in native/pico-input. No vendor library, calibration file or private evidence is distributed. PICO 4 was verified; OS 6 uses the B-button hint and other devices retain stated limits. PICO automatic scene render resolution follows load; first-entry shader preparation and per-eye render-scale readouts do not establish full-device performance acceptance.

## 0.19.11 interaction and platform scope

Settings → Display provides a global adjustment-guides switch. Gaze/mouse/head-pointing dots are hidden on video/photos with the menu closed and on book pages; controller rays retain their separate behavior. Menu tooltips remain readable while head-origin pointers move onto the text, with a short grace interval after leaving. Favorites/Recents cards open from their body and group secondary actions at the upper right. Screen-lock/rotation targets are smaller and respond during playback when controls/rays are visible. Immersive Grip adjustment no longer reveals hidden controllers/rays.

Refresh-rate choices respect the headset maximum. At its highest supported option, unmatched ordinary video frame rates use that maximum (for example 60 fps at up to 90 Hz on Space Pro); 24 fps → 72 Hz and separate AI-processing caps still apply. PICO controller activity suspends bare-hand gestures and putting controllers down restores them.

The stereo AI passthrough compatibility route is restricted to Space Pro (swan) on system build 20261204022939 or newer. Other devices/older systems retain their existing route; this is not a claim of verified 8K stereo performance. In 0.19.11, Dream Pro's experimental sharp-display and dependent camera passthrough were disabled. They return for compatible runtimes in 0.19.12; see the current scope below.

Diagnostics include this launch's casting commands, connection/disconnection and frame-count history. This additional Casting section excludes addresses, titles, pairing codes, IPs and device names; that statement does not describe every other diagnostic section. Public-source remote log upload remains disabled.

## 0.19.12 VR700 display and viewing

Sharp Display is default-on for QIYU Dream Pro/MIX with a recognized compatible VR700 SXR runtime, with an optional switch in Settings → Display → Rendering and performance; switching takes effect after restart. It hands the whole app frame to SXR and enables its dependent passthrough path. This does not enable an OpenXR composition layer on unrelated runtimes. Runtime recognition uses loaded SXR contents and the active runtime rather than a fixed package name; no vendor binary/SDK is distributed. OpenXR builds request camera permission for this path. Failure recovery and the existing fallback remain.

MIX A081/A091 try the runtime's color camera and fall back to monochrome; the color/runtime-package fixes awaited headset verification in 0.19.12; see the 0.19.13 status below. Dream Pro keeps its own camera behavior. The 0.19.12 browser/cloud-web-sign-in rendering fix is included. Do not treat these statements as compatibility acceptance for every community runtime.

Playback settings expose the five existing play modes directly. Flat-video composition-layer text captions are sharper at unchanged apparent size. Gaze/mouse/head pointers share a smaller translucent white dot. Space Pro's transient-jump filter activates only after repeated detected brief jumps; unaffected input retains its previous path. Remote/disc diagnostics distinguish confirmed missing MP4 index data and expose disc-check/frame-path details; uncertain files retain their original error. Rapid processing changes wait for bridge capacity, wake-time gaps do not cause immediate false frame timeouts, and the playback full-4K switch now takes effect.

## 0.19.13 playback, hands and passthrough

Composition-layer hardware decoding uses decoder frame dropping while allowing slightly late decoded frames to display. Eye-buffer/software decoding retain their previous policy. Quest 2 high-frame-rate HEVC tests do not establish Space Pro 8K60 AV1 acceptance; some audio/video lateness is a tradeoff. Mac AirPlay senders are offered 1920×1080 to avoid unsupported HEVC negotiation, while phone limits stay unchanged. If the sender reads dimensions before identifying itself, restarting mirroring may be necessary. Real-Mac acceptance and HEVC/4K receiving are not established by local checks.

Eye-pointing hand locks require sustained gaze on the lock button during the hold, with open joint data excluded. While locked, two pinches or a short hold can reveal the unlock marker without raising the hand, followed by a fresh gaze-and-hold on it. Space Pro spike filtering retains the pre-spike direction/origin and handles the short interval after a deliberate eye movement; unchanged input stays on its previous path. On newer Space Pro systems, the confirmed normal-video eye-buffer route remains; only the PiP + AI-passthrough fallback protection changes. This does not make the unconfirmed faster route the default.

QIYU Sharp Display now permits sharpening, denoising, upscaling and monochrome film processing; interpolation and Anime4K still need a compatible composition layer. Two consecutive early-launch crashes are required before automatically disabling Sharp Display, with crash logs preserved. MIX color fallback handles missing calibration and returns to monochrome when needed; color output has been reported, but image scale/projection is still being investigated. Runtime/device-specific limitations continue to apply.

## 0.19.14 viewing and diagnostics

Photo settings are grouped by function, with Upright photo under Picture and magazine depth/3D-off touch areas separated. Attic first-entry shader preparation draws the first page of all three books. Imported-scene warmup now restores original display layers while preserving other temporary layers, and thumbnail capture removes its own layer; re-entering a previously affected scene restores visibility without deleting it.

Open/reprocess admission counts only non-invalidated sessions and records fixed rejection reasons. Network fallback parsing avoids the reported Space Pro crash path, with headset retesting pending. Storage, DLNA SOAP error code, scene visibility and provider error diagnostics are expanded without publishing private captures or account data. MIX passthrough adjusts scale/color/brightness and records camera exposure; model/runtime-specific visual acceptance remains separate.

## 0.19.15 eyes, space lock and photos

Space Pro Gestures / Eyes offers Show eye dot, off by default; held pinches still show a dot. A white disc/dot beneath grip-movable menus lets either hand pinch and drag, using the pinch-time gaze. The 0.19.16 controls below extend this behavior to browser windows and distance adjustment. Clock/battery panels require a pinch under eye control; other pointing modes keep hover behavior. Palm-swipe book turning is disabled for eye control, and hidden wands no longer show their tip effects.

Eye selection can use recent gaze around finger-closing onset with bounded history/lookback; a premature pinch may select the previous target. Menu-only button assistance is constrained to the owning panel and does not reach through popups or snap web contents. Small-button smoothing is scoped separately from sliders/large surfaces; the drawn pointer is not moved onto a button center. Space Pro user-worn testing covered an earlier build; later two-hand handle, clock, page-turn and page-dot refinements are not the same acceptance claim.

VR playback Screen settings add Lock distance 0.3–3 m (default 1 m); shorter values increase space-lock sensitivity to head movement. AI-passthrough VR space-lock/manual-stereo-focus handling is corrected. Single-layout 180/fisheye/360 photos hide hands/controllers/rays until menus or magnifier are open; flat/other layouts keep their scope. Panorama focus in Photo wall/Memory fragments immediately hides other thumbnails during transition/loading, and side previews hide their row. Hardware-to-software decoder transitions discard stale failed frames rather than aborting the whole session. Source/local checks do not establish every headset's visual or timing acceptance.

## 0.19.16 pinch, drag and rotation

With eye control on Space Pro, pinch and move a hand forward or back to adjust flat-screen distance or immersive depth. Pinch the white handle to move a panel or change its distance. Two hands can scale the video. Hand tracking, head pointing and mouse input can also use the handle on movable panels and floating web windows. The browser handle disappears when gestures are locked. Gaze, head and mouse tooltips wait briefly and leave covered buttons clickable.

Grip-based wrist rotation is opt-in for flat 2D videos and photos. Stereo content stays upright. The standalone library opens 2 m away unless a distance was saved.

## 0.19.18 stereo subtitles, mouse controls and picture-in-picture

Use both eyes, the left eye or the right eye for subtitles in 3D video. Flat 3D screens also let you adjust the apparent distance between the picture and the subtitles. Text styles include high-contrast outlines and an optional translucent black background. Check a style against both preview backgrounds before choosing it.

Compatible PICO headsets can receive Bluetooth mouse input through OpenXR. The default left and right buttons act as Trigger and Grip. Hold the right button to move a panel or flat screen, then turn the wheel while dragging to change its distance. Both a mouse and head pointing can use the white drag handle below a panel.

To crop a still image in picture-in-picture, drag any edge with the trigger or a pinch. The crop retains at least 20% of the original width and 20% of the original height. Screenshots and recordings follow the visible crop. Select **Restore full image** to show the original again.

## Frame and rotation shortcuts

Screenshot, previous frame and next frame combinations are unassigned by default for flat and immersive videos. The minimum timed skip is one second. One- and two-second skips use precise seeking automatically. Flat photos and comics also support separate clockwise and counterclockwise 90° rotation shortcuts.
