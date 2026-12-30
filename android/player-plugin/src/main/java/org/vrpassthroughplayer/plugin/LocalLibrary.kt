package org.vrpassthroughplayer.plugin

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.os.Build
import android.os.SystemClock
import android.os.Environment
import org.json.JSONArray
import org.json.JSONObject
import java.io.Closeable
import java.io.File
import java.util.UUID
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicReference

/** The local media library: chosen folders, the built index kept in app-private storage, and the
 *  scan that rebuilds it. Requests arrive through the media-server channel as server "local".
 *  Diagnostics carry counts only, never names or paths. */
internal class LocalLibrary(private val context: () -> Context?, private val emit: (Int, String) -> Unit) : Closeable {
    /** [quiet]: started by [refresh]; it says nothing until it has a new list. */
    private class Scan(val quiet: Boolean) {
        val cancelled = AtomicBoolean()
        @Volatile var progress = LocalLibraryScanner.Progress("discover", 0, 0, 0, 0, "")
        @Volatile var lastEmit = 0L
    }

    private val lock = Any()
    private var current: LocalLibraryIndex? = null
    private var chosen: List<String>? = null
    private val edits = LocalLibraryEdits() // under [lock]
    private val scans = Executors.newSingleThreadExecutor { Thread(it, "LocalLibraryScan").apply { priority = Thread.MIN_PRIORITY } }
    private val scan = AtomicReference<Scan?>()
    private val thumbnails = LocalThumbnailPrefetch(context, deadlineMs = 6000, priority = Thread.MIN_PRIORITY)
    private val thumbnailLock = java.util.concurrent.locks.ReentrantLock(true)
    /** Pictures from the videos themselves are made ahead, one at a time, so showing a page only
     *  reads files: making them while a page waited held every shared server thread (2026-12-04). */
    private val framer = Executors.newSingleThreadExecutor { Thread(it, "LocalLibraryFrames").apply { priority = Thread.MIN_PRIORITY } }
    private val framing = AtomicBoolean()
    private val closed = AtomicBoolean()
    /** Set while a video plays: the scan and the pictures wait so playback keeps the disk and CPU. */
    @Volatile var playing = false
    private val refreshing = AtomicBoolean()
    @Volatile private var refreshed = 0L
    /** The user stopped an update in this run: nothing starts one again but the user. */
    @Volatile private var updatesStopped = false
    /** Missing artwork and failed reads finish a job, but only an actual picture counts as generated. */
    internal class Covers(jobs: List<CoverJob>, names: Set<String>, failed: Set<String>) {
        val total = jobs.size
        val pending = jobs.filterNot { it.name in names || (it.missing != null && it.missing in names) || it.name in failed }
        var done = total - pending.size
            private set
        var generated = jobs.count { it.name in names }
            private set
        @Volatile var kind = ""
        @Volatile var lastEmit = 0L
        private val added = ArrayList<String>()

        @Synchronized fun finish(job: CoverJob, ok: Boolean) {
            done++
            if (ok) {
                generated++
                added.add(job.id)
            }
        }

        @Synchronized fun takeAdded() = JSONArray(added).also { added.clear() }
    }
    @Volatile private var coverPass: Covers? = null
    /** Stopped by the user; kept until they continue, across restarts. */
    @Volatile private var coversStopped: Boolean? = null
    /** Files whose picture could not be made in this run: not tried again until the app restarts. */
    private val failedArt = java.util.concurrent.ConcurrentHashMap.newKeySet<String>()
    /** Each file's size and frame rate, from its picture or its header (LocalLibraryFacts). */
    private val facts = LocalLibraryFacts { context()?.let { File(directory(it), "facts.json") } }.also { LocalLibraryIndex.facts = it }

    private fun app() = context() ?: throw MediaServerFailure("Server unavailable")
    private fun directory(app: Context) = File(app.filesDir, "local-library").apply { mkdirs() }

    fun index(): LocalLibraryIndex = synchronized(lock) {
        current ?: run {
            val folder = directory(app())
            val data = runCatching { LocalLibraryData.from(JSONObject(File(folder, "index.json").readText())) }.getOrNull() ?: LocalLibraryData.EMPTY
            val favorites = runCatching { JSONArray(File(folder, "favorites.json").readText()) }.getOrNull()
                ?.let { list -> (0 until minOf(list.length(), 10000)).map(list::optString).filter { it.matches(Regex("[A-Za-z0-9-]{1,64}")) }.toSet() }.orEmpty()
            LocalLibraryIndex(data, favorites).also { current = it }
        }
    }

    private fun locations(): List<String> = synchronized(lock) {
        chosen ?: run {
            val saved = runCatching { JSONArray(File(directory(app()), "locations.json").readText()) }.getOrNull()
            (saved?.let { list -> (0 until minOf(list.length(), 32)).map(list::optString) } ?: index().data.locations.map { it.path })
                .filter { it.startsWith("/") }.also { chosen = it }
        }
    }

