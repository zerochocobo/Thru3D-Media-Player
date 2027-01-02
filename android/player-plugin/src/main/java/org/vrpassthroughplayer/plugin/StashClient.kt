package org.vrpassthroughplayer.plugin

import org.json.JSONArray
import org.json.JSONObject
import java.net.URI
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit

/**
 * Stash keeps several files under one scene and streams only the one it calls primary (issue 39: "only the first
 * file plays"). Its interface has no other way to another file than making that one primary, which is what its own
 * page offers as "Make primary". So the file is lent the place while it plays, and the scene gets its own back after.
 */
internal object StashPrimary {
    private class Lent(val own: String, val shown: String)
    private val lent = HashMap<String, Lent>()
    private val playing = HashMap<String, Int>()
    private val later = Executors.newSingleThreadScheduledExecutor { Thread(it, "Thru3DStashPrimary").apply { isDaemon = true } }
    /** A film reopened at once (2D to 3D, another version) must not change the server twice in between. */
    internal var restoreAfterMs = 3000L

    private fun key(account: MediaServerAccount, scene: String) = account.id + "/" + scene
    /** The scene's own primary file, where [now] is the one the server names. Someone else's later choice stands. */
    @Synchronized fun own(account: MediaServerAccount, scene: String, now: String): String =
        lent[key(account, scene)]?.takeIf { it.shown == now }?.own ?: now
    /** Makes [wanted] the file that is streamed. [primary] asks the server, [choose] tells it. */
    @Synchronized fun show(account: MediaServerAccount, scene: String, wanted: String, primary: () -> String, choose: (String) -> Unit) {
        val now = primary(); val own = own(account, scene, now)
        if (now != wanted) choose(wanted)
        if (own == wanted) lent.remove(key(account, scene)) else lent[key(account, scene)] = Lent(own, wanted)
    }
    /** A loan the server no longer shows is over: given back, or changed there by someone else. */
    @Synchronized fun settle(account: MediaServerAccount, scene: String, now: String) { if (lent[key(account, scene)]?.shown != now) lent.remove(key(account, scene)) }
    /** The file to give the place back to, while another one has it. */
    @Synchronized fun owed(account: MediaServerAccount, scene: String): String = lent[key(account, scene)]?.own.orEmpty()
    /** On the PC every request is a process of its own. What one of them lent is told to the next. */
    @Synchronized fun loan(account: MediaServerAccount, scene: String): JSONObject? =
        lent[key(account, scene)]?.let { JSONObject().put("scene", scene).put("own", it.own).put("shown", it.shown) }
    @Synchronized fun adopt(account: MediaServerAccount, loan: JSONObject) {
        lent[key(account, loan.getString("scene"))] = Lent(loan.getString("own"), loan.getString("shown"))
    }

    @Synchronized fun hold(account: MediaServerAccount, scene: String) { playing.merge(key(account, scene), 1, Int::plus) }
    @Synchronized fun release(account: MediaServerAccount, scene: String) {
        val name = key(account, scene)
        val left = (playing[name] ?: return) - 1
        if (left > 0) { playing[name] = left; return }
        playing.remove(name)
        if (lent.containsKey(name)) later.schedule({ giveBack(account, scene) }, restoreAfterMs, TimeUnit.MILLISECONDS)
    }
    @Synchronized private fun giveBack(account: MediaServerAccount, scene: String) {
        val name = key(account, scene)
        if (playing.containsKey(name)) return
        val loan = lent.remove(name) ?: return
        runCatching { MediaServerHttp(account, 5000, 5000).use { StashClient(account, it).makePrimary(scene, loan.own, loan.shown) } }
    }
}

