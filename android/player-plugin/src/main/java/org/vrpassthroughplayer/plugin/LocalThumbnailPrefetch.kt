package org.vrpassthroughplayer.plugin

import android.content.ContentUris
import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.ImageDecoder
import android.graphics.Matrix
import android.media.ExifInterface
import android.net.Uri
import android.os.Build
import android.os.CancellationSignal
import android.os.Environment
import android.os.ParcelFileDescriptor
import android.provider.MediaStore
import android.util.Size
import org.json.JSONObject
import org.json.JSONArray
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.Closeable
import java.io.File
import java.io.IOException
import java.net.SocketTimeoutException
import java.nio.file.Files
import java.nio.file.LinkOption.NOFOLLOW_LINKS
import java.nio.ByteBuffer
import java.nio.file.attribute.BasicFileAttributes
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import java.util.concurrent.ScheduledThreadPoolExecutor
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicReference

/** Optional readers, at most [slots] at a time, independent of foreground storage, photo and player
 *  executors. A reader keeps its slot until it has really stopped, cancelled or not. */
internal class LocalThumbnailPrefetch(
    private val context: () -> Context?,
    /** The native reader gives up after 2 s, the opening of the file not counted. */
    private val deadlineMs: Long = 2900,
    private val smb: ((String) -> StreamSource.Reader)? = null,
    private val dlna: ((String, String) -> DlnaThumbnailReader?)? = null,
    private val dlnaChildren: ((String, String, Work) -> JSONArray)? = null,
    /** The reader thread's priority; the media library's background pictures read at the lowest. */
    private val priority: Int = Thread.NORM_PRIORITY,
    private val slots: Int = 1,
    private val fixture: ((Work) -> Result?)? = null,
) : Closeable {
    data class Request(val uri: String, val kind: String, val directoryLimit: Int,
        val visit: Int, val names: List<String>, val size: Long = -1,
        val resource: String = "", val sidecar: String = "", val sidecarSize: Long = -1, val whole: Boolean = false,
        val cloudId: String = "", val modified: Long = -1, val thumb: Boolean = false)

    data class Result(val jpg: ByteArray, val uri: String, val size: Long = -1, val modified: Long = -1,
        val entry: JSONObject? = null)

    class Work(val id: Int, val request: Request) {
        val cancelled = AtomicBoolean()
        val abandoned = AtomicBoolean()
        @Volatile var closing = false
        val abort = AtomicReference<(() -> Unit)?>()
        @Volatile var started = false
        @Volatile var finished = false
        @Volatile var temporary = false
        /** "busy": gave way, the same file may be asked for again. "skipped": nothing was learned about the file. */
        @Volatile var outcome = ""
        @Volatile var sampled = 0
        @Volatile var stage = "open"
        @Volatile var timedOut = false
        var reason = ""
        var transport = ""
        var container = ""
        var codec = ""
        var httpStatus = 0
        var mediaBytes = 0L
        var elapsedMs = 0L
        var result: Result? = null
        /** What the file showed of itself on the way to its picture, for the library's list rows. */
        @Volatile var facts: JSONObject? = null

        fun picture(width: Int, height: Int, orientation: Int = 1) {
            if (width > 0 && height > 0) facts = if (orientation in 5..8) LocalThumbnailPrefetch.facts("image", height, width) else LocalThumbnailPrefetch.facts("image", width, height)
        }

        fun miss(reason: String): Nothing? {
            this.reason = reason
            return null
        }

        fun skip(): Nothing? { outcome = "skipped"; return null }

        /** Reads unless browsing or opening needs the drive, and stops as soon as it does. */
        fun <T> givingWay(reads: CloudCoverReads, stop: CloudCancellation, read: (CloudCancellation) -> T): T? {
            var began = false
            return try { interruptible(stop::cancel) { reads.ifIdle(stop) { began = true; read(stop) } } }
            finally { if (!cancelled.get() && (!began || stop.cancelled)) outcome = "busy" }
        }

        fun diagnostic(): JSONObject = JSONObject().put("stage", stage)
            .put("reason", if (timedOut) "deadline" else if (cancelled.get()) "cancelled" else reason)
            .put("transport", transport).put("container", container).put("codec", codec)
            .put("worker_ms", elapsedMs).apply {
                if (httpStatus > 0) put("http_status", httpStatus)
                if (mediaBytes > 0) put("media_bytes", mediaBytes)
            }

        fun checkActive() {
            if (cancelled.get() || Thread.currentThread().isInterrupted) throw InterruptedException()
        }

        fun <T> interruptible(stop: () -> Unit, read: () -> T): T {
            abort.set(stop)
            return try { checkActive(); read() }
            finally { abort.compareAndSet(stop, null) }
        }
    }

    private val jobs = ConcurrentHashMap<Int, Work>()
    private val ids = AtomicInteger()
    private val reader = Executors.newFixedThreadPool(slots) { Thread(it, "LocalThumbnail").apply { isDaemon = true; priority = this@LocalThumbnailPrefetch.priority } }
    // Closing a network reader may wait for its server: never in the way of another reader's deadline.
    private val watchdog = ScheduledThreadPoolExecutor(slots) { Thread(it, "LocalThumbnailDeadline").apply { isDaemon = true } }
        .apply { removeOnCancelPolicy = true }
    @Volatile private var closed = false
    @Volatile private var lastTrailNs = 0L
    /** What MediaStore already recorded for a file (it keeps no frame rate), with the picture it can give. */
    private class Stored(val uri: Uri, val size: Long, val seconds: Long, val facts: JSONObject?)
    private val storeLock = Any() // guards the two below; a query names the whole page, so the others wait for it
    private var storeFolder = ""
    private val stored = LinkedHashMap<String, Stored?>()

    fun request(raw: String): Int {
        if (closed || raw.length > 64000) return -1
        val json = runCatching { JSONObject(raw) }.getOrNull() ?: return -1
        val uri = json.optString("uri")
        val kind = json.optString("kind")
        if (uri.isBlank() || uri.length > 8192 || kind !in setOf("image", "video", "folder")) return -1
        val listed = json.optJSONArray("names")
        val names = if (listed == null) emptyList() else (0 until minOf(listed.length(), STORE_NAMES)).map { listed.optString(it) }
        val request = Request(uri, kind, json.optInt("sample_limit").coerceIn(0, 32), json.optInt("visit"), names,
            json.optLong("size", -1), json.optString("resource"), json.optString("sidecar"), json.optLong("sidecar_size", -1), json.optBoolean("whole"),
            json.optString("cloud_id"), json.optLong("modified", -1), json.optBoolean("thumb"))
        val job = Work(ids.incrementAndGet(), request)
        synchronized(jobs) {
            if (jobs.size >= slots) return -1
            jobs[job.id] = job
        }
        try { reader.execute { run(job) } }
        catch (_: RuntimeException) { jobs.remove(job.id, job); return -1 }
        return job.id
    }

    private fun run(job: Work) {
        runCatching { android.os.Process.setThreadPriority(android.os.Process.THREAD_PRIORITY_BACKGROUND) }
        val began = System.nanoTime()
        val source = when (job.request.uri.substringBefore(':')) {
            "file", "content" -> "local"
            "smb" -> "smb"
            "cloud" -> "cloud"
            "dlna" -> "dlna"
            else -> "unknown"
        }
        val trail = PlaybackPrivacy.diagnostics && (lastTrailNs == 0L || began - lastTrailNs >= 4_000_000_000L)
        if (trail) {
            lastTrailNs = began
            CrashTrail.mark("thumbnail.begin", "job=${job.id} source=$source kind=${job.request.kind}")
        }
        val patience = if (job.request.thumb) CLOUD_THUMBNAIL_MS else deadlineMs
        val deadline = runCatching { watchdog.schedule({ abort(job) }, patience, TimeUnit.MILLISECONDS) }.getOrNull()
        try {
            job.checkActive()
            job.started = true
            job.result = if (fixture != null) fixture.invoke(job) else context()?.let { load(it, job) }
        } catch (error: IOException) {
            job.reason = when {
                error is SocketTimeoutException -> "io_timeout"
                error is CloudThumbnailFailure -> "cloud_" + error.result
                source == "smb" && SmbClientPolicy.needsCredentials(error) -> "smb_access_denied"
                else -> "io_error"
            }
            job.temporary = true
        } catch (_: InterruptedException) {
            job.cancelled.set(true)
        } catch (_: RuntimeException) {
            job.reason = "reader_failed"
        } catch (_: Exception) {
            // Checked exceptions such as a DLNA server's malformed XML (SAXParseException) would
            // otherwise escape this executor thread and end the process (Meta crash b25c6abb).
            job.reason = "reader_failed"
        } finally {
            deadline?.cancel(false)
            job.abort.set(null)
            job.elapsedMs = TimeUnit.NANOSECONDS.toMillis(System.nanoTime() - began)
            if (trail && PlaybackPrivacy.diagnostics) {
                val outcome = if (job.timedOut) "deadline" else if (job.cancelled.get()) "cancelled"
                    else if (job.result != null) "ready" else if (job.reason.isNotEmpty()) job.reason else "missing"
                CrashTrail.mark("thumbnail.end", "job=${job.id} stage=${job.stage} result=$outcome ms=${job.elapsedMs}")
            }
            synchronized(job) {
                job.finished = true
                releaseAbandoned(job)
            }
        }
    }

    fun state(id: Int): String {
        val job = jobs[id] ?: return """{"state":"gone"}"""
        return synchronized(job) {
            val finished = job.finished && !job.closing
            val result = job.result.takeIf { finished && !job.cancelled.get() }
            val state = when {
                job.cancelled.get() -> if (finished) "cancelled" else "cancelling"
                result != null -> "ready"
                finished -> job.outcome.ifEmpty { if (job.temporary) "temporary" else "missing" }
                job.started -> "reading"
                else -> "queued"
            }
            JSONObject().put("state", state).put("sampled", job.sampled)
                .apply {
                    if (finished && PlaybackPrivacy.diagnostics) put("diagnostic", job.diagnostic())
                    result?.let { put("uri", it.uri).put("size", it.size).put("modified", it.modified).put("entry", it.entry).put("facts", job.facts) }
                }.toString()
        }
    }

    fun take(id: Int): ByteArray {
        val job = jobs[id] ?: return byteArrayOf()
        return synchronized(job) {
            if (job.finished && job.closing) job.abandoned.set(true)
            if (!job.finished || job.closing || !jobs.remove(id, job) || job.cancelled.get()) byteArrayOf()
            else job.result?.jpg ?: byteArrayOf()
        }
    }

    fun cancel(id: Int) {
        val job = jobs[id] ?: return
        if (!beginCancel(job)) return
        if (runCatching { watchdog.execute { closeActive(job) } }.isFailure) {
            synchronized(job) { job.closing = false; releaseAbandoned(job) }
        }
    }

    fun abandon(id: Int) {
        val job = jobs[id] ?: return
        job.abandoned.set(true)
        cancel(id)
        synchronized(job) { releaseAbandoned(job) }
    }

    private fun abort(job: Work) {
        if (beginCancel(job, timedOut = true)) {
            if (PlaybackPrivacy.diagnostics && deadlineTrailAllowed()) {
                CrashTrail.mark("thumbnail.deadline", "job=${job.id} stage=${job.stage}")
            }
            closeActive(job)
        }
    }

    private var deadlineTrailNs = 0L
    @Synchronized private fun deadlineTrailAllowed(): Boolean {
        val now = System.nanoTime()
        if (deadlineTrailNs != 0L && now - deadlineTrailNs < 4_000_000_000L) return false
        deadlineTrailNs = now
        return true
    }

    private fun beginCancel(job: Work, timedOut: Boolean = false): Boolean = synchronized(job) {
        if (jobs[job.id] !== job || !job.cancelled.compareAndSet(false, true)) return false
        job.timedOut = timedOut
        job.closing = true
        true
    }

    private fun closeActive(job: Work) {
        runCatching { job.abort.getAndSet(null)?.invoke() }
        synchronized(job) { job.closing = false; releaseAbandoned(job) }
    }

    private fun releaseAbandoned(job: Work) {
        if (job.abandoned.get() && job.finished && !job.closing) jobs.remove(job.id, job)
    }

    override fun close() {
        closed = true
        jobs.keys.toList().forEach(::cancel)
        reader.shutdownNow()
        watchdog.shutdown()
    }

    private fun load(context: Context, job: Work): Result? {
        PhotoMemory.attach(context)
        val request = job.request
        val uri = Uri.parse(request.uri)
        if (uri.scheme == "cloud") {
            job.transport = "cloud"
            if (request.thumb) {
                job.stage = "cloud_thumbnail"
                val small = CloudLibrary.thumbnail(job) ?: return job.miss("no_picture")
                job.checkActive()
                val jpg = decodeRemotePhoto(small, false, job)
                job.facts = null // The small picture's size is not the film's.
                return jpg?.let { Result(it, request.uri, request.size, request.modified) }
            }
            job.temporary = true
            val bytes = CloudLibrary.coverBytes(job) ?: return job.miss("cover_unavailable")
            job.checkActive()
            job.temporary = false
            val jpg = decodeRemotePhoto(bytes, false, job) ?: return null
            return Result(jpg, request.uri, request.size, request.modified)
        }
        if (uri.scheme in setOf("smb", "dlna")) return network(uri, job)
        if (uri.scheme == "content") {
            job.stage = "media_store"
            if (request.kind == "folder" || uri.authority != MediaStore.AUTHORITY ||
                uri.pathSegments.firstOrNull() != MediaStore.VOLUME_EXTERNAL_PRIMARY) return null
            val pixels = system(context, uri, job)
            if (pixels != null) return Result(pixels, request.uri)
            val collection = if (request.kind == "video") "video" else "images"
            if (uri.pathSegments.getOrNull(1) != collection) return null
            job.checkActive()
            val signal = CancellationSignal()
            val file = job.interruptible(signal::cancel) {
                context.contentResolver.openFileDescriptor(uri, "r", signal)
            } ?: return null
            val size = file.statSize
            return ParcelFileDescriptor.AutoCloseInputStream(file).use { input ->
                val reader = channelReader(input.channel)
                val picture = if (request.kind == "video") video(reader, size, LOCAL_VIDEO_BYTES, job)
                    else remotePhoto(reader, size, job)
                picture?.let { Result(it, request.uri) }
            }
        }
        if (uri.scheme != "file" || !uri.authority.isNullOrEmpty() || uri.path.isNullOrBlank()) return null
        @Suppress("DEPRECATION")
        val root = Environment.getExternalStorageDirectory().canonicalFile
        val original = File(uri.path!!).absoluteFile
        val file = original.canonicalFile
        if (!file.toPath().startsWith(root.toPath()) || file != original || file.name.startsWith('.')) return null
        return if (request.kind == "folder") folder(file, job)
        else {
            val before = attributes(file) ?: return null
            val pixels = if (request.kind == "video") localVideo(context, root, file, before.size(), job)
                else localPhoto(context, root, file, before.size(), job)
            if (pixels == null) null
            else if (changed(file, before)) job.miss("source_changed")
            else Result(pixels, request.uri, before.size(), listedTime(file))
        }
    }

    private fun localVideo(context: Context, root: File, file: File, size: Long, job: Work): ByteArray? {
        job.stage = "media_store"
        val known = stored(context, root, file, job)
        val systemPicture = known?.let { system(context, it.uri, job) }
        if (systemPicture != null) { job.facts = known.facts; return systemPicture }
        job.checkActive()
        job.stage = "open"
        job.transport = "file"
        Files.newByteChannel(file.toPath(), NOFOLLOW_LINKS).use { channel ->
            return video(channelReader(channel), size, LOCAL_VIDEO_BYTES, job)
        }
    }

    /** The system keeps small pictures of the photos it has indexed. Asking for one costs more than decoding
     *  an ordinary photo (Quest 3: 12 megapixels in 2.4 MB), so only large files do. A file changed since then
     *  is not that photo any more, and a dual-lens original must be stitched. */
    private fun localPhoto(context: Context, root: File, file: File, size: Long, job: Work): ByteArray? {
        if (size >= STORE_PHOTO_BYTES && file.extension.lowercase() in STORE_PHOTOS && !InsvPhoto.candidate(file)) {
            job.stage = "media_store"
            val known = stored(context, root, file, job)?.takeIf { it.size == size && it.seconds == file.lastModified() / 1000 }
            val picture = known?.let { system(context, it.uri, job, STORE_PHOTO_SIZE) }
            if (picture != null) { job.facts = known.facts; return picture }
            job.checkActive()
        }
        return photo(file, size, job)
    }

    private fun channelReader(channel: java.nio.channels.SeekableByteChannel) = object : StreamSource.Reader {
        override fun read(offset: Long, buffer: ByteArray, length: Int): Int {
            channel.position(offset)
            return channel.read(ByteBuffer.wrap(buffer, 0, length))
        }
        override fun close() = channel.close()
    }

    private fun network(uri: Uri, job: Work): Result? {
        val request = job.request
        val jpg = when (uri.scheme) {
            "smb" -> {
                job.transport = "smb"
                job.stage = "smb_open"
                val opener = smb ?: return null
                val sidecar = request.sidecar.takeIf { request.kind == "video" && it.startsWith("smb://") &&
                    it.substringBeforeLast('/') == request.uri.substringBeforeLast('/') && request.sidecarSize > 0 }
                val declared = if (sidecar == null) null else try {
                    opener(sidecar).use { remotePhoto(it, request.sidecarSize, job) }
                } catch (_: IOException) { job.checkActive(); null }
                if (declared != null) {
                    job.stage = "smb_sidecar"
                    return Result(declared, request.uri, request.size)
                }
                job.stage = "smb_open"
                if (request.kind == "folder" || request.size <= 0) return job.miss("size_unavailable")
                opener(request.uri).use { input ->
                    if (request.kind == "image") remotePhoto(input, request.size, job)
                    else video(input, request.size, SMB_VIDEO_BYTES, job)
                }
            }
            "dlna" -> {
                val server = uri.authority ?: return null
                if (request.kind == "folder") return dlnaFolder(server, uri.pathSegments.singleOrNull() ?: return null, job)
                val url = request.resource.takeIf { it.isNotBlank() } ?: return null
                dlnaPicture(server, url, request.kind == "video", job)
            }
            else -> null
        }
        return jpg?.let { Result(it, request.uri, request.size) }
    }

    private fun dlnaFolder(server: String, objectId: String, job: Work): Result? {
        job.stage = "folder_browse"
        if (job.request.directoryLimit == 0) return null
        val entries = dlnaChildren?.invoke(server, objectId, job) ?: return null
        val candidates = (0 until entries.length()).map { entries.getJSONObject(it) }
            .filter { !it.optBoolean("container") && it.optString("kind") in setOf("video", "image") && it.optString("id").isNotBlank() }
        val child = candidates.firstOrNull { it.optString("kind") == "image" }
            ?: candidates.firstOrNull { it.optString("cover").isNotBlank() } ?: candidates.firstOrNull()
            ?: return job.miss("no_candidate")
        val source = child.optString("uri")
        val cover = child.optString("cover").ifBlank { child.optString("thumbnail_uri") }
        val declared = if (cover.isBlank() || cover == source) null else try {
            dlnaPicture(server, cover, false, job, DLNA_FOLDER_COVER_BYTES)
        } catch (_: IOException) {
            job.checkActive()
            null
        }
        val jpg = declared ?: run {
            job.checkActive()
            if (source.isBlank()) return null
            val remaining = NETWORK_VIDEO_BYTES - job.mediaBytes
            if (remaining <= 1) return job.miss("read_limit")
            dlnaPicture(server, source, child.optString("kind") == "video", job, remaining.toInt())
        } ?: return null
        val uri = "dlna://${Uri.encode(server)}/${Uri.encode(child.getString("id"))}"
        return Result(jpg, uri, child.optLong("size", -1), entry = child)
    }

    private fun dlnaPicture(server: String, url: String, isVideo: Boolean, job: Work,
        byteLimit: Int = NETWORK_VIDEO_BYTES): ByteArray? {
        job.stage = "dlna_probe"
        job.reason = ""
        val reader = dlna?.invoke(server, url) ?: return job.miss("resource_unavailable")
        return reader.use { input ->
            try {
                val probeBytes = job.interruptible(input::close) { input.probe() }
                if (probeBytes > 0) job.mediaBytes += probeBytes
                val remaining = byteLimit - probeBytes.coerceAtLeast(0)
                job.transport = if (input.sequential) "http_prefix" else "http_range"
                if (remaining <= 0) job.miss("read_limit")
                else if (input.size <= 0 && !input.sequential) job.miss("probe_rejected")
                else if (isVideo) video(input, input.size, remaining, job, !input.sequential)
                else remotePhoto(input, input.size, job, remaining.toLong())
            } finally { job.httpStatus = input.httpStatus }
        }
    }

    private fun video(input: StreamSource.Reader, size: Long, bytes: Int, job: Work, seekable: Boolean = true): ByteArray? {
        job.stage = "video_decode"
        job.reason = ""
        if ((seekable && size <= 0) || !OriginalClipNative.supported()) return job.miss("input_unavailable")
        val maxPixels = minOf(40L * 1024 * 1024, PhotoMemory.snapshot().native / 8)
        if (maxPixels <= 0) { job.temporary = true; return job.miss("memory_limit") }
        val bitmap = job.interruptible(input::close) {
            OriginalClipNative.thumbnail(ThumbnailVideoReader(job, input), size, bytes, maxPixels, seekable)
        } ?: return null
        return try { encode(bitmap, 1, job) } finally { bitmap.recycle() }
    }

    private fun remotePhoto(input: StreamSource.Reader, size: Long, job: Work,
        byteLimit: Long = NETWORK_IMAGE_BYTES): ByteArray? {
        val partial = size > byteLimit
        val target = if (partial) minOf(65536L, byteLimit) else if (size < 0) byteLimit else size
        val bytes = job.interruptible(input::close) { readPhotoBytes(input, target, job, size < 0) }
        if (bytes.isEmpty()) return job.miss("short_read")
        if (size < 0 && bytes.size.toLong() == target) return job.miss("read_limit")
        return decodeRemotePhoto(bytes, partial, job)
    }

    private fun decodeRemotePhoto(bytes: ByteArray, partial: Boolean, job: Work): ByteArray? {
        val lenses = !partial && bytes.size > 1024 && InsvPhoto.candidate(bytes, bytes.copyOfRange(bytes.size - 32, bytes.size))
        val jpeg = bytes.size >= 2 && bytes[0] == 0xff.toByte() && bytes[1] == 0xd8.toByte() && !lenses
        val decoded = if (jpeg || (partial && PhotoBitmap.tiffHeader(bytes))) decodePhoto(bytes, partial, job) else null
        if (decoded != null) { job.stage = if (partial) "embedded_photo" else "photo_decode"; return decoded }
        if (partial) return job.miss("no_embedded_photo")
        // File-based photo decoders get a seekable memory file. Original photos never enter
        // the disk cache, even if the app exits in the middle of a preview.
        job.checkActive()
        if (OriginalClipNative.supported()) {
            val fd = OriginalClipNative.thumbnailImageInput(bytes)
            if (fd >= 0) {
                val decodedFile = ParcelFileDescriptor.adoptFd(fd).use { decodePhotoFile(File("/proc/self/fd/${it.fd}"), job) }
                if (decodedFile != null) return decodedFile
            }
        }
        return decodePlatformPhoto(ImageDecoder.createSource(ByteBuffer.wrap(bytes)), job)
    }

    private fun folder(file: File, job: Work): Result? {
        job.stage = "folder_browse"
        if (job.request.directoryLimit <= 0 || !Files.isDirectory(file.toPath(), NOFOLLOW_LINKS)) return null
        var chosen: File? = null
        var best = 0
        Files.newDirectoryStream(file.toPath()).use { entries ->
            job.interruptible(entries::close) {
                val iterator = entries.iterator()
                while (job.sampled < job.request.directoryLimit) {
                    job.checkActive()
                    if (!iterator.hasNext()) break
                    val child = iterator.next().toFile()
                    job.sampled++
                    if (child.name.startsWith('.') || !supportsPhoto(child) || attributes(child) == null) continue
                    val rank = when (child.nameWithoutExtension.lowercase()) {
                        "folder" -> 4
                        "cover" -> 3
                        "poster" -> 2
                        else -> 1
                    }
                    if (rank > best) { chosen = child; best = rank }
                    if (rank == 4) break
                }
            }
        }
        val child = chosen ?: return job.miss("no_candidate")
        val before = attributes(child) ?: return null
        val pixels = photo(child, before.size(), job) ?: return null
        if (changed(child, before)) return null
        return Result(pixels, Uri.fromFile(child).toString(), before.size(), listedTime(child))
    }

    private fun attributes(file: File): BasicFileAttributes? {
        val result = Files.readAttributes(file.toPath(), BasicFileAttributes::class.java, NOFOLLOW_LINKS)
        return result.takeIf { it.isRegularFile && it.size() > 0 }
    }

    private fun changed(file: File, before: BasicFileAttributes): Boolean {
        val after = attributes(file) ?: return true
        return before.size() != after.size() || before.lastModifiedTime() != after.lastModifiedTime()
    }

    private fun stored(context: Context, root: File, file: File, job: Work): Stored? {
        if (Build.VERSION.SDK_INT < 29) return null
        val relative = file.parentFile?.relativeTo(root)?.invariantSeparatorsPath ?: return null
        val directory = if (relative.isEmpty()) "/" else "$relative/"
        val video = job.request.kind == "video"
        return try { synchronized(storeLock) {
            job.checkActive()
            val scope = "${job.request.visit}/$directory"
            if (storeFolder != scope) { storeFolder = scope; stored.clear() }
            val key = "${job.request.kind}/"
            if (!stored.containsKey(key + file.name)) query(context, directory, video, key, file, job)
            stored[key + file.name]
        } } catch (_: IOException) { null } catch (_: RuntimeException) { null }
    }

    /** One query for the names the library is about to ask for. No scan of the MediaStore collection. */
    private fun query(context: Context, directory: String, video: Boolean, key: String, file: File, job: Work) {
        val names = job.request.names.filter { it.length in 1..255 && '/' !in it && '\\' !in it }
        val wanted = (listOf(file.name) + names).distinct().filterNot { stored.containsKey(key + it) }.take(STORE_NAMES)
        val collection = if (video) MediaStore.Video.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
            else MediaStore.Images.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
        val columns = arrayOf(MediaStore.MediaColumns._ID, MediaStore.MediaColumns.DISPLAY_NAME, MediaStore.MediaColumns.WIDTH,
            MediaStore.MediaColumns.HEIGHT, MediaStore.MediaColumns.ORIENTATION, MediaStore.MediaColumns.SIZE,
            MediaStore.MediaColumns.DATE_MODIFIED) + if (video) arrayOf(MediaStore.MediaColumns.DURATION) else emptyArray()
        val selection = "${MediaStore.MediaColumns.RELATIVE_PATH}=? AND ${MediaStore.MediaColumns.DISPLAY_NAME} IN (${wanted.joinToString(",") { "?" }})"
        val cancel = CancellationSignal()
        job.interruptible(cancel::cancel) {
            context.contentResolver.query(collection, columns, selection, (listOf(directory) + wanted).toTypedArray(), null, cancel)?.use { cursor ->
                wanted.forEach { stored[key + it] = null }
                var count = 0
                while (count++ < wanted.size && cursor.moveToNext()) {
                    job.checkActive()
                    val turned = cursor.getInt(4) % 180 != 0
                    val width = cursor.getInt(2); val height = cursor.getInt(3)
                    val shown = if (width <= 0 || height <= 0) null
                        else facts(if (video) "video" else "image", if (turned) height else width, if (turned) width else height)
                            .apply { if (video) ClipLength.shownMs(File(file.parentFile, cursor.getString(1)), cursor.getLong(7)).let { if (it > 0) put("duration_ms", it) } }
                    stored[key + cursor.getString(1)] = Stored(ContentUris.withAppendedId(collection, cursor.getLong(0)),
                        cursor.getLong(5), cursor.getLong(6), shown)
                }
            }
        }
        while (stored.size > 512) stored.remove(stored.keys.first())
    }

    private fun system(context: Context, uri: Uri, job: Work, size: Int = 0): ByteArray? {
        if (Build.VERSION.SDK_INT < 29) return null
        val signal = CancellationSignal()
        return try {
            val bitmap = job.interruptible(signal::cancel) {
                context.contentResolver.loadThumbnail(uri, if (size > 0) Size(size, size) else Size(320, 180), signal)
            }
            try { encode(bitmap, 1, job) } finally { bitmap.recycle() }
        } catch (_: IOException) { null } catch (_: RuntimeException) { null }
    }

    private fun photo(file: File, bytes: Long, job: Work): ByteArray? {
        job.stage = "photo_read"
        job.transport = "file"
        if (!supportsPhoto(file)) return job.miss("unsupported_photo")
        if (bytes <= LOCAL_IMAGE_BYTES) return decodePhotoFile(file, job)
        if (ExtendedPhoto.kind(file) == ExtendedPhoto.RAW || InsvPhoto.candidate(file)) return decodePhotoFile(file, job)
        val jpeg = file.extension.lowercase() in setOf("jpg", "jpeg")
        if (!jpeg) return job.miss("read_limit")
        val payload = ByteArray(64 * 1024)
        var count = 0
        Files.newInputStream(file.toPath(), NOFOLLOW_LINKS).use { input ->
            job.interruptible(input::close) {
                while (count < payload.size) {
                    job.checkActive()
                    val read = input.read(payload, count, minOf(65536, payload.size - count))
                    if (read <= 0) break
                    job.mediaBytes += read
                    count += read
                }
            }
        }
        if (count != payload.size) throw IOException("Short thumbnail input")
        job.stage = "embedded_photo"
        return decodePhoto(payload, true, job) ?: job.miss("no_embedded_photo")
    }

    private fun decodePhotoFile(file: File, job: Work): ByteArray? {
        job.checkActive()
        job.stage = "photo_decode"
        if (InsvPhoto.candidate(file)) InsvPhoto.thumbnail(file, job::checkActive)?.let { panorama ->
            val bounds = PhotoBitmap.bounds(file)
            job.picture(bounds.outWidth, bounds.outHeight, 1)
            return try { encode(panorama, 1, job) } finally { panorama.recycle() }
        }
        val picture: Bitmap
        var orientation = 1
        if (ExtendedPhoto.kind(file) != 0) {
            val preview = ExtendedPhoto.bitmap(file, 512, true, job::checkActive)
            picture = preview.first
            orientation = preview.second[5].toInt()
            job.picture(preview.second[1].toInt(), preview.second[2].toInt(), orientation)
        } else if (PhotoBitmap.isNative(file)) {
            val bounds = PhotoBitmap.bounds(file)
            val sample = sampleSize(bounds.outWidth, bounds.outHeight, MAX_PHOTO_PIXELS) ?: return null
            orientation = PhotoBitmap.orientation(file)
            job.picture(bounds.outWidth, bounds.outHeight, orientation)
            picture = PhotoBitmap.region(file, 0, 0, bounds.outWidth, bounds.outHeight, sample, job::checkActive)
        } else return decodePlatformPhoto(ImageDecoder.createSource(file), job)
        return try { encode(picture, orientation, job) } finally { picture.recycle() }
    }

    private fun decodePlatformPhoto(source: ImageDecoder.Source, job: Work): ByteArray? {
        val picture = try {
            ImageDecoder.decodeBitmap(source) { decoder, info, _ ->
                job.checkActive()
                job.picture(info.size.width, info.size.height)
                val sample = sampleSize(info.size.width, info.size.height, MAX_PHOTO_PIXELS)
                    ?: error("Image too large for background preview")
                decoder.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
                decoder.setTargetSampleSize(sample)
            }
        } catch (_: ImageDecoder.DecodeException) { return job.miss("photo_decode_failed") }
        return try { encode(picture, 1, job) } finally { picture.recycle() }
    }

    private fun decodePhoto(payload: ByteArray, partial: Boolean, job: Work): ByteArray? {
        val exif = runCatching { ExifInterface(ByteArrayInputStream(payload)) }.getOrNull()
        val orientation = exif?.getAttributeInt(ExifInterface.TAG_ORIENTATION, 1) ?: 1
        val data = if (partial) exif?.thumbnail?.takeIf { it.size in 1..65536 } ?: return null else payload
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(data, 0, data.size, bounds)
        // A large JPEG shows its embedded preview: its own size is in the EXIF, not the preview's.
        if (!partial) job.picture(bounds.outWidth, bounds.outHeight, orientation)
        else exif?.let {
            val width = it.getAttributeInt(ExifInterface.TAG_PIXEL_X_DIMENSION, 0).takeIf { value -> value > 0 } ?: it.getAttributeInt(ExifInterface.TAG_IMAGE_WIDTH, 0)
            val height = it.getAttributeInt(ExifInterface.TAG_PIXEL_Y_DIMENSION, 0).takeIf { value -> value > 0 } ?: it.getAttributeInt(ExifInterface.TAG_IMAGE_LENGTH, 0)
            job.picture(width, height, orientation)
        }
        if (bounds.outMimeType != "image/jpeg") return null
        val sample = sampleSize(bounds.outWidth, bounds.outHeight) ?: return null
        job.checkActive()
        val bitmap = BitmapFactory.decodeByteArray(data, 0, data.size, BitmapFactory.Options().apply { inSampleSize = sample }) ?: return null
        return try { encode(bitmap, orientation, job) } finally { bitmap.recycle() }
    }

    private fun supportsPhoto(file: File): Boolean = file.extension.lowercase() in MediaKinds.images

    private fun encode(bitmap: Bitmap, orientation: Int, job: Work): ByteArray? {
        job.checkActive()
        val transform = Matrix().apply {
            when (orientation) {
                2 -> setScale(-1f, 1f)
                3 -> setRotate(180f)
                4 -> setScale(1f, -1f)
                5 -> { setRotate(90f); postScale(-1f, 1f) }
                6 -> setRotate(90f)
                7 -> { setRotate(270f); postScale(-1f, 1f) }
                8 -> setRotate(270f)
            }
        }
        val upright = Bitmap.createBitmap(bitmap, 0, 0, bitmap.width, bitmap.height, transform, true)
        try {
            val width = minOf(upright.width, (upright.height.toLong() * 320 / 180).toInt().coerceAtLeast(1))
            val height = minOf(upright.height, (upright.width.toLong() * 180 / 320).toInt().coerceAtLeast(1))
            val cropped = Bitmap.createBitmap(upright, (upright.width - width) / 2, (upright.height - height) / 2, width, height)
            try {
                var scaled = Bitmap.createScaledBitmap(cropped, 320, 180, true)
                try {
                    job.checkActive()
                    // As ThumbnailCache.fit: cropped unless the setting asks for whole pictures, which lie
                    // over a blurred, darkened copy of themselves.
                    if (shownWhole(upright.width, upright.height, job.request.whole)) scaled = whole(upright, scaled).also { if (scaled !== cropped && scaled !== it) scaled.recycle() }
                    val buffer = ByteArrayOutputStream()
                    return if (scaled.compress(Bitmap.CompressFormat.JPEG, 82, buffer)) buffer.toByteArray() else null
                } finally { if (scaled !== cropped) scaled.recycle() }
            } finally { if (cropped !== upright) cropped.recycle() }
        } finally { if (upright !== bitmap) upright.recycle() }
    }

    private fun whole(upright: Bitmap, filled: Bitmap): Bitmap {
        val result = Bitmap.createBitmap(320, 180, Bitmap.Config.ARGB_8888)
        val canvas = android.graphics.Canvas(result)
        val smooth = android.graphics.Paint(android.graphics.Paint.FILTER_BITMAP_FLAG)
        val tiny = Bitmap.createScaledBitmap(filled, 16, 9, true)
        canvas.drawBitmap(tiny, null, android.graphics.Rect(0, 0, 320, 180), smooth)
        if (tiny !== filled) tiny.recycle()
        canvas.drawColor(android.graphics.Color.argb(140, 0, 0, 0))
        val (width, height) = wholeSize(upright.width, upright.height)
        val picture = Bitmap.createScaledBitmap(upright, width, height, true)
        canvas.drawBitmap(picture, ((320 - width) / 2).toFloat(), ((180 - height) / 2).toFloat(), null)
        if (picture !== upright) picture.recycle()
        return result
    }

    companion object {
        /** Whether a picture is shown whole in the 320x180 tile: only with [all], and not in the tile's own shape. */
        fun shownWhole(width: Int, height: Int, all: Boolean): Boolean =
            all && width.toLong() * 180 != height.toLong() * 320
        /** The size of a picture shown whole in the 320x180 tile. */
        fun wholeSize(width: Int, height: Int): Pair<Int, Int> {
            val byHeight = (180L * width / height.coerceAtLeast(1)).toInt()
            return if (byHeight <= 320) byHeight.coerceAtLeast(1) to 180
            else 320 to (320L * height / width.coerceAtLeast(1)).toInt().coerceIn(1, 180)
        }
        private const val LOCAL_IMAGE_BYTES = 32L * 1024 * 1024
        private const val LOCAL_VIDEO_BYTES = 12 * 1024 * 1024
        const val NETWORK_IMAGE_BYTES = 4L * 1024 * 1024

        fun readPhotoBytes(input: StreamSource.Reader, target: Long, job: Work, unknownSize: Boolean = false): ByteArray {
            require(target in 0..NETWORK_IMAGE_BYTES)
            job.stage = "photo_read"
            val payload = ByteArray(target.toInt())
            val chunk = ByteArray(minOf(payload.size, 128 * 1024))
            var count = 0
            while (count < payload.size) {
                job.checkActive()
                val read = input.read(count.toLong(), chunk, minOf(chunk.size, payload.size - count))
                if (read == 0 && unknownSize) break
                if (read <= 0) throw IOException("Short image preview")
                job.mediaBytes += read
                chunk.copyInto(payload, count, 0, read)
                count += read
            }
            return if (count == payload.size) payload else payload.copyOf(count)
        }
        private const val NETWORK_VIDEO_BYTES = 4 * 1024 * 1024
        /** The index of a long 60 fps film alone is over 4 MB, and a place past its opening is found through it.
         *  A film of half an hour takes 1 to 2.5 MB (2027-01-02). */
        private const val SMB_VIDEO_BYTES = 12 * 1024 * 1024
        /** A page of tiles and the next one. */
        private const val STORE_NAMES = 40
        /** A first connection to PikPak took up to 2.5 s (2027-01-02). The core gives up after 6 s and says why. */
        private const val CLOUD_THUMBNAIL_MS = 6500L
        private val STORE_PHOTOS = setOf("jpg", "jpeg", "png", "webp")
        /** Asked at 320x180, the system halves by the shorter side and an upright photo comes back too narrow. */
        private const val STORE_PHOTO_SIZE = 640
        private const val STORE_PHOTO_BYTES = 4L * 1024 * 1024
        private const val DLNA_FOLDER_COVER_BYTES = 512 * 1024
        private const val MAX_PHOTO_PIXELS = 128_000_000L

        /** The time the folder listing gives the same file, which the library checks a picture against. From
         *  Android 14 on, Files.readAttributes stops at whole seconds where File.lastModified has the
         *  milliseconds, and every finished local preview was thrown away as another file's. */
        internal fun listedTime(file: File): Long = file.lastModified()

        internal fun facts(kind: String, width: Int, height: Int): JSONObject =
            JSONObject().put("kind", kind).put("width", width).put("height", height)

        internal fun sampleSize(width: Int, height: Int, maxPixels: Long = 40_000_000L): Int? {
            if (width !in 1..65535 || height !in 1..65535 || width.toLong() * height > maxPixels) return null
            var sample = 1
            while (maxOf(width, height) / sample > 512) sample *= 2
            return sample
        }
    }
}
