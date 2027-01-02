package org.vrpassthroughplayer.plugin

import android.content.Context
import java.nio.ByteBuffer

/** Source-frame build only. GL methods run in an actual Godot draw callback.
 * The native worker shares its context and owns all MPV render calls; control
 * methods enqueue work for a separate ordinary-client thread.
 */
internal object MpvSourceNative {
    @JvmStatic external fun captureOwner(handle: Long): Long
    @JvmStatic external fun setPrivacy(enabled: Boolean)
    /** QIYU VR700 runtime: acquire waits on the GPU for a flushed producer fence (mpv_source.cpp). */
    @JvmStatic external fun setAcquireWait(enabled: Boolean)
    /** Compositor cadence for layer releases; false without the MPV vsync patch. */
    @JvmStatic external fun setVsync(displayNs: Long, periodNs: Long, latchLeadNs: Long): Boolean
    private val loaded = try { System.loadLibrary("quest_mpv"); true } catch (_: UnsatisfiedLinkError) { false }
    fun supported() = loaded && available()
    @JvmStatic private external fun available(): Boolean
    /** Starts paused; the caller must apply focus policy before setPlaying(true). */
    /** layerSurface: decode straight into a compositor layer swapchain (VideoLayerNative); frames then
     * carry only their identity (color_target "layer"). MVC has an explicit software Surface route;
     * unsupported ordinary software/rotated/Profile 5 sources report layer_compatible=false.
     * maxWidth > 0 scales the decoded color down to that width (aspect kept); 0 keeps the source size.
     * audioFiles: location/title pairs added as unselected audio tracks once the video loads.
     * requiredPrimaryAudio: the sole external track belongs to split A/V; select it by default.
     * tsMvc: probeTsMvc confirmed a two-view transport stream; requires softwareLayer.
     * frameSequential: FrameSequentialPreflight's frame grid for a file whose frames alternate eyes
     * (requires softwareLayer); the source then delivers full side by side. Empty for every other file.
     * detectFrameSequential: an ordinary open of a local file may read a few packets on a side thread
     * and report "al"/"ar" as the frames' stereo_mode when the file tags itself frame-sequential. */
    @JvmStatic external fun create(context: Context, localPath: String, startMs: Int, hardware: Boolean, audio: Boolean,
                                   maxWidth: Int = 0, audioFiles: Array<String> = emptyArray(),
                                   subtitleFiles: Array<String> = emptyArray(), exactStart: Boolean = true,
                                   layerSurface: android.view.Surface? = null, softwareLayer: Boolean = false,
                                   layerWidth: Int = 4096, layerHeight: Int = 4096, isoInput: Boolean = false,
                                   tlsCaFile: String = MpvTlsTrust.prepare(context),
                                   networkInterleaveCompat: Boolean = false, isoPlaylist: Int = -1,
                                   networkCacheMiB: Int = 256, requiredPrimaryAudio: Boolean = false, liveMirror: Boolean = false,
                                   tsMvc: Boolean = false, frameSequential: String = "",
                                   detectFrameSequential: Boolean = false,
                                   proxyUrl: String = NetworkProxy.playback.proxyUrlFor(localPath),
                                   /** Time the sound without playing it: the headset's output takes none. */
                                   silent: Boolean = false,
                                   /** InsvNative film of this file, and its panorama's width in the eye buffers' path. */
                                   insv: Long = 0L, insvWidth: Int = 0): Long
    /** ISO header/title preflight on the source worker. playlist -1 selects the longest title.
     * JSON: width, height, duration_us, mvc, playlist (selected) and the selectable titles. */
    @JvmStatic external fun beginDiscProbe(): Long
    /** Cancel a pending/running probe without waiting on its source worker. Idempotent. */
    @JvmStatic external fun closeDiscProbe(handle: Long)
    @JvmStatic external fun probeDisc(handle: Long, path: String, playlist: Int): String
    /** MKV headers only, bounded to 8 MiB; same cancellation token/lease as ISO preflight. */
    @JvmStatic external fun probeMkvMvc(handle: Long, path: String, tlsCaFile: String, proxyUrl: String): String
    /** Transport stream (.mts/.m2ts/.ts): a bounded read of the leading bytes, ended at an ordinary
     * stream's program map. Only a stream carrying both MVC views is opened further, to decode one
     * stereo picture. JSON: mvc, present, width, height, header_bytes, reason. */
    @JvmStatic external fun probeTsMvc(handle: Long, path: String, tlsCaFile: String, proxyUrl: String): String
    /** A file asked to play as frame-sequential 3D: its frame grid (first presentation time, exact
     * frame rate) and the eye order it states. Reads the header and about 40 pictures. JSON: usable,
     * tagged, tag, first, width, height, fps_num, fps_den, start_us, frames, read_bytes, codec, reason. */
    @JvmStatic external fun probeFrameSequential(handle: Long, path: String, tlsCaFile: String, proxyUrl: String): String
    /** The playing HDMV menu session (isoPlaylist -2): navigation state JSON, {"active":false} without one. */
    @JvmStatic external fun discMenuState(): String
    /** Occupied premultiplied RGBA of the menu's button plane at [version]; rect gets x, y, w, h, plane w, plane h. */
    @JvmStatic external fun discMenuOverlay(version: Long, rect: IntArray): ByteArray
    /** 0 point / 1 activate at plane x,y; 2..5 arrows, 6 enter, 7 top menu, 8 popup. Negative when no session. */
    @JvmStatic external fun discMenuInput(kind: Int, x: Int, y: Int): Int
    /** Empty string when no completed image is available. Never waits for the GPU. */
    @JvmStatic external fun acquire(handle: Long): String
    /** Insert consumer-context fence after its last copy/draw; rejects double release. */
    @JvmStatic external fun release(handle: Long, producerToken: Long): Boolean
    @JvmStatic external fun setPlaying(handle: Long, playing: Boolean)
    /** Shows a paused source's next frame without a seek. False while it plays, seeks or is at its end. */
    @JvmStatic external fun stepFrame(handle: Long): Boolean
    /** Plays the paused layer source backwards from [positionMs], -1 the picture on show (command 1), pauses or goes on
     * doing so (2), or goes on from another position (3). An ordinary seek or play ends it. [view]: where to read the film
     * from meanwhile (1), empty for the address it was opened with. */
    @JvmStatic external fun reverse(handle: Long, command: Int, positionMs: Long, playing: Boolean, view: String = ""): Boolean
    /** See reverse_player.h: phase, position ms, pictures shown, ms late, width, height, milli-fps, fault, ms to the first
     * picture, 1 while this source can be played backwards. */
    @JvmStatic external fun reverseState(handle: Long): IntArray?
    /** Positive playback rate; media timestamps and subtitle timing remain in source time. */
    @JvmStatic external fun setSpeed(handle: Long, speed: Double): Boolean
    /** 0 restores the source's ordinary cache horizon; positive values are media seconds. */
    @JvmStatic external fun setListeningCache(handle: Long, seconds: Double): Boolean
    /** While held the source reads nothing ahead of what playback needs; a paused one stops reading. */
    @JvmStatic external fun setReadHold(handle: Long, hold: Boolean): Boolean
    /** Coalesced control request. -1 auto, 0 disabled, or an actual track-list id; volume 0..100. */
    @JvmStatic external fun setAudio(handle: Long, trackId: Int, volume: Double, muted: Boolean): Boolean
    /** One serial covers both controls. Step -100..100 maps to a linear gain of 0.2..5. */
    @JvmStatic external fun setFileAudio(handle: Long, step: Int, enhanced: Boolean): Long
    @JvmStatic external fun setSurround(handle: Long, place: String, folder: String): Long
    /** The rotation that takes a direction beside the picture, or beside the scene the music plays in, to the
     * same direction beside the viewer's head. Read by the sound callback; cheap enough for every frame. */
    @JvmStatic external fun setSoundTurn(music: Boolean, x: Float, y: Float, z: Float, w: Float)
    /** Whose ears all surround sound is made for: 0 ordinary ones, from 1 those of the people the player carries.
     * Not on the main thread: the first use of a person's takes a moment to work out. */
    @JvmStatic external fun setSoundEars(whose: Int)
    /** A knock from each of 24 directions as someone's ears hear it, one after the other from straight ahead on to
     * the right: stereo, 16 bits, 48000 frames a second. As slow. */
    @JvmStatic external fun soundEarsKnocks(whose: Int): ByteArray?
    /** Independent temporary multiplier; never changes the selected track or saved volume. */
    @JvmStatic external fun setNarrationGain(handle: Long, gain: Double): Boolean
    /** 0 rejected; positive coalesced command serial. -1 auto, 0 off, actual subtitle id. */
    @JvmStatic external fun setSubtitle(handle: Long, trackId: Int): Long
    /** Optional text-only second slot; one command applies its track and independent delay. */
    @JvmStatic external fun setSecondarySubtitle(handle: Long, trackId: Int, seconds: Double): Long
    /** Optional unselected subtitle, queued on MPV's control thread. Failure never stops video. */
    @JvmStatic external fun addSubtitleFile(handle: Long, location: String, title: String, replaceTrackId: Int = 0): Long
    /** Deferred unselected cloud companions; queued once after the first video frame. */
    @JvmStatic external fun addCompanions(handle: Long, audioFiles: Array<String>, subtitleFiles: Array<String>): Boolean
    @JvmStatic external fun subtitleFileStatus(handle: Long, request: Long): String
    /** Width / height of one eye's picture in a full-size 3D film, for captions that come as pictures; 0 for any other film. */
    @JvmStatic external fun setSubtitlePicture(handle: Long, eyeShape: Double): Boolean
    /** Positive seconds delay captions; shares the subtitle command fence. */
    @JvmStatic external fun setSubtitleDelay(handle: Long, seconds: Double): Long
    /** Positive seconds play the audio later: Alpha plan B holds layer frames until their masks. */
    @JvmStatic external fun setAudioDelay(handle: Long, seconds: Double): Boolean
    /** Plain text in a separate UI layer; empty when no newer snapshot is available. */
    @JvmStatic external fun subtitleStatus(handle: Long, afterSequence: Long): String
    /** Cropped premultiplied RGBA for this exact bitmap version, empty if superseded. */
    @JvmStatic external fun subtitleBitmap(handle: Long, version: Long): ByteArray
    @JvmStatic external fun subtitleBitmapTinted(handle: Long, version: Long, rgb: Int): ByteArray
    @JvmStatic external fun subtitleBitmapStyled(handle: Long, version: Long, rgb: Int, opacity: Float): ByteArray
    /** forwardKeyframe: a speed-mode skip forward lands on the first keyframe at or after the target, not before it. */
    @JvmStatic external fun seek(handle: Long, positionMs: Long, exact: Boolean = true, forwardKeyframe: Boolean = false): Boolean
    /** Present at most fps source frames per second (0 = all), chosen by scheduled display time before rendering. */
    @JvmStatic external fun setFrameCap(handle: Long, fps: Int)
    /** Frames are acquired in order (at most two behind) instead of only the newest. */
    @JvmStatic external fun setOrdered(handle: Long, enabled: Boolean)
    /** Bytes the relay has received for this source so far: before the first picture they show the wait is for the network. */
    @JvmStatic external fun setReceived(handle: Long, bytes: Long)
    /** Direct mode: publish MediaCodec images; Profile 5 always retains converted SDR RGBA. */
    @JvmStatic external fun setDirect(handle: Long, enabled: Boolean)
    /** Direct mode falls back to MPV's scaled RGBA for frames the output width cap would shrink (LayerAlphaPolicy.outputSize). */
    @JvmStatic external fun setDirectKeepsCap(handle: Long, enabled: Boolean)
    /** Re-render a retained paused frame; its original frame ID/PTS/epoch remain unchanged. */
    @JvmStatic external fun requestFrame(handle: Long)
    /** Paused portrait redraw: decoder AImages cannot be exported twice; render an owned texture. */
    @JvmStatic external fun requestTextureFrame(handle: Long)
    /** Debug calibration only: 24 sparse RGBA samples, no full source readback. */
    @JvmStatic external fun readFrameCode(handle: Long, producerToken: Long, output: ByteBuffer)
    /** position_seconds is a playback clock observation, never a source-frame PTS. */
    @JvmStatic external fun status(handle: Long): String
    /** Cached playback metadata and transport fences; never locks renderer slots. */
    @JvmStatic external fun narrationStatus(handle: Long): String
    /** Diagnostics only, lock-free: which teardown step this source is waiting on and for how long. */
    @JvmStatic external fun closeWait(handle: Long): String
    /** Begin teardown but retain status/handle until close, so cleanup can be checked. */
    @JvmStatic external fun requestClose(handle: Long)
    /** Asynchronous. Repeat until true. abandon is only for a dead owner context. */
    @JvmStatic external fun close(handle: Long, abandon: Boolean): Boolean
}
