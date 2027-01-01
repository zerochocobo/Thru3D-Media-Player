package org.vrpassthroughplayer.plugin

import java.io.BufferedInputStream
import java.io.Closeable
import java.io.InputStream
import java.io.OutputStream
import java.net.InetAddress
import java.net.ServerSocket
import java.net.Socket
import java.net.SocketTimeoutException
import java.net.URLEncoder
import java.security.SecureRandom
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors

/** Random-access byte source (SMB or cloud). Each HTTP connection opens its own reader. */
internal interface StreamSource : Closeable {
    val size: Long
    fun open(): Reader
    /** Audio lookahead may consume retained packets without waiting for origin IO. */
    fun openAudio(): Reader = open()
    /** Opt-in for an additional audio lookahead consumer; keeps the same byte address space. */
    fun shareReadAhead(onRead: (Int) -> Unit = {}) {}
    fun retainAudio(spans: List<AudioReadSpan>) {}
    fun readSnapshot(): Map<String,Long> = emptyMap()
    val sharedReadAheadActive: Boolean get() = false
    /** The player has left and someone else goes on reading here: connections nobody reads from go back to the drive. */
    fun releaseIdle() {}
    /** An independent source for the same bytes (a playback view outlives its parent), or null. */
    fun fork(): StreamSource? = null
    /** Reopenable byte sources that can carry the read cache and a playback view. */
    val forkable: Boolean get() = false
    /** Each read is a request of its own, answered before the next one goes out (ReadAheadSource). */
    val requestPerRead: Boolean get() = false
    override fun close() {}
    interface Reader : Closeable {
        fun read(offset: Long, buffer: ByteArray, length: Int): Int
        fun counters(): Map<String,Long> = emptyMap()
    }
}

/** Optional capability: ordinary video, ISO and subtitle readers keep their existing ABI. */
internal interface BoundedStreamReader : StreamSource.Reader { fun setRangeEnd(endInclusive: Long) }

/** A changing playlist supplies one immutable, request-scoped view for HTTP Range and body. */
internal interface StreamSnapshotSource : StreamSource {
    fun snapshot(): StreamSource
}

/** Loopback-only HTTP/1.1 server that lets MPV/FFmpeg read network files with seeks
 * (Range requests). Paths are unguessable tokens; nothing listens beyond 127.0.0.1. */
internal class LocalStreamServer : Closeable {
    private val socket = ServerSocket(0, 16, InetAddress.getByName("127.0.0.1"))
    private val sources = ConcurrentHashMap<String, StreamSource>()
    private val meters = ConcurrentHashMap<String, TransferMeter>()
    private class Diagnostics {
        private var sequence = 0L
        private var success = 0L
        private var failed = 0L
        private var cause: PlaybackFailure? = null
        val pace = ReadPacer()
        @Synchronized fun begin() = ++sequence
        @Synchronized fun success(attempt: Long) {
            success = maxOf(success, attempt)
            if (attempt >= failed) cause = null
        }
        @Synchronized fun fail(attempt: Long, value: PlaybackFailure) {
            if (attempt > success && attempt >= failed) { failed = attempt; cause = value }
        }
        @Synchronized fun failure(): PlaybackFailure? = cause
    }
    private val diagnostics = ConcurrentHashMap<String, Diagnostics>()
    private val traces = ConcurrentHashMap<String, ProxyRequestTrace>()
    private val names = ConcurrentHashMap<String, String>()
    private val clients = ConcurrentHashMap.newKeySet<Socket>()
    /** Addresses of whoever reads along in the background; the other ones are the player's. */
    private val guests = ConcurrentHashMap.newKeySet<String>()
    private val reverseViews = HashMap<String, String>() // address by the film's token; under this server's lock
    private val pool = Executors.newCachedThreadPool { Thread(it, "QuestStreamServer").apply { isDaemon = true } }
    private val random = SecureRandom()
    @Volatile private var closed = false

    init {
        pool.execute {
            while (!closed) {
                val client = try { socket.accept() } catch (_: Throwable) { break }
                synchronized(this@LocalStreamServer) {
                    if (closed) runCatching { client.close() }
                    else { clients.add(client); pool.execute { serve(client) } }
                }
            }
        }
    }