internal class StashClient(private val account: MediaServerAccount, private val http: MediaServerHttp) : MediaLibraryClient {
    override fun capabilities(): JSONObject = MediaLibraryPresentation.landscapePages(MediaLibraryPresentation.capabilities(
        facets = listOf("tags", "performers", "studios"),
        filters = listOf("watched", "min_duration", "min_rating", "resolution"),
        sorts = listOf("created_at", "title", "date", "duration", "rating100", "random"),
        excludes = listOf("tags", "performers", "studios"), tagMatchAll = true, descendants = true))
        .put("favorite_people", true)
    fun query(query: String, variables: JSONObject = JSONObject()): JSONObject {
        val raw = http.bytes(account.endpoint("graphql"), 4 * 1024 * 1024,
            JSONObject().put("query", query).put("variables", variables))
        val body = try { JSONObject(String(raw, Charsets.UTF_8)) } catch (_: Exception) { throw MediaServerFailure("Invalid server response") }
        mediaRequire(body.optJSONArray("errors")?.length().let { it == null || it == 0 }, "Server query unsupported")
        return body.optJSONObject("data") ?: throw MediaServerFailure("Invalid server response")
    }
    private fun unsupported(error: MediaServerFailure) =
        error.code == "Server query unsupported" || error.httpStatus in setOf(400, 422)
    /** Asks with every field first and, on a Stash too old for some of them, with fewer. What worked is remembered,
     * unless the refusal may have had another cause: an unknown field is refused with a status of its own. */
    private fun <T> asking(read: (Int) -> T): T {
        var level = known[account.base] ?: 0
        var certain = true
        while (true) {
            try { return read(level).also { if (certain) known[account.base] = level } }
            catch (error: MediaServerFailure) {
                if (level >= OLDEST || !unsupported(error)) throw error
                if (error.httpStatus == 0) certain = false
            }
            level++
        }
    }
    override fun probe(): String {
        val data = query("query { version { version } findScenes(filter: {per_page: 1}) { count } }")
        return data.optJSONObject("version")?.optString("version", "") ?: ""
    }
    /** Everything the first page shows, in one question. */
    override fun home(request: JSONObject): JSONObject = asking { level ->
        val fields = summaryFields(level)
        val data = query("query Home { newest: findScenes(filter: {per_page: 24, sort: \"created_at\", direction: DESC}) { count scenes { $fields } }" +
            (if (level >= NO_HISTORY) "" else
                " opened: findScenes(filter: {per_page: 32, sort: \"last_played_at\", direction: DESC}, scene_filter: {play_count: {value: 0, modifier: GREATER_THAN}}) { scenes { $fields } }" +
                " begun: findScenes(filter: {per_page: 32, sort: \"updated_at\", direction: DESC}, scene_filter: {resume_time: {value: 0, modifier: GREATER_THAN}}) { scenes { $fields } }") +
            (if (level >= NO_GROUPS) "" else " groups: findGroups(filter: {per_page: 1, sort: \"created_at\", direction: DESC}) { count groups { id updated_at } }") + " }")
        fun rows(name: String) = data.optJSONObject(name)?.optJSONArray("scenes")?.mediaRows("id", ::summary).orEmpty()
        val newest = rows("newest")
        val libraries = JSONArray()
        data.optJSONObject("groups")?.optJSONArray("groups").records().firstOrNull()?.let { newest ->
            libraries.put(JSONObject().put("id", GROUPS).put("title", "Collections").put("collection_type", "boxsets").put("has_cover", true)
                .put("cover_image", MediaLibraryPresentation.image(mediaId(newest.getString("id")), "Group", 0, newest.words("updated_at"))))
        }
        JSONObject().put("capabilities", capabilities()).put("total", data.getJSONObject("newest").getInt("count"))
            .put("recent", JSONArray(newest.take(4)))
            .put("latest", JSONArray().put(JSONObject().put("library", JSONObject().put("id", "").put("title", "")).put("items", JSONArray(newest))))
            // A play is counted only once enough was watched, so a film may have a place and no date yet.
            .put("recent_opened", JSONArray((rows("opened") + rows("begun")).distinctBy { it.getString("id") }.take(32)))
            .put("resume", JSONArray()).put("libraries", libraries).put("library_id", "")
    }
    override fun browse(request: JSONObject): JSONObject {
        if (request.optString("mode") == "people") return favoritePeople(request)
        if (request.optString("library_id") == GROUPS && request.optString("parent_id").isEmpty()) return groups(request)
        val vars = variables(request)
        val found = asking { level ->
            query("query Browse(\$page: FindFilterType, \$criteria: SceneFilterType) { findScenes(filter: \$page, scene_filter: \$criteria) { count scenes { ${summaryFields(level)} } } }", vars)
        }.getJSONObject("findScenes")
        return found.getJSONArray("scenes").mediaPage(found.getInt("count"), vars.getJSONObject("page").getInt("page"), "id", ::summary)
    }
    private fun groups(request: JSONObject): JSONObject {
        val vars = variables(request); val page = vars.getJSONObject("page"); val criteria = vars.getJSONObject("criteria")
        for ((ours, theirs) in mapOf("title" to "name", "rating100" to "rating")) if (page.getString("sort") == ours) page.put("sort", theirs)
        for (key in listOf("play_count", "resolution", "groups")) criteria.remove(key)
        val found = query("query Groups(\$page: FindFilterType, \$criteria: GroupFilterType) { findGroups(filter: \$page, group_filter: \$criteria) { count groups { id name updated_at rating100 front_image_path scene_count(depth: -1) } } }", vars)
            .getJSONObject("findGroups")
        return found.getJSONArray("groups").mediaPage(found.getInt("count"), page.getInt("page"), "id") { group ->
            val id = mediaId(group.getString("id"))
            JSONObject().put("id", id).put("kind", "container").put("container", true).put("type", "BoxSet")
                .put("title", group.words("name").take(256).ifBlank { "Video" }).put("child_count", group.optInt("scene_count", -1))
                .put("rating", group.optInt("rating100")).put("has_cover", true)
                .put("cover_image", MediaLibraryPresentation.image(id, "Group", 0, group.words("updated_at")))
        }
    }
    /** All of them at once: a page that begins after the last one listed could skip people once a star is taken off. */
    private fun favoritePeople(request: JSONObject): JSONObject {
        val page = request.optInt("page", 1)
        val all = query("query Starred(\$q: String) { findPerformers(filter: {q: \$q, per_page: -1, sort: \"name\", direction: ASC}, performer_filter: {filter_favorites: true}) { performers { $PERSON } } }",
            JSONObject().put("q", request.optString("q").take(200))).getJSONObject("findPerformers").getJSONArray("performers")
        return (if (page == 1) all else JSONArray()).mediaPage(all.length(), page, "id", ::personNode)
    }
    private fun personNode(person: JSONObject): JSONObject {
        val id = mediaId(person.getString("id")); val name = person.words("name").take(256)
        return JSONObject().put("id", id).put("kind", "person").put("name", name).put("title", name)
            .put("favorite", person.optBoolean("favorite")).portrait(person)
    }
    /** Stash marks its own silhouette with this; the initial on the card says more. */
    private fun JSONObject.portrait(person: JSONObject): JSONObject {
        val face = person.words("image_path")
        if (face.isNotBlank() && !face.contains("default=true"))
            put("cover_image", MediaLibraryPresentation.image(person.optString("id"), "Performer", 0, Integer.toHexString(face.substringBefore('?').hashCode()) + revision(face)))
        return put("has_cover", has("cover_image"))
    }
    /** A signed address differs every time it is asked for; only the picture's own date may count as a change. */
    private fun revision(address: String): String = Regex("[?&]t=([0-9]{1,20})").find(address)?.groupValues?.get(1)?.let { "-$it" }.orEmpty()
    override fun person(request: JSONObject): JSONObject = JSONObject().put("person", personNode(
        query("query Person(\$id: ID!) { findPerformer(id: \$id) { $PERSON } }", JSONObject().put("id", mediaId(request.getString("scene_id"))))
            .optJSONObject("findPerformer") ?: throw MediaServerFailure("Video unavailable")))
    /** Stash has stars for performers, not for films: those stay on the headset. */
    override fun favorite(request: JSONObject): JSONObject {
        val id = mediaId(request.getString("scene_id")); val selected = request.getBoolean("favorite")
        val person = query("mutation Star(\$id: ID!, \$favorite: Boolean) { performerUpdate(input: {id: \$id, favorite: \$favorite}) { id favorite } }",
            JSONObject().put("id", id).put("favorite", selected)).optJSONObject("performerUpdate") ?: throw MediaServerFailure("Server query unsupported")
        return JSONObject().put("scene_id", id).put("favorite", person.optBoolean("favorite", selected))
    }
    override fun candidates(request: JSONObject): JSONObject {
        val kind = request.optString("kind", "tags")
        mediaRequire(kind in setOf("tags", "performers", "studios"))
        val method = mapOf("tags" to "findTags", "performers" to "findPerformers", "studios" to "findStudios").getValue(kind)
        val page = request.optInt("page", 1).coerceIn(1, 100000)
        val vars = JSONObject().put("filter", JSONObject().put("q", request.optString("q").take(200)).put("page", page)
            .put("per_page", 48).put("sort", "name").put("direction", "ASC"))
        val result = query("query Candidates(\$filter: FindFilterType) { $method(filter: \$filter) { count $kind { id name scene_count } } }", vars).getJSONObject(method)
        val rows = result.getJSONArray(kind).objects().map { JSONObject().put("id", it.getString("id")).put("name", it.words("name")).put("count", it.optInt("scene_count", -1)) }
        return JSONObject().put("entries", JSONArray(rows)).put("total", result.getInt("count")).put("page", page)
    }
    fun rawScene(id: String): JSONObject {
        mediaId(id)
        return query("query Scene(\$id: ID!) { findScene(id: \$id) { $PLAIN details tags { id name } performers { id name } scene_markers { id title seconds } paths { stream screenshot } } }",
            JSONObject().put("id", id)).optJSONObject("findScene") ?: throw MediaServerFailure("Video unavailable")
    }
    private fun pictured(id: String): JSONObject = asking { level ->
        val (face, still) = if (level >= NO_PICTURES) "" to "" else " image_path" to " screenshot"
        query("query Detail(\$id: ID!) { findScene(id: \$id) { ${summaryFields(level)} details tags { id name } performers { id name$face } scene_markers { id title seconds$still } } }",
            JSONObject().put("id", mediaId(id)))
    }.optJSONObject("findScene") ?: throw MediaServerFailure("Video unavailable")
    override fun detail(id: String): JSONObject {
        val scene = pictured(id)
        val people = scene.optJSONArray("performers").records()
        val studio = scene.optJSONObject("studio")
        val result = summary(scene).put("description", scene.words("details").take(2000))
            .put("tags", scene.optJSONArray("tags") ?: JSONArray())
            // What the filters and the on-device favorites keep: no picture addresses.
            .put("performers", JSONArray(people.map { JSONObject().put("id", it.optString("id")).put("name", it.words("name")) }))
            .put("studios", JSONArray(listOfNotNull(studio)))
        result.put("backdrops", JSONArray().put(result.getJSONObject("cover_image")))
        result.put("actors", JSONArray(people.map { person ->
            JSONObject().put("id", person.optString("id")).put("name", person.words("name")).portrait(person)
        }))
        val markers = JSONArray()
        for (m in scene.optJSONArray("scene_markers").records().take(500)) {
            val seconds = m.optDouble("seconds", -1.0); val number = m.optString("id").toIntOrNull()
            if (seconds.isFinite() && seconds >= 0 && seconds <= 2147483) markers.put(JSONObject().put("title", m.words("title").take(150)).put("position_ms", (seconds * 1000).toLong()).apply {
                if (number != null && m.words("screenshot").isNotBlank()) put("image", MediaLibraryPresentation.image(result.getString("id"), "Chapter", number, result.optString("updated")))
            })
        }
        result.put("markers", markers)
        val files = films(scene)
        if (files.size > 1) choices(result, files)
        return result
    }
    /** The files of one scene: cuts of the same film are versions to pick from, different ones follow each other. */
    private fun choices(result: JSONObject, files: List<JSONObject>) {
        val id = result.getString("id"); val title = result.getString("title")
        val own = ownFile(id, files); val same = sameFilm(files)
        val names = files.groupingBy { it.words("basename") }.eachCount()
        fun node(file: JSONObject): JSONObject {
            val source = file.getString("id"); val name = file.words("basename")
            // The scene's own file keeps the plain address: what was watched before stays with it.
            return JSONObject().put("id", id).put("source_id", source).put("uri", MediaLibraryUri.scene(account.id, id, if (source == own) "" else source))
                .put("title", title).put("basename", name).put("duration_ms", length(file))
                .put("width", file.optInt("width")).put("height", file.optInt("height"))
                .put("markers", if (same || source == own) result.getJSONArray("markers") else JSONArray())
        }
        if (same) {
            result.put("versions", JSONArray(files.take(MAX_FILES).map { file ->
                val name = file.words("basename"); val folder = file.words("path").trimEnd('/', '\\').dropLast(name.length).trimEnd('/', '\\').substringAfterLast('/').substringAfterLast('\\')
                node(file).put("version_name", (if ((names[name] ?: 0) > 1 && folder.isNotBlank()) folder else name).take(150).ifBlank { "Video" })
                    .put("default_version", file.getString("id") == own)
            }))
            return
        }
        val ordered = files.sortedWith { a, b -> CloudSortedPages.natural(a.words("basename"), b.words("basename")) }.take(MAX_FILES)
        result.put("parts", JSONArray(ordered.mapIndexed { index, file ->
            node(file).put("part_number", index + 1).put("part_label", "#${index + 1}").put("kind", "video")
                .put("position_ms", if (file.getString("id") == own) result.optLong("position_ms") else 0L)
        })).put("part_index", ordered.indexOfFirst { it.getString("id") == own }.coerceAtLeast(0))
    }
    private fun films(scene: JSONObject) = scene.optJSONArray("files").records().filter { it.words("id").isNotBlank() }
    private fun length(file: JSONObject): Long = (file.optDouble("duration", 0.0).takeIf { it.isFinite() } ?: 0.0).times(1000).toLong().coerceAtLeast(0)
    private fun sameFilm(files: List<JSONObject>): Boolean {
        val longest = files.maxOf(::length)
        return longest - files.minOf(::length) <= maxOf(2000L, longest / 100)
    }
    /** Stash lists the primary file first. */
    private fun ownFile(scene: String, files: List<JSONObject>) = StashPrimary.own(account, scene, files.first().getString("id"))
    private fun summary(scene: JSONObject): JSONObject {
        val id = mediaId(scene.getString("id"))
        val files = films(scene)
        // The address without a file plays the primary one, so that is the one described.
        val own = if (files.size > 1) ownFile(id, files) else ""
        val file = files.firstOrNull { it.getString("id") == own } ?: files.firstOrNull() ?: JSONObject()
        val duration = length(file)
        return MediaLibraryPresentation.still(JSONObject(), id, scene.words("updated_at")).put("id", id).put("uri", MediaLibraryUri.scene(account.id, id))
            .put("title", scene.words("title").take(256).ifBlank { file.optString("basename", "Video") })
            .put("year", scene.words("date").take(4).toIntOrNull() ?: 0)
            .put("basename", file.optString("basename")).put("duration_ms", duration)
            .put("width", file.optInt("width")).put("height", file.optInt("height"))
            .put("rating", scene.optInt("rating100")).put("studio", scene.optJSONObject("studio") ?: JSONObject())
            .put("updated", scene.optString("updated_at")).put("kind", "video")
            .apply {
                if (files.size > 1 && !sameFilm(files)) put("part_count", files.size)
                if (!scene.has("play_count")) return@apply // A Stash that does not tell.
                val place = scene.optDouble("resume_time", 0.0).takeIf { it.isFinite() && it > 0 } ?: 0.0
                put("position_ms", (place * 1000).toLong().coerceAtMost(if (duration > 0) duration else Long.MAX_VALUE))
                put("watched", scene.optInt("play_count") > 0)
                val played = scene.words("last_played_at").takeIf { it.isNotBlank() }
                    ?.let { runCatching { java.time.OffsetDateTime.parse(it).toInstant().toEpochMilli() }.getOrNull() }
                // A place without a date leaves the date out: anything watched here is then newer.
                if (played != null && played in 1L..System.currentTimeMillis() + 60000L) put("server_played_ms", played)
            }
    }
    override fun cover(id: String): URI {
        val link = rawScene(id).getJSONObject("paths").optString("screenshot")
        mediaRequire(link.isNotBlank(), "Cover unavailable")
        return account.endpoint("").resolve(link)
    }
    /** The short moving preview, where the server's owner had such pictures made. */
    private fun moving(id: String): URI {
        val link = query("query Moving(\$id: ID!) { findScene(id: \$id) { paths { webp } } }", JSONObject().put("id", mediaId(id)))
            .optJSONObject("findScene")?.optJSONObject("paths")?.words("webp").orEmpty()
        mediaRequire(link.isNotBlank(), "Cover unavailable")
        return account.endpoint("").resolve(link)
    }
    override fun image(id: String, type: String, index: Int, tag: String, width: Int, original: Boolean): URI {
        mediaRequire(tag.length <= 256 && width in 64..1024 && index >= 0, "Invalid server request")
        if (type in setOf("Primary", "Thumb")) { mediaRequire(index == 0, "Cover unavailable"); return if (original) moving(id) else cover(id) }
        val which = JSONObject().put("id", mediaId(id))
        val link = when (type) {
            "Group" -> return groupPicture(which)
            "Performer" -> query("query Face(\$id: ID!) { findPerformer(id: \$id) { image_path } }", which)
                .optJSONObject("findPerformer")?.words("image_path")
            "Chapter" -> query("query Stills(\$id: ID!) { findScene(id: \$id) { scene_markers { id screenshot } } }", which)
                .optJSONObject("findScene")?.optJSONArray("scene_markers").records().firstOrNull { it.optString("id") == index.toString() }?.words("screenshot")
            else -> null
        }.orEmpty()
        mediaRequire(link.isNotBlank(), "Cover unavailable")
        return account.endpoint("").resolve(link)
    }
    /** A group's front, or the still of its first film where nobody gave it one. */
    private fun groupPicture(which: JSONObject): URI {
        val front = query("query Front(\$id: ID!) { findGroup(id: \$id) { front_image_path } }", which).optJSONObject("findGroup")?.words("front_image_path").orEmpty()
        val link = if (front.isNotBlank() && !front.contains("default=true")) front else
            query("query First(\$id: ID!) { findScenes(filter: {per_page: 1, sort: \"group_scene_number\", direction: ASC}, scene_filter: {groups: {value: [\$id], modifier: INCLUDES, depth: -1}}) { scenes { paths { screenshot } } } }", which)
                .getJSONObject("findScenes").optJSONArray("scenes").records().firstOrNull()?.optJSONObject("paths")?.words("screenshot").orEmpty()
        mediaRequire(link.isNotBlank(), "Cover unavailable")
        return account.endpoint("").resolve(link)
    }
    override fun <T> readImage(id: String, type: String, index: Int, tag: String, width: Int, read: (URI) -> T): T {
        val address = image(id, type, index, tag, width)
        // For a marker still nobody generated, Stash answers with a PNG that says so; its real stills are JPEG.
        if (type == "Chapter") {
            val answer = http.open(address)
            val drawn = try { answer.contentType.orEmpty().startsWith("image/png", true) } finally { http.release(answer) }
            mediaRequire(!drawn, "Cover unavailable")
        }
        return read(address)
    }
    override fun coverFallback(id: String): MediaCover? {
        mediaId(id)
        val paths = query("query Cover(\$id: ID!) { findScene(id: \$id) { paths { vtt } } }", JSONObject().put("id", id))
            .optJSONObject("findScene")?.optJSONObject("paths") ?: return null
        val link = paths.optString("vtt")
        if (link.isBlank()) return null
        val vtt = account.endpoint("").resolve(link)
        return spriteCover(vtt, String(http.bytes(vtt, 512 * 1024), Charsets.UTF_8))
    }
    /** Seek-bar stills: the sprite sheet Stash made for its own player. */
    override fun preview(request: JSONObject): JSONObject {
        val id = mediaId(request.getString("scene_id")); val source = request.optString("source_id")
        val position = request.optLong("position_ms").coerceAtLeast(0)
        mediaRequire(source.length <= MediaLibraryUri.SOURCE_MAX, "Invalid server request")
        val key = "${account.id}/stash/$id/$source"
        val stills = (MediaServerPreview.known(key) ?: (sprite(id, source) ?: MediaServerPreview.None).also { MediaServerPreview.remember(key, it) })
            as? Sprite ?: return MediaServerPreview.unavailable()
        var index = stills.starts.binarySearch(position)
        if (index < 0) index = (-index - 2).coerceAtLeast(0)
        val still = stills.cells[index]; val address = still.uri.toASCIIString()
        val sheet = MediaServerPreview.tile(key + address) ?: http.bytes(still.uri, 16 * 1024 * 1024).also { MediaServerPreview.rememberTile(key + address, it) }
        return MediaServerPreview.frame(index, stills.cells.size, stills.starts[index],
            if (index + 1 < stills.starts.size) stills.starts[index + 1] else maxOf(stills.end, stills.starts[index] + 1),
            MediaServerPreview.crop(sheet, still.x, still.y, still.width, still.height))
    }
    private fun sprite(id: String, source: String): Sprite? {
        val scene = query("query Stills(\$id: ID!) { findScene(id: \$id) { files { id duration } paths { vtt } } }", JSONObject().put("id", id)).optJSONObject("findScene") ?: return null
        val files = films(scene)
        // The sheet is the primary file's; another cut of the same length shows the same moments.
        if (files.isEmpty() || (source.isNotEmpty() && source != files.first().getString("id") && !sameFilm(files))) return null
        val link = scene.optJSONObject("paths")?.words("vtt").orEmpty()
        if (link.isBlank()) return null
        val vtt = account.endpoint("").resolve(link)
        if (!account.accepts(vtt)) return null
        val text = try { String(http.bytes(vtt, 2 * 1024 * 1024), Charsets.UTF_8) } catch (error: MediaServerFailure) {
            if (error.httpStatus == 404) return null // None was generated.
            throw error
        }
        return spriteSheet(vtt, text)
    }
    override fun stream(id: String): MediaStreamLink = stream(id, "")
    override fun stream(id: String, sourceId: String): MediaStreamLink {
        mediaId(id)
        val which = JSONObject().put("id", id)
        val data = asking { level ->
            query("query Stream(\$id: ID!) { findScene(id: \$id) { $FILES paths { stream } }" + (if (level >= NO_HISTORY) "" else " configuration { ui }") + " }", which)
        }
        val scene = data.optJSONObject("findScene") ?: throw MediaServerFailure("Video unavailable")
        val files = films(scene)
        val link = account.endpoint("").resolve(scene.getJSONObject("paths").getString("stream"))
        mediaRequire(link.path.endsWith("/stream"), "Original stream unavailable")
        if (files.isEmpty()) { // None named, so none to choose from: the address plays what it always played.
            mediaRequire(sourceId.isEmpty(), "Video unavailable")
            val file = scene.optJSONArray("files")?.optJSONObject(0) ?: JSONObject()
            return MediaStreamLink(link, id + ":" + file.optLong("size") + ":" + file.words("basename"), basename = file.words("basename"))
        }
        val now = files.first().getString("id"); val own = ownFile(id, files)
        val file = files.firstOrNull { it.getString("id") == sourceId.ifEmpty { own } } ?: throw MediaServerFailure("Video unavailable")
        val wanted = file.getString("id")
        if (wanted != now) StashPrimary.show(account, id, wanted, { primary(id) }) { choose(id, it) } else StashPrimary.settle(account, id, now)
        // The file, not the scene: a new play count or star must not read as another film.
        return MediaStreamLink(link, wanted + ":" + file.optLong("size") + ":" + file.words("basename"), basename = file.words("basename"),
            playback = activity(id, wanted, data.optJSONObject("configuration")?.optJSONObject("ui"), length(file), wanted == own || sameFilm(files)))
    }
    private fun primary(id: String): String = films(query("query Primary(\$id: ID!) { findScene(id: \$id) { files { id } } }", JSONObject().put("id", mediaId(id)))
        .optJSONObject("findScene") ?: throw MediaServerFailure("Video unavailable")).firstOrNull()?.getString("id") ?: throw MediaServerFailure("Video unavailable")
    private fun choose(id: String, file: String) {
        query("mutation Primary(\$id: ID!, \$file: ID!) { sceneUpdate(input: {id: \$id, primary_file_id: \$file}) { id } }", JSONObject().put("id", mediaId(id)).put("file", mediaId(file)))
    }
    /** Gives a scene its own file back, unless the primary file was changed elsewhere in the meantime. */
    fun makePrimary(id: String, file: String, unlessOtherThan: String) { if (primary(id) == unlessOtherThan) choose(id, file) }