    private fun write(name: String, text: String) {
        val folder = directory(app())
        val temporary = File(folder, "$name.${UUID.randomUUID()}.tmp")
        try {
            temporary.writeText(text)
            mediaRequire(temporary.renameTo(File(folder, name)), "Unable to save the library")
        } finally { temporary.delete() }
    }

    fun request(request: JSONObject, cancelled: () -> Boolean): JSONObject = when (request.optString("action")) {
        "home" -> index().home(request).also { makeFrames(); refresh() }
        "home_latest" -> index().homeLatest()
        "browse" -> index().browse(request)
        "detail" -> JSONObject().put("detail", index().detail(request.getString("scene_id")))
        "candidates" -> index().candidates(request)
        "favorite" -> favorite(request)
        "preview" -> preview(request)
        "cover" -> cover(request, cancelled)
        "local_status" -> status()
        "local_locations" -> setLocations(request)
        "local_folders" -> folders(request)
        "local_scan" -> { updatesStopped = false; startScan(); status() }
        "local_cancel" -> { updatesStopped = true; scan.get()?.cancelled?.set(true); status() }
        "local_forget" -> forget(request.optString("uri"))
        "local_clear" -> clear()
        "local_playing" -> {
            playing = request.optBoolean("playing")
            // A pass that ended while the video played picks up again by itself.
            if (!playing && scan.get() == null) makeFrames()
            JSONObject()
        }
        "local_covers" -> { setCoversStopped(!request.optBoolean("run")); status() }
        else -> throw MediaServerFailure("Invalid server request")
    }

    /** One file of the simple view. */
    data class Listed(val path: String, val kind: String, val size: Long, val modified: Long, val added: Long, val cover: JSONObject?)

    /** Everything the library holds, for the simple view in Local files. The first visit with
     *  all-files access picks the usual folders and starts an update; a library chosen but never
     *  built (or dropped by a format change) starts one too. */
    fun listing(): Pair<List<Listed>, JSONObject> {
        val app = app()
        if (allFiles(app) && !closed.get()) {
            if (!File(directory(app), "locations.json").isFile) {
                val defaults = defaultFolders()
                if (defaults.isNotEmpty()) {
                    synchronized(lock) { write("locations.json", JSONArray(defaults).toString()); chosen = defaults }
                    runCatching { startScan() }
                }
            } else if (index().data.built == 0L && locations().isNotEmpty() && scan.get() == null) runCatching { startScan() }
        }
        val index = index()
        val files = ArrayList<Listed>(index.data.entries.size + index.data.items.size)
        index.data.entries.forEach { files.add(Listed(it.path, "video", it.size, it.modified, it.added, index.primaryImage(it))) }
        index.data.items.forEach {
            val image = when (it.kind) {
                "image", "audio", "book", "pdf" -> index.itemImage(it)
                else -> null
            }
            files.add(Listed(it.path, it.kind, it.size, it.modified, it.added, image))
        }
        val state = JSONObject().put("built", index.data.built).put("locations", locations().size)
        scan.get()?.takeIf { !it.quiet }?.let { state.put("scan", progress(it)) }
        if (!playing && scan.get() == null) makeFrames()
        refresh()
        return files to state
    }

    /** Files deleted or moved outside the app stayed listed until the user updated the library, and
     *  opening one failed. Entering either view now compares the recorded folders
     *  with the disk in the background, and only a difference starts an update, without a word. */
    private fun refresh() {
        val app = context() ?: return
        if (closed.get() || playing || updatesStopped || scan.get() != null || !allFiles(app) || index().data.built == 0L || locations().isEmpty()) return
        val now = SystemClock.elapsedRealtime()
        if (refreshed != 0L && now - refreshed < REFRESH_MS) return
        if (!refreshing.compareAndSet(false, true)) return
        refreshed = now
        try {
            scans.execute {
                try {
                    val stop = { closed.get() || playing || scan.get() != null }
                    val data = index().data
                    val changed = LocalLibraryChanges.check(data, stop).total > 0 ||
                        LocalLibraryScanner.merge(locations()).any { path -> data.locations.none { it.path == path } }
                    // Cut short by playback: the next visit looks again.
                    if (stop()) refreshed = 0L else if (changed) startScan(quiet = true)
                } catch (_: Exception) {
                } finally { refreshing.set(false) }
            }
        } catch (_: Exception) { refreshing.set(false) }
    }