    /** Returns http://127.0.0.1:port/<token>/<name> for MPV; the name only helps container probing. */
    /** isoMemory: a stable disc identity whose metadata blocks may outlive this lease (IsoMetadataMemory). */
    fun publish(source: StreamSource, name: String, isoMemory: String? = null): String {
        val token = ByteArray(16).also(random::nextBytes).joinToString("") { "%02x".format(it) }
        meters[token] = TransferMeter()
        diagnostics[token] = Diagnostics()
        traces[token] = ProxyRequestTrace()
        sources[token] = if (source is CloudStreamSource || (source is HttpRangeStreamSource && source.size >= 0) || source.forkable) {
            if (name.endsWith(".iso", true)) IsoReadCache(source, isoMemory) { meters[token]?.add(it) }
            else AdaptiveInterleaveSource(source, meters[token])
        } else source
        names[token] = URLEncoder.encode(name, "UTF-8").replace("+", "%20")
        return "http://127.0.0.1:${socket.localPort}/$token/${names[token]}"
    }

    private fun token(url: String) = url.takeIf { it.startsWith("http://127.0.0.1:${socket.localPort}/") }
        ?.substringAfter(":${socket.localPort}/")?.substringBefore('/')
    fun hasSource(url: String): Boolean = token(url)?.let { sources.containsKey(it) } == true
    fun cachedArchive(url: String): Boolean = token(url)?.let { sources[it] is CachedRarSource } == true
    fun progress(url: String): TransferMeter.Snapshot? = token(url)?.let { meters[it]?.snapshot() }
    fun failure(url: String): PlaybackFailure? = token(url)?.let { diagnostics[it]?.failure() }
    /** What the source answers, once it has refused every request of ReadPacer's schedule in a row. */
    fun refusal(url: String): PlaybackFailure? = token(url)?.let { diagnostics[it] }?.takeIf { it.pace.refused() }?.failure()
    /** The user jumped elsewhere in the file: ask for that at once. */
    fun jumped(url: String) { token(url)?.let { diagnostics[it]?.pace?.jumped() } }
    /** Upstream request state of a remote source (OriginReadState), empty for other sources. */
    fun readState(url: String): Map<String, Long> = token(url)?.let { key ->
        (sources[key]?.readSnapshot()?.filterKeys { it.startsWith("origin_") } ?: emptyMap()) + (traces[key]?.snapshot() ?: emptyMap()) +
            (diagnostics[key]?.pace?.snapshot() ?: emptyMap())
    } ?: emptyMap()
    fun shareReadAhead(url: String) { token(url)?.let { key -> sources[key]?.shareReadAhead { meters[key]?.add(it) } } }
    fun listeningInput(url: String): ListeningInput? {
        val key=token(url) ?: return null
        val source=sources[key] ?: return null
        if (source.size < 0) return null
        return ListeningInput(source.size,source.openAudio(),source::readSnapshot) { reader,offset,buffer,length ->
            check(sources[key]===source)
            read(key,source,reader,offset,buffer,length).also {
                if(reader !is UpstreamMeteredReader && !source.sharedReadAheadActive)meters[key]?.add(it)
            }
        }
    }
    fun retainAudio(url: String, ranges: LongArray) {
        val source=token(url)?.let {sources[it]} ?: return
        if(ranges.isEmpty())return
        require(ranges.size%2==0 && ranges.size<=400000)
        val spans=ArrayList<AudioReadSpan>(ranges.size/2)
        for(i in ranges.indices step 2){
            val start=ranges[i];val end=ranges[i+1]
            require(start>=0&&end>start&&end<=source.size&&(spans.isEmpty()||start>=spans.last().end))
            spans.add(AudioReadSpan(start,end))
        }
        source.retainAudio(spans)
    }
    fun enableInterleaveCache(url: String): Boolean = enableInterleaveCache(url, emptyList())
    /** Two readers a second or so apart in one film: MPV's and the one of an Insta360 recording's second lens. */
    fun sharePairedReads(url: String): Boolean = token(url)?.let {
        (sources[it] as? AdaptiveInterleaveSource)?.enable(windowBytes = PAIRED_WINDOW_BYTES, paired = true)
    } ?: false
    fun enableInterleaveCache(url: String, audioChunks: List<AudioReadSpan>): Boolean = token(url)?.let {
        (sources[it] as? AdaptiveInterleaveSource)?.enable(audioChunks)
    } ?: false
    fun interleaveCacheStats(url: String): Map<String, Long>? = token(url)?.let {
        when (val source = sources[it]) {
            is AdaptiveInterleaveSource -> source.stats()
            is Mp4PlaybackSource -> source.stats()
            else -> null
        }
    }
    /** Independent ownership: releasing the old decoder cannot close this input. */
    fun playbackView(url: String, layout: Mp4PlaybackLayout): String? {
        if (closed) return null
        val parent = token(url)?.let { sources[it] } ?: return null
        val fork = when (parent) {
            is AdaptiveInterleaveSource -> parent.forkOrigin()
            is Mp4PlaybackSource -> parent.forkOrigin()
            else -> null
        } ?: return null
        return try {
            require(fork.size == layout.originalSize)
            val meter = TransferMeter()
            // A view asks for a frame's bytes at a time. Where every read waits out a round trip (SMB), 10 s of film then
            // took 20 s to read at 15 ms each, and half a second with a few blocks on their way.
            val source = Mp4PlaybackSource(if (fork.requestPerRead) ReadAheadSource(fork) else fork, layout) { meter.add(it) }
            (publish(source, "playback.mp4") + "?thru3d_interleaved=1").also { meters[token(it)!!] = meter }
        } catch (error: Exception) { fork.close(); throw error }
    }
    /** The film at [url] once more for playing it backwards, from a source that answers one request at a time (SMB):
     * groups of pictures are read whole and in time only a few requests ahead. The film's own readers are left as they
     * are. Released together with the film; null where its own address does as well. */
    @Synchronized fun reverseView(url: String): String? {
        val key = token(url)?.takeUnless { closed } ?: return null
        reverseViews[key]?.let { return it }
        val fork = when (val parent = sources[key]) {
            is AdaptiveInterleaveSource -> parent.forkOrigin()
            is Mp4PlaybackSource -> parent.forkOrigin()
            else -> null
        } ?: return null
        if (!fork.requestPerRead && fork !is ReadAheadSource) { fork.close(); return null }
        val name = java.net.URLDecoder.decode(url.substringAfterLast('/').substringBefore('?'), "UTF-8")
        return publish(if (fork is ReadAheadSource) fork else ReadAheadSource(fork), name).also { reverseViews[key] = it }
    }
    /** Cloud inputs keep their account/logout boundary (CloudLibrary.playbackView). */
    fun cloudBacked(url: String): Boolean = when (val source = token(url)?.let { sources[it] }) {
        is AdaptiveInterleaveSource -> source.cloud
        is Mp4PlaybackSource -> source.cloud
        else -> false
    }
    fun finishIsoPreflight(url: String) { token(url)?.let { (sources[it] as? IsoReadCache)?.finishPreflight() } }
    /** A second 115 link plus FFmpeg's concurrent probe/seek can exhaust the CDN slots.
     * Give the export its own lifetime and diagnostics, but share the bounded origin pool. */
    fun retainClip(url: String): String? {
        val source = token(url)?.let { sources[it] } ?: return null
        val provider = when (source) {
            is AdaptiveInterleaveSource -> source.cloudProvider
            is Mp4PlaybackSource -> source.cloudProvider
            else -> null
        }
        if (!CloudDrive.direct115(provider) && provider != CloudDrive.P115) return null
        val lease = retain(url) ?: return null
        try {
            val meter = meters[token(lease)!!]
            source.shareReadAhead { meter?.add(it) }
            return lease
        } catch (error: Throwable) {
            revoke(lease)
            throw error
        }
    }
    /** The film inside a disc image whose navigation is blank, as its own stream beside the image's lease.
     * [path] is what the disc preflight read. The image's lease must be released after this one. */
    fun recoveredDisc(path: String, plan: DiscStreamRecovery.Plan): String? {
        if (closed) return null
        val lease = token(path)
        val source = if (lease != null) RecoveredDiscSource(sources[lease] ?: return null, plan) else {
            val file = LocalFileSource(java.io.File(if (path.startsWith("fd://")) "/proc/self/fd/" + path.removePrefix("fd://") else path))
            RecoveredDiscSource(file, plan, file::close)
        }
        // Whole runs of one view arrive before the other: start with a few seconds in hand, as the MP4 view does.
        return publish(source, "disc.m2ts") + "?thru3d_interleaved=1"
    }
    private class LocalFileSource(file: java.io.File) : StreamSource {
        private val input = java.io.RandomAccessFile(file, "r")
        override val size = input.length()
        override fun open() = object : StreamSource.Reader {
            override fun read(offset: Long, buffer: ByteArray, length: Int) =
                input.channel.read(java.nio.ByteBuffer.wrap(buffer, 0, length), offset)
            override fun close() {}
        }
        override fun close() = input.close()
    }
    /** A disc image that can be read through the handle the system gave but not opened again: disc readers open
     * their own, so they read this address instead. [release] runs once the last reader is done with it. */
    fun publishDisc(input: java.nio.channels.FileChannel, release: () -> Unit): String? =
        if (closed) null else publish(ChannelSource(input, release), "video.iso")
    /** Positional reads only: the channel's own position is shared with whoever else holds the handle. */
    private class ChannelSource(private val input: java.nio.channels.FileChannel, private val release: () -> Unit) : StreamSource {
        override val size = input.size()
        override fun open() = object : StreamSource.Reader {
            override fun read(offset: Long, buffer: ByteArray, length: Int) = input.read(java.nio.ByteBuffer.wrap(buffer, 0, length), offset)
            override fun close() {}
        }
        override fun close() = release()
    }
    fun isoCacheStats(url: String): Map<String, Long>? = token(url)?.let { (sources[it] as? IsoReadCache)?.stats() }
    /** Retain the same read cache while the foreground player changes files. */
    @Synchronized fun retain(url: String): String? = lease(token(url) ?: return null, url.substringAfterLast('/'))?.also { guests.add(token(it)!!) }
    /** The film [media] names (CloudStreamSource.mediaKey) for the player once more, where a whole-film task or a clip
     * still reads it; [own] are the addresses the player is about to give up. A source of its own beside that one
     * would need connections of its own, and 115 grants two: one request was refused 13 times by its own task. */
    @Synchronized fun retainShared(media: String, own: Collection<String>): String? {
        val leaving=own.mapNotNull(::token).toSet()
        val held=sources.entries.firstOrNull { (key, source) -> key !in leaving && (source as? AdaptiveInterleaveSource)?.sharedMedia == media }?.key ?: return null
        guests.add(held)
        return lease(held, names[held] ?: return null)
    }
    private fun lease(parent: String, name: String): String? {
        val source=sources[parent] ?: return null
        if(closed)return null
        val key=ByteArray(16).also(random::nextBytes).joinToString(""){"%02x".format(it)}
        sources[key]=source;meters[key]=meters[parent] ?: TransferMeter();diagnostics[key]=Diagnostics();traces[key]=ProxyRequestTrace();names[key]=name
        return "http://127.0.0.1:${socket.localPort}/$key/$name"
    }
    @Synchronized fun revoke(url: String) { token(url)?.let { key ->
        meters.remove(key);val source=sources.remove(key);diagnostics.remove(key);traces.remove(key);names.remove(key);val guest=guests.remove(key)
        if(source!=null){if(sources.values.none{it===source})source.close() else if(!guest)source.releaseIdle()}
        reverseViews.remove(key)?.let(::revoke)
    } }

