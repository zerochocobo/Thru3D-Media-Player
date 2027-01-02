package org.vrpassthroughplayer.plugin

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.BitmapRegionDecoder
import android.graphics.Rect
import android.graphics.RectF
import android.graphics.Matrix
import org.json.JSONObject
import java.io.File
import java.nio.ByteBuffer
import java.nio.channels.Channels
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicInteger

/** Original-pixel region decoding: one bounded tile in flight, never a full 20K bitmap. */
internal class PanoramaRegions(private val context: () -> Context?) {
    private val worker = Executors.newSingleThreadExecutor { r -> Thread({
        android.os.Process.setThreadPriority(android.os.Process.THREAD_PRIORITY_BACKGROUND)
        r.run()
    }, "PanoramaRegions") }
    private val epoch = AtomicInteger()
    private val pending = AtomicInteger()
    @Volatile private var state = "{}"
    private var decoder: BitmapRegionDecoder? = null
    private var tiff: File? = null
    private var width = 0
    private var height = 0
    private var directory: File? = null
    private var depth: ByteBuffer? = null
    private var stripPixels = IntArray(0)
    private var pairPixels: ByteBuffer? = null
    private var strength = 0f
    private var eyes = 0
    private var orientation = 1
    private val toOriginal = Matrix()
    @Volatile private var closed = false

    fun open(path: String, stereo: Float? = null): Int {
        if (closed) return 0
        val token = epoch.incrementAndGet(); pending.set(0)
        state = JSONObject().put("state", "opening").toString()
        worker.execute {
            detach()
            if (closed || token != epoch.get()) return@execute
            try {
                val app = context() ?: error("No context")
                val file = File(path).canonicalFile
                require(file.path.startsWith(app.cacheDir.canonicalPath + File.separator))
                require(file.isFile && (PhotoBitmap.rawBounds(file)!=null || file.length() <= PhotoBridge.MAX_BYTES))
                orientation = if (stereo == null) 1 else PhotoBitmap.orientation(file)
                // Every tile of a PNG would be decoded from its first row again, two seconds each at 16K.
                val source = if (orientation != 1) file else PhotoBands.unpacked(file) { if (closed || token != epoch.get()) throw InterruptedException() }
                val raw = PhotoBitmap.rawBounds(source)
                @Suppress("DEPRECATION")
                val region = if (PhotoBitmap.isNative(source) || raw!=null) null else (BitmapRegionDecoder.newInstance(source.path, false) ?: error("Unsupported image"))
                decoder = region
                val info = if (region == null) PhotoBitmap.bounds(source) else null
                val w = region?.width ?: info!!.outWidth
                val h = region?.height ?: info!!.outHeight
                require(w in 1..65535 && h in 1..65535)
                if (closed || token != epoch.get()) return@execute
                tiff = if (region == null) source else null
                width = if (orientation >= 5) h else w
                height = if (orientation >= 5) w else h
                require(if (stereo == null) width >= 8192 else width > 4096 && PanoramaDepth.shape(width, height))
                if (stereo != null) {
                    val depthFile = File(file.parentFile, "pano-depth.bin")
                    val bytes = PanoramaDepth.WIDTH * PanoramaDepth.HEIGHT * 4
                    require(depthFile.length() == bytes.toLong())
                    depth = ByteBuffer.allocateDirect(bytes).apply { put(depthFile.readBytes()); rewind() }
                    strength = stereo
                    eyes = PhotoStereo.eyes
                    val turn = PanoramaDepth.orientationMatrix(orientation)
                    val bounds = RectF(0f, 0f, w.toFloat(), h.toFloat())
                    turn.mapRect(bounds)
                    turn.postTranslate(-bounds.left, -bounds.top)
                    check(turn.invert(toOriginal))
                }
                directory = File(app.cacheDir, "panorama-regions/$token").apply { check(mkdirs() || isDirectory) }
                if (token == epoch.get()) state = JSONObject().put("state", "ready").put("width", width).put("height", height).toString()
            } catch (_: Throwable) {
                detach()
                if (token == epoch.get()) state = JSONObject().put("state", "error").toString()
            }
        }
        return token
    }
    fun snapshot(session: Int): String = if (session == epoch.get() && !closed) state else "{}"
    fun request(session: Int, column: Int, row: Int): Boolean {
        if (closed || session != epoch.get() || !pending.compareAndSet(0, session)) return false
        worker.execute {
            try {
                if (closed || session != epoch.get()) return@execute
                val region = decoder
                val original = tiff
                if (region == null && original == null) return@execute
                val map = depth
                val edge = if (map == null) TILE else STEREO_TILE
                val left = column.toLong() * edge; val top = row.toLong() * edge
                require(left in 0 until width.toLong() && top in 0 until height.toLong())
                val core = Rect(left.toInt(), top.toInt(), minOf(width, left.toInt() + edge), minOf(height, top.toInt() + edge))
                val rectangle = Rect(maxOf(0, core.left - 2), maxOf(0, core.top - 2),
                    minOf(width, core.right + 2), minOf(height, core.bottom + 2))
                val file = File(directory ?: error("Closed"), "tile.t3di")
                val checkCurrent = {
                    if (closed || session != epoch.get()) throw InterruptedException()
                }
                if (map == null) {
                    val image = readRegion(rectangle, checkCurrent)
                    try { BitmapTransfer.write(file, image, checkCurrent) } finally { image.recycle() }
                } else writeStereo(file, rectangle, map, checkCurrent)
                if (session == epoch.get() && !closed) state = JSONObject().put("state", "tile")
                    .put("column", column).put("row", row).put("path", file.path)
                    .put("x", rectangle.left).put("y", rectangle.top).put("width", rectangle.width()).put("height", rectangle.height()).toString()
            } catch (_: Throwable) {
                if (session == epoch.get() && !closed) state = JSONObject().put("state", "tile_error")
                    .put("column", column).put("row", row).toString()
            } finally { pending.compareAndSet(session, 0) }
        }
        return true
    }
    private fun readRegion(rect: Rect, check: () -> Unit): Bitmap {
        check()
        val original = tiff
        return if (original != null) PhotoBitmap.region(original, rect.left, rect.top, rect.width(), rect.height(), 1, check)
        else decoder!!.decodeRegion(rect, BitmapFactory.Options().apply {
            inSampleSize = 1; inPreferredConfig = Bitmap.Config.ARGB_8888; inScaled = false
        }) ?: error("Tile unavailable")
    }