    /** True when a listed file is certainly no longer where it was. Internal storage only: a card or
     *  drive may just be unplugged, and asking a sleeping disk would hold the caller up. */
    fun gone(uri: String): Boolean {
        val path = LocalLibraryIndex.filePath(uri) ?: return false
        val app = context() ?: return false
        @Suppress("DEPRECATION")
        val storage = Environment.getExternalStorageDirectory().absolutePath
        return !closed.get() && path.startsWith("$storage/") && allFiles(app) && missing(path)
    }

    /** Takes a file the user just found gone off the library. */
    private fun forget(uri: String): JSONObject {
        val removed = gone(uri)
        if (removed) fileChanged(LocalLibraryIndex.filePath(uri)!!, null)
        return JSONObject().put("uri", uri).put("removed", removed)
    }

    /** The usual media folders of internal storage that exist. */
    private fun defaultFolders(): List<String> {
        @Suppress("DEPRECATION")
        val root = Environment.getExternalStorageDirectory()
        return DEFAULT_FOLDERS.map { File(root, it) }.filter { it.isDirectory }.map { it.absolutePath }
    }

    fun fileMoved(old: String, to: String?, size: Long, modified: Long) = synchronized(lock) {
        if (closed.get()) return@synchronized
        val index = index()
        val next = edits.apply(index.data) { it.moved(old, to, size, to?.let { path -> LocalLibraryScanner.recorded(File(path)) } ?: modified) }
        if (next === index.data) return@synchronized
        current = LocalLibraryIndex(next, index.favorites)
        write("index.json", next.json().toString())
    }

    /** A file deleted or renamed inside the app leaves or moves in the library at once. */
    fun fileChanged(old: String, renamed: String?, folder: Boolean = false) {
        if (closed.get()) return
        synchronized(lock) {
            val index = runCatching { index() }.getOrNull() ?: return
            val file = renamed?.let(::File)
            val size = file?.length() ?: 0; val modified = file?.let(LocalLibraryScanner::recorded) ?: 0
            val next = edits.apply(index.data) { it.changed(old, renamed, size, modified, folder) }
            if (next === index.data) return
            runCatching { write("index.json", next.json().toString()) }
            current = LocalLibraryIndex(next, index.favorites)
        }
    }

    private fun allFiles(app: Context): Boolean = LocalStoragePermissions.allFiles(Build.VERSION.SDK_INT,
        Build.VERSION.SDK_INT >= 30 && Environment.isExternalStorageManager(),
        Build.VERSION.SDK_INT < 30 && Environment.isExternalStorageLegacy(),
        app.checkSelfPermission(Manifest.permission.READ_EXTERNAL_STORAGE) == PackageManager.PERMISSION_GRANTED)

    fun status(): JSONObject {
        val app = app()
        val index = index()
        val result = JSONObject().put("local", index.status()).put("all_files", allFiles(app))
            .put("chosen", JSONArray(locations().map { path ->
                val recorded = index.data.locations.firstOrNull { it.path == path }
                JSONObject().put("path", path).put("name", path.substringAfterLast('/').ifEmpty { path })
                    .put("state", recorded?.state ?: "pending").put("scanned", recorded?.scanned ?: 0)
                    .put("videos", index.data.entries.count { it.location == path && it.category != "extra" })
                    .put("files", index.data.entries.count { it.location == path } + index.data.items.count { it.location == path })
            }))
        scan.get()?.takeIf { !it.quiet }?.let { result.put("scan", progress(it)) }
        result.put("covers", coverState(app))
        // Opening the folders page finishes pictures an earlier pass left, unless the user stopped them.
        if (!playing && scan.get() == null) makeFrames()
        return result
    }

    private fun stopped(): Boolean = coversStopped ?: runCatching {
        JSONObject(File(directory(app()), "covers.json").readText()).optBoolean("stopped")
    }.getOrDefault(false).also { coversStopped = it }

    private fun setCoversStopped(value: Boolean) {
        synchronized(lock) {
            write("covers.json", JSONObject().put("stopped", value).toString())
            coversStopped = value
        }
        if (value) emitCovers(force = true) else makeFrames()
    }

    /** One picture to make: a video's frame, or a picture's, song's or book's small picture. */
    internal class CoverJob(val id: String, val kind: String, val name: String, val missing: String?, val make: (() -> Boolean) -> Boolean)

    private fun coverJobs(app: Context, library: LocalLibraryIndex): List<CoverJob> {
        val jobs = ArrayList<CoverJob>()
        library.data.entries.filter { it.poster == null }.forEach { entry ->
            jobs += CoverJob(entry.id, "video", artName(entry.id, entry.modified, entry.size), null) { cancelled -> makeFrame(app, entry, cancelled, 60_000) }
        }
        // Then books, songs and pictures, in that order: there are fewest books and most pictures.
        library.items().forEach { item ->
            val id = itemId(item)
            jobs += CoverJob(id, if (item.kind == "pdf") "book" else item.kind, artName(id, item.modified, item.size),
                missingName(item)) { cancelled -> makeItemArt(app, item, cancelled, 60_000) }
        }
        return jobs
    }