    private fun record(token: String, source: StreamSource, attempt: Long, error: Exception) {
        if (!closed && sources[token] === source && !Thread.currentThread().isInterrupted && !PlaybackFailure.cancelled(error)) {
            val failure=PlaybackFailure.from(error, "reading")
            diagnostics[token]?.fail(attempt, failure)
            // Another range can recover before the caller samples failure().
            // Keep fixed error fields for diagnosing concurrent readers, with
            // no capability, URL, headers, filename or upstream response body.
            if(BuildConfig.DEBUG && PlaybackPrivacy.diagnostics) runCatching {
                val code=failure.sourceCode.takeIf {it in CloudStreamSource.upstreamReasons}.orEmpty()
                android.util.Log.w("Thru3DNetworkRead","reason=${failure.reason} http_status=${failure.httpStatus} source_code=$code exception=${failure.exceptionType}")
            }
        }
    }

    private fun read(token: String, source: StreamSource, reader: StreamSource.Reader, offset: Long, buffer: ByteArray, length: Int): Int {
        val state = diagnostics[token]
        val attempt = state?.begin() ?: 0
        try {
            val count = reader.read(offset, buffer, length)
            if (count <= 0) throw PlaybackFailureException(PlaybackFailure("stream_interrupted", "reading", "Upstream stream ended before the requested range"))
            state?.success(attempt) // A late failure from an older seek cannot undo this recovery.
            return count
        } catch (error: Exception) { record(token, source, attempt, error); throw error }
    }

