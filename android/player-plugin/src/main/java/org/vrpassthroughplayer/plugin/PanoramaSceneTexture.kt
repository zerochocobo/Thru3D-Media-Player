package org.vrpassthroughplayer.plugin

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.BitmapRegionDecoder
import android.graphics.Rect
import java.io.File
import java.nio.file.Files
import java.nio.file.StandardCopyOption.ATOMIC_MOVE
import java.nio.file.StandardCopyOption.REPLACE_EXISTING

/** Prepare the sky's single texture level in horizontal strips, including on 6 GB headsets. */
internal object PanoramaSceneTexture {
    fun prepare(source: File, cacheDir: File, cancelled: () -> Boolean): Boolean = runCatching {
        @Suppress("DEPRECATION")
        val decoder = BitmapRegionDecoder.newInstance(source.path, false)
        try {
            val width = decoder.width
            val height = decoder.height
            if (width !in 8193..16384 || height < 1 || width.toLong() * height > 16384L * 8192) return false
            val blockRowBytes = ((width + 3) / 4) * 8
            val size = blockRowBytes.toLong() * ((height + 3) / 4)
            val destination = File(source.path + ".etc2")
            if (destination.length() == size) return true
            if (source.usableSpace < size + 64L * 1024 * 1024) return false
            // A process killed during import leaves at most a reclaimable cache file.
            val partial = File.createTempFile("panorama-", ".part", cacheDir)
            try {
                // A progressive JPEG can replay all its scans on each decodeRegion call.
                // Decode up to 64 MiB at a time, but pass only 128 rows through the Java heap/JNI.
                val bandHeight = 1024
                val strip = 128
                val argb = IntArray(width * strip)
                val rgba = ByteArray(argb.size * 4)
                val options = BitmapFactory.Options().apply {
                    inPreferredConfig = Bitmap.Config.ARGB_8888
                    inScaled = false
                    inPremultiplied = false
                }
                partial.outputStream().buffered().use { output ->
                    for (y in 0 until height step bandHeight) {
                        if (cancelled()) return false
                        val band = minOf(bandHeight, height - y)
                        val bitmap = decoder.decodeRegion(Rect(0, y, width, y + band), options) ?: return false
                        try {
                            if (bitmap.width != width || bitmap.height != band) return false
                            for (top in 0 until band step strip) {
                                if (cancelled()) return false
                                val rows = minOf(strip, band - top)
                                bitmap.getPixels(argb, 0, width, 0, top, width, rows)
                                RawPhoto.rgba(argb, rgba, width * rows)
                                val blocks = UnityScene.opaqueEtc2Level(rgba, width, rows) ?: return false
                                if (blocks.size != blockRowBytes * ((rows + 3) / 4)) return false
                                output.write(blocks)
                            }
                        } finally { bitmap.recycle() }
                    }
                }
                if (partial.length() != size) return false
                Files.move(partial.toPath(), destination.toPath(), ATOMIC_MOVE, REPLACE_EXISTING)
                true
            } finally { partial.delete() }
        } finally { decoder.recycle() }
    }.getOrDefault(false)
}
