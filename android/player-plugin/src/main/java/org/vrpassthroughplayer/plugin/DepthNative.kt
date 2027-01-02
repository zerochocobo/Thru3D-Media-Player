package org.vrpassthroughplayer.plugin

import android.content.Context
import android.content.res.AssetManager
import java.io.File
import java.nio.ByteBuffer

/** Video/portrait depth (VideoDepthProfiles) and independent photo DA2 (plus a fast photo ZipDepth), MNN OpenCL. Not thread-safe per handle. */
internal object DepthNative {
    // Loads libquest_rvm on first use of this object.
    val unavailable: String? = RvmNative.unavailable
    /** Compiled-program cache of a GPU video model under [cacheDirectory] (a CPU session compiles nothing). */
    fun cachePath(assets: AssetManager, cacheDirectory: String?, profile: VideoDepthProfiles.Profile): String =
        cachePathAsset(assets, cacheDirectory, profile.asset)
    @JvmStatic private external fun cachePathAsset(assets: AssetManager, cacheDirectory: String?, modelAsset: String): String
    /** Builds the session: OpenCL/Vulkan (a cold cache compiles for tens of seconds), or [threads] > 0 CPU threads. */
    @JvmStatic private external fun createAsset(assets: AssetManager, cacheDirectory: String?, modelAsset: String, threads: Int): Long
    /** Independent still-photo model, same shared worker but separate compiled-program cache. */
    @JvmStatic external fun createPhoto(assets: AssetManager, cacheDirectory: String?): Long
    @JvmStatic external fun portraitDetail(assets: AssetManager, model: String, rgb: ByteArray, width: Int, height: Int): ByteArray
    /** 512x512 ZipDepth still-photo model (fast map), same cache directory as [createPhoto]; [threads] > 0: on the CPU. */
    @JvmStatic external fun createPhotoFast(assets: AssetManager, cacheDirectory: String?, threads: Int): Long
    /** {"width","height","prepare_ms","backend","cpu_threads","gpu_ops","cpu_fallback_ops"} */
    @JvmStatic external fun describe(handle: Long): String
    /** rgb float32 CHW [0,1] -> near float32 HxW [0,1] (1 = nearest). reset restarts the shot's depth band. */
    @JvmStatic external fun process(handle: Long, rgb: ByteBuffer, near: ByteBuffer, reset: Boolean, frameStep: Int): String
    /** Pipelined [process], GPU stage, in source order: rgb -> raw relative inverse depth (float32 HxW). A model with a memory
     * forgets at a [reset] and where it sees a new scene; the rest is for that and as in [stabilize]. "scene" goes there too. */
    @JvmStatic external fun infer(handle: Long, rgb: ByteBuffer, raw: ByteBuffer, reset: Boolean, frameStep: Int,
                                  x: Int, y: Int, width: Int, height: Int): String
    /** Pipelined [process], CPU stage, in source order; may overlap the next [infer] of the same handle.
     * x/y/width/height: the picture inside a letterboxed input (model pixels); only it sets the near band.
     * scene: what [infer] said for this frame (-1: the cuts are found here). */
    @JvmStatic external fun stabilize(handle: Long, raw: ByteBuffer, rgb: ByteBuffer, near: ByteBuffer, reset: Boolean, frameStep: Int,
                                      x: Int, y: Int, width: Int, height: Int, scene: Int): String
    /** No temporal history; padding outside the content rectangle never contributes to near depth. */
    @JvmStatic external fun processPhoto(handle: Long, rgb: ByteBuffer, near: ByteBuffer, x: Int, y: Int, width: Int, height: Int): String
    /** Video-model ROI without temporal history; distinct from the still-photo model entry point. */
    @JvmStatic external fun processPortrait(handle: Long, rgb: ByteBuffer, near: ByteBuffer, x: Int, y: Int, width: Int, height: Int): String
    /** The GPU backend is OpenCL (not Vulkan): the quality photo model runs here. The first call probes the GPU runtimes. */
    @JvmStatic external fun openClAvailable(): Boolean
    /** Which panorama graph runs here: "opencl" or "vulkan" (throws without a GPU runtime). The first call probes them. */
    @JvmStatic external fun panoramaBackend(): String
    /** 360 panorama model (DA360 Small, 1036x518) from its verified download, see [PanoramaModel]. */
    @JvmStatic external fun createPanorama(model: String, cacheDirectory: String?): Long
    /** The panorama graph's GPU programs are compiled in [cacheDirectory] (false before the first conversion). */
    @JvmStatic external fun panoramaPrepared(model: String, cacheDirectory: String?): Boolean
    /** The same for a flat photo's GPU graph: the fast model, or the quality one. */
    @JvmStatic external fun photoPrepared(assets: AssetManager, cacheDirectory: String?, fast: Boolean): Boolean
    /** Whole equirectangular picture, rgb float32 CHW [0,1] 1036x518 -> near float32 1036x518 [0,1]. */
    @JvmStatic external fun processPanorama(handle: Long, rgb: ByteBuffer, near: ByteBuffer): String
    /** CPU: the omnidirectional stereo pair (2 * width x height RGBA8, left eye left) of one eye's colour. Returns µs.
     * eyes: [MpvVideoBridge.depthEyes]. */
    @JvmStatic external fun panoStereo(rgba: ByteBuffer, width: Int, height: Int, near: ByteBuffer, nw: Int, nh: Int, strength: Float, eyes: Int, pair: ByteBuffer): Long
    @JvmStatic external fun panoTileMargin(width: Int, height: Int, top: Int, rows: Int, strength: Float, eyes: Int): Int
    @JvmStatic external fun panoTile(argb: IntArray, fullWidth: Int, fullHeight: Int, x: Int, y: Int, width: Int, height: Int,
                                     margin: Int, near: ByteBuffer, strength: Float, eyes: Int, rgba: ByteBuffer)
    @JvmStatic external fun close(handle: Long)
    /** Frames between two maps (native/rvm/depth_motion.h): one object per playback generation, one caller at a time. */
    @JvmStatic external fun motionCreate(width: Int, height: Int): Long
    @JvmStatic external fun motionClose(handle: Long)
    /** rgb float32 CHW [0,1] -> gray bytes, one per model pixel. */
    @JvmStatic external fun motionGray(rgb: ByteBuffer, gray: ByteBuffer)
    /** nearOut: nearReference (the map of the picture [reference]; [fresh]: another picture than at the last call)
     * as the picture [gray] shows it. Returns the mean gray difference left between the two pictures (0-255). */
    @JvmStatic external fun motionMove(handle: Long, reference: ByteBuffer, fresh: Boolean, gray: ByteBuffer, nearReference: ByteBuffer, nearOut: ByteBuffer): Float
    /** nearOut: [near], made for the picture [made], fitted to the outlines of the picture [shown] (DepthRefit). */
    @JvmStatic external fun motionRefit(handle: Long, near: ByteBuffer, made: ByteBuffer, shown: ByteBuffer, nearOut: ByteBuffer)
    /** Video model from a file (debug A/B of the input size), same session setup as [createAsset]. */
    @JvmStatic private external fun createFromFile(modelPath: String, cacheDirectory: String?, threads: Int): Long

