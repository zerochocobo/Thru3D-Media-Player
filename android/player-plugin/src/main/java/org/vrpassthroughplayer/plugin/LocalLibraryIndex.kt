package org.vrpassthroughplayer.plugin

import org.json.JSONArray
import org.json.JSONObject
import java.util.Locale

/** Answers the media-server browser's requests from a built local library. The nodes have the
 *  shape the Emby client produces, so the poster wall, home rows and detail page are shared.
 *  Playable items keep their file:// address, so progress and per-file settings are the same
 *  whether a film is opened from here or from folder browsing. */
internal class LocalLibraryIndex(val data: LocalLibraryData, val favorites: Set<String> = emptySet()) {
    companion object {
        /** The library's recorded sizes and frame rates, for its pages (set by LocalLibrary). */
        @Volatile var facts: LocalLibraryFacts? = null
        const val SERVER = "local"
        const val PAGE = 48
        /** Virtual libraries in display order; titles are translated by the browser. */
        val LIBRARIES = listOf("movies" to "Movies", "tvshows" to "TV shows", "vr" to "VR videos", "other" to "Other videos",
            "photos" to "Photos", "music" to "Music", "books" to "Books", "folders" to "Folders")
        /** Libraries of files other than videos, and the item kinds each holds. */
        val FILE_KINDS = mapOf("photos" to setOf("image"), "music" to setOf("audio"), "books" to setOf("book", "pdf"))
        fun libraryId(key: String) = "lib-$key"

        /** The address Android's Uri.fromFile gives a path, so both sides name a file alike. */
        fun fileUri(path: String): String {
            val out = StringBuilder("file://")
            for (byte in path.toByteArray(Charsets.UTF_8)) {
                val c = byte.toInt() and 0xff
                val ch = c.toChar()
                if (c < 0x80 && (ch.isLetterOrDigit() || ch in "_-!.~'()*/")) out.append(ch)
                else out.append('%').append("0123456789ABCDEF"[c shr 4]).append("0123456789ABCDEF"[c and 15])
            }
            return out.toString()
        }

        /** The path a file:// address names, or null for anything else. */
        fun filePath(uri: String): String? {
            if (!uri.startsWith("file://") || uri.length > 8192) return null
            val raw = uri.removePrefix("file://").substringBefore('?').substringBefore('#')
            if (!raw.startsWith("/")) return null
            val bytes = java.io.ByteArrayOutputStream()
            var i = 0
            while (i < raw.length) {
                val c = raw[i]
                if (c == '%') {
                    if (i + 2 >= raw.length) return null
                    val value = raw.substring(i + 1, i + 3).toIntOrNull(16) ?: return null
                    bytes.write(value); i += 3
                } else { bytes.write(c.toString().toByteArray(Charsets.UTF_8)); i++ }
            }
            val path = String(bytes.toByteArray(), Charsets.UTF_8)
            return path.takeIf { '\u0000' !in it && "/../" !in "$it/" && "/./" !in "$it/" }
        }
    }

    private val entryById = data.entries.associateBy { it.id }
    private val groupById = data.groups.associateBy { it.id }
    private val byUri = data.entries.associateBy { fileUri(it.path) }
    private val partSets: Map<String, List<LocalEntry>> = data.entries.filter { it.partKey.isNotEmpty() }
        .groupBy { it.folder + "\u0000" + it.partKey }.mapValues { (_, list) -> list.sortedBy { it.part } }
    private fun parts(entry: LocalEntry): List<LocalEntry> =
        if (entry.partKey.isEmpty()) listOf(entry) else partSets[entry.folder + "\u0000" + entry.partKey] ?: listOf(entry)
    /** One item per work: the first part stands for a film split over several files. */
    private val leads = data.entries.filter { parts(it).first() === it }
    private val main = leads.filter { it.category != "extra" }
    private val episodesBySeries = main.filter { it.seriesId.isNotEmpty() }.groupBy { it.seriesId }
    private val episodesBySeason = main.filter { it.seasonId.isNotEmpty() }.groupBy { it.seasonId }
    private val seasonsBySeries = data.groups.filter { it.type == "season" }.groupBy { it.parentId }
    private val series = data.groups.filter { it.type == "series" && episodesBySeries.containsKey(it.id) }