    private fun countCovers(app: Context, jobs: List<CoverJob>) = Covers(jobs, frames(app).list().orEmpty().toHashSet(), failedArt)

    /** How far the pictures are: made (or found to have none) out of all, and whether they are being made. */
    private fun coverState(app: Context): JSONObject {
        val pass = coverPass
        val counts = pass ?: countCovers(app, coverJobs(app, index()))
        return synchronized(counts) {
            JSONObject().put("state", coverStateName(counts.done, counts.total, stopped(), playing, pass != null))
                .put("done", counts.done).put("total", counts.total).put("generated", counts.generated).put("kind", counts.kind)
        }
    }

    private fun emitCovers(force: Boolean = false) {
        if (closed.get()) return
        val pass = coverPass
        val now = System.currentTimeMillis()
        if (pass != null && !force) { if (now - pass.lastEmit < 1000) return; pass.lastEmit = now }
        val app = context() ?: return
        runCatching {
            val body = JSONObject().put("covers", coverState(app))
            // Only the progress event consumes the batch. Opening Settings must not steal it.
            if (pass != null) body.put("added", pass.takeAdded())
            event("local_covers", body)
        }
    }

    private fun progress(job: Scan) = JSONObject().put("phase", job.progress.phase).put("folders", job.progress.folders)
        .put("found", job.progress.found).put("organized", job.progress.organized).put("total", job.progress.total)
        .put("path", job.progress.path.take(256))

    private fun setLocations(request: JSONObject): JSONObject {
        val list = request.optJSONArray("paths") ?: throw MediaServerFailure("Invalid server request")
        mediaRequire(list.length() <= 32, "Too many folders")
        val paths = (0 until list.length()).map { list.getString(it).trimEnd('/') }.distinct()
        val app = app()
        val roots = roots(app)
        for (path in paths) mediaRequire(path.startsWith("/") && path.length <= 4096 && "/../" !in "$path/" &&
            roots.any { path == it || path.startsWith("$it/") } && File(path).isDirectory, "Folder unavailable")
        synchronized(lock) {
            write("locations.json", JSONArray(paths).toString())
            chosen = paths
        }
        return status()
    }

    /** Readable storage roots; a scan position must lie inside one. */
    private fun roots(app: Context): List<String> {
        val volumes = LocalStorageVolumes.roots(app)
        val result = (0 until volumes.length()).mapNotNull { volumes.optJSONObject(it) }
            .filter { !it.optBoolean("document_only") && it.optString("id").startsWith("/") }.map { it.optString("id").trimEnd('/') }
        @Suppress("DEPRECATION")
        return (result + Environment.getExternalStorageDirectory().absolutePath).distinct()
    }

    /** Sub-folders of a folder for choosing scan positions; with no path, the storage roots. */
    private fun folders(request: JSONObject): JSONObject {
        val app = app()
        val path = request.optString("path").trimEnd('/')
        val roots = roots(app)
        if (path.isEmpty()) {
            val volumes = LocalStorageVolumes.roots(app)
            val titles = (0 until volumes.length()).mapNotNull { volumes.optJSONObject(it) }.associate { it.optString("id").trimEnd('/') to it.optString("title") }
            return JSONObject().put("path", "").put("folders", JSONArray(roots.map { JSONObject().put("path", it).put("name", titles[it].orEmpty().ifEmpty { it.substringAfterLast('/') }) }))
                .put("all_files", allFiles(app))
        }
        mediaRequire(roots.any { path == it || path.startsWith("$it/") } && "/../" !in "$path/", "Folder unavailable")
        val names = File(path).listFiles().orEmpty().filter { it.isDirectory && !it.name.startsWith(".") && !LocalLibraryScanner.skipped(it.name) &&
            !(path.endsWith("/Android") && it.name in setOf("data", "obb")) }
            .map { it.name }.sortedBy { LocalLibraryNames.sortKey(it) }.take(1000)
        return JSONObject().put("path", path).put("parent", if (roots.contains(path)) "" else path.substringBeforeLast('/'))
            .put("folders", JSONArray(names.map { JSONObject().put("path", "$path/$it").put("name", it) })).put("all_files", allFiles(app))
    }

    private fun startScan(quiet: Boolean = false) {
        if (closed.get()) return
        mediaRequire(allFiles(app()), "Media access needed")
        val targets = locations()
        mediaRequire(targets.isNotEmpty(), "Choose a folder")
        val job = Scan(quiet)
        while (!scan.compareAndSet(null, job)) {
            val running = scan.get() ?: continue
            // Asked for by the user while a quiet one runs: that one gives way to an update that shows.
            if (quiet || !running.quiet) return
            if (scan.compareAndSet(running, job)) { running.cancelled.set(true); break }
        }
        try {
            scans.execute { run(job, targets) }
        } catch (error: Exception) { scan.compareAndSet(job, null); throw MediaServerFailure("Server unavailable") }
    }

