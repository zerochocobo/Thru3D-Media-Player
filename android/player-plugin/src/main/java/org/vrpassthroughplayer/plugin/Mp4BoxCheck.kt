package org.vrpassthroughplayer.plugin

import java.io.File

/** After the parser reports an MP4 without its index (moov), walks the file's top-level
 * boxes through the same input, reading only each 16-byte header, and says whether the
 * index is really absent. The line holds box names from a fixed list, sizes, offsets and
 * status codes, never file content or the address. Bounded and best-effort: never throws. */
internal object Mp4BoxCheck {
    private const val MAX_BOXES = 48
    private const val TAIL = 4096
    private val NAMES = setOf("ftyp", "moov", "mdat", "free", "skip", "wide", "uuid", "moof", "mfra", "sidx", "styp",
        "meta", "pnot", "udta", "pdin", "ssix", "prft", "emsg")

    /** [incomplete]: the walk reached the end of the data, or a header that cannot be one, without an index. */
    data class Result(val line: String, val index: Boolean, val incomplete: Boolean)

    private fun number(data: ByteArray, at: Int, bytes: Int): Long {
        var value = 0L
        for (i in 0 until bytes) value = (value shl 8) or (data[at + i].toLong() and 0xff)
        return value
    }

    fun walk(source: String, read: (Long, Int) -> DiscVolumeCheck.Read): Result {
        val boxes = mutableListOf<String>()
        var offset = 0L
        var total = -1L
        var index = false
        var end = "limit"
        var status = 0
        var error = ""
        var zeroTail = -1
        while (boxes.size < MAX_BOXES) {
            val head = read(offset, 16)
            if (head.total >= 0) total = head.total
            if (head.error.isNotEmpty() || head.status !in setOf(0, 200, 206)) {
                // Past the end some servers answer 416: that is the end of the file, not a failed read.
                if (head.status == 416 && total in 1..offset) { end = "eof"; break }
                end = "read_failed"; status = head.status; error = head.error; break
            }
            if (head.bytes.size < 8) { end = if (head.bytes.isEmpty() && total in 0..offset) "eof" else "short_header"; break }
            var size = number(head.bytes, 0, 4)
            val zero = head.bytes.take(8).all { it == 0.toByte() }
            val name = String(head.bytes, 4, 4, Charsets.ISO_8859_1).let { if (it in NAMES) it else if (zero) "zero" else "other" }
            if (size == 1L) {
                if (head.bytes.size < 16) { end = "short_header"; break }
                size = number(head.bytes, 8, 8)
            }
            if (name == "moov") index = true
            if (size == 0L) {
                // "Runs to the end of the file": what a zero-filled tail looks like to the parser.
                boxes += "$name@$offset:to_end"
                end = if (zero) "zero_fill" else "open_box"
                if (zero && total > offset) {
                    val length = minOf(TAIL.toLong(), total - offset).toInt()
                    val tail = read(total - length, length)
                    if (tail.error.isEmpty() && tail.bytes.isNotEmpty()) zeroTail = tail.bytes.count { it == 0.toByte() } * 100 / tail.bytes.size
                }
                break
            }
            if (size < 8 || size < 0) { boxes += "$name@$offset:bad"; end = "bad_size"; break }
            boxes += "$name@$offset:$size"
            if (total >= 0 && offset + size > total) { end = "past_end"; break }
            offset += size
            if (total >= 0 && offset == total) { end = "eof"; break }
        }
        val incomplete = !index && end in setOf("eof", "zero_fill", "past_end", "bad_size", "short_header")
        val line = buildString {
            append("MP4 box check: source=").append(source).append(" size=").append(total)
            append(" boxes=").append(if (boxes.isEmpty()) "none" else boxes.joinToString(","))
            append(" index=").append(if (index) "yes" else "no").append(" end=").append(end)
            if (zeroTail >= 0) append(" tail_zero_percent=").append(zeroTail)
            if (status != 0) append(" status=").append(status)
            if (error.isNotEmpty()) append(" error=").append(error)
        }
        return Result(line, index, incomplete)
    }

    /** [path] is what the player read: a file path, fd://N, or a loopback/HTTP URL. */
    fun inspect(path: String, timeoutMs: Int = 2000): Result = runCatching {
        when {
            path.startsWith("http://") || path.startsWith("https://") -> walk(
                if (Regex("^http://(127\\.0\\.0\\.1|localhost)[:/]").containsMatchIn(path)) "loopback" else "http") { offset, length ->
                DiscVolumeCheck.http(path, offset, length, timeoutMs)
            }
            path.startsWith("fd://") -> walk("descriptor") { offset, length ->
                DiscVolumeCheck.file(File("/proc/self/fd/" + path.removePrefix("fd://")), offset, length)
            }
            path.startsWith("/") -> walk("file") { offset, length -> DiscVolumeCheck.file(File(path), offset, length) }
            else -> Result("MP4 box check unavailable: source", false, false)
        }
    }.getOrElse { Result("MP4 box check unavailable: ${it.javaClass.simpleName}", false, false) }
}
