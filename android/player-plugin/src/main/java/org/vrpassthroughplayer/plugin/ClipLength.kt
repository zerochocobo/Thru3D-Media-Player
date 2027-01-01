package org.vrpassthroughplayer.plugin

import java.io.File
import java.io.RandomAccessFile

/** How long a saved clip plays. The system's gallery also counts the pictures hidden before a loop's A, so a loop of
 * one second was listed with two or three; for some long clips it gives no length at all. */
internal object ClipLength {
    fun applies(path: String) = "/Movies/Thru3D/" in path.replace('\\', '/') && path.substringAfterLast('.').lowercase() in setOf("mov", "mp4")

    /** [indexed], the gallery's, for every other film and where the file does not say. Worker thread. */
    fun shownMs(file: File, indexed: Long): Long {
        if (!applies(file.path)) return indexed
        val own = runCatching { RandomAccessFile(file, "r").use(::header) }.getOrNull() ?: return indexed
        return if (own > 0 && (indexed <= 0 || own < indexed)) own else indexed
    }

    private fun header(film: RandomAccessFile): Long? {
        var at = 0L; var end = film.length()
        repeat(32) {
            if (at + 8 > end) return null
            film.seek(at)
            var size = film.readInt().toLong() and 0xffffffffL; val type = film.readInt(); var start = at + 8
            if (size == 1L) { size = film.readLong(); start += 8 } else if (size == 0L) size = end - at
            if (size < start - at || size > end - at) return null
            when (type) {
                MOOV -> { end = at + size; at = start }
                MVHD -> {
                    val long = film.readInt() ushr 24 == 1
                    film.skipBytes(if (long) 16 else 8)
                    val scale = film.readInt().toLong() and 0xffffffffL
                    val length = if (long) film.readLong() else film.readInt().toLong() and 0xffffffffL
                    return if (scale > 0 && length in 1 until Long.MAX_VALUE / 1000) length * 1000 / scale else null
                }
                else -> at += size
            }
        }
        return null
    }
    private const val MOOV = 0x6d6f6f76
    private const val MVHD = 0x6d766864
}
