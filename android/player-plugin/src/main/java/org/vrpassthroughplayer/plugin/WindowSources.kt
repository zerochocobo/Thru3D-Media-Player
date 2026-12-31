package org.vrpassthroughplayer.plugin

import android.content.ContentProvider
import android.content.ContentValues
import android.database.Cursor
import android.net.Uri
import android.os.Bundle
import android.util.Log
import org.json.JSONArray
import org.json.JSONObject
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.File
import java.util.concurrent.Semaphore
import java.util.zip.GZIPInputStream
import java.util.zip.GZIPOutputStream

/** SMB, DLNA, cloud drives and media servers for the system window. They stay in the immersive app's process: a
 *  drive's login may be renewed in one place only, or the two would sign each other out. The window gets lists
 *  and loopback addresses, never an account. If the system has ended that process, asking starts it again,
 *  without the engine. Only the hybrid test APK registers this, not exported. */
class WindowSources : ContentProvider() {
    private var own: MediaSources? = null
    @Synchronized private fun sources(): MediaSources =
        MediaSources.current ?: own ?: MediaSources({ null }, application = context!!.applicationContext) { _, _ -> }.also { own = it }

    override fun onCreate() = true
    override fun call(method: String, arg: String?, extras: Bundle?): Bundle = Bundle().apply {
        val request = JSONObject(arg ?: "{}")
        val answer = try {
            when (method) {
                "list" -> WindowListing(sources()).list(request)
                "open" -> JSONObject().put("url", open(request.getString("uri")))
                "subtitles" -> JSONObject().put("tracks", JSONArray(sources().sidecarSubtitles(request.getString("uri"), request.getString("url"), SidecarDanmaku()) { false }
                    .map { JSONObject().put("location", it.location).put("title", it.title).put("language", it.language) }))
                "release" -> JSONObject().also { request.getJSONArray("urls").let { urls -> for (i in 0 until urls.length()) sources().releaseMediaStream(urls.getString(i)) } }
                "book" -> JSONObject().put("path", book(request.getString("uri")).path)
                "book_stop" -> JSONObject().also { copying?.cancel() }
                "watched" -> JSONObject().also { watched(request) }
                "cover" -> cover(request)
                else -> throw IllegalArgumentException(method)
            }
        } catch (error: Exception) {
            // Names no address: the message of a failed connection may hold one.
            Log.w("Thru3DWindow", "$method failed: ${error.javaClass.simpleName}")
            JSONObject().put("error", if (WindowListing.login((error as? MediaServerFailure)?.code ?: PlaybackFailure.from(error).reason)) "login" else if (error.message == "BOOK_CACHE_FULL") "full" else "failed")
        }
        putByteArray("answer", pack(answer.toString()))
    }

    @Volatile private var copying: CloudCancellation? = null
    /** A network book as a file; the window reads one book at a time and deletes its file. */
    private fun book(uri: String): File {
        val cancellation = CloudCancellation()
        synchronized(this) { copying?.cancel(); copying = cancellation }
        val directory = File(context!!.cacheDir, BOOKS)
        check(directory.isDirectory || directory.mkdirs())
        directory.listFiles()?.forEach { it.delete() } // of a window that was ended while it read
        var made: File? = null
        try {
            return sources().bookSource(uri, cancellation).use { BookBridge.copy(uri, it, directory, { !cancellation.cancelled }) { file -> made = file } }
        } catch (error: Exception) { made?.delete(); throw error }
    }

    private var viewing = 0L to ""

    /** The window counts its films by the headset's clock, the immersive player by its engine's, which is far behind.
     *  Under the window's own number the reporter would take every later film over there for an older one. */
    @Synchronized private fun watched(request: JSONObject) {
        val number = request.getString("token").toLong()
        if (number < viewing.first) return
        if (number > viewing.first) viewing = number to sources().serverPlaybackToken()
        sources().serverPlayback(request.put("token", viewing.second).toString())
    }

