package org.vrpassthroughplayer.plugin

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.net.URI
import java.util.UUID
import java.util.concurrent.ArrayBlockingQueue
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.FutureTask
import java.util.concurrent.ThreadPoolExecutor
import java.util.concurrent.TimeUnit

/** Why a listed picture could not be had, for the diagnostic log: each address tried, in fixed words and numbers,
 * never the address itself. */
internal fun coverRefusal(error: Throwable): String = (listOf(error) + error.suppressed).take(3).joinToString(" ") {
    val failure = it as? MediaServerFailure
    when {
        failure == null -> if (it is java.io.IOException) "read" else "other"
        failure.redirectHost.isNotEmpty() -> "redirect_" + failure.redirectHost
        failure.httpStatus > 0 -> "http_" + failure.httpStatus
        failure.transportError.isNotEmpty() -> MediaServerConnectTrace.transportCategory(failure.transportError).lowercase()
        failure.code == "Server response too large" || failure.code == "Cover too large" -> "too_large"
        else -> "unreadable"
    }
}
/** App-private server profiles. UI requests never return the key. */
internal object MediaServerStore {
    private fun store(context: Context) = CloudAccountStore(context, "media-servers-v1.bin", "quest_media_servers_v1")
    @Synchronized fun accounts(context: Context): List<MediaServerAccount> {
        val data = store(context).load()
        return (0 until data.length()).map { data.getJSONObject(it).let { a ->
            MediaServerAccount(a.getString("id"), a.getString("name"), a.getString("base"), a.getString("key"),
                a.optString("provider", "stash"), a.optString("user_id"), a.optString("username"), a.optString("client"))
        } }
    }
    fun get(context: Context, id: String) = accounts(context).find { it.id == id } ?: throw MediaServerFailure("Server removed")
    @Synchronized fun save(context: Context, value: MediaServerAccount, previous: String? = null) {
        val all = accounts(context).filterNot { it.id == value.id || it.id == previous } + value
        mediaRequire(all.size <= 16, "Too many servers")
        store(context).save(JSONArray().apply { all.forEach { put(it.json(true)) } })
        if (previous != null && previous != value.id) {
            MediaServerLibrary.invalidate(previous)
            File(context.cacheDir, "media-servers/$previous").deleteRecursively()
        }
        MediaServerLibrary.invalidate(value.id)
    }
    @Synchronized fun remove(context: Context, id: String) {
        mediaRequire(id.matches(Regex("[A-Za-z0-9-]{1,64}")))
        get(context, id)
        store(context).save(JSONArray().apply { accounts(context).filterNot { it.id == id }.forEach { put(it.json(true)) } })
        MediaServerLibrary.invalidate(id)
        File(context.cacheDir, "media-servers/$id").deleteRecursively()
    }
}

internal object MediaServerPosterCache {
    const val DIRECTORY = "media-servers"
    @Volatile var generation = 0L
        private set

    fun usage(cacheDir: File): Pair<Long, Long> = synchronized(MediaServerStore) {
        val files = posters(cacheDir)
        files.size.toLong() to files.sumOf { it.length() }
    }

    fun clear(cacheDir: File): Boolean = synchronized(MediaServerStore) {
        generation++
        var success = true
        for (file in posters(cacheDir)) if (!file.delete() && file.exists()) success = false
        success
    }

    fun prune(cacheDir: File, keep: File) {
        val files = posters(cacheDir)
        val totalLimit = 128L * 1024 * 1024
        val animationLimit = 16L * 1024 * 1024
        var animationBytes = 0L
        var bytes = 0L
        for (file in files) {
            val size = file.length()
            bytes += size
            if (file.extension == "anim") animationBytes += size
        }
        if (bytes <= totalLimit && animationBytes <= animationLimit) return
        // Drop old optional originals before evicting ordinary posters.
        for (file in files.sortedWith(compareBy<File> { it.extension != "anim" }.thenBy { it.lastModified() })) {
            if (bytes <= totalLimit && (animationBytes <= animationLimit || file.extension != "anim")) break
            if (file == keep) continue
            val size = file.length()
            if (file.delete()) {
                bytes -= size
                if (file.extension == "anim") animationBytes -= size
            }
        }
    }

