package org.vrpassthroughplayer.plugin

import android.content.Context
import org.json.JSONObject
import java.io.File

/** First use of a profile compiles and tunes MNN OpenCL kernels (~40 s on Quest 3).
 * Do it in the background on the prepare worker before playback asks for it; a playback
 * prepare posted meanwhile queues behind it and then hits the fresh cache. */
internal object RvmWarmup {
    @Volatile var selected = "fast"
    // Video sessions can wait behind a compile already running on RvmWorkers.prepare.
    @Volatile private var compiling: Preparation? = null
    fun queuedReason(profile: String): String =
        compiling?.takeIf { it.model == selected && it.profile == profile }?.reason.orEmpty()
    fun cacheDirectory(context: Context) = File(context.cacheDir, "rvm-mnn").apply { mkdirs() }

    /** "lite": the single-frame net of the "Matting model" setting (matte_model.gd). */
    val models = if (BuildConfig.INCLUDE_DIAGNOSTIC_MODELS) listOf("fast", "lite", "quality") else listOf("fast", "lite")

    /** Warms only the models included in this build; normal playback has one model.
     * Emits {"state": "cached"|"warming"|"ready"|"failed", "model", ...} through [report]. */
    fun schedule(context: Context, profile: String, selected: String, report: (JSONObject) -> Unit) {
        if (profile !in RvmProfiles.keys || selected !in models || RvmNative.unavailable != null) return
        val app = context.applicationContext
        RvmWorkers.prepare.post {
            val first: Preparation
            try {
                // Resolve upgrades before removing the old profile's cache.
                first = inspect(app, profile, selected)
                // Caches are named after model bytes; keep only the models shipped in this build, in
                // both precisions (switching the AI precision back must not compile again).
                val keep = models.map { RvmNative.gpuCachePath(app.assets, profile, it) }
                    .flatMap { listOf(it, it.replace("_fp16_", "_fp32_"), it.replace("_fp32_", "_fp16_")) }
                    // Debug A/B of batch-2 stereo (debug.vrpp.rvm.batch2) must not re-tune on every switch.
                    .flatMap { if (BuildConfig.DEBUG) listOf(it, it.replace("_b2.cache", ".cache"), it.replace(Regex("(?<!_b2)\\.cache$"), "_b2.cache")) else listOf(it) }
                    .map(::File).toSet()
                cacheDirectory(app).listFiles { file -> file.name.startsWith("mnn_rvm_${profile}_") && file !in keep }
                    ?.forEach { it.delete() }
            } catch (error: Throwable) {
                report(JSONObject().put("profile_key", profile).put("state", "failed").put("message", error.message))
                return@post
            }
            // The chosen model, then the others of a diagnostic build; an ordinary build compiles the other
            // matting model only once the user chooses it.
            for (model in listOf(selected) + models.filter { it != selected && BuildConfig.INCLUDE_DIAGNOSTIC_MODELS })
                warm(app, profile, model, first.takeIf { model == selected }, report)
        }
    }

    /** Compiled programs of [model] for [profile] are cached: an Alpha session starts in ~1 s. */
    fun ready(context: Context, profile: String, model: String): Boolean =
        profile in RvmProfiles.keys && model in models && RvmNative.unavailable == null &&
            // The cache of the current AI precision. One under the size of compiled programs only holds the header.
            gpuCache(context, profile, model).length() > 4096

    fun gpuCache(context: Context, profile: String, model: String): File {
        RvmNative.configureGpu(cacheDirectory(context).absolutePath, RvmNative.fp16())
        return File(RvmNative.gpuCachePath(context.assets, profile, model))
    }

    // The tag identifies weights independently of precision and OpenCL/Vulkan tuning mode.
    private val cacheTag = Regex("""_fp(?:16|32)_([0-9a-f]{16})(?:_b2|_m\d+)?\.cache$""")
    fun tag(file: File): String? = cacheTag.find(file.name)?.groupValues?.get(1)