    /** What Stash's own player keeps of a viewing, unless its settings turn that off. */
    private fun activity(id: String, file: String, ui: JSONObject?, duration: Long, keepsPlace: Boolean): MediaServerPlaybackContext? {
        if (ui == null || ui.opt("trackActivity") == false) return null
        return MediaServerPlaybackContext(id, file, "", activity = JSONObject().put("duration_ms", duration).put("keeps_place", keepsPlace)
            .put("minimum_percent", ui.optInt("minimumPlayPercent").coerceIn(0, 100)))
    }
    /** The same three things Stash's own player writes: the time watched, the place, and one play once enough was seen. */
    fun watched(body: JSONObject) {
        val id = mediaId(body.getString("ItemId")); val rule = body.getJSONObject("Activity")
        val since = body.optLong("PlayedMs").coerceAtLeast(0); val total = body.optLong("PlayedTotalMs")
        val last = body.optBoolean("Last")
        if (total <= 0 || (since <= 0 && !last)) return // Opened and not yet seen, or standing still.
        val which = JSONObject().put("id", id)
        val duration = rule.optLong("duration_ms")
        val enough = maxOf(1L, duration * rule.optInt("minimum_percent") / 100)
        if (total >= enough && total - since < enough) try {
            query("mutation Played(\$id: ID!) { sceneAddPlay(id: \$id) { count } }", which)
        } catch (error: MediaServerFailure) {
            if (!unsupported(error)) throw error
            query("mutation Played(\$id: ID!) { sceneIncrementPlayCount(id: \$id) }", which)
        }
        val vars = JSONObject().put("id", id).put("played", since / 1000.0)
        if (rule.optBoolean("keeps_place")) {
            val place = body.optLong("PositionTicks").coerceAtLeast(0) / 10000
            vars.put("place", if (duration > 0 && place >= duration / 100 * 98) 0.0 else place / 1000.0)
        }
        query("mutation Watched(\$id: ID!, \$place: Float, \$played: Float) { sceneSaveActivity(id: \$id, resume_time: \$place, playDuration: \$played) }", vars)
    }
    override fun audio(id: String, stream: MediaStreamLink): List<MediaAudioLink> {
        mediaId(id)
        if (stream.basename.isBlank()) return emptyList()
        // Only consume audio endpoints the server advertises. A sibling disk path is not a URL.
        val scene = query("query CompanionAudio(\$id: ID!) { findScene(id: \$id) { sceneStreams { url label mime_type } } }",
            JSONObject().put("id", id)).optJSONObject("findScene") ?: return emptyList()
        val candidates = (scene.optJSONArray("sceneStreams") ?: JSONArray()).objects().mapNotNull { endpoint ->
            val url = runCatching { account.endpoint("").resolve(endpoint.getString("url")) }.getOrNull() ?: return@mapNotNull null
            if (!account.accepts(url)) return@mapNotNull null
            val label = endpoint.optString("label")
            val name = if (label.endsWith(".m4a", true)) label else url.path.substringAfterLast('/')
            if (!name.endsWith(".m4a", true)) return@mapNotNull null
            name to url
        }.toMap()
        return SidecarAudio.select(stream.basename, candidates.keys).map { name ->
            MediaAudioLink(candidates.getValue(name), stream.identity + ":audio:" + name, SidecarAudio.title(stream.basename, name))
        }
    }
    override fun subtitles(id: String, stream: MediaStreamLink): List<MediaSubtitleLink> {
        mediaId(id)
        val scene = query("query Captions(\$id: ID!) { findScene(id: \$id) { captions { language_code caption_type } paths { caption } } }",
            JSONObject().put("id", id)).optJSONObject("findScene") ?: return emptyList()
        val path = scene.optJSONObject("paths")?.optString("caption").orEmpty()
        if (path.isBlank()) return emptyList()
        val origin = account.endpoint("").resolve(path)
        mediaRequire(account.accepts(origin), "Media address differs from server")
        return (scene.optJSONArray("captions") ?: JSONArray()).objects().mapNotNull { caption ->
            val type = caption.optString("caption_type").lowercase()
            val language = caption.optString("language_code")
            if (type !in setOf("srt", "vtt") || language.length > 80) return@mapNotNull null
            // Signed Stash caption URLs already contain a query. Preserve it when adding lang/type.
            val base = origin.toASCIIString()
            val query = mediaQuery(mapOf("lang" to language, "type" to type))
            MediaSubtitleLink(URI(base + (if (origin.rawQuery == null) "?" else "&") + query),
                (language.ifBlank { "Subtitles" } + " · " + type.uppercase()).take(150), "vtt")
        }.distinctBy { it.url }.take(8)
    }
    companion object {
        internal fun spriteCover(vtt: URI, text: String): MediaCover? {
            val cue = text.lineSequence().map { it.trim() }.firstOrNull { it.contains("#xywh=") } ?: return null
            val parts = cue.substringAfter("#xywh=").split(',').map { it.toIntOrNull() ?: return null }
            if (parts.size != 4 || parts[0] !in 0..32767 || parts[1] !in 0..32767 || parts[2] !in 1..32768 || parts[3] !in 1..32768) return null
            val uri = runCatching { vtt.resolve(cue.substringBefore('#')) }.getOrNull() ?: return null
            return MediaCover(uri, parts[0], parts[1], parts[2], parts[3])
        }
        /** Where each still begins, and where it lies on its sheet. */
        class Sprite(val starts: LongArray, val cells: List<MediaCover>, val end: Long)
        private val CUE = Regex("""^((?:[0-9]{1,3}:)?[0-9]{1,2}:[0-9]{2}[.,][0-9]{1,3})\s+-->\s+((?:[0-9]{1,3}:)?[0-9]{1,2}:[0-9]{2}[.,][0-9]{1,3})""")
        private fun clock(text: String): Long {
            val parts = text.replace(',', '.').split(':')
            return ((parts.dropLast(1).fold(0L) { sum, part -> sum * 60 + part.toLong() } * 60 + parts.last().toDouble()) * 1000).toLong()
        }
        internal fun spriteSheet(vtt: URI, text: String): Sprite? {
            val starts = ArrayList<Long>(); val cells = ArrayList<MediaCover>(); var end = 0L
            var cue: MatchResult? = null
            for (line in text.lineSequence().map { it.trim() }) {
                CUE.find(line)?.let { cue = it }
                val time = cue ?: continue
                if (!line.contains("#xywh=")) continue
                cue = null
                val start = clock(time.groupValues[1]); val cell = spriteCover(vtt, line) ?: return null
                if ((starts.isNotEmpty() && start < starts.last()) || cells.size >= MediaServerPreview.MAX_FRAMES) return null
                starts += start; cells += cell; end = clock(time.groupValues[2])
            }
            return if (cells.isEmpty()) null else Sprite(starts.toLongArray(), cells, end)
        }
        /** Android reads a JSON null as the word "null". */
        private fun JSONObject.words(key: String): String = if (isNull(key)) "" else optString(key)
        /** The library tile that stands for Stash's groups. */
        const val GROUPS = "groups"
        private const val MAX_FILES = 64
        private const val FILES = "files { id basename path width height duration size }"
        private const val PLAIN = "id title date updated_at rating100 studio { id name } $FILES"
        private const val PERSON = "id name favorite image_path"
        /** How much an older Stash leaves out: the groups, then what was watched as well, then the pictures of people and markers. */
        private const val NO_GROUPS = 1
        private const val NO_HISTORY = 2
        private const val NO_PICTURES = 3
        private const val OLDEST = NO_PICTURES
        private val known = ConcurrentHashMap<String, Int>()
        internal fun forgetVersions() = known.clear()
        private fun summaryFields(level: Int) = if (level >= NO_HISTORY) PLAIN else "$PLAIN resume_time play_count last_played_at"
        fun variables(request: JSONObject): JSONObject {
            val filter = JSONObject().put("page", request.optInt("page", 1).coerceIn(1, 100000)).put("per_page", 48)
                .put("q", request.optString("q").take(200)).put("sort", request.optString("sort", "created_at").let {
                    if (it == "random") "random_" + request.optInt("random_seed").coerceAtLeast(1)
                    else if (it in setOf("created_at", "title", "date", "duration", "rating100")) it else "created_at"
                }).put("direction", if (request.optString("direction") == "ASC") "ASC" else "DESC")
            val criteria = JSONObject()
            val group = request.optString("parent_id")
            if (group.isNotEmpty()) {
                mediaRequire(group.matches(Regex("[0-9]{1,20}")), "Invalid media identity")
                criteria.put("groups", JSONObject().put("value", JSONArray().put(group)).put("modifier", "INCLUDES").put("depth", -1))
                filter.put("sort", "group_scene_number").put("direction", "ASC") // The order the group itself gives.
            }
            for (kind in listOf("tags", "performers", "studios")) {
                fun ids(key: String): List<String> { val a = request.optJSONArray(key) ?: return emptyList()
                    mediaRequire(a.length() <= 100)
                    return (0 until a.length()).map { a.getString(it) }.distinct().onEach { mediaRequire(it.matches(Regex("[0-9]{1,20}"))) }
                }
                val include = ids(kind); val exclude = ids("exclude_$kind").filterNot { it in include }
                if (include.isNotEmpty() || exclude.isNotEmpty()) {
                    val c = JSONObject().put("value", JSONArray(include)).put("excludes", JSONArray(exclude))
                        .put("modifier", if (kind == "tags" && request.optBoolean("all_tags", true)) "INCLUDES_ALL" else "INCLUDES")
                    if (kind != "performers") c.put("depth", if (request.optBoolean("descendants")) -1 else 0)
                    // An exclusion-only query must not depend on the empty-INCLUDES interpretation.
                    if (include.isEmpty()) { c.put("value", JSONArray(exclude)).put("modifier", "EXCLUDES"); c.remove("excludes") }
                    criteria.put(kind, c)
                }
            }
            if (request.has("watched")) criteria.put("play_count", JSONObject().put("value", 0).put("modifier", if (request.optBoolean("watched")) "GREATER_THAN" else "EQUALS"))
            for ((key, remote) in listOf("min_duration" to "duration", "min_rating" to "rating100")) {
                val value = request.optInt(key, 0)
                if (value > 0) criteria.put(remote, JSONObject().put("value", value - 1).put("modifier", "GREATER_THAN"))
            }
            val resolution = request.optString("resolution")
            if (resolution in setOf("FOUR_K", "FIVE_K", "SIX_K", "SEVEN_K", "EIGHT_K", "FULL_HD"))
                criteria.put("resolution", JSONObject().put("value", resolution).put("modifier", "EQUALS"))
            return JSONObject().put("page", filter).put("criteria", criteria)
        }
    }
}
