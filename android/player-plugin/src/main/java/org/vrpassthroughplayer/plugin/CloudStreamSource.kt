package org.vrpassthroughplayer.plugin

import java.io.InputStream
import java.io.IOException
import java.net.HttpURLConnection
import java.net.SocketTimeoutException
import java.net.URI
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicInteger
import org.json.JSONObject
import java.util.concurrent.locks.ReentrantReadWriteLock
import kotlin.concurrent.read
import kotlin.concurrent.write

/** Reuses one upstream range stream per MPV connection, never buffers the whole video. */
internal class CloudStreamSource(
    override val size: Long,
    private val resolve: () -> CloudLink,
    private val connect: (URI) -> HttpURLConnection = ::openMediaConnection,
) : StreamSource {
    private var linkConnection: ((URI, CloudLink) -> HttpURLConnection)? = null
    constructor(size: Long, resolve: () -> CloudLink, linkConnection: (URI, CloudLink) -> HttpURLConnection) :
        this(size, resolve) { this.linkConnection = linkConnection }
    @Volatile private var link: CloudLink? = null
    /** The account's provider label, for failure reports only. */
    @Volatile var provider = ""
    var baiduPlaybackTrace: BaiduPlaybackReadTrace? = null
    @Volatile private var delivered = false
    private var resolvedAt = 0L
    @Volatile private var rangeWindow=Long.MAX_VALUE
    @Volatile private var closed = false
    private val readers = ConcurrentHashMap.newKeySet<RemoteReader>()
    private val readMode = ReentrantReadWriteLock(true)
    @Volatile private var sharedReadAhead: InterleaveReadCache? = null
    /** Called on the listening worker. Existing logical clients migrate without
     * waiting for a stalled body to release the mode gate. */
    override val sharedReadAheadActive get() = sharedReadAhead != null
    override fun shareReadAhead(onRead: (Int) -> Unit) = readMode.write {
        check(!closed)
        if (sharedReadAhead == null && archivePacer == null && rangeWindow == Long.MAX_VALUE) {
            // Mark retirement before disconnect: an interrupted read must not
            // auto-reconnect its old body while shared ownership is published.
            readers.forEach { it.retireOrigin() }
            val origin = object : StreamSource {
                override val size get() = this@CloudStreamSource.size
                override fun open(): StreamSource.Reader = synchronized(this@CloudStreamSource) {
                    check(!closed)
                    RemoteReader(backing = true).also { readers.add(it) }
                }
                override fun close() { readers.filter { it.backing }.forEach { it.close() } }
            }
            // Bounded RAM only, scoped to this media lease; no plaintext disk
            // cache. Header, tail index, playback and ASR can all be active;
            // four smaller windows keep the same 32-MiB transport budget.
            // 115 allows two long bodies per file: playback and ASR each keep
            // a sequential one instead of reconnecting the other at every turn.
            // A 4-MiB gap reads through the widest audio interleave seen (3.4 MB).
            sharedReadAhead = InterleaveReadCache(origin, 8 * 1024 * 1024, onRead,
                maxForwardGapBytes = 4 * 1024 * 1024, upstreams = 2, readAheadBytes = 2 * 1024 * 1024,
                windowCount = 4,readAheadBudgetMs = 500)
        }
    }
    fun readAheadStats(): Map<String, Long>? = sharedReadAhead?.stats()
    override fun releaseIdle() { sharedReadAhead?.releaseIdle() }
    /** Names these bytes (IsoMetadataMemory.key), set where the film may be taken over from a task that reads it. */
    @Volatile var mediaKey = ""
    private val origin = OriginReadState()
    /** Response wait for a range, then for its one retry after a stall (tests shorten both). */
    internal var readTimeouts = READ_TIMEOUT_MS to RETRY_READ_TIMEOUT_MS
    /** The first wait when the drive's connections are all taken, and how long a film's first read may go on
     * waiting (tests shorten both). */
    internal var busyWaits = BUSY_STEP_MS to OPENING_BUSY_MS
    /** Body bytes the drive itself has sent for a stream URL, where the proxy behind the link counts
     * them (it may hold parts in memory ahead of every reader here); negative when it cannot say. */
    var received: ((String) -> Long)? = null
    @Volatile private var receivedBytes = -1L
    @Volatile private var receivedAt = 0L
    /** Called from the render thread once a second: it must not take this object's lock, which a
     * link refresh holds for as long as the drive takes to answer. Two callers at once ask twice. */
    private fun receivedNow(): Long {
        val ask = received ?: return -1
        val url = link?.url ?: return -1
        val now = System.nanoTime()
        // Several readers snapshot the same source; one answer serves them for a moment.
        if (receivedAt == 0L || now - receivedAt >= 200_000_000L) { receivedAt = now; receivedBytes = runCatching { ask(url) }.getOrDefault(-1) }
        return receivedBytes
    }
    override fun readSnapshot(): Map<String,Long> = origin.snapshot() + (sharedReadAhead?.readSnapshot() ?: emptyMap()) +
        (receivedNow().takeIf { it >= 0 }?.let { mapOf("origin_received_bytes" to it) } ?: emptyMap())
    override fun retainAudio(spans: List<AudioReadSpan>) { sharedReadAhead?.retainAudio(spans) }
    private var archivePacer: ArchiveRangePacer? = null
    private var completeRanges = false
    fun forArchiveReading(): CloudStreamSource { archivePacer = ArchiveRangePacer(); return this }
    private var coverRead = false
    fun forCoverReading(): CloudStreamSource { coverRead = true; completeRanges = true; return forArchiveReading() }
    fun forPdfReading(): CloudStreamSource { forArchiveReading(); completeRanges = true; return this }

    fun prepare() { currentLink() }
    /** Open-ended media ranges only: archive pacing retires readers per range, bounded reads release slots. */
    val continuable: Boolean @Synchronized get() = archivePacer == null && rangeWindow == Long.MAX_VALUE
    /** Independent reader ownership, retaining this immutable object's resolver and
     * identity-bound connection factory. The caller registers the new media lease. */
    @Synchronized override fun fork(): CloudStreamSource {
        check(!closed)
        return CloudStreamSource(size, resolve, connect).also {
            it.linkConnection = linkConnection; it.rangeWindow = rangeWindow
            it.provider = provider; it.received = received; it.readTimeouts = readTimeouts; it.busyWaits = busyWaits
            it.baiduPlaybackTrace = baiduPlaybackTrace
            it.archivePacer = archivePacer
            it.completeRanges = completeRanges
            it.link = link; it.resolvedAt = resolvedAt
        }
    }
    /** Configure before publication. Short reference reads must release CDN slots promptly. */
    @Synchronized fun boundedRanges(bytes: Long): CloudStreamSource {
        require(bytes>0);check(!closed&&link==null&&readers.isEmpty())
        rangeWindow=bytes;return this
    }
    @Synchronized private fun currentLink(failed: CloudLink? = null): CloudLink {
        if (closed) throw CloudFailure()
        // OpenList's loopback capability owns provider ticket expiry. Reusing it
        // avoids another stat/download lookup after an idle period or CDN expiry.
        val proxyRefresh = archivePacer != null && linkConnection != null && failed === link
        if (link == null || failed === link && !proxyRefresh || archivePacer == null && System.nanoTime() - resolvedAt > 300_000_000_000L) {
            val resolved = resolve()
            if (closed) throw CloudFailure()
            link = resolved; resolvedAt = System.nanoTime()
        }
        return link!!
    }
    override fun open(): StreamSource.Reader = openReader(false)
    override fun openAudio(): StreamSource.Reader = openReader(true)
    private fun openReader(preferAudio: Boolean): StreamSource.Reader = synchronized(this) {
        if (closed) throw CloudFailure()
        // A cancelled loopback client may disappear while the old handler is
        // waiting for pacing/headers. Retire it before the next archive range.
        if (archivePacer != null) readers.forEach { it.close() }
        RemoteReader(completeRange = completeRanges,preferAudio=preferAudio).also { readers.add(it) }
    }
    /** Explicit, bounded small-RAR transfer; ordinary archive ranges retain their cap. */
    fun openSmallRarDownload(): StreamSource.Reader = synchronized(this) {
        check(!closed && archivePacer != null && size in 8L..SmallRarCache.MAX_BYTES)
        readers.forEach { it.close() }
        RemoteReader(size, completeRange = true).also { readers.add(it) }
    }
    override fun close() {
        closed = true
        // KeySetView.forEach tolerates concurrent removals. Kotlin toList's
        // size==1 shortcut can call next() after the last reader disappears.
        readers.forEach { it.close() }
        sharedReadAhead?.close()
        link = null
    }

    private inner class RemoteReader(private val windowBytes: Long = rangeWindow,
        private val completeRange: Boolean = false, val backing: Boolean = false,
        private val preferAudio: Boolean = false) : BoundedStreamReader, OriginProgress {
        @Volatile override var awaitingResponse = false
        @Volatile private var done = false
        @Volatile private var originRetired = false
        @Volatile private var connection: HttpURLConnection? = null
        private var input: InputStream? = null
        private var shared: StreamSource.Reader? = null
        private var next = -1L
        private var end = -1L
        private var rangeEnd = size - 1
        override fun counters(): Map<String,Long> = shared?.counters() ?: emptyMap()
        override fun setRangeEnd(endInclusive: Long) {
            if (archivePacer != null) rangeEnd = minOf(endInclusive, size - 1)
        }

        override fun read(offset: Long, buffer: ByteArray, length: Int): Int {
            while (true) {
                // Only choose ownership under the gate. Network IO never keeps
                // shareReadAhead's writer waiting for the 20-second read timeout.
                val cache = readMode.read {
                    if (closed || done || Thread.currentThread().isInterrupted) throw cancelled()
                    if (backing) null else sharedReadAhead
                }
                if (cache != null) {
                    val delegate = shared ?: (if(preferAudio)cache.openAudio() else cache.open()).also { shared = it }
                    return delegate.read(offset, buffer, length)
                }
                try { return readOrigin(offset, buffer, length) }
                catch (_: OriginSwitched) { /* Retry this byte through the published shared cache. */ }
            }
        }
        private fun readOrigin(offset: Long, buffer: ByteArray, length: Int): Int {
            try {
                if (closed || done || originRetired || Thread.currentThread().isInterrupted) throw cancelled()
                require(offset in 0 until size && length in 1..buffer.size)
                if (offset != next || offset > end || input == null) openRange(offset)
                var count = 0
                for (attempt in 0..1) {
                    try {
                        origin.bodyReadStarted()
                        try { count = input!!.read(buffer, 0, minOf(length.toLong(), end - offset + 1).toInt()) }
                        finally { origin.bodyReadEnded() }
                        if (count <= 0) throw PlaybackFailureException(PlaybackFailure("stream_interrupted", "reading", "Upstream stream ended before the requested range"))
                        origin.bytesRead()
                        break
                    } catch (error: IOException) {
                        if (archivePacer != null || attempt != 0 || closed || done || originRetired || Thread.currentThread().isInterrupted) throw error
                        // A server may close an idle body while playback is
                        // paused. Resume at the first byte not returned to the
                        // caller; never restart or duplicate already read audio.
                        disconnect()
                        origin.bodyRetried()
                        openRange(offset)
                    }
                }
                next = offset + count
                return count
            } catch (error: Exception) {
                if (originRetired && !closed && !done && !Thread.currentThread().isInterrupted) {
                    disconnect(); throw OriginSwitched()
                }
                val wasCancelled = closed || done || Thread.currentThread().isInterrupted
                close()
                if (wasCancelled) throw cancelled()
                origin.failed()
                throw if (error is PlaybackFailureException) error else PlaybackFailureException(PlaybackFailure.from(error, "reading"), error)
            }
        }

        private fun openRange(offset: Long) {
            awaitingResponse = true
            try { requestRange(offset) } finally { awaitingResponse = false }
        }
        private fun requestRange(offset: Long) {
            disconnect()
            var selected = currentLink()
            var refreshed=false;var gatewayRetried=false;var linkRetries=0;var busyRetries=0;var attempts=0;var timeoutRetried=false
            val requestedEnd=minOf(rangeEnd, offset+minOf(windowBytes,size-offset)-1)
            val asked=System.nanoTime()
            while(true) {
                var retry=false
                var target = URI(selected.url)
                for (redirect in 0..5) {
                    if (closed || done || originRetired || Thread.currentThread().isInterrupted) throw cancelled()
                    archivePacer?.await { closed || done }
                    val started = System.nanoTime(); attempts++
                    val request = linkConnection?.invoke(target, selected) ?: connect(target)
                    synchronized(this) {
                        if (closed || done || originRetired) { request.disconnect(); throw cancelled() }
                        connection = request
                    }
                    // The retry after a stalled response waits less: a disc preflight gives up on the loopback
                    // after 30 s, and the first wait already took 20.
                    request.connectTimeout = 15000; request.readTimeout = if (timeoutRetried) readTimeouts.second else readTimeouts.first
                    request.instanceFollowRedirects = false; request.useCaches = false
                    request.setRequestProperty("Accept-Encoding", "identity")
                    selected.headers(target).forEach { (name, value) -> request.setRequestProperty(name, value) }
                    request.setRequestProperty("Range", if(windowBytes==Long.MAX_VALUE && archivePacer==null)"bytes=$offset-" else "bytes=$offset-$requestedEnd")
                    if (linkConnection != null && target.host == "127.0.0.1") baiduPlaybackTrace?.originRequest()?.let {
                        request.setRequestProperty(BaiduPlaybackReadTrace.ORIGIN_HEADER, it)
                    }
                    if (archivePacer != null && linkConnection != null && target.host == "127.0.0.1")
                        request.setRequestProperty("X-Thru3D-Archive-Read", "1")
                    if (coverRead && linkConnection != null && target.host == "127.0.0.1")
                        request.setRequestProperty("X-Thru3D-Cover-Read", "1")
                    origin.requestStarted(offset)
                    var responded = 0
                    val status = try { request.responseCode.also { responded = it } }
                        catch (stalled: SocketTimeoutException) {
                            // No response headers in time (one 115 range, 20 s). A fresh connection
                            // for the same range usually answers; a second stall fails as before.
                            if (archivePacer != null || timeoutRetried || closed || done || originRetired ||
                                Thread.currentThread().isInterrupted) throw stalled
                            disconnect(); timeoutRetried = true; retry = true
                            origin.timeoutRetried()
                            -1
                        }
                        finally { origin.requestEnded(responded) }
                    if (status < 0) break
                    if (status in setOf(301, 302, 303, 307, 308)) {
                        val location = request.getHeaderField("Location") ?: throw PlaybackFailureException(PlaybackFailure("invalid_response", "reading", "Redirect has no Location header", httpStatus = status))
                        target = target.resolve(location)
                        disconnect()
                        continue
                    }
                    val reason=request.getHeaderField("X-Thru3D-Upstream-Reason").orEmpty().takeIf { it in upstreamReasons }.orEmpty()
                    if(archivePacer == null && status in setOf(403,429,503)&&reason=="cdn_connections_limited") {
                        val pause=busyPauseMs(busyRetries,(System.nanoTime()-asked)/1_000_000,!delivered,busyWaits)
                        if(pause>0) {
                            busyRetries++;disconnect();origin.busyWaited();pauseWhileOpen(pause);retry=true
                            break
                        }
                    }
                    if (!coverRead && status in setOf(401, 403, 410) && reason !in setOf("cdn_connections_limited", "cdn_rate_limited") && !refreshed) {
                        disconnect(); selected = currentLink(selected);refreshed=true;retry=true
                        break
                    }
                    val step = request.getHeaderField("X-Thru3D-Read-Step"); val failed = request.getHeaderField("X-Thru3D-Read-Error")
                    // A part's own status replaced the 502 every failed part used to be: one retry as before.
                    if (archivePacer == null && (status in setOf(502, 503, 504) || step == "first_part" && status >= 400 && status !in setOf(401, 403, 410)) &&
                        reason!="cdn_connections_limited" && !gatewayRetried) {
                        // A transient proxy failure must not become a corrupt MP4
                        // packet in FFmpeg. Retry this exact range once; keep the
                        // verified link instead of repeating provider metadata work.
                        disconnect()
                        Thread.sleep(200);gatewayRetried=true;retry=true
                        break
                    }
                    // the address lookup failed on name resolution or the connection, twice within
                    // milliseconds. The network needs a moment the 200 ms above does not give it: wait and ask twice more.
                    // so does a download server that reset the connection twice within half a second.
                    // or closed it without a byte (Thunder, a film opened every second).
                    if (archivePacer == null && status == 502 && linkRetries < LINK_RETRY_WAITS_MS.size
                        && (step == "link" && failed in setOf("dns", "connect", "refused", "unreachable", "network")
                            || step == "proxy" && failed in setOf("dns", "connect", "refused", "unreachable", "reset", "eof"))) {
                        disconnect()
                        Thread.sleep(LINK_RETRY_WAITS_MS[linkRetries++]);retry=true
                        break
                    }
                    if (status !in setOf(200, 206)) {
                        val refused = PlaybackFailure.cloudHttp(status).let {
                            // "access denied" read as a permission problem; the provider was busy.
                            // The provider's own words for a used-up allowance or too many requests (PikPak's daily traffic).
                            if (reason == "cdn_connections_limited") it.copy(reason = "connections_limited")
                            else if (status == 429 || status == 509 || reason == "cdn_rate_limited") it.copy(reason = "download_limited")
                            else refusedLink(step, failed, request.getHeaderField("X-Thru3D-Provider-Code"))?.let { named -> it.copy(reason = named) } ?: it }
                        throw PlaybackFailureException(refused.copy(sourceCode=reason,
                            cloud=readContext(request, started, attempts, offset)))
                    }
                    val type = request.contentType.orEmpty().lowercase()
                    if (type.contains("text/html") || type.contains("application/json")) throw PlaybackFailureException(PlaybackFailure("not_media", "reading", "Upstream returned HTML or JSON instead of media", httpStatus = status))
                    if (status == 206) {
                        val match = Regex("bytes (\\d+)-(\\d+)/(\\d+)").matchEntire(request.getHeaderField("Content-Range") ?: "") ?: throw invalidRange(status)
                        val start = match.groupValues[1].toLongOrNull() ?: throw invalidRange(status)
                        end = match.groupValues[2].toLongOrNull() ?: throw invalidRange(status)
                        if (start != offset || end < offset || end > requestedEnd || match.groupValues[3].toLongOrNull() != size) throw invalidRange(status)
                        // Do not silently turn the one-body cache transfer into hundreds of ranges.
                        if (completeRange && end != requestedEnd) throw invalidRange(status)
                        val length = request.getHeaderField("Content-Length")?.toLongOrNull()
                        if (length != null && length != end - offset + 1) throw invalidRange(status)
                    } else if ((archivePacer == null || coverRead) && status == 200 && offset == 0L && requestedEnd==size-1 && request.getHeaderField("Content-Length")?.toLongOrNull() == size) {
                        end = size - 1
                    } else throw PlaybackFailureException(PlaybackFailure("range_unsupported", "reading", "Upstream ignored the requested byte range", httpStatus = status))
                    synchronized(this) {
                        if (closed || done || originRetired) { request.disconnect(); throw cancelled() }
                        input = request.inputStream
                        next = offset
                    }
                    if (!delivered) { delivered = true; deliveredSources.incrementAndGet() }
                    lastDelivered = System.nanoTime()
                    return
                }
                if(!retry)throw PlaybackFailureException(PlaybackFailure("redirect_failed", "reading", "Upstream redirect limit exceeded"))
            }
        }
        /** The wait may be seconds long: a film closed or left meanwhile must not hold its thread. */
        private fun pauseWhileOpen(ms: Long) {
            val until=System.nanoTime()+ms*1_000_000
            while(!closed&&!done&&!originRetired) {
                val left=(until-System.nanoTime())/1_000_000
                if(left<=0)return
                Thread.sleep(minOf(left,100))
            }
        }
        /** Where the loopback read failed, how long the failing request took, and whether this
         * process read any cloud media before it: labels and numbers only, never the address. */
        private fun readContext(request: HttpURLConnection, started: Long, attempts: Int, offset: Long): JSONObject {
            val last = lastDelivered
            return JSONObject().put("provider", provider)
                .put("step", request.getHeaderField("X-Thru3D-Read-Step").orEmpty().takeIf { it in readSteps }.orEmpty())
                .put("error", request.getHeaderField("X-Thru3D-Read-Error").orEmpty().takeIf { it in readErrors }.orEmpty())
                .put("provider_code", request.getHeaderField("X-Thru3D-Provider-Code").orEmpty().takeIf { it.matches(providerCode) }.orEmpty())
                .put("provider_message", providerMessage(request.getHeaderField("X-Thru3D-Provider-Message")))
                .put("refusal", request.getHeaderField("X-Thru3D-Refusal").orEmpty().takeIf { it.matches(refusalCode) }.orEmpty())
                .put("link_shape", request.getHeaderField("X-Thru3D-Link-Shape").orEmpty().takeIf { it.matches(linkShape) }.orEmpty())
                .put("elapsed_ms", (System.nanoTime() - started) / 1_000_000).put("attempts", attempts)
                .put("from_start", offset == 0L).put("sources_ok", deliveredSources.get())
                .put("since_ok_s", if (last == 0L) -1 else (System.nanoTime() - last) / 1_000_000_000)
                .also { context -> upstreamDetail(request.getHeaderField("X-Thru3D-Upstream-Detail")).forEach { (key, value) -> context.put(key, value) } }
        }
        fun disconnect() {
            // Disconnect first to unblock a pending read during logout or player shutdown.
            connection?.disconnect(); connection = null
            runCatching { input?.close() }; input = null
        }
        fun retireOrigin() = synchronized(this) { originRetired = true; disconnect() }
        override fun close() {
            synchronized(this) { done = true; disconnect() }
            shared?.close()
            readers.remove(this)
        }
    }
    companion object {
        private class OriginSwitched : IOException("Origin ownership changed")
        const val READ_TIMEOUT_MS = 20000
        const val RETRY_READ_TIMEOUT_MS = 8000
        const val BUSY_STEP_MS = 250L
        /** 115 counted the films just left for ten-odd seconds more; the user's own second try worked.
         * Below the 30 s a player or disc preflight waits on the loopback, less a few requests. */
        const val OPENING_BUSY_MS = 20_000L
        /** How long to wait before asking a drive again whose connections are all taken; 0 to give up. Six growing
         * waits for any read; a film's first read goes on at a steady pace until [waits]' limit. */
        fun busyPauseMs(retries: Int, waitedMs: Long, opening: Boolean, waits: Pair<Long, Long>): Long {
            if (retries < 6) return waits.first * (retries + 1)
            val steady = waits.first * 8
            return if (opening && waitedMs + steady <= waits.second) steady else 0
        }
        /** Waits before asking again for an address the network could not fetch; shortened in tests. */
        @Volatile internal var LINK_RETRY_WAITS_MS = longArrayOf(1000, 2000)
        val readSteps = setOf("lease", "storage", "link", "proxy", "first_part", "panic", "legacy")
        val readErrors = setOf("dns", "timeout", "canceled", "http", "tls", "connect", "refused", "unreachable", "reset", "pipe", "eof", "network", "not_found", "storage", "provider", "no_url", "range", "other")
        private val connectionsDetail = Regex("^(?:pmt=([0-9]{1,3})-([0-9]{1,3}) )?active=([0-9]{1,4}) idle_ms=(-1|[0-9]{1,12})$")
        /** The cloud core's numbers when the provider refused for its connection count: the provider's own
         * count and limit when given, this process's other reads on the drive, and ms since the last ended. */
        fun upstreamDetail(header: String?): Map<String, Any> {
            val match = connectionsDetail.matchEntire(header ?: return emptyMap()) ?: return emptyMap()
            val (used, limit, active, idle) = match.destructured
            return buildMap {
                if (used.isNotEmpty()) put("provider_connections", "$used-$limit")
                put("other_reads", active.toInt()); put("since_read_ms", idle.toLong())
            }
        }
        /** 115 answered the request for a download address with a refusal; "the media server returned an error" hid whose. */
        fun refusedLink(step: String?, error: String?, code: String?): String? = when {
            // 115 answered normally and left the address out, three films in a row after ten that played.
            step == "link" && error == "no_url" -> "cloud_no_address"
            step != "link" || error != "provider" || code == null || !code.matches(providerCode) -> null
            code in CloudDiagnostics.signInCodes -> "login_required"
            else -> "cloud_refused"
        }
        /** The provider's own sentence about a refusal; the core lets only plain words through (providerWords). */
        fun providerMessage(header: String?): String = runCatching { java.net.URLDecoder.decode(header.orEmpty(), "UTF-8") }.getOrDefault("")
            .takeIf { text -> text.codePointCount(0, text.length) in 1..80 && text.none { it.isISOControl() || it in "/\\<>{}@" } }.orEmpty()
        /** The number a provider refused a download address with. */
        val providerCode = Regex("-?[0-9]{1,12}")
        /** What an answer without a download address did hold: a count and yes or no, never a value of it. */
        val linkShape = Regex("entries=[0-9]{1,4}(?: [a-z]{2,6}=[a-z]{2,6}){1,6}")
        /** The code word in the page a download server refused with ("AccessDenied/0003-00000903"), or the kind of page. */
        val refusalCode = Regex("[A-Za-z]{2,48}(?:/[0-9]{4}-[0-9]{8})?")
        /** Cloud sources in this process that received their first media response. */
        private val deliveredSources = AtomicInteger()
        @Volatile private var lastDelivered = 0L
        val upstreamReasons=setOf("upstream_error","cdn_cookie_missing","cdn_cookie_invalid","cdn_ua_missing","cdn_expired","cdn_signature_invalid","cdn_signature_missing","cdn_ip_mismatch","cdn_rate_limited","cdn_connections_limited")
        private fun cancelled() = PlaybackFailureException(PlaybackFailure("cancelled", "reading", "Request cancelled"))
        private fun invalidRange(status: Int) = PlaybackFailureException(PlaybackFailure("invalid_range", "reading", "Upstream returned an invalid byte range", httpStatus = status))
        private fun openMediaConnection(uri: URI): HttpURLConnection {
            if (!CloudDrive.allowedMediaUri(uri)) throw CloudFailure()
            return CancellableMediaConnection.open(uri)
        }
    }
}