    /** Holds a request back until its source may be asked again. False when the player dropped it meanwhile:
     * a jump or a close ends its connection, which this read notices. */
    private fun awaitTurn(client: Socket, input: InputStream, token: String, pace: ReadPacer): Boolean {
        while (!closed && sources.containsKey(token)) {
            val left = pace.waitMs()
            if (left <= 0) { client.soTimeout = 30_000; return true }
            client.soTimeout = left.coerceIn(1, 250).toInt()
            try { if (input.read() < 0) return false } catch (_: SocketTimeoutException) {}
        }
        return false
    }

    private fun serve(client: Socket): Unit = client.use {
        var baiduRange: BaiduPlaybackReadTrace.PlayerRange? = null
        var rangeComplete = false
        var trace: ProxyRequestTrace? = null
        var traceEnd = -1L
        var traceNext = -1L
        try {
            client.soTimeout = 30_000
            val input = BufferedInputStream(client.getInputStream())
            val request = readLine(input) ?: return
            val headers = HashMap<String, String>()
            while (true) {
                val line = readLine(input) ?: return
                if (line.isEmpty()) break
                val colon = line.indexOf(':')
                if (colon > 0) headers[line.substring(0, colon).trim().lowercase()] = line.substring(colon + 1).trim()
            }
            val parts = request.split(' ')
            val output = client.getOutputStream()
            if (parts.size < 3 || parts[0] !in setOf("GET", "HEAD")) return respond(output, 405, "Method Not Allowed")
            val token = parts[1].trimStart('/').substringBefore('/')
            val registered = sources[token] ?: return respond(output, 404, "Not Found")
            val source = try { (registered as? StreamSnapshotSource)?.snapshot() ?: registered }
                catch (_: Exception) { return respond(output, 502, "Bad Gateway") }
            val meter = meters[token]
            if (source is HttpRangeStreamSource && source.size < 0) {
                serveSequential(source, token, parts[0], output)
                return
            }
            val range = parseRange(headers["range"], source.size) ?: return respond(output, 416, "Range Not Satisfiable",
                "Content-Range: bytes */${source.size}\r\n")
            val start = range.first
            val partial = headers.containsKey("range")
            val bounded = headers["range"]?.substringAfter('=')?.trim()?.let { !it.startsWith('-') && !it.endsWith('-') } == true
            // A cached audio packet must not start another CDN read merely
            // because the transient curl client requested 32 MiB after it.
            // MPV's bounded curl requests resume at the advertised Range end.
            // Unbounded FFmpeg HTTP reads can interpret an early response end
            // as EOF. Only bounded clients (MPV curl) can resume this segment.
            val end = if (bounded) (source as? AdaptiveInterleaveSource)?.responseEnd(start, range.second) ?: range.second else range.second
            val head = StringBuilder()
                .append("HTTP/1.1 ").append(if (partial) "206 Partial Content" else "200 OK").append("\r\n")
                .append("Content-Type: application/octet-stream\r\nAccept-Ranges: bytes\r\n")
                .append("Content-Length: ").append(end - start + 1).append("\r\n")
            if (partial) head.append("Content-Range: bytes ").append(start).append('-').append(end).append('/').append(source.size).append("\r\n")
            val responseHead = head.append("Connection: close\r\n\r\n").toString().toByteArray()
            if (parts[0] == "HEAD") { output.write(responseHead); return }
            val pace = diagnostics[token]?.pace
            if (pace != null && !awaitTurn(client, input, token, pace)) return
            val asked = pace?.now() ?: 0
            fun refused(error: Exception) {
                if (!PlaybackFailure.cancelled(error)) pace?.failed(asked, PlaybackFailure.from(error, "reading").httpStatus)
            }
            baiduRange = (source as? AdaptiveInterleaveSource)?.baiduPlaybackTrace?.playerRange(start, range.second, end)
            trace = traces[token]?.also { it.begin(start) }
            traceEnd = end; traceNext = start
            val opening = diagnostics[token]?.begin() ?: 0
            val opened = try { source.open() } catch (error: Exception) { record(token, source, opening, error); refused(error); return respond(output, 502, "Bad Gateway") }
            opened.use { reader ->
                if (reader is BoundedStreamReader) reader.setRangeEnd(end)
                val buffer = ByteArray(if (reader is UpstreamMeteredReader) 64 * 1024 else 512 * 1024)
                var offset = start
                // Validate the upstream status/range before committing a successful HTTP response.
                val first = try { read(token, source, reader, offset, buffer, minOf(buffer.size.toLong(), end - offset + 1).toInt()) }
                    catch (error: Exception) { refused(error); return respond(output, 502, "Bad Gateway") }
                pace?.delivered()
                if (first <= 0) return respond(output, 502, "Bad Gateway")
                baiduRange?.firstByte()
                if (reader !is UpstreamMeteredReader && !source.sharedReadAheadActive) meter?.add(first)
                output.write(responseHead)
                output.write(buffer, 0, first); offset += first
                trace?.sent(first, offset); traceNext = offset
                baiduRange?.sent(first)
                while (offset <= end && !closed) {
                    val count = read(token, source, reader, offset, buffer, minOf(buffer.size.toLong(), end - offset + 1).toInt())
                    if (count <= 0) break
                    if (reader !is UpstreamMeteredReader && !source.sharedReadAheadActive) meter?.add(count)
                    output.write(buffer, 0, count)
                    offset += count
                    trace?.sent(count, offset); traceNext = offset
                    baiduRange?.sent(count)
                }
                output.flush()
                rangeComplete = offset > end
            }
        } catch (_: Throwable) {
            // Client seeks close connections mid-body; that is normal for MPV.
        } finally {
            clients.remove(client)
            baiduRange?.finish(rangeComplete)
            trace?.finish(traceNext, traceEnd)
        }
    }

