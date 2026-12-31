package org.vrpassthroughplayer.plugin

import org.json.JSONArray
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URI
import java.util.Base64
import java.util.concurrent.ConcurrentHashMap

/** A session belongs to exactly one saved account. Never share Android's cookie jar with a reader. */
internal object KomgaSessions {
    private data class Login(val account: MediaServerAccount, val cookie: String)
    private val sessions = ConcurrentHashMap<String, Login>()
    fun get(account: MediaServerAccount) = sessions[account.id]?.takeIf { it.account == account }?.cookie
    fun expire(account: MediaServerAccount, cookie: String) { sessions.remove(account.id, Login(account, cookie)) }
    fun forget(server: String) { sessions.remove(server) }
    fun authorize(account: MediaServerAccount, connection: HttpURLConnection, cookie: String?) {
        mediaRequire(account.key.isNotBlank(), "Server authentication required")
        when {
            account.username.isEmpty() -> connection.setRequestProperty("X-API-Key", account.key)
            cookie != null -> connection.setRequestProperty("Cookie", cookie)
            else -> connection.setRequestProperty("Authorization", "Basic " +
                Base64.getEncoder().encodeToString("${account.username}:${account.key}".toByteArray()))
        }
    }
    fun remember(account: MediaServerAccount, c: HttpURLConnection) {
        if (account.username.isEmpty()) return
        val cookie = c.headerFields.entries.filter { it.key.equals("Set-Cookie", true) }
            .flatMap { it.value }.map { it.substringBefore(';') }
            .firstOrNull { it.matches(Regex("KOMGA-SESSION=[A-Za-z0-9_=+/-]{8,512}")) } ?: return
        if (sessions.size >= 32) sessions.clear()
        sessions[account.id] = Login(account, cookie)
    }
}

/** The persisted identity is independent of page, session, display title and the server's file path. */
internal object KomgaUri {
    fun id(value: String) = value.also {
        mediaRequire(it.length <= 60 && MediaLibraryUri.validItemId(it), "Invalid media identity")
    }
    fun book(server: String, book: String, pages: Boolean): String {
        mediaRequire(server.length <= 60 && MediaLibraryUri.validServerId(server), "Invalid media identity")
        return "medialib://$server/book/${id(book)}." + if (pages) "pages" else "epub"
    }
    fun parse(uri: String, pages: Boolean): Pair<String, String> {
        val address = URI(uri)
        val server = address.host ?: throw MediaServerFailure("Invalid media identity")
        val bookId = address.path.removePrefix("/book/").substringBefore('.')
        mediaRequire(book(server, bookId, pages) == uri, "Invalid media identity")
        return server to bookId
    }
}

internal class KomgaClient(private val account: MediaServerAccount, private val http: MediaServerHttp) : MediaLibraryClient {
    companion object {
        const val DEFAULT_PORT = 25600
    }

    private fun endpoint(path: String) = account.endpoint("api/v1/$path")
    private fun json(path: String, body: JSONObject? = null) =
        JSONObject(String(http.bytes(endpoint(path), 8 * 1024 * 1024, body)))
    private fun libraries() = JSONArray(String(http.bytes(endpoint("libraries"), 1024 * 1024)))
    private fun objects(a: JSONArray) = (0 until a.length()).map { a.getJSONObject(it) }
    private fun title(o: JSONObject) = o.optJSONObject("metadata")?.optString("title").orEmpty()
        .ifBlank { o.optString("name") }.take(384)
    override fun probe(): String {
        val me = JSONObject(String(http.bytes(account.endpoint("api/v2/users/me"), 256 * 1024)))
        mediaRequire(me.has("roles") && me.has("id"), "Wrong server type")
        libraries()
        return account.name
    }
    override fun capabilities() = JSONObject().put("artwork", true).put("home_layout", "libraries")
        .put("bookshelf", true).put("search", true).put("filters", JSONArray()).put("facets", JSONArray())
        .put("sorts", JSONArray(listOf("created_at", "title", "volume")))
        .put("navigation", JSONArray(listOf("series", "readlists", "collections")))

