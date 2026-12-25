package org.vrpassthroughplayer.plugin

import java.io.BufferedInputStream
import java.io.Closeable
import java.net.InetAddress
import java.net.ServerSocket
import java.net.Socket
import java.security.SecureRandom
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import org.json.JSONArray
import org.json.JSONObject

/** The names WebBrowser.kt uses for Gecko's side of the extension, over the WebView2 bridge. */
internal object WebExtension {
    class Sender(val url: String, val isTopLevel: Boolean)
    class Port(val sender: Sender, private val send: (JSONObject) -> Unit) { fun postMessage(message: JSONObject) = send(message) }
}
/** Youku's certificate check is for headsets; WebView2 is a desktop browser already. */
internal object WebBrowserWidevine { fun youku(url: String) = false; fun ready() = false }
internal object DouyinPlaybackLog { fun document(url: String) = false }

/** Loopback Range server for the chosen tracks and their playlists. */
internal class LocalStreamServer : Closeable {
    private val socket = ServerSocket(0, 16, InetAddress.getByName("127.0.0.1"))
    private val sources = ConcurrentHashMap<String, StreamSource>()
    private val clients = ConcurrentHashMap.newKeySet<Socket>()
    private val pool = Executors.newCachedThreadPool { Thread(it, "WebStream").apply { isDaemon = true } }
    private val random = SecureRandom()
    @Volatile private var closed = false
    init {
        pool.execute {
            while (!closed) {
                val client = try { socket.accept() } catch (_: Exception) { break }
                clients.add(client)
                if (closed) client.close() else pool.execute { serve(client) }
            }
        }
    }
    @Synchronized fun publish(source: StreamSource, name: String): String {
        check(!closed)
        val key = ByteArray(16).also(random::nextBytes).joinToString("") { "%02x".format(it) }
        sources[key] = source
        return "http://127.0.0.1:${socket.localPort}/$key/" + java.net.URLEncoder.encode(name, "UTF-8").replace("+", "%20")
    }
    private fun key(url: String) = url.substringAfter("127.0.0.1:").substringAfter('/').substringBefore('/')
    fun source(url: String): StreamSource? = sources[key(url)]
    fun revoke(url: String) { sources.remove(key(url))?.close() }
    private fun line(input: BufferedInputStream): String? {
        val text = StringBuilder()
        while (text.length < 16384) {
            val c = input.read()
            if (c < 0) return null
            if (c == '\n'.code) return text.toString().trimEnd('\r')
            text.append(c.toChar())
        }
        return null
    }
    private fun serve(client: Socket) {
        try {
            client.use {
                client.soTimeout = 30000
                val input = BufferedInputStream(client.getInputStream())
                val output = client.getOutputStream()
                val request = line(input)?.split(' ') ?: return
                var range = ""
                while (true) {
                    val header = line(input) ?: return
                    if (header.isEmpty()) break
                    if (header.startsWith("range:", true)) range = header.substringAfter(':').trim()
                }
                fun head(status: String, fields: String = "Content-Length: 0\r\n") =
                    output.write("HTTP/1.1 $status\r\n${fields}Connection: close\r\n\r\n".toByteArray())
                if (request.size < 3 || request[0] !in setOf("GET", "HEAD")) return head("405 Method Not Allowed")
                val registered = sources[request[1].trimStart('/').substringBefore('/')] ?: return head("404 Not Found")
                val source = try { (registered as? StreamSnapshotSource)?.snapshot() ?: registered }
                    catch (_: Exception) { return head("502 Bad Gateway") }
                val size = source.size
                if (size < 0) return head("502 Bad Gateway")
                val match = Regex("bytes=(\\d*)-(\\d*)").matchEntire(range)
                var start = 0L
                var end = size - 1
                if (match != null) {
                    val (first, last) = match.destructured
                    if (first.isEmpty()) start = maxOf(0, size - (last.toLongOrNull() ?: 0))
                    else { start = first.toLong(); if (last.isNotEmpty()) end = minOf(end, last.toLong()) }
                    if (start > end) return head("416 Range Not Satisfiable", "Content-Range: bytes */$size\r\nContent-Length: 0\r\n")
                }
                val fields = "Content-Type: application/octet-stream\r\nAccept-Ranges: bytes\r\nContent-Length: ${end - start + 1}\r\n" +
                    if (match != null) "Content-Range: bytes $start-$end/$size\r\n" else ""
                val status = if (match != null) "206 Partial Content" else "200 OK"
                if (request[0] == "HEAD" || size == 0L) return head(status, fields)
                source.open().use { reader ->
                    if (reader is BoundedStreamReader) reader.setRangeEnd(end)
                    val buffer = ByteArray(256 * 1024)
                    var offset = start
                    var sent = false
                    while (offset <= end && !closed) {
                        val count = try { reader.read(offset, buffer, minOf(buffer.size.toLong(), end - offset + 1).toInt()) }
                            catch (error: Exception) { if (!sent) head("502 Bad Gateway"); return }
                        if (count <= 0) { if (!sent) head("502 Bad Gateway"); return }
                        if (!sent) { head(status, fields); sent = true }
                        output.write(buffer, 0, count)
                        offset += count
                    }
                    output.flush()
                }
            }
        } catch (_: java.io.IOException) {
            // A seek closes the connection it no longer needs.
        } finally { clients.remove(client) }
    }
    override fun close() {
        closed = true
        socket.close()
        clients.forEach { runCatching { it.close() } }
        sources.values.toSet().forEach { runCatching { it.close() } }
        sources.clear()
        pool.shutdownNow()
    }
}

