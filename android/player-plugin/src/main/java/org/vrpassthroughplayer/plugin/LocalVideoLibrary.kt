package org.vrpassthroughplayer.plugin

import android.Manifest
import android.app.Activity
import android.content.Context
import android.content.BroadcastReceiver
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.storage.StorageManager
import android.os.storage.StorageVolume
import android.provider.Settings
import android.system.OsConstants
import android.util.Log
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.nio.file.Files
import java.nio.file.AccessDeniedException
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicInteger

/** System volumes and direct USB sessions share navigation, not grants. Mounted USB volumes use
 * read-only SAF trees; internal storage retains media/all-files access. No MediaStore index is required. */
internal class LocalVideoLibrary(
    private val host: () -> Activity?,
    private val emit: (Int, String) -> Unit,
    private val usb: UsbStorage? = null,
    /** The media library, whose files Local files shows as one flat folder. */
    private val library: () -> LocalLibrary? = { null },
) {
    private val worker = Executors.newSingleThreadExecutor { Thread(it, "QuestLocalLibrary") }
    private val browseEpoch = AtomicInteger()
    val documents = LocalStorageDocuments({ fileManagementEnabled }) { host()?.applicationContext }
    private var directoryRequest = 0x5400
    private var directoryWaiting: Pair<String, String>? = null // requested path, expected volume UUID
    @Volatile private var directoryValidating = false
    private val waiting = mutableListOf<Triple<Int, String, Boolean>>() // main thread only
    private val permission = if (Build.VERSION.SDK_INT >= 33) Manifest.permission.READ_MEDIA_VIDEO
        else Manifest.permission.READ_EXTERNAL_STORAGE
    // Asked together with video: clone-voice M4A tracks beside the videos are MediaStore audio.
    @Volatile private var fileManagementEnabled = false
    fun setFileManagement(enabled: Boolean) {
        if (fileManagementEnabled != enabled) mediaAsked = false
        fileManagementEnabled = enabled
    }
    private val permissions get() = if (Build.VERSION.SDK_INT >= 33) arrayOf(permission, Manifest.permission.READ_MEDIA_IMAGES, Manifest.permission.READ_MEDIA_AUDIO)
        else if (Build.VERSION.SDK_INT < 30 && fileManagementEnabled) arrayOf(permission, Manifest.permission.WRITE_EXTERNAL_STORAGE) else arrayOf(permission)
    @Volatile private var mediaAsked = false // A partial grant still permits browsing its available media.
    private var grantWaiting = false
    @Volatile private var closed = false
    private var observerContext: Context? = null
    private var observerRegistered = false
    private var volumeObservation: AutoCloseable? = null
    private val observer = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) { refreshStorage(intent.action ?: "") }
    }

    private fun watchStorage(context: Context) {
        if (observerContext != null || closed) return
        val filter = IntentFilter().apply {
            for (action in listOf(Intent.ACTION_MEDIA_MOUNTED, Intent.ACTION_MEDIA_UNMOUNTED,
                Intent.ACTION_MEDIA_REMOVED, Intent.ACTION_MEDIA_BAD_REMOVAL, Intent.ACTION_MEDIA_EJECT)) addAction(action)
            addDataScheme("file")
        }
        observerContext = context
        observerRegistered = runCatching {
            if (Build.VERSION.SDK_INT >= 33) context.registerReceiver(observer,filter,Context.RECEIVER_NOT_EXPORTED)
            else context.registerReceiver(observer,filter)
            true
        }.getOrDefault(false)
        if (Build.VERSION.SDK_INT >= 30) volumeObservation = runCatching {
            VolumeObservation.watch(context) { refreshStorage("volume_state") }
        }.getOrNull()
    }

    /** No filesystem-change observation is required for normal browsing; this is mount lifecycle. */
    fun refreshStorage(action: String = "") {
        if (closed) return
        val context = observerContext ?: host()?.applicationContext ?: return
        watchStorage(context)
        worker.execute {
            if (closed) return@execute
            val event = JSONObject().put("source","local_storage").put("action",action)
            try { event.put("state","changed").put("volumes",roots(context)) }
            catch (_: Exception) { event.put("state","error") }
            if (!closed) emit(0,event.toString())
        }
    }

    /** Stop this app's access only. A system-mounted filesystem remains mounted. */
    fun stopStorage(id: Int, path: String) {
        val activity = host() ?: return emit(id,ejectState("error",path,"Storage device unavailable"))
        val roots = runCatching { LocalStorageVolumes.roots(activity) }.getOrNull()
            ?: return emit(id,ejectState("error",path,"Storage device unavailable"))
        val removable = (0 until roots.length()).map(roots::getJSONObject).firstOrNull { volume ->
            volume.optString("id") == path && volume.optBoolean("removable")
        }
        if (removable == null) return emit(id,ejectState("error",path,"Storage device unavailable"))
        browseEpoch.incrementAndGet()
        documents.cancelQueries()
        if (directoryWaiting?.let { systemVolume(it.first, roots)?.optString("id") == path } == true) {
            directoryWaiting = null
            runCatching { activity.finishActivity(directoryRequest) }
        }
        // A barrier behind previous provider queries; stale queued browses cannot reopen the view.
        worker.execute { if (!closed) emit(id,ejectState("released",path,"")) }
    }

    private fun ejectState(state: String, path: String, error: String) = JSONObject().put("source","local_eject")
        .put("state",state).put("volume_id",path).put("error",error).put("unmounted",false).toString()

    /** Main thread. path "" lists the storage volumes. Asks for the media permission once if needed. */
    fun browse(id: Int, path: String, subtitlesOnly: Boolean = false) {
        if (path.startsWith("usb://") && usb != null) { usb.browse(id,path,subtitlesOnly); return }
        val activity = host() ?: return emit(id, state("error", "ACTIVITY_UNAVAILABLE"))
        watchStorage(activity.applicationContext)
        // Volume discovery needs no media grant; a user may open USB without shared-storage access.
        if (path.isEmpty() || path.startsWith("content://") || systemVolume(path, LocalStorageVolumes.roots(activity))?.optBoolean("removable") == true) {
            list(id,path,subtitlesOnly); return
        }
        if (grantWaiting || waiting.isNotEmpty()) { waiting.add(Triple(id,path,subtitlesOnly)); return }
        val readable = activity.checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED ||
            (Build.VERSION.SDK_INT >= 33 && activity.checkSelfPermission(Manifest.permission.READ_MEDIA_IMAGES) == PackageManager.PERMISSION_GRANTED)
        if ((allFiles() && (Build.VERSION.SDK_INT >= 30 || !fileManagementEnabled || writable())) || permissions.all { activity.checkSelfPermission(it) == PackageManager.PERMISSION_GRANTED } ||
            (mediaAsked && readable)) return list(id, path, subtitlesOnly)
        waiting.add(Triple(id, path, subtitlesOnly))
        mediaAsked = true
        if (waiting.size == 1) {
            try { activity.requestPermissions(permissions, REQUEST) }
            catch (_: Exception) { finishBrowsePermission(false) }
        }
    }

    fun onPermissionResult(requestCode: Int, granted: Boolean) {
        if (requestCode != REQUEST && requestCode != GRANT_REQUEST) return
        val explicitGrant = grantWaiting || requestCode == GRANT_REQUEST
        grantWaiting = false
        finishBrowsePermission(granted)
        if (explicitGrant) {
            val activity = host()
            if (allFiles()) accessEvent("granted")
            else if (activity != null && !activity.shouldShowRequestPermissionRationale(permission)) openAccessSettings(activity)
            else accessEvent("denied", "Media access needed")
        }
    }

    private fun finishBrowsePermission(granted: Boolean) {
        val requests = waiting.toList(); waiting.clear()
        val readable = permissions.filter { it != Manifest.permission.READ_MEDIA_AUDIO && it != Manifest.permission.WRITE_EXTERNAL_STORAGE }
            .any { host()?.checkSelfPermission(it) == PackageManager.PERMISSION_GRANTED } || granted
        for ((id, path, subtitlesOnly) in requests) if (readable) list(id, path, subtitlesOnly) else emit(id, state("denied", "MEDIA_PERMISSION_DENIED"))
    }

    private fun allFiles(): Boolean = LocalStoragePermissions.allFiles(Build.VERSION.SDK_INT,
        Build.VERSION.SDK_INT >= 30 && Environment.isExternalStorageManager(),
        Build.VERSION.SDK_INT < 30 && Environment.isExternalStorageLegacy(),
        host()?.checkSelfPermission(Manifest.permission.READ_EXTERNAL_STORAGE) == PackageManager.PERMISSION_GRANTED)

    /** Main thread: explicit Grant button, with observable results even on older PICO OS. */
    fun grantAllFiles() {
        val activity = host() ?: return accessEvent("error", "Permission settings unavailable")
        if (grantWaiting) return
        if (allFiles()) return accessEvent("granted")
        if (Build.VERSION.SDK_INT < 30 && activity.checkSelfPermission(permission) != PackageManager.PERMISSION_GRANTED) {
            grantWaiting = true
            accessEvent("requested")
            // Reuse a browse-triggered prompt already in flight; do not open a second one.
            if (waiting.isNotEmpty()) return
            try { activity.requestPermissions(permissions, GRANT_REQUEST) }
            catch (_: Exception) {
                grantWaiting = false
                finishBrowsePermission(false)
                openAccessSettings(activity)
            }
        } else openAccessSettings(activity)
    }

    /** Mounted USB volumes use a SAF grant, independent of media/all-files access. It covers writing for file management. */
    fun grantDirectory(path: String) {
        if (closed || directoryWaiting != null || directoryValidating) return
        val activity = host() ?: return accessEvent("error", "Folder picker unavailable", path)
        val volume = systemVolume(path, LocalStorageVolumes.roots(activity))
        if (volume == null || !volume.optBoolean("removable") || volume.optString("uuid").isEmpty()) {
            accessEvent("error", "Storage device unavailable", path); return
        }
        val uuid = volume.getString("uuid")
        directoryRequest = if (directoryRequest == 0x54ff) 0x5400 else directoryRequest + 1
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION or Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION or Intent.FLAG_GRANT_PREFIX_URI_PERMISSION)
            putExtra(android.provider.DocumentsContract.EXTRA_INITIAL_URI, documents.initialUri(uuid))
        }
        directoryWaiting = path to uuid
        try { activity.startActivityForResult(intent, directoryRequest); accessEvent("requested", path = path) }
        catch (_: Exception) { directoryWaiting = null; accessEvent("error", "Folder picker unavailable", path) }
    }

    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode != directoryRequest || closed) return
        val request = directoryWaiting ?: return
        directoryWaiting = null
        if (resultCode != Activity.RESULT_OK || data?.data == null) {
            accessEvent("cancelled", "Folder access needed", request.first); return
        }
        val uri = data.data!!
        val flags = data.flags
        val epoch = browseEpoch.get()
        directoryValidating = true
        worker.execute {
            var persistent: Boolean? = null
            val state = try {
                if (closed || epoch != browseEpoch.get()) { directoryValidating = false; return@execute }
                persistent = documents.accept(uri, flags, request.second)
                "granted" to ""
            } catch (_: IllegalArgumentException) { "error" to "Select a folder on this storage device" }
            catch (_: Exception) { "error" to "Folder access needed" }
            directoryValidating = false
            if (!closed && epoch == browseEpoch.get()) accessEvent(state.first, state.second, request.first, persistent)
        }
    }

    private fun openAccessSettings(activity: Activity) {
        val opened = LocalStoragePermissions.openSettings(Build.VERSION.SDK_INT) { action ->
            val intent = Intent(action)
            if (action != Settings.ACTION_MANAGE_ALL_FILES_ACCESS_PERMISSION) intent.data = Uri.parse("package:${activity.packageName}")
            activity.startActivity(intent)
        }
        accessEvent(if (opened) "settings_opened" else "error", if (opened) "" else "Permission settings unavailable")
    }

    private fun accessEvent(state: String, error: String = "", path: String = "", persistent: Boolean? = null) = emit(0,
        JSONObject().put("source", "local_access").put("state", state).put("error", error).put("path", path)
            .apply { persistent?.let { put("persistent", it) } }.toString())

    private fun systemVolume(path: String, volumes: JSONArray): JSONObject? {
        val document = if (path.startsWith("content://")) runCatching { StorageDocumentPolicy.parse(path).document }.getOrNull() else null
        return (0 until volumes.length()).map(volumes::getJSONObject).filter { !it.optBoolean("managed_usb") }.firstOrNull {
            if (document != null) it.optString("uuid").equals(document.volume, true)
            else path == it.getString("id") || path.startsWith(it.getString("id").trimEnd('/') + "/")
        }
    }

    private fun list(id: Int, path: String, subtitlesOnly: Boolean = false) {
        val context = host()?.applicationContext ?: return emit(id, state("error", "ACTIVITY_UNAVAILABLE"))
        val epoch = browseEpoch.get()
        worker.execute {
            if (closed || epoch != browseEpoch.get()) return@execute
            var mounted = false
            val started = android.os.SystemClock.elapsedRealtime()
            val hidden = HashMap<String, Int>()
            try {
                val volumes = roots(context)
                val volume = if (path.isEmpty() || path == LocalLibrary.FOLDER) null else systemVolume(path, volumes)
                mounted = volume?.optBoolean("removable") == true
                var libraryState: JSONObject? = null
                val entries = when {
                    path == LocalLibrary.FOLDER -> libraryEntries(volumes).also { libraryState = it.second }.first
                    path.isEmpty() -> volumes
                    mounted && volume!!.optBoolean("document_only") && path == volume.getString("id") ->
                        documents.tree.root(volume.getString("uuid"), !subtitlesOnly)
                    path.startsWith("content://") -> {
                        check(mounted) { "Storage device unavailable" }
                        documents.tree.directory(path, !subtitlesOnly)
                    }
                    mounted && documents.tree.grants(volume!!.getString("uuid")).isNotEmpty() ->
                        documents.tree.filePath(path, volume.getString("id"), volume.getString("uuid"), !subtitlesOnly)
                    mounted && !allFiles() -> throw AccessDeniedException("storage")
                    else -> folder(path, subtitlesOnly, hidden) { !closed && epoch == browseEpoch.get() }
                }
                if (closed || epoch != browseEpoch.get()) return@execute
                if (!subtitlesOnly && path.isNotEmpty()) CrashTrail.mark("local.list", LocalListingTrail.summary(
                    entries, hidden, allFiles(), mounted, android.os.SystemClock.elapsedRealtime() - started))
                emit(id, JSONObject().put("source", "local").put("state", "ready").put("path", path)
                    .put("freshness", "fresh").put("complete", !subtitlesOnly && path.isNotEmpty())
                    .put("all_files", allFiles()).put("access_kind", if (mounted) "directory" else "all_files")
                    .put("entries", if (subtitlesOnly) SidecarSubtitles.directoryEntries(entries) else entries).put("volumes",volumes)
                    .apply { libraryState?.let { put("library", it) } }.toString())
            } catch (error: Exception) {
                val failure = LocalStorageReadPolicy.failure(error, mounted, allFiles(), path, Build.VERSION.SDK_INT)
                CrashTrail.mark("local.list_failed", "state=${failure.state} error=${error.javaClass.simpleName.take(40)} " +
                    "all_files=${if (allFiles()) 1 else 0} mounted=${if (mounted) 1 else 0} " +
                    "app_folder=${if (LocalStorageReadPolicy.systemProtected(path, Build.VERSION.SDK_INT)) 1 else 0}")
                if (!closed && epoch == browseEpoch.get()) emit(id, JSONObject(state(failure.state, failure.message)).put("path", path)
                    .put("access_kind", if (mounted) "directory" else "all_files").toString())
            }
        }
    }

    /** The library's files as Local files entries, newest first. Stored sizes and times stand in
     *  for a stat of every file; delete and rename check the file itself before they act. */
    private fun libraryEntries(volumes: JSONArray): Pair<JSONArray, JSONObject> {
        val source = library() ?: error("Storage device unavailable")
        val (files, state) = source.listing()
        val canWrite = writable()
        // Scanned paths are real (the scan never follows links), so a prefix test is enough here.
        val removable = (0 until volumes.length()).map { volumes.getJSONObject(it) }.filter { it.optBoolean("removable") }
            .map { it.optString("id").trimEnd('/') + "/" }.filter { it.startsWith("/") }
        val readOnly = removable.filterNot { File(it).canWrite() }
        val result = JSONArray()
        for (file in files.sortedByDescending { it.added }.take(LIBRARY_LIMIT)) {
            val name = file.path.substringAfterLast('/')
            val editable = !(file.path + "/").contains("/Android/") && readOnly.none { file.path.startsWith(it) }
            val uri = Uri.fromFile(File(file.path)).toString()
            result.put(JSONObject().put("id", file.path).put("title", name).put("container", false)
                .put("management_available", editable).put("modified", if (file.modified > 0) file.modified else -1)
                .put("delete_uri", uri).put("uri", uri).put("size", file.size).put("kind", if (file.kind == "book") "book" else MediaKinds.fileNameKind(name))
                .put("added", file.added).put("can_delete", canWrite && editable).put("move_blocked", removable.any { file.path.startsWith(it) })
                .put("library_cover", file.cover)
                .put("can_rename", canWrite && editable && MediaKinds.renameableFileName(name))
                .put("delete_reason", "File deletion permission denied")
                .also { LocalLibraryFacts.fields(source.facts(file.path, file.modified, file.size), it) })
        }
        if (files.size > LIBRARY_LIMIT) state.put("truncated", files.size)
        return result to state
    }

    private fun roots(context: Context): JSONArray = LocalStorageVolumes.roots(context).also { volumes ->
        usb?.roots()?.let { extra -> for (i in 0 until extra.length()) volumes.put(extra.get(i)) }
    }

    /** Opt-in, for internal storage and for drives the system mounted (user decision 2026-12-29). A drive this app reads by itself (UsbStorage) stays read-only. */
    private fun writable(): Boolean = fileManagementEnabled && if (Build.VERSION.SDK_INT >= 30) Environment.isExternalStorageManager()
        else Environment.isExternalStorageLegacy() && host()?.checkSelfPermission(Manifest.permission.WRITE_EXTERNAL_STORAGE) == PackageManager.PERMISSION_GRANTED

    private fun removable(file: File): Boolean {
        val activity = host() ?: error("Storage device unavailable")
        val volumes = LocalStorageVolumes.roots(activity)
        return LocalStorageVolumePolicy.readOnlyPath(file.path, (0 until volumes.length()).map {
            val volume = volumes.getJSONObject(it)
            volume.getString("id") to volume.optBoolean("removable")
        })
    }

    fun subtitleTarget(value: String): SubtitleExport.Target? {
        val uri = Uri.parse(value)
        if (uri.scheme != "file" || !uri.authority.isNullOrEmpty() || uri.query != null || uri.fragment != null) return null
        val file = File(uri.path ?: return null)
        val opened = CopyInput(file, file.length(), file.lastModified())
        fun folder(): File {
            val roots = LocalStorageVolumes.roots(host() ?: throw SubtitleExport.Failure("export_source"))
            if (removable(file)) throw SubtitleExport.Failure("export_read_only")
            val parent = file.parentFile ?: throw SubtitleExport.Failure("export_source")
            if (!writable() || !parent.canWrite()) throw SubtitleExport.Failure("export_denied")
            if (!opened.unchanged() || opened.size < 1) throw SubtitleExport.Failure("export_changed")
            try { MediaDeletePolicy.local(file, fileRoots(roots), forRename = true) }
            catch (_: IllegalArgumentException) { throw SubtitleExport.Failure("export_source") }
            return parent
        }
        return SubtitleExport.Target(file.name, { source, stop, expected -> SubtitleExport.replaceLocal(folder(), source, stop, expected) }) {
            source, stop -> SubtitleExport.writeLocal(folder(), source, stop)
        }
    }

    fun copyInput(request: JSONObject): CopyInput {
        val uri = Uri.parse(request.getString("uri"))
        require(uri.scheme == "file" && uri.authority.isNullOrEmpty() && uri.query == null && uri.fragment == null)
        val roots = LocalStorageVolumes.roots(host() ?: error("Storage unavailable"))
        val file = MediaDeletePolicy.local(File(uri.path ?: ""), fileRoots(roots), forRename = true)
        require(!removable(file) && file.canRead() && file.name == request.getString("title") &&
            !file.name.startsWith('.') && file.name.none(Char::isISOControl))
        val input = CopyInput(file, request.getLong("size"), listedTime(file, request))
        require(input.size > 0 && input.modified > 0 && input.unchanged())
        return input
    }

    private fun listedTime(file: File, request: JSONObject) = MediaDeletePolicy.listedTime(file.lastModified(), request.getLong("modified"))

    fun moveFile(request: JSONObject, authorize: () -> Unit): JSONObject {
        val uri = Uri.parse(request.getString("uri"))
        require(uri.scheme == "file" && uri.authority.isNullOrEmpty() && uri.query == null && uri.fragment == null)
        val roots = fileRoots(LocalStorageVolumes.roots(host() ?: error("Storage device unavailable")))
        val file = MediaDeletePolicy.local(File(uri.path ?: ""), roots, forRename = true)
        check(writable() && !removable(file) && file.canRead()) { "File deletion permission denied" }
        val root = roots.map { it.canonicalFile }.filter { file.toPath().startsWith(it.toPath()) }.maxBy { it.path.length }
        val local = MediaFileMove.Local(root, { from, to -> android.system.Os.rename(from, to) }, { Uri.fromFile(it).toString() })
        val listed = JSONObject(request.toString()).put("modified", listedTime(file, request))
        return MediaFileMove.run(local, file.absolutePath, listed) {
            authorize()
            check(writable()) { "File management is off" }
        }
    }

    fun renameFile(request: JSONObject, prepare: Boolean): JSONObject {
        if (request.getString("uri").startsWith("content://")) return documents.tree.rename(request, prepare)
        val activity = host() ?: error("Storage device unavailable")
        val uri = Uri.parse(request.getString("uri"))
        require(uri.scheme == "file" && uri.authority.isNullOrEmpty())
        val roots = LocalStorageVolumes.roots(activity)
        val file = MediaDeletePolicy.local(File(uri.path ?: ""), fileRoots(roots), forRename = true)
        check(writable() && MediaDeletePolicy.regular(file) && file.parentFile?.canWrite() == true) { "File deletion permission denied" }
        MediaDeletePolicy.unchanged(file.length(), file.lastModified(), request.getLong("size"), listedTime(file, request))
        val parent = file.parentFile!!
        val names = parent.listFiles()?.filter { MediaDeletePolicy.regular(it) && it.canonicalPath == it.absolutePath }?.map { it.name }
            ?: error("File deletion permission denied")
        val bundle = RenameBundle(file.name, request.getString("new_name"), names, request.optBoolean("include_same_name", true))
        check(bundle.moves.none { parent.resolve(it.to).exists() }) { "A file with that name already exists" }
        val expected = HashMap<String, Pair<Long, Long>>()
        val fingerprint = bundle.fingerprint { name ->
            val child = parent.resolve(name)
            check(MediaDeletePolicy.regular(child) && child.canonicalPath == child.absolutePath) { "Folder contains unsupported links" }
            (child.length() to child.lastModified()).also { expected[name] = it }
        }
        val preview = bundle.preview().apply {
            for (i in 0 until length()) getJSONObject(i).apply {
                put("old_uri", Uri.fromFile(parent.resolve(getString("from"))).toString())
                put("new_uri", Uri.fromFile(parent.resolve(getString("to"))).toString())
                put("size", expected.getValue(getString("from")).first)
            }
        }
        if (prepare) return JSONObject().put("preview", true).put("plan", fingerprint).put("moves", preview)
        check(fingerprint == request.optString("plan")) { "Folder changed; check its contents again" }
        return bundle.execute(inspect = { move ->
            fun matches(name: String): Boolean {
                val child = parent.resolve(name)
                return MediaDeletePolicy.regular(child) && (child.length() to child.lastModified()) == expected.getValue(move.from)
            }
            val old = matches(move.from); val new = matches(move.to)
            if (old && !parent.resolve(move.to).exists()) 0 else if (new && !parent.resolve(move.from).exists()) 1 else -1
        }) { from, to ->
            val error = NativeMediaDelete.renameAt(parent.absolutePath.toByteArray(Charsets.UTF_8), from.toByteArray(Charsets.UTF_8), to.toByteArray(Charsets.UTF_8))
            if (error != 0) Log.w("LocalVideoLibrary", "Native rename failed: errno=$error")
            check(error == 0)
        }.put("moves", preview).put("new_uri", Uri.fromFile(parent.resolve(bundle.moves[0].to)).toString()).put("new_title", bundle.moves[0].to)
    }

    fun deleteFile(request: JSONObject, inspect: Boolean, prepare: Boolean = false): JSONObject {
        if (request.getString("uri").startsWith("content://")) return documents.tree.delete(request, inspect, prepare)
        val activity = host() ?: error("Storage device unavailable")
        val uri = Uri.parse(request.getString("uri"))
        require(uri.scheme == "file" && uri.authority.isNullOrEmpty())
        val roots = LocalStorageVolumes.roots(activity)
        val folder = request.optBoolean("folder")
        val file = MediaDeletePolicy.local(File(uri.path ?: ""), fileRoots(roots), folder)
        if (inspect) {
            val exists = try {
                java.nio.file.Files.readAttributes(file.toPath(), java.nio.file.attribute.BasicFileAttributes::class.java, java.nio.file.LinkOption.NOFOLLOW_LINKS)
                true
            } catch (_: java.nio.file.NoSuchFileException) { false }
            return JSONObject().put("exists", exists)
        }
        check(writable() && file.parentFile?.canWrite() == true) { "File deletion permission denied" }
        if (folder) {
            check(file.isDirectory) { "Folder changed; check its contents again" }
            val plan = DeleteTree.local(file)
            if (prepare) return plan.summary()
            plan.verify(request)
            var removed = 0
            for (entry in plan.entries.sortedByDescending { it.path.count { c -> c == '/' } * 2 + if (it.path.isEmpty()) -1 else 0 }) {
                val error = NativeMediaDelete.removeAt(file.absolutePath.toByteArray(Charsets.UTF_8), entry.path.toByteArray(Charsets.UTF_8), entry.folder)
                if (error != 0) {
                    Log.w("LocalVideoLibrary", "Native tree deletion failed: errno=$error")
                    return JSONObject().put("partial", removed > 0).put("state", "uncertain")
                        .put("error", if (removed > 0) "Some contents were deleted; check the folder" else "Delete result needs checking")
                }
                removed++
            }
            return JSONObject().put("deleted", true)
        }
        check(MediaDeletePolicy.regular(file)) { "File changed; refresh the folder" }
        MediaDeletePolicy.unchanged(file.length(), file.lastModified(), request.getLong("size"), listedTime(file, request))
        // unlink refuses directories atomically, even when an external writer replaces the path.
        val errno = NativeMediaDelete.unlink(file.absolutePath.toByteArray(Charsets.UTF_8))
        if (errno != 0) {
            Log.w("LocalVideoLibrary", "Native file deletion failed: errno=$errno")
            error(if (errno == OsConstants.EACCES || errno == OsConstants.EPERM) "File deletion permission denied" else "File deletion failed")
        }
        check(!file.exists()) { "Delete result needs checking" }
        return JSONObject().put("deleted", true)
    }

    private fun fileRoots(roots: JSONArray): List<File> = (0 until roots.length())
        .map { roots.getJSONObject(it).getString("id") }.filterNot { it.startsWith("content://") }.map(::File)

    private fun folder(path: String, subtitlesOnly: Boolean = false, hidden: MutableMap<String, Int>? = null,
        alive: () -> Boolean): JSONArray {
        val directory = File(path)
        // Keep the real I/O failure: File.listFiles() collapses missing, denied and broken mounts to null.
        val children = Files.newDirectoryStream(directory.toPath()).use { entries -> entries.map {
            check(alive()) { "Storage access stopped" }; it.toFile()
        } }
        if (hidden != null && !subtitlesOnly) LocalListingTrail.countHidden(children.filter { !it.isDirectory }.map { it.name }, hidden)
        val result = JSONArray()
        // Android 10 hands a drive's files out for reading only; the system's own folder grant still covers writing.
        val removable = removable(directory)
        val writeGrant = removable && !directory.canWrite()
        val previews = InsvPreflight.hidden(children.map { it.name })
        children.filter { !it.name.startsWith(".") && it.name !in previews && (it.isDirectory || if (subtitlesOnly) SidecarSubtitles.supportedFile(it.name) else MediaKinds.listedFileName(it.name)) }
            .sortedWith(compareBy({ !it.isDirectory }, { it.name.lowercase() }))
            .forEach {
                val editablePath = !(it.absolutePath.replace('\\', '/') + "/").contains("/Android/")
                // Discovery is independent of the opt-in write gate; never request a grant here.
                val managementAvailable = editablePath && directory.canWrite() && it.canonicalPath == it.absolutePath &&
                    (it.isDirectory || MediaDeletePolicy.regular(it))
                val entry = JSONObject().put("id", it.absolutePath).put("title", it.name).put("container", it.isDirectory)
                    .put("management_available", managementAvailable)
                    .put("write_grant_needed", writeGrant && editablePath).put("move_blocked", removable)
                    .put("modified", it.lastModified().takeIf { time -> time > 0 } ?: -1)
                    .put("delete_uri", Uri.fromFile(it).toString()).put("can_delete", writable() && editablePath && directory.canWrite() && it.canonicalPath == it.absolutePath)
                    .put("delete_reason", "File deletion permission denied")
                if (it.isDirectory && BlurayFolderImage.named(it.name)) entry.put("disc_uri", Uri.fromFile(it).toString())
                if (!it.isDirectory) {
                    val kind = MediaKinds.fileNameKind(it.name)
                    entry.put("uri", Uri.fromFile(it).toString()).put("size", it.length()).put("kind", kind)
                        .put("can_delete", writable() && editablePath && directory.canWrite() && MediaDeletePolicy.regular(it) && it.canonicalPath == it.absolutePath)
                        .put("can_rename", writable() && managementAvailable && MediaKinds.renameableFileName(it.name))
                        .put("delete_reason", "File deletion permission denied")
                }
                result.put(entry)
            }
        return result
    }

    private fun state(state: String, error: String) =
        JSONObject().put("source", "local").put("state", state).put("error", error).toString()

    fun close() {
        closed = true
        volumeObservation?.let { runCatching { it.close() } }; volumeObservation = null
        if (observerRegistered) observerContext?.let { runCatching { it.unregisterReceiver(observer) } }
        observerContext = null; observerRegistered = false
        worker.shutdownNow()
    }

    // Android 10 never loads the API 30 callback class.
    private object VolumeObservation {
        fun watch(context: Context, changed: () -> Unit): AutoCloseable? {
            val manager = context.getSystemService(StorageManager::class.java) ?: return null
            val callback = object : StorageManager.StorageVolumeCallback() {
                override fun onStateChanged(volume: StorageVolume) { changed() }
            }
            manager.registerStorageVolumeCallback(context.mainExecutor, callback)
            return AutoCloseable { manager.unregisterStorageVolumeCallback(callback) }
        }
    }

    companion object { const val REQUEST = 0x5661; const val GRANT_REQUEST = 0x5662; const val LIBRARY_LIMIT = 20000 }
}
