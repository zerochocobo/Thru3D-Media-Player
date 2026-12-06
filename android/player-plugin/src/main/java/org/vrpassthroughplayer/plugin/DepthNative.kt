package org.vrpassthroughplayer.plugin

import android.content.Context
import android.content.res.AssetManager
import java.io.File
import java.nio.ByteBuffer

/** Video/portrait ZipDepth and independent photo DA2 (plus a fast photo ZipDepth), MNN OpenCL. Not thread-safe per handle. */
internal object DepthNative {
    // Loads libquest_rvm on first use of this object.
    val unavailable: String? = RvmNative.unavailable
    /** Compiled-program cache this model uses under [cacheDirectory]. */
    fun cachePath(assets: AssetManager, cacheDirectory: String?): String = cachePathAsset(assets, cacheDirectory, bundledProfile.asset)
    @JvmStatic private external fun cachePathAsset(assets: AssetManager, cacheDirectory: String?, modelAsset: String): String
    /** Builds the OpenCL session (a cold cache compiles for tens of seconds). */
    fun create(assets: AssetManager, cacheDirectory: String?): Long = createAsset(assets, cacheDirectory, bundledProfile.asset)
    @JvmStatic private external fun createAsset(assets: AssetManager, cacheDirectory: String?, modelAsset: String): Long
    /** Independent still-photo model, same shared worker but separate compiled-program cache. */
    @JvmStatic external fun createPhoto(assets: AssetManager, cacheDirectory: String?): Long
    /** 512x512 ZipDepth still-photo model (fast map), same cache directory as [createPhoto]. */
    @JvmStatic external fun createPhotoFast(assets: AssetManager, cacheDirectory: String?): Long
    /** {"width","height","prepare_ms","gpu_ops","cpu_fallback_ops"} */
    @JvmStatic external fun describe(handle: Long): String
    /** rgb float32 CHW [0,1] -> near float32 HxW [0,1] (1 = nearest). reset restarts the shot's depth band. */
    @JvmStatic external fun process(handle: Long, rgb: ByteBuffer, near: ByteBuffer, reset: Boolean, frameStep: Int): String
    /** Pipelined [process], GPU stage: rgb -> raw relative inverse depth (float32 HxW). */
    @JvmStatic external fun infer(handle: Long, rgb: ByteBuffer, raw: ByteBuffer): String
    /** Pipelined [process], CPU stage, in source order; may overlap the next [infer] of the same handle.
     * x/y/width/height: the picture inside a letterboxed input (model pixels); only it sets the near band. */
    @JvmStatic external fun stabilize(handle: Long, raw: ByteBuffer, rgb: ByteBuffer, near: ByteBuffer, reset: Boolean, frameStep: Int,
                                      x: Int, y: Int, width: Int, height: Int): String
    /** No temporal history; padding outside the content rectangle never contributes to near depth. */
    @JvmStatic external fun processPhoto(handle: Long, rgb: ByteBuffer, near: ByteBuffer, x: Int, y: Int, width: Int, height: Int): String
    /** Video-model ROI without temporal history; distinct from the still-photo model entry point. */
    @JvmStatic external fun processPortrait(handle: Long, rgb: ByteBuffer, near: ByteBuffer, x: Int, y: Int, width: Int, height: Int): String
    /** The GPU backend is OpenCL (not Vulkan): the quality photo model runs here. The first call probes the GPU runtimes. */
    @JvmStatic external fun openClAvailable(): Boolean
    /** The panorama model runs here (an OpenCL GPU). The first call probes the GPU runtimes. */
    @JvmStatic external fun panoramaSupported(): Boolean
    /** 360 panorama model (DA360 Small, 1036x518, OpenCL only: throws on Vulkan devices). */
    @JvmStatic external fun createPanorama(assets: AssetManager, cacheDirectory: String?): Long
    /** The panorama graph's GPU programs are compiled in [cacheDirectory] (false before the first conversion). */
    @JvmStatic external fun panoramaPrepared(assets: AssetManager, cacheDirectory: String?): Boolean
    /** Whole equirectangular picture, rgb float32 CHW [0,1] 1036x518 -> near float32 1036x518 [0,1]. */
    @JvmStatic external fun processPanorama(handle: Long, rgb: ByteBuffer, near: ByteBuffer): String
    /** CPU: the omnidirectional stereo pair (2 * width x height RGBA8, left eye left) of one eye's colour. Returns µs. */
    @JvmStatic external fun panoStereo(rgba: ByteBuffer, width: Int, height: Int, near: ByteBuffer, nw: Int, nh: Int, strength: Float, pair: ByteBuffer): Long
    @JvmStatic external fun panoTileMargin(width: Int, height: Int, top: Int, rows: Int, strength: Float): Int
    @JvmStatic external fun panoTile(argb: IntArray, fullWidth: Int, fullHeight: Int, x: Int, y: Int, width: Int, height: Int,
                                     margin: Int, near: ByteBuffer, strength: Float, rgba: ByteBuffer)
    @JvmStatic external fun close(handle: Long)
    /** Video model from a file (debug A/B of the input size), same session setup as [create]. */
    @JvmStatic external fun createFromFile(modelPath: String, cacheDirectory: String?): Long

    /** Debug A/B of the video depth input size: adb shell setprop debug.vrpp.depth.video_model late_420x238.mnn
     * loads <external files>/depth-mnn/late_420x238.mnn instead of the packaged model; its size comes from the
     * name. Read once per process; empty = packaged model. */
    val videoModelOverride: String? by lazy {
        if (!BuildConfig.DEBUG) null else runCatching {
            Class.forName("android.os.SystemProperties").getMethod("get", String::class.java)
                .invoke(null, "debug.vrpp.depth.video_model") as String
        }.getOrNull()?.takeIf { OVERRIDE.matches(it) }
    }
    fun videoModelFile(context: Context): File? =
        videoModelOverride?.let { File(context.getExternalFilesDir(null), "depth-mnn/$it") }

    /** ZipDepth base, multiples of 32 with aspect-preserving staging; prepare_zipdepth_mnn.py. */
    private val bundledProfile by lazy { DeviceCapabilities.videoDepthProfile() }
    val PROFILE: String by lazy { videoModelOverride?.let { OVERRIDE.find(it)?.groupValues?.get(1) } ?: bundledProfile.shape }
    private val OVERRIDE = Regex("""[A-Za-z0-9]+_(\d+x\d+)\.mnn""")
}
