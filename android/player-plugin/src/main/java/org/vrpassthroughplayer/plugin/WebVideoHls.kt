package org.vrpassthroughplayer.plugin

import java.io.Closeable
import java.io.EOFException
import java.net.URI
import java.util.LinkedHashMap

/** VOD manifests and their resources remain behind the existing random-token loopback server. */
internal class WebVideoHls(private val server: LocalStreamServer, private val strictOriginHeaders: Boolean = false,
    policy: ProxyPolicy = NetworkProxy.playback) : Closeable {
    private val http = RemoteMediaHttp(policy = policy)
    private val published = ArrayList<String>()
    private val manifests = HashMap<URI, String>()
    private val visiting = HashSet<URI>()
    private data class ResourceIdentity(val uri: URI, val headers: Map<String, String>, val key: Boolean)
    private val resourceUrls = HashMap<ResourceIdentity, String>()
    private val cache = LinkedHashMap<ResourceIdentity, ByteArray>(16, .75f, true)
    private var cachedBytes = 0L
    private val transfers = java.util.concurrent.Semaphore(2)
    @Volatile private var closed = false
    private var browserHeaders: WebVideoRequestHeaders? = null
    private var initialManifest: Pair<URI, ByteArray>? = null
    private var selectedTrack: WebVideoTrack? = null
    private var iqiyiResources: WebVideoIqiyiResources? = null

    fun prepare(track: WebVideoTrack): String {
        selectedTrack = track
        browserHeaders = track.browserHeaders
        initialManifest = track.browserManifest?.let { (track.browserManifestBase ?: track.url) to it.toByteArray(Charsets.UTF_8) }
        iqiyiResources=track.browserIqiyi?.let { WebVideoIqiyiResources(it,track.browserManifest ?: error("Missing selected timeline")) }
        return manifest(track.url, track.headers, 0)
    }

    private fun bytes(uri: URI, headers: Map<String, String>, limit: Int): Pair<URI, ByteArray> {
        check(!closed)
        initialManifest?.takeIf { selectedTrack?.url == uri }?.let { require(it.second.size <= limit); return it }
        check(transfers.tryAcquire(30, java.util.concurrent.TimeUnit.SECONDS)) { "Media transfer busy" }
        try { return fetch(uri, headers, limit) } finally { transfers.release() }
    }

    private fun fetch(uri: URI, headers: Map<String, String>, limit: Int): Pair<URI, ByteArray> {
        // Some headset network paths cut connections in short bursts (Quest 3, 2026-10-29: a
        // resolved Niconico playlist failed on one timeout). Request a complete resource again a
        // little later; a site's own answer (an HTTP status) is final.
        val started = System.nanoTime()
        var attempt = 0
        while (true) {
            try { return fetchOnce(uri, headers, limit) } catch (error: Exception) {
                val transport = error is java.io.IOException || (error is MediaServerFailure && error.transportError.isNotEmpty())
                if (!transport || ++attempt > 2 || closed || System.nanoTime() - started > 20_000_000_000L) throw error
                Thread.sleep(1500L * attempt)
            }
        }
    }

    private fun fetchOnce(uri: URI, headers: Map<String, String>, limit: Int): Pair<URI, ByteArray> {
        val resources=iqiyiResources
        if(resources!=null) {
            val scoped: (URI)->Map<String,String> = { target -> headersFor(uri,target,headers) }
            val target=resources.target(uri,scoped) { endpoint,requestHeaders,_ -> fetchResource(endpoint,requestHeaders,128*1024) }
            val result=fetchResource(target,scoped(target),limit)
            require(result.second.size.toLong()==resources.expected(uri)) { "Incomplete selected resource" }
            return result
        }
        return fetchResource(uri,headers,limit)
    }
    private fun fetchResource(uri: URI,headers: Map<String,String>,limit: Int): Pair<URI,ByteArray> {
        check(!closed)
        // Complete bounded resources: dynamic playlist endpoints may implement Range incorrectly.
        val c = http.open(uri, "", headers)
        try {
            val declaredLength = c.contentLengthLong
            require(declaredLength <= limit) { "Media resource exceeds limit" }
            val body = c.inputStream.use { input ->
                val out = java.io.ByteArrayOutputStream()
                val buffer = ByteArray(32768)
                while (true) {
                    check(!closed && !Thread.currentThread().isInterrupted)
                    val n = input.read(buffer)
                    if (n < 0) break
                    require(out.size() + n <= limit) { "Media resource exceeds limit" }
                    out.write(buffer, 0, n)
                }
                out.toByteArray()
            }
            // Some HTTP clients report a clean EOF even when the server sends only part of the body.
            if (declaredLength >= 0 && body.size.toLong() != declaredLength) throw EOFException("Incomplete media resource")
            // A bounded response containing only a prefix is not a complete segment/manifest.
            if (c.responseCode == 206) {
                val range = Regex("bytes 0-([0-9]+)/([0-9]+)").matchEntire(c.getHeaderField("Content-Range").orEmpty())
                require(range != null && range.groupValues[1].toLongOrNull() == body.size.toLong() - 1 &&
                    range.groupValues[2].toLongOrNull() == body.size.toLong()) { "Incomplete media resource" }
            }
            return c.url.toURI() to body
        } finally { http.release(c) }
    }

    private fun headersFor(origin: URI, target: URI, headers: Map<String, String>): Map<String, String> {
        browserHeaders?.let { return it.forUrl(target, headers) }
        fun port(uri: URI) = if (uri.port >= 0) uri.port else if (uri.scheme == "https") 443 else 80
        val same = origin.scheme == target.scheme && origin.host.equals(target.host, true) && port(origin) == port(target)
        val publicHeaders = if (strictOriginHeaders) setOf("user-agent", "accept", "accept-language")
            else setOf("user-agent", "accept", "accept-language", "referer", "origin")
        return if (same) headers else headers.filterKeys { it.lowercase() in publicHeaders }
    }

    private fun resolve(base: URI, value: String): URI = base.resolve(value).also {
        require(it.scheme in setOf("http", "https") && !it.host.isNullOrEmpty() && it.rawUserInfo == null && it.fragment == null)
        require(it.toString().length <= 16384)
    }

    @Synchronized private fun publish(source: StreamSource, name: String): String {
        check(!closed && published.size < 30000) { "Manifest resource limit" }
        return server.publish(source, name).also(published::add)
    }

    @Synchronized private fun resource(uri: URI, headers: Map<String, String>, key: Boolean = false): String {
        check(!closed)
        val identity = ResourceIdentity(uri, headers.toMap(), key)
        resourceUrls[identity]?.let { return it }
        // YouTube 4K60 segments run 16-24 MB (VP9 SDR and HDR, 5-7 s each, 2026-12); 64 MiB keeps the
        // bound with two transfers at a time.
        val limit = if (key) 16 else 64 * 1024 * 1024
        val source = object : StreamSource {
            private var length = -1L
            @Synchronized fun load(): ByteArray {
                check(!closed)
                val data = synchronized(cache) { cache[identity] } ?: bytes(uri, identity.headers, limit).second.also { data ->
                    require(data.isNotEmpty() && (!key || data.size == 16)) { "Invalid media resource" }
                    synchronized(cache) {
                        check(!closed)
                        cache.remove(identity)?.let { cachedBytes -= it.size }
                        if (data.size <= 32 * 1024 * 1024) { cache[identity] = data; cachedBytes += data.size }
                        while (cachedBytes > 32 * 1024 * 1024) {
                            val first = cache.entries.iterator(); cachedBytes -= first.next().value.size; first.remove()
                        }
                    }
                }
                require(length == -1L || length == data.size.toLong()) { "Media representation changed" }
                length = data.size.toLong()
                return data
            }
            override val size: Long get() = load().size.toLong()
            override fun open(): StreamSource.Reader {
                val data = load()
                return object : StreamSource.Reader {
                    override fun read(offset: Long, buffer: ByteArray, length: Int): Int {
                        check(!closed)
                        if (offset >= data.size) return -1
                        require(offset >= 0)
                        val n = minOf(length, data.size - offset.toInt())
                        data.copyInto(buffer, 0, offset.toInt(), offset.toInt() + n)
                        return n
                    }
                    override fun close() {}
                }
            }
        }
        val ext = uri.path.substringAfterLast('.', "").takeIf { it in setOf("ts", "mp4", "m4s", "aac", "mp3", "key") } ?: if (key) "key" else "ts"
        // Implicit byte ranges require repeated references to keep the same URI.
        // Sharing the source also serializes cache misses for this exact request.
        return publish(source, "resource.$ext").also { resourceUrls[identity] = it }
    }

    private fun manifest(uri: URI, headers: Map<String, String>, depth: Int): String {
        manifests[uri]?.let { return it }
        require(depth <= 4 && manifests.size < 64 && visiting.add(uri)) { "Invalid manifest graph" }
        try {
            val (base, body) = bytes(uri, headers, 2 * 1024 * 1024)
            val lines = body.toString(Charsets.UTF_8).removePrefix("\uFEFF").lineSequence().map(String::trim).toList()
            require(lines.firstOrNull() == "#EXTM3U") { "Invalid HLS manifest" }
            val master = lines.any { it.startsWith("#EXT-X-STREAM-INF:") }
            require(master || lines.contains("#EXT-X-ENDLIST")) { "Live video stays in the browser" }
            require(lines.none { it.startsWith("#EXT-X-DEFINE:") }) { "Variable manifests are not supported" }
            val safeHeaders = headersFor(uri, base, headers)
            var nextManifest = false
            val rewritten = lines.map { line ->
                when {
                    line.startsWith("#EXT-X-STREAM-INF:") -> { nextManifest = true; line }
                    line.startsWith("#EXT-X-KEY:") || line.startsWith("#EXT-X-SESSION-KEY:") -> {
                        require(Regex("(?:[:,])METHOD=(?:NONE|AES-128)(?:,|$)").containsMatchIn(line) &&
                            (!line.contains("KEYFORMAT=") || line.contains("KEYFORMAT=\"identity\""))) { "Protected media stays in the browser" }
                        rewriteUris(line, base) { target -> resource(target, headersFor(base, target, safeHeaders), true) }
                    }
                    line.startsWith("#EXT-X-MEDIA:") || line.startsWith("#EXT-X-I-FRAME-STREAM-INF:") ->
                        rewriteUris(line, base) { target -> manifest(target, headersFor(base, target, safeHeaders), depth + 1) }
                    line.startsWith("#EXT-X-MAP:") ->
                        rewriteUris(line, base) { target -> resource(target, headersFor(base, target, safeHeaders)) }
                    // Observed Mango HEVC adds an inline MP4 init beside the standard
                    // map. Decode only this vendor field, behind the same local lease.
                    line.startsWith("#EXT-MGTV-X-MAP:") ->
                        rewriteUris(line, base, inlineMap=true) { target -> resource(target, headersFor(base, target, safeHeaders)) }
                    line.startsWith('#') -> {
                        // Never leave unhandled network locations for FFmpeg to fetch directly.
                        require(!line.contains("URI=")) { "Unsupported manifest reference" }; line
                    }
                    line.isEmpty() -> line
                    else -> {
                        val target = resolve(base, line)
                        if (nextManifest) { nextManifest = false; manifest(target, headersFor(base, target, safeHeaders), depth + 1) }
                        else resource(target, headersFor(base, target, safeHeaders))
                    }
                }
            }.joinToString("\n", postfix = "\n").toByteArray()
            require(!nextManifest) { "Incomplete manifest" }
            return publish(ByteSource(rewritten), "playlist.m3u8").also { manifests[uri] = it }
        } finally { visiting.remove(uri) }
    }

    private fun inlineInitialization(value: String): String {
        val prefix="data:video/mp4;base64,"
        require(value.startsWith(prefix) && value.length<=350000) { "Unsupported inline initialization" }
        val encoded=value.removePrefix(prefix)
        val data=java.util.Base64.getDecoder().decode(encoded)
        require(data.isNotEmpty() && data.size<=256*1024 && java.util.Base64.getEncoder().encodeToString(data)==encoded) { "Invalid inline initialization" }
        val container=WebVideoContainer.parse(data) ?: error("Unverified inline initialization")
        val expected=selectedTrack ?: error("Missing selected track")
        require(container.video!="none" && container.width==expected.width && container.height==expected.height &&
            container.video==expected.videoCodec && container.audio==expected.audioCodec) { "Inline initialization differs from selected track" }
        return publish(ByteSource(data),"init.mp4")
    }
    private fun rewriteUris(line: String, base: URI, inlineMap: Boolean=false, rewrite: (URI) -> String): String {
        val pattern = Regex("URI=\"([^\"]+)\"")
        require(!line.contains("URI=") || pattern.containsMatchIn(line)) { "Invalid manifest URI" }
        return pattern.replace(line) {
            val value=it.groupValues[1]
            val local=if(inlineMap && value.startsWith("data:")) inlineInitialization(value) else rewrite(resolve(base,value))
            "URI=\"$local\""
        }
    }

    private class ByteSource(private val data: ByteArray) : StreamSource {
        override val size = data.size.toLong()
        override fun open() = object : StreamSource.Reader {
            override fun read(offset: Long, buffer: ByteArray, length: Int): Int {
                if (offset >= data.size) return -1
                require(offset >= 0)
                val n = minOf(length, data.size - offset.toInt()); data.copyInto(buffer, 0, offset.toInt(), offset.toInt() + n); return n
            }
            override fun close() {}
        }
    }
    override fun close() {
        iqiyiResources?.close();iqiyiResources=null
        selectedTrack = null
        initialManifest = null
        val leases = synchronized(this) { closed = true; resourceUrls.clear(); published.toList().also { published.clear() } }
        http.close()
        leases.forEach(server::revoke)
        synchronized(cache) { cache.clear(); cachedBytes = 0 }
    }
}