    private fun condition(field: String, value: String) =
        JSONObject().put(field, JSONObject().put("operator", "is").put("value", value))
    /** Only server-side filters are paged. A 48-item page must never become a false last page. */
    private fun list(request: JSONObject, size: Int): JSONObject {
        val mode = request.optString("mode")
        val parent = request.optString("parent_id")
        val library = request.optString("library_id")
        val page = (request.optInt("page", 1) - 1).coerceIn(0, 1000000)
        val paging = "page=$page&size=$size"
        val term = request.optString("q").trim().take(200)
        val series = mode == "series" || parent.startsWith("c-")
        val kind = when {
            series -> "series"
            mode == "readlists" || mode == "collections" -> mode
            else -> "books"
        }
        val query = linkedMapOf<String, Any>()
        if (library.isNotEmpty()) query["library_id"] = KomgaUri.id(library)
        if (term.isNotEmpty()) query["search"] = term
        val data = when {
            mode == "ondeck" -> json("books/ondeck?$paging&" + mediaQuery(query))
            kind in setOf("readlists","collections") -> json("$kind?$paging&" + mediaQuery(query))
            parent.startsWith("r-") -> json("readlists/${KomgaUri.id(parent.drop(2))}/books?$paging")
            parent.startsWith("c-") -> json("collections/${KomgaUri.id(parent.drop(2))}/series?$paging")
            else -> {
                val conditions = JSONArray().put(JSONObject().put("deleted", JSONObject().put("operator","isFalse")))
                if (library.isNotEmpty()) conditions.put(condition("libraryId", library))
                if (parent.isNotEmpty()) {
                    mediaRequire(parent.startsWith("s-"))
                    conditions.put(condition("seriesId", KomgaUri.id(parent.drop(2))))
                }
                if (!series && request.optBoolean("ready")) conditions.put(condition("mediaStatus", "READY"))
                val format = request.optString("format")
                if (!series && format in setOf("PDF","EPUB","DIVINA")) conditions.put(condition("mediaProfile", format))
                val read = request.optString("reading")
                if (read in setOf("READ","IN_PROGRESS","UNREAD")) conditions.put(condition("readStatus", read))
                val search = JSONObject().put("condition", JSONObject().put("allOf", conditions))
                if (term.isNotEmpty()) search.put("fullTextSearch", term)
                val order = when (request.optString("sort")) {
                    "title" -> if (series) "metadata.titleSort" else "metadata.title"
                    "volume" -> if (series) "metadata.titleSort" else "metadata.numberSort"
                    "progress" -> "readProgress.readDate"
                    else -> "createdDate"
                }
                val direction = if (request.optString("direction") == "ASC") "asc" else "desc"
                val sort = when {
                    series && request.optBoolean("sample") -> "&sort=random,asc"
                    term.isNotEmpty() -> ""
                    else -> "&sort=$order,$direction&sort=name,asc"
                }
                json("$kind/list?$paging$sort", search)
            }
        }
        return data.getJSONArray("content").mediaPage(data.getInt("totalElements"), page + 1, "id") {
            if (kind == "books") book(it) else group(it, kind)
        }
    }
    override fun browse(request: JSONObject): JSONObject {
        if (!request.optBoolean("sample")) return list(request, 48)
        mediaRequire(request.optString("parent_id").isEmpty() && request.optString("mode") in setOf("all","series","library"))
        // A stable, filtered index works for both series and books, even on servers that ignore
        // random book sorting. Keep the first page and reuse it whenever the sampled index fits.
        val query = JSONObject(request.toString()).put("page", 1)
        val first = list(query, 48)
        val total = first.getInt("total").coerceIn(0, 1000001)
        val pool = objects(first.getJSONArray("entries"))
        val previous = request.optJSONArray("previous")
        val avoid = (0 until minOf(6, previous?.length() ?: 0)).map { previous!!.optString(it) }.toSet()
        val found = linkedMapOf<String,JSONObject>()
        fun add(item: JSONObject) { found[item.getString("id")] = item }
        if (total <= 48 || request.optString("mode") == "series") pool.shuffled().forEach(::add)
        else {
            val sampled = mutableSetOf<Int>()
            while (sampled.size < 8 && found.keys.count { it !in avoid } < 6) {
                val index = kotlin.random.Random.nextInt(total)
                if (!sampled.add(index)) continue
                if (index < pool.size) add(pool[index])
                else objects(list(query.put("page", index+1), 1).getJSONArray("entries")).forEach(::add)
            }
            if (found.keys.count { it !in avoid } < 6) pool.shuffled().forEach(::add)
        }
        val batch = found.values.sortedBy { it.getString("id") in avoid }.take(6)
        return JSONObject().put("entries", JSONArray(batch)).put("page",1).put("total",batch.size).put("skipped",0)
    }