    private fun posters(cacheDir: File): List<File> =
        File(cacheDir, DIRECTORY).listFiles().orEmpty().filter { it.isDirectory }
            .flatMap { directory -> directory.listFiles().orEmpty().filter { it.isFile && (it.extension == "jpg" || it.extension == "anim") } }
}

/** How an address answered a byte range it did not serve (see HttpRangeStreamSource.rangeAnswer). */
private val rangeAnswer = Regex("status=[0-9]{3} accept_ranges=(absent|bytes|none|other) length=(known|unknown)")
/** Why a server offered no original stream (see streamRefusal). */
private val streamRefusalWords = Regex("error=([A-Za-z]{1,40}) sources=([0-9]{1,3}) excluded=([a-z_]{1,32})")

internal class MediaServerLibrary(private val context: () -> Context?, private val streams: () -> LocalStreamServer,
    private val nextId: () -> Int,
    private val accounts: () -> List<MediaServerAccount> = {
        MediaServerStore.accounts(context() ?: throw MediaServerFailure("Server unavailable"))
    }, private val getAccount: (String) -> MediaServerAccount = { id ->
        MediaServerStore.get(context() ?: throw MediaServerFailure("Server unavailable"), id)
    }, private val reports: MediaServerPlaybackReporter = MediaServerPlaybackReporter(),
    /** The local media library answers as the reserved server id "local". */
    private val local: LocalLibrary? = null, private val emit: (Int, String) -> Unit) {
    // Godot keeps up to four cover requests in flight (2026-12-02); a fifth thread keeps a page,
    // detail or playback request from queueing behind them.
    private val pool = ThreadPoolExecutor(5, 5, 0, TimeUnit.MILLISECONDS, ArrayBlockingQueue(24), { Thread(it, "QuestMediaServer") })
    private class Job(val server: String) { @Volatile var http: MediaServerHttp? = null; @Volatile var future: FutureTask<Unit>? = null }
    private val jobs = ConcurrentHashMap<Int, Job>()
    private val leases = ConcurrentHashMap<String, Pair<String, LocalStreamServer>>()
    private data class Playback(val account: MediaServerAccount, val scene: String,
        val stream: MediaStreamLink, val videoUrl: String)
    private val playback = ConcurrentHashMap<String, Playback>()
    private val captureReaders = ConcurrentHashMap<String, Playback>()
    /** By local address: a file that only plays while it is its Stash scene's primary one. */
    private val lent = ConcurrentHashMap<String, Pair<MediaServerAccount, String>>()
    /** Films this run has opened: a server that now refuses one is refusing for the moment. */
    private val opened = object : LinkedHashMap<String, Unit>() {
        override fun removeEldestEntry(eldest: MutableMap.MutableEntry<String, Unit>?) = size > 32
    }
    /** Milliseconds before asking a refusing server again; tests shorten them. */
    internal var askAgainMs = longArrayOf(1000, 2000)
    /** The same for a server that says the questions come too fast. */
    internal var tooFastMs = longArrayOf(1000, 2000, 3000)
    @Volatile private var closed = false
    init { instances.add(this) }
    fun playbackState(raw: String) {
        if (closed || raw.length > 4096) return
        runCatching {
            val data = JSONObject(raw)
            val token = data.getString("token")
            if (data.optString("action") == "stop") { reports.stop(token); return }
            mediaRequire(data.optString("action") == "state")
            val selected = playback[data.getString("uri")] ?: return
            val metadata = selected.stream.playback ?: return
            fun index(name: String): Int? = if (data.has(name) && !data.isNull(name)) data.getInt(name) else null
            reports.observe(token, selected.account, metadata, MediaServerPlaybackState(
                data.getLong("position_ms"), data.getBoolean("paused"), data.optBoolean("can_seek"),
                data.optBoolean("muted"), data.optInt("volume", 100), index("audio"), index("subtitle"),
                data.optDouble("speed", 1.0), data.optLong("seek"), data.optString("audio_selection").take(32),
                data.optString("subtitle_selection").take(32)))
        }
    }
    fun playbackToken() = reports.nextToken()
    fun playbackPrivacyChanged() = reports.privacyChanged()
    fun playbackPaused() = reports.pause()
    fun playbackReportInterval(value: Int) = reports.setIntervalMs(value)
    fun request(raw: String): Int {
        if (closed || raw.length > 1024 * 1024) return -1
        val req = runCatching { JSONObject(raw) }.getOrNull() ?: return -1
        if (raw.length > 32768 && req.optString("action") != "komga_stars") return -1
        val posterGeneration = MediaServerPosterCache.generation
        val id = nextId(); val job = Job(if (req.optString("action") == "remove") "" else req.optString("server_id")); jobs[id] = job
        val task = FutureTask<Unit> {
            val result = try {
                val payload = if (req.optString("action") == "servers") JSONObject().put("servers", JSONArray().apply { accounts().forEach { account ->
                    val capabilities = MediaServerHttp(account).use { http -> mediaClient(account, http).capabilities() }
                    put(account.json().put("capabilities", capabilities))
                } })
                else if (req.optString("action") == "remove") {
                    val app = context() ?: throw MediaServerFailure("Server unavailable")
                    MediaServerStore.remove(app, req.getString("server_id"))
                    JSONObject()
                } else if (job.server == LocalLibraryIndex.SERVER) {
                    (local ?: throw MediaServerFailure("Server unavailable")).request(req) { jobs[id] !== job || closed || Thread.currentThread().isInterrupted }
                } else {
                    val app = context() ?: throw MediaServerFailure("Server unavailable")
                    val account = MediaServerStore.get(app, job.server)
                    MediaServerHttp(account).use { http ->
                        job.http = http
                        mediaRequire(jobs[id] === job && !closed, "Request cancelled")
                        val client = mediaClient(account, http)
                        when (req.optString("action")) {
                            "home" -> client.home(req)
                            "home_resume" -> (client as? EmbyClient ?: throw MediaServerFailure("Server query unsupported")).homeResume()
                            "komga_stars" -> (client as? KomgaClient ?: throw MediaServerFailure("Server query unsupported")).syncStars(req)
                            "book_info" -> (client as? KomgaClient ?: throw MediaServerFailure("Server query unsupported")).info(req)
                            "book_refresh" -> JSONObject().put("book",
                                (client as? KomgaClient ?: throw MediaServerFailure("Server query unsupported")).detail(req.getString("scene_id")))
                            "home_latest" -> when (client) {
                                is EmbyClient -> client.homeLatest()
                                is KomgaClient -> client.home(req)
                                else -> JSONObject().put("latest", JSONArray())
                            }
                            "favorite" -> client.favorite(req)
                            "person" -> client.person(req)
                            "delete_file" -> client.deleteFile(req)
                            // A window continuing an immersive query knows only the server ID.
                            "browse" -> client.browse(req).put("provider", account.provider)
                            "episode_group" -> (client as? EmbyClient ?: throw MediaServerFailure("Server query unsupported")).episodeGroup(req)
                            "folder_artwork" -> client.folderArtwork(req.getString("scene_id"))
                            "preview_backdrops" -> JSONObject().put("images",
                                (client as? EmbyClient ?: throw MediaServerFailure("Server query unsupported"))
                                    .previewBackdrops(req.getString("scene_id")))
                            "candidates" -> client.candidates(req)
                            "detail" -> JSONObject().put("detail", client.detail(req.getString("scene_id")))
                            "preview" -> client.preview(req)
                            "cover", "cover_animation" -> cover(app, account, client, http, req, posterGeneration)
                            else -> throw MediaServerFailure("Invalid server request")
                        }
                    }
                }
                // Mark every successful branch, including the local account list.
                payload.put("state", "ready")
            } catch (e: Exception) {
                JSONObject().put("state", "error").put("error", if (e is MediaServerFailure) e.code else "Server unavailable").apply {
                    // The status number only, so a diagnostic log can tell a refusal from an outage.
                    if (e is MediaServerFailure && e.httpStatus > 0) put("http_status", e.httpStatus)
                    // every row of a page was unreadable; which part of their ids, in numbers only.
                    if (e is MediaServerFailure && e.code == "Invalid server response" && e.serverDetail.startsWith("{"))
                        runCatching { put("id_check", JSONObject(e.serverDetail)) }
                    if (e is MediaServerFailure && e.code == "Cover unavailable" && e.serverDetail.isNotEmpty())
                        put("cover_refusal", e.serverDetail)
                }
            }
            if (jobs.remove(id, job) && !closed && !Thread.currentThread().isInterrupted)
                emit(id, result.put("source", "medialib").put("server_id", req.optString("server_id")).put("action", req.optString("action"))
                    .put("generation", req.optInt("generation")).toString())
        }
        job.future = task
        try { pool.execute(task) } catch (_: Exception) { jobs.remove(id); return -1 }
        return id
    }
    fun cancel(id: Int) { jobs.remove(id)?.let { it.http?.close(); it.future?.cancel(true); it.future?.let(pool::remove) } }
    private fun cover(app: Context, account: MediaServerAccount, client: MediaLibraryClient, http: MediaServerHttp,
        request: JSONObject, generation: Long): JSONObject {
        val id = request.getString("scene_id")
        mediaRequire(MediaLibraryUri.validItemId(id))
        val type = request.optString("image_type", "Primary"); val index = request.optInt("image_index")
        val tag = request.optString("image_tag"); val width = request.optInt("max_width", 512)
        // Validate before consulting the cache, including warm-cache requests.
        val animation = request.optString("action") == "cover_animation"
        val image = client.image(id, type, index, tag, width, original = animation)
        val variant = if (!request.has("image_type")) "" else "-" + java.security.MessageDigest.getInstance("SHA-256")
            .digest("$type/$index/$tag/$width".toByteArray()).take(12).joinToString("") { "%02x".format(it) }
        mediaRequire(generation == MediaServerPosterCache.generation, "Request cancelled")
        val directory = File(app.cacheDir, MediaServerPosterCache.DIRECTORY + "/" + account.id).apply { mkdirs() }
        val stem = MediaLibraryUri.fileStem(id)
        val file = File(directory, "$stem$variant." + if (animation) "anim" else "jpg")
        val result = JSONObject().put("scene_id", id)
        if (!file.isFile || System.currentTimeMillis() - file.lastModified() > 86400000) {
            val temporary = File(directory, "$stem.${UUID.randomUUID()}.tmp")
            try {
                if (animation) {
                    val connection = http.open(image, accept = "image/webp,image/png,image/jpeg,*/*;q=0.5")
                    val found = try {
                        connection.inputStream.use { MediaArtworkFile.copyAnimation(it, connection.contentLengthLong, temporary) }
                    } finally { http.release(connection) }
                    if (!found) return result
                } else {
                    val bitmap = runCatching {
                        client.readImage(id, type, index, tag, width) { decodeCover(http.picture(it, 8 * 1024 * 1024), maxSize = width) }
                    }.getOrElse { original ->
                        if (original is MediaServerFailure && original.code in setOf("Request cancelled", "Server authentication required")) throw original
                        val fallback = (if (type == "Thumb" || !request.has("image_type")) client.coverFallback(id) else null)
                            ?: throw MediaServerFailure("Cover unavailable", serverDetail = coverRefusal(original))
                        decodeCover(http.bytes(fallback.uri, 16 * 1024 * 1024), fallback)
                    }
                    try { temporary.outputStream().use { bitmap.compress(Bitmap.CompressFormat.JPEG, 85, it) } }
                    finally { bitmap.recycle() }
                }
                synchronized(MediaServerStore) {
                    mediaRequire(generation == MediaServerPosterCache.generation &&
                        !Thread.currentThread().isInterrupted && MediaServerStore.get(app, account.id) == account, "Request cancelled")
                    mediaRequire(temporary.renameTo(file), "Cover unavailable")
                    MediaServerPosterCache.prune(app.cacheDir, file)
                }
            } finally { temporary.delete() }
        }
        return result.put("path", file.absolutePath)
    }
    private fun decodeCover(bytes: ByteArray, region: MediaCover? = null, maxSize: Int = 512): Bitmap {
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
        mediaRequire(bounds.outWidth in 1..32768 && bounds.outHeight in 1..32768, "Cover unavailable")
        val width = region?.width ?: bounds.outWidth; val height = region?.height ?: bounds.outHeight
        mediaRequire(width.toLong() * height <= 64000000, "Cover too large")
        var sample = 1
        while (maxOf(width, height) / sample > maxSize) sample *= 2
        val options = BitmapFactory.Options().apply { inSampleSize = sample }
        if (region == null) return BitmapFactory.decodeByteArray(bytes, 0, bytes.size, options) ?: throw MediaServerFailure("Cover unavailable")
        mediaRequire(region.x.toLong() + width <= bounds.outWidth && region.y.toLong() + height <= bounds.outHeight, "Invalid server response")
        val decoder = android.graphics.BitmapRegionDecoder.newInstance(bytes, 0, bytes.size, false) ?: throw MediaServerFailure("Cover unavailable")
        try { return decoder.decodeRegion(android.graphics.Rect(region.x, region.y, region.x + width, region.y + height), options)
            ?: throw MediaServerFailure("Cover unavailable") } finally { decoder.recycle() }
    }
    /**
     * MYXG3UVD, 5BEM9VK6: the film was playing, the viewer turned 2D to 3D on, and asked again a tenth of a
     * second later the server offered no original stream; four seconds after the player had given up and
     * reported a stop, it did. So a film that has played, or one refused for too many streams, gives up the
     * stream it still holds and asks again.
     */
    private fun original(account: MediaServerAccount, http: MediaServerHttp, uri: String, scene: String, sourceId: String): MediaStreamLink {
        reports.awaitStopped(account.id, 500)
        for ((attempt, wait) in askAgainMs.withIndex()) {
            try { return unhurried(account, http, scene, sourceId) } catch (error: MediaServerFailure) {
                val played = synchronized(opened) { opened.containsKey(uri) }
                if (error.code != NO_ORIGINAL || closed || !(played || tooManyStreams(error))) throw error
                runCatching { android.util.Log.i("QuestPlayer", "media_server_original refused attempt=${attempt + 1} ${error.serverDetail.take(120)}") }
                reports.yieldStream(account.id)
                reports.awaitStopped(account.id, 2000)
                Thread.sleep(wait)
                mediaRequire(!closed, "Request cancelled")
            }
        }
        return unhurried(account, http, scene, sourceId)
    }
    /**
     * 6ZZBB7T2: a film that had just opened was opened again for its HDR picture, and the server answered the
     * second question with 429, too many requests. Wait as long as it asks, or a little longer each time; one
     * that asks for more than [PATIENCE_MS] is not waited for.
     */
    private fun unhurried(account: MediaServerAccount, http: MediaServerHttp, scene: String, sourceId: String): MediaStreamLink {
        for ((attempt, usual) in tooFastMs.withIndex()) {
            try { return mediaClient(account, http).stream(scene, sourceId) } catch (error: MediaServerFailure) {
                if (error.httpStatus != 429 || closed || error.retryAfterMs > PATIENCE_MS) throw error
                val wait = maxOf(usual, error.retryAfterMs)
                runCatching { android.util.Log.i("QuestPlayer", "media_server_original too fast attempt=${attempt + 1} wait_ms=$wait asked_ms=${error.retryAfterMs}") }
                Thread.sleep(wait)
                mediaRequire(!closed, "Request cancelled")
            }
        }
        return mediaClient(account, http).stream(scene, sourceId)
    }
    fun playable(uri: String, captureReader: Boolean = false): String {
        if (MediaLibraryUri.isPhoto(uri)) return photo(uri)
        val (server, scene, sourceId) = MediaLibraryUri.identity(uri)
        val account = getAccount(server)
        var request = "metadata"
        var refusal = ""
        var remoteHost = ""
        var remoteFailure: MediaServerFailure? = null
        val lends = account.provider == "stash" && sourceId.isNotEmpty()
        if (lends) StashPrimary.hold(account, scene)
        val source = try {
            HttpRangeStreamSource(account, serverVideo = true, remoteFailed = {
                remoteFailure = it; request = "server_original_range"
            }) { http ->
                original(account, http, uri, scene, sourceId).also { link ->
                    request = if (link.remote) "remote_original_range" else "server_original_range"
                    remoteHost = if (link.remote) MediaServerConnectTrace.hostKind(link.url.host) else ""
                    refusal = link.refusal
                }
            }
        } catch (error: Exception) {
            if (lends) StashPrimary.release(account, scene)
            if (error !is MediaServerFailure) throw error
            val remote = request == "remote_original_range" || remoteFailure != null
            // The server's own redirect to a storage host that could not be reached.
            val redirected = error.redirectHost.isNotEmpty() && error.transportError.isNotEmpty()
            // The server itself gave no HTTP answer: say how, so the report is not "no specific cause".
            val unanswered = !redirected && error.httpStatus == 0 && error.transportError.isNotEmpty()
            // the address answered, but not with a byte range (see [rangeAnswer]).
            val rangeless = error.code == "Server does not support seeking"
            val refused = if (error.code == NO_ORIGINAL) streamRefusalWords.matchEntire(error.serverDetail) else null
            // fnOS answered 400 to every film of an account, and the log could not say to what or why.
            val rejected = error.httpStatus == 400 && error.serverDetail.isNotEmpty()
            if (error.httpStatus != 404 && !rejected && refusal.isEmpty() && !remote && !redirected && !unanswered && !rangeless && refused == null) throw error
            // Only fixed labels and flags leave the account scope in playback diagnostics.
            // A redirect that lands on 404 points at a rewriting proxy or a storage link, not the item.
            val context = JSONObject().put("provider", account.provider).put("request", request)
                .put("redirect", error.redirect.ifEmpty { "unknown" })
                .put("explicit_version", sourceId.isNotEmpty())
            if (refusal.isNotEmpty()) context.put("remote_address", refusal)
            if (rangeless && rangeAnswer.matches(error.serverDetail)) context.put("range_answer", error.serverDetail)
            if (refused != null) context.put("stream_error", refused.groupValues[1])
                .put("stream_sources", refused.groupValues[2].toInt()).put("stream_excluded", refused.groupValues[3])
            if (rejected) MediaServerConnectTrace.filmRefusal(error.serverDetail).forEach { (key, value) -> context.put(key, value) }
            if (redirected) context.put("redirect_host", error.redirectHost)
                .put("redirect_transport", MediaServerConnectTrace.transportCategory(error.transportError).ifEmpty { "other" })
                .put("redirect_exception", error.transportError.take(64))
            if (unanswered && !remote) context.put("server_transport", MediaServerConnectTrace.transportCategory(error.transportError))
                .put("server_exception", error.transportError.take(64))
            // A source with its own address: the kind of host and how reaching it failed, never the address.
            if (remote) {
                context.put("remote_host", remoteHost.ifEmpty { "unknown" })
                val direct = remoteFailure ?: error
                MediaServerConnectTrace.transportCategory(direct.transportError).takeIf { it.isNotEmpty() }
                    ?.let { context.put("remote_transport", it).put("remote_exception", direct.transportError.take(64)) }
                if (direct.httpStatus > 0) context.put("remote_http_status", direct.httpStatus)
                context.put("via_server", remoteFailure != null)
            }
            runCatching { URI(account.base).rawPath.orEmpty().trim('/').isNotEmpty() }
                .onSuccess { context.put("has_base_path", it) }
            val failure = PlaybackFailure.from(error, "resolving").copy(mediaServer = context)
            throw PlaybackFailureException(failure, error)
        }
        try {
            synchronized(MediaServerStore) {
                mediaRequire(!closed && getAccount(server) == account, "Server changed")
                val local = streams()
                val original = source.original()
                // Preserve the disc type through opaque server and capability URLs.
                val url = local.publish(source, if (original.basename.endsWith(".iso", true)) "video.iso" else "video")
                leases[url] = server to local
                if (lends) lent[url] = account to scene
                val reader = Playback(account, scene, original, url)
                if (captureReader) captureReaders[url] = reader else playback[uri] = reader
                synchronized(opened) { opened[uri] = Unit }
                return url
            }
        } catch (e: Exception) { source.close(); if (lends) StashPrimary.release(account, scene); throw e }
    }
    private fun photo(uri: String): String {
        val (server, id) = MediaLibraryUri.photoIdentity(uri)
        val account = getAccount(server)
        val source = HttpRangeStreamSource(account) { http -> mediaClient(account, http).photo(id) }
        try {
            synchronized(MediaServerStore) {
                mediaRequire(!closed && getAccount(server) == account, "Server changed")
                val local = streams()
                val url = local.publish(source, "photo")
                // Each open/preview/preload owns its lease; never replace video playback state.
                leases[url] = server to local
                return url
            }
        } catch (error: Exception) { source.close(); throw error }
    }
    /** The recording open now. A server that knows .insv or a renamed one keeps the other lens as an item of its own. */
    fun insvFolder(uri: String): InsvFolder? {
        val selected = playback[uri] ?: return null
        fun current() = mediaRequire(!closed && playback[uri] === selected && getAccount(selected.account.id) == selected.account, "Server changed")
        return InsvFolder(selected.stream.basename, { emptyList() }) { name ->
            synchronized(MediaServerStore) { current() }
            val source = HttpRangeStreamSource(selected.account, serverVideo = true) { http ->
                mediaClient(selected.account, http).beside(selected.scene, name) ?: throw MediaServerFailure("Video unavailable")
            }
            try {
                synchronized(MediaServerStore) {
                    current()
                    val local = streams()
                    val url = local.publish(source, "video")
                    leases[url] = selected.account.id to local
                    SidecarAudio.Track(url, name)
                }
            } catch (error: Exception) { source.close(); throw error }
        }
    }
    fun sidecarAudio(uri: String): List<SidecarAudio.Track> {
        val selected = playback[uri] ?: return emptyList()
        return readerAudio(selected) { playback[uri] === selected }
    }
    fun captureAudio(url: String): List<SidecarAudio.Track>? {
        val selected = captureReaders[url] ?: return null
        return readerAudio(selected) { captureReaders[url] === selected }
    }
    private fun readerAudio(selected: Playback, retained: () -> Boolean): List<SidecarAudio.Track> {
        fun current() = mediaRequire(!closed && retained() &&
            getAccount(selected.account.id) == selected.account, "Server changed")
        synchronized(MediaServerStore) { current() }
        return MediaServerHttp(selected.account).use { http ->
            mediaClient(selected.account, http).audio(selected.scene, selected.stream).take(4).mapNotNull { audio ->
                runCatching {
                    var initial = true
                    val source = HttpRangeStreamSource(selected.account) { refresh ->
                        val fresh = if (initial) { initial = false; audio } else
                            mediaClient(selected.account, refresh).audio(selected.scene, selected.stream)
                                .firstOrNull { it.identity == audio.identity } ?: throw MediaServerFailure("Audio changed; reopen it")
                        MediaStreamLink(fresh.url, fresh.identity)
                    }
                    try {
                        synchronized(MediaServerStore) {
                            current()
                            val local = streams()
                            val url = local.publish(source, "audio.m4a")
                            leases[url] = selected.account.id to local
                            SidecarAudio.Track(url, audio.title)
                        }
                    } catch (error: Exception) { source.close(); throw error }
                }.getOrNull()
            }
        }
    }
    fun sidecarSubtitles(uri: String): List<SidecarSubtitles.Track> {
        val selected = playback[uri] ?: return emptyList()
        fun current() = mediaRequire(!closed && playback[uri] === selected &&
            getAccount(selected.account.id) == selected.account, "Server changed")
        synchronized(MediaServerStore) { current() }
        return MediaServerHttp(selected.account).use { http ->
            val captions = mediaClient(selected.account, http).subtitles(selected.scene, selected.stream)
            SidecarSubtitles.forServer(http, captions) { source, name ->
                synchronized(MediaServerStore) {
                    current()
                    val local = streams()
                    val url = local.publish(source, name)
                    leases[url] = selected.account.id to local
                    url
                }
            }
        }
    }
    /** The SUP files the server has beside the film, the one of its own name first. */
    fun pictureSubtitles(uri: String): List<String> {
        val stream = playback[uri]?.stream ?: return emptyList()
        val own = stream.basename.substringBeforeLast('.')
        return stream.pictures.map { it.title }.sortedBy { !it.substringBeforeLast('.').equals(own, ignoreCase = true) }
    }
    fun openPictureSubtitle(uri: String, name: String): SidecarSubtitles.Track {
        val selected = playback[uri] ?: throw MediaServerFailure("Subtitle unavailable")
        fun current() = mediaRequire(!closed && playback[uri] === selected &&
            getAccount(selected.account.id) == selected.account, "Server changed")
        synchronized(MediaServerStore) { current() }
        val picture = selected.stream.pictures.firstOrNull { it.title == name } ?: throw MediaServerFailure("Subtitle unavailable")
        val source = HttpRangeStreamSource(selected.account) { MediaStreamLink(picture.url, selected.stream.identity + ":" + name) }
        try {
            synchronized(MediaServerStore) {
                current()
                val local = streams()
                val url = local.publish(source, name)
                leases[url] = selected.account.id to local
                return SidecarSubtitles.Track(url, name, picture.language)
            }
        } catch (error: Exception) { source.close(); throw error }
    }
    fun release(uri: String) {
        captureReaders.remove(uri)
        leases.remove(uri)?.second?.revoke(uri)
        playback.entries.filter { it.value.videoUrl == uri }.forEach { playback.remove(it.key, it.value) }
        lent.remove(uri)?.let { (account, scene) -> StashPrimary.release(account, scene) }
    }
    fun close() { closed = true; reports.close(); jobs.keys.toList().forEach(::cancel); pool.shutdownNow(); instances.remove(this)
        leases.keys.toList().forEach(::release) }
    companion object {
        /** The longest pause a server may ask for before its film is given up. */
        private const val PATIENCE_MS = 10_000L
        private val instances = ConcurrentHashMap.newKeySet<MediaServerLibrary>()
        fun invalidate(server: String) {
            KomgaSessions.forget(server)
            instances.forEach { instance ->
                instance.reports.invalidate(server)
                instance.jobs.filterValues { it.server == server }.keys.toList().forEach(instance::cancel)
                instance.leases.filterValues { it.first == server }.keys.toList().forEach(instance::release)
                // Quest can keep the player resumed behind the native account window.
                // Notify after persistence instead of relying on another onMainResume.
                if (!instance.closed) instance.emit(0, JSONObject().put("source", "medialib")
                    .put("state", "accounts_changed").toString())
            }
        }
    }
}
