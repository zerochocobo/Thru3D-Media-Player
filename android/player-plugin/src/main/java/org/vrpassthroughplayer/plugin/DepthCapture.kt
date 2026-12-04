package org.vrpassthroughplayer.plugin

import android.content.Context
import android.os.Handler
import android.os.HandlerThread
import org.json.JSONObject
import java.io.File
import java.io.FileOutputStream
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.Locale
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicLong

/** Debug-only short capture of video 2D->3D (docs/design/VIDEO_DEPTH_STABILITY_PLAN_20261204_CN.md, phase 1):
 * every finished map (the model's raw inverse depth, the stabilized near the bridge gets, the staged model
 * input) and, for every published frame, which map it carried. research/video_depth_replay/device_capture.py
 * pulls it and redraws the eyes off the device with the player's own shaders.
 *
 *   adb shell setprop debug.vrpp.depth.capture 20     (seconds per playback generation; 0 or empty: off)
 *
 * Files go to <external files>/depth-capture/<time>_g<generation>/: meta.json, frames.jsonl, and per map
 * m<frame>.raw16 (fp16), .near8 (u8, as the bridge rounds it), .rgb8 (u8 HWC). Writing runs on its own
 * thread behind a bounded queue; what does not fit is dropped and counted, so the capture never holds the
 * depth stages back (it still costs one conversion per map on the stabilizer's thread). */
internal class DepthCapture private constructor(private val dir: File, private val seconds: Long, width: Int, height: Int) {
    private val w = width
    private val h = height
    private val pending = AtomicInteger(0)
    private val dropped = AtomicLong(0)
    private var startNs = 0L
    @Volatile private var closed = false
    private val lines = StringBuilder()

    private fun open(): Boolean {
        if (closed) return false
        if (startNs == 0L) startNs = System.nanoTime()
        return System.nanoTime() - startNs < seconds * 1_000_000_000L
    }

    /** One finished map; [raw], [near] float32 planes, [rgb] float32 CHW, all read before this returns. */
    fun map(frameId: Long, ptsUs: Long, raw: ByteBuffer, near: ByteBuffer, rgb: ByteBuffer, content: IntArray) {
        if (!open()) return
        if (pending.get() >= QUEUE) { dropped.incrementAndGet(); return }
        val plane = w * h
        val r = raw.duplicate().order(ByteOrder.LITTLE_ENDIAN).apply { clear() }.asFloatBuffer()
        val n = near.duplicate().order(ByteOrder.LITTLE_ENDIAN).apply { clear() }.asFloatBuffer()
        val c = rgb.duplicate().order(ByteOrder.LITTLE_ENDIAN).apply { clear() }.asFloatBuffer()
        val raw16 = ByteBuffer.allocate(plane * 2).order(ByteOrder.LITTLE_ENDIAN)
        val near8 = ByteArray(plane)
        val rgb8 = ByteArray(plane * 3)
        for (i in 0 until plane) {
            raw16.putShort(android.util.Half.toHalf(r.get(i)))
            near8[i] = Math.round(n.get(i).coerceIn(0f, 1f) * 255f).toByte()
            for (ch in 0 until 3) rgb8[i * 3 + ch] = Math.round(c.get(ch * plane + i).coerceIn(0f, 1f) * 255f).toByte()
        }
        val box = content.copyOf()
        pending.incrementAndGet()
        handler.post {
            try {
                File(dir, "m$frameId.raw16").writeBytes(raw16.array())
                File(dir, "m$frameId.near8").writeBytes(near8)
                File(dir, "m$frameId.rgb8").writeBytes(rgb8)
                synchronized(lines) {
                    lines.append(JSONObject().put("map", frameId).put("pts_us", ptsUs)
                        .put("content", org.json.JSONArray(box.toList())).toString()).append('\n')
                }
            } catch (failure: Throwable) {
                android.util.Log.w("QuestDepth", "depth capture write failed: ${failure.message}")
            } finally { pending.decrementAndGet() }
        }
    }

    /** One published frame: its source time, the map it carried (-1: none) and that map's source time. */
    fun frame(frameId: Long, ptsUs: Long, mapFrame: Long, mapPtsUs: Long, waitedMs: Double) {
        if (closed) return
        if (!open()) { finish(); return }
        val line = "{\"frame\":%d,\"pts_us\":%d,\"near_frame\":%d,\"near_pts_us\":%d,\"wait_ms\":%.1f,\"t_ms\":%.1f}".format(Locale.US,
            frameId, ptsUs, mapFrame, mapPtsUs, waitedMs, (System.nanoTime() - startNs) / 1e6)
        val full = synchronized(lines) { lines.append(line).append('\n'); lines.length > 64 * 1024 }
        if (full) flush()
    }

    private fun flush() {
        val text = synchronized(lines) { lines.toString().also { lines.setLength(0) } }
        if (text.isEmpty()) return
        handler.post { try { FileOutputStream(File(dir, "frames.jsonl"), true).use { it.write(text.toByteArray()) } } catch (_: Throwable) {} }
    }

    private fun finish() {
        if (closed) return
        closed = true
        flush()
        handler.post {
            File(dir, "done.json").writeText(JSONObject().put("dropped_maps", dropped.get()).put("seconds", seconds).toString())
            android.util.Log.i("QuestDepth", "depth capture done dir=${dir.absolutePath} dropped=${dropped.get()}")
        }
    }

    fun close() = finish()

    companion object {
        private const val QUEUE = 24
        private val handler: Handler by lazy { Handler(HandlerThread("QuestDepthCapture").apply { start() }.looper) }

        /** A capture for this playback generation when debug.vrpp.depth.capture is set (Debug builds only). */
        fun open(context: Context?, generation: Int, width: Int, height: Int, profile: String): DepthCapture? {
            if (!BuildConfig.DEBUG || context == null) return null
            val seconds = try {
                (Class.forName("android.os.SystemProperties").getMethod("get", String::class.java)
                    .invoke(null, "debug.vrpp.depth.capture") as String).toLongOrNull() ?: 0L
            } catch (_: Throwable) { 0L }
            if (seconds <= 0L) return null
            val root = context.getExternalFilesDir(null) ?: return null
            val stamp = java.text.SimpleDateFormat("yyyyMMdd_HHmmss", Locale.US).format(java.util.Date())
            val dir = File(root, "depth-capture/${stamp}_g$generation")
            if (!dir.mkdirs()) return null
            dir.resolve("meta.json").writeText(JSONObject().put("width", width).put("height", height).put("profile", profile)
                .put("generation", generation).put("seconds", seconds.coerceAtMost(120L)).toString())
            android.util.Log.i("QuestDepth", "depth capture start dir=${dir.absolutePath} seconds=$seconds")
            return DepthCapture(dir, seconds.coerceAtMost(120L), width, height)
        }
    }
}
