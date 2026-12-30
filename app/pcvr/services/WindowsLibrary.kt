package org.vrpassthroughplayer.plugin

import org.json.JSONArray
import org.json.JSONObject
import java.io.Closeable
import java.io.File
import java.util.Base64
import java.util.UUID

internal fun libraryFile(path: String) = File(if (path.endsWith(":")) "$path/" else path)
internal fun libraryFile(parent: File, name: String) = File(parent, name)
internal fun libraryFile(parent: String, name: String) = File(libraryFile(parent), name)

/** The desktop lists' own names for file types, and folders that never hold the user's media. */
internal object LibraryKinds {
    @Volatile private var kinds = emptyMap<String, String>()
    @Volatile private var own = emptyList<String>()

    fun set(types: JSONObject, folders: JSONArray) {
        kinds = types.keys().asSequence().associateWith(types::getString)
        own = (0 until folders.length()).map { folders.getString(it).trimEnd('/').lowercase() }.filter { it.length > 3 }
    }
    private fun kind(name: String) = kinds[name.substringAfterLast('.', "").lowercase()]
    fun supportedFileName(name: String) = kind(name) != null
    fun fileNameKind(name: String) = kind(name).orEmpty()
    fun excluded(path: String) = path.lowercase().let { it in own }
}

/** The media-server view of the local library. Which folders it covers and when they are read again
 *  is up to the desktop index (local_index.gd). This keeps what the headset's recogniser makes of
 *  them: films, series, NFO details and artwork. Requests come one at a time. */
internal class WindowsLibrary : Closeable {
    private class Job(val roots: List<String>, val chosen: List<String>, val stamp: Long) {
        @Volatile var cancelled = false
        @Volatile var found = 0
        @Volatile var failed = false
        lateinit var thread: Thread
    }

    private val lock = Any()
    private var folder = File("")
    private var index: LocalLibraryIndex? = null
    /** What was chosen when the folders were last read, null after a start. Times count whole seconds. */
    private var covered: List<String>? = null
    private var stamp = 0L
    private var job: Job? = null
    private val edits = LocalLibraryEdits()

    fun dispatch(q: JSONObject): JSONObject {
        q.optJSONObject("kinds")?.let { LibraryKinds.set(it, q.getJSONArray("own")) }
        val place = File(q.getString("folder"))
        synchronized(lock) {
            if (index == null || place != folder) {
                folder = place
                load()
            }
        }
        return when (q.getString("action")) {
            "sync" -> sync(q)
            "edit" -> edit(q)
            "clear" -> clear()
            "query" -> answer(q.getJSONObject("query"))
            else -> throw MediaServerFailure("Invalid server request")
        }
    }

    private fun load() {
        val saved = runCatching { JSONObject(File(folder, "index.json").readText()) }.getOrNull()
        val stars = runCatching { JSONArray(File(folder, "favorites.json").readText()) }.getOrNull()
        index = LocalLibraryIndex(saved?.optJSONObject("library")?.let { runCatching { LocalLibraryData.from(it) }.getOrNull() } ?: LocalLibraryData.EMPTY,
            stars?.let { list -> (0 until minOf(list.length(), 10000)).map(list::optString).toSet() }.orEmpty())
        stamp = if (index!!.data.built > 0) saved!!.optLong("stamp") else 0
    }

    private fun write(name: String, text: String) {
        folder.mkdirs()
        val temporary = File(folder, "$name.${UUID.randomUUID()}.tmp")
        try {
            temporary.writeText(text)
            java.nio.file.Files.move(temporary.toPath(), File(folder, name).toPath(), java.nio.file.StandardCopyOption.REPLACE_EXISTING)
        } finally { temporary.delete() }
    }

    private fun save() = write("index.json", JSONObject().put("stamp", stamp).put("library", index!!.data.json()).toString())

    /** Asked again until it says ready. Usable: what is known about these folders can be shown meanwhile. */
    private fun sync(q: JSONObject): JSONObject = synchronized(lock) {
        val list = q.getJSONArray("roots")
        // The scanner also wants a folder chosen below another chosen one: a .nomedia between them must not hide it.
        val chosen = (0 until list.length()).map(list::getString)
        val roots = LocalLibraryScanner.merge(chosen)
        val wanted = q.getLong("stamp")
        val usable = index!!.data.built > 0 && index!!.data.locations.map { it.path } == roots
        val running = job
        if (running != null && !running.thread.isAlive) job = null
        if (running != null && running.roots == roots) {
            if (running.thread.isAlive) return JSONObject().put("ready", false).put("usable", usable).put("found", running.found)
            if (running.stamp == wanted && running.failed) throw MediaServerFailure("Library update failed")
        }
        // Read after the index was built: it holds at least as much.
        if (index!!.data.version == LocalLibraryData.VERSION && stamp >= wanted && usable && (covered ?: chosen) == chosen) return JSONObject().put("ready", true)
        running?.cancelled = true
        val next = Job(roots, chosen, wanted)
        next.thread = Thread({ scan(next) }, "LocalLibraryScan").apply { isDaemon = true; priority = Thread.MIN_PRIORITY }
        job = next
        edits.begin()
        next.thread.start()
        JSONObject().put("ready", false).put("usable", usable).put("found", 0)
    }

