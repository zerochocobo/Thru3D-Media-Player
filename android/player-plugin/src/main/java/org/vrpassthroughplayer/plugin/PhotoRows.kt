package org.vrpassthroughplayer.plugin

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.BitmapRegionDecoder
import android.graphics.ColorSpace
import android.graphics.Rect
import java.io.Closeable
import java.io.File
import java.nio.ByteBuffer
import java.nio.channels.Channels

/** native/image/photo_rows.h. A handle is used and closed by the one thread that opened it. */
internal object PhotoRowsNative {
    init { System.loadLibrary("quest_image") }
    external fun open(path: String): Long
    external fun info(id: Long): IntArray?
    external fun read(id: Long, bitmap: Bitmap, count: Int): Boolean
    external fun close(id: Long)
    external fun shrinkOpen(sourceWidth: Int, sourceHeight: Int, width: Int, height: Int, alpha: Boolean): Long
    external fun shrink(id: Long, bitmap: Bitmap, width: Int, count: Int, out: ByteArray): Int
    external fun shrinkClose(id: Long)
    external fun lensOpen(sourceWidth: Int, sourceHeight: Int, across: Int, down: Int, fov: Int, width: Int, height: Int): Long
    external fun lensWindow(id: Long, step: Int, chunk: Int): Int
    external fun lensHold(id: Long, rows: Int): Boolean
    external fun lensNeed(id: Long, row: Int): Int
    external fun lensFeed(id: Long, bitmap: Bitmap, count: Int): Boolean
    external fun lensMake(id: Long, row: Int, count: Int, bitmap: Bitmap, y: Int, threads: Int): Boolean
    external fun lensClose(id: Long)
}

/** Parts of a large photo at its own resolution, one at a time: what [read] returns is good until the next. */
internal abstract class PhotoBands(val width: Int, val height: Int) : Closeable {
    /** Gives whole rows only, from the top down, each once and unreduced — for the price of one decode. */
    open val forward get() = false
    protected var last: Bitmap? = null
    abstract fun read(part: Rect, sample: Int, check: () -> Unit): Bitmap
    override fun close() { last?.recycle(); last = null }

    /** Android's decoder starts every part from the first byte of the file. Cheap for a JPEG; the last rows
     * of a PNG cost as much as the whole of it. */
    private class Regions(private val decoder: BitmapRegionDecoder) : PhotoBands(decoder.width, decoder.height) {
        override fun read(part: Rect, sample: Int, check: () -> Unit): Bitmap {
            check(); last?.recycle(); last = null
            return decoder.decodeRegion(part, BitmapFactory.Options().apply {
                inSampleSize = sample; inPreferredConfig = Bitmap.Config.ARGB_8888; inScaled = false; inPremultiplied = false
                inPreferredColorSpace = ColorSpace.get(ColorSpace.Named.SRGB) // the pixels are read as they are
            })?.also { last = it } ?: error("PHOTO_DECODE_FAILED")
        }
        override fun close() { super.close(); decoder.recycle() }
    }
    /** TIFF, HDR and unpacked rows. */
    private class Native(private val file: File, width: Int, height: Int) : PhotoBands(width, height) {
        override fun read(part: Rect, sample: Int, check: () -> Unit): Bitmap {
            last?.recycle(); last = null
            return PhotoBitmap.region(file, part.left, part.top, part.width(), part.height(), sample, check).also { last = it }
        }
    }
    private class Png(private val id: Long, info: IntArray) : PhotoBands(info[0], info[1]) {
        val alpha = info[2] != 0
        override val forward get() = true
        private var row = 0
        override fun read(part: Rect, sample: Int, check: () -> Unit): Bitmap {
            check()
            require(sample == 1 && part.left == 0 && part.width() == width && part.top == row)
            if ((last?.height ?: 0) < part.height()) {
                last?.recycle(); last = null
                last = Bitmap.createBitmap(width, part.height(), Bitmap.Config.ARGB_8888)
            }
            if (!PhotoRowsNative.read(id, last!!, part.height())) error("PHOTO_DECODE_FAILED")
            row += part.height()
            return last!!
        }
        override fun close() { super.close(); PhotoRowsNative.close(id) }
    }

