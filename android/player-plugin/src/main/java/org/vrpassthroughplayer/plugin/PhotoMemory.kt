package org.vrpassthroughplayer.plugin

import android.app.ActivityManager
import android.content.Context
import kotlin.math.sqrt

/** Current headroom, not a fixed source megapixel or device-model allowance. */
internal object PhotoMemory {
    const val MIB = 1024L * 1024
    /** [picture] bounds a decoded Bitmap: its pixels live in native memory (minSdk 29), so the Java heap has
     * no say. Counting it kept every headset with a 256 MiB heap under 31.5 MP, short of an 8192×4096
     * panorama. [output] stays for the decoders that return the whole picture as a Java array. */
    data class Budget(val native: Long, val output: Long, val picture: Long)
    @Volatile private var app: Context? = null
    fun attach(context: Context) { app = context.applicationContext }
    fun evaluate(total: Long, available: Long, threshold: Long, low: Boolean,
                 heapMax: Long, heapUsed: Long): Budget {
        if(total<=0 || heapMax<=0)return Budget(0,0,0)
        val reserve = maxOf(128*MIB, threshold.coerceAtLeast(0), total.coerceAtLeast(0)/20)
        val native = if(low) 0 else (available-reserve).coerceAtLeast(0)/3*2
        val heap = (heapMax-heapUsed-16*MIB).coerceAtLeast(0)
        // Six times the pixels: the decode, its mipmapped image, the layer copy and the texture.
        // No larger than the hand-off file and the viewer accept.
        return Budget(native, minOf(native/6, heap/2, 8192L*8192*4), minOf(native/6, RawPhoto.MAX_PIXELS*4))
    }
    data class Fit(val sample: Int, val width: Int, val height: Int)
    /** The largest even size of a picture within [pixels] and [edge]; null when there is none. */
    fun largest(width: Int, height: Int, pixels: Long, edge: Int): IntArray? {
        if (width <= 0 || height <= 0 || pixels <= 0 || edge <= 0) return null
        val scale = minOf(1.0, edge.toDouble() / width, edge.toDouble() / height, sqrt(pixels.toDouble() / width / height))
        val w = (width * scale).toInt() and 1.inv()
        val h = (height * scale).toInt() and 1.inv()
        return if (w < 2 || h < 2) null else intArrayOf(w, h)
    }
    /** halving until a picture fits the budget can keep a quarter of what the budget allows
     * (7680×3840 under 16 MP became 3840×1920). Decode one power-of-two step finer and scale down to the
     * largest even size within the budget and the edge — only when that gains a quarter or more and the
     * finer decode and the result together stay within three quarters of the native headroom: at half, a
     * 13888×6944 picture came out at 6944×3472 or 8192×4096 by what happened to be free. Null keeps [sample]. */
    fun fit(width: Int, height: Int, sample: Int, pixels: Long, edge: Int, native: Long): Fit? {
        if (sample < 2) return null
        val (w, h) = largest(width, height, pixels, edge) ?: return null
        val halved = (width / sample).toLong() * (height / sample)
        if (w.toLong() * h * 4 < halved * 5) return null
        val finer = sample / 2
        val decoded = ((width + finer - 1L) / finer) * ((height + finer - 1L) / finer)
        if ((decoded + w.toLong() * h) * 4 > native / 4 * 3) return null
        return Fit(finer, w, h)
    }
    fun snapshot(): Budget = try {
        val context = app ?: error("PHOTO_MEMORY_UNAVAILABLE")
        val manager = context.getSystemService(Context.ACTIVITY_SERVICE) as? ActivityManager
            ?: error("PHOTO_MEMORY_UNAVAILABLE")
        val info = ActivityManager.MemoryInfo(); manager.getMemoryInfo(info)
        val runtime = Runtime.getRuntime()
        evaluate(info.totalMem, info.availMem, info.threshold, info.lowMemory,
            runtime.maxMemory(), runtime.totalMemory()-runtime.freeMemory())
    } catch(_: Exception) { throw IllegalStateException("PHOTO_MEMORY_UNAVAILABLE") }
}
