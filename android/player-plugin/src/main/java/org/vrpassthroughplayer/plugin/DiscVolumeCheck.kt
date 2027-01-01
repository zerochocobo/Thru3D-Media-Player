package org.vrpassthroughplayer.plugin

import java.io.File
import java.io.InputStream
import java.io.RandomAccessFile
import java.net.HttpURLConnection
import java.net.Proxy
import java.net.URL
import java.security.MessageDigest

/** After a failed disc preflight, re-reads the image's first sector and the UDF/ISO
 * volume recognition sectors (16-20) through the same input and describes them.
 * The line holds only format markers, sizes, status codes and a short digest, so it
 * separates a renamed archive, a truncated copy and wrong bytes from the cloud
 * reader without naming the file. Bounded and best-effort: never throws. */
internal object DiscVolumeCheck {
    private const val SECTOR = 2048
    private const val FIRST_VRS = 16
    private const val VRS_SECTORS = 5
    private val IDENTIFIERS = setOf("CD001", "BEA01", "NSR02", "NSR03", "TEA01", "BOOT2", "CDW02")

    data class Read(val bytes: ByteArray, val status: Int = 0, val total: Long = -1, val error: String = "")

    fun head(data: ByteArray): String = when {
        data.isEmpty() -> "empty"
        data.size >= 4 && data[0] == 'P'.code.toByte() && data[1] == 'K'.code.toByte() &&
            data[2] == 3.toByte() && data[3] == 4.toByte() -> "zip"
        data.size >= 4 && String(data, 0, 4, Charsets.ISO_8859_1) == "Rar!" -> "rar"
        data.size >= 4 && data[0] == '7'.code.toByte() && data[1] == 'z'.code.toByte() &&
            data[2] == 0xBC.toByte() && data[3] == 0xAF.toByte() -> "7z"
        data.all { it == 0.toByte() } -> "zero"
        else -> "other"
    }

    /** One label per complete sector starting at sector 16; a short tail is "short". */
    fun sectors(data: ByteArray): List<String> {
        val labels = mutableListOf<String>()
        var offset = 0
        while (offset < data.size && labels.size < VRS_SECTORS) {
            if (data.size - offset < SECTOR) { labels += "short"; break }
            val id = String(data, offset + 1, 5, Charsets.ISO_8859_1)
            labels += when {
                id in IDENTIFIERS -> id
                (offset until offset + SECTOR).all { data[it] == 0.toByte() } -> "zero"
                else -> "other"
            }
            offset += SECTOR
        }
        return labels
    }

    fun describe(source: String, first: Read, volume: Read): String {
        val digest = MessageDigest.getInstance("SHA-256").digest(volume.bytes)
            .take(6).joinToString("") { "%02x".format(it) }
        val labels = sectors(volume.bytes).mapIndexed { index, label -> "${FIRST_VRS + index}:$label" }
        val size = maxOf(first.total, volume.total)
        return buildString {
            append("Disc volume check: source=").append(source)
            append(" size=").append(size)
            append(" head=").append(head(first.bytes)).append('/').append(first.bytes.size)
            if (first.status != 0) append(" head_status=").append(first.status)
            if (first.error.isNotEmpty()) append(" head_error=").append(first.error)
            append(" vrs=").append(if (labels.isEmpty()) "none" else labels.joinToString(","))
            append(" vrs_bytes=").append(volume.bytes.size).append('/').append(VRS_SECTORS * SECTOR)
            if (volume.status != 0) append(" vrs_status=").append(volume.status)
            if (volume.error.isNotEmpty()) append(" vrs_error=").append(volume.error)
            append(" vrs_sha=").append(digest)
        }
    }

    /** What a file named .iso turned out to hold when no disc could be opened in it. */
    enum class Contents { UNKNOWN, FILM, NOT_A_DISC, BLANK }

    /** A 526 MB .iso without a single volume marker, called a loading failure "with no specific cause".
     * Says something only when both places were read whole and hold no marker of a disc. */
    fun contents(first: Read, volume: Read): Contents {
        fun whole(read: Read, length: Int) = read.error.isEmpty() && read.status in setOf(0, 200, 206) && read.bytes.size == length
        if (!whole(first, SECTOR) || !whole(volume, VRS_SECTORS * SECTOR)) return Contents.UNKNOWN
        val labels = sectors(volume.bytes)
        return when {
            labels.any { it in IDENTIFIERS } -> Contents.UNKNOWN
            Mp4BoxCheck.kind(first.bytes) in FILMS -> Contents.FILM
            head(first.bytes) == "zero" && labels.all { it == "zero" } -> Contents.BLANK
            else -> Contents.NOT_A_DISC
        }
    }
    private val FILMS = setOf("mp4_box", "ebml", "mpeg_ts", "m2ts", "mpeg_ps", "riff", "asf", "flv")

