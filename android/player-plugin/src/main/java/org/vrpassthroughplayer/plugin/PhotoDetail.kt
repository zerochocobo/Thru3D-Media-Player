package org.vrpassthroughplayer.plugin

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.BitmapRegionDecoder
import android.graphics.Rect
import org.json.JSONObject
import java.io.Closeable
import java.io.File
import java.io.InputStream
import java.io.RandomAccessFile
import java.nio.MappedByteBuffer
import java.nio.channels.FileChannel
import java.util.concurrent.Executors

/** A VR photo at its own resolution, above the reduced picture the viewer opens with. The whole picture as
 * RGBA would take 512 MB at 16K; here the original is decoded in bands, compressed to ETC2 (an eighth of
 * that) into the photo's own cache folder, and handed to the compositor as one to four swapchains, since a
 * runtime bounds a single one (Quest 3: 8192 a side). The reduced picture stays on show until all is in
 * place and is shown again whenever something needs it. One photo at a time.
 *
 * [open], [upload] and [close] are called on Godot's render thread; decoding has its own. */
internal class PhotoDetail(private val usable: (File) -> Long = { it.usableSpace }) : Closeable {
    /** [across] x [down] equal parts of the source reduced [sample] times, each with [levels] levels. */
    data class Plan(val sample: Int, val across: Int, val down: Int, val partWidth: Int, val partHeight: Int, val levels: Int) {
        val width get() = across * partWidth
        val height get() = down * partHeight
        val parts get() = across * down
        val partBytes: Long get() = levelOffset(levels)
        val bytes: Long get() = partBytes * parts
        fun levelBytes(level: Int): Long = rowBytes(level) * ((maxOf(1, partHeight shr level) + 3) / 4)
        /** One row of 4x4 blocks. */
        fun rowBytes(level: Int): Long = ((maxOf(1, partWidth shr level) + 3) / 4) * 8L
        fun levelOffset(level: Int): Long = (0 until level).sumOf { levelBytes(it) }
    }
    private class Job(val token: Int, val source: PhotoSource, val limitWidth: Int, val limitHeight: Int, val shownWidth: Int) {
        @Volatile var state = "preparing"
        @Volatile var reason = ""
        @Volatile var progress = 0
        @Volatile var cancelled = false
        @Volatile var plan: Plan? = null
        @Volatile var data: MappedByteBuffer? = null
        @Volatile var decodeMs = 0L
        @Volatile var encodeMs = 0L
        @Volatile var kept = false
        // Render thread only.
        var part = 0; var level = 0; var row = 0; var open = false
        val timer = System.nanoTime()
        @Volatile var readyMs = 0L
        fun check() { if (cancelled) throw InterruptedException() }
    }
    private class Refused(reason: String) : Exception(reason)
    private val worker = Executors.newSingleThreadExecutor { run ->
        // Below the frame, but not in Android's background group: that one is held to the slowest cores.
        Thread({ android.os.Process.setThreadPriority(android.os.Process.THREAD_PRIORITY_BACKGROUND - 1); run.run() }, "PhotoDetail")
    }
    @Volatile private var job: Job? = null
    private var tokens = 0

    /** Starts preparing [source] (a lease this call takes over); 0 when closed. */
    fun open(source: PhotoSource, limitWidth: Int, limitHeight: Int, shownWidth: Int): Int {
        close(job?.token ?: 0)
        val next = Job(++tokens, source, limitWidth, limitHeight, shownWidth)
        job = next
        try {
            worker.execute {
                try {
                    next.check()
                    prepare(next)
                    next.check()
                    next.state = "prepared"
                } catch (_: InterruptedException) {
                } catch (refused: Refused) { refuse(next, refused.message ?: "unknown")
                } catch (error: Throwable) { refuse(next, error.javaClass.simpleName)
                } finally { source.release() }
            }
        } catch (_: java.util.concurrent.RejectedExecutionException) { source.release(); job = null; return 0 }
        return next.token
    }
    private fun refuse(job: Job, reason: String) { job.data = null; job.reason = reason; job.state = "refused" }