    private fun scan(own: Job) {
        try {
            val before = synchronized(lock) { index!!.data }
            val built = LocalLibraryScanner(before, cancelled = { own.cancelled }, progress = { own.found = it.found }).scan(own.chosen)
            synchronized(lock) {
                if (own.cancelled || job !== own) return
                index = index!!.rebuilt(built, edits)
                stamp = own.stamp
                covered = own.chosen
                edits.end()
                save()
            }
        } catch (_: LocalLibraryScanner.Cancelled) {
        } catch (_: Exception) { own.failed = true }
    }

    /** Files deleted or renamed by the player. A renamed film may be another one now: the next page starts reading the folders again. */
    private fun edit(q: JSONObject): JSONObject = synchronized(lock) {
        val moves = q.getJSONArray("moves")
        var data = index!!.data
        val known = stamp
        for (i in 0 until moves.length()) {
            val move = moves.getJSONObject(i)
            val to = move.optString("to").ifEmpty { null }
            val file = to?.let(::File)
            val size = file?.length() ?: 0
            val modified = file?.lastModified() ?: 0
            if (to != null) stamp = -1
            data = edits.apply(data) { it.changed(move.getString("from"), to, size, modified) }
        }
        if (data !== index!!.data || known != stamp) {
            index = LocalLibraryIndex(data, index!!.favorites)
            save()
        }
        JSONObject()
    }

    private fun clear(): JSONObject = synchronized(lock) {
        job?.cancelled = true
        job = null
        File(folder, "index.json").delete()
        File(folder, "favorites.json").delete()
        File(folder, "frames").listFiles().orEmpty().filter { it.name.endsWith(".jpg") }.forEach { it.delete() }
        load()
        JSONObject()
    }

    private fun answer(q: JSONObject): JSONObject {
        val library = synchronized(lock) { index!! }
        return when (q.getString("action")) {
            "home" -> library.home(q)
            "home_latest" -> library.homeLatest()
            "browse" -> library.browse(q)
            "detail" -> JSONObject().put("detail", library.detail(q.getString("scene_id")))
            "candidates" -> library.candidates(q)
            "favorite" -> synchronized(lock) {
                val id = q.getString("scene_id")
                val selected = q.optBoolean("favorite", true)
                val next = index!!.withFavorite(id, selected)
                write("favorites.json", JSONArray(next.favorites.toList()).toString())
                index = next
                JSONObject().put("scene_id", id).put("favorite", selected)
            }
            "preview" -> preview(library, q)
            "cover" -> cover(library, q)
            else -> throw MediaServerFailure("Invalid server request")
        }
    }

    private fun preview(library: LocalLibraryIndex, q: JSONObject): JSONObject {
        val path = q.optString("path").ifEmpty { library.entry(q.optString("scene_id"))?.path }
        val video = path?.let(::File)?.takeIf { it.isFile } ?: return MediaServerPreview.unavailable()
        MediaServerPreview.cell = null
        return LocalLibraryPreview.preview(video, q.optLong("position_ms")).also { reply ->
            MediaServerPreview.cell?.let { reply.put("pc_cell", JSONArray(it.toList())) }
        }
    }

    /** Where the picture is, or the file to take it from when nothing has made it yet. */
    private fun cover(library: LocalLibraryIndex, q: JSONObject): JSONObject {
        val id = q.getString("scene_id")
        val type = q.optString("image_type", "Primary")
        library.imageFile(id, type)?.let { return JSONObject().put("path", it.path) }
        mediaRequire(type == "Primary", "Cover unavailable")
        val item = library.item(id)
        val entry = library.entry(id)
        val path = item?.path ?: entry?.path ?: throw MediaServerFailure("Cover unavailable")
        val name = "$id-${item?.modified ?: entry!!.modified}-${item?.size ?: entry!!.size}.jpg"
        val made = File(folder, "frames/$name")
        if (made.isFile) return JSONObject().put("path", made.path)
        when (item?.kind) {
            "audio" -> LocalLibraryArt.folderCover(File(path).parentFile)?.let { return JSONObject().put("path", it.path) }
            // Comics may be RAR files, which are not read here: the player asks its own reader for the front page.
            "book" -> if (!LocalLibraryFiles.comic(path)) {
                val picture = if (path.endsWith(".epub", true)) runCatching { LocalLibraryArt.epub(File(path)) }.getOrNull() else null
                return JSONObject().put("image", Base64.getEncoder().encodeToString(picture ?: throw MediaServerFailure("Cover unavailable")))
            }
            "image", null -> Unit
            else -> throw MediaServerFailure("Cover unavailable")
        }
        return JSONObject().put("frame", JSONObject().put("id", id).put("name", name).put("path", path).put("kind", when (item?.kind) { "image" -> "image"; "book" -> "comic"; else -> "video" }))
    }

    override fun close() { synchronized(lock) { job?.cancelled = true } }
}