    // Folder tree: every folder between a location and a folder that holds something playable.
    private val folderLeads = leads.groupBy { it.folder }
    private val folderChildren = HashMap<String, MutableSet<String>>()
    private val folderPaths = LinkedHashSet<String>()
    private val folderLocation = HashMap<String, String>()
    init {
        for (entry in leads) {
            var path = entry.folder
            while (true) {
                if (!folderPaths.add(path)) break
                folderLocation[path] = entry.location
                if (path == entry.location || !path.startsWith(entry.location + "/")) break
                val parent = path.substringBeforeLast('/')
                folderChildren.getOrPut(parent) { LinkedHashSet() }.add(path)
                path = parent
            }
        }
    }
    private val folderById = folderPaths.associateBy { LocalLibraryIds.of("d", it) }

    // Pictures, music and books. A folder of pictures is an album, a folder of songs a record.
    private val itemById = data.items.associateBy { itemId(it) }
    private val photos = data.items.filter { it.kind == "image" }
    private val songs = data.items.filter { it.kind == "audio" }
    private val books = data.items.filter { it.kind == "book" || it.kind == "pdf" }
    private val photoAlbums = albums("pa", photos)
    private val musicAlbums = albums("ma", songs)
    private val albumById = (photoAlbums + musicAlbums).associateBy { it.id }
    private fun albums(prefix: String, items: List<LocalItem>): List<LocalAlbum> = items.groupBy { it.folder }.map { (folder, list) ->
        LocalAlbum(LocalLibraryIds.of(prefix, folder), if (prefix == "pa") "photos" else "music", folder,
            if (prefix == "pa") list.sortedWith(compareByDescending<LocalItem> { it.modified }.thenBy { LocalLibraryNames.sortKey(it.basename) })
            else list.sortedBy { LocalLibraryNames.sortKey(it.basename) })
    }
    private val folderCover = HashMap<String, LocalEntry>()
    private val folderAdded = HashMap<String, Long>()
    init {
        // A folder shows the first poster found inside it, or else the first video.
        for (entry in leads.sortedBy { if (it.poster != null) 0 else 1 }) {
            var path = entry.folder
            while (path in folderPaths) {
                folderCover.putIfAbsent(path, entry)
                folderAdded[path] = maxOf(folderAdded[path] ?: 0L, entry.added)
                if (path == entry.location) break
                path = path.substringBeforeLast('/')
            }
        }
    }

    /** Genres, people and studios come from NFO files; a tab with nothing behind it is left out (user, 2026-12-04). */
    fun capabilities(): JSONObject = MediaLibraryPresentation.capabilities(
        facets = listOf("genres", "performers", "studios").filter { kind -> (main + series).any { facetNames(it, kind).isNotEmpty() } },
        filters = emptyList(), sorts = listOf("created_at", "title", "date", "rating100", "random"), favoriteScope = "server")
        .put("home_layout", "libraries").put("artwork", true).put("home_latest", true).put("local_library", true)
        // "All" lists the videos; a library of only pictures, music and books has none to list.
        .put("all_items", main.isNotEmpty())

    fun entry(id: String): LocalEntry? = entryById[id]
    fun group(id: String): LocalGroup? = groupById[id]
    fun entryByUri(uri: String): LocalEntry? = byUri[uri]
    fun item(id: String): LocalItem? = itemById[id]
    /** Every picture, song and book, for making their pictures ahead. */
    fun items(): List<LocalItem> = books + songs + photos

    private fun libraryItems(key: String): List<Any> = when (key) {
        "movies" -> main.filter { it.category == "movie" }
        "tvshows" -> series
        "vr" -> main.filter { it.category == "vr" }
        "other" -> main.filter { it.category == "other" }
        "folders" -> data.locations.map { it.path }.filter { it in folderPaths }
        "photos" -> photoAlbums
        "music" -> musicAlbums
        "books" -> books
        else -> emptyList()
    }

