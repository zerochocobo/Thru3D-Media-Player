# Temporary immersive-video passthrough

0.16.3 can suspend an eligible immersive-video presentation into a small paused stereo globe while the environment is visible. The exit control follows the head; short transitions restore the original view and previous play/pause state. The original media projection and saved preferences are preserved. Unsupported presentation states fail or return through the existing path rather than inventing a captured frame. It is not live background playback, a permanent spatial anchor or a new video format.

沉浸视频临时透视仅使用本次会话的暂停双眼预览；随头退出后恢复原视图和播放状态，不更改片源投影／保存设置，不代表持续后台播放或任意组合均兼容。

From0.16.7 the paused globe samples a single source eye for both eyes, reducing conflicting stereo cues in the miniature preview. Original stereo playback is restored on exit. 从0.16.7起，临时球体为双眼显示同一源眼画面，退出后恢复原立体播放；此前双眼预览描述仅对应历史实现。

## 0.19.5 window passthrough

Hover over Temporary passthrough to select global or window mode. In window mode, click to draw a frame, click again to close it, or use Redraw to replace the remembered frame. B cancels drawing. The frame has a minimum angular size and stays at its chosen position rather than following the gaze. It is available in compatible video, library, browser and image modes; video may continue playing. Portrait passthrough is mutually exclusive. Compositor-layer video masking requires the runtime's alpha-blend extension: unsupported runtimes may leave the video visible inside the frame. This source does not establish Quest 2 or PICO acceptance.

## 0.19.6 ChromaKey

The playback mode menu groups Alpha and ChromaKey under Native passthrough. They are mutually exclusive, and selecting the active mode again turns it off. Alpha still requires a compatible source mask/projection. ChromaKey removes green or blue backgrounds and opens a side panel with tolerance, edge smoothing and spill suppression; choices follow per-file memory. The implementation includes Godot and compositor-layer paths, source shaders and synthetic pixel tests. AI photo portrait passthrough also supports compatible VR180, fisheye, 360° and side-by-side/top-bottom photos. Runtime/device capabilities still determine availability.