    private fun open(uri: String): String {
        val url = sources().playable(uri)
        // An MP4 with its sound far from its pictures is read in two places in turn. As in the immersive player a
        // few regions of it are then kept; a drive's file is left alone, it may allow no further reader.
        if (!uri.startsWith("cloud://") && url.startsWith("http://127.0.0.1")) Thread({
            val found = Mp4InterleavePolicy.inspectHttp(url)
            if (found.regionCache) sources().enableInterleaveCache(url, found.audioChunks)
        }, "WindowInterleave").start()
        return url
    }

    /** A server's own cached file, or the bytes of a DLNA picture. */
    private fun cover(request: JSONObject): JSONObject {
        if (request.has("url")) {
            val reader = sources().dlnaThumbnail(request.getString("server"), request.getString("url")) ?: return JSONObject()
            val bytes = ByteArrayOutputStream()
            reader.use {
                val part = ByteArray(64 * 1024)
                while (bytes.size() < COVER_MAX) {
                    val count = it.read(bytes.size().toLong(), part, part.size)
                    if (count <= 0) break
                    bytes.write(part, 0, count)
                    if (it.size in 1..bytes.size()) break
                }
            }
            return JSONObject().put("bytes", java.util.Base64.getEncoder().encodeToString(bytes.toByteArray()))
        }
        // The library has five threads and a short queue; a wall of covers must not fill it.
        covers.acquire()
        val answer = try { sources().ask(20_000) { sources().serverRequest(request.put("action", "cover").put("max_width", 512).toString()) } } finally { covers.release() }
        return JSONObject().put("path", JSONObject(answer ?: "{}").optString("path"))
    }

    override fun query(uri: Uri, columns: Array<String>?, where: String?, values: Array<String>?, order: String?): Cursor? = null
    override fun getType(uri: Uri): String? = null
    override fun insert(uri: Uri, values: ContentValues?): Uri? = null
    override fun delete(uri: Uri, where: String?, values: Array<String>?) = 0
    override fun update(uri: Uri, values: ContentValues?, where: String?, arguments: Array<String>?) = 0

    companion object {
        private val covers = Semaphore(3)
        private const val COVER_MAX = 4 * 1024 * 1024
        const val BOOKS = "window-book" // under the cache
        // A binder answer holds a megabyte, a folder can hold thousands of films.
        fun pack(text: String): ByteArray = ByteArrayOutputStream().also { out -> GZIPOutputStream(out).use { it.write(text.toByteArray()) } }.toByteArray()
        fun unpack(bytes: ByteArray): String = GZIPInputStream(ByteArrayInputStream(bytes)).use { it.readBytes().toString(Charsets.UTF_8) }
    }
}

/** One page of any source in one shape: {entries: [{title, place} for a folder, {title, uri, name, duration, cover}
 *  for a film, {title, uri, name, book} for a book], next, error}. A place is what [list] takes to show it; to the window it means nothing. */
internal class WindowListing(private val ask: (Long, String, JSONObject) -> JSONObject?) {
    constructor(sources: MediaSources) : this({ timeout, call, request ->
        sources.ask(timeout) {
            when (call) {
                "smb_servers" -> sources.smbServers()
                "smb" -> sources.smbBrowse(request.getString("server"), request.getString("path"))
                "dlna_servers" -> sources.dlnaServers()
                "dlna_discover" -> sources.dlnaDiscover()
                "dlna" -> sources.dlnaBrowse(request.getString("server"), request.getString("path"))
                "cloud" -> sources.cloudBrowse(request.getString("path"), false, request.optInt("offset"), request.optString("order").ifEmpty { "name_asc" }, request.optString("folder"))
                else -> sources.serverRequest(request.toString())
            }
        }?.let(::JSONObject)
    })

    fun list(place: JSONObject): JSONObject {
        val answer = when (place.getString("source")) {
            "smb" -> smb(place)
            "dlna" -> dlna(place)
            "cloud" -> cloud(place)
            else -> server(place)
        }
        return answer
    }

