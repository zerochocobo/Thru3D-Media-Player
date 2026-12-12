package org.vrpassthroughplayer.plugin

import java.nio.ByteBuffer
import java.util.concurrent.ConcurrentHashMap

/**
 * Cut-out interpolation follows motion (user, 2026-12-12: one mask fill, on by default; a Debug package turns
 * it off with adb shell setprop debug.vrpp.alpha.vector 0 and a restart, leaving the plain blend).
 * A frame between two masks shows them blended (LayerMaskSchedule); the model's worker
 * also finds, once per mask, how the picture moved since the mask before it, and the mask draw moves both
 * masks along their share of that before blending. Nothing is needed of the frame in between, so frames the
 * video interpolation made are served the same way. Offline (benchmarks/mask_fill_sim.py) it equals the blend
 * on slow motion and has 18-60 % less edge error at 15 masks a second on faster motion.
 * On the mask layer only. Matting on CPU threads has the model's input in host memory; matting on the GPU
 * has it in the bridge's buffers, read back once a mask.
 * Fields are kept by the later mask's slot token until that mask is retired.
 */
internal object MaskMotionFields {
    class Field(val earlier: Long, val window: Long, val data: ByteBuffer, val width: Int, val height: Int, val id: Long)

    val enabled: Boolean by lazy {
        !(BuildConfig.DEBUG && runCatching {
            Class.forName("android.os.SystemProperties").getMethod("get", String::class.java).invoke(null, "debug.vrpp.alpha.vector") as String
        }.getOrDefault("") == "0")
    }
    private val fields = ConcurrentHashMap<Long, Field>()
    private val ids = java.util.concurrent.atomic.AtomicLong()
    /** Search time of the model's worker (exponential average, ms) and fields made, for the playback window. */
    @Volatile var searchMs = 0.0
    @Volatile var made = 0L

    fun put(token: Long, earlier: Long, window: Long, data: ByteBuffer, width: Int, height: Int) {
        fields[token] = Field(earlier, window, data, width, height, ids.incrementAndGet()); made++
    }
    /** The field between the masks [earlier] and [token], if the worker made one. */
    fun between(earlier: Long, token: Long): Field? = fields[token]?.takeIf { it.earlier == earlier }
    fun remove(token: Long) { fields.remove(token) }
    fun clear() { fields.clear() }
}
