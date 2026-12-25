package org.vrpassthroughplayer.plugin

import java.io.IOException
import java.io.InputStream
import java.net.HttpURLConnection
import java.net.InetSocketAddress
import java.net.Proxy
import java.net.URI
import java.net.URLEncoder
import org.json.JSONArray
import org.json.JSONObject

/** Where one file is read, with the headers of its own server. Drives are read directly, as films on them are;
 * [route] is the "host:port" of the proxy that the player chose for another address. */
internal class DiscLink(val url: String, val headers: Map<String, String> = emptyMap(), val route: String = "")

/** Servers send addresses with spaces and with letters as they are; one byte came as one character. */
private fun onward(from: URI, address: String): URI = try {
    from.resolve(address.map { if (it in '!'..'~' && it !in "\"<>\\^`{|}") it.toString() else "%%%02X".format(it.code and 255) }.joinToString(""))
} catch (_: IllegalArgumentException) { throw IOException("Disc redirect") }

internal fun discConnection(link: DiscLink, range: String = "", timeout: Int = 30000): HttpURLConnection {
    val origin = URI(link.url)
    var at = origin
    val through = if (link.route.isEmpty()) Proxy.NO_PROXY else
        Proxy(Proxy.Type.HTTP, InetSocketAddress(link.route.substringBeforeLast(':'), link.route.substringAfterLast(':').toInt()))
    repeat(6) {
        val url = at.toURL()
        val connection = url.openConnection(through) as? HttpURLConnection ?: throw IOException("Disc address")
        connection.connectTimeout = 10000
        connection.readTimeout = timeout
        connection.useCaches = false
        connection.instanceFollowRedirects = false
        connection.setRequestProperty("Accept-Encoding", "identity")
        if (range.isNotEmpty()) connection.setRequestProperty("Range", range)
        // A server often sends a file's reader on to where it is kept. The password stays with the server.
        if (at.scheme == origin.scheme && at.authority == origin.authority) link.headers.forEach(connection::setRequestProperty)
        val status = try { connection.responseCode } catch (error: IOException) { connection.disconnect(); throw error }
        if (status !in intArrayOf(301, 302, 303, 307, 308)) return connection
        val next = connection.getHeaderField("Location").orEmpty()
        connection.disconnect()
        at = onward(at, next)
        if (next.isEmpty() || at.scheme != "http" && at.scheme != "https") throw IOException("Disc redirect")
    }
    throw IOException("Disc redirects")
}

/** A file read in ranges over one connection for as long as it is read in order. [link] is asked again,
 * with true, when an address stopped working. */
internal class DiscPart(override val size: Long, private val link: (Boolean) -> DiscLink) : StreamSource {
    private var known: DiscLink? = null
    @Volatile private var closed = false
    @Synchronized private fun address(again: Boolean): DiscLink = (if (again) null else known) ?: link(again).also { known = it }

    override fun open(): StreamSource.Reader = object : StreamSource.Reader {
        private var connection: HttpURLConnection? = null
        private var input: InputStream? = null
        private var at = -1L
        private fun drop() { runCatching { connection?.disconnect() }; connection = null; input = null }
        private fun begin(offset: Long, again: Boolean) {
            drop()
            val answer = discConnection(address(again), "bytes=$offset-")
            connection = answer
            val whole = answer.responseCode == 200 && offset == 0L && answer.contentLengthLong == size
            val part = answer.responseCode == 206 && answer.getHeaderField("Content-Range") == "bytes $offset-${size - 1}/$size"
            if (!whole && !part) { drop(); throw IOException("Disc file answer") }
            input = answer.inputStream
            at = offset
        }
        override fun read(offset: Long, buffer: ByteArray, length: Int): Int {
            var tries = 0
            while (true) try {
                if (closed) throw IOException("Request cancelled")
                if (input == null || at != offset) begin(offset, tries > 0)
                val n = input!!.read(buffer, 0, minOf(length.toLong(), size - offset).toInt())
                if (n <= 0) throw IOException("Disc file ended early")
                at += n
                return n
            } catch (error: IOException) {
                drop()
                if (closed || ++tries > 2) throw error
                Thread.sleep(300L * tries)
            }
        }
        override fun close() = drop()
    }
    override fun close() { closed = true }
}

/** A disc's folder on a drive: the drive helper lists it and says where each file is read. */
internal class DriveDisc(private val door: String) : BlurayFolderImage.Folder {
    private val sizes = java.util.concurrent.ConcurrentHashMap<String, Long>()
    private fun ask(what: String, path: String): String {
        val answer = discConnection(DiscLink("$door/$what?path=" + URLEncoder.encode(path, "UTF-8")), timeout = 100000)
        try {
            if (answer.responseCode != 200) throw IOException("Disc folder " + answer.responseCode)
            return answer.inputStream.use { it.readBytes() }.toString(Charsets.UTF_8)
        } finally { answer.disconnect() }
    }
    override fun list(path: String): List<BlurayFolderImage.Item> = discRows(JSONArray(ask("list", path)), path, sizes)
    override fun open(path: String): StreamSource = DiscPart(sizes.getValue(path)) { DiscLink(JSONObject(ask("open", path)).getString("url")) }
}

/** The same on a server that lists its folders to the player and serves files by their path. */
internal class ServedDisc(private val tree: JSONObject, private val base: String, private val headers: Map<String, String>) : BlurayFolderImage.Folder {
    private val sizes = java.util.concurrent.ConcurrentHashMap<String, Long>()
    override fun list(path: String) = tree.optJSONArray(path)?.let { discRows(it, path, sizes) }
    override fun open(path: String): StreamSource {
        val inside = path.split('/').joinToString("/") { URLEncoder.encode(it, "UTF-8").replace("+", "%20") }
        return DiscPart(sizes.getValue(path)) { DiscLink("$base/$inside", headers) }
    }
}

private fun discRows(rows: JSONArray, path: String, sizes: MutableMap<String, Long>) = (0 until rows.length()).map(rows::getJSONObject).map {
    val name = it.getString("name")
    if (!it.optBoolean("folder")) sizes[if (path.isEmpty()) name else "$path/$name"] = it.optLong("size")
    BlurayFolderImage.Item(name, it.optLong("size"), it.optBoolean("folder"))
}