    private fun get(call: String, request: JSONObject = JSONObject(), timeoutMs: Long = 45_000): JSONObject {
        val answer = ask(timeoutMs, call, request) ?: return JSONObject().put("error", "failed")
        if (answer.optString("state") == "ready") return answer
        return JSONObject().put("error", if (answer.optBoolean("auth_required") || login(answer.optString("error"))) "login" else "failed")
    }
    private fun page(answer: JSONObject, key: String, make: (JSONObject) -> JSONObject?): JSONObject {
        if (answer.has("error")) return answer
        val rows = answer.optJSONArray(key) ?: JSONArray()
        return JSONObject().put("entries", JSONArray((0 until rows.length()).mapNotNull { make(rows.getJSONObject(it)) }))
    }
    private fun folder(title: String, place: JSONObject) = JSONObject().put("title", title).put("place", place)
    private fun film(row: JSONObject, name: String = row.optString("title")): JSONObject? {
        val uri = row.optString("uri")
        if (row.optString("kind") != "video" || !WindowFilm.carries(uri) || !plays(name)) return null
        return JSONObject().put("title", row.optString("title")).put("uri", uri).put("name", name).put("duration", row.optLong("duration_ms").coerceAtLeast(0))
    }

    private fun file(row: JSONObject): JSONObject? {
        val uri = row.optString("uri")
        if (row.optString("kind") != "book") return film(row)
        return if (WindowFilm.carries(uri)) JSONObject().put("title", row.optString("title")).put("uri", uri).put("name", row.optString("title")).put("book", true) else null
    }

    private fun smb(place: JSONObject): JSONObject {
        val server = place.optString("server")
        if (server.isEmpty()) return page(get("smb_servers"), "servers") {
            folder(it.optString("name").ifEmpty { it.optString("host") }, JSONObject().put("source", "smb").put("server", it.getString("id")).put("path", ""))
        }
        return page(get("smb", place), "entries") { row ->
            if (row.optBoolean("container")) folder(row.getString("title"), JSONObject().put("source", "smb").put("server", server).put("path", row.getString("id"))) else file(row)
        }
    }

    private fun dlna(place: JSONObject): JSONObject {
        val server = place.optString("server")
        if (server.isEmpty()) return page(get("dlna_discover"), "servers") {
            folder(it.optString("name"), JSONObject().put("source", "dlna").put("server", it.getString("id")).put("path", "0"))
        }
        return page(get("dlna", place), "entries") { row ->
            if (row.optBoolean("container")) folder(row.getString("title"), JSONObject().put("source", "dlna").put("server", server).put("path", row.getString("id")))
            else film(row)?.apply { row.optString("cover").takeIf { it.isNotEmpty() }?.let { put("cover", JSONObject().put("server", server).put("url", it)) } }
        }
    }

    private fun cloud(place: JSONObject): JSONObject {
        val answer = get("cloud", place.put("path", place.optString("path")), 60_000)
        return page(answer, "entries") { row ->
            if (row.optBoolean("container")) folder(row.getString("title"), JSONObject().put("source", "cloud").put("path", row.getString("id")).put("folder", row.optString("cloud_id")))
            else file(row)
        }.apply {
            val next = answer.optInt("next_offset", -1)
            if (next > place.optInt("offset")) put("next", JSONObject(place.toString()).put("offset", next))
        }
    }