    companion object {
        private const val ROWS = 256
        /** Null: not a PNG, or one Android's decoder has to read. */
        fun png(file: File): PhotoBands? {
            val signature = file.inputStream().use { input -> ByteArray(8).also { input.read(it) } }
            if (signature[0] != 0x89.toByte() || String(signature, 1, 3, Charsets.ISO_8859_1) != "PNG") return null
            val id = PhotoRowsNative.open(file.path)
            if (id == 0L) return null
            return Png(id, PhotoRowsNative.info(id) ?: run { PhotoRowsNative.close(id); return null })
        }
        fun regions(file: File): PhotoBands {
            if (PhotoBitmap.rawBounds(file) != null || PhotoBitmap.isNative(file)) {
                val bounds = PhotoBitmap.bounds(file)
                return Native(file, bounds.outWidth, bounds.outHeight)
            }
            @Suppress("DEPRECATION")
            return Regions(BitmapRegionDecoder.newInstance(file.path, false) ?: error("PHOTO_FORMAT_UNSUPPORTED"))
        }

        /** Writes [file] reduced to the largest size within [pixels] and [edge] and returns that size. One pass
         * with a few hundred rows in memory: neither slower nor larger than a decode at half size, which is all
         * a PNG of 13888×6944 got whenever the whole of it did not fit. Null when this cannot read the file. */
        fun shrink(file: File, target: File, pixels: Long, edge: Int, check: () -> Unit): IntArray? {
            val source = png(file) as Png? ?: return null
            source.use {
                val size = PhotoMemory.largest(source.width, source.height, pixels, edge) ?: return null
                val (width, height) = size
                val id = PhotoRowsNative.shrinkOpen(source.width, source.height, width, height, source.alpha)
                if (id == 0L) return null
                try {
                    val out = ByteArray(width * 4 * (ROWS.toLong() * height / source.height + 2).toInt())
                    RawPhoto.write(target, width, height, check) { stream ->
                        for (y in 0 until source.height step ROWS) {
                            val count = minOf(ROWS, source.height - y)
                            val made = PhotoRowsNative.shrink(id, source.read(Rect(0, y, source.width, y + count), 1, check), source.width, count, out)
                            if (made < 0) error("PHOTO_DECODE_FAILED")
                            stream.write(out, 0, made * width * 4)
                        }
                    }
                } finally { PhotoRowsNative.shrinkClose(id) }
                return size
            }
        }

        /** The pixels of a PNG as plain rows beside it, for a viewer that reads tiles in any order. The file
         * itself when it is no such PNG, a damaged one, or the storage is short. */
        fun unpacked(file: File, check: () -> Unit): File {
            val target = File(file.parentFile, "regions.t3di")
            if (target.isFile) return target
            val source = png(file) ?: return file
            source.use {
                if (file.parentFile!!.usableSpace < source.width.toLong() * source.height * 4 + 512 * PhotoMemory.MIB) return file
                val rows = ByteBuffer.allocateDirect(source.width * 4 * ROWS)
                try { RawPhoto.writeOriginal(target, source.width, source.height, check) { stream ->
                    val channel = Channels.newChannel(stream)
                    for (y in 0 until source.height step ROWS) {
                        val count = minOf(ROWS, source.height - y)
                        rows.clear()
                        source.read(Rect(0, y, source.width, y + count), 1, check).copyPixelsToBuffer(rows)
                        rows.flip(); rows.limit(source.width * 4 * count)
                        while (rows.hasRemaining()) channel.write(rows)
                    }
                } } catch (error: Exception) { if (error is InterruptedException) throw error; return file }
            }
            return target
        }
    }
}
