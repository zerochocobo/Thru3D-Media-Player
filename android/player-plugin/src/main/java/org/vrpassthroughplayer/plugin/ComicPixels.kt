package org.vrpassthroughplayer.plugin

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.ImageDecoder
import android.graphics.Matrix
import android.graphics.Rect
import org.json.JSONObject
import java.io.File
import java.io.OutputStream
import kotlin.math.roundToInt
import kotlin.math.sqrt

/** One page for the layouts that show many at once (comic_wrap.gd): upright plain rows, as wide (a strip) or as
 * tall (pages side by side) as the headset can show and no more. The other side may be far longer than any
 * texture, 800×20000 stays 800 wide; the viewer reads the file in parts. */
internal object ComicPixels {
    private const val ROWS = 256
    private const val JPEG_ROWS = 2048 // its decoder reads the file from the start for every region
    private const val MAX_PIXELS = 64L * 1024 * 1024

    /** What [write] makes of an upright picture. Never larger than the source. */
    fun size(width: Int, height: Int, across: Int, lying: Boolean): Pair<Int, Int> {
        require(width in 1..65535 && height in 1..65535 && across in 64..4096)
        val scale = minOf(1.0, across.toDouble() / if (lying) width else height, sqrt(MAX_PIXELS.toDouble() / width / height))
        return maxOf(1, (width * scale).roundToInt()) to maxOf(1, (height * scale).roundToInt())
    }

    fun write(source: File, target: File, across: Int, lying: Boolean, check: () -> Unit): JSONObject {
        val heif = HeifPhotoInfo.read(source)
        val small = whole(source, heif, across, lying, check)
        val result = JSONObject().put("state", "ready").put("path", target.path)
        if (small != null) {
            var bitmap = small.first
            try {
                val (width, height) = size(small.second[0], small.second[1], across, lying)
                if (bitmap.width != width || bitmap.height != height) {
                    val scaled = Bitmap.createScaledBitmap(bitmap, width, height, true)
                    if (scaled !== bitmap) bitmap.recycle()
                    bitmap = scaled
                }
                RawPhoto.writeOriginal(target, width, height, check) { rows(bitmap, height, IntArray(width * 16), ByteArray(width * 64), it, check) }
                return result.put("width", width).put("height", height)
                    .put("source_width", small.second[0]).put("source_height", small.second[1])
            } finally { bitmap.recycle() }
        }
        (PhotoBands.png(source) ?: PhotoBands.regions(source)).use { bands ->
            val (width, height) = size(bands.width, bands.height, across, lying)
            val step = if (bands.forward) ROWS else JPEG_ROWS
            val shrink = if (width == bands.width && height == bands.height) 0L
                else PhotoRowsNative.shrinkOpen(bands.width, bands.height, width, height, true).also { check(it != 0L) { "PHOTO_DECODE_FAILED" } }
            try {
                val argb = IntArray(if (shrink == 0L) width * 16 else 0)
                val rgba = ByteArray(if (shrink == 0L) width * 64 else width * 4 * (step.toLong() * height / bands.height + 2).toInt())
                RawPhoto.writeOriginal(target, width, height, check) { stream ->
                    for (y in 0 until bands.height step step) {
                        val count = minOf(step, bands.height - y)
                        val part = bands.read(Rect(0, y, bands.width, y + count), 1, check)
                        if (shrink == 0L) rows(part, count, argb, rgba, stream, check)
                        else {
                            val made = PhotoRowsNative.shrink(shrink, part, bands.width, count, rgba)
                            if (made < 0) error("PHOTO_DECODE_FAILED")
                            stream.write(rgba, 0, made * width * 4)
                        }
                    }
                }
            } finally { if (shrink != 0L) PhotoRowsNative.shrinkClose(shrink) }
            return result.put("width", width).put("height", height)
                .put("source_width", bands.width).put("source_height", bands.height)
        }
    }

    private fun rows(bitmap: Bitmap, height: Int, argb: IntArray, rgba: ByteArray, output: OutputStream, check: () -> Unit) {
        for (y in 0 until height step 16) {
            check(); val count = minOf(16, height - y)
            bitmap.getPixels(argb, 0, bitmap.width, 0, y, bitmap.width, count)
            RawPhoto.rgba(argb, rgba, bitmap.width * count); output.write(rgba, 0, bitmap.width * count * 4)
        }
    }

    /** Pictures no row reader takes: turned by their camera, HEIF, AVIF and moving ones. Upright, with the size
     * of the original. None of them is a long strip, so one bounded decode will do. */
    private fun whole(source: File, heif: HeifPhotoInfo?, across: Int, lying: Boolean, check: () -> Unit): Pair<Bitmap, IntArray>? {
        val extended = ExtendedPhoto.kind(source) != 0
        val turn = if (heif != null) 1 else PhotoBitmap.orientation(source)
        if (heif == null && !extended && turn == 1) return null
        val natural = IntArray(2)
        var bitmap: Bitmap
        if (extended) {
            val bounds = PhotoBitmap.bounds(source)
            natural[0] = bounds.outWidth; natural[1] = bounds.outHeight
            bitmap = ExtendedPhoto.bitmap(source, edge(natural[0], natural[1], across, lying), false, check).first
        } else if (heif != null) {
            heif.selectPrimary(source, heif.left)
            bitmap = ImageDecoder.decodeBitmap(ImageDecoder.createSource(source)) { decoder, info, _ ->
                natural[0] = info.size.width; natural[1] = info.size.height
                val (width, height) = size(natural[0], natural[1], across, lying)
                HeifPhotoDecoder.configure8Bit(decoder); decoder.setTargetSize(width, height)
            }
        } else {
            val bounds = PhotoBitmap.bounds(source)
            natural[0] = bounds.outWidth; natural[1] = bounds.outHeight
            require(natural[0] > 0 && natural[1] > 0) { "PHOTO_FORMAT_UNSUPPORTED" }
            var sample = 1
            while (maxOf(natural[0], natural[1]) / sample > 2 * edge(natural[0], natural[1], across, lying)) sample *= 2
            bitmap = PhotoBitmap.decode(source, BitmapFactory.Options().apply { inSampleSize = sample }, check) ?: error("PHOTO_DECODE_FAILED")
        }
        check()
        if (turn != 1) {
            val matrix = Matrix()
            when (turn) {
                2 -> matrix.setScale(-1f, 1f); 3 -> matrix.setRotate(180f); 4 -> matrix.setScale(1f, -1f)
                5 -> { matrix.setRotate(90f); matrix.postScale(-1f, 1f) }; 6 -> matrix.setRotate(90f)
                7 -> { matrix.setRotate(-90f); matrix.postScale(-1f, 1f) }; 8 -> matrix.setRotate(-90f)
            }
            val upright = Bitmap.createBitmap(bitmap, 0, 0, bitmap.width, bitmap.height, matrix, true)
            if (upright !== bitmap) bitmap.recycle()
            bitmap = upright
            if (turn >= 5) natural.reverse()
        }
        return bitmap to natural
    }

    private fun edge(width: Int, height: Int, across: Int, lying: Boolean): Int =
        size(width, height, across, lying).let { maxOf(it.first, it.second) }.coerceIn(64, 8192)
}
