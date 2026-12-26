package org.vrpassthroughplayer.plugin

import android.content.Context
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.atomic.AtomicLong

/** Still-photo depth models. [cache] names a map in the photo's directory and in [PhotoDepthStore]. */
internal enum class PhotoDepthModel(val cache: String, val width: Int, val height: Int) {
    /** DA2 Small 518x518: the best still-photo depth (DIODE indoor AbsRel 0.062). OpenCL headsets only. */
    QUALITY("da2-518-stretch-v2", 518, 518),
    /** ZipDepth base 512x512: ~10x faster, softer edges (indoor AbsRel 0.092). Resampled to 518. */
    FAST("zip-512-stretch-v1", 512, 512);

    companion object {
        fun ofCache(name: String): PhotoDepthModel? = entries.firstOrNull { it.cache == name }
    }
}

/** The user's photo 3D conversion setting. PROGRESSIVE shows the fast map first and refines it
 * with the quality model once the picture stays on screen (Godot asks; see refine_photo_3d). */
internal enum class PhotoDepthMode(val key: String) {
    PROGRESSIVE("progressive"), QUALITY("quality"), FAST("fast");
    /** Model of a first request; a kept quality map always wins (PhotoBridge). */
    val firstModel get() = if (this == QUALITY) PhotoDepthModel.QUALITY else PhotoDepthModel.FAST
    companion object { fun of(key: String) = entries.firstOrNull { it.key == key } }
}

/** Foreground and preloads share the DepthWorker's photo sessions, one per model. */
internal object PhotoDepthRuntime {
    const val IDLE_MS = 60_000L
    @Volatile var mode = PhotoDepthMode.QUALITY // Godot sets the saved choice (default progressive) when viewing starts.
    private val sessions by lazy { PhotoDepthModel.entries.associateWith { PhotoDepthSession(DepthNative::close) } }
    /** 360 panoramas (PanoramaDepth): DA360 at 1036x518, built only when one is turned to 3D. */
    private val panorama by lazy { PhotoDepthSession(DepthNative::close) }
    private val idle = Runnable { sessions.values.forEach { it.close() }; panorama.close() }
    /** Threads of the fast model when the depth setting says CPU ([DepthNative.cpu]), with the same 512x512
     * graph: a still picture is one map, not one a frame, so it needs no smaller one. PICO 4 (XR2 Gen 1),
     * headset asleep: 111 / 90 / 71 ms on 1 / 2 / 4 threads, against 160-220 ms in the player on its GPU at low
     * priority, where each map also dips the headset from 72 to about 56 fps. The quality model (DA2) and
     * the panorama one stay on the GPU: seconds a map on these cores. */
    private const val FAST_CPU_THREADS = 2
    private var fastOnCpu = false // worker: where the resident fast session runs
    private val activity = AtomicLong()

    /** The quality model runs only on OpenCL. Vulkan headsets (Quest 2) make every photo map with the fast
     * model, so the package carries no Vulkan DA2 graph (~50 MB, dropped 2026-12-05). null until probed. */
    @Volatile private var quality: Boolean? = null
    private val qualityProbe = java.util.concurrent.atomic.AtomicBoolean()
    /** Probes the GPU runtimes on first use (a moment): call it on the depth worker, not the render thread. */
    fun qualitySupported(): Boolean = quality
        ?: (DepthNative.unavailable == null && runCatching { DepthNative.openClAvailable() }.getOrDefault(false)).also { quality = it }
    /** Known answer, or null while the probe it starts (once, off the caller's thread) runs. */
    fun qualityKnown(): Boolean? {
        quality?.let { return it }
        if (qualityProbe.compareAndSet(false, true)) Thread({ qualitySupported() }, "QuestPhotoDepthProbe").start()
        return null
    }
    /** [model] as this headset runs it. Worker only (see [qualitySupported]). */
    fun usable(model: PhotoDepthModel) = if (model == PhotoDepthModel.QUALITY && !qualitySupported()) PhotoDepthModel.FAST else model

    /** The first-request model's session is resident: optional work need not budget for building it. */
    fun alive(): Boolean = sessions.getValue(if (quality == false) PhotoDepthModel.FAST else mode.firstModel).alive()

    fun <T> run(context: Context, model: PhotoDepthModel, checkCurrent: () -> Unit, process: (Long, Boolean) -> T): T {
        val worker = DepthWorker.handler
        activity.incrementAndGet()
        worker.removeCallbacks(idle)
        try {
            val session = sessions.getValue(model)
            val onCpu = DepthNative.cpu
            // The setting moved since the resident session was built: this call runs on the worker, between maps.
            if (model == PhotoDepthModel.FAST && session.alive() && fastOnCpu != onCpu) session.close()
            return session.use({ ModelPreparationGate.run(compiles = !(model == PhotoDepthModel.FAST && onCpu)) {
                checkCurrent()
                val directory = PhotoDepthInput.cacheDirectory(context).path
                (if (model == PhotoDepthModel.FAST) DepthNative.createPhotoFast(context.assets, directory, if (onCpu) FAST_CPU_THREADS else 0).also { fastOnCpu = onCpu }
                else DepthNative.createPhoto(context.assets, directory))
                    .also { if (!(model == PhotoDepthModel.FAST && onCpu)) cold[model] = false } // its GPU programs are compiled and cached now
            } }, process)
        } finally { worker.postDelayed(idle, IDLE_MS) }
    }

