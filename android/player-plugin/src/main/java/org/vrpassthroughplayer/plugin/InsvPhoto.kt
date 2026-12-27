package org.vrpassthroughplayer.plugin

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import java.io.File
import java.io.RandomAccessFile

/** Insta360 photos, .insp: a JPEG of both lens circles with a recording's trailer behind it. They are turned into the
 * ordinary panorama JPEG they stand for before anything looks at them (native/image/insv_jpeg.h); a photo whose lenses
 * cannot be read stays the picture it is. Told by what is in the file: other pictures only pay for a look at its end. */
internal object InsvPhoto {
    const val EDGE = 8192
    private val MAGIC = "8db42d694ccc418790edff439fe026bf".toByteArray()
    fun candidate(start: ByteArray, end: ByteArray) = start.size >= 2 && start[0] == 0xff.toByte() && start[1] == 0xd8.toByte() &&
        end.size >= MAGIC.size && end.copyOfRange(end.size - MAGIC.size, end.size).contentEquals(MAGIC)
    fun candidate(file: File): Boolean = runCatching {
        RandomAccessFile(file, "r").use { input ->
            if (input.length() < 1024) return@use false
            val start = ByteArray(2); input.readFully(start)
            if (start[0] != 0xff.toByte()) return@use false
            val end = ByteArray(MAGIC.size); input.seek(input.length() - end.size); input.readFully(end)
            candidate(start, end)
        }
    }.getOrDefault(false)

    /** [source], a file of our own cache, becomes the panorama. */
    fun flatten(source: File, edge: Int, check: () -> Unit): Boolean {
        if (!candidate(source)) return false
        val made = File(source.path + ".panorama")
        try {
            ExtendedImageNative.insvPanorama(source.path, made.path, edge, PhotoMemory.snapshot().native, Runnable(check)) ?: return false
            // Never written over: the source may be a second name of a file that is kept.
            return made.renameTo(source)
        } finally { made.delete() }
    }

    /** A small panorama of any file, for a list. */
    fun thumbnail(file: File, check: () -> Unit): Bitmap? {
        val jpeg = ExtendedImageNative.insvPanorama(file.path, null, 1024, PhotoMemory.snapshot().native, Runnable(check)) ?: return null
        return BitmapFactory.decodeByteArray(jpeg, 0, jpeg.size)
    }
}