    private fun serveSequential(source: HttpRangeStreamSource, token: String, method: String, output: OutputStream) {
        val headers = "HTTP/1.1 200 OK\r\nContent-Type: application/octet-stream\r\nAccept-Ranges: none\r\nConnection: close\r\n\r\n".toByteArray()
        if (method == "HEAD") { output.write(headers); return }
        val attempt = diagnostics[token]?.begin() ?: 0
        var sentHeaders = false
        try {
            source.withSequentialBody { input ->
                val buffer = ByteArray(64 * 1024)
                while (!closed) {
                    val count = input.read(buffer)
                    if (count < 0) {
                        mediaRequire(sentHeaders, "Invalid media response")
                        diagnostics[token]?.success(attempt)
                        break
                    }
                    try {
                        if (!sentHeaders) { output.write(headers); sentHeaders = true }
                        output.write(buffer, 0, count)
                    } catch (_: java.io.IOException) { return@withSequentialBody } // decoder closed this request
                    meters[token]?.add(count)
                }
            }
        } catch (error: Exception) {
            record(token, source, attempt, error)
            if (!sentHeaders) respond(output, 502, "Bad Gateway")
        }
    }

    private fun respond(output: OutputStream, code: Int, text: String, extra: String = "") {
        output.write("HTTP/1.1 $code $text\r\n${extra}Content-Length: 0\r\nConnection: close\r\n\r\n".toByteArray())
    }

