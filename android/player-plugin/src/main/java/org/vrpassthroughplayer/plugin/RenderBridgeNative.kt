package org.vrpassthroughplayer.plugin

import android.graphics.Bitmap
import java.nio.ByteBuffer

/** Every call is made on Godot's GL thread with the creating EGL context current. */
internal object RenderBridgeNative {
    init { System.loadLibrary("quest_render_bridge") }
    /** QIYU VR700 runtime: owned opaque copies publish in GL command order (render_bridge.cpp). */
    @JvmStatic external fun setOrderedPublication(enabled: Boolean)
    /** Worker-only still-image path. RGBA row 0 is top, near is mono RF; output is packed SBS RGBA.
     * Reuses video's forward warp, z-buffer, hole fill, rim and sliver cleanup. Returns elapsed us.
     * stretch: video's edge stretching instead of the hole fill. basis: the width the parallax follows (0: width).
     * eyes: [MpvVideoBridge.depthEyes].
     * pair[0]: the pair's GPU token for [photoPairBegin] (0 when it exists only in [output]); an empty pair keeps none. */
    @JvmStatic external fun photoStereo(rgba: ByteBuffer, width: Int, height: Int, near: ByteBuffer,
        modelWidth: Int, modelHeight: Int, content: FloatArray, strength: Float, convergence: Float, turns: Int, stretch: Boolean,
        basis: Int, steady: Boolean, eyes: Int, output: ByteBuffer, pair: IntArray): Long
    /** Any thread: [bitmap] (RGBA8) turned upright for EXIF [orientation] 5-8 into a T3DI v2 file at [path]. */
    @JvmStatic external fun writeUprightRaw(bitmap: Bitmap, orientation: Int, path: String): Boolean
    /** Godot's GL thread: photo pairs share this context's objects from the next still on. */
    @JvmStatic external fun photoShareContext()
    /** Godot's GL thread: the pair's GL texture for one copy, or 0 when it is gone. A non-zero result is
     * always followed by [photoPairEnd]. */
    @JvmStatic external fun photoPairBegin(token: Int): Int
    @JvmStatic external fun photoPairEnd(token: Int)
    /** Any thread: frees the photo pairs kept on the GPU. */
    @JvmStatic external fun photoReleasePairs()
    /** stereo: two views, side by side unless topBottom (top half is the left eye). */
    fun create(width: Int, height: Int, inputWidth: Int, inputHeight: Int, stereo: Boolean, topBottom: Boolean = false): Long =
        createLayout(width, height, inputWidth, inputHeight, if (!stereo) 0 else if (topBottom) 2 else 1)
    /** layout: 0 mono, 1 side by side, 2 top-bottom. */
    @JvmStatic external fun createLayout(width: Int, height: Int, inputWidth: Int, inputHeight: Int, layout: Int): Long
    @JvmStatic external fun oesTexture(handle: Long): Int
    /** Returns 0 when all three immutable slots are held. */
    @JvmStatic external fun capture(handle: Long, transform: FloatArray): Long
    /** MPV shared RGBA8, canonical top rows. Retain the producer lease through this GPU copy. */
    @JvmStatic external fun captureTexture(handle: Long, texture: Int, stageInputs: Boolean): Long
    /** Constant per-slot opaque R8 shares the color-copy fence; no inference readback. */
    @JvmStatic external fun captureOpaqueTexture(handle: Long, texture: Int): Long
    /** 2x box reductions (0..4) each later opaque texture capture adds before its copy fence. */
    @JvmStatic external fun setColorLevels(handle: Long, count: Int)
    /** The held color's reductions, largest first; empty without them. */
    @JvmStatic external fun levelTextures(handle: Long, token: Long): IntArray
    @JvmStatic external fun stats(handle: Long): String
    /** Frame GPU timestamps on the creating GL thread: 1 begin/poll, 0 end, -1 dispose.
     * Positive is a new measured ms value, zero is pending, negative is unavailable. */
    @JvmStatic external fun backgroundGpuTiming(action: Int): Double
    @JvmStatic external fun ready(handle: Long, token: Long): Boolean
    @JvmStatic external fun texture(handle: Long, token: Long): Int
    @JvmStatic external fun readInputs(handle: Long, token: Long, left: ByteBuffer, right: ByteBuffer): Boolean
    /** Mono depth only: read the single staged eye without duplicating its CHW plane. */
    @JvmStatic external fun readMonoInput(handle: Long, token: Long, rgb: ByteBuffer): Boolean
    /** ROI capture: model = rect.xy + eyeUv * rect.zw (zoom window when zw > 1). scout also stages the
     * full-eye input of the same color for readScoutInputs. */
    @JvmStatic external fun captureTextureRoi(handle: Long, texture: Int, rect: FloatArray, scout: Boolean): Long
    /** Full-eye letterbox rect for this source/model aspect. */
    @JvmStatic external fun fullInputRect(handle: Long): FloatArray
    @JvmStatic external fun readScoutInputs(handle: Long, token: Long, left: ByteBuffer, right: ByteBuffer): Boolean
    /** Stage model inputs into per-slot AHardwareBuffers shared with MNN OpenCL (no PBO readback). */
    /** [stacked]: stereo display inputs and Alpha as one width x (2 * height) buffer for batch-2 RVM. */
    @JvmStatic external fun enableZeroCopy(handle: Long, stacked: Boolean): Boolean
    /** Memory saver: at most [limit] (2..7) slots in flight, each holding a full-size color. */
    @JvmStatic external fun setSlotLimit(handle: Long, limit: Int): Boolean
    /** Captures keep the producer texture instead of a full-resolution copy; the caller holds the
     * producer lease until [retired] reports the slot free. */
    @JvmStatic external fun enableBorrowedColor(handle: Long): Boolean
    /** 2D->3D: the model input's letterbox repeats the content edge instead of black. */
    @JvmStatic external fun enableEdgeFill(handle: Long): Boolean
    /** Capture a decoder buffer (MPV direct mode): model input scaled from its YUV; the pair shows it. */
    @JvmStatic external fun captureBufferRoi(handle: Long, buffer: Long, bufferWidth: Int, bufferHeight: Int,
                                             rect: FloatArray, scout: Boolean): Long
    /** Normal-playback direct mode: the pair shows the decoder buffer with the constant opaque mask. */
    @JvmStatic external fun captureOpaqueBuffer(handle: Long, buffer: Long, bufferWidth: Int, bufferHeight: Int): Long
    /** EGLImage of a held decoder-buffer slot for Godot's ExternalTexture; 0 for RGBA colors. */
    @JvmStatic external fun colorImage(handle: Long, token: Long): Long
    /** One independent GPU transition copy: {handle, RGBA texture, R8 mask, width, height, copy us, R8 portrait or 0}.
     * Completes before returning so a subsequent MediaCodec seek can safely flush its surface. */
    @JvmStatic external fun freezePair(handle: Long, token: Long, warped: Boolean): LongArray
    @JvmStatic external fun releaseFrozen(handle: Long)
    /** {input L, input R, Alpha L, Alpha R} AHardwareBuffer handles of a held color (scout: its full-eye set). */
    /** Each returned handle holds a reference: pass the array to [releaseBuffers] when done. */
    @JvmStatic external fun zeroCopyBuffers(handle: Long, token: Long, scout: Boolean): LongArray
    @JvmStatic external fun releaseBuffers(buffers: LongArray?)
    /** The native AHardwareBuffer of a Java HardwareBuffer (no added reference): Alpha plan B frames. */
    @JvmStatic external fun hardwareBufferPointer(buffer: android.hardware.HardwareBuffer): Long
    /** Pack the two Alpha buffers into the slot's R8 mask on the GPU; fenced like uploadAlpha. */
    @JvmStatic external fun commitZeroCopyAlpha(handle: Long, token: Long): Boolean
    /** 2D->3D, any thread: make the near map [uploadAlpha] of the same [left] will send (milliseconds), with the last upload's
     *  settings. False, or settings changed since: the upload makes it itself. */
    @JvmStatic external fun prepareNear(handle: Long, left: ByteBuffer): Boolean
    /** Both eyes validated before upload. Never overwrite a mask still owned by this token. */
    @JvmStatic external fun uploadAlpha(handle: Long, token: Long, left: ByteBuffer, right: ByteBuffer): Boolean
    /** 2D->3D: limit near-map falls for this shift on later uploads (0: none) and re-limit the held
     * map of [token] (0: none), so neither the shader's gather warp nor the hole fill repeats a contour. */
    @JvmStatic external fun limitNear(handle: Long, token: Long, shift: Float): Boolean
    /** 2D->3D steady edges for later near uploads and re-limits: the map follows the picture's own contours. */
    @JvmStatic external fun steadyEdges(handle: Long, enabled: Boolean): Boolean
    /** 2D->3D flat frame edges for later near uploads and re-limits: the map eases to [plane] (the convergence)
     * at the picture's left and right edges, within the stretch bound of near_edge_fade.h for the limit's shift. */
    @JvmStatic external fun edgeFade(handle: Long, enabled: Boolean, plane: Float): Boolean
    /** 2D->3D eye shift for later near uploads, re-limits and pairs: 0 both eyes move, 1 the left alone, 2 the right alone
     * (the other one shows the picture as it is). */
    @JvmStatic external fun eyes(handle: Long, mode: Int): Boolean
    @JvmStatic external fun depthTrim(handle: Long, left: Float, top: Float, right: Float, bottom: Float): Boolean
    /** 2D->3D foreground scale for later near uploads and re-limits (near_foreground.h): [scale] -1..1 curves
     * the map about [plane] (the convergence), positive giving the near end more layers. 0: the model's map. */
    @JvmStatic external fun foreground(handle: Long, scale: Float, plane: Float): Boolean
    /** 2D->3D screen quarter turns (0..3, clockwise) for later near uploads, re-limits and pairs: the map is
     * limited and the pair separates the eyes across the turned picture. Fills without a turned form give 0. */
    @JvmStatic external fun turns(handle: Long, turns: Int): Boolean
    @JvmStatic external fun alphaReady(handle: Long, token: Long): Boolean
    /** Mono R8 shape decoded by *1.5; optional 64x64 signed residual uses 128 as zero.
     * Resolves private mip levels before Godot's single-level import. */
    @JvmStatic external fun preparePortrait(handle: Long, token: Long, lodBias: Float, residual: ByteBuffer? = null): Int
    @JvmStatic external fun stagePortraitMask(handle: Long, token: Long)
    @JvmStatic external fun readPortraitMask(handle: Long, token: Long, mask: ByteBuffer)
    @JvmStatic external fun stagePortraitInput(handle: Long, token: Long, rect: FloatArray, width: Int, height: Int)
    @JvmStatic external fun readPortraitInput(handle: Long, rgb: ByteBuffer): Boolean
    /** A separate screen-light PBO. Poll without waiting, or pass null to discard on failure. */
    @JvmStatic external fun stageFilmLight(handle: Long, token: Long, warped: Boolean)
    @JvmStatic external fun readFilmLight(handle: Long, rgba: ByteBuffer?): Boolean
    @JvmStatic external fun stagePortraitShot(handle: Long, token: Long)
    @JvmStatic external fun readPortraitShot(handle: Long, token: Long, rgba: ByteBuffer)
    @JvmStatic external fun restagePortraitFull(handle: Long, token: Long)
    /** 2D->3D: renders the held mono color's stereo pair (2W x H) from the near map just uploaded
     * (PTMediaServer soft_shift with its hole fill); readiness follows alphaReady. 0: unsupported. */
    @JvmStatic external fun textRegions(handle: Long, token: Long, regions: FloatArray, weights: FloatArray)
    @JvmStatic external fun releaseTextInput(handle: Long)
    @JvmStatic external fun warp(handle: Long, token: Long, shift: Float, convergence: Float): Int
    /** 2D->3D edge stretching as a stereo pair (Adreno 7xx+, optionally 650); 0: shader parallax. */
    @JvmStatic external fun stretch(handle: Long, token: Long, shift: Float, convergence: Float, allow650: Boolean): Int
    /** The video stereo pair's size (both eyes); zero before the first pair. */
    @JvmStatic external fun warpSize(handle: Long): IntArray
    /** The playback's 2D->3D pair eye-width cap (2560, or 3840 for "4K full resolution"), from [token]'s frame on. */
    @JvmStatic external fun warpLimit(handle: Long, token: Long, cap: Int): Boolean
    /** Browser combined mode: warp matching color and matte together; output is premultiplied RGBA. */
    @JvmStatic external fun warpAlpha(handle: Long, token: Long, shift: Float, convergence: Float, matte: Int, content: FloatArray): Int
    @JvmStatic external fun alphaTexture(handle: Long, token: Long): Int
    /** Development only: exact-size model-height rows of left/right packed R8 bytes. */
    @JvmStatic external fun readAlpha(handle: Long, token: Long, output: ByteBuffer): Boolean
    /** Caller has stopped drawing/reading this token before releasing it. */
    @JvmStatic external fun retire(handle: Long, token: Long)
    @JvmStatic external fun retired(handle: Long, token: Long): Boolean
    @JvmStatic external fun close(handle: Long)
    /** Context recreation only: forget old names without deleting them in a new context. */
    @JvmStatic external fun abandon(handle: Long)
}