/** One browser's adapter session: page reports in, port commands and selected streams out. */
internal class WindowsWeb : AutoCloseable {
    init {
        // WebView2 follows the Windows proxy when none is set in the player. Signed
        // addresses have to leave through the same route as the page that got them.
        System.setProperty("java.net.useSystemProxies", "true")
    }
    private val sites = WebSites()
    private val ports = HashMap<String, Pair<Int, WebExtension.Port>>()
    private val outbox = ArrayList<JSONObject>()
    private var server: LocalStreamServer? = null
    private val streams = WebVideoStreams { synchronized(this) { server ?: LocalStreamServer().also { server = it } } }
    /** The page's own sign-in, taken from its window's browser when the button was pressed: a private window's
     *  from the private profile, and nothing else stands in for it. Memory only. */
    private var session = JSONArray()
    private val resolver = WebVideoResolver(streams::remember, { synchronized(this) { session } }, { sites.media(it, "") },
        { url, selection -> sites.media(url, selection) }, { sites.page() })
    private val opener = Executors.newSingleThreadExecutor { Thread(it, "WebOpen").apply { isDaemon = true } }
    private var opening = 0
    private var opened = JSONObject()

    @Synchronized private fun events(q: JSONObject): JSONObject {
        if (q.optBoolean("reset")) {
            ports.values.forEach { (owner, port) -> sites.disconnect(owner, port) }
            ports.clear(); outbox.clear()
            sites.keep(emptySet())
        }
        q.optJSONArray("tabs")?.let { list -> sites.keep((0 until list.length()).map(list::getInt).toSet()) }
        val tab = sites.focus(q.optInt("tab"), q.optString("url"), q.optString("title"), q.optLong("navigation"), q.optBoolean("active"))
        val list = q.optJSONArray("events") ?: JSONArray()
        for (i in 0 until list.length()) runCatching {
            val event = list.getJSONObject(i)
            val id = event.getString("port")
            when (event.getString("native")) {
                "open" -> {
                    val port = WebExtension.Port(WebExtension.Sender(event.optString("url"), event.optBoolean("top"))) { data ->
                        outbox.add(JSONObject().put("port", id).put("data", data.toString()))
                    }
                    ports.remove(id)?.let { (owner, old) -> sites.disconnect(owner, old) }
                    ports[id] = event.getInt("tab") to port
                    sites.connect(event.getInt("tab"), port, event.optBoolean("private"))
                }
                "message" -> ports[id]?.let { (owner, port) -> sites.message(owner, port, JSONObject(event.getString("data"))) }
                "close" -> ports.remove(id)?.let { (owner, port) -> sites.disconnect(owner, port) }
            }
        }
        (q.optJSONArray("actions") ?: JSONArray()).let { for (i in 0 until it.length()) runCatching { sites.action(it.getJSONObject(i)) } }
        sites.sync()
        val commands = JSONArray(outbox)
        outbox.clear()
        return JSONObject().put("commands", commands).put("state", if (tab.url == "about:blank") JSONObject() else sites.state(tab))
    }
    fun dispatch(q: JSONObject): JSONObject = when (q.getString("op")) {
        "web_events" -> try { events(q) } catch (_: Exception) { JSONObject() } // one bad report must not end a stream
        "web_resolve" -> {
            // "page" asks for the address itself; otherwise only for what the page is playing.
            val page = q.optBoolean("page")
            if (page) { WindowsExtractor.folder = q.getString("runtime"); WindowsExtractor.work = q.getString("work") }
            resolver.cancel()
            synchronized(this) { session = q.optJSONArray("cookies") ?: JSONArray() }
            WindowsDecoders.sizes = null
            JSONObject().put("id", resolver.begin(q.getString("url"), !page, q.optString("selection"), q.optBoolean("direct")))
        }
        "web_status" -> JSONObject().put("result", JSONObject(resolver.snapshot()).also {
            if (it.optString("state") != "resolving") synchronized(this) { session = JSONArray() }
        })
        "web_cancel" -> synchronized(this) {
            resolver.cancel()
            session = JSONArray()
            opening++
            opened.optString("video").takeIf { it.isNotEmpty() }?.let(streams::release)
            opened = JSONObject()
            JSONObject()
        }
        // Opening reads the origin, so page reports must not wait behind it.
        "web_open" -> synchronized(this) {
            val id = ++opening
            opened = JSONObject().put("id", id).put("state", "opening")
            val page = q.getString("uri")
            opener.execute {
                val reply = JSONObject().put("id", id)
                try {
                    var chosen = streams.descriptor(page) ?: error("Expired selection")
                    val video = try { streams.prepare(chosen) } catch (error: Exception) {
                        // The larger YouTube picture was refused: play the one that was checked first.
                        chosen = synchronized(this) { if (id == opening) streams.fallback(page) else null } ?: throw error
                        streams.prepare(chosen)
                    }
                    val audio = streams.audio(page) ?: ""
                    reply.put("state", "ready").put("video", video).put("audio", audio)
                        .put("playlist", chosen.video.transport != "file" && !video.endsWith(".mp4"))
                        .put("audio_playlist", chosen.audio?.let { it.transport != "file" } ?: false && !audio.endsWith(".mp4")).put("live", chosen.video.transport == "live_hls")
                        .put("projection", chosen.projection)
                } catch (error: Exception) { reply.put("state", "error").put("error_code", WebVideoResolver.failureCode(error, "open")) }
                synchronized(this) {
                    if (id == opening) opened = reply else reply.optString("video").takeIf { it.isNotEmpty() }?.let(streams::release)
                }
            }
            JSONObject().put("id", id)
        }
        "web_opened" -> synchronized(this) {
            // The player owns the stream once it has seen it.
            JSONObject().put("result", opened).also { if (opened.optString("state") != "opening") opened = JSONObject() }
        }
        "web_release" -> JSONObject().also { streams.release(q.getString("video")) }
        else -> error("Unknown web request")
    }
    override fun close() {
        resolver.close(); streams.close(); opener.shutdownNow()
        synchronized(this) { server?.close(); server = null }
    }
}