    private fun run(job: Scan, targets: List<String>) {
        val started = System.currentTimeMillis()
        val previous = synchronized(lock) { edits.begin(); runCatching { index() }.getOrNull() }
        var outcome = "failed"
        var detail = JSONObject()
        var hidden = 0; var unreadable = 0
        try {
            // Keep start, progress and completion ordered even for a very small library.
            if (!job.quiet) event("local_scan", JSONObject().put("scan", progress(job)))
            val scanner = LocalLibraryScanner(previous?.data ?: LocalLibraryData.EMPTY,
                cancelled = { job.cancelled.get() || closed.get() },
                pause = { while (playing && !job.cancelled.get() && !closed.get()) Thread.sleep(250) },
                progress = { value ->
                    val changedPhase = value.phase != job.progress.phase
                    job.progress = value
                    val now = System.currentTimeMillis()
                    val organized = value.phase == "organize" && value.total > 0 && value.organized == value.total
                    if (!job.quiet && (changedPhase || organized || now - job.lastEmit >= 500)) {
                        job.lastEmit = now
                        event("local_scan", JSONObject().put("scan", progress(job)))
                    }
                })
            val scanned = scanner.scan(targets)
            hidden = scanner.hidden; unreadable = scanner.unreadable
            synchronized(lock) {
                if (job.cancelled.get() || closed.get()) throw LocalLibraryScanner.Cancelled()
                val now = index()
                val next = now.rebuilt(scanned, edits)
                val built = next.data
                write("index.json", built.json().toString())
                val before = (now.data.entries.map { it.path } + now.data.items.map { it.path }).toSet()
                val after = (built.entries.map { it.path } + built.items.map { it.path }).toSet()
                detail = JSONObject().put("added", (after - before).size).put("removed", (before - after).size)
                    .put("unavailable", built.locations.count { it.state != "ok" })
                    .put("videos", built.entries.count { it.category != "extra" }).put("files", built.entries.size + built.items.size)
                current = next
            }
            outcome = "done"
        } catch (_: LocalLibraryScanner.Cancelled) { outcome = "cancelled" }
        catch (_: InterruptedException) { outcome = "cancelled" }
        catch (_: Exception) { outcome = "failed" }
        finally {
            synchronized(lock) { edits.end() }
            // Counted from the end: the list read again after a long update must not start the next one.
            refreshed = SystemClock.elapsedRealtime()
            scan.compareAndSet(job, null)
            if (PlaybackPrivacy.diagnostics) android.util.Log.i("ThruLocalLibrary",
                "scan $outcome quiet=${job.quiet} locations=${targets.size} folders=${job.progress.folders} found=${job.progress.found} hidden=$hidden unreadable=$unreadable ms=${System.currentTimeMillis() - started}")
            if (!closed.get() && (!job.quiet || outcome == "done")) event("local_scan_end", detail.put("outcome", outcome).put("quiet", job.quiet))
            if (outcome == "done") makeFrames()
        }
    }

    private fun event(state: String, body: JSONObject) {
        emit(0, body.put("source", "medialib").put("server_id", LocalLibraryIndex.SERVER).put("state", state).toString())
    }

    private fun clear(): JSONObject {
        scan.get()?.cancelled?.set(true)
        synchronized(lock) {
            val folder = directory(app())
            File(folder, "index.json").delete(); File(folder, "favorites.json").delete()
            current = LocalLibraryIndex(LocalLibraryData.EMPTY)
        }
        File(app().cacheDir, MediaServerPosterCache.DIRECTORY + "/" + LocalLibraryIndex.SERVER).deleteRecursively()
        if (!framing.get()) frames(app()).deleteRecursively()
        facts.clear()
        return status()
    }

    private fun favorite(request: JSONObject): JSONObject {
        val id = request.getString("scene_id")
        val selected = request.optBoolean("favorite", true)
        synchronized(lock) {
            val next = index().withFavorite(id, selected)
            write("favorites.json", JSONArray(next.favorites.toList()).toString())
            current = next
        }
        return JSONObject().put("scene_id", id).put("favorite", selected)
    }

    private fun preview(request: JSONObject): JSONObject {
        val path = LocalLibraryIndex.filePath(request.optString("uri")) ?: request.optString("scene_id").let { id ->
            index().entry(id)?.path
        } ?: return MediaServerPreview.unavailable()
        val video = File(path)
        if (!video.isFile) return MediaServerPreview.unavailable()
        return LocalLibraryPreview.preview(video, request.optLong("position_ms"))
    }