    private fun libraryNode(key: String, title: String, items: List<Any>): JSONObject {
        val node = JSONObject().put("id", libraryId(key)).put("kind", "container").put("container", true).put("title", title)
            .put("type", "CollectionFolder").put("collection_type", when (key) { "movies", "tvshows", "photos", "music", "books" -> key; else -> "homevideos" })
            .put("local_library", key).put("child_count", items.size).put("favorite", false)
        // The newest item with a poster stands for the library.
        val cover = when (key) {
            "tvshows" -> series.filter { it.poster != null }.maxByOrNull { group -> episodesBySeries[group.id].orEmpty().maxOfOrNull { it.added } ?: 0 }
                ?.let { imageNode(it.id, "Primary", it.poster!!.tag) }
            "folders" -> null
            "photos", "music" -> items.filterIsInstance<LocalAlbum>().maxByOrNull { it.added }?.let { albumCover(it) }
            "books" -> books.maxByOrNull { it.added }?.let { itemImage(it) }
            else -> items.filterIsInstance<LocalEntry>().filter { it.poster != null }.maxByOrNull { it.added }?.let { imageNode(it.id, "Primary", it.poster!!.tag) }
        }
        return withImages(node, if (cover == null) JSONObject() else JSONObject().put("Primary", cover))
    }

    fun home(request: JSONObject): JSONObject {
        val libraries = LIBRARIES.mapNotNull { (key, title) ->
            val items = libraryItems(key)
            if (items.isEmpty()) null else libraryNode(key, title, items)
        }
        val recent = JSONArray()
        val sent = request.optJSONArray("recent") ?: JSONArray()
        for (i in 0 until minOf(sent.length(), 64)) {
            val record = sent.optJSONObject(i) ?: continue
            val entry = byUri[record.optString("uri")] ?: continue
            recent.put(summary(entry).put("position_ms", record.optLong("position_ms").coerceAtLeast(0))
                .apply { if (record.optLong("duration_ms") > 0) put("duration_ms", record.optLong("duration_ms")) })
            if (recent.length() >= 32) break
        }
        return JSONObject().put("capabilities", capabilities()).put("total", libraries.size)
            .put("recent", JSONArray()).put("resume", JSONArray(recent.objects().filter { it.optLong("position_ms") > 0 &&
                (it.optLong("duration_ms") <= 0 || it.optLong("position_ms") < it.optLong("duration_ms") - 1000) }))
            .put("recent_opened", recent).put("libraries", JSONArray(libraries)).put("library_id", "")
            .put("local", status())
    }

    fun status(): JSONObject = JSONObject().put("built", data.built).put("videos", main.size).put("series", series.size)
        .put("photos", photos.size).put("songs", songs.size).put("books", books.size)
        .put("unsupported", data.unsupported)
        .put("locations", JSONArray(data.locations.map { location ->
            location.json().put("videos", main.count { it.location == location.path })
        }))

    fun homeLatest(): JSONObject {
        val sections = JSONArray()
        for ((key, title) in LIBRARIES) {
            if (key == "folders") continue
            val items: List<JSONObject> = if (key == "tvshows") series
                .sortedByDescending { group -> episodesBySeries[group.id].orEmpty().maxOfOrNull { it.added } ?: 0 }.take(16).map(::groupNode)
            // The newest pictures and books themselves; music by record, as a folder of songs is one.
            else if (key == "photos" || key == "books") (if (key == "photos") photos else books).sortedWith(newestItems).take(16).map(::itemNode)
            else if (key == "music") musicAlbums.sortedByDescending { it.added }.take(16).map(::albumNode)
            else libraryItems(key).filterIsInstance<LocalEntry>().sortedWith(compareByDescending<LocalEntry> { it.added }.thenByDescending { it.modified })
                .take(16).map(::summary)
            if (items.isNotEmpty()) sections.put(JSONObject().put("library", libraryNode(key, title, libraryItems(key))).put("items", JSONArray(items)))
        }
        return JSONObject().put("latest", sections)
    }