    private val qualityCompile = FirstCompile("QuestPhotoCompile")
    /** Queues a refinement ([work] posts it to the worker). The first one on an install compiles the quality model
     * (9 s on Quest 3), and the worker is video's, the web's and animations' too: a viewer who opened a picture and
     * went on to a video waited for its 3D behind a map nobody was looking at any more. */
    fun afterQualityCompile(context: Context, cancelled: () -> Boolean, work: () -> Unit) {
        val directory by lazy { PhotoDepthInput.cacheDirectory(context).path }
        qualityCompile.before(cancelled, { !qualitySupported() || DepthNative.photoPrepared(context.assets, directory, false) }, {
            ModelPreparationGate.run {
                if (!cancelled()) { DepthNative.close(DepthNative.createPhoto(context.assets, directory)); cold[PhotoDepthModel.QUALITY] = false; true } else false
            }
        }, work)
    }

    fun <T> runPanorama(context: Context, checkCurrent: () -> Unit, process: (Long) -> T): T {
        val worker = DepthWorker.handler
        activity.incrementAndGet()
        worker.removeCallbacks(idle)
        try {
            return panorama.use({ ModelPreparationGate.run {
                checkCurrent()
                DepthNative.createPanorama(PanoramaModel.verified(context, checkCurrent).path, PhotoDepthInput.cacheDirectory(context).path)
                    .also { panoramaCold = false } // its programs are compiled and cached now
            } }) { handle, _ -> process(handle) }
        } finally { worker.postDelayed(idle, IDLE_MS) }
    }

    /** True while the panorama graph has never been built on this install (its first conversion compiles
     * the GPU programs: the menu says so). null until [panoramaColdKnown]'s probe answers. */
    @Volatile var panoramaCold: Boolean? = null
        private set
    private val coldProbe = java.util.concurrent.atomic.AtomicBoolean()
    /** Known answer, or null while the probe it starts (once, off the caller's thread: it hashes the model) runs. */
    fun panoramaColdKnown(context: Context): Boolean? {
        panoramaCold?.let { return it }
        if (PanoramaModel.backend.isEmpty() || !PanoramaModel.file(context).isFile) return null // not here yet
        if (coldProbe.compareAndSet(false, true)) Thread({
            val prepared = DepthNative.unavailable == null &&
                runCatching { DepthNative.panoramaPrepared(PanoramaModel.file(context).path, PhotoDepthInput.cacheDirectory(context).path) }.getOrDefault(true)
            if (panoramaCold == null) panoramaCold = !prepared
        }, "QuestPanoramaColdProbe").start()
        return null
    }

    /** The same for flat pictures: true while the first-request model's GPU programs have never been built
     * on this install, so the first conversion compiles them first (all first-use notes: user, 2026-12-08).
     * A fast model on CPU threads compiles nothing. null while the probe it starts runs. */
    private val cold = java.util.concurrent.ConcurrentHashMap<PhotoDepthModel, Boolean>()
    private val coldProbes = java.util.concurrent.ConcurrentHashMap.newKeySet<PhotoDepthModel>()
    fun coldKnown(context: Context, wanted: PhotoDepthModel = mode.firstModel): Boolean? {
        val model = if (quality == false) PhotoDepthModel.FAST else wanted
        if (model == PhotoDepthModel.FAST && DepthNative.cpu) return false
        cold[model]?.let { return it }
        if (coldProbes.add(model)) Thread({
            val prepared = DepthNative.unavailable == null && runCatching {
                DepthNative.photoPrepared(context.assets, PhotoDepthInput.cacheDirectory(context).path, model == PhotoDepthModel.FAST) }.getOrDefault(true)
            cold.putIfAbsent(model, !prepared)
        }, "QuestPhotoColdProbe").start()
        return null
    }

    /** Photo viewing (re)opened: build the first-request session beside the first file's IO/colour decode,
     * not after it. Counting this as activity first voids a release posted by the previous picture's close.
     * The first inference of a new session is slower (~0.4 s for DA2 on Quest 3), so run one on blank input
     * unless real work waits. Progressive viewing builds the quality session only when a refinement needs it:
     * on Quest 2 its build and blank run would hold the worker for seconds ahead of the next fast map. */
    fun warm(context: Context, busy: () -> Boolean) {
        val worker = DepthWorker.handler
        activity.incrementAndGet()
        worker.post {
            if (busy()) return@post
            val model = usable(mode.firstModel)
            runCatching { synchronized(BackgroundResourceBudget.photoWorkLock) {
                run(context, model, {}) { handle, reused ->
                    if (!reused && !busy()) {
                        val w = model.width; val h = model.height
                        val rgb = ByteBuffer.allocateDirect(w * h * 12).order(ByteOrder.LITTLE_ENDIAN)
                        val near = ByteBuffer.allocateDirect(w * h * 4).order(ByteOrder.LITTLE_ENDIAN)
                        DepthNative.processPhoto(handle, rgb, near, 0, 0, w, h)
                    }
                }
            } }
        }
    }

    fun release() {
        val worker = DepthWorker.handler
        val version = activity.incrementAndGet()
        worker.removeCallbacks(idle)
        // All earlier selections are cancelled before this is posted. Never close during inference.
        worker.post {
            if (activity.get() != version) return@post
            sessions.values.forEach { it.close() }
            panorama.close()
            runCatching { RenderBridgeNative.photoReleasePairs() } // the stereo pairs kept for the picture layer
            PhotoStereo.releaseColour()
            PanoramaDepth.releaseColour()
        }
    }
}