    fun inspect(path: String, timeoutMs: Int = 4000): String = examine(path, timeoutMs).first

    /** [path] is what the preflight read: a file path, fd://N, or a loopback/HTTP URL. */
    fun examine(path: String, timeoutMs: Int = 4000): Pair<String, Contents> = runCatching {
        val reader: (Long, Int) -> Read
        val source: String
        when {
            path.startsWith("http://") || path.startsWith("https://") -> {
                source = if (Regex("^http://(127\\.0\\.0\\.1|localhost)[:/]").containsMatchIn(path)) "loopback" else "http"
                reader = { offset, length -> http(path, offset, length, timeoutMs) }
            }
            path.startsWith("fd://") -> {
                source = "descriptor"
                reader = { offset, length -> file(File("/proc/self/fd/" + path.removePrefix("fd://")), offset, length) }
            }
            else -> { source = "file"; reader = { offset, length -> file(File(path), offset, length) } }
        }
        val first = reader(0, SECTOR)
        val volume = reader(FIRST_VRS.toLong() * SECTOR, VRS_SECTORS * SECTOR)
        describe(source, first, volume) to contents(first, volume)
    }.getOrElse { "Disc volume check unavailable: ${it.javaClass.simpleName}" to Contents.UNKNOWN }

    private fun failure(error: Throwable) = error.javaClass.simpleName.ifEmpty { "error" } + errno(error).let { if (it.isEmpty()) "" else " $it" }
    /** The system's own name for why a file could not be opened ("open failed: EACCES (Permission denied)"); "" when it gave none. */
    internal fun errno(error: Throwable): String = generateSequence(error) { it.cause }.take(4)
        .firstNotNullOfOrNull { Regex("\\b(E[A-Z0-9]{2,15})\\b(?= \\()").find(it.message.orEmpty())?.groupValues?.get(1) }.orEmpty()

    internal fun file(target: File, offset: Long, length: Int): Read = try {
        RandomAccessFile(target, "r").use { file ->
            val total = runCatching { file.length() }.getOrDefault(-1L)
            if (offset >= total && total >= 0) return Read(ByteArray(0), total = total)
            file.seek(offset)
            Read(fill(length) { buffer, at, count -> file.read(buffer, at, count) }, total = total)
        }
    } catch (error: Exception) { Read(ByteArray(0), error = failure(error)) }

    internal fun http(url: String, offset: Long, length: Int, timeoutMs: Int): Read {
        val connection = URL(url).openConnection(Proxy.NO_PROXY) as HttpURLConnection
        return try {
            connection.connectTimeout = timeoutMs; connection.readTimeout = timeoutMs
            connection.instanceFollowRedirects = true
            connection.setRequestProperty("Range", "bytes=$offset-${offset + length - 1}")
            connection.setRequestProperty("Accept-Encoding", "identity")
            val status = connection.responseCode
            val total = connection.getHeaderField("Content-Range")?.substringAfterLast('/')?.toLongOrNull()
                ?: if (status == 200) connection.contentLengthLong else -1L
            if (status != 206 && status != 200) return Read(ByteArray(0), status, total)
            // A 200 ignores the range; skip to the requested offset ourselves.
            val bytes = connection.inputStream.use { input ->
                if (status == 200 && !skip(input, offset)) ByteArray(0)
                else fill(length) { buffer, at, count -> input.read(buffer, at, count) }
            }
            Read(bytes, status, total)
        } catch (error: Exception) { Read(ByteArray(0), error = failure(error)) }
        finally { connection.disconnect() }
    }

    private fun skip(input: InputStream, count: Long): Boolean {
        var left = count
        val scratch = ByteArray(8192)
        while (left > 0) {
            val read = input.read(scratch, 0, minOf(scratch.size.toLong(), left).toInt())
            if (read < 0) return false
            left -= read
        }
        return true
    }

    private inline fun fill(length: Int, read: (ByteArray, Int, Int) -> Int): ByteArray {
        val buffer = ByteArray(length)
        var filled = 0
        while (filled < length) {
            val count = read(buffer, filled, length - filled)
            if (count < 0) break
            filled += count
        }
        return if (filled == length) buffer else buffer.copyOf(filled)
    }
}