    fun browse(request: JSONObject): JSONObject {
        val page = request.optInt("page", 1).coerceIn(1, 100000)
        val parent = request.optString("parent_id")
        val library = if (request.optBoolean("all_libraries")) "" else request.optString("library_id")
        val q = LocalLibraryNames.normalized(request.optString("q").take(200))
        // The UI supplies a default sort even before a choice has been made. Only in that
        // case keep the scanner's episode, track, photo or folder order.
        val natural = (parent.isNotEmpty() || library == libraryId("folders")) && q.isEmpty() &&
            (!request.has("sort") || request.optBoolean("local_default_order"))
        val titleAlbum = albumById[parent]?.takeIf { !natural && request.optString("sort") == "title" }
        var items: List<Any> = when {
            titleAlbum != null -> if (request.optString("direction") == "DESC") titleAlbum.byTitle.asReversed() else titleAlbum.byTitle
            parent.isNotEmpty() -> children(parent)
            library.startsWith("lib-") -> libraryItems(library.removePrefix("lib-"))
            library.isEmpty() -> if (q.isNotEmpty()) series + main else main
            else -> throw MediaServerFailure("Invalid server request")
        }
        if (q.isNotEmpty()) items = items.filter { matches(it, q) }
        if (request.optBoolean("favorites")) items = items.filter { id(it) in favorites }
        for (kind in listOf("genres", "performers", "studios")) {
            val wanted = request.optJSONArray(kind)?.let { list -> (0 until minOf(list.length(), 100)).map { list.optString(it) }.toSet() }.orEmpty()
            if (wanted.isNotEmpty()) items = items.filter { item -> facetNames(item, kind).any { it in wanted } }
        }
        val sorted = if (natural || titleAlbum != null) items else sort(items, request)
        val first = minOf((page - 1) * PAGE, sorted.size)
        val pageItems = sorted.subList(first, minOf(first + PAGE, sorted.size))
        return JSONObject().put("entries", JSONArray(pageItems.map(::node))).put("total", sorted.size).put("page", page)
    }

    private val newestItems = compareByDescending<LocalItem> { it.added }.thenByDescending { it.modified }

    /** What a series, season, folder or album holds, in its natural order. */
    private fun children(parent: String): List<Any> {
        albumById[parent]?.let { return it.items }
        groupById[parent]?.let { group ->
            if (group.type == "series") {
                val seasons = seasonsBySeries[group.id].orEmpty().filter { episodesBySeason.containsKey(it.id) }
                    .sortedBy { if (it.number == 0) 10000 else it.number }
                val loose = episodesBySeries[group.id].orEmpty().filter { it.seasonId.isEmpty() }.sortedWith(episodeOrder)
                return if (seasons.size == 1 && loose.isEmpty()) episodesBySeason[seasons[0].id].orEmpty().sortedWith(episodeOrder)
                else seasons + loose
            }
            return episodesBySeason[group.id].orEmpty().sortedWith(episodeOrder)
        }
        val path = folderById[parent] ?: throw MediaServerFailure("Video unavailable")
        val folders = folderChildren[path].orEmpty().sortedBy { LocalLibraryNames.sortKey(it.substringAfterLast('/')) }
        val files = folderLeads[path].orEmpty().sortedBy { LocalLibraryNames.sortKey(it.basename) }
        return folders + files
    }

    private val episodeOrder = compareBy<LocalEntry>({ if (it.season < 0) 9999 else if (it.season == 0) 10000 else it.season },
        { if (it.episode < 0) Int.MAX_VALUE else it.episode }, { LocalLibraryNames.sortKey(it.basename) })

    private fun id(item: Any): String = when (item) {
        is LocalEntry -> item.id
        is LocalGroup -> item.id
        is String -> LocalLibraryIds.of("d", item)
        is LocalItem -> itemId(item)
        is LocalAlbum -> item.id
        else -> ""
    }

