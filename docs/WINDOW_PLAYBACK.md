# Window playback on PICO Space Pro

The picture-in-picture menu can open the current video in a resizable Android activity. Existing numbered picture-in-picture views still run inside the immersive session. The extra action requires the PICO build, a Space Pro device and an eligible active decoder session.

1. Play a local file, a content URI, or a video from an SMB share.
2. Open the playback bar and select **Picture in picture → Window playback**. The theater pauses while the window starts. The OS controls window placement and whether other applications can stay visible.
3. Tap the picture to reveal the controls. Use play, pause, seek or mute. Tap **Back to theater** to close the window and return to the same item.

The window uses the existing Media3 dependency and a second Godot instance in a private process, with XR disabled. It plays a flat view of one source. Device codec support can differ from mpv. Immersive effects, stereo projection, subtitles, the playlist and AI matting stay in the theater. Playback pauses when Android stops the window. There is no overlay permission, system PiP request or always-on background service.

For SMB, the window borrows the current mpv session's loopback stream. The host keeps the lease and the SMB login. Closing or losing that session can interrupt playback. The child activity is not exported. Local paths, stream URLs, and titles must stay out of diagnostic reports.

## Verification

Run the Godot host scripts from the project root with the matching Godot executable:

```
godot --headless --xr-mode off --path app/godot --script res://tests/test_window_playback.gd
godot --headless --xr-mode off --path app/godot --script res://tests/test_video_pip.gd
godot --headless --xr-mode off --path app/godot --script res://tests/test_i18n.gd
```

On a PICO build, check both paused and playing handoffs, seek and return, repeated opens, app focus changes, unsupported video and SMB disconnect. Check that only one player is audible. Verify the action stays hidden while recording, when casting, on other builds and for unsupported sources. Check existing PiP slots and the add button independently. Record the app and OS versions with headset results.