    /** Ordinary users can write their own client settings. One key per star means that
     * two devices editing different books do not replace each other's lists. */
    fun syncStars(request: JSONObject): JSONObject {
        val settings = json("client-settings/user/list")
        val changes = KomgaStars.merge(request,settings)
        if (changes.patch.length() > 0) {
            val connection = http.open(endpoint("client-settings/user"),json=changes.patch,method="PATCH")
            http.release(connection)
        }
        val additions = JSONArray()
        // Bound the work of opening a shelf. Continue in a new cancellable request.
        val start = request.optInt("offset",0).coerceIn(0,changes.fetch.size)
        var unavailable = 0
        for (id in changes.fetch.drop(start).take(12)) {
            val node = try {
                if (id.startsWith("s-")) group(json("series/"+KomgaUri.id(id.drop(2))),"series") else detail(id)
            } catch (e: MediaServerFailure) {
                if (e.httpStatus !in listOf(403,404)) throw e
                unavailable++
                continue
            }
            mediaRequire(node.getString("id") == id)
            additions.put(node)
        }
        return JSONObject().put("added",additions).put("removed",JSONArray(changes.removed))
            .put("offset",start+unavailable).put("more",changes.fetch.size > start+12)
    }

    override fun home(request: JSONObject): JSONObject {
        val libs = libraries().mediaRows("id") {
            JSONObject().put("id",KomgaUri.id(it.getString("id"))).put("title",title(it))
                .put("collection_type","books").put("has_cover",false)
        }
        val selected = request.optString("library_id").takeIf { id -> libs.any { it.getString("id") == id } }
            ?: libs.singleOrNull()?.getString("id").orEmpty()
        val rows = JSONArray()
        fun shelf(key: String, query: JSONObject, ready: Boolean = true) {
            query.put("library_id",selected).put("ready",ready)
            val items = list(query, 16).getJSONArray("entries")
            if (items.length() > 0) rows.put(JSONObject().put("library", JSONObject().put("id",key)
                .put("title",key).put("shelf",query)).put("items",items))
        }
        if (libs.isNotEmpty()) {
            shelf("Continue reading", JSONObject().put("reading","IN_PROGRESS").put("sort","progress"))
            shelf("Recently added", JSONObject().put("sort","created_at"))
            // A new library may have books but no analysed files yet. Keep the shelf navigable.
            if (rows.length() == 0) shelf("Recently added", JSONObject().put("sort","created_at"), ready=false)
            shelf("Up next", JSONObject().put("mode","ondeck"))
        }
        return JSONObject().put("capabilities",capabilities()).put("libraries",JSONArray(libs))
            .put("library_id",selected).put("latest",rows)
    }