    fun snapshot(token: Int): String {
        val job = job?.takeIf { it.token == token } ?: return "{}"
        return JSONObject().put("state", job.state).put("reason", job.reason).put("progress", job.progress).apply {
            job.plan?.let { put("across", it.across).put("down", it.down).put("part_width", it.partWidth).put("part_height", it.partHeight)
                .put("sample", it.sample).put("megabytes", it.bytes / MIB) }
            put("decode_ms", job.decodeMs).put("encode_ms", job.encodeMs).put("ready_ms", job.readyMs).put("kept", job.kept)
        }.toString()
    }

    private fun prepare(job: Job) {
        val folder = job.source.file.parentFile ?: throw Refused("source")
        // A format that only reads front to back has left its pixels here for the panorama regions already.
        val rows = File(folder, "regions.t3di").takeIf { it.isFile }
        val file = rows ?: job.source.file
        val native = rows != null || PhotoBitmap.isTiff(file)
        if (rows == null) {
            if (ExtendedPhoto.kind(file) != 0 || PhotoBitmap.isHdr(file) || PhotoBitmap.rawBounds(file) != null) throw Refused("format")
            if (native && TiffPhotoNative.inspect(file.path)?.get(3) == 1) throw Refused("format")
            if (PhotoBitmap.orientation(file) != 1) throw Refused("orientation")
        }
        @Suppress("DEPRECATION")
        val decoder = if (native) null else BitmapRegionDecoder.newInstance(file.path, false)
        try {
            val bounds = if (decoder == null) PhotoBitmap.bounds(file) else null
            val width = decoder?.width ?: bounds!!.outWidth
            val height = decoder?.height ?: bounds!!.outHeight
            val plan = plan(width, height, job.limitWidth, job.limitHeight, job.shownWidth) ?: throw Refused("size")
            if (native && plan.sample != 1) throw Refused("size")
            val target = File(folder, "detail-${plan.width}x${plan.height}-${plan.across}x${plan.down}.etc2")
            if (target.length() == plan.bytes) {
                // Shown before in this viewing (3D or cut-out was on in between).
                RandomAccessFile(target, "r").use { job.data = it.channel.map(FileChannel.MapMode.READ_ONLY, 0, plan.bytes) }
                job.plan = plan; job.kept = true; job.progress = 1000
                return
            }
            val coefficients = if (native) 0L else file.inputStream().buffered().use { progressiveBytes(it) }
            val free = PhotoMemory.snapshot().native
            val bandRows = bandRows(plan, free - plan.bytes - coefficients, native)
            if (bandRows == 0) throw Refused("memory")
            if (usable(folder) < plan.bytes + 256 * MIB) throw Refused("storage")
            CrashTrail.mark("photo.detail", "${width}x$height sample=${plan.sample} parts=${plan.across}x${plan.down} rows=$bandRows free=${free / MIB} coefficients=${coefficients / MIB}")
            val partial = File(folder, "detail.part")
            try {
                val data = RandomAccessFile(partial, "rw").use { it.setLength(plan.bytes); it.channel.map(FileChannel.MapMode.READ_WRITE, 0, plan.bytes) }
                encode(job, plan, bandRows, data) { rect ->
                    if (decoder == null) PhotoBitmap.region(file, rect.left, rect.top, rect.width(), rect.height(), 1, { job.check() })
                    else decoder.decodeRegion(rect, BitmapFactory.Options().apply {
                        inSampleSize = plan.sample; inPreferredConfig = Bitmap.Config.ARGB_8888; inScaled = false; inPremultiplied = false
                    }) ?: throw Refused("decode")
                }
                check(partial.renameTo(target))
                job.data = data; job.plan = plan
            } finally { partial.delete() }
        } finally { decoder?.recycle() }
    }