    private fun cover(request: JSONObject, cancelled: () -> Boolean): JSONObject {
        val app = app()
        val id = request.getString("scene_id")
        mediaRequire(id.matches(Regex("[A-Za-z0-9-]{1,64}")), "Invalid server request")
        val type = request.optString("image_type", "Primary")
        mediaRequire(type in setOf("Primary", "Thumb", "Backdrop"), "Cover unavailable")
        val width = request.optInt("max_width", 512).coerceIn(64, 1024)
        val index = index()
        index.item(id)?.let { item ->
            // Pictures, songs and books: a small picture made ahead, the same for every size.
            mediaRequire(type == "Primary", "Cover unavailable")
            val made = artFile(app, itemId(item), item.modified, item.size)
            if (made.isFile) return JSONObject().put("scene_id", id).put("path", made.absolutePath)
            if (request.optBoolean("existing_only")) return JSONObject().put("waiting", true)
            mediaRequire(!missingFile(app, item).isFile, "Cover unavailable")
            // During playback, or once the user stopped the pictures, nothing is made: the card waits.
            if (playing || stopped()) throw MediaServerFailure("Cover pending")
            if (!makeItemArt(app, item, cancelled, FRAME_WAIT_MS)) {
                mediaRequire(!missingFile(app, item).isFile, "Cover unavailable")
                makeFrames()
                throw MediaServerFailure(if (framing.get()) "Cover pending" else "Cover unavailable")
            }
            return JSONObject().put("scene_id", id).put("path", made.absolutePath)
        }
        val stamp = index.imageFile(id, type)
        val entry = index.entry(id)
        mediaRequire(stamp != null || (type == "Primary" && entry != null), "Cover unavailable")
        val tag = stamp?.tag ?: "frame-${entry!!.modified}-${entry.size}"
        val variant = java.security.MessageDigest.getInstance("SHA-256").digest("$type/$tag/$width/${stamp?.path.orEmpty()}".toByteArray())
            .take(12).joinToString("") { "%02x".format(it) }
        val result = JSONObject().put("scene_id", id)
        if (stamp == null) {
            // A 320×180 picture from the video, made ahead; any size asked for uses the same one.
            val made = frameFile(app, entry!!)
            // Browsing the flat list must never open videos or compete with the background pass.
            if (!made.isFile && request.optBoolean("existing_only")) return result.put("waiting", true)
            if (!made.isFile && (playing || stopped())) throw MediaServerFailure("Cover pending")
            if (!made.isFile && !makeFrame(app, entry, cancelled, FRAME_WAIT_MS)) {
                makeFrames()
                // Not ready yet: the page asks again a little later instead of giving up on it.
                throw MediaServerFailure(if (framing.get()) "Cover pending" else "Cover unavailable")
            }
            return result.put("path", made.absolutePath)
        }
        val folder = File(app.cacheDir, MediaServerPosterCache.DIRECTORY + "/" + LocalLibraryIndex.SERVER).apply { mkdirs() }
        val file = File(folder, "$id-$variant.jpg")
        if (!file.isFile) {
            val temporary = File(folder, "$id.${UUID.randomUUID()}.tmp")
            try {
                val bitmap = decode(File(stamp.path), width)
                try { temporary.outputStream().use { bitmap.compress(Bitmap.CompressFormat.JPEG, 85, it) } } finally { bitmap.recycle() }
                mediaRequire(!cancelled(), "Request cancelled")
                synchronized(MediaServerStore) {
                    mediaRequire(temporary.renameTo(file), "Cover unavailable")
                    MediaServerPosterCache.prune(app.cacheDir, file)
                }
            } finally { temporary.delete() }
        }
        return result.put("path", file.absolutePath)
    }

    private fun decode(file: File, maxSize: Int): Bitmap {
        mediaRequire(file.isFile && file.length() in 1..48L * 1024 * 1024, "Cover unavailable")
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFile(file.path, bounds)
        mediaRequire(bounds.outWidth in 1..32768 && bounds.outHeight in 1..32768 && bounds.outWidth.toLong() * bounds.outHeight <= 100_000_000, "Cover unavailable")
        var sample = 1
        while (maxOf(bounds.outWidth, bounds.outHeight) / sample > maxSize * 2) sample *= 2
        val bitmap = BitmapFactory.decodeFile(file.path, BitmapFactory.Options().apply { inSampleSize = sample }) ?: throw MediaServerFailure("Cover unavailable")
        val scale = maxSize.toFloat() / maxOf(bitmap.width, bitmap.height)
        if (scale >= 1f) return bitmap
        val scaled = Bitmap.createScaledBitmap(bitmap, maxOf(1, (bitmap.width * scale).toInt()), maxOf(1, (bitmap.height * scale).toInt()), true)
        if (scaled !== bitmap) bitmap.recycle()
        return scaled
    }