    private fun matches(item: Any, q: String): Boolean = when (item) {
        is LocalEntry -> listOf(item.title, item.originalTitle, item.basename, groupById[item.seriesId]?.title.orEmpty())
            .any { LocalLibraryNames.normalized(it).contains(q) }
        is LocalGroup -> LocalLibraryNames.normalized(item.title).contains(q)
        is String -> LocalLibraryNames.normalized(item.substringAfterLast('/')).contains(q)
        is LocalItem -> LocalLibraryNames.normalized(item.basename).contains(q)
        is LocalAlbum -> LocalLibraryNames.normalized(item.title).contains(q)
        else -> false
    }

    private fun facetNames(item: Any, kind: String): List<String> = when (item) {
        is LocalEntry -> when (kind) { "genres" -> item.genres; "performers" -> item.actors.map { it.first }; else -> item.studios }
        is LocalGroup -> when (kind) { "genres" -> item.genres; "performers" -> item.actors.map { it.first }; else -> emptyList() }
        else -> emptyList()
    }

    private fun sort(items: List<Any>, request: JSONObject): List<Any> {
        val sort = request.optString("sort", "created_at")
        if (sort == "random") {
            val seed = request.optInt("random_seed").takeIf { it > 0 } ?: throw MediaServerFailure("Server query unsupported")
            return items.shuffled(java.util.Random(seed.toLong()))
        }
        val ascending = request.optString("direction", if (sort == "title") "ASC" else "DESC") == "ASC"
        val title = compareBy<Any> { LocalLibraryNames.sortKey(sortTitle(it)) }
        val comparator: Comparator<Any> = when (sort) {
            "title" -> title
            "date" -> compareBy<Any> { date(it) }.then(title)
            "rating100" -> compareBy<Any> { rating(it) }.then(title)
            else -> compareBy<Any> { added(it) }.thenBy { (it as? LocalItem)?.modified ?: 0L }.then(title)
        }
        val directed = if (ascending) comparator else comparator.reversed()
        // The folder tree lists directories before files in either direction.
        return items.sortedWith(compareBy<Any> { it !is String }.then(directed))
    }
    private fun sortTitle(item: Any): String = when (item) {
        is LocalEntry -> item.sortTitle.ifEmpty { groupById[item.seriesId]?.title?.let { "$it ${item.title}" } ?: item.title }
        is LocalGroup -> item.title
        is String -> item.substringAfterLast('/')
        is LocalItem -> item.basename
        is LocalAlbum -> item.title
        else -> ""
    }
    private fun date(item: Any): String = when (item) {
        is LocalEntry -> item.premiered.ifEmpty { if (item.year > 0) item.year.toString() else "" }
        is LocalGroup -> if (item.year > 0) item.year.toString() else ""
        else -> ""
    }
    private fun rating(item: Any): Double = (item as? LocalEntry)?.rating ?: 0.0
    private fun added(item: Any): Long = when (item) {
        is String -> folderAdded[item] ?: 0L
        is LocalEntry -> item.added
        is LocalGroup -> episodesBySeries[item.id].orEmpty().maxOfOrNull { it.added } ?: episodesBySeason[item.id].orEmpty().maxOfOrNull { it.added } ?: 0
        is LocalItem -> item.added
        is LocalAlbum -> item.added
        else -> 0
    }

    private fun node(item: Any): JSONObject = when (item) {
        is LocalEntry -> summary(item)
        is LocalGroup -> groupNode(item)
        is String -> folderNode(item)
        is LocalItem -> itemNode(item)
        is LocalAlbum -> albumNode(item)
        else -> throw IllegalStateException()
    }

    private fun imageNode(id: String, type: String, tag: String) = JSONObject()
        .put("id", id).put("image_type", type).put("image_index", 0).put("image_tag", tag.take(256))

