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
    private class Scan {
        val cancelled = AtomicBoolean()
        @Volatile var progress = LocalLibraryScanner.Progress("discover", 0, 0, 0, 0, "")
        @Volatile var lastEmit = 0L
    }

    private val lock = Any()
    private var current: LocalLibraryIndex? = null
    private var chosen: List<String>? = null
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
    /** The background pictures' progress while a pass runs, for the folders page. */
    private class Covers(@Volatile var done: Int, val total: Int) {
        @Volatile var kind = ""
        @Volatile var lastEmit = 0L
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
        "home" -> index().home(request).also { makeFrames() }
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
        "local_scan" -> { startScan(); status() }
        "local_cancel" -> { scan.get()?.cancelled?.set(true); status() }
        "local_check" -> check(cancelled)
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
    data class Listed(val path: String, val kind: String, val size: Long, val modified: Long, val added: Long)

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
        index.data.entries.forEach { files.add(Listed(it.path, "video", it.size, it.modified, it.added)) }
        index.data.items.forEach { files.add(Listed(it.path, it.kind, it.size, it.modified, it.added)) }
        val state = JSONObject().put("built", index.data.built).put("locations", locations().size)
        scan.get()?.let { state.put("scan", progress(it)) }
        return files to state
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
        val next = index.data.moved(old, to, size, modified)
        if (next === index.data) return@synchronized
        current = LocalLibraryIndex(next, index.favorites)
        write("index.json", next.json().toString())
    }

    /** A file deleted or renamed inside the app leaves or moves in the library at once. */
    fun fileChanged(old: String, renamed: String?, folder: Boolean = false) {
        if (closed.get()) return
        synchronized(lock) {
            val index = runCatching { index() }.getOrNull() ?: return
            val data = index.data
            if (folder) {
                val inside = { path: String -> path.startsWith("$old/") }
                if (data.entries.none { inside(it.path) } && data.items.none { inside(it.path) }) return
                val next = data.copy(entries = data.entries.filterNot { inside(it.path) }, items = data.items.filterNot { inside(it.path) })
                runCatching { write("index.json", next.json().toString()) }
                current = LocalLibraryIndex(next, index.favorites)
                return
            }
            val entry = data.entries.firstOrNull { it.path == old }
            val item = data.items.firstOrNull { it.path == old }
            if (entry == null && item == null) return
            var items = data.items.filter { it.path != old }
            if (renamed != null) {
                val file = File(renamed)
                val kind = item?.kind ?: "video"
                items = items + LocalItem(renamed, (entry?.location ?: item!!.location), file.lastModified(), file.length(), entry?.added ?: item!!.added, kind)
            }
            val next = data.copy(entries = data.entries.filter { it.path != old }, items = items)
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
        scan.get()?.let { result.put("scan", progress(it)) }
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
    private class CoverJob(val kind: String, val name: String, val missing: String?, val make: (() -> Boolean) -> Boolean)

    private fun coverJobs(app: Context): List<CoverJob> {
        val data = index().data
        val jobs = ArrayList<CoverJob>()
        data.entries.filter { it.poster == null }.forEach { entry ->
            jobs += CoverJob("video", frameFile(app, entry).name, null) { cancelled -> makeFrame(app, entry, cancelled, 60_000) }
        }
        // Then books, songs and pictures, in that order: there are fewest books and most pictures.
        index().items().forEach { item ->
            val id = itemId(item)
            jobs += CoverJob(if (item.kind == "pdf") "book" else item.kind, artFile(app, id, item.modified, item.size).name,
                missingFile(app, id, item.modified, item.size).name) { cancelled -> makeItemArt(app, item, cancelled, 60_000) }
        }
        return jobs
    }

    private fun CoverJob.finished(names: Set<String>) = name in names || (missing != null && missing in names) || name in failedArt

    /** How far the pictures are: made (or found to have none) out of all, and whether they are being made. */
    private fun coverState(app: Context): JSONObject {
        val pass = coverPass
        val (done, total) = if (pass != null) pass.done to pass.total else {
            val names = frames(app).list().orEmpty().toHashSet()
            val jobs = coverJobs(app)
            jobs.count { it.finished(names) } to jobs.size
        }
        return JSONObject().put("state", coverStateName(done, total, stopped(), playing, pass != null)).put("done", done).put("total", total).put("kind", pass?.kind.orEmpty())
    }

    private fun emitCovers(force: Boolean = false) {
        if (closed.get()) return
        val pass = coverPass
        val now = System.currentTimeMillis()
        if (pass != null && !force) { if (now - pass.lastEmit < 1000) return; pass.lastEmit = now }
        val app = context() ?: return
        runCatching { event("local_covers", JSONObject().put("covers", coverState(app))) }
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

    private fun startScan() {
        if (closed.get()) return
        mediaRequire(allFiles(app()), "Media access needed")
        val targets = locations()
        mediaRequire(targets.isNotEmpty(), "Choose a folder")
        val job = Scan()
        if (!scan.compareAndSet(null, job)) return
        try {
            scans.execute { run(job, targets) }
        } catch (error: Exception) { scan.compareAndSet(job, null); throw MediaServerFailure("Server unavailable") }
        event("local_scan", JSONObject().put("scan", progress(job)))
    }

    private fun run(job: Scan, targets: List<String>) {
        val started = System.currentTimeMillis()
        val previous = runCatching { index() }.getOrNull()
        var outcome = "failed"
        var detail = JSONObject()
        try {
            val scanner = LocalLibraryScanner(previous?.data ?: LocalLibraryData.EMPTY,
                cancelled = { job.cancelled.get() || closed.get() },
                pause = { while (playing && !job.cancelled.get() && !closed.get()) Thread.sleep(250) },
                progress = { value ->
                    job.progress = value
                    val now = System.currentTimeMillis()
                    if (now - job.lastEmit >= 500) { job.lastEmit = now; event("local_scan", JSONObject().put("scan", progress(job))) }
                })
            val built = scanner.scan(targets)
            synchronized(lock) {
                if (job.cancelled.get() || closed.get()) throw LocalLibraryScanner.Cancelled()
                write("index.json", built.json().toString())
                val before = previous?.data?.let { old -> old.entries.map { it.path } + old.items.map { it.path } }?.toSet().orEmpty()
                val after = (built.entries.map { it.path } + built.items.map { it.path }).toSet()
                detail = JSONObject().put("added", (after - before).size).put("removed", (before - after).size)
                    .put("videos", built.entries.count { it.category != "extra" }).put("files", built.entries.size + built.items.size)
                current = LocalLibraryIndex(built, previous?.favorites.orEmpty())
            }
            outcome = "done"
        } catch (_: LocalLibraryScanner.Cancelled) { outcome = "cancelled" }
        catch (_: InterruptedException) { outcome = "cancelled" }
        catch (_: Exception) { outcome = "failed" }
        finally {
            scan.compareAndSet(job, null)
            if (PlaybackPrivacy.diagnostics) android.util.Log.i("ThruLocalLibrary",
                "scan $outcome locations=${targets.size} folders=${job.progress.folders} found=${job.progress.found} ms=${System.currentTimeMillis() - started}")
            if (!closed.get()) event("local_scan_end", detail.put("outcome", outcome))
            if (outcome == "done") makeFrames()
        }
    }

    private fun event(state: String, body: JSONObject) {
        emit(0, body.put("source", "medialib").put("server_id", LocalLibraryIndex.SERVER).put("state", state).toString())
    }

    private fun check(cancelled: () -> Boolean): JSONObject {
        val index = index()
        if (index.data.built == 0L) return JSONObject().put("added", 0).put("removed", 0).put("updated", 0).put("unavailable", 0).put("total", 0)
        val known = index.data.locations.map { it.path }.toSet()
        val summary = LocalLibraryChanges.check(index.data, cancelled)
        // A folder chosen since the last update counts as new until it is scanned.
        val fresh = locations().count { it !in known }
        return JSONObject().put("added", summary.added).put("removed", summary.removed).put("updated", summary.updated)
            .put("unavailable", summary.unavailable).put("new_locations", fresh).put("total", summary.total + fresh)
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
            mediaRequire(!missingFile(app, itemId(item), item.modified, item.size).isFile, "Cover unavailable")
            // During playback, or once the user stopped the pictures, nothing is made: the card waits.
            if (playing || stopped()) throw MediaServerFailure("Cover pending")
            if (!makeItemArt(app, item, cancelled, FRAME_WAIT_MS)) {
                mediaRequire(!missingFile(app, itemId(item), item.modified, item.size).isFile, "Cover unavailable")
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
    private fun artFile(app: Context, id: String, modified: Long, size: Long) = File(frames(app), "$id-$modified-$size.jpg")
    /** Marks a song or book found to have no picture, so it is not opened again for one. */
    private fun missingFile(app: Context, id: String, modified: Long, size: Long) = File(frames(app), "$id-$modified-$size.none")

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
        val missing = missingFile(app, id, item.modified, item.size)
        if (!thumbnailLock.tryLock(waitMs, java.util.concurrent.TimeUnit.MILLISECONDS)) return false
        try {
            if (target.isFile) return true
            if (missing.isFile) return false
            val file = File(item.path)
            val bytes = when (item.kind) {
                "image" -> runCatching { thumbnail(item.path, "image", item.size, item.modified, cancelled) }.getOrNull()
                "audio" -> LocalLibraryArt.song(file)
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

    /** Makes the pictures every video without its own poster, and every picture, song and book, still lack, then drops stale ones.
     *  One at a time on the lowest priority, resting as long as each took, so the headset keeps its frame rate; a video
     *  starting stops the one being made and the pass waits until playback ends. The user can stop and continue it. */
    private fun makeFrames() {
        if (closed.get() || stopped() || !framing.compareAndSet(false, true)) return
        try {
            framer.execute {
                var made = 0
                var complete = false
                try {
                    val app = context() ?: return@execute
                    val names = frames(app).list().orEmpty().toHashSet()
                    val jobs = coverJobs(app)
                    val pending = jobs.filter { !it.finished(names) }
                    val pass = Covers(jobs.size - pending.size, jobs.size)
                    coverPass = pass
                    if (pending.isNotEmpty()) emitCovers(force = true)
                    for (job in pending) {
                        pass.kind = job.kind
                        while (true) {
                            if (playing) {
                                emitCovers(force = true)
                                while (playing && !closed.get() && !stopped()) Thread.sleep(500)
                                emitCovers(force = true)
                            }
                            if (closed.get() || scan.get() != null || stopped()) return@execute
                            val started = SystemClock.uptimeMillis()
                            val ok = job.make { closed.get() || playing || stopped() }
                            val spent = SystemClock.uptimeMillis() - started
                            // Stopped part way by playback or the user: the same file again once that ends.
                            if (!ok && (playing || stopped() || closed.get())) continue
                            if (ok) made++ else failedArt += job.name
                            pass.done++
                            emitCovers()
                            Thread.sleep(rest(spent))
                            break
                        }
                    }
                    complete = true
                    val keep = HashSet<String>()
                    jobs.forEach { keep += it.name; it.missing?.let(keep::add) }
                    frames(app).listFiles().orEmpty().filter { it.name !in keep }.forEach { it.delete() }
                    facts.retain((index().data.entries.map { it.path } + index().data.items.map { it.path }).toHashSet())
                } catch (_: InterruptedException) {
                } catch (_: Exception) {
                } finally {
                    facts.save()
                    coverPass = null
                    framing.set(false)
                    emitCovers(force = true)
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