    private fun frames(app: Context) = File(directory(app), "frames").apply { mkdirs() }
    private fun frameFile(app: Context, entry: LocalEntry) = artFile(app, entry.id, entry.modified, entry.size)
    private fun artName(id: String, modified: Long, size: Long, extension: String = "jpg") = "$id-$modified-$size.$extension"
    private fun artFile(app: Context, id: String, modified: Long, size: Long) = File(frames(app), artName(id, modified, size))
    /** Marks a song or book found to have no picture, so it is not opened again for one. */
    private fun missingFile(app: Context, item: LocalItem) = File(frames(app), missingName(item))
    /** Comics were marked before their covers could be read (2026-12-29). That mark is not theirs any more. */
    private fun missingName(item: LocalItem) = artName(itemId(item), item.modified, item.size, if (LocalLibraryFiles.comic(item.basename)) "nocover" else "none")

    /** Makes one video's picture unless it exists. Waits at most [waitMs] for the reader, which
     *  takes one video at a time; a page asking first goes ahead of the background pass. */
    private fun makeFrame(app: Context, entry: LocalEntry, cancelled: () -> Boolean, waitMs: Long): Boolean {
        val target = frameFile(app, entry)
        if (!thumbnailLock.tryLock(waitMs, java.util.concurrent.TimeUnit.MILLISECONDS)) return false
        try {
            if (target.isFile) return true
            val bytes = runCatching { thumbnail(entry.path, "video", entry.size, entry.modified, cancelled) }.getOrNull()?.takeIf { it.isNotEmpty() } ?: return false
            return store(target, bytes)
        } finally { thumbnailLock.unlock() }
    }

    private fun store(target: File, bytes: ByteArray): Boolean {
        val temporary = File(target.parentFile, "${target.nameWithoutExtension}.${UUID.randomUUID()}.tmp")
        try { temporary.writeBytes(bytes); return temporary.renameTo(target) } finally { temporary.delete() }
    }

    /** Makes a picture's, song's or book's small picture unless it exists; a song or book without
     *  one is marked so. Shares the reader lock and its wait with the video pictures. */
    private fun makeItemArt(app: Context, item: LocalItem, cancelled: () -> Boolean, waitMs: Long): Boolean {
        val id = itemId(item)
        val target = artFile(app, id, item.modified, item.size)
        val missing = missingFile(app, item)
        if (!thumbnailLock.tryLock(waitMs, java.util.concurrent.TimeUnit.MILLISECONDS)) return false
        try {
            if (target.isFile) return true
            if (missing.isFile) return false
            val file = File(item.path)
            val bytes = when {
                item.kind == "image" -> runCatching { thumbnail(item.path, "image", item.size, item.modified, cancelled) }.getOrNull()
                item.kind == "audio" -> LocalLibraryArt.song(file)
                // Not marked when nobody could say: the comic is asked for again in the next run.
                LocalLibraryFiles.comic(item.basename) -> try { comicArt(app, file) } catch (_: Exception) { return false }
                else -> if (LocalLibraryArt.bookHasArt(item.basename)) LocalLibraryArt.book(file) else null
            }?.takeIf { it.isNotEmpty() }
            if (bytes == null) {
                // A picture the reader could not read this time may work later; songs and books do not change.
                if (item.kind != "image" && file.isFile && !cancelled()) runCatching { missing.createNewFile() }
                return false
            }
            return store(target, bytes)
        } finally { thumbnailLock.unlock() }
    }

    private fun comicArt(app: Context, file: File): ByteArray? {
        OpenListBackend.start(app)
        return LocalComicCover.page(file, File(app.cacheDir, "comic-covers")) { OpenListBackend.request("POST", "/comic-cover", it) }
            ?.let(LocalLibraryArt::picture)
    }