    private fun encode(job: Job, plan: Plan, bandRows: Int, data: MappedByteBuffer, decode: (Rect) -> Bitmap) {
        // Native formats hand a band over through the Java heap: one part's width at a time.
        val wide = bandRows > 0
        val columns = if (wide) plan.across else 1
        val rows = kotlin.math.abs(bandRows)
        for (partRow in 0 until plan.down) for (y in 0 until plan.partHeight step rows) for (first in 0 until plan.across step columns) {
            job.check()
            val count = minOf(rows, plan.partHeight - y)
            val left = first * plan.partWidth * plan.sample
            val top = (partRow * plan.partHeight + y) * plan.sample
            var started = System.nanoTime()
            val bitmap = decode(Rect(left, top, left + columns * plan.partWidth * plan.sample, top + count * plan.sample))
            try {
                job.decodeMs += (System.nanoTime() - started) / 1_000_000
                if (bitmap.width < columns * plan.partWidth || bitmap.height < count) throw Refused("decode")
                started = System.nanoTime()
                for (column in 0 until columns) {
                    job.check()
                    val part = partRow * plan.across + first + column
                    if (!UnityScene.etc2Band(bitmap, column * plan.partWidth, plan.partWidth, plan.partHeight, y, count, plan.levels,
                            data, part * plan.partBytes)) throw Refused("encode")
                }
                job.encodeMs += (System.nanoTime() - started) / 1_000_000
            } finally { bitmap.recycle() }
            job.progress = ((partRow * plan.partHeight + y + count) * 1000L / plan.height).toInt()
        }
    }

    /** Fills the swapchains for about [budgetUs]: the progress in thousandths, 1000 when they can be shown,
     * -1 when the runtime or the GPU refused (nothing of it is left then). */
    fun upload(token: Int, budgetUs: Int): Int {
        val job = job?.takeIf { it.token == token } ?: return -1
        if (job.state == "ready") return 1000
        val plan = job.plan
        val data = job.data
        if (job.state != "prepared" || plan == null || data == null) return -1
        val deadline = System.nanoTime() + budgetUs * 1000L
        do {
            val slot = FIRST_SLOT + job.part
            if (!job.open) {
                // Allocating one takes a frame's worth of time by itself.
                if (!VideoLayerNative.createCompressedImage(slot, plan.partWidth, plan.partHeight, plan.levels)) return failed(job, "swapchain")
                if (VideoLayerNative.acquireImage(slot) == 0) return failed(job, "acquire")
                job.open = true
                break
            }
            val height = maxOf(1, plan.partHeight shr job.level)
            val blocks = maxOf(1L, SLICE_BYTES / plan.rowBytes(job.level)).toInt()
            val rows = minOf(blocks * 4, height - job.row)
            val offset = job.part * plan.partBytes + plan.levelOffset(job.level) + plan.rowBytes(job.level) * (job.row / 4)
            if (!VideoLayerNative.uploadCompressed(slot, job.level, job.row, rows, data, offset)) return failed(job, "upload")
            job.row += rows
            if (job.row >= height) { job.row = 0; job.level++ }
            if (job.level < plan.levels) continue
            if (!VideoLayerNative.releaseImage(slot, false)) return failed(job, "release")
            job.level = 0; job.open = false; job.part++
            if (job.part == plan.parts) {
                job.data = null
                job.readyMs = (System.nanoTime() - job.timer) / 1_000_000
                job.state = "ready"
                return 1000
            }
        } while (System.nanoTime() < deadline)
        val done = job.part * plan.partBytes + plan.levelOffset(job.level) + plan.rowBytes(job.level) * (job.row / 4)
        return (done * 999 / plan.bytes).toInt()
    }
    private fun failed(job: Job, reason: String): Int { destroy(job); refuse(job, reason); return -1 }
    private fun destroy(job: Job) {
        for (slot in FIRST_SLOT until FIRST_SLOT + MAX_PARTS) runCatching { VideoLayerNative.destroyImage(slot) }
        job.part = 0; job.level = 0; job.row = 0; job.open = false
    }