    private fun server(place: JSONObject): JSONObject {
        val id = place.optString("server")
        fun at(vararg more: Pair<String, Any>) = JSONObject().put("source", "server").put("server", id).put("provider", place.optString("provider")).apply { more.forEach { put(it.first, it.second) } }
        if (id.isEmpty()) return page(get("server", JSONObject().put("action", "servers")), "servers") { row ->
            // A Komga server has books.
            if (row.optString("provider") == "komga") null
            else folder(row.optString("name"), JSONObject().put("source", "server").put("server", row.getString("id")).put("provider", row.optString("provider")))
        }
        val request = JSONObject().put("server_id", id)
        val number = place.optInt("page", 1)
        if (!place.has("library") && !place.has("query")) {
            val home = get("server", JSONObject(request.toString()).put("action", "home").put("library_id", ""))
            val libraries = home.optJSONArray("libraries")
            if (home.has("error") || libraries != null && libraries.length() > 0) return page(home, "libraries") { row ->
                folder(row.optString("title"), at("library" to row.getString("id"), "type" to row.optString("collection_type"))).apply { picture(row, id)?.let { put("cover", it) } }
            }
        }
        // Without libraries the server is one list, newest first; the ones that have them list by title.
        request.put("action", "browse").put("page", number).put("q", "").put("library_id", place.optString("library"))
        val kind = place.optString("kind")
        val episodes = place.optString("provider") == "emby" && kind in setOf("Series", "Season") // in the order of the show
        if (place.has("library") && !episodes) request.put("sort", "title").put("direction", "ASC") else request.put("sort", "created_at").put("direction", "DESC")
        if (place.has("parent")) {
            request.put("mode", "folders").put("parent_id", place.getString("parent"))
            if (kind in setOf("Series", "Season")) request.put("parent_type", kind).put("series_id", place.optString("series"))
        } else if (place.has("library")) request.put("mode", "library").put("collection_type", place.optString("type"))
        // The rest of a list that was open in the immersive app.
        place.optJSONObject("query")?.let { sent -> sent.keys().forEach { request.put(it, sent.get(it)) }; request.put("page", number) }
        val answer = get("server", request)
        val all = page(answer, "entries") { row ->
            val made = if (row.optBoolean("container")) folder(row.optString("title"), at("library" to place.optString("library"), "parent" to row.getString("id"), "kind" to row.optString("type"),
                    "series" to if (row.optString("type") == "Season") row.optString("series_id").ifEmpty { if (kind == "Series") place.getString("parent") else "" } else ""))
                // The file's name says how a 3D film is packed; not every server gives it.
                else film(row, row.optString("basename").ifEmpty { row.optString("title") })?.apply {
                    if (answer.optString("provider", place.optString("provider")) in setOf("emby", "jellyfin")) {
                        val position = row.optLong("position_ms")
                        val duration = row.optLong("duration_ms")
                        if (position > 0 && (duration <= 0 || position < duration)) put("position_ms", position)
                    }
                    listOf("episode_number", "special_number", "search_episode").map { row.optInt(it) }.firstOrNull { it > 0 }?.let { episode ->
                        val special = row.optInt("season_number", row.optInt("search_season", -1)) == 0
                        put("title", (if (special) "S00E%02d  ".format(java.util.Locale.ROOT, episode) else "$episode. ") + row.optString("title"))
                    }
                }
            made?.apply { picture(row, id)?.let { put("cover", it) } }
        }
        val listed = answer.optJSONArray("entries")?.length() ?: 0
        if (listed > 0 && (answer.optBoolean("total_open") || number * PAGE < answer.optInt("total"))) all.put("next", JSONObject(place.toString()).put("page", number + 1))
        return all
    }
    private fun picture(row: JSONObject, server: String): JSONObject? {
        if (!row.optBoolean("has_cover", row.optString("kind") == "video")) return null
        val image = row.optJSONObject("cover_image")
        val request = JSONObject().put("server_id", server).put("scene_id", image?.optString("id") ?: row.getString("id"))
        if (image != null) for (key in listOf("image_type", "image_index", "image_tag")) request.put(key, image.opt(key))
        return request
    }

    companion object {
        private const val PAGE = 48 // of every media server client
        private val logins = setOf("Server authentication required", "cloud_login_required", "login_required", "smb_login_required")
        fun login(error: String) = error in logins
        /** Discs and Insta360 and DJI recordings need the immersive player. */
        fun plays(name: String) = name.substringAfterLast('.', "").lowercase() !in setOf("iso", "insv", "lrv", "osv")
    }
}