    /** Makes the pictures every video without its own poster, and every picture, song and book, still lack, then drops stale ones.
     *  One at a time on the lowest priority, resting as long as each took, so the headset keeps its frame rate; a video
     *  starting stops the one being made and the pass waits until playback ends. The user can stop and continue it. */
    private fun makeFrames() {
        if (closed.get() || stopped() || !framing.compareAndSet(false, true)) return
        try {
            framer.execute {
                var made = 0
                var complete = false
                var source: LocalLibraryData? = null
                try {
                    val app = context() ?: return@execute
                    val library = index()
                    source = library.data
                    val jobs = coverJobs(app, library)
                    val pass = countCovers(app, jobs)
                    coverPass = pass
                    if (pass.pending.isNotEmpty()) emitCovers(force = true)
                    for (job in pass.pending) {
                        pass.kind = job.kind
                        while (true) {
                            if (playing) {
                                emitCovers(force = true)
                                while (playing && !closed.get() && !stopped()) Thread.sleep(500)
                                emitCovers(force = true)
                            }
                            if (closed.get() || scan.get() != null || stopped() || index().data !== source) return@execute
                            val started = SystemClock.uptimeMillis()
                            val ok = job.make { closed.get() || playing || stopped() }
                            val spent = SystemClock.uptimeMillis() - started
                            // Stopped part way by playback or the user: the same file again once that ends.
                            if (!ok && (playing || stopped() || closed.get())) continue
                            if (ok) made++ else failedArt += job.name
                            pass.finish(job, ok)
                            emitCovers()
                            Thread.sleep(rest(spent))
                            break
                        }
                    }
                    if (closed.get() || scan.get() != null || index().data !== source) return@execute
                    complete = true
                    val keep = HashSet<String>()
                    jobs.forEach { keep += it.name; it.missing?.let(keep::add) }
                    frames(app).listFiles().orEmpty().filter { it.name !in keep }.forEach { it.delete() }
                    facts.retain((library.data.entries.map { it.path } + library.data.items.map { it.path }).toHashSet())
                } catch (_: InterruptedException) {
                } catch (_: Exception) {
                } finally {
                    facts.save()
                    coverPass = null
                    framing.set(false)
                    emitCovers(force = true)
                    // A short scan can finish while an old frame is decoding. Its makeFrames()
                    // then saw a busy worker, so pick up the replacement index here.
                    if (!closed.get() && source != null && scan.get() == null && index().data !== source) makeFrames()
                    if (PlaybackPrivacy.diagnostics) android.util.Log.i("ThruLocalLibrary", "frames made=$made complete=$complete")
                }
            }
        } catch (_: Exception) { framing.set(false) }
    }

    /** The recorded size and frame rate of a library file, or null. */
    fun facts(path: String, modified: Long, size: Long): JSONObject? = facts.lookup(path, modified, size)

    /** A small picture of a video or photo, through the same reader folder browsing uses. */
    private fun thumbnail(path: String, kind: String, size: Long, modified: Long, cancelled: () -> Boolean): ByteArray {
        val id = thumbnails.request(JSONObject().put("uri", LocalLibraryIndex.fileUri(path)).put("kind", kind).put("size", size).toString())
        mediaRequire(id > 0, "Cover unavailable")
        val deadline = System.currentTimeMillis() + 8000
        try {
            while (true) {
                if (cancelled() || closed.get()) { thumbnails.cancel(id); throw MediaServerFailure("Request cancelled") }
                val status = JSONObject(thumbnails.state(id))
                val state = status.optString("state")
                if (state == "ready") {
                    facts.remember(path, modified, size, status.optJSONObject("facts"))
                    return thumbnails.take(id).takeIf { it.isNotEmpty() } ?: throw MediaServerFailure("Cover unavailable")
                }
                if (state !in setOf("queued", "reading") || System.currentTimeMillis() > deadline) {
                    thumbnails.abandon(id); throw MediaServerFailure("Cover unavailable")
                }
                Thread.sleep(40)
            }
        } catch (error: InterruptedException) { thumbnails.abandon(id); throw MediaServerFailure("Request cancelled") }
    }

    override fun close() {
        if (!closed.compareAndSet(false, true)) return
        scan.get()?.cancelled?.set(true)
        scans.shutdownNow()
        framer.shutdownNow()
        thumbnails.close()
    }

    companion object {
        /** Opened from Local files; the listing comes from the library, not a folder. */
        const val FOLDER = "library://all"
        /** How long a page waits for a picture the background pass has not made yet. */
        const val FRAME_WAIT_MS = 2500L
        /** Entering the library again within this time does not look at the disk again. */
        const val REFRESH_MS = 60_000L
        /** Certainly not there: a file that cannot be looked at is not missing. */
        fun missing(path: String) = java.nio.file.Files.notExists(File(path).toPath(), java.nio.file.LinkOption.NOFOLLOW_LINKS)
        /** Rest after each background picture, as long as it took within these bounds: half the time at most. */
        const val REST_MIN_MS = 150L
        const val REST_MAX_MS = 3000L
        fun rest(spentMs: Long) = spentMs.coerceIn(REST_MIN_MS, REST_MAX_MS)

        /** What the folders page says about the pictures: all made, stopped by the user, waiting for
         *  playback to end, about to start, or being made. */
        fun coverStateName(done: Int, total: Int, stopped: Boolean, playing: Boolean, running: Boolean) = when {
            done >= total -> "done"
            stopped -> "stopped"
            playing -> "paused"
            !running -> "waiting"
            else -> "running"
        }
        val DEFAULT_FOLDERS = listOf("Movies", "Music", "Download", "Pictures", "DCIM", "Documents")
    }
}