    private fun readLine(input: BufferedInputStream): String? {
        val line = StringBuilder()
        while (true) {
            val c = input.read()
            if (c < 0) return if (line.isEmpty()) null else line.toString()
            if (c == '\n'.code) return line.toString().trimEnd('\r')
            if (line.length > 8192) return null
            line.append(c.toChar())
        }
    }

    @Synchronized override fun close() {
        closed = true
        try { socket.close() } catch (_: Throwable) {}
        pool.shutdownNow()
        // ConcurrentHashMap's weakly consistent size/iterator can disagree. Kotlin
        // toList() optimizes size==1 by calling next() without hasNext(), racing a
        // completed client. Iterate the concurrent set directly during shutdown.
        clients.forEach { runCatching { it.close() } }; clients.clear()
        sources.values.distinct().forEach { runCatching { it.close() } }
        diagnostics.clear()
        traces.clear()
        sources.clear()
        meters.clear()
    }

    companion object {
        /** 0.6 s of the fastest recordings (200 Mbit/s), which two readers with one read-ahead stay within. */
        private const val PAIRED_WINDOW_BYTES = 16 * 1024 * 1024
        /** Inclusive [start, end] for a single "bytes=" range, whole file when absent; null if unsatisfiable. */
        fun parseRange(header: String?, size: Long): Pair<Long, Long>? {
            if (size <= 0) return null
            if (header == null) return 0L to size - 1
            if (',' in header) return null
            val spec = header.trim().removePrefix("bytes=").trim()
            val dash = spec.indexOf('-')
            if (!header.trim().startsWith("bytes=") || dash < 0) return null
            val first = spec.substring(0, dash).trim(); val last = spec.substring(dash + 1).trim()
            return try {
                if (first.isEmpty()) {
                    val suffix = last.toLong()
                    if (suffix <= 0) null else maxOf(0L, size - suffix) to size - 1
                } else {
                    val start = first.toLong()
                    val end = if (last.isEmpty()) size - 1 else minOf(last.toLong(), size - 1)
                    if (start < 0 || start >= size || start > end) null else start to end
                }
            } catch (_: NumberFormatException) { null }
        }
    }
}
