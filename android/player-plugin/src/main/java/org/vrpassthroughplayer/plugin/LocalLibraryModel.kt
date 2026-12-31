package org.vrpassthroughplayer.plugin

import org.json.JSONArray
import org.json.JSONObject
import java.security.MessageDigest

/** A file the library relies on, with the stamp the change check compares. */
internal data class LocalStamp(val path: String, val modified: Long, val size: Long) {
    val tag get() = "$modified-$size"
    fun json(): JSONObject = JSONObject().put("p", path).put("m", modified).put("s", size)
    companion object {
        fun from(json: JSONObject?): LocalStamp? = json?.let { LocalStamp(it.getString("p"), it.optLong("m"), it.optLong("s")) }
    }
}

/** One playable item. Kind is "video" in the first phase; music, books and pictures add their own. */
internal data class LocalEntry(
    val id: String,
    val kind: String,
    val path: String,
    val location: String,
    val folder: String,
    val modified: Long,
    val size: Long,
    val added: Long,
    val title: String,
    val category: String,            // movie | episode | vr | other | extra
    val year: Int = 0,
    val premiered: String = "",
    val originalTitle: String = "",
    val sortTitle: String = "",
    val overview: String = "",
    val genres: List<String> = emptyList(),
    val studios: List<String> = emptyList(),
    val actors: List<Pair<String, String>> = emptyList(),
    val durationMs: Long = 0,
    val rating: Double = 0.0,
    val seriesId: String = "",
    val seasonId: String = "",
    val season: Int = -1,
    val episode: Int = -1,
    val episodeEnd: Int = -1,
    val partKey: String = "",
    val part: Int = 0,
    val poster: LocalStamp? = null,
    val backdrop: LocalStamp? = null,
    val thumb: LocalStamp? = null,
    val nfo: LocalStamp? = null,
) {
    val basename get() = path.substringAfterLast('/')
    fun json(): JSONObject = JSONObject().put("id", id).put("k", kind).put("p", path).put("l", location).put("f", folder)
        .put("m", modified).put("s", size).put("a", added).put("t", title).put("c", category)
        .apply {
            if (year > 0) put("y", year)
            if (premiered.isNotEmpty()) put("pr", premiered)
            if (originalTitle.isNotEmpty()) put("ot", originalTitle)
            if (sortTitle.isNotEmpty()) put("st", sortTitle)
            if (overview.isNotEmpty()) put("o", overview)
            if (genres.isNotEmpty()) put("g", JSONArray(genres))
            if (studios.isNotEmpty()) put("sd", JSONArray(studios))
            if (actors.isNotEmpty()) put("ac", JSONArray(actors.map { JSONArray().put(it.first).put(it.second) }))
            if (durationMs > 0) put("d", durationMs)
            if (rating > 0) put("r", rating)
            if (seriesId.isNotEmpty()) put("sr", seriesId)
            if (seasonId.isNotEmpty()) put("ss", seasonId)
            if (season >= 0) put("sn", season)
            if (episode >= 0) put("ep", episode)
            if (episodeEnd >= 0) put("ee", episodeEnd)
            if (partKey.isNotEmpty()) put("pk", partKey).put("pt", part)
            poster?.let { put("po", it.json()) }
            backdrop?.let { put("bd", it.json()) }
            thumb?.let { put("th", it.json()) }
            nfo?.let { put("nf", it.json()) }
        }
    companion object {
        fun from(o: JSONObject) = LocalEntry(
            id = o.getString("id"), kind = o.optString("k", "video"), path = o.getString("p"), location = o.getString("l"),
            folder = o.getString("f"), modified = o.optLong("m"), size = o.optLong("s"), added = o.optLong("a"),
            title = o.getString("t"), category = o.optString("c", "other"), year = o.optInt("y"), premiered = o.optString("pr"),
            originalTitle = o.optString("ot"), sortTitle = o.optString("st"), overview = o.optString("o"),
            genres = strings(o.optJSONArray("g")), studios = strings(o.optJSONArray("sd")),
            actors = o.optJSONArray("ac")?.let { list -> (0 until list.length()).mapNotNull { list.optJSONArray(it) }.map { it.optString(0) to it.optString(1) } }.orEmpty(),
            durationMs = o.optLong("d"), rating = o.optDouble("r", 0.0), seriesId = o.optString("sr"), seasonId = o.optString("ss"),
            season = o.optInt("sn", -1), episode = o.optInt("ep", -1), episodeEnd = o.optInt("ee", -1),
            partKey = o.optString("pk"), part = o.optInt("pt"),
            poster = LocalStamp.from(o.optJSONObject("po")), backdrop = LocalStamp.from(o.optJSONObject("bd")),
            thumb = LocalStamp.from(o.optJSONObject("th")), nfo = LocalStamp.from(o.optJSONObject("nf")))
    }
}

