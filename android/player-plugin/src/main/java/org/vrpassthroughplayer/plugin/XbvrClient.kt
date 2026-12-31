package org.vrpassthroughplayer.plugin

import org.json.JSONArray
import org.json.JSONObject
import java.net.URI

/** XBVR's read-only scene/list and file APIs. No metadata mutation endpoints are used. */
internal class XbvrClient(private val account: MediaServerAccount, private val http: MediaServerHttp) : MediaLibraryClient {
    override fun capabilities(): JSONObject = MediaLibraryPresentation.landscapePages(MediaLibraryPresentation.capabilities(
        facets = listOf("tags", "performers", "studios"), search = false,
        sorts = listOf("created_at", "title", "date", "rating100"),
        excludes = listOf("tags", "performers", "studios"), tagMatchAll = true))
    private fun get(path: String, body: JSONObject? = null) = JSONObject(String(http.bytes(account.endpoint(path), 4 * 1024 * 1024, body), Charsets.UTF_8))
    private fun scene(id: String): JSONObject {
        mediaRequire(id.matches(Regex("[0-9]{1,20}")))
        return get("api/scene/$id").also { mediaRequire(it.optLong("id") > 0, "Video unavailable") }
    }
    override fun probe(): String { browse(JSONObject()); return "XBVR" }
    override fun browse(request: JSONObject): JSONObject {
        val page = request.optInt("page", 1).coerceIn(1, 100000)
        val body = JSONObject().put("limit", 48).put("offset", (page - 1) * 48).put("isAvailable", true).put("isAccessible", true)
        val sort = mapOf("created_at" to "added", "title" to "title", "date" to "release", "rating100" to "rating")[request.optString("sort", "created_at")]
            ?: throw MediaServerFailure("Server query unsupported")
        mediaRequire(request.optString("q").isBlank(), "Server query unsupported")
        body.put("sort", sort + if (request.optString("direction") == "ASC") "_asc" else "_desc")
        if (request.has("watched")) body.put("isWatched", request.getBoolean("watched"))
        for ((local, remote) in listOf("tags" to "tags", "performers" to "cast", "studios" to "sites")) {
            val values = JSONArray()
            for (negative in listOf(false, true)) {
                val selected = request.optJSONArray((if (negative) "exclude_" else "") + local) ?: JSONArray()
                mediaRequire(selected.length() <= 100)
                for (i in 0 until selected.length()) {
                    val name = selected.getString(i)
                    mediaRequire(name.isNotBlank() && name.length <= 256 && !name.startsWith("!") && !name.startsWith("&"))
                    values.put((if (negative) "!" else if (local == "tags" && request.optBoolean("all_tags", true)) "&" else "") + name)
                }
            }
            body.put(remote, values)
        }
        val data = get("api/scene/list", body)
        return data.getJSONArray("scenes").mediaPage(data.getInt("results"), page, "id", ::summary)
    }
    override fun candidates(request: JSONObject): JSONObject {
        val field = mapOf("tags" to "tags", "performers" to "cast", "studios" to "sites")[request.optString("kind")]
            ?: throw MediaServerFailure("Server query unsupported")
        val all = get("api/scene/filters").getJSONArray(field)
        val q = request.optString("q").take(200)
        val names = (0 until all.length()).map { all.getString(it) }.filter { it.isNotBlank() && it.length <= 256 &&
            !it.startsWith("!") && !it.startsWith("&") && it.contains(q, ignoreCase = true) }.distinct().sorted()
        val page = request.optInt("page", 1).coerceIn(1, 100000)
        return JSONObject().put("entries", JSONArray(names.drop((page - 1) * 48).take(48).map { JSONObject().put("id", it).put("name", it) }))
            .put("total", names.size).put("page", page)
    }
    private fun videos(data: JSONObject) = (data.optJSONArray("file") ?: JSONArray()).objects()
        .filter { it.optString("type") == "video" }.sortedWith(compareByDescending<JSONObject> { it.optInt("video_width") }.thenBy { it.optLong("id") })
    private fun video(data: JSONObject) = videos(data).firstOrNull()
    private fun fileUri(file: JSONObject) = account.endpoint("api/dms/file/${file.getLong("id")}?dnt=1")
    /**
     * The widest file XBVR can still read. A scene keeps listing a file whose volume went away, and
     * the file endpoint then answers 404; the scene's other copies are asked in turn.
     */
    private fun readable(files: List<JSONObject>): JSONObject {
        if (files.size < 2) return files.first()
        for (file in files.take(4)) {
            try { http.release(http.openVideo(fileUri(file), "bytes=0-0")); return file }
            catch (error: MediaServerFailure) { if (error.httpStatus != 404) return file }
        }
        return files.first()
    }
    private fun summary(data: JSONObject): JSONObject {
        val id = data.getLong("id").toString(); val file = video(data) ?: JSONObject()
        val site = data.words("site")
        return MediaLibraryPresentation.still(JSONObject(), id, revision(data.words("cover_url")))
            .put("id", id).put("uri", MediaLibraryUri.scene(account.id, id)).put("title", data.optString("title", "Video").take(256))
            .put("year", data.words("release_date_text").take(4).toIntOrNull() ?: 0)
            .put("studio", if (site.isBlank()) JSONObject() else JSONObject().put("id", site).put("name", site))
            .put("basename", file.optString("filename")).put("duration_ms", (file.optDouble("duration", 0.0) * 1000).toLong().coerceAtLeast(0))
            .put("width", file.optInt("video_width")).put("height", file.optInt("video_height")).put("kind", "video")
            .put("description", data.words("synopsis").take(2000)).put("rating", (data.optDouble("star_rating", 0.0) * 20).toInt())
    }
    override fun detail(id: String): JSONObject {
        val data = scene(id)
        val result = summary(data)
        for ((local, remote) in listOf("tags" to "tags", "performers" to "cast")) {
            result.put(local, JSONArray((data.optJSONArray(remote) ?: JSONArray()).objects().map {
                JSONObject().put("id", it.getString("name")).put("name", it.getString("name"))
            }))
        }
        result.put("studios", JSONArray(listOf(result.getJSONObject("studio")).filter { it.has("id") }))
            .put("backdrops", JSONArray().put(result.getJSONObject("cover_image")))
            .put("images", JSONArray(gallery(data).mapIndexed { index, address -> MediaLibraryPresentation.image(id, "Screenshot", index, revision(address)) }))
            // A person is known here by name, which is no picture address: the portrait is the scene's nth.
            .put("actors", JSONArray(data.optJSONArray("cast").records().mapIndexed { index, person ->
                val face = person.words("image_url")
                JSONObject().put("id", person.words("name")).put("name", person.words("name")).apply {
                    if (web(face)) put("cover_image", MediaLibraryPresentation.image(id, "Performer", index, revision(face)))
                    put("has_cover", has("cover_image"))
                }
            }))
        val markers = (data.optJSONArray("cuepoints") ?: JSONArray()).objects().take(500).map {
            JSONObject().put("title", it.optString("name").take(150)).put("position_ms", (it.optDouble("time_start", 0.0) * 1000).toLong().coerceAtLeast(0))
        }
        return result.put("markers", JSONArray(markers))
    }
    private fun JSONObject.words(key: String): String = if (isNull(key)) "" else optString(key)
    private fun web(address: String) = address.startsWith("http://") || address.startsWith("https://")
    private fun revision(address: String) = Integer.toHexString(address.hashCode())
    /** The scene's stills; XBVR keeps them as a list written into one text field. */
    private fun gallery(data: JSONObject): List<String> =
        runCatching { JSONArray(data.words("images").ifBlank { "[]" }).records() }.getOrDefault(emptyList())
            .filter { it.words("type") == "gallery" }.map { it.words("url") }.filter(::web).distinct().take(40)
    // Fetch through XBVR's image cache, never attach server credentials to a remote image host.
    private fun cached(address: String): URI {
        mediaRequire(web(address), "Cover unavailable")
        return account.endpoint("img/700x/" + address.replace("://", ":/").replace(" ", "%20"))
    }
    override fun cover(id: String): URI = cached(scene(id).words("cover_url"))
    override fun image(id: String, type: String, index: Int, tag: String, width: Int, original: Boolean): URI {
        mediaRequire(tag.length <= 256 && width in 64..1024 && index >= 0, "Invalid server request")
        return when (type) {
            "Primary", "Thumb" -> { mediaRequire(index == 0, "Cover unavailable"); cover(id) }
            "Performer" -> cached(scene(id).optJSONArray("cast").records().getOrNull(index)?.words("image_url").orEmpty())
            "Screenshot" -> cached(gallery(scene(id)).getOrNull(index).orEmpty())
            else -> throw MediaServerFailure("Cover unavailable")
        }
    }
    override fun stream(id: String): MediaStreamLink {
        val data = scene(id)
        val file = videos(data).ifEmpty { throw MediaServerFailure("Video unavailable") }.let(::readable)
        val captions = (data.optJSONArray("file") ?: JSONArray()).objects().filter {
            it.optString("type") == "subtitles" && it.optLong("id") > 0 &&
                it.optString("filename").substringAfterLast('.', "").lowercase() in setOf("srt", "ass", "ssa", "vtt", "smi", "sami", "sub")
        }.distinctBy { it.getLong("id") }.sortedBy { it.optString("filename").lowercase() }.take(8).map { caption ->
            val name = caption.getString("filename")
            MediaSubtitleLink(account.endpoint("api/dms/file/${caption.getLong("id")}?dnt=1"), name.take(150), name.substringAfterLast('.').lowercase())
        }
        val audioFiles = (data.optJSONArray("file") ?: JSONArray()).objects().filter {
            it.optLong("id") > 0 && it.optLong("size") > 0 && it.optString("filename").endsWith(".m4a", true)
        }.associateBy { it.getString("filename") }
        val audio = SidecarAudio.select(file.optString("filename"), audioFiles.keys).map { name ->
            val extra = audioFiles.getValue(name)
            MediaAudioLink(account.endpoint("api/dms/file/${extra.getLong("id")}?dnt=1"),
                extra.getLong("id").toString() + ":" + extra.optLong("size") + ":" + extra.optString("updated_at"), SidecarAudio.title(file.optString("filename"), name))
        }
        return MediaStreamLink(fileUri(file),
            file.getLong("id").toString() + ":" + file.optLong("size") + ":" + file.optString("updated_at"), captions, audio, file.optString("filename"))
    }
}
