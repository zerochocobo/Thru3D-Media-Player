package org.vrpassthroughplayer.plugin

import java.io.Closeable
import java.io.File
import java.io.InputStream
import java.net.URI

/** Session-owned UTF-8 leases. Re-encoding always starts from original bytes
 * and publishes a new immutable location, shared by display and narration. */
internal class SubtitleTextSources(private val detect: (ByteArray) -> List<SubtitleEncoding.Guess>) : Closeable {
    class Descriptor(val location: String, private val owner: Closeable) {
        fun release() { runCatching { owner.close() } }
    }
    data class Entry(val original: ByteArray, val track: SidecarSubtitles.Track,
                     val encoding: String, val choice: String, val identity: String, val decodedSize: Int,
                     val descriptor: Descriptor? = null)
    private val entries = LinkedHashMap<String, Entry>()
    private var server: LocalStreamServer? = null
    @Volatile private var descriptors: ((ByteArray) -> Descriptor)? = null
    @Volatile private var pictures: PictureSubtitles? = null
    private val pictureFiles = HashMap<String, Descriptor>() // no text, so nothing to re-encode
    private var closed = false
    /** Select before the first track. A failed descriptor must never fall back to a proxied URL. */
    @Synchronized fun useDescriptors(create: (ByteArray) -> Descriptor) {
        check(!closed && server == null && entries.isEmpty())
        descriptors = create
    }
    fun usePictures(files: PictureSubtitles) { pictures = files }
    @Synchronized fun get(url: String): Entry? = entries[url]
    /** [sibling] opens the same file under another extension: the other half of an IDX and its SUB. */
    fun prepare(track: SidecarSubtitles.Track, stopped: () -> Boolean = { false },
                sibling: (String) -> SidecarSubtitles.Track? = { null }): SidecarSubtitles.Track {
        val files = pictures
        val half = { extension: String -> sibling(extension)?.location ?: error("Half of the subtitle is missing") }
        if (files != null) when (filename(track.location).ifBlank { track.title }.substringAfterLast('.').lowercase()) {
            "sup" -> return keep(track, files.sup(track.location, stopped))
            "idx" -> return keep(track, files.pair(track.location, half("sub"), stopped))
            "sub" -> if (PictureSubtitles.binarySub(track.location)) return keep(track, files.pair(half("idx"), track.location, stopped))
        }
        val raw = read(track.location)
        return publish(raw, track, "auto", filename(track.location).ifBlank { track.title })
    }
    private fun keep(track: SidecarSubtitles.Track, file: Descriptor): SidecarSubtitles.Track = synchronized(this) {
        if (closed) { file.release(); error("Subtitles closed") }
        pictureFiles[file.location] = file
        track.copy(location = file.location)
    }
    fun recode(url: String, choice: String): SidecarSubtitles.Track {
        val entry = get(url) ?: error("Subtitle unavailable")
        return publish(entry.original, entry.track, choice, entry.identity)
    }
    private fun publish(raw: ByteArray, track: SidecarSubtitles.Track, choice: String, identity: String): SidecarSubtitles.Track {
        val decoded = SubtitleEncoding.decode(raw, choice, track.language, detect).let { text ->
            SubtitleConversion.webVtt(identity, text.bytes.toString(Charsets.UTF_8))?.let { text.copy(bytes = it.toByteArray()) } ?: text
        }
        // A descriptor may require disk I/O on Android 10. Keep status reads off that wait.
        val bytes = decoded.bytes
        val descriptor = descriptors?.invoke(bytes)
        try {
            synchronized(this) {
                check(!closed)
                require(entries.size < 64 && entries.values.sumOf { it.original.size.toLong() + it.decodedSize } + raw.size + bytes.size <= 64L * 1024 * 1024)
                val location = descriptor?.location ?: publishHttp(bytes, identity)
                val normalized = track.copy(location = location)
                entries[location] = Entry(raw, normalized, decoded.charset, choice, identity, bytes.size, descriptor)
                return normalized
            }
        } catch (e: Exception) {
            descriptor?.release()
            throw e
        }
    }
    private fun publishHttp(bytes: ByteArray, identity: String): String {
        val source = object : StreamSource {
            override val size = bytes.size.toLong()
            override fun open() = object : StreamSource.Reader {
                override fun read(offset: Long, buffer: ByteArray, length: Int): Int {
                    require(offset >= 0 && length in 1..buffer.size)
                    if (offset >= bytes.size) return -1
                    val count = minOf(length, bytes.size - offset.toInt())
                    bytes.copyInto(buffer, 0, offset.toInt(), offset.toInt() + count)
                    return count
                }
                override fun close() {}
            }
        }
        val stream = server ?: LocalStreamServer().also { server = it }
        return stream.publish(source, identity)
    }
    @Synchronized fun release(url: String) {
        pictureFiles.remove(url)?.release()
        val entry = entries.remove(url) ?: return
        entry.descriptor?.release()
        server?.revoke(url)
    }
    @Synchronized override fun close() {
        closed = true
        entries.values.forEach { it.descriptor?.release() }
        entries.clear()
        pictureFiles.values.forEach { it.release() }
        pictureFiles.clear()
        server?.close()
        server = null
    }
    companion object {
        private fun filename(location: String): String = if (location.startsWith("http://"))
            URI(location).path.substringAfterLast('/') else File(location).name
        fun read(location: String): ByteArray = stream(location, SubtitleEncoding.MAX_BYTES.toLong()).use(::bounded)
        /** From the start, for a file of at most [limit] bytes as far as its source says. */
        fun stream(location: String, limit: Long): InputStream {
            if (!location.contains("://")) return File(location).inputStream()
            val uri = URI(location)
            // Raw network subtitles already have an authenticated, scoped loopback lease.
            require(uri.scheme == "http" && uri.host == "127.0.0.1" && uri.userInfo == null)
            val connection = uri.toURL().openMediaConnection()
            connection.connectTimeout = 3000; connection.readTimeout = 8000
            connection.instanceFollowRedirects = false
            return try {
                require(connection.responseCode == 200 && connection.contentLengthLong <= limit)
                object : java.io.FilterInputStream(connection.inputStream) {
                    override fun close() { try { super.close() } finally { connection.disconnect() } }
                }
            } catch (error: Exception) { connection.disconnect(); throw error }
        }
        private fun bounded(input: InputStream): ByteArray {
            val output = java.io.ByteArrayOutputStream()
            val buffer = ByteArray(8192)
            while (true) {
                val count = input.read(buffer)
                if (count < 0) break
                require(output.size() + count <= SubtitleEncoding.MAX_BYTES)
                output.write(buffer, 0, count)
            }
            val bytes = output.toByteArray()
            require(bytes.isNotEmpty() && bytes.size <= SubtitleEncoding.MAX_BYTES)
            return bytes
        }
    }
}