    /** Stops the work and frees the swapchains; the compressed file stays with the photo. */
    fun close(token: Int) {
        val job = job?.takeIf { it.token == token } ?: return
        this.job = null
        job.cancelled = true
        job.data = null
        if (job.part > 0 || job.open) destroy(job)
    }
    override fun close() { job?.cancelled = true; worker.shutdown() }

    companion object {
        const val FIRST_SLOT = 4 // native/xr-layer/video_layer.cpp
        const val MAX_PARTS = 4
        const val BAND = 1024 // thru3d_etc2_encode_band's grid
        private const val LEVELS = 9
        private const val SLICE_BYTES = 256 * 1024L
        private const val MIB = PhotoMemory.MIB
        /** Detail nobody would see is not worth the work and the memory. */
        const val GAIN = 1.15

        /** The largest reduction-by-two of the source that fits [MAX_PARTS] pictures of the runtime's size;
         * null when that adds nothing to the [shownWidth] pixels already shown. */
        fun plan(width: Int, height: Int, limitWidth: Int, limitHeight: Int, shownWidth: Int): Plan? {
            val wide = minOf(limitWidth, 8192); val high = minOf(limitHeight, 8192)
            if (width < 1 || height < 1 || wide < 1024 || high < 1024) return null
            var sample = 1
            while (sample <= 8) {
                val across = (width / sample + wide - 1) / wide
                val down = (height / sample + high - 1) / high
                if (across * down <= MAX_PARTS) {
                    val w = width / sample / across; val h = height / sample / down
                    if (minOf(w, h) < 64 || w.toLong() * across < shownWidth * GAIN) return null
                    var levels = 1
                    while (levels < LEVELS && minOf(w, h) shr levels >= 4) levels++
                    return Plan(sample, across, down, w, h, levels)
                }
                sample *= 2
            }
            return null
        }
        /** Rows decoded at once, 0 when [spare] bytes hold not even the fewest. A decoder starts each band
         * from the top of the file, so more is faster. Negative: one part's width at a time ([native]). */
        fun bandRows(plan: Plan, spare: Long, native: Boolean): Int {
            val row = (if (native) plan.partWidth * 2L else plan.width.toLong()) * 4
            if (native) return if (spare >= row * BAND) -BAND else 0
            for (rows in intArrayOf(4 * BAND, 2 * BAND, BAND)) if (spare >= row * rows * 2 && row * rows <= 256 * MIB) return rows
            return if (spare >= row * BAND) BAND else 0
        }
        /** What a progressive JPEG keeps of the whole picture while any part of it is decoded: two bytes for
         * every sample of every channel. 0 for anything else. */
        fun progressiveBytes(input: InputStream): Long {
            if (input.read() != 0xFF || input.read() != 0xD8) return 0
            while (true) {
                var marker = input.read()
                while (marker >= 0 && marker != 0xFF) marker = input.read()
                while (marker == 0xFF) marker = input.read()
                if (marker < 0 || marker == 0xDA || marker == 0xD9) return 0
                if (marker == 0 || marker == 1 || marker in 0xD0..0xD8) continue
                val length = input.read() * 256 + input.read() - 2
                if (length < 0) return 0
                if (marker in 0xC0..0xCF && marker != 0xC4 && marker != 0xC8 && marker != 0xCC) {
                    if (marker != 0xC2) return 0
                    val head = ByteArray(length)
                    var read = 0
                    while (read < length) { val n = input.read(head, read, length - read); if (n < 0) return 0; read += n }
                    if (length < 6) return 0
                    fun at(index: Int) = head[index].toInt() and 0xFF
                    val count = at(5)
                    if (length < 6 + count * 3) return 0
                    var samples = 0; var most = 1
                    for (channel in 0 until count) { val f = at(7 + channel * 3); val n = (f shr 4) * (f and 15); samples += n; most = maxOf(most, n) }
                    return (at(1) * 256L + at(2)) * (at(3) * 256L + at(4)) * 2 * samples / most
                }
                var left = length.toLong()
                while (left > 0) { val n = input.skip(left); if (n <= 0) { if (input.read() < 0) return 0; left-- } else left -= n }
            }
        }
    }
}
