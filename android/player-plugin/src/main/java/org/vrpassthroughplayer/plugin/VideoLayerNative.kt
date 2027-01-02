package org.vrpassthroughplayer.plugin

import android.view.Surface

/** OpenXR video composition layers (native/xr-layer). Godot keeps the session and frame loop; a script
 * provider returns layerAddress(i) for layerCount() layers to Godot's frame end. */
internal object VideoLayerNative {
    private val loaded = try { System.loadLibrary("quest_video_layer"); true } catch (_: UnsatisfiedLinkError) { false }
    /** Resolves the swapchain functions; false when the runtime lacks Android-surface swapchains. */
    fun bindSession(instance: Long, session: Long, getProcAddr: Long, playSpace: Long) =
        loaded && runCatching { bind(instance, session, getProcAddr, playSpace) }.getOrDefault(false)
    @JvmStatic private external fun bind(instance: Long, session: Long, getProcAddr: Long, playSpace: Long): Boolean
    /** New producer; refuses replacement until the preceding decoder has released its Surface. */
    @JvmStatic external fun createSurface(width: Int, height: Int): Surface
    @JvmStatic external fun destroySurface()
    /** Array size of the next [createSurface]: 1 on YVR with its sphere layer on, otherwise 0. */
    @JvmStatic external fun setSurfaceArrayLayers(layers: Int)
    /** 28 floats per layer: see native/xr-layer/video_layer.cpp. Count 0 hides the video. */
    @JvmStatic external fun setLayers(count: Int, values: FloatArray): Boolean
    /** RGBA picture swapchain (2D->3D pairs, photos) on Godot's render thread: create, acquire,
     * fill (row slices or a GPU copy), then release (optionally mipmapped) before a layer shows it. */
    /** slot: 0 photos and 2D->3D pairs, 1 subtitles, 2 photo magnifier, 3 video PiP atlas, 4-7 the parts of
     * a photo larger than one picture ([PhotoDetail]). */
    @JvmStatic external fun createImage(slot: Int, width: Int, height: Int, levels: Int, isStatic: Boolean): Boolean
    /** Whether the runtime takes ETC2 pictures. */
    @JvmStatic external fun compressedOffered(): Boolean
    /** A static ETC2 picture, filled by [uploadCompressed] with its own smaller levels; false where the
     * runtime does not take the format or the size. */
    @JvmStatic external fun createCompressedImage(slot: Int, width: Int, height: Int, levels: Int): Boolean
    @JvmStatic external fun uploadCompressed(slot: Int, level: Int, y: Int, rows: Int, buffer: java.nio.ByteBuffer, offset: Long): Boolean
    @JvmStatic external fun destroyImage(slot: Int)
    /** Trades two slots' pictures: one filled ahead takes the shown one's place at once. */
    @JvmStatic external fun swapImages(first: Int, second: Int): Boolean
    @JvmStatic external fun acquireImage(slot: Int): Int
    @JvmStatic external fun uploadRows(slot: Int, y: Int, rows: Int, pixels: ByteArray, channels: Int): Boolean
    @JvmStatic external fun copyTexture(slot: Int, texture: Int): Boolean
    /** Fisheye frame remapped to equirect into the acquired image (params: see video_layer.cpp). */
    @JvmStatic external fun remapFisheye(slot: Int, texture: Int, external: Boolean, params: FloatArray): Boolean
    /** [remapFisheye] with picture quality mode's look (22 values, see video_layer.cpp's remap_fisheye). */
    /** Picture quality mode for the eye buffers: the frame drawn denoised, enlarged and sharpened into a
     * texture of width x height the native side keeps; its GL name, or 0 (see video_layer.cpp). */
    @JvmStatic external fun enhanceFrameTexture(texture: Int, external: Boolean, sourceWidth: Int, sourceHeight: Int,
                                                scaleX: Float, scaleY: Float, width: Int, height: Int, eyesAcross: Int, eyesDown: Int,
                                                sharpen: Float, denoiseStep: Float, denoiseTolerance: Float): Int
    @JvmStatic external fun enhanceFisheye(slot: Int, texture: Int, external: Boolean, params: FloatArray, look: FloatArray): Boolean
    /** Picture quality mode for browser pages, all three on one browser effect thread (its EGL context):
     * [enhanceToWindow] draws a page texture into the current surface, enhanced inside [region] (x0, y0, x1,
     * y1 of each eye's UV); grade is 11 values or null (see video_layer.cpp). */
    @JvmStatic external fun createEnhancer(): Long
    @JvmStatic external fun enhanceToWindow(enhancer: Long, texture: Int, sourceWidth: Int, sourceHeight: Int, eyesAcross: Int,
                                            sharpen: Float, grade: FloatArray?, denoiseStep: Float, denoiseTolerance: Float,
                                            region: FloatArray, keepAlpha: Boolean, outputWidth: Int, outputHeight: Int): Boolean
    @JvmStatic external fun destroyEnhancer(enhancer: Long)
    fun available() = loaded
    /** Runtime graphics limits: max layer count, swapchain image width, height. */
    @JvmStatic external fun compositorLimits(): String
    @JvmStatic external fun pipMetrics(): String
    @JvmStatic external fun pipSamples(request: Boolean): String
    @JvmStatic external fun pipMainSamples(request: Boolean): String
    @JvmStatic external fun renderPipFeatherMask(slot: Int, feathers: FloatArray): Boolean
    /** Production shader: active 1..7 selects guttered PiP rows; 8 processes the full main frame. */
    @JvmStatic external fun renderPip(slot: Int, color: Int, external: Boolean, mask: Int, active: Int, eyes: Int,
                                      common: FloatArray, windows: FloatArray): Boolean
    /** Automatic stereo focus of a fisheye frame (params: see video_layer.cpp); the pixels follow later. */
    @JvmStatic external fun probeFisheye(texture: Int, external: Boolean, params: FloatArray, width: Int, height: Int): Boolean
    @JvmStatic external fun takeFisheyeProbe(): ByteArray
    @JvmStatic external fun requestFisheyeReadback(step: Int)
    @JvmStatic external fun takeFisheyeReadback(): ByteArray
    @JvmStatic external fun copyBand(slot: Int, texture: Int, y: Int, rows: Int): Boolean
    /** A colour band times an R8 mask band of the same size, premultiplied: a photo's portrait cutout. */
    @JvmStatic external fun copyBandMasked(slot: Int, color: Int, mask: Int, y: Int, rows: Int): Boolean
    /** Alpha plan B: RVM's packed R8 mask drawn over the frame layout (0 mono, 1 SBS, 2 TB) into the
     * acquired image of [slot] as alpha; rect maps eye UV to model UV (the pair's model_content_rect).
     * [motion] (MaskMotionFields; null: none) moves the two masks along the motion between their pictures
     * before they mix; [motionId] names its content. [lens] (null: none) unrolls the mask as [blitLens] does
     * the frame: half-width eyes, fov degrees, span across and down (radians), the frame's width and height. */
    @JvmStatic external fun drawMask(slot: Int, mask: Int, rect: FloatArray, layout: Int, modelWidth: Int, modelHeight: Int,
                                     edgeLow: Float, edgeHigh: Float, nextMask: Int, nextRect: FloatArray?, blend: Float,
                                     motion: java.nio.ByteBuffer?, motionWidth: Int, motionHeight: Int, motionId: Long,
                                     lens: FloatArray?): Boolean
    /** Counts a released mask; [maskVersion] is what Godot polls before it shows the mask layer. */
    @JvmStatic external fun maskDrawn(): Long
    @JvmStatic external fun maskVersion(): Long
    /** GPU copy prototype: the compositor surface's buffer size before the copy's EGL surface; RGBA8, or
     * 10 bits a channel when [deep]. */
    @JvmStatic external fun setWindowGeometry(surface: Surface, width: Int, height: Int, deep: Boolean): Boolean
    /** The ADataSpace the compositor reads the copy's buffers in (HDR), after the copy's EGL surface. */
    @JvmStatic external fun setWindowDataSpace(surface: Surface, dataSpace: Int): Boolean
    /** Draws a decoder buffer's [width] x [height] picture over the current EGL surface of [outWidth] x
     * [outHeight] (copy thread); flip puts its first row on top. [quality] (picture quality mode):
     * [sharpen] 0..1 sharpens it (RCAS), within [window] when given: centre u, v and half width, height in
     * one eye's UV, eyes across and down, 1 when longitude wraps, 1 to tint the window (debug); [grade] is
     * the colour grade: gain, gamma and offset per channel, contrast, saturation. A [denoiseTolerance]
     * above 0 denoises first, its samples [denoiseStep] source pixels apart; a negative [sharpen] holds
     * the window's work back while no direction is known. [plugin]: Anime4K's mode, tier and doublings
     * (null: none), over the whole frame in place of the denoising and EASU; its result is kept for
     * [frame] (-1: none), so the frame drawn again does not run the networks again. */
    /** MV-HEVC probe: the views a decoder image carries (2 from Qualcomm's MV-HEVC decoder), and both
     * drawn side by side over the whole window. Copy thread. */
    @JvmStatic external fun viewCount(buffer: android.hardware.HardwareBuffer): Int
    @JvmStatic external fun blitViews(buffer: android.hardware.HardwareBuffer, width: Int, height: Int,
                                      outWidth: Int, outHeight: Int, flip: Boolean): Boolean
    @JvmStatic external fun blitBuffer(buffer: android.hardware.HardwareBuffer, width: Int, height: Int, bufferWidth: Int, bufferHeight: Int,
                                       outWidth: Int, outHeight: Int, flip: Boolean, quality: Boolean, sharpen: Float,
                                       window: FloatArray?, grade: FloatArray?, denoiseStep: Float, denoiseTolerance: Float,
                                       plugin: FloatArray?, frame: Long, perspectiveZoom: Float): Boolean
    /** [blitBuffer] for a lens frame of [sourceWidth] x [sourceHeight], unrolled to [width] x [height] first; [lens]:
     * layout (0 one picture, 1 side by side, 2 top and bottom), 1 for half-width eyes, fov degrees, span across
     * and down (radians). Anime4K does not apply. */
    @JvmStatic external fun blitLens(buffer: android.hardware.HardwareBuffer, sourceWidth: Int, sourceHeight: Int, bufferWidth: Int, bufferHeight: Int,
                                     lens: FloatArray, width: Int, height: Int, outWidth: Int, outHeight: Int, flip: Boolean, quality: Boolean,
                                     sharpen: Float, window: FloatArray?, grade: FloatArray?, denoiseStep: Float, denoiseTolerance: Float): Boolean
    /** Anime4K could not run on the copy thread's GL (no half-float targets, a program refused). */
    @JvmStatic external fun anime4kRefused(): Boolean
    /** The last [blitBuffer] went without Anime4K while its networks are being linked on another thread. */
    @JvmStatic external fun anime4kPending(): Boolean
    /** Frame interpolation (copy thread): estimates the motion between two decoder frames, each known by an
     * id that stays with the frame, unless that pair is already estimated. False where the GPU cannot
     * (no half-float render targets, or its driver refuses the shaders). */
    @JvmStatic external fun interpEstimate(before: android.hardware.HardwareBuffer, after: android.hardware.HardwareBuffer, beforeId: Long, afterId: Long,
                                           width: Int, height: Int, bufferWidth: Int, bufferHeight: Int): Boolean
    /** [blitBuffer] for the picture [phase] (0..1) of the way from [before] to [after]. */
    @JvmStatic external fun interpBlit(before: android.hardware.HardwareBuffer, after: android.hardware.HardwareBuffer, beforeId: Long, afterId: Long,
                                       phase: Float, width: Int, height: Int, bufferWidth: Int, bufferHeight: Int, outWidth: Int, outHeight: Int,
                                       flip: Boolean, quality: Boolean, sharpen: Float, window: FloatArray?, grade: FloatArray?,
                                       denoiseStep: Float, denoiseTolerance: Float): Boolean
    /** Smoothed GPU milliseconds of one pair's estimate ([which] 0) or one picture in between (1). */
    @JvmStatic external fun interpGpuMs(which: Int): Double
    /** Picture layer interpolation (Godot's render thread): keeps [texture] (one converted frame or two
     * eyes side by side, [width] x [height]) under [id] and estimates the motion from the picture kept as
     * [before] (-1: none) to it. The four pairs pushed last are kept. False when this GL cannot interpolate. */
    @JvmStatic external fun interpPairPush(texture: Int, width: Int, height: Int, id: Long, before: Long, eyes: Int = 2): Boolean
    /** [enhanceTexture] for the moment [phase] (0..1) between two kept pairs: the picture in between (a
     * pair's own copy at 0 and 1) into the whole acquired image of [slot]. */
    @JvmStatic external fun interpPairDrawPhase(slot: Int, before: Long, after: Long, phase: Float, sourceWidth: Int, sourceHeight: Int,
                                                sharpen: Float, grade: FloatArray?, denoiseStep: Float, denoiseTolerance: Float): Float
    /** [interpPairPush] with the kept copy drawn by picture quality mode (denoised, sharpened, graded), for
     * pairs shown at their own size; [interpPairShowPhase] then draws each refresh's picture straight into the
     * acquired image of [slot], one pass over the picture instead of two. */
    @JvmStatic external fun interpPairPushEnhanced(texture: Int, width: Int, height: Int, id: Long, before: Long,
                                                   sharpen: Float, grade: FloatArray?, denoiseStep: Float, denoiseTolerance: Float,
                                                   eyes: Int = 2): Boolean
    @JvmStatic external fun interpPairShowPhase(slot: Int, before: Long, after: Long, phase: Float): Float
    /** Frees the kept pairs and what was made for them (Godot's render thread). */
    @JvmStatic external fun interpPairRelease()
    /** Smoothed GPU milliseconds of one [blitBuffer]; 0 without a timer or before its first result. */
    @JvmStatic external fun blitGpuMs(): Double
    /** Memory saver: copies a decoder buffer into packed [slot] (luma + half-size chroma) at [outWidth] x
     * [outHeight] on the copy thread; the buffer is free for the decoder when this returns. [lens]: as for [blitLens]. */
    @JvmStatic external fun packBuffer(buffer: android.hardware.HardwareBuffer, width: Int, height: Int, bufferWidth: Int, bufferHeight: Int,
                                       outWidth: Int, outHeight: Int, flip: Boolean, slot: Int, lens: FloatArray?): Boolean
    /** Draws packed [slot] over the current EGL surface (the layer window). */
    @JvmStatic external fun drawPacked(slot: Int): Boolean
    @JvmStatic external fun releaseBlit()
    /** Picture quality mode on the picture layer: draws a GL texture of [sourceWidth] x [sourceHeight] into
     * the acquired image of [slot], enlarged (EASU) when the image is larger, sharpened and graded as the
     * layer copy does ([grade]: 11 values, or null). For frames a software decoder made and 2D->3D stereo
     * pairs; [eyesAcross] x [eyesDown] eye pictures, which no pass reads across. */
    @JvmStatic external fun enhanceTexture(slot: Int, texture: Int, sourceWidth: Int, sourceHeight: Int, eyesAcross: Int, eyesDown: Int,
                                           sharpen: Float, grade: FloatArray?, denoiseStep: Float, denoiseTolerance: Float): Boolean
    /** [enhanceTexture] with Anime4K ([plugin]: its mode, tier and doublings) in place of the denoising and
     * EASU, the image being the size its doublings make; its result is kept for [frame] (-1: none). */
    @JvmStatic external fun enhanceTexturePlugin(slot: Int, texture: Int, sourceWidth: Int, sourceHeight: Int, eyesAcross: Int, eyesDown: Int,
                                                 sharpen: Float, grade: FloatArray?, denoiseStep: Float, denoiseTolerance: Float,
                                                 plugin: FloatArray?, frame: Long): Boolean
    /** Anime4K could not run on Godot's context: the picture layer's frames go on without it. */
    @JvmStatic external fun anime4kPictureRefused(): Boolean
    /** The last [enhanceTexturePlugin] went without Anime4K while its networks are being linked. */
    @JvmStatic external fun anime4kPicturePending(): Boolean
    @JvmStatic external fun releaseImage(slot: Int, mipmaps: Boolean): Boolean
    @JvmStatic external fun runtimeExtensions(): String
    /** Layers can carry a colour scale/bias (the colour grade) instead of leaving the compositor. */
    @JvmStatic external fun colorScaleBias(): Boolean
    /** The instance enabled XR_QIYU_passthrough (iQIYI QIYU factory runtime). */
    @JvmStatic external fun qiyuPassthrough(): Boolean
    /** layer_extensions.cpp: 0 normal launch, 1 hand trial without the extension, 2 with it. */
    @JvmStatic external fun handTrial(): Int
    /** 0: no eye gaze requested; 1: requested, XR_EXT_eye_gaze_interaction not enabled; 2: on. */
    @JvmStatic external fun gazePinch(): Int
    /** Starts/pauses QIYU passthrough: its layer's address, 0 when paused or absent, or a negative XrResult. */
    @JvmStatic external fun qiyuPassthroughLayer(enabled: Boolean): Long
    @JvmStatic external fun layerCount(): Int
    @JvmStatic external fun layerAddress(index: Int): Long
    /** ChromaKey passthrough drawn into the acquired image of [slot] (params: 17 floats, see chroma_layer.h). */
    @JvmStatic external fun drawChroma(slot: Int, texture: Int, external: Boolean, params: FloatArray, grade: FloatArray?): Boolean
}
