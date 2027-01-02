package org.vrpassthroughplayer.plugin

import android.app.Activity
import android.content.Context
import android.net.Uri
import android.net.wifi.WifiManager
import org.json.JSONArray
import org.json.JSONObject
import java.util.concurrent.CompletableFuture
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.TimeoutException
import java.util.concurrent.atomic.AtomicInteger

/** Library sources for the in-headset menu: local MediaStore, DLNA servers and SMB shares.
 * Every request returns an id at once; the result arrives as media_list(id, json) with
 * {source, state: ready|error|denied, entries|servers, error}. */
internal class MediaSources(
    private val host: () -> Activity?,
    private val beforeMutation: (String) -> Unit = {},
    private val application: Context? = null, // where there is no activity: the system window's side of the hybrid package
    private val deliver: (Int, String) -> Unit,
) {
    private val ids = AtomicInteger()
    private val asked = ConcurrentHashMap<Int, CompletableFuture<String>>()
    private val asking = ThreadLocal<CompletableFuture<String>?>()
    private val emit: (Int, String) -> Unit = { id, json -> asked.remove(id)?.complete(json) ?: deliver(id, json) }
    /** One request with its answer, for a caller that can wait; the menu never hears of it. Null without an answer in time. */
    fun ask(timeoutMs: Long, request: () -> Int): String? {
        val answer = CompletableFuture<String>()
        asking.set(answer)
        val id = try { request() } finally { asking.remove() }
        return try { if (id < 0) null else answer.get(timeoutMs, TimeUnit.MILLISECONDS) }
            catch (_: TimeoutException) { null } finally { asked.remove(id) }
    }
    private val network = Executors.newSingleThreadExecutor { Thread(it, "QuestMediaNetwork") }
    private val cloudNetwork = Executors.newSingleThreadExecutor { Thread(it, "QuestCloudNetwork") }
    private val cloudBrowseRequests = CloudBrowseRequests()
    private val photoDirectoryRequests = CloudBrowseRequests()
    private val usb: UsbStorage = UsbStorage(host, emit) { refreshLocalStorage() }
    private val local: LocalVideoLibrary = LocalVideoLibrary(host, emit, usb) { localLibrary }
    @Volatile private var fileManagementEnabled = false
    @Volatile private var subtitleUpload: CloudCancellation? = null
    fun setFileManagement(enabled: Boolean) {
        fileManagementEnabled = enabled
        if (!enabled) copies.cancel()
        if (!enabled) subtitleUpload?.cancel()
        local.setFileManagement(enabled)
    }
    private val dlna by lazy {
        val prefs = (context() ?: error("Activity unavailable")).getSharedPreferences("dlna_sources", Context.MODE_PRIVATE)
        DlnaLibrary({ prefs.getString("catalog", "").orEmpty() }, { check(prefs.edit().putString("catalog", it).commit()) { "Could not save DLNA server" } })
    }
    @Volatile private var server: LocalStreamServer? = null
    private val webVideo = WebVideoStreams(::streams)
    private val externalVideo = ExternalPlaybackStreams(::streams)
    fun externalPlayback(request: ExternalPlaybackRequest, startMs: Int): String = externalVideo.receive(request, startMs)
    fun rememberWebVideo(descriptor: WebVideoDescriptor) = webVideo.remember(descriptor)
    fun webVideoFallback(uri: String) = webVideo.fallback(uri)
    fun webVideoProjection(uri: String): String = webVideo.descriptor(uri)?.projection?.toString() ?: "{}"
    /** A video page kept in the history whose stream session is gone (restart, or one of more than 16).
     * True exactly when directPlayable would refuse it with "Resolve this video from the browser". */
    fun webVideoNeedsResolve(uri: String): Boolean =
        webVideo.descriptor(uri) == null && !uri.startsWith("webvideo:") && runCatching { WebVideoPage.parse(uri) }.isSuccess
    private val smb by lazy { SmbLibrary(context() ?: error("Activity unavailable")) { streams() } }
    fun smbThumbnail(uri: String): StreamSource.Reader = smb.thumbnailReader(uri)
    fun dlnaThumbnail(server: String, url: String): DlnaThumbnailReader? = dlna.thumbnailReader(server, url)
    fun dlnaThumbnailChildren(server: String, objectId: String, job: LocalThumbnailPrefetch.Work): JSONArray =
        dlna.thumbnailChildren(server, objectId, job)
    private val smbBrowseRequests = SmbBrowseRequests(stalled = { smb.retire(it) }) { id, json -> if (!stopped) emit(id, json) }
    private val localLibrary = LocalLibrary(::context, emit)
    private val mediaServers = MediaServerLibrary(::context, ::streams, ::nextId, reports = MediaServerPlaybackReporter(log = {
        if (PlaybackPrivacy.diagnostics) android.util.Log.i("QuestPlayer", it) }), local = localLibrary, emit = emit)
    fun libraryFileGone(uri: String): Boolean = localLibrary.gone(uri)
    fun serverRequest(json: String): Int { stayAwake(); return mediaServers.request(json) }
    fun serverCancel(id: Int) = mediaServers.cancel(id)
    fun serverPlayback(json: String) = mediaServers.playbackState(json)
    fun serverPlaybackToken() = mediaServers.playbackToken()
    fun serverPlaybackPrivacyChanged() {
        mediaServers.playbackPrivacyChanged()
        context()?.getSharedPreferences(WINDOW_HISTORY, Context.MODE_PRIVATE)?.edit()
            ?.putString("mode", PlaybackPrivacy.mode)?.apply()
    }
    fun serverPlaybackPaused() = mediaServers.playbackPaused()
    fun serverPlaybackReportInterval(value: Int) {
        mediaServers.playbackReportInterval(value)
        context()?.getSharedPreferences(WINDOW_HISTORY, Context.MODE_PRIVATE)?.edit()
            ?.putInt("interval_ms", value)?.apply()
    }
    fun clearPlaybackReferences() { network.execute { runCatching { dlna.clearPlaybackReferences() } } }
    fun releaseMediaStream(uri: String) {
        externalVideo.release(uri)
        webVideo.release(uri)
        usb.forgetStream(uri)
        mediaServers.release(uri)
        server?.revoke(uri)
    }

    private fun context(): Context? = application ?: host()?.applicationContext
    @Synchronized fun streams(): LocalStreamServer = server ?: LocalStreamServer().also { server = it }

    fun releasePhotoStream(uri: String) { if (uri.isNotEmpty()) { mediaServers.release(uri); usb.forgetStream(uri); server?.revoke(uri) } }
    fun streamProgress(uri: String): TransferMeter.Snapshot? = server?.progress(uri)
    fun streamFailure(uri: String): PlaybackFailure? = server?.failure(uri)
    fun streamReadState(uri: String): Map<String, Long> = server?.readState(uri) ?: emptyMap()
    fun streamRefusal(uri: String): PlaybackFailure? = server?.refusal(uri)
    fun streamJumped(uri: String) { server?.jumped(uri) }
    fun prepareListening(uri: String) { server?.shareReadAhead(uri) }
    fun retainListeningAudio(uri: String, ranges: LongArray) { server?.retainAudio(uri,ranges) }
    fun listeningInput(uri: String): ListeningInput? = server?.listeningInput(uri)
    fun retainListening(uri: String): String? = server?.retain(uri)
    fun retainClip(uri: String): String? = server?.retainClip(uri)
    fun enableInterleaveCache(uri: String, audioChunks: List<AudioReadSpan>): Boolean = server?.enableInterleaveCache(uri, audioChunks) ?: false
    // Non-cloud views (SMB) are owned by the player's network lease, released like the parent.
    fun playbackView(uri: String, layout: Mp4PlaybackLayout): String? = server?.let {
        if (it.cloudBacked(uri)) CloudLibrary.playbackView(uri, layout, it) else it.playbackView(uri, layout)
    }
    fun recoveredDisc(path: String, plan: DiscStreamRecovery.Plan): String? = streams().recoveredDisc(path, plan)
    /** A disc image under a handle of its own, for as long as the address is published. */
    fun discImage(file: android.os.ParcelFileDescriptor): String? {
        val held = file.dup()
        var url: String? = null
        try { url = streams().publishDisc(java.io.FileInputStream(held.fileDescriptor).channel) { held.close() }; return url }
        finally { if (url == null) held.close() }
    }
    fun finishIsoPreflight(uri: String) { server?.finishIsoPreflight(uri) }

    fun nextId(): Int = ids.incrementAndGet().also { id -> asking.get()?.let { asked[id] = it } }
    /** Main thread: may show the media permission request. path "" lists the storage volumes. */
    fun browseLocal(id: Int, path: String, subtitlesOnly: Boolean = false) = local.browse(id, path, subtitlesOnly)
    /** Main thread: requests legacy read access or opens settings, emitting local_access events. */
    fun grantAllFiles() = local.grantAllFiles()
    fun grantLocalDirectory(path: String) = local.grantDirectory(path)
    fun onActivityResult(requestCode: Int, resultCode: Int, data: android.content.Intent?) = local.onActivityResult(requestCode, resultCode, data)
    fun refreshLocalStorage(): Unit = local.refreshStorage()
    fun takeoverUsb(id: Int, path: String) = usb.takeover(id, path)
    fun stopLocalStorage(id: Int, path: String) {
        if (path.startsWith("usb://")) usb.stop(id, path) else local.stopStorage(id,path)
    }
    fun onPermissionResult(requestCode: Int, granted: Boolean) = local.onPermissionResult(requestCode, granted)

    @Volatile private var stopped = false
    private val cloudAccountChanged: () -> Unit = {
        if (!stopped) emit(0, JSONObject().put("source", "cloud").put("state", "accounts_changed").toString())
    }
    init {
        // Android can restart the window's provider before Godot has restored the user's settings.
        if (application != null && current == null) {
            val saved = application.getSharedPreferences(WINDOW_HISTORY, Context.MODE_PRIVATE)
            PlaybackPrivacy.mode = saved.getString("mode", PlaybackPrivacy.mode) ?: "none"
            if (saved.contains("interval_ms")) mediaServers.playbackReportInterval(saved.getInt("interval_ms", 10000))
        }
        if (application == null) current = this
        CloudAccountChanges.subscribe(cloudAccountChanged)
        DlnaClient.log = { if (PlaybackPrivacy.diagnostics) android.util.Log.i("QuestDlna", it) }
        BlurayFolderSource.log = { if (PlaybackPrivacy.diagnostics) android.util.Log.i("QuestPlayer", it) }
        SmbLanScan.log = { if (PlaybackPrivacy.diagnostics) { android.util.Log.i("QuestSmb", it); SmbTrail.shared.add(it) } }
        cloudNetwork.execute {
            if (!stopped) runCatching { context()?.let { CloudWebDav.restore(it) } }
            if (stopped) CloudWebDav.stop()
        }
    }

    fun dlnaDiscover(): Int = run("dlna") {
        val lock = (context()?.getSystemService(Context.WIFI_SERVICE) as? WifiManager)?.createMulticastLock("QuestDlna")
        lock?.setReferenceCounted(false)
        runCatching { lock?.acquire() }
        try { JSONObject().put("servers", dlna.refresh()) }
        finally { if (lock?.isHeld == true) lock.release() }
    }

    fun dlnaServers(): Int = run("dlna") { JSONObject().put("servers", dlna.servers()) }
    fun dlnaSave(json: String): Int = run("dlna") {
        JSONObject().put("saved_id", dlna.save(JSONObject(json))).put("servers", dlna.servers())
    }
    fun dlnaRemove(id: String): Int = run("dlna") { dlna.remove(id); JSONObject().put("servers", dlna.servers()) }

    fun dlnaBrowse(serverId: String, objectId: String): Int = run("dlna") {
        JSONObject().put("server_id", serverId).put("object_id", objectId)
            .put("freshness", "fresh").put("complete", true)
            .put("entries", dlna.browse(serverId, objectId.ifEmpty { "0" }))
    }

    fun smbServers(): Int = run("smb") { JSONObject().put("servers", smb.serversJson()) }
    fun smbDiscover(): Int = run("smb") {
        // WS-Discovery answers arrive as multicast-addressed traffic too; Wi-Fi drops it without the lock.
        val lock = (context()?.getSystemService(Context.WIFI_SERVICE) as? WifiManager)?.createMulticastLock("QuestSmb")
        lock?.setReferenceCounted(false); lock?.acquire()
        try { JSONObject().put("discovered", smb.discover()) } finally { lock?.release() }
    }
    fun smbSave(request: String): Int = run("smb") {
        JSONObject().put("saved_id", smb.save(JSONObject(request))).put("servers", smb.serversJson())
    }
    fun smbRemove(id: String): Int = run("smb") { smb.remove(id); JSONObject().put("servers", smb.serversJson()) }
    fun smbConnect(request: String): Int {
        val id = nextId()
        val probeId = java.util.UUID.randomUUID().toString()
        fun reply(result: JSONObject) = result.put("source", "smb").toString()
        stayAwake()
        smbBrowseRequests.submit(id, probeId, {
            reply(smbListed("found server") { smb.connectDiscovered(JSONObject(request), probeId).put("state", "ready") })
        }, { reply(smbSilent()) })
        return id
    }
    fun smbCancelBrowse() = smbBrowseRequests.cancel()
    /** One listing with its start, outcome and time in the diagnostic trail. */
    private fun smbListed(what: String, list: () -> JSONObject): JSONObject {
        val started = System.nanoTime()
        fun elapsed() = (System.nanoTime() - started) / 1_000_000
        SmbLanScan.log("smb list $what: start")
        return try { list().also { SmbLanScan.log("smb list $what: ${it.optJSONArray("entries")?.length() ?: 0} entries in ${elapsed()} ms") } }
        catch (error: Throwable) {
            SmbLanScan.log("smb list $what: failed in ${elapsed()} ms ${SmbClientPolicy.failureChain(error)}")
            smbFailure(error)
        }
    }
    private fun smbSilent(): JSONObject {
        SmbLanScan.log("smb list: gave up, no answer in ${SmbBrowseRequests.DEADLINE_MS / 1000} s")
        return JSONObject().put("state", "error").put("error", "SMB server not responding. Refresh to retry")
    }
    private fun smbFailure(error: Throwable): JSONObject {
        android.util.Log.w("ThruSmb", "failure ${SmbClientPolicy.failureChain(error)}")
        return JSONObject().put("state", "error")
            .put("error", SmbClientPolicy.nameFailure(error) ?: SmbClientPolicy.FULL.takeIf { SmbRecovery.full(error) } ?:
                SmbClientPolicy.OTHER_NETWORK.takeIf { generateSequence<Throwable>(error) { it.cause }.take(16).any { SmbNetworks.apart(it.message.orEmpty()) } } ?:
                SmbClientPolicy.NO_ANSWER.takeIf { generateSequence<Throwable>(error) { it.cause }.take(16).any { SmbNetworks.silent(it.message.orEmpty()) } } ?:
                SmbClientPolicy.SHARE_MISSING.takeIf { SmbClientPolicy.shareMissing(error) } ?: error.message ?: error.javaClass.simpleName).put("auth_required", SmbClientPolicy.needsCredentials(error))
    }
    fun smbBrowse(serverId: String, path: String, subtitlesOnly: Boolean = false): Int {
        val id = nextId()
        fun reply(result: JSONObject) = result.put("source", "smb").put("server_id", serverId).put("path", path).toString()
        stayAwake()
        smbBrowseRequests.submit(id, serverId, {
            reply(smbListed(if (path.isEmpty()) "root" else "folder") {
                val address = smb.host(serverId)
                JSONObject().put("entries", smb.browse(serverId, path, subtitlesOnly)).put("state", "ready")
                    .put("freshness", "fresh").put("complete", !subtitlesOnly)
                    // Found at another address: the menu's copy would put the old one back when edited.
                    .apply { if (smb.host(serverId) != address) put("servers", smb.serversJson()) }
            })
        }, { reply(smbSilent()) })
        return id
    }

    fun cloudBrowse(path: String, refresh: Boolean, offset: Int = 0, order: String = "", folderId: String = "", subtitlesOnly: Boolean = false, pageSize: Int = CloudDrive.PAGE_SIZE): Int {
        val id = nextId()
        stayAwake()
        cloudBrowseRequests.submit(id, { cancellation ->
            val result = try {
                CloudLibrary.start(context() ?: error("Activity unavailable"))
                CloudLibrary.browse(path, refresh, offset, cancellation, order, folderId, subtitlesOnly, pageSize).put("state", "ready")
            } catch (error: Exception) {
                CloudDiagnostics.response(error, "cloud.browse")
            }
            if (!result.has("order")) result.put("order", order)
            result.put("source", "cloud").put("path", path).put("offset", offset).toString()
        }, emit, path.trimStart('/').substringBefore('/'))
        return id
    }
    fun cloudCancel(id: Int) = cloudBrowseRequests.cancel(id)
    fun cloudSearch(path: String, query: String, scope: String, kind: String, cursor: String, refresh: Boolean): Int {
        val id = nextId()
        stayAwake()
        cloudBrowseRequests.submit(id, { cancellation ->
            val result = try {
                CloudLibrary.start(context() ?: error("Activity unavailable"))
                CloudLibrary.search(path, query, scope, kind, cursor, refresh, cancellation).put("state", "ready")
            } catch (error: Exception) { JSONObject().put("state", "error").put("error", error.message ?: "Cloud search failed") }
            result.put("source", "cloud_search").put("path", path).put("query", query).put("scope", scope)
                .put("kind", kind).put("cursor", cursor).toString()
        }, emit, path.trimStart('/').substringBefore('/'))
        return id
    }
    fun cloudSearchResolve(path: String, token: String): Int {
        val id = nextId()
        stayAwake()
        cloudBrowseRequests.submit(id, { cancellation ->
            val result = try {
                CloudLibrary.start(context() ?: error("Activity unavailable"))
                JSONObject().put("entry", CloudLibrary.resolveSearch(path, token, cancellation)).put("state", "ready")
            } catch (error: Exception) { JSONObject().put("state", "error").put("error", error.message ?: "Cloud search failed") }
            result.put("source", "cloud_search_resolve").put("path", path).put("token", token).toString()
        }, emit, path.trimStart('/').substringBefore('/'))
        return id
    }
    fun photoDirectoryPage(path: String, offset: Int, order: String): Int {
        val id = nextId()
        stayAwake()
        photoDirectoryRequests.submit(id, { cancellation ->
            val result = try {
                CloudLibrary.start(context() ?: error("Activity unavailable"))
                CloudLibrary.browse(path, false, offset, cancellation, order).put("state", "ready")
            } catch (_: Exception) { JSONObject().put("state", "error").put("error", "PHOTO_DIRECTORY_UNAVAILABLE") }
            result.put("path", path).put("offset", offset).put("order", order).toString()
        }, emit, path.trimStart('/').substringBefore('/'))
        return id
    }
    fun photoDirectoryCancel(id: Int) = photoDirectoryRequests.cancel(id)

    fun cloudRemove(id: String): Int = run("cloud") {
        CloudLibrary.start(context() ?: error("Activity unavailable"))
        CloudLibrary.remove(id)
        JSONObject()
    }

    private val copies = LocalFileCopy({ smb }, { CloudLibrary.start(context() ?: error("Activity unavailable")) },
        local::copyInput, { fileManagementEnabled && !stopped }) { id, result -> if (!stopped) emit(id, result) }
    fun copyFile(json: String): Int = copies.request(nextId(), json)
    fun cancelCopy(id: Int) = copies.cancel(id)

    /** Capture playback metadata only. All upload and permission work runs on the subtitle worker. */
    fun subtitleTarget(uri: String): SubtitleExport.Target? {
        val destination = when {
            uri.startsWith("cloud://") -> CloudLibrary.subtitleTarget(uri)
            uri.startsWith("smb://") -> smb.subtitleTarget(uri)
            uri.startsWith("file://") -> local.subtitleTarget(uri)
            else -> null
        } ?: return null
        fun guarded(stop: CloudCancellation, write: () -> String): String {
            subtitleUpload = stop
            return try {
                if (!fileManagementEnabled) throw SubtitleExport.Failure("export_disabled")
                if (stopped) throw SubtitleExport.Failure("export_changed")
                stop.checkActive()
                write()
            } finally { subtitleUpload = null }
        }
        val replace = destination.replace?.let { swap ->
            { source: CopyInput, stop: CloudCancellation, expected: Long -> guarded(stop) { swap(source, stop, expected) } }
        }
        return SubtitleExport.Target(destination.video, replace, destination.dated) { source, stop -> guarded(stop) { destination.write(source, stop) } }
    }

    private val moveLock = Any()
    fun moveFile(json: String): Int {
        val id = nextId()
        network.execute {
            var uri = ""
            val result = try {
                val request = JSONObject(json)
                uri = request.getString("uri")
                synchronized(moveLock) {
                    val authorized = { check(fileManagementEnabled && !stopped) { "File management is off" } }
                    authorized()
                    require(!request.optBoolean("folder") && (uri.startsWith("file://") || uri.startsWith("smb://")))
                    beforeMutation(uri)
                    if (uri.startsWith("smb://")) smb.moveFile(request, authorized)
                    else local.moveFile(request, authorized).also { done ->
                        val from = Uri.parse(uri).path
                        val to = Uri.parse(done.getString("new_uri")).path
                        if (from != null) runCatching {
                            localLibrary.fileMoved(from, if (request.getString("operation") == "trash") null else to,
                                done.getLong("size"), done.getLong("modified"))
                        }
                    }
                }
            } catch (error: Exception) {
                val safe = error.message?.takeIf { it in setOf(MediaFileMove.CHANGED, MediaFileMove.EXISTS,
                    MediaFileMove.UNKNOWN, "File management is off", "File deletion permission denied", "File is read-only") }
                JSONObject().put("state", "error").put("error", safe ?: MediaFileMove.FAILED)
            }
            if (!stopped) emit(id, result.put("source", "file_move").put("uri", uri).toString())
        }
        return id
    }

    fun renameFile(json: String, prepare: Boolean): Int {
        val id = nextId()
        network.execute {
            var request = JSONObject()
            val result = try {
                request = JSONObject(json)
                val uri = request.getString("uri")
                check(fileManagementEnabled) { "File management is off" }
                if (!prepare) {
                    val readers = linkedSetOf(uri)
                    request.optJSONArray("related_uris")?.let { related ->
                        require(related.length() <= 65)
                        for (i in 0 until related.length()) readers.add(related.getString(i))
                    }
                    readers.forEach(beforeMutation)
                    check(fileManagementEnabled) { "File management is off" }
                }
                val result = when {
                    uri.startsWith("file://") -> local.renameFile(request, prepare).also { done ->
                        // A failed rename is rolled back; only the moves that really stayed renamed reach the library.
                        val moves = done.optJSONArray("moves")
                        val stayed = if (done.optBoolean("renamed")) null else done.optJSONArray("remaining")?.let { remaining ->
                            (0 until remaining.length()).mapNotNull { remaining.optJSONObject(it)?.optString("from") }.toSet()
                        } ?: emptySet()
                        if (!prepare && moves != null) for (i in 0 until moves.length()) moves.optJSONObject(i)?.let { move ->
                            if (stayed != null && move.optString("from") !in stayed) return@let
                            val from = Uri.parse(move.optString("old_uri")).path; val to = Uri.parse(move.optString("new_uri")).path
                            if (from != null && to != null) runCatching { localLibrary.fileChanged(from, to) }
                        }
                    }
                    uri.startsWith("content://") -> local.renameFile(request, prepare)
                    uri.startsWith("smb://") -> smb.renameFile(request, prepare)
                    uri.startsWith("cloud://") -> {
                        CloudLibrary.start(context() ?: error("Activity unavailable"))
                        CloudLibrary.renameFile(request, prepare) { check(fileManagementEnabled) { "File management is off" } }
                    }
                    else -> error("Rename unavailable for this source")
                }
                if (!result.has("state")) result.put("state", "ready") else result
            } catch (error: Exception) { JSONObject().put("state", "error").put("error", error.message ?: "Rename failed; check the folder") }
            if (!stopped) emit(id, result.put("source", "file_rename").put("uri", request.optString("uri")).put("prepare", prepare).toString())
        }
        return id
    }

    fun deleteFile(json: String, inspect: Boolean = false, prepare: Boolean = false): Int {
        val id = nextId()
        network.execute {
            var request = JSONObject()
            var sent = false
            val result = try {
                request = JSONObject(json)
                val uri = request.getString("uri")
                require(uri.startsWith("file://") || uri.startsWith("content://") || uri.startsWith("smb://") || uri.startsWith("cloud://"))
                if (!inspect) check(fileManagementEnabled) { "File management is off" }
                if (!inspect && !prepare) { beforeMutation(uri); check(fileManagementEnabled) { "File management is off" } }
                // CloudDeletion handles uncertainty after its single write; exceptions here precede it.
                sent = !inspect && !prepare && !uri.startsWith("cloud://")
                val result = when {
                    uri.startsWith("file://") -> local.deleteFile(request, inspect, prepare).also { done ->
                        if (done.optBoolean("deleted")) Uri.parse(uri).path?.let { runCatching { localLibrary.fileChanged(it, null, request.optBoolean("folder")) } }
                    }
                    uri.startsWith("content://") -> local.deleteFile(request, inspect, prepare)
                    uri.startsWith("smb://") -> smb.deleteFile(request, inspect, prepare)
                    else -> {
                        CloudLibrary.start(context() ?: error("Activity unavailable"))
                        CloudLibrary.deleteFile(request, inspect, prepare) { check(fileManagementEnabled) { "File management is off" } }
                    }
                }
                if (!result.has("state")) result.put("state", "ready") else result
            } catch (error: Exception) {
                // A transport error after dispatch is ambiguous. Never silently resend a delete.
                val smbError = error as? org.codelibs.jcifs.smb.impl.SmbException
                val definite = error.message != "Delete result needs checking" && (error is IllegalArgumentException || error is IllegalStateException || error is android.system.ErrnoException ||
                    smbError?.ntStatus in setOf(0xC0000022.toInt(), 0xC0000043.toInt(), 0xC0000121.toInt(), 0xC00000BA.toInt()))
                JSONObject().put("state", if (sent && !definite) "uncertain" else "error")
                    .put("error", if (error is CloudFailure && !sent) error.message else if (smbError != null && definite) "File deletion permission denied" else if (definite) error.message ?: "File deletion failed" else "Delete result needs checking")
            }
            if (!stopped) emit(id, result.put("source", "file_delete").put("uri", request.optString("uri")).put("inspect", inspect).toString())
        }
        return id
    }

    /** MPV-playable location for a library URI; blocks (SMB connects). Worker threads only. */
    private val strm = StrmResolver({ readStrm(it, null) }, ::isStrm) { origin, target ->
        if (target.startsWith("smb://")) smb.strmTarget(target, origin) else target
    }

    private fun isStrm(uri: String): Boolean {
        if (StrmFile.location(uri)) return true
        val source = android.net.Uri.parse(uri)
        if (source.scheme != "content") return false
        val resolver = context()?.contentResolver ?: return false
        return StrmFile.named(StorageDocumentReader.displayName(resolver, source).orEmpty())
    }

    private fun readStrm(uri: String, cancellation: CloudCancellation?): StrmDocument {
        val source = android.net.Uri.parse(uri)
        val bytes = when (source.scheme) {
            "file" -> java.io.File(source.path ?: throw StrmFailure("STRM_READ_FAILED")).inputStream().use(StrmFile::read)
            "content" -> (context()?.contentResolver?.openInputStream(source) ?: throw StrmFailure("STRM_READ_FAILED")).use(StrmFile::read)
            "smb" -> smb.readStrm(uri)
            "usb" -> StrmFile.read(usb.source(uri))
            "cloud" -> {
                CloudLibrary.start(context() ?: error("Activity unavailable"))
                val path = CloudPaths.path(uri)
                if (cancellation == null) StrmFile.read(CloudLibrary.dav.source(path))
                else cancellation.prepare { transport ->
                    val file = CloudLibrary.fileSource(path, transport)
                    try {
                        cancellation.attachAction { transport.cancel(); file.close() }
                        StrmFile.read(file)
                    } finally { file.close() }
                }
            }
            "http", "https" -> return StrmHttp.read(uri)
            else -> throw StrmFailure("STRM_UNSUPPORTED_ADDRESS")
        }
        return StrmDocument(bytes, if (source.scheme == "smb") smb.strmOrigin(uri) else uri)
    }

    fun audioDownload(uri: String): String = if (uri.startsWith("cloud://")) {
        stayAwake()
        CloudLibrary.start(context() ?: error("Activity unavailable"))
        CloudLibrary.audioDownload(uri, streams())
    } else playable(uri)

    /** Photo channels (viewer, preloads, gallery, PiP, backgrounds) each own their cloud lease:
     * playable() revokes every other cloud stream, so opening a photo cut an in-flight preload or preview. */
    fun photoPlayable(uri: String): String = if (uri.startsWith("cloud://")) {
        stayAwake()
        CloudLibrary.start(context() ?: error("Activity unavailable"))
        CloudLibrary.photoDownload(uri, streams())
    } else playable(uri)

    fun voiceReference(uri: String): String {
        require(uri.startsWith("cloud://"))
        CloudLibrary.start(context() ?: error("Activity unavailable"))
        // A few seconds of reference audio must not hold full-file CDN bodies
        // alongside playback and FFmpeg's next seek connection. Keep each range
        // large enough for MP4's indexed read-ahead: 64 KiB caused hundreds of
        // round trips and hit the reference reader's 30-second deadline.
        return CloudLibrary.audioDownload(uri,streams(),1024*1024L)
    }

    fun playable(uri: String): String = playable(uri, null)
    /** The film the viewer opened, and nothing read beside it: here a missing permission may be asked for. */
    fun filmSource(uri: String, cancellation: CloudCancellation?): String = try { playable(uri, cancellation) } catch (error: Exception) { usb.askAccess(error); throw error }

    fun playable(uri: String, cancellation: CloudCancellation?): String {
        val target = strm.resolve(uri) { readStrm(it, cancellation) }
        cancellation?.checkActive()
        return try { directPlayable(target, cancellation) }
        catch (error: Exception) {
            if (target != uri) throw StrmFailure("STRM_TARGET_UNAVAILABLE", error)
            throw error
        }
    }

    fun archiveStream(uri: String, cache: SmallRarCache? = null): String {
        val app = context() ?: error("Archive unavailable")
        return when (android.net.Uri.parse(uri).scheme) {
            "file", "content" -> {
                val source = ArchiveFileSource(app, uri)
                try { streams().publish(source, "archive.bin") } catch (e: Exception) { source.close(); throw e }
            }
            "cloud" -> { CloudLibrary.start(app); CloudLibrary.audioDownload(uri, streams(), 1024*1024L, archiveReading = true, archiveCache = cache) }
            "smb", "usb" -> directPlayable(uri)
            "dlna", "http", "https" -> {
                val address = if (uri.startsWith("dlna://")) dlna.playable(uri) else uri
                val source = HttpRangeStreamSource.remote(java.net.URI(address)).boundedRanges(1024*1024L).forArchiveReading()
                try { streams().publish(source, "archive.bin") } catch (e: Exception) { source.close(); throw e }
            }
            else -> error("Archive source is not supported")
        }
    }

    fun cachedArchive(uri: String): Boolean = streams().cachedArchive(uri)
    fun pdfSource(uri: String, cancellation: CloudCancellation, hint: JSONObject): PdfNetworkSource =
        when (android.net.Uri.parse(uri).scheme) {
            "usb" -> usb.documentSource(uri, cancellation)
            "smb" -> PdfSmbSource.open(uri, cancellation, smb::pdfStream, ::releasePhotoStream, ::hasPhotoStream)
            "cloud" -> {
                CloudLibrary.start(context() ?: error("PDF_UNAVAILABLE"))
                CloudLibrary.pdfSource(uri, cancellation, hint)
            }
            else -> error("PDF_UNAVAILABLE")
        }
    fun hasPhotoStream(uri: String): Boolean = server?.hasSource(uri) == true
    /** Reading mode makes a seekable local copy of a book from a stream. */
    fun bookSource(uri: String, cancellation: CloudCancellation): PdfNetworkSource {
        return when (android.net.Uri.parse(uri).scheme) {
            "medialib" -> KomgaReading.epub(context() ?: error("BOOK_UNAVAILABLE"), uri, cancellation)
            "usb", "smb", "cloud" -> pdfSource(uri, cancellation, JSONObject())
            "dlna", "http", "https" -> {
                val address = if (uri.startsWith("dlna://")) dlna.playable(uri) else uri
                val source = HttpRangeStreamSource.remote(java.net.URI(address)).boundedRanges(1024*1024L)
                cancellation.attachAction { source.close() }
                PdfNetworkSource(source) { if (cancellation.cancelled) throw CloudFailure() }
            }
            else -> error("BOOK_UNAVAILABLE")
        }
    }

    /** Capture owns its reader; opening it must not revoke playback or its subtitle/audio leases. */
    fun capturePlayable(uri: String): String {
        val target = strm.resolve(uri)
        return when {
            target.startsWith("medialib://") -> mediaServers.playable(target, true)
            // CloudLibrary.playable() switches the active video and calls stopStreams().
            // Use the existing independent download lease, including cloud targets in STRM.
            target.startsWith("cloud://") -> audioDownload(target)
            else -> directPlayable(target)
        }
    }
    fun captureAudio(uri: String, reader: String): List<SidecarAudio.Track> =
        mediaServers.captureAudio(reader) ?: sidecarAudio(uri)

    /** VIDEO_TS.IFO of a browsable folder stands for the disc; it is published under an ISO name
     * so preflight, titles and the disc menu treat the folder exactly like a DVD image. */
    private fun discFolder(uri: String): Boolean =
        android.net.Uri.parse(uri).scheme in setOf("file", "content", "smb", "usb", "cloud") &&
            DvdFolderImage.index(android.net.Uri.decode(uri.substringAfterLast('/')).substringAfterLast('/'))

    private fun discPlayable(uri: String, cancellation: CloudCancellation?): String {
        val app = context() ?: error("Activity unavailable")
        fun publish(source: DvdFolderSource): String =
            try { streams().publish(source, "video.iso", IsoMetadataMemory.key("dvd-folder", uri, source.identity)) }
            catch (error: Exception) { source.close(); throw error }
        fun rows(entries: JSONArray) = (0 until entries.length()).map(entries::getJSONObject).filter { !it.optBoolean("container") }
        return when {
            uri.startsWith("file://") -> {
                val folder = java.io.File(android.net.Uri.parse(uri).path ?: "").parentFile ?: error("No parent folder")
                val files = folder.listFiles() ?: throw java.nio.file.AccessDeniedException("disc folder")
                publish(DvdFolderSource.of(files.filter { it.isFile }.map { it.name to it.length() }) { name ->
                    ArchiveFileSource(app, android.net.Uri.fromFile(java.io.File(folder, name)).toString())
                })
            }
            uri.startsWith("smb://") -> publish(smb.discSource(uri))
            uri.startsWith("usb://") -> {
                val source = DvdFolderSource.of(rows(usb.siblings(uri)).map { it.getString("title") to it.getLong("size") }) { name ->
                    usb.source(usb.sibling(uri, name))
                }
                usb.publish(uri, streams(), source, "video.iso", IsoMetadataMemory.key("dvd-folder", uri, source.identity))
            }
            uri.startsWith("cloud://") -> {
                CloudLibrary.start(app)
                CloudLibrary.discPlayable(uri, streams(), cancellation)
            }
            else -> {
                require(local.documents.owns(uri))
                val entries = rows(local.documents.siblings(uri)).associateBy { it.getString("title") }
                publish(DvdFolderSource.of(entries.map { it.key to it.value.optLong("size", -1) }) { name ->
                    DocumentStreamSource(app, android.net.Uri.parse(entries.getValue(name).getString("uri")))
                })
            }
        }
    }

    /** A BDMV folder stands for its Blu-ray disc, published under an ISO name like the DVD folder. */
    private fun blurayFolder(uri: String): Boolean =
        android.net.Uri.parse(uri).scheme in setOf("file", "content", "smb", "usb", "cloud") &&
            BlurayFolderImage.named(android.net.Uri.decode(uri.trimEnd('/').substringAfterLast('/')).substringAfterLast('/').substringAfterLast(':'))

    private fun blurayPlayable(uri: String, cancellation: CloudCancellation?): String {
        val app = context() ?: error("Activity unavailable")
        val scope = IsoMetadataMemory.key("bd-folder", uri)
        fun publish(source: DvdFolderSource): String =
            try { streams().publish(source, "video.iso", IsoMetadataMemory.key("bd-folder", uri, source.identity)) }
            catch (error: Exception) { source.close(); throw error }
        fun rows(entries: JSONArray) = (0 until entries.length()).map(entries::getJSONObject)
        return when {
            uri.startsWith("file://") -> {
                val folder = java.io.File(android.net.Uri.parse(uri).path ?: error("No folder"))
                publish(BlurayFolderSource.of(BlurayFolderImage.Files(folder) { file ->
                    ArchiveFileSource(app, android.net.Uri.fromFile(file).toString())
                }, scope))
            }
            uri.startsWith("smb://") -> publish(BlurayFolderSource.of(smb.blurayFolder(uri), scope))
            uri.startsWith("usb://") -> {
                val source = BlurayFolderSource.of(object : BlurayFolderImage.Folder {
                    override fun list(path: String) = usb.children(if (path.isEmpty()) uri else usb.descendant(uri, path))?.let { entries ->
                        rows(entries).map { BlurayFolderImage.Item(it.getString("title"), it.optLong("size", 0), it.optBoolean("container")) }
                    }
                    override fun open(path: String) = usb.source(usb.descendant(uri, path))
                }, scope)
                usb.publish(uri, streams(), source, "video.iso", IsoMetadataMemory.key("bd-folder", uri, source.identity))
            }
            uri.startsWith("cloud://") -> {
                CloudLibrary.start(app)
                CloudLibrary.blurayPlayable(uri, streams(), cancellation)
            }
            else -> {
                require(local.documents.owns(uri))
                val documents = HashMap<String, String>()
                publish(BlurayFolderSource.of(object : BlurayFolderImage.Folder {
                    override fun list(path: String): List<BlurayFolderImage.Item> {
                        val at = if (path.isEmpty()) uri else synchronized(documents) { documents.getValue(path) }
                        return rows(local.documents.tree.directory(at, false)).map {
                            val name = it.getString("title")
                            synchronized(documents) { documents[if (path.isEmpty()) name else "$path/$name"] = it.getString("uri") }
                            BlurayFolderImage.Item(name, it.optLong("size", 0), it.optBoolean("container"))
                        }
                    }
                    override fun open(path: String) =
                        DocumentStreamSource(app, android.net.Uri.parse(synchronized(documents) { documents.getValue(path) }))
                }, scope))
            }
        }
    }

    private fun directPlayable(uri: String, cancellation: CloudCancellation? = null): String = when {
        discFolder(uri) -> discPlayable(uri, cancellation)
        blurayFolder(uri) -> blurayPlayable(uri, cancellation)
        uri.startsWith("externalvideo://") -> externalVideo.playable(uri) ?: error("External video unavailable")
        webVideo.descriptor(uri) != null -> webVideo.descriptor(uri)!!.let { descriptor ->
            // Exercise the real open-error and release/reopen path in headset tests.
            if (BuildConfig.DEBUG && descriptor.fallback != null &&
                context()?.filesDir?.resolve("web_video_fail_high")?.isFile == true)
                error("Debug high quality open failure")
            webVideo.prepare(descriptor)
        }
        uri.startsWith("webvideo:") -> error("Captured video session is no longer available")
        runCatching { WebVideoPage.parse(uri) }.isSuccess -> error("Resolve this video from the browser before playing")
        uri.startsWith("dlna://") -> dlna.playable(uri).let { resolved ->
            if (NetworkProxy.playback.proxyUrlFor(resolved).isEmpty()) resolved else httpPlayable(resolved)
        }
        uri.startsWith("http://") || uri.startsWith("https://") -> httpPlayable(uri)
        uri.startsWith("medialib://") -> mediaServers.playable(uri)
        uri.startsWith("smb://") -> smb.stream(uri)
        uri.startsWith("usb://") -> usb.stream(uri, streams())
        uri.startsWith("cloud://") -> {
            CloudLibrary.start(context() ?: error("Activity unavailable"))
            CloudLibrary.playable(uri, streams(), cancellation)
        }
        else -> uri
    }

    /** Disc preflight has its own FFmpeg reader, and an Insta360 or DJI recording one for its second lens. Give every
     * reader of such a file the same local lease. */
    private fun httpPlayable(address: String): String {
        val target = java.net.URI(address)
        val recording = InsvPreflight.candidate(target.path.orEmpty())
        if (!recording && !target.path.orEmpty().endsWith(".iso", true)) return address
        val source = try { HttpRangeStreamSource.remote(target) }
            catch (error: Exception) { if (recording) return address; throw error } // both read it directly, as far as it goes
        return try { streams().publish(source, target.path.substringAfterLast('/')) }
        catch (error: Exception) { source.close(); throw error }
    }

    fun sharePairedReads(url: String): Boolean = url.startsWith("http://127.0.0.1:") && streams().sharePairedReads(url)
    fun reverseView(url: String): String? = server?.reverseView(url)

    /** The files beside an Insta360 recording: the other lens's, and the camera's preview. Null where the source
     * keeps no file names. Quick; what [InsvFolder] offers blocks. */
    fun insvFolder(uri: String): InsvFolder? = runCatching {
        val source = android.net.Uri.parse(uri)
        when (source.scheme) {
            "file" -> java.io.File(source.path.orEmpty()).let { film ->
                InsvFolder(film.name, { film.parentFile?.list()?.toList().orEmpty() }) { name ->
                    java.io.File(film.parentFile, name).takeIf { it.isFile && it.canRead() && it.length() > 0 }?.let { SidecarAudio.Track(it.absolutePath, name) }
                }
            }
            "content" -> if (!local.documents.owns(uri)) null else {
                val entries by lazy {
                    val rows = local.documents.siblings(uri)
                    (0 until rows.length()).map(rows::getJSONObject).filter { !it.optBoolean("container") }.associateBy { it.getString("title") }
                }
                InsvFolder(StorageDocumentPolicy.parse(uri).document.path.substringAfterLast('/'), { entries.keys }) { name ->
                    entries[name]?.let { context()?.contentResolver?.openFileDescriptor(android.net.Uri.parse(it.getString("uri")), "r") }
                        ?.let { SidecarAudio.Track("fd://${it.fd}", name, it) }
                }
            }
            "smb" -> smb.insvFolder(uri)
            "usb" -> InsvFolder(source.lastPathSegment.orEmpty(), {
                val rows = usb.siblings(uri)
                (0 until rows.length()).map(rows::getJSONObject).filter { !it.optBoolean("container") }.map { it.getString("title") }
            }) { name -> SidecarAudio.Track(usb.stream(usb.sibling(uri, name), streams()), name) }
            "medialib" -> mediaServers.insvFolder(uri)
            "cloud" -> {
                CloudLibrary.start(context() ?: error("Activity unavailable"))
                CloudLibrary.insvFolder(uri, streams())
            }
            // A web server's folder cannot be listed; the other lens's file has a known name.
            "http", "https", "dlna" -> java.net.URI(if (source.scheme == "dlna") dlna.playable(uri) else uri).let { address ->
                InsvFolder(address.path.orEmpty().substringAfterLast('/'), { emptyList() }) { name ->
                    val beside = java.net.URI(address.scheme, address.authority, address.path.substringBeforeLast('/') + "/" + name, address.query, null)
                    val file = HttpRangeStreamSource.remote(beside)
                    val url = try { streams().publish(file, name) } catch (error: Exception) { file.close(); throw error }
                    SidecarAudio.Track(url, name)
                }
            }
            else -> null
        }
    }.onFailure { android.util.Log.w("QuestInsv", "No folder: ${it.javaClass.simpleName}") }.getOrNull()

    /** Extra M4A tracks beside a video (clone voice first). Local files, the MediaStore library and
     * SMB; DLNA servers expose no sibling files. Blocks; worker threads only. Never throws. */
    fun sidecarAudio(uri: String): List<SidecarAudio.Track> {
        // A separate web soundtrack is required, unlike optional sibling files. Do not hide a
        // missing handoff behind the optional-sidecar catch and play a silently broken video.
        if (webVideo.descriptor(uri) != null) return webVideo.audio(uri)
        return try {
        val source = android.net.Uri.parse(uri)
        when (source.scheme) {
            "file" -> source.path?.let { SidecarAudio.forFile(it) } ?: emptyList()
            "content" -> if (local.documents.owns(uri)) {
                val rows = local.documents.siblings(uri)
                val entries = (0 until rows.length()).map(rows::getJSONObject).filter { !it.optBoolean("container") }.associateBy { it.getString("title") }
                val video = StorageDocumentPolicy.parse(uri).document.path.substringAfterLast('/')
                SidecarAudio.select(video, entries.keys).mapNotNull { name ->
                    val fd = runCatching { context()?.contentResolver?.openFileDescriptor(android.net.Uri.parse(entries.getValue(name).getString("uri")), "r") }.getOrNull() ?: return@mapNotNull null
                    SidecarAudio.Track("fd://${fd.fd}", SidecarAudio.title(video, name), fd)
                }
            } else context()?.let { SidecarAudio.forMediaStore(it, source) } ?: emptyList()
            "smb" -> smb.sidecarAudio(uri)
            "usb" -> {
                val rows = usb.siblings(uri)
                val names = (0 until rows.length()).map(rows::getJSONObject).filter { !it.optBoolean("container") }.map { it.getString("title") }
                val video = source.lastPathSegment.orEmpty()
                SidecarAudio.select(video, names).map { name -> SidecarAudio.Track(usb.stream(usb.sibling(uri,name),streams()),SidecarAudio.title(video,name)) }
            }
            "medialib" -> mediaServers.sidecarAudio(uri)
            "cloud" -> {
                CloudLibrary.start(context() ?: error("Activity unavailable"))
                CloudLibrary.sidecarAudio(uri, streams())
            }
            else -> emptyList()
        }
    } catch (error: Throwable) {
        android.util.Log.w("QuestSidecarAudio", "Sidecar audio lookup failed: ${error.javaClass.simpleName}")
        emptyList()
    }
    }

    fun sidecarSubtitles(uri: String, playbackUri: String, danmaku: SidecarDanmaku,
                         skip: (SidecarSubtitles.Track) -> Boolean): List<SidecarSubtitles.Track> = try {
        webVideo.serverSubtitles(playbackUri) ?: when {
            uri.startsWith("file://") -> SidecarSubtitles.forLocal(java.io.File(android.net.Uri.parse(uri).path ?: ""), skip, danmaku)
            local.documents.owns(uri) -> {
                val rows = local.documents.siblings(uri)
                val files = (0 until rows.length()).map(rows::getJSONObject).filter { !it.optBoolean("container") }
                val entries = files.associateBy { it.getString("title") }
                val video = StorageDocumentPolicy.parse(uri).document.path.substringAfterLast('/')
                fun publish(name: String): String {
                    val item = entries.getValue(name)
                    val source = DocumentStreamSource(context() ?: error("Activity unavailable"), android.net.Uri.parse(item.getString("uri")))
                    return try { streams().publish(source, name) } catch (error: Exception) { source.close(); throw error }
                }
                danmaku.discover(video, files.map { it.getString("title") }, ::publish)
                SidecarSubtitles.select(video, entries.keys).mapNotNull { name -> runCatching {
                    SidecarSubtitles.Track(publish(name), name)
                }.getOrNull() }
            }
            uri.startsWith("smb://") -> smb.sidecarSubtitles(uri, skip, danmaku)
            uri.startsWith("usb://") -> {
                val rows = usb.siblings(uri)
                val names = (0 until rows.length()).map(rows::getJSONObject).filter { !it.optBoolean("container") }.map { it.getString("title") }
                val video = android.net.Uri.parse(uri).lastPathSegment.orEmpty()
                fun publish(name: String) = usb.stream(usb.sibling(uri, name), streams())
                danmaku.discover(video, names, ::publish)
                SidecarSubtitles.select(video, names).map { name -> SidecarSubtitles.Track(publish(name), name) }
            }
            uri.startsWith("medialib://") -> mediaServers.sidecarSubtitles(uri)
            uri.startsWith("dlna://") -> SidecarSubtitles.forDlna(dlna.subtitles(dlna.playable(uri))) { source, name -> streams().publish(source, name) }
            uri.startsWith("http://") || uri.startsWith("https://") -> SidecarSubtitles.forDlna(dlna.subtitles(uri)) { source, name -> streams().publish(source, name) }
            uri.startsWith("cloud://") -> {
                CloudLibrary.start(context() ?: error("Activity unavailable"))
                CloudLibrary.sidecarSubtitles(uri, streams(), skip, danmaku)
            }
            else -> emptyList()
        }
    } catch (error: Exception) {
        android.util.Log.w("QuestSubtitles", "Network subtitle lookup failed: ${error.javaClass.simpleName}")
        emptyList()
    }

    /** Raw sibling names only; no media-library filter, network resolution or stream publication. */
    fun subtitleFiles(uri: String): List<String> {
        if (uri.startsWith("medialib://")) return mediaServers.pictureSubtitles(uri)
        require(SidecarSubtitles.supportsDirectory(uri))
        val names = when {
            uri.startsWith("file://") -> {
                val folder = java.io.File(android.net.Uri.parse(uri).path ?: "").parentFile ?: error("No parent folder")
                val children = folder.listFiles() ?: throw java.nio.file.AccessDeniedException("subtitle folder")
                children.filter { it.isFile && it.canRead() && it.length() > 0 && it.canonicalFile.parentFile == folder.canonicalFile }.map { it.name }
            }
            local.documents.owns(uri) -> {
                val rows = local.documents.siblings(uri)
                (0 until rows.length()).map(rows::getJSONObject).filter { !it.optBoolean("container") && it.optLong("size", -1) != 0L }.map { it.getString("title") }
            }
            uri.startsWith("usb://") -> {
                val rows = usb.siblings(uri)
                (0 until rows.length()).map(rows::getJSONObject).filter { !it.optBoolean("container") && it.optLong("size", -1) != 0L }.map { it.getString("title") }
            }
            uri.startsWith("smb://") -> return smb.subtitleFiles(uri)
            else -> {
                CloudLibrary.start(context() ?: error("Activity unavailable"))
                return CloudLibrary.subtitleFiles(uri)
            }
        }
        return SidecarSubtitles.files(names)
    }

    fun subtitleIdentity(uri: String): String = if (uri.startsWith("usb://")) usb.subtitleIdentity(uri) else ""

    /** A picker-selected subtitle owns an independent lease, never playable()'s video lease. */
    fun openSubtitleUri(uri: String): SidecarSubtitles.Track {
        val name = SidecarSubtitles.sourceName(uri)
        if (uri.startsWith("cloud://")) {
            CloudLibrary.start(context() ?: error("Activity unavailable"))
            return SidecarSubtitles.Track(CloudLibrary.audioDownload(uri, streams()), name)
        }
        if (uri.startsWith("smb://")) {
            val at = java.net.URI(uri)
            return openSubtitleFile("smb://${at.rawAuthority}${at.path}", name)
        }
        return openSubtitleFile(uri, name)
    }

    /** Revalidate against the original video's parent, never a caller-supplied path or proxy URL. */
    fun openSubtitleFile(uri: String, name: String): SidecarSubtitles.Track {
        require(SidecarSubtitles.offersFiles(uri) && SidecarSubtitles.supportedFile(name))
        return when {
            uri.startsWith("file://") -> {
                val folder = java.io.File(android.net.Uri.parse(uri).path ?: "").parentFile ?: error("No parent folder")
                val file = java.io.File(folder, name)
                require(file.isFile && file.canRead() && file.length() > 0 && file.canonicalFile.parentFile == folder.canonicalFile)
                SidecarSubtitles.Track(file.absolutePath, name)
            }
            local.documents.owns(uri) -> {
                val rows = local.documents.siblings(uri)
                val item = (0 until rows.length()).map(rows::getJSONObject).single { !it.optBoolean("container") && it.getString("title") == name }
                val source = DocumentStreamSource(context() ?: error("Activity unavailable"), android.net.Uri.parse(item.getString("uri")))
                try { SidecarSubtitles.Track(streams().publish(source, name), name) } catch (error: Exception) { source.close(); throw error }
            }
            uri.startsWith("usb://") -> {
                require(name in subtitleFiles(uri))
                SidecarSubtitles.Track(usb.stream(usb.sibling(uri, name), streams()), name)
            }
            uri.startsWith("smb://") -> smb.openSubtitleFile(uri, name)
            uri.startsWith("medialib://") -> mediaServers.openPictureSubtitle(uri, name)
            else -> {
                CloudLibrary.start(context() ?: error("Activity unavailable"))
                CloudLibrary.openSubtitleFile(uri, name, streams())
            }
        }
    }

    /** The library is asking a network source: the radio stays awake for a while. */
    private fun stayAwake() { MediaRadio.shared(context())?.browsing() }

    private fun run(source: String, block: () -> JSONObject): Int {
        val id = nextId()
        stayAwake()
        (if (source == "cloud") cloudNetwork else network).execute {
            val result = try { block().put("state", "ready") }
            catch (error: Throwable) { JSONObject().put("state", "error").put("error", error.message ?: error.javaClass.simpleName) }
            emit(id, result.put("source", source).toString())
        }
        return id
    }

    fun close() {
        stopped = true
        if (current === this) current = null
        copies.close()
        webVideo.close()
        externalVideo.close()
        CloudAccountChanges.unsubscribe(cloudAccountChanged)
        mediaServers.close(); localLibrary.close()
        cloudBrowseRequests.close(); photoDirectoryRequests.close(); smbBrowseRequests.close()
        network.shutdownNow(); cloudNetwork.shutdownNow(); local.close(); usb.close()
        CloudLibrary.stopStreams()
        CloudWebDav.stop()
        server?.close(); server = null
    }

    companion object {
        /** The player's own, while it runs. Accounts and drive tokens are refreshed in this process only. */
        @Volatile var current: MediaSources? = null
            private set
        private const val WINDOW_HISTORY = "window_server_history"
    }
}