    // Both views must address the same version of the same picture, including sidecar posters.
    fun primaryImage(entry: LocalEntry) = imageNode(entry.id, "Primary", entry.poster?.tag ?: "frame-${entry.modified}-${entry.size}")

    private fun withImages(node: JSONObject, variants: JSONObject): JSONObject {
        node.put("image_variants", variants)
        val type = listOf("Primary", "Thumb", "Backdrop").firstOrNull { variants.has(it) }
        node.put("has_cover", type != null)
        if (type != null) node.put("cover_image", variants.getJSONObject(type))
        if (variants.has("Backdrop")) node.put("preview_backdrops", JSONArray().put(variants.getJSONObject("Backdrop")))
        return node
    }

    private fun facets(names: List<String>) = JSONArray(names.take(100).map { JSONObject().put("id", it).put("name", it) })
    private fun people(actors: List<Pair<String, String>>) = JSONArray(actors.take(100).map {
        JSONObject().put("id", it.first).put("name", it.first).put("role", it.second.take(150)).put("type", "Actor").put("has_cover", false)
    })

    fun summary(entry: LocalEntry): JSONObject {
        val series = groupById[entry.seriesId]
        val node = JSONObject().put("id", entry.id).put("kind", "video").put("container", false)
            .put("title", entry.title).put("duration_ms", entry.durationMs).put("basename", entry.basename)
            .put("width", 0).put("height", 0).put("description", entry.overview.take(2000))
            .also { LocalLibraryFacts.fields(facts?.lookup(entry.path, entry.modified, entry.size), it) }
            .put("rating", (entry.rating * 10).toInt()).put("year", entry.year)
            .put("type", when (entry.category) { "episode" -> "Episode"; "movie" -> "Movie"; else -> "Video" })
            .put("collection_type", "").put("part_count", parts(entry).size).put("video_3d_format", "")
            .put("child_count", -1).put("favorite", entry.id in favorites).put("watched", false).put("position_ms", 0)
            .put("genres", facets(entry.genres)).put("tags", JSONArray()).put("performers", people(entry.actors))
            .put("studios", facets(entry.studios)).put("parent_id", LocalLibraryIds.of("d", entry.folder))
            .put("uri", fileUri(entry.path)).put("local_category", entry.category)
        if (entry.seriesId.isNotEmpty()) node.put("series_id", entry.seriesId)
        if (entry.seasonId.isNotEmpty()) node.put("season_id", entry.seasonId)
        if (series != null) node.put("series_title", series.title)
        if (entry.season >= 0) node.put("season_number", entry.season)
        if (entry.episode >= 0) node.put("episode_number", entry.episode)
        val variants = JSONObject()
        // Without a poster the library shows a picture from the video itself.
        variants.put("Primary", primaryImage(entry))
        entry.thumb?.let { variants.put("Thumb", imageNode(entry.id, "Thumb", it.tag)) }
        (entry.backdrop ?: series?.backdrop)?.let { variants.put("Backdrop", imageNode(entry.id, "Backdrop", it.tag)) }
        return withImages(node, variants)
    }

    private fun groupNode(group: LocalGroup): JSONObject {
        val members = if (group.type == "series") episodesBySeries[group.id].orEmpty() else episodesBySeason[group.id].orEmpty()
        val series = if (group.type == "season") groupById[group.parentId] else null
        val node = JSONObject().put("id", group.id).put("kind", "container").put("container", true)
            .put("title", group.title).put("type", if (group.type == "series") "Series" else "Season")
            .put("collection_type", "").put("year", group.year).put("description", group.overview.take(2000))
            .put("child_count", if (group.type == "series") children(group.id).size else members.size)
            .put("favorite", group.id in favorites).put("genres", facets(group.genres)).put("tags", JSONArray())
            .put("performers", people(group.actors)).put("studios", JSONArray()).put("duration_ms", 0).put("rating", 0)
            .put("part_count", 1).put("basename", group.folder.substringAfterLast('/'))
        if (group.type == "season") node.put("index_number", group.number)
        if (series != null) node.put("series_id", series.id).put("series_title", series.title)
        val variants = JSONObject()
        val poster = group.poster ?: series?.poster
        if (poster != null) variants.put("Primary", imageNode(group.id, "Primary", poster.tag))
        else members.sortedWith(episodeOrder).firstOrNull()?.let { variants.put("Primary", summary(it).getJSONObject("image_variants").getJSONObject("Primary")) }
        (group.backdrop ?: series?.backdrop)?.let { variants.put("Backdrop", imageNode(group.id, "Backdrop", it.tag)) }
        return withImages(node, variants)
    }