/** A picture, song, book or 3D model: listed in the simple view, never recognized like a film.
 *  Videos renamed inside the app wait here as kind "video" until the next update recognizes them. */
internal data class LocalItem(val path: String, val location: String, val modified: Long, val size: Long, val added: Long, val kind: String) {
    val folder get() = path.substringBeforeLast('/')
    val basename get() = path.substringAfterLast('/')
    fun json(): JSONObject = JSONObject().put("p", path).put("l", location).put("m", modified).put("s", size).put("a", added).put("k", kind)
    companion object {
        fun from(o: JSONObject) = LocalItem(o.getString("p"), o.getString("l"), o.optLong("m"), o.optLong("s"), o.optLong("a"), o.optString("k", "image"))
    }
}

/** A series or one of its seasons. Folders are derived from entry paths, not stored. */
internal data class LocalGroup(
    val id: String,
    val type: String,                // series | season
    val parentId: String,
    val location: String,
    val folder: String,
    val title: String,
    val number: Int = -1,
    val year: Int = 0,
    val overview: String = "",
    val genres: List<String> = emptyList(),
    val actors: List<Pair<String, String>> = emptyList(),
    val poster: LocalStamp? = null,
    val backdrop: LocalStamp? = null,
    val nfo: LocalStamp? = null,
) {
    fun json(): JSONObject = JSONObject().put("id", id).put("ty", type).put("pa", parentId).put("l", location).put("f", folder)
        .put("t", title).put("n", number).put("y", year).put("o", overview).put("g", JSONArray(genres))
        .put("ac", JSONArray(actors.map { JSONArray().put(it.first).put(it.second) }))
        .apply { poster?.let { put("po", it.json()) }; backdrop?.let { put("bd", it.json()) }; nfo?.let { put("nf", it.json()) } }
    companion object {
        fun from(o: JSONObject) = LocalGroup(o.getString("id"), o.getString("ty"), o.optString("pa"), o.getString("l"), o.getString("f"),
            o.getString("t"), o.optInt("n", -1), o.optInt("y"), o.optString("o"), strings(o.optJSONArray("g")),
            o.optJSONArray("ac")?.let { list -> (0 until list.length()).mapNotNull { list.optJSONArray(it) }.map { it.optString(0) to it.optString(1) } }.orEmpty(),
            LocalStamp.from(o.optJSONObject("po")), LocalStamp.from(o.optJSONObject("bd")), LocalStamp.from(o.optJSONObject("nf")))
    }
}

/** A chosen scan position and what happened to it on the last update. */
internal data class LocalLocation(val path: String, val state: String = "pending", val scanned: Long = 0, val error: String = "") {
    fun json(): JSONObject = JSONObject().put("path", path).put("state", state).put("scanned", scanned).put("error", error)
    companion object { fun from(o: JSONObject) = LocalLocation(o.getString("path"), o.optString("state", "pending"), o.optLong("scanned"), o.optString("error")) }
}

/** What the app itself did to files while a scan ran. The scan may have read their folders before that,
 *  so it is done again to what the scan built: a file deleted meanwhile must not come back. The caller locks. */
internal class LocalLibraryEdits {
    private var noted: MutableList<(LocalLibraryData) -> LocalLibraryData>? = null
    fun begin() { noted = mutableListOf() }
    fun end() { noted = null }
    /** Applies [edit] to [data] and, while a scan runs, remembers it. */
    fun apply(data: LocalLibraryData, edit: (LocalLibraryData) -> LocalLibraryData): LocalLibraryData {
        noted?.add(edit)
        return edit(data)
    }
    fun onto(built: LocalLibraryData): LocalLibraryData = noted.orEmpty().fold(built) { data, edit -> edit(data) }
}