    private fun readUpright(rect: Rect, check: () -> Unit): Bitmap {
        if (orientation == 1) return readRegion(rect, check)
        val mapped = RectF(rect)
        toOriginal.mapRect(mapped)
        val original = Rect()
        mapped.round(original)
        val part = readRegion(original, check)
        var upright: Bitmap? = null
        try {
            upright = Bitmap.createBitmap(part, 0, 0, part.width, part.height, PanoramaDepth.orientationMatrix(orientation), false)
            return upright
        } finally { if (upright !== part) part.recycle() }
    }

    private fun writeStereo(file: File, rect: Rect, map: ByteBuffer, check: () -> Unit) {
        val margin = DepthNative.panoTileMargin(width, height, rect.top, rect.height(), strength, eyes)
        val stride = rect.width() + 2 * margin
        val count = stride * rect.height()
        if (stripPixels.size < count) stripPixels = IntArray(count)
        var copied = 0
        while (copied < stride) {
            val left = Math.floorMod(rect.left - margin + copied, width)
            val take = minOf(stride - copied, width - left)
            val part = readUpright(Rect(left, rect.top, left + take, rect.bottom), check)
            try { part.getPixels(stripPixels, copied, stride, 0, 0, take, rect.height()) } finally { part.recycle() }
            copied += take
        }
        check()
        val pair = pairPixels ?: ByteBuffer.allocateDirect((STEREO_TILE + 4) * (STEREO_TILE + 4) * 8).also { pairPixels = it }
        pair.clear()
        pair.limit(rect.width() * rect.height() * 8)
        DepthNative.panoTile(stripPixels, width, height, rect.left, rect.top, rect.width(), rect.height(), margin, map, strength, eyes, pair)
        RawPhoto.write(file, rect.width() * 2, rect.height(), check) { stream ->
            val channel = Channels.newChannel(stream)
            while (pair.hasRemaining()) { check(); channel.write(pair) }
        }
    }

    fun release(session: Int) {
        if (!epoch.compareAndSet(session, session + 1)) return
        pending.set(0); state = "{}"
        worker.execute { detach() }
    }
    private fun detach() {
        depth = null
        stripPixels = IntArray(0)
        pairPixels = null
        decoder?.recycle(); decoder = null
        tiff = null; width = 0; height = 0
        // Only this component's generated tile directory; never traverses source/media storage.
        directory?.let { File(it, "tile.t3di").delete(); it.delete() }; directory = null
    }
    fun close() { closed = true; epoch.incrementAndGet(); pending.set(0); worker.execute { detach() }; worker.shutdown() }
    companion object { const val TILE = 1024; const val STEREO_TILE = 512 }
}