    fun reason(cache: File, model: String, previous: String?): String {
        if (cache.length() > 4096) return ""
        val current = tag(cache) ?: return "warming"
        if (previous != null) return if (previous == current) "warming" else "updated"
        // 0.20.2 had no record of the last model. Only count a real, compiled
        // Lite cache, never a file for the standard model or a partial header.
        val oldLite = setOf("2adfdf45a4e594ba", "87f1ac2998db4e63",
            "b6b49deb7ef1d37c", "3d85c8af9d22af9f") - current
        val files = cache.parentFile?.listFiles().orEmpty().filter { it.name.startsWith("mnn_rvm_") && it.length() > 4096 }
        val prefix = cache.name.substringBefore("_fp") + "_fp"
        val tags = files.mapNotNull { tag(it) }
        return when {
            model == "lite" && files.any { it.name.startsWith(prefix) && tag(it) in oldLite } -> "updated"
            current in tags -> "warming"
            model == "lite" && tags.any { it in oldLite } -> "updated"
            else -> "first"
        }
    }

    class Preparation(val profile: String, val model: String, val cache: File, val reason: String) {
        fun completed(app: Context) {
            if (cache.length() <= 4096) return
            val current = tag(cache) ?: return
            app.getSharedPreferences("web_matte", Context.MODE_PRIVATE).edit()
                .putString("$model/$profile", current).apply()
        }
    }

    /** Only on a worker, once per GPU preparation. Keep earlier web preferences readable. */
    fun inspect(app: Context, profile: String, model: String = selected): Preparation {
        val cache = gpuCache(app, profile, model)
        val prefs = app.getSharedPreferences("web_matte", Context.MODE_PRIVATE)
        val previous = prefs.getString("$model/$profile", null)
            ?: if (profile == "256x256") prefs.getString(model, null) else null
        return Preparation(profile, model, cache, reason(cache, model, previous))
    }

    /** Programs do not depend on the picture size: those compiled for another one leave only the work sizes to tune
     * (Quest 3, 512x512: 0.33 s instead of 6.5 s, identical masks; about 5% slower an inference, so not for video). */
    fun borrow(cache: File) {
        val build = cache.name.substringAfter("_fp", "")
        if (cache.length() > 4096 || build.isEmpty()) return
        val donor = cache.parentFile?.listFiles().orEmpty().firstOrNull {
            it != cache && it.length() > 4096 && it.name.startsWith("mnn_rvm_") && it.name.substringAfter("_fp", "") == build
        } ?: return
        val copy = File("${cache.path}.tmp")
        try {
            donor.copyTo(copy, overwrite = true)
            java.nio.file.Files.move(copy.toPath(), cache.toPath(), java.nio.file.StandardCopyOption.REPLACE_EXISTING)
        } finally { copy.delete() }
    }

    /** For a still's cutout: compiles the chosen model for [profile] unless its programs are cached. Only on
     * [RvmWorkers.prepare]; [progress] gets the reason while it compiles, then "". Work given up before its turn
     * compiles nothing. */
    fun compile(app: Context, profile: String, cancelled: () -> Boolean, progress: (String) -> Unit = {}) {
        if (RvmNative.unavailable != null || cancelled()) return
        val info = inspect(app, profile)
        if (info.reason.isEmpty()) return
        compiling = info
        try {
            progress(info.reason)
            ModelPreparationGate.run {
                if (!cancelled()) { borrow(info.cache); RvmNative.warmupGpu(app.assets, profile, info.model); info.completed(app) }
            }
            progress("")
        } finally { compiling = null }
    }

    private fun warm(app: Context, profile: String, model: String, initial: Preparation?, report: (JSONObject) -> Unit) {
        val base = JSONObject().put("profile_key", profile).put("model", model)
        try {
            val info = initial ?: inspect(app, profile, model)
            if (info.reason.isEmpty()) {
                info.completed(app)
                report(base.put("state", "cached")); return
            }
            compiling = info
            report(JSONObject(base.toString()).put("state", "warming").put("matte_warmup", info.reason))
            DepthWarmup.awaitPending()
            val result = ModelPreparationGate.run { RvmNative.warmupGpu(app.assets, profile, model) }
            info.completed(app)
            report(JSONObject(result).put("model", model).put("state", "ready"))
        } catch (error: Throwable) {
            report(base.put("state", "failed").put("message", error.message))
        } finally {
            compiling = null
        }
    }
}
