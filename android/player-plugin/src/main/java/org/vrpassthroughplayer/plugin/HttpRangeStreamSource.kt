package org.vrpassthroughplayer.plugin

import java.io.InputStream
import java.net.HttpURLConnection
import java.net.Proxy
import java.net.URI
import java.util.concurrent.ConcurrentHashMap

internal data class MediaSubtitleLink(val url: URI, val title: String, val extension: String = "srt", val language: String = "")
internal data class MediaAudioLink(val url: URI, val identity: String, val title: String)
internal data class MediaStreamLink(val url: URI, val identity: String,
    val subtitles: List<MediaSubtitleLink> = emptyList(), val audio: List<MediaAudioLink> = emptyList(), val basename: String = "",
    val remote: Boolean = false, val headers: Map<String, String> = emptyMap(),
    val playback: MediaServerPlaybackContext? = null,
    /** Why a remote source is read through its server instead of its own address; a fixed label, or empty. */
    val refusal: String = "",
    /** For a remote source: the same file read through its media server, used when the remote address does not answer. */
    val server: MediaStreamLink? = null,
    /** SUP files beside the film. Large, so only named here; each title is its file name. */
    val pictures: List<MediaSubtitleLink> = emptyList())

/** Authenticated, seekable original-file streaming. Only the local token is given to MPV. */
internal class HttpRangeStreamSource(
    account: MediaServerAccount,
    private val externalVideo: Boolean = false,
    retryInvalidProbe: Boolean = false,
    private val serverVideo: Boolean = false,
    /** Told when a remote source's own address gave no usable response and its server is read instead. */
    private val remoteFailed: (MediaServerFailure) -> Unit = {},
    private val policy: ProxyPolicy = NetworkProxy.playback,
    private val fallbackLog: (String) -> Unit = { android.util.Log.i("QuestPlayer", it) },
    readTimeoutMs: Int = 15000,
    private val resolve: (MediaServerHttp) -> MediaStreamLink,
) : StreamSource {
    private val http = MediaServerHttp(account, readTimeoutMs = readTimeoutMs, policy = policy)
    /** The player gives up on its own after 30 s without a byte; both waits together stay under that. */
    private val retryReadTimeoutMs = readTimeoutMs * 2 / 3
    private val remoteHttp = RemoteMediaHttp(policy)
    private fun open(link: MediaStreamLink, range: String) = when {
        link.remote -> remoteHttp.open(link.url, range, link.headers)
        serverVideo -> http.openVideo(link.url, range)
        else -> http.open(link.url, range)
    }
    private fun release(connection: HttpURLConnection) { http.release(connection); remoteHttp.release(connection) }
    private var link: MediaStreamLink
    @Volatile private var viaServer = false
    override val size: Long
    val wholeFileResponse: Boolean
    private var firstBody: HttpURLConnection? = null
    /** the media server's file came as a whole body (200) whatever range was
     * asked. It plays from the start; a seek reads past the part before it, as for an external video. */
    @Volatile private var ignoresRange = false
    /** The length of the last probe's whole-body answer, or -1 when it was not one this player can use. */
    private var wholeLength = -1L
    @Volatile private var closed = false
    private val readers = ConcurrentHashMap.newKeySet<RemoteReader>()
    private val origin = OriginReadState()
    /** Emby answered the probe, then sent headers and no body for 15 s on the first read.
     * Until a first byte has arrived, one timed-out read of the server is asked again on a new connection. */
    @Volatile private var received = false
    private val firstReadRetried = java.util.concurrent.atomic.AtomicBoolean()
    private fun firstByteTimeout(error: Exception) = !received && !closed && archivePacer == null && !link.remote &&
        (error is java.net.SocketTimeoutException || error is MediaServerFailure && error.transportError == "SocketTimeoutException")
    override fun readSnapshot(): Map<String, Long> = origin.snapshot()
    /** A server that answered and then stops sending is waited on here; the read state says so. */
    private inline fun waitingOnBody(read: () -> Int): Int {
        origin.bodyReadStarted()
        try { return read() } finally { origin.bodyReadEnded() }
    }
    private var rangeWindow = Long.MAX_VALUE
    private var archivePacer: ArchiveRangePacer? = null
    fun forArchiveReading(): HttpRangeStreamSource { archivePacer = ArchiveRangePacer(); return this }
    fun boundedRanges(bytes: Long): HttpRangeStreamSource {
        require(bytes > 0); rangeWindow = bytes; return this
    }
    init {
        try {
            link = resolve(http)
            size = try {
                probeRemoteOrServer()
            } catch (error: MediaServerFailure) {
                if (!retryInvalidProbe || error.code != "Invalid byte range") throw error
                // Some media CDNs report a one-byte range but send a full chunk only for 0-0.
                // Discard it and require a consistent response to a different bounded range.
                probeSize(1023)
            }
            wholeFileResponse = firstBody != null
        } catch (e: Exception) { http.close(); remoteHttp.close(); throw e }
    }
    /**
     * A remote address that never answered (no HTTP status), or whose gateway answered that it could
     * not reach the media (502, 503, 504), is retried through the media server, as is one that
     * ignores byte ranges: the server may read it with them. A status about the request itself (403, 404)
     * stands. When neither gives ranges, the file is read whole, the remote address first.
     */
    private fun probeRemoteOrServer(): Long = try { probeServer() } catch (error: MediaServerFailure) {
        val server = link.server
        val unanswered = error.httpStatus == 0 && error.transportError.isNotEmpty()
        val wholeBody = wholeBody(error)
        if (!link.remote || server == null || !(unanswered || error.httpStatus in GATEWAY_STATUSES || wholeBody) || closed) {
            if (wholeBody && !closed) return probeWhole(error)
            throw error
        }
        val remote = link
        remoteFailed(error)
        // Switch to the library's authenticated endpoint. Never retry the original URL without its proxy.
        // MediaServerHttp applies the same policy to the server and any redirects it returns.
        val trace = "media_server_fallback remote_host=${MediaServerConnectTrace.hostKind(link.url.host)}" +
            " remote_route=${routeLabel(remoteHttp.lastRoute)} remote_error=${failureLabel(error)}" +
            " server_route=${routeLabel(policy.proxyFor(server.url.toURL())?.type())}"
        fun record(result: String) { runCatching { fallbackLog("$trace result=$result") } }
        record("attempt")
        viaServer = true
        link = server
        fun backToRemote(): Long {
            viaServer = false
            link = remote
            record("remote_whole")
            return probeWhole(error)
        }
        val served = try { probeServer() } catch (e: Exception) {
            record(if (e is MediaServerFailure) failureLabel(e) else "failed")
            if (wholeBody && !closed) return backToRemote()
            if (e is MediaServerFailure && wholeBody(e) && !closed) return probeWhole(e)
            throw e
        }
        // the library entry was a one-byte placeholder for an address only the remote host serves.
        // No video is this small; what failed is still the remote address.
        if (served in 0..PLACEHOLDER_BYTES) {
            takeFirstBody()?.let(::release)
            record("placeholder bytes=$served")
            if (wholeBody && !closed) return backToRemote()
            throw error
        }
        record("ok")
        served
    }
    /** an Emby server with a very large library sent no response headers for 15 s to the first
     * request for a video. As for the first body read, one timed-out request to the server is
     * asked again on a new connection with the shorter wait. A remote address is not: its fallback is the server. */
    private fun probeServer(): Long = try { probeSize(0) } catch (error: MediaServerFailure) {
        if (closed || link.remote || error.httpStatus != 0 || error.transportError != "SocketTimeoutException") throw error
        origin.timeoutRetried()
        val usual = http.readTimeoutMs
        http.readTimeoutMs = retryReadTimeoutMs
        try { probeSize(0) } finally { http.readTimeoutMs = usual }
    }
    private fun wholeBody(error: MediaServerFailure) = serverVideo && error.code == RANGE_UNSUPPORTED && wholeLength > PLACEHOLDER_BYTES
    /** Read the file as one body from its start, when its address does not do byte ranges. Videos only: a
     * disc image, like a comic or an archive, is read in small pieces all over the file. */
    private fun probeWhole(refused: MediaServerFailure): Long {
        if (link.basename.endsWith(".iso", true)) throw refused
        ignoresRange = true
        val c = open(link, "bytes=0-")
        try {
            val range = responseRange(c, 0, Long.MAX_VALUE, probe = true)
            if (range.third <= PLACEHOLDER_BYTES) throw MediaServerFailure(RANGE_UNSUPPORTED, serverDetail = rangeAnswer(c))
            if (c.responseCode == 200) firstBody = c
            runCatching { fallbackLog("media_server_whole_file remote=${link.remote} ${rangeAnswer(c)}") }
            return range.third
        } catch (e: Exception) {
            ignoresRange = false
            throw e
        } finally { if (firstBody !== c) release(c) }
    }
    /** A part may name no total. Asked for everything, its own length is the total. */
    private fun probeSize(end: Long): Long = probeRange(end).takeIf { it != UNSTATED } ?: probeRange(Long.MAX_VALUE)
    private fun probeRange(end: Long): Long {
        val c = open(link, if (end == Long.MAX_VALUE) "bytes=0-" else "bytes=0-$end")
        try {
            wholeLength = if (!externalVideo && c.responseCode == 200 && c.getHeaderField("Content-Range") == null &&
                (c.contentEncoding.isNullOrBlank() || c.contentEncoding.equals("identity", true))) c.contentLengthLong else -1L
            val range = try { responseRange(c, 0, end, probe = true) } catch (e: MediaServerFailure) {
                // Which answer it was: the report had only "does not support seeking".
                throw if (e.code == RANGE_UNSUPPORTED && e.serverDetail.isEmpty()) e.withDetail(rangeAnswer(c)) else e
            }
            // A full response may be large or single-use. Hand this very body to the first reader.
            if (whole(c)) firstBody = c
            else if (range.third < 0) return UNSTATED
            return range.third
        } finally { if (firstBody !== c) release(c) }
    }
    @Synchronized private fun takeFirstBody(): HttpURLConnection? = firstBody.also { firstBody = null }

    private fun responseRange(c: HttpURLConnection, offset: Long, requestedEnd: Long, probe: Boolean = false): Triple<Long, Long, Long> {
        try {
            if (externalVideo) return externalRange(c, offset, requestedEnd, probe)
            if (ignoresRange) {
                mediaRequire(c.contentEncoding.isNullOrBlank() || c.contentEncoding.equals("identity", true), "Invalid media response")
                if (c.responseCode == 200) {
                    validateMediaType(c)
                    mediaRequire(c.getHeaderField("Content-Range") == null, "Invalid byte range")
                    val length = c.contentLengthLong
                    mediaRequire(length != 0L, "Invalid media response")
                    return Triple(0L, length - 1, length)
                }
            }
            val range = validate(c, offset)
            if (range.second > requestedEnd)
                throw MediaServerFailure(if (probe) RANGE_UNSUPPORTED else "Invalid byte range")
            return range
        } catch (error: MediaServerFailure) {
            if (!externalVideo) throw error
            val failure = PlaybackFailure.from(error, if (probe) "resolving" else "reading")
            val raw = c.getHeaderField("Content-Range")
            val returned = when {
                raw == null -> "absent"
                SAFE_CONTENT_RANGE.matches(raw) -> raw
                else -> "malformed"
            }
            throw PlaybackFailureException(failure.copy(httpStatus = c.responseCode,
                detail = "Requested bytes $offset-$requestedEnd, HTTP ${c.responseCode}, Content-Range $returned, length ${c.contentLengthLong}" +
                    error.mediaType.let { if (it.isEmpty()) "" else ", Content-Type $it" }), error)
        }
    }

    /** The body is the file from its start, not a part of it. */
    private fun whole(c: HttpURLConnection) = c.responseCode == 200 && (!externalVideo || c.getHeaderField("Content-Range") == null)
    /**
     * Servers inside NAS and phone apps answer loosely, and the headset's own player reads them: a part with no Content-Range
     * or no total, a start moved back to a block, 200 for a part, a length that disagrees, a film called text/html. What the
     * answer does say still has to fit what was asked. The total is -1 while unknown, and the end Long.MAX_VALUE.
     */
    private fun externalRange(c: HttpURLConnection, offset: Long, requestedEnd: Long, probe: Boolean): Triple<Long, Long, Long> {
        mediaRequire(c.contentEncoding.isNullOrBlank() || c.contentEncoding.equals("identity", true), "Invalid media response")
        val length = c.contentLengthLong
        val full = whole(c)
        mediaRequire(full || c.responseCode == 206 || c.responseCode == 200, RANGE_UNSUPPORTED)
        var range = if (full) {
            mediaRequire(length != 0L, "Invalid media response")
            Triple(0L, length - 1, length)
        } else partRange(c.getHeaderField("Content-Range"), offset, length)
        if (!full && range.third < 0 && probe && requestedEnd == Long.MAX_VALUE) {
            mediaRequire(range.second != Long.MAX_VALUE, "Invalid byte range")
            range = range.copy(third = range.second + 1)
        }
        // No sign-in page and no API answer is this long, whatever the server calls it.
        if ((full || range.third >= 0) && range.third < PAGE_BYTES) validateMediaType(c)
        return range
    }
    private fun partRange(stated: String?, offset: Long, length: Long): Triple<Long, Long, Long> {
        if (stated == null) {
            mediaRequire(length != 0L, "Invalid byte range")
            return Triple(offset, if (length > 0) offset + length - 1 else Long.MAX_VALUE, -1L)
        }
        val m = LOOSE_CONTENT_RANGE.matchEntire(stated.trim()) ?: throw MediaServerFailure("Invalid byte range")
        val start = m.groupValues[1].toLong()
        val total = m.groupValues[3].toLongOrNull() ?: -1L
        var end = m.groupValues[2].toLong()
        if (total >= 0) end = minOf(end, total - 1)
        if (length in 1..end - start) end = start + length - 1 // the rest is asked for again
        mediaRequire(start <= offset && end >= offset, "Invalid byte range")
        return Triple(start, end, total)
    }

    /** A 200 without a known length is an EOF-delimited stream, with no random-access contract. */
    fun withSequentialBody(consume: (InputStream) -> Unit) {
        check(size < 0)
        val selected = current()
        val c = takeFirstBody() ?: open(selected, "")
        try {
            mediaRequire(c.responseCode == 200, "Invalid media response")
            responseRange(c, 0, Long.MAX_VALUE)
            consume(c.inputStream)
        } finally { release(c) }
    }
    @Synchronized private fun current(failed: MediaStreamLink? = null): MediaStreamLink {
        mediaRequire(!closed, "Request cancelled")
        if (failed === link) {
            val resolved = resolve(http)
            val fresh = if (viaServer) resolved.server ?: resolved else resolved
            mediaRequire(fresh.identity == link.identity, "Video changed; reopen it")
            link = fresh
        }
        return link
    }
    fun original(): MediaStreamLink = current()
    override fun open(): StreamSource.Reader = synchronized(this) {
        mediaRequire(!closed, "Request cancelled")
        if (archivePacer != null) readers.forEach { it.close() }
        RemoteReader().also { readers.add(it) }
    }
    override fun close() {
        closed = true
        http.close() // unblock readers before acquiring their state
        remoteHttp.close()
        takeFirstBody()
        java.util.ArrayList(readers).forEach { it.close() }
    }
    private inner class RemoteReader : BoundedStreamReader {
        @Volatile private var done = false
        private var connection: HttpURLConnection? = null
        private var input: InputStream? = null
        private var next = -1L
        private var end = -1L
        private var rangeEnd = size - 1
        override fun setRangeEnd(endInclusive: Long) {
            if (archivePacer != null) rangeEnd = minOf(endInclusive, size - 1)
        }
        override fun read(offset: Long, buffer: ByteArray, length: Int): Int = try {
            readOnce(offset, buffer, length)
        } catch (error: Exception) {
            if (done || !firstByteTimeout(error) || !firstReadRetried.compareAndSet(false, true)) throw error
            disconnect(); origin.timeoutRetried()
            val usual = http.readTimeoutMs
            http.readTimeoutMs = retryReadTimeoutMs
            try { readOnce(offset, buffer, length) } catch (again: Exception) {
                // Twice without a byte: the server is what did not answer, not the headset's network.
                throw if (firstByteTimeout(again))
                    MediaServerFailure("Server unavailable", transportError = "SocketTimeoutException") else again
            } finally { http.readTimeoutMs = usual }
        }
        private fun readOnce(offset: Long, buffer: ByteArray, length: Int): Int {
            mediaRequire(!closed && !done && offset in 0 until size && length in 1..buffer.size)
            if (next != offset || offset > end || input == null) {
                disconnect()
                var selected = current()
                var c: HttpURLConnection? = null
                val requestedEnd = minOf(rangeEnd, offset + minOf(rangeWindow, size-offset)-1)
                val rangeRequest = if (rangeWindow == Long.MAX_VALUE && archivePacer == null) "bytes=$offset-" else "bytes=$offset-$requestedEnd"
                origin.requestStarted(offset)
                var responded = 0
                try {
                    try {
                        archivePacer?.await { closed || done }
                        c = (if (wholeFileResponse) takeFirstBody() else null) ?: open(selected, rangeRequest)
                    }
                    catch (e: MediaServerFailure) {
                        if (e.code !in setOf("Server authentication required", "Remote media access denied")) throw e
                        selected = current(selected)
                        archivePacer?.await { closed || done }
                        c = open(selected, rangeRequest)
                    }
                    responded = c!!.responseCode
                } catch (e: Exception) {
                    c?.let(::release); origin.failed(); throw e
                } finally { origin.requestEnded(responded) }
                val opened = c!!
                try {
                    val range = responseRange(opened, offset, requestedEnd)
                    val full = whole(opened)
                    mediaRequire(range.third == size || ((full || externalVideo) && range.third < 0), "Video changed; reopen it")
                    val body = opened.inputStream
                    // A server that ignores a seek starts at byte zero. Consume the real prefix
                    // before serving the requested bytes, including when the container index is at EOF.
                    var remaining = offset - range.first
                    while (remaining > 0) {
                        mediaRequire(!closed && !done, "Request cancelled")
                        val count = waitingOnBody { body.read(buffer, 0, minOf(buffer.size.toLong(), remaining).toInt()) }
                        mediaRequire(count > 0, "Stream interrupted")
                        remaining -= count
                    }
                    synchronized(this) {
                        mediaRequire(!closed && !done, "Request cancelled")
                        connection = opened; input = body; next = offset
                        end = if (full) size - 1 else minOf(range.second, requestedEnd)
                    }
                } catch (e: Exception) { release(opened); throw e }
            }
            val n = waitingOnBody { input!!.read(buffer, 0, minOf(length.toLong(), end - offset + 1).toInt()) }
            mediaRequire(n > 0, "Stream interrupted")
            origin.bytesRead(); received = true
            next = offset + n
            return n
        }
        private fun disconnect() {
            connection?.let(::release); connection = null
            runCatching { input?.close() }; input = null
        }
        override fun close() { synchronized(this) { done = true; disconnect() }; readers.remove(this) }
    }
    companion object {
        private val SAFE_CONTENT_RANGE = Regex("bytes [0-9]{1,19}-[0-9]{1,19}/[0-9]{1,19}")
        private val LOOSE_CONTENT_RANGE = Regex("bytes[ =:]*([0-9]{1,18})-([0-9]{1,18})/([0-9]{1,18}|\\*)", RegexOption.IGNORE_CASE)
        private const val PAGE_BYTES = 1L shl 20
        /** A probe's answer that named no total. */
        private const val UNSTATED = -2L
        /** Answers from something in front of the media that could not reach it. */
        private val GATEWAY_STATUSES = setOf(502, 503, 504)
        private fun routeLabel(route: Proxy.Type?) = when (route) {
            null -> "default"
            Proxy.Type.DIRECT -> "direct"
            else -> "proxy"
        }
        private fun failureLabel(error: MediaServerFailure) = if (error.httpStatus in 100..599) "http_${error.httpStatus}"
            else MediaServerConnectTrace.transportCategory(error.transportError).ifEmpty { "failed" }
        private const val PLACEHOLDER_BYTES = 1024L
        private const val RANGE_UNSUPPORTED = "Server does not support seeking"
        /** How an address answered a byte range: fixed words and the status, never a header's text. */
        private fun rangeAnswer(c: HttpURLConnection): String {
            val ranges = when (c.getHeaderField("Accept-Ranges")?.trim()?.lowercase()) {
                null -> "absent"; "bytes" -> "bytes"; "none" -> "none"; else -> "other"
            }
            return "status=${c.responseCode} accept_ranges=$ranges length=${if (c.contentLengthLong >= 0) "known" else "unknown"}"
        }
        fun remote(uri: URI): HttpRangeStreamSource = HttpRangeStreamSource(
            // No saved account or token belongs to a standalone remote URL.
            MediaServerAccount("remote", "Remote", "http://127.0.0.1", "")) {
            MediaStreamLink(uri, "remote", remote = true)
        }
        fun validate(c: HttpURLConnection, offset: Long): Triple<Long, Long, Long> {
            mediaRequire(c.responseCode == 206, RANGE_UNSUPPORTED)
            val m = Regex("bytes (\\d+)-(\\d+)/(\\d+)").matchEntire(c.getHeaderField("Content-Range").orEmpty())
                ?: throw MediaServerFailure("Invalid byte range")
            val start = m.groupValues[1].toLongOrNull() ?: -1
            val end = m.groupValues[2].toLongOrNull() ?: -1
            val total = m.groupValues[3].toLongOrNull() ?: -1
            mediaRequire(start == offset && end >= start && total > end, "Invalid byte range")
            mediaRequire(c.contentLengthLong == -1L || c.contentLengthLong == end - start + 1, "Invalid byte range")
            validateMediaType(c)
            return Triple(start, end, total)
        }
        private fun validateMediaType(c: HttpURLConnection) {
            val type = c.contentType.orEmpty().lowercase()
            // Only a page or an API answer is refused. Servers label real files as text: a Debian type table
            // calls .ts "text/vnd.trolltech.linguist", and an unknown extension is often text/plain.
            if (type.contains("html") || type.contains("json")) throw MediaServerFailure("Invalid media response",
                mediaType = type.substringBefore(';').trim().filter { it in 'a'..'z' || it in '0'..'9' || it in "/.+-" }.take(64))
        }
    }
}
