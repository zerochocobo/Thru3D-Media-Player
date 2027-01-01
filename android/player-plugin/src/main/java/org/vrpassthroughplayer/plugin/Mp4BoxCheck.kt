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
    /** [blank]: the file begins with nothing but zeros, and holds no disc image either. */
    data class Result(val line: String, val index: Boolean, val incomplete: Boolean, val blank: Boolean = false, val archive: Boolean = false,
        /** Why the system would not open a file by its path: EACCES, ENOENT, EIO. */ val errno: String = "")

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

    private const val HEAD = 4096
    private const val DISC_AT = 32768L
    private const val HEAD_HEX = 16
    private val FILLERS = setOf("zero", "ff")
    private val ARCHIVES = setOf("rar", "zip", "7z", "gzip")

    /** Signatures of what a file named as video often really is when the parser recognises nothing. */
    internal fun kind(b: ByteArray): String {
        fun at(i: Int, vararg v: Int) = b.size >= i + v.size && v.indices.all { b[i + it] == v[it].toByte() }
        return when {
            b.all { it == 0.toByte() } -> "zero"
            b.size >= HEAD_HEX && b.all { it == 0xff.toByte() } -> "ff"
            b.size >= 8 && String(b, 4, 4, Charsets.ISO_8859_1) in NAMES -> "mp4_box"
            at(0, 0x1a, 0x45, 0xdf, 0xa3) -> "ebml"
            b.size >= 377 && b[0] == 0x47.toByte() && b[188] == 0x47.toByte() && b[376] == 0x47.toByte() -> "mpeg_ts"
            b.size >= 197 && b[4] == 0x47.toByte() && b[196] == 0x47.toByte() -> "m2ts"
            at(0, 0x00, 0x00, 0x01, 0xba) -> "mpeg_ps"
            at(0, 0x52, 0x49, 0x46, 0x46) -> "riff"
            at(0, 0x30, 0x26, 0xb2, 0x75) -> "asf"
            at(0, 0x46, 0x4c, 0x56) -> "flv"
            at(0, 0x52, 0x61, 0x72, 0x21) -> "rar"
            at(0, 0x50, 0x4b, 0x03, 0x04) -> "zip"
            at(0, 0x37, 0x7a, 0xbc, 0xaf) -> "7z"
            at(0, 0x1f, 0x8b) -> "gzip"
            b.take(64).all { it in 9..13 || it in 32..126 } -> "text"
            else -> "other"
        }
    }

    /** After the parser recognised no format at all: what the first bytes look like. Holds a
     * signature name, the share of zero bytes and, unless they read as text, the first 16 bytes
     * in hex (container magic, never readable content). Bounded and best-effort: never throws. */
    fun head(source: String, read: (Long, Int) -> DiscVolumeCheck.Read): Result {
        val head = read(0, HEAD)
        var blank = false
        var archive = false
        // A descriptor is looked at through /proc, which may be refused although the player's own handle reads on.
        val errno = if (source == "file") Regex("E[A-Z0-9]{2,15}$").find(head.error)?.value.orEmpty() else ""
        val line = buildString {
            append("File head check: source=").append(source).append(" size=").append(head.total)
            if (head.error.isNotEmpty() || head.status !in setOf(0, 200, 206) || head.bytes.isEmpty()) {
                append(" read=failed")
                if (head.status != 0) append(" status=").append(head.status)
                if (head.error.isNotEmpty()) append(" error=").append(head.error)
                return@buildString
            }
            val kind = kind(head.bytes)
            append(" read=").append(head.bytes.size).append(" kind=").append(kind)
            archive = kind in ARCHIVES
            if (kind in FILLERS && head.bytes.size == HEAD) {
                // A disc image begins with 32 KB of zeros and is no blank file. Space a download or copy set
                // aside and never wrote reads as zeros, or as FF on some drives (seven
                // files on two headsets, through two different ways of reading).
                val filler = head.bytes[0]
                val disc = read(DISC_AT, HEAD)
                blank = disc.error.isEmpty() && disc.status in setOf(0, 200, 206) && disc.bytes.isNotEmpty() && disc.bytes.all { it == filler }
                append(" at_32768=").append(if (disc.error.isNotEmpty() || disc.bytes.isEmpty()) "unread" else if (blank) kind else "data")
            }
            append(" zero_percent=").append(head.bytes.count { it == 0.toByte() } * 100 / head.bytes.size)
            if (kind != "text" && kind !in FILLERS)
                append(" hex=").append(head.bytes.take(HEAD_HEX).joinToString("") { "%02x".format(it.toInt() and 0xff) })
        }
        return Result(line, false, false, blank, archive, errno)
    }

    internal fun reader(path: String, timeoutMs: Int): Pair<String, (Long, Int) -> DiscVolumeCheck.Read>? = when {
        path.startsWith("http://") || path.startsWith("https://") ->
            (if (Regex("^http://(127\\.0\\.0\\.1|localhost)[:/]").containsMatchIn(path)) "loopback" else "http") to
                { offset: Long, length: Int -> DiscVolumeCheck.http(path, offset, length, timeoutMs) }
        path.startsWith("fd://") -> "descriptor" to
            { offset: Long, length: Int -> DiscVolumeCheck.file(File("/proc/self/fd/" + path.removePrefix("fd://")), offset, length) }
        path.startsWith("/") -> "file" to { offset: Long, length: Int -> DiscVolumeCheck.file(File(path), offset, length) }
        else -> null
    }

    /** [path] is what the player read: a file path, fd://N, or a loopback/HTTP URL. */
    fun inspect(path: String, timeoutMs: Int = 2000): Result = runCatching {
        reader(path, timeoutMs)?.let { (source, read) -> walk(source, read) } ?: Result("MP4 box check unavailable: source", false, false)
    }.getOrElse { Result("MP4 box check unavailable: ${it.javaClass.simpleName}", false, false) }

    fun inspectHead(path: String, timeoutMs: Int = 2000): Result = runCatching {
        reader(path, timeoutMs)?.let { (source, read) -> head(source, read) } ?: Result("File head check unavailable: source", false, false)
    }.getOrElse { Result("File head check unavailable: ${it.javaClass.simpleName}", false, false) }
}