    private fun group(raw: JSONObject, kind: String): JSONObject {
        val prefix = when (kind) { "series" -> "s-"; "readlists" -> "r-"; else -> "c-" }
        val count = raw.optInt("booksCount",raw.optInt("seriesCount",-1))
        return JSONObject().put("id", prefix + KomgaUri.id(raw.getString("id"))).put("title", title(raw))
            .put("container", true).put("has_cover", true).put("child_count",count)
            .put("unread",raw.optInt("booksUnreadCount",-1)).put("shelf_group",kind)
            .put("rtl",raw.optJSONObject("metadata")?.optString("readingDirection").orEmpty())
    }
    fun rawBook(id: String) = json("books/${KomgaUri.id(id)}")
    fun readingDirection(series: String): String =
        json("series/${KomgaUri.id(series)}").optJSONObject("metadata")?.optString("readingDirection").orEmpty()
    fun book(raw: JSONObject): JSONObject {
        val id = KomgaUri.id(raw.getString("id"))
        val m = raw.getJSONObject("media")
        val meta = raw.getJSONObject("metadata")
        val status = m.getString("status")
        val profile = m.optString("mediaProfile")
        val image = profile != "EPUB" || m.optBoolean("epubDivinaCompatible")
        val progress = raw.optJSONObject("readProgress")
        val authors = objects(meta.optJSONArray("authors") ?: JSONArray()).map { it.optString("name") }.distinct().take(3)
        val ready = status == "READY" && !raw.optBoolean("deleted") && profile in setOf("DIVINA","PDF","EPUB")
        val format = if (profile == "DIVINA") "Comic" else profile
        val name = title(raw)
        return JSONObject().put("id","b-$id").put("title",name).put("kind",if (image) "pdf" else "book")
            .put("uri",KomgaUri.book(account.id,id,image)).put("basename", if (image) name else "$name.epub")
            .put("has_cover",ready).put("format",format).put("ready",ready).put("analysis",status)
            .put("author",authors.joinToString(", ").take(192)).put("series_id",raw.optString("seriesId"))
            .put("volume",meta.optString("number")).put("size",raw.optLong("sizeBytes"))
            .put("read_page",progress?.optInt("page") ?: 0).put("completed",progress?.optBoolean("completed") ?: false)
            .put("page_count",m.optInt("pagesCount")).put("read_date",progress?.optString("readDate").orEmpty())
    }
    fun info(request: JSONObject): JSONObject {
        val id = KomgaUri.id(request.getString("scene_id").removePrefix("b-"))
        val raw = rawBook(id)
        val item = book(raw).put("summary",raw.getJSONObject("metadata").optString("summary").take(1200))
        val parent = request.optString("parent_id")
        val prefix = if (parent.startsWith("r-")) "readlists/${KomgaUri.id(parent.drop(2))}/" else ""
        fun nextOrNull() = runCatching { json("${prefix}books/$id/next") }.getOrNull()
        val next = nextOrNull()
        fun add(candidate: JSONObject, alternate: Boolean) {
            val other = book(candidate)
            if (other.getBoolean("ready") && other.getString("id") != item.getString("id"))
                item.put(if (alternate) "alternate" else "next",other)
        }
        fun alternate(other: JSONObject) = other.optString("name").isNotBlank() &&
            other.optString("name") == raw.optString("name") && other.optString("seriesId") == raw.optString("seriesId") &&
            setOf(other.getJSONObject("media").optString("mediaProfile"),item.optString("format")) == setOf("PDF","EPUB")
        if (next != null) {
            if (alternate(next)) {
                add(next,true)
                val following = runCatching { json("${prefix}books/${KomgaUri.id(next.getString("id"))}/next") }.getOrNull()
                if (following != null) add(following,false)
            } else add(next,false)
        }
        // Look for the other format among neighbours in the same series. Never merge identities.
        if (!item.has("alternate") && item.optString("format") in setOf("PDF","EPUB")) {
            val previous = runCatching { json("books/$id/previous") }.getOrNull()
            if (previous != null && alternate(previous)) add(previous,true)
        }
        return JSONObject().put("detail",item)
    }
    override fun detail(id: String) = book(rawBook(id.removePrefix("b-")))
    override fun cover(id: String): URI {
        val path = when (id.take(2)) {
            "s-" -> "series"
            "b-" -> "books"
            "r-" -> "readlists"
            "c-" -> "collections"
            else -> throw MediaServerFailure("Cover unavailable")
        }
        return endpoint("$path/${KomgaUri.id(id.drop(2))}/thumbnail")
    }
    override fun candidates(request: JSONObject): JSONObject = throw MediaServerFailure("Server query unsupported")
    override fun stream(id: String): MediaStreamLink = throw MediaServerFailure("Video unavailable")
}