    private fun folderNode(path: String): JSONObject {
        val id = LocalLibraryIds.of("d", path)
        val node = JSONObject().put("id", id).put("kind", "container").put("container", true)
            .put("title", path.substringAfterLast('/').ifEmpty { path }).put("type", "Folder").put("collection_type", "")
            .put("child_count", folderChildren[path].orEmpty().size + folderLeads[path].orEmpty().size)
            .put("favorite", id in favorites).put("genres", JSONArray()).put("tags", JSONArray()).put("performers", JSONArray())
            .put("studios", JSONArray()).put("duration_ms", 0).put("rating", 0).put("part_count", 1).put("basename", path.substringAfterLast('/'))
        val variants = JSONObject()
        folderCover[path]?.let { variants.put("Primary", summary(it).getJSONObject("image_variants").getJSONObject("Primary")) }
        return withImages(node, variants)
    }

    /** A picture, song or book. Opening it goes straight to the photo, music or reading mode. */
    fun itemNode(item: LocalItem): JSONObject {
        val title = if (item.kind == "image") item.basename else item.basename.substringBeforeLast('.').ifEmpty { item.basename }
        val node = JSONObject().put("id", itemId(item)).put("kind", item.kind).put("container", false)
            .put("title", title).put("basename", item.basename).put("duration_ms", 0).put("size", item.size)
            .put("modified", item.modified).put("type", when (item.kind) { "image" -> "Photo"; "audio" -> "Audio"; else -> "Book" })
            .put("collection_type", "").put("child_count", -1).put("favorite", false).put("rating", 0).put("year", 0)
            .put("part_count", 1).put("genres", JSONArray()).put("tags", JSONArray()).put("performers", JSONArray())
            .put("studios", JSONArray()).put("parent_id", LocalLibraryIds.of(if (item.kind == "image") "pa" else if (item.kind == "audio") "ma" else "d", item.folder))
            .put("uri", fileUri(item.path)).put("local_category", item.kind)
        LocalLibraryFacts.fields(facts?.lookup(item.path, item.modified, item.size), node)
        return withImages(node, JSONObject().put("Primary", itemImage(item)))
    }

    /** A folder of pictures or songs; its picture is the newest photo's or the first song's. */
    private fun albumNode(album: LocalAlbum): JSONObject {
        val node = JSONObject().put("id", album.id).put("kind", "container").put("container", true)
            .put("title", album.title).put("type", if (album.library == "photos") "PhotoAlbum" else "MusicAlbum")
            .put("collection_type", album.library).put("child_count", album.items.size).put("favorite", false)
            .put("genres", JSONArray()).put("tags", JSONArray()).put("performers", JSONArray()).put("studios", JSONArray())
            .put("duration_ms", 0).put("rating", 0).put("part_count", 1).put("basename", album.title)
        return withImages(node, JSONObject().put("Primary", albumCover(album)))
    }

    fun itemImage(item: LocalItem) = imageNode(itemId(item), "Primary", "art-${item.modified}-${item.size}")
    private fun albumCover(album: LocalAlbum) = itemImage(album.items.first())