    /** Debug A/B of the video depth input size: adb shell setprop debug.vrpp.depth.video_model late_420x238.mnn
     * loads <external files>/depth-mnn/late_420x238.mnn instead of the packaged model; its size comes from the
     * name. Read once per process; empty = packaged model. */
    val videoModelOverride: String? by lazy {
        debugProperty("debug.vrpp.depth.video_model")?.takeIf { OVERRIDE.matches(it) }
    }
    private fun debugProperty(name: String): String? = if (!BuildConfig.DEBUG) null else runCatching {
        Class.forName("android.os.SystemProperties").getMethod("get", String::class.java).invoke(null, name) as String
    }.getOrNull()
    fun videoModelFile(context: Context): File? =
        videoModelOverride?.let { File(context.getExternalFilesDir(null), "depth-mnn/$it") }

    private val OVERRIDE = Regex("""[A-Za-z0-9]+_(\d+x\d+)\.mnn""")

    /** Where video-model sessions created from now on run (the user's setting, by default the chip:
     * set_depth_backend): CPU threads with the smaller graph instead of the GPU. A running session keeps its own. */
    @Volatile var cpu = false
    /** Which video model they use (set_depth_model): the Thru3D one, or ZipDepth when the user chose it. */
    @Volatile var own = true
    /** Thru3D in videos, pages and animated pictures remembers the frames before (user, 2027-01-01: on every headset, on the
     * GPU and the CPU). Where that graph does not run, every later session takes the one that sees each frame alone, held
     * from frame to frame as before. */
    val memory get() = memoryFailure == null && !memoryOff
    @Volatile private var memoryFailure: String? = null
    /** Debug A/B, read once per process: adb shell setprop debug.vrpp.depth.memory 0 */
    private val memoryOff: Boolean by lazy { debugProperty("debug.vrpp.depth.memory") == "0" }

    /** The video graph of one session (multiples of 32 with aspect-preserving staging). Taken once per session, which sizes its buffers by it and creates its model
     * from it, so a setting changed meanwhile cannot leave the two apart. */
    data class VideoModel(val shape: String, val threads: Int, private val asset: String, val own: Boolean, private val memory: Boolean = false) {
        val width = shape.substringBefore('x').toInt()
        val height = shape.substringAfter('x').toInt()
        /** For logs and reports: which model, its size and where it runs. */
        val tag get() = (if (memory && memoryFailure == null) "thru3d-memory:" else if (own) "thru3d:" else "zipdepth:") + shape + if (threads > 0) "@cpu$threads" else ""
        /** Blocks: a GPU session with a cold cache compiles for tens of seconds. */
        fun create(context: Context): Long {
            val cache = DepthWarmup.cacheDirectory(context).absolutePath
            videoModelFile(context)?.let { return createFromFile(it.path, cache, threads) }
            if (!memory) return createAsset(context.assets, cache, asset, threads)
            if (memoryFailure == null) try {
                return createAsset(context.assets, cache, asset, threads)
            } catch (failure: Throwable) {
                memoryFailure = failure.message ?: failure.javaClass.simpleName
                android.util.Log.w("QuestDepth", "the depth model with a memory does not run here, going on without: $memoryFailure")
            }
            return createAsset(context.assets, cache, VideoDepthProfiles.forBackend(threads > 0, own).asset, threads) // the same sizes
        }
    }
    /** [video]: frames in order; a graph with a memory is of no use to single pictures. */
    fun videoModel(onCpu: Boolean = cpu, ofOwn: Boolean = own, video: Boolean = true): VideoModel {
        val remembers = video && ofOwn && memory
        val profile = VideoDepthProfiles.forBackend(onCpu, ofOwn, remembers)
        return VideoModel(videoModelOverride?.let { OVERRIDE.find(it)?.groupValues?.get(1) } ?: profile.shape, profile.threads, profile.asset, ofOwn, remembers)
    }
}