/** A whole built library. Updates build a new one and replace it at once. */
internal data class LocalLibraryData(
    val built: Long,
    val locations: List<LocalLocation>,
    val directories: Map<String, Long>,
    val entries: List<LocalEntry>,
    val groups: List<LocalGroup>,
    val unsupported: Int = 0,
    /** Per folder: a hash of the names that matter (videos, NFO, pictures, sub-folders). */
    val signatures: Map<String, Int> = emptyMap(),
    val items: List<LocalItem> = emptyList(),
    val version: Int = VERSION,
) {
    /** Only insert into folders actually visited by the scanner. The next scan rebuilds film details. */
    fun moved(old: String, to: String?, size: Long, modified: Long): LocalLibraryData {
        val entry = entries.firstOrNull { it.path == old }
        val item = items.firstOrNull { it.path == old }
        val parent = to?.substringBeforeLast('/')
        val root = if (parent != null && parent in directories && parent.split('/').none { it.startsWith('.') })
            locations.filter { parent == it.path || parent.startsWith(it.path + "/") }.maxByOrNull { it.path.length } else null
        val incoming = if (root != null && to != null) {
            val name = to.substringAfterLast('/')
            val kind = item?.kind ?: if (entry != null || LocalLibraryRecognizer.isVideo(name)) "video" else LocalLibraryFiles.kind(name)
            kind?.let { LocalItem(to, root.path, modified, size, entry?.added ?: item?.added ?: modified, it) }
        } else null
        if (entry == null && item == null && incoming == null) return this
        return copy(entries = entries.filterNot { it.path == old || it.path == incoming?.path },
            items = items.filterNot { it.path == old || it.path == incoming?.path } + listOfNotNull(incoming))
    }

    /** A file or folder deleted ([renamed] null) or renamed inside the app. Returns itself when it lists neither. */
    fun changed(old: String, renamed: String?, size: Long = 0, modified: Long = 0, folder: Boolean = false): LocalLibraryData {
        if (folder) {
            val inside = { path: String -> path.startsWith("$old/") }
            if (entries.none { inside(it.path) } && items.none { inside(it.path) }) return this
            return copy(entries = entries.filterNot { inside(it.path) }, items = items.filterNot { inside(it.path) })
        }
        val entry = entries.firstOrNull { it.path == old }
        val item = items.firstOrNull { it.path == old }
        if (entry == null && item == null) return this
        val moved = renamed?.let { LocalItem(it, entry?.location ?: item!!.location, modified, size, entry?.added ?: item!!.added, item?.kind ?: "video") }
        return copy(entries = entries.filterNot { it.path == old || it.path == renamed },
            items = items.filterNot { it.path == old || it.path == renamed } + listOfNotNull(moved))
    }

    fun json(): JSONObject = JSONObject().put("version", version).put("built", built).put("unsupported", unsupported)
        .put("locations", JSONArray(locations.map { it.json() }))
        .put("directories", JSONObject().apply { directories.forEach { (path, time) -> put(path, time) } })
        .put("signatures", JSONObject().apply { signatures.forEach { (path, value) -> put(path, value) } })
        .put("entries", JSONArray(entries.map { it.json() }))
        .put("groups", JSONArray(groups.map { it.json() }))
        .put("items", JSONArray(items.map { it.json() }))
    companion object {
        /** 2: pictures, music, books and models are listed too (2026-12-04). */
        const val VERSION = 4 // 3: CBZ and CBR. 4: saved clips are no episodes. The previous index stays usable during the upgrade scan.
        val EMPTY = LocalLibraryData(0, emptyList(), emptyMap(), emptyList(), emptyList())
        fun from(o: JSONObject): LocalLibraryData? {
            val version = o.optInt("version")
            if (version !in 2..VERSION) return null
            val directories = o.optJSONObject("directories") ?: JSONObject()
            val signatures = o.optJSONObject("signatures") ?: JSONObject()
            return LocalLibraryData(o.optLong("built"),
                objects(o.optJSONArray("locations")).map(LocalLocation::from),
                directories.keys().asSequence().associateWith { directories.optLong(it) },
                objects(o.optJSONArray("entries")).map(LocalEntry::from),
                objects(o.optJSONArray("groups")).map(LocalGroup::from), o.optInt("unsupported"),
                signatures.keys().asSequence().associateWith { signatures.optInt(it) },
                objects(o.optJSONArray("items")).map(LocalItem::from), version)
        }
    }
}

internal object LocalLibraryIds {
    /** Stable for a path, and safe for the media-server request checks ([A-Za-z0-9-]{1,64}). */
    fun of(prefix: String, path: String): String = prefix + "-" + MessageDigest.getInstance("SHA-256")
        .digest(path.toByteArray(Charsets.UTF_8)).take(10).joinToString("") { "%02x".format(it) }
}

private fun strings(list: JSONArray?): List<String> = list?.let { (0 until it.length()).map(it::optString).filter(String::isNotEmpty) }.orEmpty()
private fun objects(list: JSONArray?): List<JSONObject> = list?.let { (0 until it.length()).mapNotNull(it::optJSONObject) }.orEmpty()