    fun detail(id: String): JSONObject {
        val entry = entryById[id] ?: throw MediaServerFailure("Video unavailable")
        val lead = parts(entry).first()
        val result = summary(lead).put("description", lead.overview).put("markers", JSONArray())
        val variants = result.getJSONObject("image_variants")
        val images = JSONArray()
        for (type in listOf("Primary", "Thumb", "Backdrop")) if (variants.has(type)) images.put(JSONObject(variants.getJSONObject(type).toString()))
        result.put("images", images).put("backdrops", JSONArray(images.objects().filter { it.optString("image_type") == "Backdrop" }))
            .put("preview_backdrops", JSONArray(images.objects().filter { it.optString("image_type") == "Backdrop" }))
        if (lead.originalTitle.isNotEmpty() && lead.originalTitle != lead.title) result.put("original_title", lead.originalTitle)
        if (lead.premiered.isNotEmpty()) result.put("premiered", lead.premiered)
        val all = parts(lead)
        if (all.size > 1) {
            result.put("parts", JSONArray(all.map { part ->
                summary(part).put("part_number", part.part).put("part_label", "Part ${part.part}")
                    .put("title", lead.title + " · Part " + part.part).put("markers", JSONArray())
            })).put("part_count", all.size)
        }
        return result.put("actors", result.getJSONArray("performers"))
    }

    fun candidates(request: JSONObject): JSONObject {
        val kind = request.optString("kind", "genres")
        mediaRequire(kind in setOf("genres", "performers", "studios"), "Server query unsupported")
        val page = request.optInt("page", 1).coerceIn(1, 100000)
        val q = LocalLibraryNames.normalized(request.optString("q").take(200))
        val counts = HashMap<String, Int>()
        for (item in main + series) for (name in facetNames(item, kind).toSet()) counts[name] = (counts[name] ?: 0) + 1
        val names = counts.keys.filter { q.isEmpty() || LocalLibraryNames.normalized(it).contains(q) }
            .sortedBy { LocalLibraryNames.sortKey(it) }
        return JSONObject().put("entries", JSONArray(names.drop((page - 1) * PAGE).take(PAGE).map {
            JSONObject().put("id", it).put("name", it).put("count", counts[it] ?: 0)
        })).put("total", names.size).put("page", page)
    }

    /** The picture file behind an image node, or null when the cover is to be taken from the video. */
    fun imageFile(id: String, type: String): LocalStamp? {
        entryById[id]?.let { entry ->
            val series = groupById[entry.seriesId]
            return when (type) {
                "Primary" -> entry.poster
                "Thumb" -> entry.thumb
                "Backdrop" -> entry.backdrop ?: series?.backdrop
                else -> null
            }
        }
        groupById[id]?.let { group ->
            val series = if (group.type == "season") groupById[group.parentId] else null
            return when (type) {
                "Primary" -> group.poster ?: series?.poster
                "Backdrop" -> group.backdrop ?: series?.backdrop
                else -> null
            }
        }
        return null
    }

    fun withFavorite(id: String, selected: Boolean): LocalLibraryIndex {
        mediaRequire(entryById.containsKey(id) || groupById.containsKey(id) || folderById.containsKey(id), "Video unavailable")
        return LocalLibraryIndex(data, if (selected) favorites + id else favorites - id)
    }

    /** The library a scan built, with the stars as they are now and not as they were when it started. */
    fun rebuilt(built: LocalLibraryData, edits: LocalLibraryEdits) = LocalLibraryIndex(edits.onto(built), favorites)
}

/** One picture, song or book's id in the media-server requests. */
internal fun itemId(item: LocalItem) = LocalLibraryIds.of("i", item.path)

/** A folder of pictures (an album) or of songs (a record). Items come in display order. */
internal class LocalAlbum(val id: String, val library: String, val folder: String, val items: List<LocalItem>) {
    val title get() = folder.substringAfterLast('/').ifEmpty { folder }
    val added get() = items.maxOf { it.added }
    // Both the browser and the viewer page through this index. Compute each natural key only
    // once, and leave the newest-first list intact for the cover and the default photo order.
    val byTitle by lazy {
        items.map { LocalLibraryNames.sortKey(it.basename) to it }
            .sortedWith(compareBy({ it.first }, { it.second.basename })).map { it.second }
    }
}
