package org.vrpassthroughplayer.plugin

import org.json.JSONArray
import org.json.JSONObject
import java.net.URI
import java.net.URLEncoder
import java.security.MessageDigest
import java.time.Instant
import java.util.UUID

internal fun mediaQuery(values: Map<String, Any>): String = values.entries.joinToString("&") {
    URLEncoder.encode(it.key, "UTF-8") + "=" + URLEncoder.encode(it.value.toString(), "UTF-8")
}
internal fun JSONArray.objects(): List<JSONObject> = (0 until length()).map { getJSONObject(it) }
/** An optional list inside an item: an entry that is not an object is left out instead of costing the whole item. */
internal fun JSONArray?.records(): List<JSONObject> = if (this == null) emptyList() else (0 until length()).mapNotNull { optJSONObject(it) }
/** Android's optString reads a JSON null as the word "null". */
private fun JSONObject.text(key: String): String = if (isNull(key)) "" else optString(key)

/** The server knows the film and offers nothing this player can open itself. */
internal const val NO_ORIGINAL = "Original stream unavailable"

/**
 * Why, in fixed words for the exported log: the server's own code ("RateLimitExceeded" once a user may not
 * play more at the same time), how many versions it listed, and what ruled the first one out.
 */
internal fun streamRefusal(data: JSONObject, sourceId: String): String {
    val code = data.text("ErrorCode")
    val sources = data.optJSONArray("MediaSources").records()
    val candidate = if (sourceId.isEmpty()) sources.firstOrNull() else sources.firstOrNull { it.optString("Id") == sourceId }
    val excluded = when {
        sources.isEmpty() -> "none_listed"
        candidate == null -> "version_missing"
        !candidate.optBoolean("SupportsDirectPlay", true) -> "direct_play_off"
        candidate.optString("Protocol", "File").lowercase() !in directProtocols ->
            "protocol_" + candidate.optString("Protocol").lowercase().takeIf { it in setOf("rtmp", "rtsp", "udp", "rtp", "ftp", "mms") }.orEmpty().ifEmpty { "other" }
        candidate.optBoolean("RequiresOpening") -> "requires_opening"
        candidate.optBoolean("IsInfiniteStream") -> "endless"
        else -> "other"
    }
    return "error=${if (code.isEmpty()) "none" else code.takeIf { errorWord.matches(it) } ?: "other"} sources=${sources.size.coerceAtMost(999)} excluded=$excluded"
}
private val errorWord = Regex("[A-Za-z]{1,40}")
private val directProtocols = setOf("file", "http", "https")

/** User-scoped Emby/Jellyfin APIs mapped to the common VR browsing contract. */
internal class EmbyClient(private val account: MediaServerAccount, private val http: MediaServerHttp) : MediaLibraryClient {
    private fun user() = mediaId(account.userId)
    /** An item id from the server as the app carries it. Only Emby's is wrapped: servers made to look like one are
     * the ones seen with other ids. [rawId] and [pathId] give a query value and a path segment back. */
    private fun appId(raw: String) = if (account.provider == "emby") MediaLibraryUri.wrapItemId(raw) else mediaId(raw)
    private fun appId(data: JSONObject): String {
        val id = data.opt("Id")
        if (id !is String && id !is Number) throw org.json.JSONException("Id")
        return appId(id.toString())
    }
    private fun appIdOrNull(raw: String) = if (raw.isBlank()) null else runCatching { appId(raw) }.getOrNull()
    private fun rawId(id: String) = if (account.provider == "emby") MediaLibraryUri.serverItemId(id) else mediaId(id)
    private fun pathId(id: String) = URLEncoder.encode(rawId(id), "UTF-8").replace("+", "%20")
    private fun get(path: String, args: Map<String, Any> = emptyMap(), body: JSONObject? = null,
        method: String = if (body == null) "GET" else "POST", form: String? = null,
        errorDetail: Boolean = false): JSONObject {
        val raw = String(http.bytes(account.endpoint(path + if (args.isEmpty()) "" else "?" + mediaQuery(args)),
            4 * 1024 * 1024, body, method = method, form = form, errorDetail = errorDetail), Charsets.UTF_8)
        return if (raw.isBlank()) JSONObject() else JSONObject(raw)
    }
    /** Servers whose dates and episode numbers the app goes by: the newer progress wins, a home row lists what
     * can be resumed, and a season plays on by number. fnOS keeps to the headset's own record. */
    private val keepsProgress get() = account.provider == "emby" || account.provider == "jellyfin"
    override fun capabilities(): JSONObject = MediaLibraryPresentation.capabilities(
        facets = listOf("genres", "tags", "performers", "studios"), navigation = listOf("genres", "tags", "folders"),
        sorts = listOf("created_at", "title", "date", "duration", "rating100") +
            (if (account.provider == "emby") listOf("random") else emptyList()),
        filters = listOf("watched", "min_rating"), favoriteScope = "server", tree = true,
        excludes = if (account.provider == "emby") listOf("tags") else emptyList(), unclassified = listOf("genres", "tags"))
        .put("home_layout", "libraries").put("artwork", true).put("photos", true)
        .put("home_resume", keepsProgress)
        // fnOS names every person the same way and is not known to keep a star on one.
        .put("favorite_people", keepsProgress)
        // Home rows of each library's newest items; fnOS answers Items/Latest the same way (checked 2026-12-03).
        .put("home_latest", account.provider in setOf("emby", "jellyfin", "fnos"))
    fun login(username: String, password: String, step: (String) -> Unit = {}): MediaServerAccount {
        // Like the official apps, read the public server info first: an address that is not the server's API
        // (a web page, a NAS sign-in gateway, the wrong port) fails here instead of on the credential POST.
        step("info")
        // errorDetail: a shared server that admits only listed apps already refuses here, with a line saying so.
        val info = try { get("System/Info/Public", errorDetail = true) }
            catch (_: org.json.JSONException) { throw MediaServerFailure("Check server address") }
            catch (e: MediaServerFailure) { throw e.withDetail(MediaServerConnectTrace.serverDetail(e.serverDetail, emptyList())) }
        mediaRequire(info.has("Id") || info.has("Version") || info.has("ServerName"), "Check server address")
        val product = info.optString("ProductName").lowercase()
        if (account.provider == "fnos") mediaRequire(MediaServerDiscovery.isFnOs(info), "Wrong server type")
        else mediaRequire(!(account.provider == "emby" && product.contains("jellyfin")) &&
            !(account.provider == "jellyfin" && product.contains("emby")), "Wrong server type")
        step("auth")
        val auth = try { authenticate(username, password) }
            catch (_: org.json.JSONException) { throw MediaServerFailure("Invalid server response") }
        val token = auth.optString("AccessToken")
        mediaRequire(token.isNotBlank(), "Server authentication required")
        val user = auth.optJSONObject("User")?.optString("Id").orEmpty()
        mediaRequire(user.isNotEmpty(), "Invalid server response")
        return account.copy(key = token, userId = mediaId(user), username = username)
    }
    /** A NAS's Emby-compatible server answered the JSON sign-in with 400. After a 400 or 415 an Emby
     * server gets one more try as a form, the shape older Emby apps post. Whatever the server said to either is
     * kept, redacted, for the next log. */
    private fun authenticate(username: String, password: String): JSONObject {
        val secrets = listOf(username, password)
        fun said(e: MediaServerFailure) = MediaServerConnectTrace.serverDetail(e.serverDetail, secrets)
        val first = try {
            return get("Users/AuthenticateByName", body = JSONObject().put("Username", username).put("Pw", password), errorDetail = true)
        } catch (e: MediaServerFailure) { e.withMessage(MediaServerConnectTrace.hideSecrets(e.serverMessage, secrets)) }
        if ((first.httpStatus != 400 && first.httpStatus != 415) || account.provider != "emby") throw first.withDetail(said(first))
        try {
            return get("Users/AuthenticateByName", method = "POST", errorDetail = true,
                form = mediaQuery(mapOf("Username" to username, "Pw" to password, "Password" to password)))
        } catch (refused: MediaServerFailure) {
            val second = refused.withMessage(MediaServerConnectTrace.hideSecrets(refused.serverMessage, secrets))
            val both = (said(first) + " | form " + second.httpStatus + " " + said(second)).trim().take(400)
            // A form the server understood and then refused the password of is the answer; otherwise the first refusal is.
            throw (if (second.httpStatus == 401 || second.httpStatus == 403) second else first).withDetail(both)
        }
    }
    override fun probe(): String {
        val info = get("System/Info/Public")
        val product = info.optString("ProductName").lowercase()
        mediaRequire(!(account.provider == "emby" && product.contains("jellyfin")) &&
            !(account.provider == "jellyfin" && product.contains("emby")), "Wrong server type")
        if (account.provider == "fnos") {
            mediaRequire(MediaServerDiscovery.isFnOs(info), "Wrong server type")
            get("Users/${user()}/Views").getJSONArray("Items")
        } else get("Users/${user()}/Items", mapOf("Limit" to 1, "Recursive" to true, "IncludeItemTypes" to "Movie,Episode,Video"))
        return info.optString("Version")
    }
    private fun JSONArray.summaries(include: (JSONObject) -> Boolean = { true }): List<JSONObject> =
        mediaRows("Id") { if (include(it)) summary(it) else null }

    /** Resume and DatePlayed serve different purposes. Keep the ordinary query for finished titles.
     * This runs as an independent, cancellable request after the libraries have been displayed. */
    fun homeResume(): JSONObject {
        mediaRequire(keepsProgress, "Server query unsupported")
        // Jellyfin keeps this address for older clients and always answers by last played, newest first.
        val args = linkedMapOf<String, Any>("MediaTypes" to "Video", "Recursive" to true, "SortBy" to "DatePlayed",
            "StartIndex" to 0, "Limit" to 18, "EnableUserData" to true, "Fields" to "PrimaryImageAspectRatio",
            "EnableImageTypes" to "Primary,Backdrop,Thumb", "ImageTypeLimit" to 1)
        val list = get("Users/${user()}/Items/Resume", args).getJSONArray("Items")
        val rows = list.summaries { item ->
            item.text("Type") in setOf("Movie", "Video", "Episode", "") && !unavailableEpisode(item)
        }.filter { !it.optBoolean("container") && it.optString("kind") == "video" &&
            (it.optLong("position_ms") > 0 || it.optBoolean("position_unknown")) }
            .distinctBy { it.getString("id") }.take(18)
        return JSONObject().put("resume", JSONArray(rows))
    }

    private fun serverProgress(row: JSONObject, state: JSONObject) {
        // Blank dates and the DateTime.MinValue sentinel don't establish which device watched last.
        val played = state.text("LastPlayedDate").takeIf { it.isNotBlank() && !it.startsWith("0001-") }
            ?.let { runCatching { Instant.parse(it).toEpochMilli() }.getOrNull() }
        if (played != null && played in 1L..System.currentTimeMillis() + 60000L) row.put("server_played_ms", played)
        if (state.optLong("PlaybackPositionTicks", -1) >= 0 || state.optBoolean("Played")) return
        val percent = state.optDouble("PlayedPercentage", 0.0)
        val duration = row.optLong("duration_ms")
        if (duration > 0 && percent > 0 && percent < 100)
            row.put("position_ms", (duration * (percent / 100)).toLong())
        else row.put("position_unknown", true) // let detail supply it, never send a made-up zero
    }

    override fun home(request: JSONObject): JSONObject {
        val libraries = get("Users/${user()}/Views").getJSONArray("Items").summaries {
            it.optString("CollectionType") !in setOf("music", "books", "games", "livetv", "channels", "audiobooks")
        }
        val home = JSONObject().put("capabilities", capabilities()).put("total", libraries.size)
            .put("recent", JSONArray()).put("resume", JSONArray()).put("recent_opened", JSONArray())
            .put("libraries", JSONArray(libraries)).put("library_id", "")
        try {
            val args = linkedMapOf<String, Any>("Recursive" to true, "IncludeItemTypes" to "Movie,Episode,Video",
                "Limit" to 16, "StartIndex" to 0, "SortBy" to "DatePlayed", "SortOrder" to "Descending",
                "Fields" to "MediaSources,MediaStreams,PrimaryImageAspectRatio", "EnableUserData" to true, "EnableImages" to true,
                "ImageTypeLimit" to 128)
            val watched = get("Users/${user()}/Items", args).getJSONArray("Items").summaries { item ->
                val state = item.optJSONObject("UserData") ?: JSONObject()
                val dated = if (keepsProgress) state.text("LastPlayedDate").let { it.isNotBlank() && !it.startsWith("0001-") }
                    else state.optString("LastPlayedDate").isNotBlank()
                state.optLong("PlaybackPositionTicks") > 0 || state.optInt("PlayCount") > 0 || state.optBoolean("Played") ||
                    dated || (keepsProgress && state.optDouble("PlayedPercentage", 0.0) > 0)
            }.filter { !it.optBoolean("container") }
            home.put("recent_opened", JSONArray(watched))
                .put("resume", JSONArray(watched.filter { it.optLong("position_ms") > 0 &&
                    (it.optLong("duration_ms") <= 0 || it.optLong("position_ms") < it.optLong("duration_ms") - 1000) }))
        } catch (error: Exception) {
            if (error is MediaServerFailure && error.code in setOf("Request cancelled", "Server authentication required")) throw error
            // A failed optional history query must not hide the libraries or local history.
            home.put("recent_error", (error as? MediaServerFailure)?.code ?: "Invalid server response")
        }
        return home
    }
    /** Each library's newest items for the home rows (Users/{id}/Items/Latest, as the official apps
     *  show them), in the user's library order and without libraries they excluded from "Latest". */
    fun homeLatest(): JSONObject {
        val excluded = runCatching { get("Users/${user()}").optJSONObject("Configuration")?.optJSONArray("LatestItemsExcludes") }
            .getOrNull()?.let { list -> (0 until list.length()).map { list.optString(it) }.toSet() } ?: emptySet()
        val libraries = get("Users/${user()}/Views").getJSONArray("Items").summaries {
            it.optString("CollectionType") !in setOf("music", "books", "games", "livetv", "channels", "audiobooks", "boxsets", "playlists") &&
                it.optString("Id") !in excluded
        }
        val sections = JSONArray()
        for (library in libraries.take(12)) {
            val items = try {
                val raw = String(http.bytes(account.endpoint("Users/${user()}/Items/Latest?" + mediaQuery(linkedMapOf(
                    "ParentId" to rawId(library.getString("id")), "Limit" to 16, "GroupItems" to true, "EnableUserData" to true,
                    "Fields" to "MediaSources,MediaStreams,PrimaryImageAspectRatio,Overview,ProductionYear",
                    "EnableImageTypes" to "Primary,Backdrop,Thumb", "ImageTypeLimit" to 1))), 4 * 1024 * 1024), Charsets.UTF_8)
                // fnOS lists library folders among a library's newest items; they are not titles.
                JSONArray(raw).summaries { it.optString("Type") != "CollectionFolder" }
            } catch (error: Exception) {
                if (error is MediaServerFailure && error.code in setOf("Request cancelled", "Server authentication required")) throw error
                continue // One library's failure leaves the other rows.
            }
            if (items.isNotEmpty()) sections.put(JSONObject().put("library", library).put("items", JSONArray(items)))
        }
        return JSONObject().put("latest", sections)
    }
    private fun readEpisodes(series: String, season: String, offset: Int, limit: Int, minimum: Int? = null): JSONObject {
        val args = linkedMapOf<String, Any>(
            "UserId" to user(), "SeasonId" to rawId(season), "StartIndex" to offset, "Limit" to limit,
            "EnableTotalRecordCount" to true, "EnableImages" to false, "EnableUserData" to (limit > 1))
        if (minimum != null) args["MinIndexNumber"] = minimum
        val result = get("Shows/${pathId(series)}/Episodes", args)
        mediaRequire(result.getJSONArray("Items").length() <= limit, "Server query unsupported")
        return result
    }

    private fun unavailableEpisode(raw: JSONObject) = raw.optBoolean("IsMissing") ||
        raw.optBoolean("IsVirtualItem") || raw.optString("LocationType") == "Virtual"

    private fun episodeRow(raw: JSONObject, series: String, season: String): JSONObject? {
        val number = raw.optInt("IndexNumber")
        if (number !in 1..99999 || raw.optString("Type") != "Episode" ||
            raw.optString("SeasonId", rawId(season)) != rawId(season) || raw.optString("SeriesId", rawId(series)) != rawId(series) ||
            unavailableEpisode(raw)) return null
        val id = appIdOrNull(raw.optString("Id")) ?: return null
        val progress = raw.optJSONObject("UserData")
        return JSONObject().put("id", id).put("uri", MediaLibraryUri.scene(account.id, id))
            .put("kind", "video").put("type", "Episode").put("episode_number", number)
            .put("series_id", series).put("season_id", season).put("title", raw.text("Name").take(256))
            .apply { // The next episode names its show and season as the chosen one did.
                if (raw.text("SeriesName").isNotBlank()) put("series_title", raw.text("SeriesName").take(256))
                raw.optInt("ParentIndexNumber", -1).takeIf { it in 0..99999 }?.let { put("season_number", it) }
            }
            .put("watched", progress?.optBoolean("Played") == true)
            .put("duration_ms", raw.optLong("RunTimeTicks").coerceAtLeast(0) / 10000)
            .put("position_ms", (progress?.optLong("PlaybackPositionTicks") ?: 0L).coerceAtLeast(0) / 10000)
            .apply { if (keepsProgress) serverProgress(this, progress ?: JSONObject()) }
    }

    /** Playback needs all playable numbers, including short seasons and episodes outside the picker's group.
     * Count raw rows for pagination even if a page contains unavailable episodes or the server caps Limit. */
    private fun episodeQueue(request: JSONObject, page: Int): JSONObject {
        val series = mediaId(request.getString("series_id"))
        val season = mediaId(request.getString("season_id"))
        val offset = request.optInt("start_index", 0)
        mediaRequire(offset in 0..99999, "Invalid server request")
        val result = readEpisodes(series, season, offset, 200)
        val items = result.getJSONArray("Items")
        val total = result.getInt("TotalRecordCount")
        val next = offset + items.length()
        mediaRequire(items.length() > 0 || next >= total, "Invalid server response")
        val entries = items.mediaRows("Id") { raw ->
            episodeRow(raw, series, season)?.put("basename", basename(raw.text("Path").ifBlank { raw.text("FileName") }))
                ?.put("video_3d_format", raw.text("Video3DFormat"))
        }
        return JSONObject().put("entries", JSONArray(entries)).put("page", page).put("total", total)
            .put("next_offset", if (next < total) next else -1)
    }

    /** Season-scoped, lightweight data for the detail page. Never run this on
     * the critical path of fetching the selected episode itself. */
    fun episodeGroup(request: JSONObject): JSONObject {
        mediaRequire(account.provider == "emby", "Server query unsupported")
        val series = mediaId(request.getString("series_id"))
        val season = mediaId(request.getString("season_id"))
        val page = request.getInt("page")
        mediaRequire(page in 1..4000, "Invalid server request")
        val first = (page - 1) * 25 + 1
        fun read(offset: Int, limit: Int, minimum: Int? = null) = readEpisodes(series, season, offset, limit, minimum)
        // Use the server's default episode order. Date/title/random ordering in
        // the original library is unrelated to the episode number in a season.
        val result = read(first - 1, 25)
        val count = result.getInt("TotalRecordCount")
        if (count <= 50) return JSONObject()
        var rows = result.getJSONArray("Items").mediaRows("Id") { it }
        val last = when {
            count == request.optInt("count") && request.optInt("last") > 0 -> request.getInt("last")
            first - 1 + rows.size == count && rows.isNotEmpty() -> rows.last().getInt("IndexNumber")
            else -> read(count - 1, 1).getJSONArray("Items").getJSONObject(0).getInt("IndexNumber")
        }
        mediaRequire(last in 51..99999 && first <= last, "Server query unsupported")
        // Offsets differ from numbers when there are gaps. Re-anchor by the
        // real number, leaving holes disabled rather than renumbering episodes.
        if (rows.firstOrNull()?.optInt("IndexNumber") != first)
            rows = read(0, 25, first).getJSONArray("Items").mediaRows("Id") { it }
        val entries = JSONArray()
        val seen = mutableSetOf<Int>()
        for (raw in rows) {
            val number = raw.optInt("IndexNumber")
            if (number !in first..minOf(first + 24, last)) continue
            val row = episodeRow(raw, series, season) ?: continue
            if (seen.add(number)) entries.put(row)
        }
        return JSONObject().put("episode_group", JSONObject().put("count", count).put("last", last)
            .put("page", page).put("items", entries))
    }

    private fun browseArgs(request: JSONObject): LinkedHashMap<String, Any> {
        val page = request.optInt("page", 1).coerceIn(1, 100000)
        val folders = request.optString("mode") == "folders" ||
            (request.optString("mode") == "library" && request.optString("collection_type") in
                setOf("", "homevideos", "photos", "mixed", "mixedcontent"))
        val libraryTypes = when (request.optString("collection_type")) {
            "tvshows" -> "Series"
            "movies" -> "Movie,Video"
            else -> "Movie,Series,Video,BoxSet"
        }
        val args = linkedMapOf<String, Any>("Recursive" to !folders,
            "StartIndex" to (page - 1) * 48, "Limit" to 48, "EnableTotalRecordCount" to true, "ImageTypeLimit" to 128,
            "Fields" to "MediaSources,MediaStreams,Overview,People,Genres,Studios,Chapters,Tags,Path,ParentId,ChildCount,PrimaryImageAspectRatio,Width,Height",
            "SortBy" to (mapOf("title" to "SortName", "date" to "PremiereDate", "duration" to "Runtime", "rating100" to "CommunityRating")[request.optString("sort")] ?: "DateCreated"),
            "SortOrder" to if (request.optString("direction") == "ASC") "Ascending" else "Descending")
        if (account.provider == "fnos" && folders) args["Fields"] = "${args["Fields"]},DateCreated,PremiereDate" // for inOrder
        if (account.provider == "emby" && page > 1 && request.has("start_index")) {
            args["StartIndex"] = request.optInt("start_index").coerceIn(0, (page - 1) * 48)
        }
        if (account.provider == "emby" && request.optString("sort") == "random") {
            val seed = request.optInt("random_seed")
            mediaRequire(seed > 0, "Server query unsupported")
            args["SortBy"] = "Random"
            args["RandomSeed"] = seed
            args.remove("SortOrder")
        }
        if (folders) {
            // A container's Type need not be Folder (e.g. UserView or a plugin type).
            // Keep generic directory navigation and server counts intact; only exclude
            // unsupported leaf types. Photos use the existing image viewer.
            args["ExcludeItemTypes"] = "Audio,AudioBook,Book,Game"
        } else args["IncludeItemTypes"] = when (request.optString("mode")) {
            "library" -> libraryTypes
            "photos" -> "Photo"
            else -> foundTypes(request)
        }
        if (request.optString("mode") == "library" && request.optString("collection_type") == "movies") {
            // The movie wall lists films; collections and physical directories remain in folder browsing.
            args["GroupItemsIntoCollections"] = false
        }
        val parent = if (request.optBoolean("all_libraries")) "" else request.optString("parent_id").ifBlank { request.optString("library_id") }
        if (parent.isNotBlank()) args["ParentId"] = rawId(parent)
        val q = request.optString("q").take(200)
        if (q.isNotBlank()) args["SearchTerm"] = q
        if (request.has("watched")) args["IsPlayed"] = request.getBoolean("watched")
        if (request.optBoolean("favorites")) args["Filters"] = "IsFavorite"
        if (request.optInt("min_rating") > 0) args["MinCommunityRating"] = request.getInt("min_rating") / 10.0
        for ((local, remote) in listOf("genres" to "Genres", "tags" to "Tags", "exclude_tags" to "ExcludeTags",
            "performers" to "PersonIds", "studios" to "StudioIds")) {
            val values = request.optJSONArray(local) ?: continue
            mediaRequire(values.length() <= 100)
            if (values.length() > 0) {
                if (local == "exclude_tags") mediaRequire(account.provider == "emby", "Server query unsupported")
                val terms = (0 until values.length()).map { values.getString(it) }.distinct()
                mediaRequire(terms.all { it.isNotBlank() && it.length <= 256 && !it.contains('|') }, "Server query unsupported")
                args[remote] = terms.joinToString(if (local == "performers") "," else "|")
            }
        }
        return args
    }
    /** The plain list is made of videos. What a search, a star or a filter points at may be what holds them:
     * a series carries its own star, genres and actors, and its episodes carry none of these. */
    private fun foundTypes(request: JSONObject): String {
        val types = mutableListOf("Movie", "Episode", "Video", "Photo")
        val favorites = request.optBoolean("favorites")
        if (favorites || request.optString("q").isNotBlank()) {
            types += listOf("Series", "BoxSet")
            if (favorites) types += "Season"
            // In a film or series library each folder only repeats the film or series in it.
            if (account.provider != "fnos" && (favorites || request.optString("collection_type") !in setOf("movies", "tvshows")))
                types += listOf("Folder", "PhotoAlbum")
        } else if (listOf("genres", "tags", "performers", "studios").any { (request.optJSONArray(it)?.length() ?: 0) > 0 }) types += "Series"
        return types.joinToString(",")
    }
    override fun browse(request: JSONObject): JSONObject {
        val page = request.optInt("page", 1).coerceIn(1, 100000)
        if (keepsProgress && request.optString("mode") == "episode_queue") return episodeQueue(request, page)
        if (request.optString("mode") == "people") return favoritePeople(request, page)
        if (account.provider == "fnos" && request.optString("mode") == "folders" && request.optString("parent_type") in setOf("Series", "Season")) {
            return fnosChildren(request, page)
        }
        val args = browseArgs(request)
        val wholeShow = account.provider == "emby" && request.optString("mode") == "folders" &&
            request.optString("parent_type") in setOf("Series", "Season") && args.containsKey("ParentId") &&
            request.optString("q").isBlank() && request.optString("unclassified").isEmpty() &&
            listOf("IsPlayed", "Filters", "MinCommunityRating", "Genres", "Tags", "ExcludeTags", "PersonIds", "StudioIds").none { it in args }
        val showFolder = wholeShow && !request.optBoolean("manual_sort") && request.optString("sort", "created_at") == "created_at" &&
            request.optString("direction", "DESC") == "DESC"
        if (showFolder) {
            if (page == 1) try {
                showChildren(request)?.let { return it }
            } catch (error: Exception) {
                if (Thread.currentThread().isInterrupted || error is MediaServerFailure &&
                    error.code in setOf("Request cancelled", "Server authentication required")) throw error
                // Incomplete Emby implementations may have only the ordinary folder endpoint.
            }
            args["SortBy"] = "SortName"
            args["SortOrder"] = "Ascending"
        }
        val missing = request.optString("unclassified")
        if (missing.isNotBlank()) {
            mediaRequire(missing in setOf("genres", "tags"), "Server query unsupported")
            return unclassified(args, missing, page)
        }
        val asked = mutableListOf<String>()
        val (result, lean) = try { listing(args).also { it.first.getJSONArray("Items") } } catch (error: Exception) {
            // A server may refuse to list a show as a folder at all; its own error counts only if nothing else lists it.
            // Not after a timeout: each further request would wait as long again.
            val answered = error is org.json.JSONException || error is MediaServerFailure && error.httpStatus > 0 &&
                error.code !in setOf("Request cancelled", "Server authentication required")
            if (!wholeShow || page != 1 || !answered || Thread.currentThread().isInterrupted) throw error
            return emptyShow(request, showFolder, asked) ?: throw error
        }
        var items = result.getJSONArray("Items")
        if (wholeShow && page == 1 && items.length() == 0) emptyShow(request, showFolder, asked)?.let { return it }
        var check: String? = null
        if (account.provider == "emby" && page == 1 && !showFolder && !lean &&
            (request.has("previous_order") || request.optBoolean("verify_sort"))) {
            val (status, ordered) = checkedOrder(request, args, result)
            check = status
            if (ordered != null) items = ordered
        }
        if (showFolder && page == 1 && result.optInt("TotalRecordCount", 0) <= items.length() &&
            (items.length() < 48 || result.optInt("TotalRecordCount") == items.length())) {
            items = inShowOrder(items)
        }
        // fnOS answers a folder whole, whatever page size and order were asked for.
        if (account.provider == "fnos" && args["Recursive"] == false && page == 1 && result.getInt("TotalRecordCount") <= items.length())
            items = inOrder(items, request.optString("sort"), request.optString("direction") != "ASC")
        val shown = if (request.optString("q").isBlank() || args["Recursive"] == false) items else withoutFilmFolders(items)
        val reported = when {
            check == "local" -> items.length()
            showFolder -> result.optInt("TotalRecordCount")
            else -> result.getInt("TotalRecordCount")
        }
        val (total, open) = pageTotal(reported, args["StartIndex"] as Int, items.length())
        return shown.mediaPage(total, page, "Id", ::summary).apply {
            if (showFolder) put("show_order", "folder")
            if (asked.isNotEmpty()) put("show_asked", asked.joinToString(" "))
            if (check != null) put("sort_check", check)
            if (open) put("total_open", true)
            if (shown !== items) put("filtered_out", items.length() - shown.length())
            if (lean) put("lean", true)
        }
    }

    /** A manual order change that didn't move the first few items is only a hint. Confirm it
     * against the opposite order of the very same query before fetching any more pages.
     * The caller keeps its untouched server page when the check is inconclusive. */
    private fun checkedOrder(request: JSONObject, args: Map<String, Any>, result: JSONObject): Pair<String?, JSONArray?> {
        val sort = request.optString("sort")
        val first = result.getJSONArray("Items")
        if (sort !in setOf("title", "created_at", "date", "duration", "rating100", "random") || first.length() < 2)
            return null to null
        val total = result.optInt("TotalRecordCount")
        if (total > 4096 || first.length() > 4096) return "limit" to null
        try {
            if (!request.optBoolean("verify_sort")) {
                val previous = request.optJSONArray("previous_order") ?: return null to null
                if (previous.length() !in 2..minOf(8, first.length()) ||
                    (0 until previous.length()).any { previous.optString(it) != appId(first.getJSONObject(it)) })
                    return null to null
            }
            val path = "Users/${user()}/Items"
            val fields = "SortName,DateCreated,PremiereDate,ProductionYear,CommunityRating,Path,ParentId,ChildCount,PrimaryImageAspectRatio,Width,Height"
            val light = args + mapOf("Fields" to fields, "ImageTypeLimit" to 1)
            val descending = request.optString("direction") != "ASC"
            val seed = request.optInt("random_seed")
            val random = sort == "random"
            // A short shuffle can repeat by chance. Require a second independent match.
            val probes = if (random && first.length() < 7) 2 else 1
            var sample = JSONArray()
            repeat(probes) { attempt ->
                val reverse = if (random) light + ("RandomSeed" to ((seed.toLong() + 104729L * (attempt + 1)) % 2147483646L + 1))
                    else light + ("SortOrder" to if (descending) "Ascending" else "Descending")
                val reply = get(path, reverse)
                sample = reply.getJSONArray("Items")
                if (sample.length() != first.length() || reply.optInt("TotalRecordCount") != total) return "incomplete" to null
                if ((0 until first.length()).any { appId(first.getJSONObject(it)) != appId(sample.getJSONObject(it)) })
                    return "server" to null
            }
            // Keep the rich first page. The light query also requests fields Emby may omit
            // from a normal browse, in particular the actual sort title and creation time.
            val all = JSONArray()
            val seen = hashSetOf<String>()
            for (i in 0 until first.length()) {
                val raw = first.getJSONObject(i)
                if (!seen.add(appId(raw))) return "incomplete" to null
                val row = JSONObject(raw.toString())
                for (key in listOf("SortName", "DateCreated", "PremiereDate", "ProductionYear", "CommunityRating", "RunTimeTicks"))
                    if (row.isNull(key) && !sample.getJSONObject(i).isNull(key)) row.put(key, sample.getJSONObject(i).get(key))
                all.put(row)
            }
            if (!random && inOrder(all, sort, descending, verify = true) === all) return "no_values" to null

            // Count actual rows, not requested limits. Never mix a sorted prefix and server
            // pages, even when a NAS caps Limit, ignores StartIndex or changes its total.
            var pages = 0
            var bytes = 0
            var full = first.length() == args["Limit"]
            while (total <= 0 || all.length() < total || full) {
                if (++pages > 24) return "limit" to null
                val page = get(path, light + mapOf("StartIndex" to all.length(), "Limit" to 200))
                val rows = page.getJSONArray("Items")
                if (rows.length() == 0) break
                if (page.optInt("TotalRecordCount") != total || (total > 0 && all.length() + rows.length() > total))
                    return "incomplete" to null
                bytes += rows.toString().toByteArray(Charsets.UTF_8).size
                if (all.length() + rows.length() > 4096 || bytes > 12 * 1024 * 1024) return "limit" to null
                for (i in 0 until rows.length()) {
                    val row = rows.getJSONObject(i)
                    if (!seen.add(appId(row))) return "incomplete" to null
                    all.put(row)
                }
                full = rows.length() == 200
            }
            if (total > 0 && all.length() != total) return "incomplete" to null
            val sorted = if (random) JSONArray(all.records().shuffled(java.util.Random(seed.toLong())))
                else inOrder(all, sort, descending, verify = true)
            return "local" to sorted
        } catch (error: Exception) {
            if (Thread.currentThread().isInterrupted || error is MediaServerFailure &&
                error.code in setOf("Request cancelled", "Server authentication required")) throw error
            return "failed" to null
        }
    }

    /** Use a complete, bounded list for a series or season. Sorting individual pages puts episode
     * 49 before 1 on servers returning newest first. Do not mix an incomplete list with folder pages. */
    private fun showChildren(request: JSONObject): JSONObject? {
        val seasons = request.getString("parent_type") == "Series"
        val parent = request.getString("parent_id")
        val series = if (seasons) parent else request.text("series_id").ifBlank { return null }
        val path = "Shows/${pathId(series)}/" + if (seasons) "Seasons" else "Episodes"
        val rawSeries = rawId(series)
        val rawParent = rawId(parent)
        val args = linkedMapOf<String, Any>("UserId" to user(), "Fields" to "ParentId,Path,ChildCount,PrimaryImageAspectRatio",
            "EnableTotalRecordCount" to true, "EnableUserData" to true, "ImageTypeLimit" to 1, "Limit" to 200)
        if (!seasons) args["SeasonId"] = rawParent
        val rows = JSONArray()
        val seen = hashSetOf<String>()
        // The season's ChildCount can expose a NAS reporting the current page length
        // as its total. A series may count episodes instead of seasons, so skip it there.
        var total = if (seasons) 0 else request.optInt("parent_count").coerceAtLeast(0)
        repeat(16) {
            args["StartIndex"] = rows.length()
            val result = get(path, args)
            val items = result.getJSONArray("Items")
            total = maxOf(total, result.optInt("TotalRecordCount"))
            if (total > 2000 || rows.length() + items.length() > 2000) return null
            for (index in 0 until items.length()) {
                val row = items.getJSONObject(index)
                if (!seen.add(appId(row)) || row.text("Type") != (if (seasons) "Season" else "Episode")) return null
                if (row.text("SeriesId").ifBlank { rawSeries } != rawSeries) return null
                row.put("SeriesId", rawSeries)
                if (!seasons) {
                    if (row.text("SeasonId").ifBlank { rawParent } != rawParent || row.optBoolean("IsFolder")) return null
                    row.put("SeasonId", rawParent)
                    if (row.isNull("ParentIndexNumber") && request.has("season_number"))
                        row.put("ParentIndexNumber", request.getInt("season_number"))
                }
                rows.put(row)
            }
            if (items.length() == 0 && rows.length() < total) return null
            if (rows.length() >= total && (rows.length() == total || items.length() != 200)) {
                if (rows.length() == 0) return null
                val available = if (seasons) rows else JSONArray(rows.objects().filterNot(::unavailableEpisode))
                if (available.length() == 0) return null
                return inShowOrder(available).mediaPage(available.length(), 1, "Id", ::summary)
                    .put("show_order", if (seasons) "seasons" else "episodes")
            }
        }
        return null
    }

    /** A series or season whose folder request came back empty. Some servers list a show only through the requests
     * made for shows, and what those return may lack the fields [showChildren] insists on. Ask each way in turn and
     * take the first that lists anything. [asked] notes the outcomes for the log: fixed words and counts only. */
    private fun emptyShow(request: JSONObject, showOrder: Boolean, asked: MutableList<String>): JSONObject? {
        val ofSeries = request.getString("parent_type") == "Series"
        val rawParent = rawId(request.getString("parent_id"))
        val number = request.optInt("season_number", -1)
        fun attempt(word: String, read: () -> List<JSONObject>): JSONObject? {
            val rows = try { read() } catch (error: Exception) {
                if (Thread.currentThread().isInterrupted || error is MediaServerFailure &&
                    error.code in setOf("Request cancelled", "Server authentication required")) throw error
                asked += "$word=" + ((error as? MediaServerFailure)?.httpStatus?.takeIf { it > 0 }?.let { "http$it" } ?: "failed")
                return null
            }
            asked += "$word=${rows.size}"
            if (rows.isEmpty()) return null
            val list = JSONArray(rows)
            val sort = request.optString("sort")
            val ordered = when {
                showOrder -> inShowOrder(list)
                sort == "random" -> JSONArray(rows.shuffled(java.util.Random(request.optInt("random_seed").toLong())))
                else -> inOrder(list, sort, request.optString("direction") != "ASC")
            }
            return ordered.mediaPage(ordered.length(), 1, "Id", ::summary)
                .put("show_order", if (word == "seasons") "seasons" else "episodes").put("show_asked", asked.joinToString(" "))
        }
        // An episode the server knows of but has no file for stays out, as everywhere else.
        fun playable(row: JSONObject) = !row.optBoolean("IsFolder") && !row.optBoolean("IsMissing") && (!unavailableEpisode(row) ||
            row.text("Path").isNotBlank() || row.optJSONArray("MediaSources").records().isNotEmpty())
        val rawSeries = if (ofSeries) rawParent else request.text("series_id").ifBlank { null }?.let(::rawId)
            ?: try { item(request.getString("parent_id")).text("SeriesId").ifBlank { null } } catch (error: Exception) {
                if (Thread.currentThread().isInterrupted || (error as? MediaServerFailure)?.code == "Request cancelled") throw error
                null
            }
        if (rawSeries != null) {
            val show = "Shows/${URLEncoder.encode(rawSeries, "UTF-8").replace("+", "%20")}"
            if (ofSeries) {
                attempt("seasons") { allRows("$show/Seasons").filter { it.text("Id") != rawParent && it.text("Type") != "Episode" }
                    .onEach { it.put("IsFolder", true).ofSeries(rawSeries) } }?.let { return it }
                attempt("episodes") { allRows("$show/Episodes").filter(::playable).onEach { it.ofSeries(rawSeries) } }?.let { return it }
            } else attempt("episodes") {
                val rows = allRows("$show/Episodes", "SeasonId" to rawParent)
                val oneSeason = rows.map { it.text("SeasonId") }.distinct().size == 1
                // A server may ignore SeasonId and return the whole series.
                rows.filter { row -> playable(row) && when {
                    row.text("SeasonId") == rawParent -> true
                    number >= 0 && !row.isNull("ParentIndexNumber") -> row.optInt("ParentIndexNumber", -1) == number
                    else -> row.text("SeasonId").isBlank() || oneSeason
                } }.onEach { it.ofSeries(rawSeries).put("SeasonId", rawParent) }
            }?.let { return it }
        }
        return attempt("items") { allRows("Users/${user()}/Items", "ParentId" to rawParent, "Recursive" to true,
            "IncludeItemTypes" to "Episode,Video").filter(::playable) }
    }

    /** A season of a merged series names the series it came from, and only that one lists its episodes. */
    private fun JSONObject.ofSeries(rawSeries: String) = apply { if (text("SeriesId").isBlank()) put("SeriesId", rawSeries) }

    /** Every row of a list, up to 2000, also when the server caps the page or ignores the offset.
     * The first request carries no paging, as other players send it: an imitation of Emby may know only that form. */
    private fun allRows(path: String, vararg more: Pair<String, Any>): List<JSONObject> {
        val args = linkedMapOf<String, Any>("UserId" to user(),
            "Fields" to "ParentId,Path,MediaSources,ChildCount,PrimaryImageAspectRatio,DateCreated,PremiereDate,CommunityRating")
        args.putAll(more)
        val rows = linkedMapOf<String, JSONObject>()
        var read = 0
        for (request in 1..16) {
            if (read > 0) { args["StartIndex"] = read; args["Limit"] = 200 }
            val result = try { get(path, args) } catch (error: MediaServerFailure) {
                if (read > 0 || error.code != "Server response too large") throw error
                get(path, args + ("Limit" to 200)) // a season of many hundred episodes, whole
            }
            val items = result.optJSONArray("Items") ?: break
            val before = rows.size
            for (row in items.records()) appIdOrNull(row.text("Id"))?.let { rows.putIfAbsent(it, row) }
            read += items.length()
            if (rows.size == before || rows.size >= 2000 || read >= result.optInt("TotalRecordCount") && (request == 1 || items.length() < 200)) break
        }
        return rows.values.take(2000)
    }

    private fun inShowOrder(items: JSONArray): JSONArray {
        val rows = items.records()
        if (rows.size != items.length()) return items
        if (!rows.all { it.text("Type") in setOf("Season", "Episode", "Video") })
            return inOrder(items, "title", false)
        fun index(row: JSONObject, key: String) = row.optInt(key, -1).takeIf { it >= 0 } ?: Int.MAX_VALUE
        fun name(row: JSONObject) = row.text("Name").ifBlank { basename(row.text("Path").ifBlank { row.text("FileName") }) }
        return JSONArray(rows.sortedWith(compareBy<JSONObject> { it.text("Type") != "Season" }
            .thenBy { index(it, "ParentIndexNumber") }.thenBy { index(it, "IndexNumber") }
            .thenComparator { left, right -> CloudSortedPages.natural(name(left), name(right)) }))
    }
    /** Folders first, then by the chosen field, p2 before p10; what lacks the field goes last, by name. */
    private fun inOrder(items: JSONArray, sort: String, descending: Boolean, verify: Boolean = false): JSONArray {
        val rows = items.records()
        if (rows.size != items.length()) return items // an unreadable row is counted and reported as it came
        fun name(row: JSONObject) = row.text("Name").ifBlank { basename(row.text("Path").ifBlank { row.text("FileName") }) }
        fun folder(row: JSONObject) = row.optBoolean("IsFolder") || row.optString("Type") in setOf("CollectionFolder", "Folder", "PhotoAlbum", "Series", "Season", "BoxSet", "Playlist")
        fun day(text: String) = text.takeUnless { it.isBlank() || it.startsWith("0001-") }
        fun value(row: JSONObject): Comparable<*>? = when (sort) {
            "title" -> null
            "duration" -> row.optLong("RunTimeTicks").takeIf { it > 0 }
            "rating100" -> row.optDouble("CommunityRating", 0.0).takeIf { it > 0 }
            "date" -> day(row.text("PremiereDate")) ?: row.optInt("ProductionYear").takeIf { it > 0 }?.toString()
            else -> day(row.text("DateCreated"))
        }
        val keys = rows.associateWith {
            Triple(folder(it), value(it), if (verify) it.text("SortName").ifBlank { name(it) } else name(it))
        }
        if (verify) {
            // Folder-first grouping and tied or missing values don't prove sort failure.
            val varies = keys.values.groupBy { it.first }.values.any { group ->
                group.mapNotNull { if (sort == "title") it.third.takeIf(String::isNotBlank) else it.second }.distinct().size > 1
            }
            if (!varies) return items
        }
        // Nothing to go by: the server's own order says more than one by name would.
        if (sort != "title" && keys.values.none { it.second != null }) return items
        return JSONArray(rows.sortedWith { a, b ->
            val (firstFolder, first, firstName) = keys.getValue(a); val (secondFolder, second, secondName) = keys.getValue(b)
            val names = CloudSortedPages.natural(firstName, secondName)
            when {
                firstFolder != secondFolder -> if (firstFolder) -1 else 1
                sort == "title" -> if (descending) -names else names
                first == null || second == null -> if (first == null && second == null) names else if (first == null) 1 else -1
                else -> compareValues(first, second).let { if (descending) -it else it }.let { if (it != 0) it else names }
            }
        })
    }
    /** Emby answers 0 as the size of a search for up to three characters, beside a full page of results. A size
     * smaller than what has already arrived is no size: after a full page there may be one more. */
    private fun pageTotal(reported: Int, start: Int, count: Int): Pair<Int, Boolean> {
        val reached = start + count
        return if (reported >= reached) reported to false else if (count >= 48) reached + 1 to true else reached to false
    }
    /** A search finds a film and the folder made for it, both by the same name; only the film is kept. */
    private fun withoutFilmFolders(items: JSONArray): JSONArray {
        fun path(item: JSONObject) = item.text("Path").replace('\\', '/').trimEnd('/')
        val films = items.records().filter { it.optString("Type") == "Movie" }.map(::path).filter { it.isNotBlank() }
            .flatMap { listOf(it, it.substringBeforeLast('/', "")) }.toSet()
        val kept = items.objects().filterNot { it.optString("Type") == "Folder" && it.optInt("ChildCount") == 1 && path(it).isNotBlank() && path(it) in films }
        return if (kept.size == items.length()) items else JSONArray(kept)
    }
    /** a NAS gave no byte within 15 seconds for a folder it lists by reading the disk; the sources and
     * streams asked for make it open every file. After a timeout a folder is asked once more for names alone, and
     * so are its later pages. An item's own page still asks for everything. */
    private fun listing(args: Map<String, Any>): Pair<JSONObject, Boolean> {
        val path = "Users/${user()}/Items"
        if (args["Recursive"] != false) return get(path, args) to false
        val folder = "${account.id}/${args["ParentId"]}"
        if (folder !in slowFolders) try { return get(path, args) to false } catch (error: Exception) {
            val timeout = error is java.net.SocketTimeoutException ||
                (error as? MediaServerFailure)?.transportError == "SocketTimeoutException"
            if (!timeout) throw error
        }
        val result = get(path, args + ("Fields" to "Path,ParentId"))
        if (slowFolders.size >= 256) slowFolders.clear()
        slowFolders.add(folder)
        return result to true
    }
    private fun fnosChildren(request: JSONObject, page: Int): JSONObject {
        val parent = rawId(request.getString("parent_id"))
        val seasons = request.getString("parent_type") == "Series"
        val series = if (seasons) parent else rawId(request.getString("series_id"))
        val args = linkedMapOf<String, Any>("UserId" to user())
        val start = (page - 1) * 48
        if (!seasons) {
            args["SeasonId"] = parent
            args["StartIndex"] = start
            // fnOS reports the size of this page as its total. A lookahead keeps the next page reachable.
            args["Limit"] = 49
        }
        val path = if (seasons) "Seasons" else "Episodes"
        val result = get("Shows/$series/$path", args)
        val items = result.getJSONArray("Items")
        // The seasons endpoint returns all seasons even when sent a limit and offset.
        val offset = if (seasons) start else 0
        val total = if (seasons) items.length() else maxOf(result.optInt("TotalRecordCount"), start + items.length())
        val window = JSONArray()
        for (i in offset until minOf(offset + 48, items.length())) window.put(items.get(i))
        return window.mediaPage(total, page, "Id") { item ->
            summary(item).put("series_id", series).apply { if (!seasons) put("season_id", parent) }
        }
    }
    override fun folderArtwork(id: String): JSONObject {
        val result = get("Users/${user()}/Items", mapOf("ParentId" to rawId(id), "Recursive" to false,
            "Limit" to 2, "EnableTotalRecordCount" to true, "EnableImages" to true))
        val items = result.getJSONArray("Items").objects()
        val images = JSONObject()
        // Only a unique direct movie may lend its artwork; never scan descendants or pick a
        // random member of a collection. The folder keeps its own identity and navigation.
        if (result.optInt("TotalRecordCount", items.size) == 1 && items.size == 1 &&
            !items[0].optBoolean("IsFolder") && items[0].optString("Type") in setOf("Movie", "Video")) {
            val variants = summary(items[0]).getJSONObject("image_variants")
            for (type in listOf("Thumb", "Backdrop")) variants.optJSONObject(type)?.let { images.put(type, it) }
        }
        return JSONObject().put("scene_id", id).put("image_variants", images)
    }
    // No shared native 'has no genre/tag' predicate: scan bounded pages, retaining only the
    // requested result page. Closing this request's HTTP scope also cancels the scan.
    private fun unclassified(args: LinkedHashMap<String, Any>, kind: String, page: Int): JSONObject {
        args["Limit"] = 128; args["Fields"] = "MediaSources,MediaStreams,Genres,Tags,ParentId,PrimaryImageAspectRatio"
        val out = JSONArray(); var matched = 0; var offset = 0
        val start = args.getValue("StartIndex") as Int
        while (true) {
            args["StartIndex"] = offset
            val result = get("Users/${user()}/Items", args)
            val items = result.getJSONArray("Items")
            for (node in items.summaries()) {
                if (node.getJSONArray(kind).length() == 0) {
                    if (matched in start until start + 48) out.put(node)
                    matched++
                }
            }
            offset += items.length()
            if (items.length() == 0 || offset >= result.optInt("TotalRecordCount", offset)) break
        }
        return JSONObject().put("entries", out).put("total", matched).put("page", page)
    }
    override fun candidates(request: JSONObject): JSONObject {
        val kind = request.optString("kind")
        if (kind == "tags" && account.provider == "jellyfin") {
            val args = linkedMapOf<String, Any>("UserId" to user(), "IncludeItemTypes" to "Movie,Series,Episode,Video")
            request.optString("library_id").takeIf { it.isNotBlank() }?.let { args["ParentId"] = rawId(it) }
            val tags = get("Items/Filters2", args).optJSONArray("Tags") ?: throw MediaServerFailure("Invalid server response")
            val q = request.optString("q").take(200)
            val names = (0 until tags.length()).map { tags.getString(it).take(256) }.filter { it.isNotBlank() }
                .distinct().filter { it.contains(q, ignoreCase = true) }.sortedWith(compareBy<String> { it.lowercase(java.util.Locale.ROOT) }.thenBy { it })
            val page = request.optInt("page", 1).coerceIn(1, 100000)
            return JSONObject().put("entries", JSONArray(names.drop((page - 1) * 48).take(48).map {
                JSONObject().put("id", it).put("name", it).put("count", -1)
            })).put("total", names.size).put("page", page)
        }
        val path = mapOf("genres" to "Genres", "tags" to "Tags", "performers" to "Persons", "studios" to "Studios")[kind]
            ?: throw MediaServerFailure("Server query unsupported")
        val page = request.optInt("page", 1).coerceIn(1, 100000)
        val args = linkedMapOf<String, Any>("UserId" to user(), "Recursive" to true,
            "IncludeItemTypes" to "Movie,Series,Episode,Video", "StartIndex" to (page - 1) * 48, "Limit" to 48,
            "SortBy" to "SortName", "SortOrder" to "Ascending", "Fields" to "ItemCounts")
        val parent = request.optString("library_id")
        if (parent.isNotBlank()) args["ParentId"] = rawId(parent)
        val q = request.optString("q").take(200)
        if (q.isNotBlank()) args["SearchTerm"] = q
        val result = get(path, args)
        val nodes = result.getJSONArray("Items").objects().map { data ->
            val name = data.getString("Name").take(256)
            JSONObject().put("id", if (kind in setOf("genres", "tags")) name else data.getString("Id"))
                .put("name", name).put("count", if (data.has("ChildCount")) data.optInt("ChildCount") else -1)
        }
        val (total, open) = pageTotal(result.optInt("TotalRecordCount", nodes.size), (page - 1) * 48, nodes.size)
        return JSONObject().put("entries", JSONArray(nodes)).put("total", total).put("page", page).apply { if (open) put("total_open", true) }
    }
    /** The people starred on the server, by name. A Jellyfin may ignore where a page of people starts, so there
     * the list is read whole and handed over as one page. */
    private fun favoritePeople(request: JSONObject, page: Int): JSONObject {
        mediaRequire(keepsProgress, "Server query unsupported")
        val args = linkedMapOf<String, Any>("UserId" to user(), "Recursive" to true, "Filters" to "IsFavorite",
            "SortBy" to "SortName", "SortOrder" to "Ascending", "Fields" to "PrimaryImageAspectRatio", "ImageTypeLimit" to 1)
        val q = request.optString("q").take(200)
        if (q.isNotBlank()) args["SearchTerm"] = q
        if (account.provider == "jellyfin") {
            val all = get("Persons", args).getJSONArray("Items").records().sortedBy { it.text("Name").lowercase(java.util.Locale.ROOT) }
            return JSONArray(if (page == 1) all else emptyList<JSONObject>()).mediaPage(all.size, page, "Id", ::personNode)
        }
        var start = (page - 1) * 48
        // After a star was taken off, the next page starts after what is still listed.
        if (page > 1 && request.has("start_index")) start = request.optInt("start_index").coerceIn(0, start)
        args["StartIndex"] = start; args["Limit"] = 48
        val result = get("Persons", args)
        val items = result.getJSONArray("Items")
        val (total, open) = pageTotal(result.optInt("TotalRecordCount"), start, items.length())
        return items.mediaPage(total, page, "Id", ::personNode).apply { if (open) put("total_open", true) }
    }
    /** One person as a film's own list of people gives them, with the star that list leaves out. */
    override fun person(request: JSONObject): JSONObject = JSONObject().put("person", personNode(item(mediaId(request.getString("scene_id")))))
    private fun personNode(data: JSONObject): JSONObject {
        val id = mediaId(data.opt("Id")?.toString().orEmpty()); val name = data.text("Name").take(256)
        val portrait = data.optJSONObject("ImageTags")?.text("Primary").orEmpty()
        return JSONObject().put("id", id).put("kind", "person").put("name", name).put("title", name)
            .put("favorite", data.optJSONObject("UserData")?.optBoolean("IsFavorite") ?: false).apply {
                if (portrait.isNotBlank()) put("cover_image", imageNode(id, "Primary", 0, portrait))
                put("has_cover", has("cover_image"))
            }
    }
    override fun favorite(request: JSONObject): JSONObject {
        val id = mediaId(request.getString("scene_id")); val selected = request.getBoolean("favorite")
        val data = get("Users/${user()}/FavoriteItems/${pathId(id)}", method = if (selected) "POST" else "DELETE")
        return JSONObject().put("scene_id", id).put("favorite", data.optBoolean("IsFavorite", selected))
    }
    private fun item(id: String) = get("Users/${user()}/Items/${pathId(id)}")
    private fun facets(data: JSONObject, objects: String, strings: String, nameIdentity: Boolean): JSONArray {
        val nodes = data.optJSONArray(objects).records().take(100).mapNotNull {
            val name = it.text("Name").take(256)
            val id = if (nameIdentity) name else it.text("Id")
            if (name.isBlank() || id.isBlank()) null else JSONObject().put("id", id).put("name", name).apply {
                if (objects == "People") {
                    put("role", it.text("Role").take(150)); put("type", it.text("Type"))
                    // fnOS tags every person "Person" and answers 404 for the picture: the name's initial shows instead.
                    val portrait = it.text("PrimaryImageTag"); val person = appIdOrNull(id)
                    if (person != null && portrait.isNotBlank() && !(account.provider == "fnos" && portrait == "Person")) put("cover_image", imageNode(person, "Primary", 0, portrait))
                    put("has_cover", has("cover_image"))
                }
            }
        }
        if (nodes.isNotEmpty()) return JSONArray(nodes)
        val values = data.optJSONArray(strings) ?: JSONArray()
        return JSONArray((0 until minOf(100, values.length())).mapNotNull { (values.opt(it) as? String)?.take(256) }
            .filter { it.isNotBlank() }.map { JSONObject().put("id", it).put("name", it) })
    }
    private fun summary(data: JSONObject): JSONObject {
        val id = appId(data)
        val sources = data.optJSONArray("MediaSources") ?: JSONArray()
        val source = directSource(sources) ?: JSONObject()
        val video = (source.optJSONArray("MediaStreams") ?: data.optJSONArray("MediaStreams")).records().firstOrNull { it.optString("Type") == "Video" }
        val file = basename(source.text("Path").ifBlank { data.text("Path").ifBlank { data.text("FileName") } })
        val container = data.optBoolean("IsFolder") || data.optString("Type") in setOf("CollectionFolder", "Folder", "PhotoAlbum", "Series", "Season", "BoxSet", "Playlist")
        val photo = !container && (data.optString("MediaType").equals("Photo", true) || data.optString("Type").equals("Photo", true))
        val userData = data.optJSONObject("UserData") ?: JSONObject()
        val result = JSONObject().put("id", id).put("kind", if (container) "container" else if (photo) "image" else "video").put("container", container)
            .put("title", data.text("Name").ifBlank { file }.ifBlank { "Video" }.take(256)).put("duration_ms", data.optLong("RunTimeTicks").coerceAtLeast(0) / 10000)
            .put("basename", file)
            .put("width", if (photo) data.optInt("Width") else video?.optInt("Width") ?: 0)
            .put("height", if (photo) data.optInt("Height") else video?.optInt("Height") ?: 0)
            .put("description", data.text("Overview").take(2000)).put("rating", (data.optDouble("CommunityRating", 0.0) * 10).toInt())
            .put("year", data.optInt("ProductionYear")).put("type", data.optString("Type"))
            .put("collection_type", data.text("CollectionType"))
            .put("part_count", data.optInt("PartCount", 1).coerceAtLeast(1))
            .put("video_3d_format", source.text("Video3DFormat").ifBlank { data.text("Video3DFormat") })
            .put("child_count", data.optInt("ChildCount", -1)).put("favorite", userData.optBoolean("IsFavorite"))
            .put("watched", userData.optBoolean("Played")).put("position_ms", userData.optLong("PlaybackPositionTicks").coerceAtLeast(0) / 10000)
            .put("genres", facets(data, "GenreItems", "Genres", true)).put("tags", facets(data, "TagItems", "Tags", true))
            .put("performers", facets(data, "People", "", false)).put("studios", facets(data, "Studios", "", false))
        if (keepsProgress && !container && !photo) serverProgress(result, userData)
        val tags = data.optJSONObject("ImageTags") ?: JSONObject()
        for ((input, output) in mapOf("ParentId" to "parent_id", "SeasonId" to "season_id", "SeriesId" to "series_id")) {
            appIdOrNull(data.text(input))?.let { result.put(output, it) }
        }
        if (data.text("SeriesName").isNotBlank()) result.put("series_title", data.text("SeriesName").take(256))
        if (keepsProgress && data.text("Type") in setOf("Season", "Episode")) {
            val season = data.optInt(if (data.text("Type") == "Season") "IndexNumber" else "ParentIndexNumber", -1)
            if (season in 0..99999) result.put("season_number", season)
        }
        if (keepsProgress && data.optString("Type") == "Episode" && data.optInt("ParentIndexNumber", -1) != 0) {
            val number = data.optInt("IndexNumber")
            if (number in 1..99999) result.put("episode_number", number)
            if (unavailableEpisode(data)) result.put("unavailable", true)
        } else if (keepsProgress && data.optString("Type") == "Episode") {
            // A special is numbered for the eye only: the episode picker, the playing order and the
            // comment and subtitle searches would take episode_number for one of an ordinary season.
            data.optInt("IndexNumber").takeIf { it in 1..99999 }?.let { result.put("special_number", it) }
        }
        if (account.provider != "emby" && data.text("Type") == "Episode") { // For the subtitle search and the number shown before the title.
            data.optInt("ParentIndexNumber", -1).takeIf { it in 0..999 }?.let { result.put("search_season", it) }
            data.optInt("IndexNumber", -1).takeIf { it in 1..9999 }?.let { result.put("search_episode", it) }
        }
        val variants = JSONObject()
        for (type in listOf("Primary", "Thumb", "Backdrop")) {
            val tag = if (type == "Backdrop") data.optJSONArray("BackdropImageTags")?.optString(0).orEmpty() else tags.text(type)
            if (tag.isNotBlank()) variants.put(type, imageNode(id, type, 0, tag))
        }
        // Emby can assign a folder another item's primary image instead of ImageTags.Primary.
        // Follow the server's explicit reference, including for multi-video folders.
        val primaryTag = data.text("PrimaryImageTag")
        if (!variants.has("Primary") && primaryTag.isNotBlank()) {
            val primaryId = data.text("PrimaryImageItemId")
            (if (primaryId.isBlank()) id else appIdOrNull(primaryId))?.let {
                variants.put("Primary", imageNode(it, "Primary", 0, primaryTag))
            }
        }
        result.put("image_variants", variants)
        // Artwork tags carry an index and revision, but do not say which original is animated.
        val backdropTags = data.optJSONArray("BackdropImageTags")
        if (backdropTags != null && backdropTags.length() > 0) {
            val previews = JSONArray()
            for (index in 0 until minOf(backdropTags.length(), 128)) {
                val tag = backdropTags.optString(index)
                if (tag.isNotBlank()) previews.put(imageNode(id, "Backdrop", index, tag))
            }
            result.put("preview_backdrops", previews)
        }
        val coverType = listOf("Primary", "Thumb", "Backdrop").firstOrNull { variants.has(it) }
        result.put("has_cover", coverType != null)
        if (coverType != null) result.put("cover_image", variants.getJSONObject(coverType))
        if (!container) result.put("uri", if (photo) MediaLibraryUri.photo(account.id, id) else MediaLibraryUri.scene(account.id, id))
        return result
    }
    override fun detail(id: String): JSONObject {
        val data = item(id)
        val artwork = images(data)
        val result = playableDetail(data).put("description", data.optString("Overview"))
            .put("images", artwork).put("backdrops", backdrops(data, artwork))
            .put("preview_backdrops", JSONArray(artwork.objects().filter { it.optString("image_type") == "Backdrop" }))
        var partsUnknown = false
        val additional = if (account.provider != "fnos" && (result.optInt("part_count") > 1 || partMarker.containsMatchIn(result.optString("basename")))) {
            try { additionalParts(id).onEach { appId(it) } } catch (error: Exception) {
                // Asked only because of a name such as "part1": a server that cannot answer (one made to look like
                // Emby may not have the request at all) still opens the item itself. When the server counts several
                // parts, opening one of them silently would hide the rest.
                if (result.optInt("part_count") > 1 || (error as? MediaServerFailure)?.code == "Request cancelled") throw error
                partsUnknown = true
                null
            }
        } else null
        if (additional != null) {
            val parts = (listOf(data) + additional).distinctBy { it.getString("Id") }.map { raw ->
                playableDetail(raw).apply {
                    val thumb = raw.optJSONObject("ImageTags")?.optString("Thumb").orEmpty()
                    val backdrop = raw.optJSONArray("BackdropImageTags")?.optString(0).orEmpty()
                    if (thumb.isNotBlank()) put("part_image", imageNode(getString("id"), "Thumb", 0, thumb)).put("has_cover", true)
                    else if (backdrop.isNotBlank()) put("part_image", imageNode(getString("id"), "Backdrop", 0, backdrop)).put("has_cover", true)
                }
            }
            parts.forEachIndexed { index, part ->
                val marker = partMarker.findAll(part.optString("basename")).lastOrNull()
                    ?: partMarker.findAll(part.optString("title")).lastOrNull()
                val label = marker?.groupValues?.get(1)?.lowercase() ?: "#${index + 1}"
                marker?.groupValues?.get(2)?.toLongOrNull()?.let { part.put("part_number", it) }
                part.put("part_label", label).put("title", result.getString("title") + " · " + label)
            }
            // Emby can return the main file and additional parts out of sequence. Missing
            // markers stay at the end in their original order; numeric ties are stable too.
            val ordered = parts.sortedBy { it.optLong("part_number", Long.MAX_VALUE) }
            result.put("parts", JSONArray(ordered)).put("part_count", ordered.size)
        }
        if (account.provider == "emby" && data.opt("CanDelete") == true && result.optString("kind") == "video") {
            val refused = try {
                // Deleting one file of an unknown set is never offered.
                val plan = if (partsUnknown) throw DeleteScope("parts") else deletePlan(id, data, additional)
                result.put("delete_plan", plan.view)
                null
            } catch (error: DeleteScope) {
                error.reason
            } catch (error: MediaServerFailure) {
                if (error.code == "Request cancelled") throw error
                if (error.httpStatus > 0) "http_${error.httpStatus}" else "request"
            } catch (_: org.json.JSONException) {
                // An unknown DeleteInfo response cannot authorize deletion.
                "reply"
            }
            if (refused != null) result.put("delete_refused", refused)
        }
        return result.put("actors", JSONArray(result.getJSONArray("performers").objects().filter { it.optString("type") in setOf("", "Actor", "GuestStar") }))
    }
    private fun additionalParts(id: String): List<JSONObject> {
        val parts = get("Videos/${pathId(id)}/AdditionalParts", mapOf("UserId" to user(),
            "Fields" to "MediaSources,MediaStreams,Path,Chapters", "EnableImages" to true)).getJSONArray("Items").objects()
        mediaRequire(parts.size <= 128, "Server response too large")
        return parts
    }

    /** Why deletion is not offered, as a fixed word for the menu and the log; never a path. */
    private class DeleteScope(val reason: String) : Exception(reason)
    private class DeletePlan(val token: String, val folder: String?, val view: JSONObject)

    /** What the server says it would delete with this item, for the person to read before confirming, as Emby's own
     * page does. A film in a folder of its own goes with the whole folder, a loose one with its subtitles and pictures.
     * Only the film's folder and what is inside it are accepted, and the token stands for exactly that list.
     * A wrapped id never equals the server's, so an item named in such a way is never offered for deletion. */
    private fun deletePlan(id: String, data: JSONObject, parts: List<JSONObject>? = null): DeletePlan {
        fun check(allowed: Boolean, reason: String) { if (!allowed) throw DeleteScope(reason) }
        check(account.provider == "emby" && data.optString("Id") == id && data.opt("CanDelete") == true, "item")
        check(!data.optBoolean("IsFolder") && data.optString("Type") in setOf("Movie", "Episode", "Video") &&
            data.optString("MediaType") == "Video", "type")
        val path = data.optString("Path")
        val item = deletePath(path) ?: throw DeleteScope("path")
        val folder = item.substringBeforeLast('/')
        val answer = get("Items/${mediaId(id)}/DeleteInfo", mapOf("UserId" to user())).optJSONArray("Paths") ?: throw DeleteScope("reply")
        check(answer.length() in 1..DELETE_PATHS_MAX, if (answer.length() == 0) "empty" else "many")
        val paths = (0 until answer.length()).map { index ->
            deletePath(answer.opt(index) as? String ?: "") ?: throw DeleteScope("path")
        }.distinct().sorted()
        // The top of a drive or a share is never one film's own folder.
        val whole = folder in paths && folder.trimStart('/').split('/').size > if (folder.startsWith("//")) 2 else 1
        check(paths.all { it == item || (it == folder && whole) || it.startsWith("$folder/") }, "outside")
        check(whole || item in paths, "other")
        // Of a film in parts, loose among others, Emby deletes the first part only.
        if (!whole && (data.optInt("PartCount", 1) > 1 || partMarker.containsMatchIn(basename(path))))
            check((parts ?: additionalParts(id)).all { it.optString("Id") == id || deletePath(it.optString("Path")) in paths }, "part")
        val names = if (whole) listOf(folder.substringAfterLast('/')) else
            (listOf(item) + (paths - item)).map { it.removePrefix("$folder/") }
        val identity = JSONArray(listOf(account.id, account.base, user(), id, path,
            data.optString("Etag"), data.optString("DateModified")) + paths).toString()
        val token = MessageDigest.getInstance("SHA-256").digest(identity.toByteArray(Charsets.UTF_8))
            .joinToString("") { "%02x".format(it) }
        return DeletePlan(token, folder.takeIf { whole }, JSONObject().put("token", token).put("folder", whole).put("count", names.size)
            .put("names", JSONArray(names.take(DELETE_NAMES_SHOWN).map { it.take(256) })))
    }
    /** Emby counts a folder as a film's own even when other films lie in folders inside it, and would delete them all.
     * The film's parent is that folder; versions, parts and trailers of the film itself are not listed in it. */
    private fun requireOnlyItem(id: String, data: JSONObject, folder: String) {
        val parent = data.text("ParentId")
        val listed = if (parent.isBlank()) null else get("Users/${user()}/Items", mapOf("ParentId" to parent, "Recursive" to true,
            "IsFolder" to false, "Fields" to "Path", "Limit" to DELETE_PATHS_MAX))
        val rows = listed?.optJSONArray("Items").records()
        mediaRequire(rows.any { it.text("Id") == id }, "Emby did not say which files it would delete.")
        mediaRequire(listed!!.optInt("TotalRecordCount", rows.size) <= rows.size && rows.none { row ->
            row.text("Id") != id && row.text("Path").let { it.isBlank() || deletePath(it)?.startsWith("$folder/") != false }
        }, "Emby would delete the whole folder, which also holds other videos.")
    }
    /** An absolute path with plain separators, or null for anything that cannot be compared safely. */
    private fun deletePath(path: String): String? {
        val absolute = path.startsWith('/') || path.startsWith("\\\\") || Regex("^[A-Za-z]:[/\\\\]").containsMatchIn(path)
        val windows = !path.startsWith('/')
        val plain = (if (windows) path.replace('\\', '/') else path).trimEnd('/')
        if (!absolute || plain.any { it.isISOControl() } || plain.trimStart('/').split('/').any { it.isEmpty() || it == "." || it == ".." }) return null
        return plain
    }

    override fun deleteFile(request: JSONObject): JSONObject {
        mediaRequire(account.provider == "emby", "File deletion unavailable for this source")
        val id = mediaId(request.getString("scene_id"))
        val token = request.optString("token")
        mediaRequire(token.matches(Regex("[a-f0-9]{64}")), "File deletion failed")
        val plan = try {
            val data = item(id)
            deletePlan(id, data).also { if (it.token == token && it.folder != null) requireOnlyItem(id, data, it.folder) }
        } catch (_: DeleteScope) { null } catch (error: MediaServerFailure) {
            if (error.httpStatus == 403) throw MediaServerFailure("File deletion permission denied")
            if (error.httpStatus != 404) throw error
            null
        }
        mediaRequire(plan?.token == token, "File changed; refresh the folder")
        try {
            http.release(http.open(account.endpoint("Items/$id"), method = "DELETE"))
        } catch (error: MediaServerFailure) {
            throw MediaServerFailure(when (error.httpStatus) {
                401 -> "Server authentication required"
                403 -> "File deletion permission denied"
                in 400..499 -> "File deletion failed"
                else -> "Delete result needs checking"
            })
        }
        return JSONObject().put("deleted", true).put("scene_id", id)
    }
    private fun playableDetail(data: JSONObject): JSONObject {
        val result = summary(data).let { it.put("markers", chapterMarkers(data, it.getString("id"))) }
        val sources = data.optJSONArray("MediaSources") ?: return result
        if (sources.length() <= 1) return result
        mediaRequire(sources.length() <= 128, "Server response too large")
        val defaultId = directSource(sources)?.optString("Id").orEmpty()
        val versions = sources.records().filter { it.text("Id").isNotBlank() && it.text("Id").length <= MediaLibraryUri.SOURCE_MAX }.distinctBy { it.getString("Id") }.mapIndexed { index, source ->
            val sourceId = source.getString("Id")
            val name = source.text("Name").take(256).ifBlank { basename(source.text("Path")) }.ifBlank { "${index + 1}" }
            val video = source.optJSONArray("MediaStreams").records().firstOrNull { it.optString("Type") == "Video" }
            JSONObject().put("id", result.getString("id")).put("source_id", sourceId).put("version_name", name)
                .put("uri", MediaLibraryUri.scene(account.id, result.getString("id"), sourceId))
                .put("title", result.getString("title") + " · " + name).put("default_version", sourceId == defaultId)
                .put("basename", basename(source.text("Path").ifBlank { source.text("FileName") }))
                .put("duration_ms", source.optLong("RunTimeTicks").coerceAtLeast(0) / 10000)
                .put("width", video?.optInt("Width") ?: 0).put("height", video?.optInt("Height") ?: 0)
                .put("video_3d_format", source.optString("Video3DFormat")).put("markers", chapterMarkers(source, appIdOrNull(source.text("ItemId").ifBlank { sourceId }).orEmpty()))
                // The item's server progress does not identify which version was watched.
                .put("position_ms", 0)
        }
        if (versions.size > 1) result.put("versions", JSONArray(versions))
        return result
    }
    // A chapter image is addressed by its position in the item's chapter list.
    private fun chapterMarkers(data: JSONObject, itemId: String) = JSONArray(data.optJSONArray("Chapters").records().take(500).mapIndexed { index, chapter ->
        JSONObject().put("title", chapter.optString("Name").take(150)).put("position_ms", chapter.optLong("StartPositionTicks").coerceAtLeast(0) / 10000).apply {
            val tag = chapter.optString("ImageTag")
            if (tag.isNotBlank() && itemId.isNotBlank()) put("image", imageNode(itemId, "Chapter", chapter.optInt("ChapterIndex", index), tag))
        }
    })
    private val partMarker = Regex("(?:^|[ ._-])((?:cd|part|pt|disc|disk)[ ._-]?([0-9]{1,9}))(?=[ ._-]|$)", RegexOption.IGNORE_CASE)
    private fun imageNode(id: String, type: String, index: Int, tag: String = "") = JSONObject()
        .put("id", id).put("image_type", type).put("image_index", index).put("image_tag", tag.take(256))
    private fun backdrops(data: JSONObject, artwork: JSONArray): JSONArray {
        val own = artwork.objects().filter { it.optString("image_type") == "Backdrop" }
        if (own.isNotEmpty()) return JSONArray(own.take(12))
        val parent = data.optString("ParentBackdropItemId")
        val tags = data.optJSONArray("ParentBackdropImageTags") ?: JSONArray()
        if (parent.isNotBlank() && tags.length() > 0) {
            val id = appIdOrNull(parent)
            val inherited = if (id != null) (0 until minOf(12, tags.length())).mapNotNull { index ->
                tags.optString(index).takeIf { it.isNotBlank() }?.let { imageNode(id, "Backdrop", index, it) }
            } else emptyList()
            if (inherited.isNotEmpty()) return JSONArray(inherited)
        }
        // Keep portrait posters and chapter thumbnails out of a page-wide background.
        val thumbs = artwork.objects().filter { it.optString("image_type") == "Thumb" }.take(1)
        if (thumbs.isNotEmpty()) return JSONArray(thumbs)
        return JSONArray(artwork.objects().filter { it.optString("image_type") == "Screenshot" &&
            it.optInt("width") > it.optInt("height") && it.optInt("height") > 0 }.take(12))
    }
    private fun images(data: JSONObject): JSONArray {
        val id = appId(data); val tags = data.optJSONObject("ImageTags") ?: JSONObject()
        val images = linkedMapOf<String, JSONObject>()
        fun add(type: String, index: Int) {
            if (type !in setOf("Primary", "Thumb", "Backdrop", "Screenshot", "Art", "Banner") || index !in 0..9999) return
            val tag = if (type == "Backdrop") data.optJSONArray("BackdropImageTags")?.optString(index).orEmpty() else tags.optString(type)
            images["$type/$index"] = imageNode(id, type, index, tag)
        }
        for (type in listOf("Primary", "Thumb", "Art", "Banner")) if (tags.optString(type).isNotBlank()) add(type, 0)
        for (index in 0 until minOf(128, data.optJSONArray("BackdropImageTags")?.length() ?: 0)) add("Backdrop", index)
        try {
            imageList(id).forEach {
                val type = it.optString("ImageType"); val index = it.optInt("ImageIndex", 0)
                add(type, index)
                images["$type/$index"]?.put("width", it.optInt("Width"))?.put("height", it.optInt("Height"))
            }
        } catch (error: Exception) {
            if (error is MediaServerFailure && error.code in setOf("Request cancelled", "Server authentication required")) throw error
            // A server without image enumeration still supplies its tagged images.
        }
        return JSONArray(images.values.take(128))
    }
    fun previewBackdrops(id: String): JSONArray {
        val itemId = mediaId(id)
        return JSONArray(imageList(itemId).filter { it.optString("ImageType") == "Backdrop" }.mapNotNull {
            val index = it.optInt("ImageIndex", 0)
            if (index in 0..9999) imageNode(itemId, "Backdrop", index, it.optString("ImageTag")) else null
        }.distinctBy { it.getInt("image_index") })
    }
    private fun imageList(id: String): List<JSONObject> {
        val raw = http.bytes(account.endpoint("Items/${pathId(id)}/Images"), 1024 * 1024)
        return JSONArray(String(raw, Charsets.UTF_8)).objects().take(128)
    }
    override fun preview(request: JSONObject): JSONObject {
        val id = mediaId(request.getString("scene_id")); val source = request.optString("source_id")
        val position = request.optLong("position_ms").coerceAtLeast(0)
        mediaRequire(source.length <= MediaLibraryUri.SOURCE_MAX, "Invalid server request")
        return when (account.provider) {
            "jellyfin" -> tilePreview(id, source, position)
            "emby" -> bifPreview(id, source, position)
            else -> MediaServerPreview.unavailable()
        }
    }
    /** Part of a file; null when the server ignores the range for anything but the start of the file. */
    private fun slice(uri: URI, from: Long, length: Int): ByteArray? {
        val connection = http.open(uri, range = "bytes=$from-${from + length - 1}")
        try {
            if (connection.responseCode != 206 && from != 0L) return null
            return connection.inputStream.use { stream ->
                val result = ByteArray(length); var at = 0
                while (at < length) { val n = stream.read(result, at, length - at); if (n < 0) break; at += n }
                if (at == length) result else result.copyOf(at)
            }
        } finally { http.release(connection) }
    }
    private inline fun <T : Any> previewSet(key: String, load: () -> T?): Any {
        MediaServerPreview.known(key)?.let { return it }
        val loaded: Any = try { load() ?: MediaServerPreview.None } catch (e: MediaServerFailure) {
            // A server without stills answers 404; cancellation and sign-in problems say nothing about the video.
            if (e.code in setOf("Request cancelled", "Server authentication required", "Server unavailable")) throw e
            MediaServerPreview.None
        }
        MediaServerPreview.remember(key, loaded)
        return loaded
    }
    /** Emby keeps every still of a video in one BIF file: read its index once, then one still at a time. */
    private fun bifPreview(id: String, source: String, position: Long): JSONObject {
        // Each version of an Emby video is an item of its own, named in the version's source id.
        val item = if (source.isEmpty()) id else Regex("mediasource_(\\d{1,20})").matchEntire(source)?.groupValues?.get(1) ?: return MediaServerPreview.unavailable()
        val uri = account.endpoint("Videos/${pathId(item)}/index.bif?Width=${MediaServerPreview.WIDTH}")
        val bif = previewSet("${account.id}/bif/$item") {
            val (count, interval) = slice(uri, 0, MediaServerPreview.BIF_HEADER)?.let(MediaServerPreview::bifHeader) ?: return@previewSet null
            if (count == 0) return@previewSet null
            slice(uri, MediaServerPreview.BIF_HEADER.toLong(), (count + 1) * 8)?.let { MediaServerPreview.bifIndex(it, count, interval) }
        } as? MediaServerPreview.Bif ?: return MediaServerPreview.unavailable()
        val index = MediaServerPreview.bifFrame(bif, position)
        val size = bif.offsets[index + 1] - bif.offsets[index]
        mediaRequire(size in 1..1024 * 1024, "Server response too large")
        val jpeg = slice(uri, bif.offsets[index], size.toInt())?.takeIf { it.size.toLong() == size } ?: return MediaServerPreview.unavailable()
        return MediaServerPreview.frame(index, bif.times.size, bif.times[index], bif.times.getOrElse(index + 1) { bif.times[index] + 86400000L }, jpeg)
    }
    /** Jellyfin lays its stills out on sheets of tiles: fetch the sheet a position falls on and cut its tile out. */
    private fun tilePreview(id: String, source: String, position: Long): JSONObject {
        val tiles = previewSet("${account.id}/tiles/$id/$source") {
            val all = get("Users/${user()}/Items/$id", mapOf("Fields" to "Trickplay")).optJSONObject("Trickplay") ?: return@previewSet null
            val key = when {
                source.isNotEmpty() -> source.takeIf { all.has(it) }
                all.has(id) -> id
                else -> all.keys().asSequence().firstOrNull()
            } ?: return@previewSet null
            val widths = all.optJSONObject(key) ?: return@previewSet null
            val width = widths.keys().asSequence().mapNotNull { it.toIntOrNull() }.minByOrNull { kotlin.math.abs(it - MediaServerPreview.WIDTH) } ?: return@previewSet null
            MediaServerPreview.tiles(key, widths.optJSONObject(width.toString()) ?: return@previewSet null)
        } as? MediaServerPreview.Tiles ?: return MediaServerPreview.unavailable()
        val index = (position / tiles.interval).coerceIn(0, tiles.count - 1L).toInt()
        val perSheet = tiles.columns * tiles.rows; val sheet = index / perSheet; val cell = index % perSheet
        val address = "Videos/$id/Trickplay/${tiles.width}/$sheet.jpg?" + mediaQuery(mapOf("MediaSourceId" to tiles.source))
        val key = "${account.id}/$address"
        val bytes = MediaServerPreview.tile(key) ?: http.bytes(account.endpoint(address), 8 * 1024 * 1024).also { MediaServerPreview.rememberTile(key, it) }
        val jpeg = MediaServerPreview.crop(bytes, cell % tiles.columns * tiles.width, cell / tiles.columns * tiles.height, tiles.width, tiles.height)
        return MediaServerPreview.frame(index, tiles.count, index * tiles.interval, (index + 1) * tiles.interval, jpeg)
    }
    override fun cover(id: String): URI = account.endpoint("Items/${pathId(id)}/Images/Primary?maxWidth=512&quality=85")
    override fun image(id: String, type: String, index: Int, tag: String, width: Int, original: Boolean): URI {
        mediaRequire(type in setOf("Primary", "Thumb", "Backdrop", "Screenshot", "Art", "Banner", "Chapter") && index in 0..9999, "Cover unavailable")
        mediaRequire(tag.length <= 256 && width in 64..1024, "Invalid server request")
        val args = if (original) linkedMapOf<String, Any>() else linkedMapOf<String, Any>("maxWidth" to width, "maxHeight" to width, "quality" to 85)
        if (tag.isNotBlank()) args["tag"] = tag
        val plain = index == 0 && (account.provider == "fnos" || account.id in plainImages)
        return account.endpoint("Items/${pathId(id)}/Images/$type${if (plain) "" else "/$index"}?" + mediaQuery(args))
    }
    /** A NAS's Emby-compatible server listed pictures and then refused every one. Emby takes the first
     * picture with or without its number, fnOS only without; such a server may be the same, so a refused picture is
     * asked for once more without it, and if that works so are this server's others. */
    override fun <T> readImage(id: String, type: String, index: Int, tag: String, width: Int, read: (URI) -> T): T {
        val numbered = image(id, type, index, tag, width)
        try { return read(numbered) } catch (error: MediaServerFailure) {
            val refused = error.httpStatus >= 400 || error.code == "Cover unavailable"
            val address = numbered.toString(); val plain = address.replaceFirst("/Images/$type/0?", "/Images/$type?")
            if (account.provider != "emby" || plain == address || !refused ||
                error.code == "Server authentication required") throw error
            try {
                return read(URI(plain)).also { plainImages.add(account.id) }
            } catch (second: MediaServerFailure) { error.addSuppressed(second); throw error }
        }
    }
    private fun basename(path: String): String = if (path.startsWith("http://", true) || path.startsWith("https://", true))
        mediaAddress(path)?.path.orEmpty().substringAfterLast('/')
        else path.substringAfterLast('/').substringAfterLast('\\')
    private fun directSource(sources: JSONArray): JSONObject? = sources.records().firstOrNull {
        it.optBoolean("SupportsDirectPlay", true) && it.optString("Protocol", "File").lowercase() in directProtocols && !it.optBoolean("RequiresOpening") && !it.optBoolean("IsInfiniteStream")
    }
    private fun refused(data: JSONObject, sourceId: String) =
        MediaServerFailure(NO_ORIGINAL, serverDetail = streamRefusal(data, sourceId))
    override fun photo(id: String): MediaStreamLink {
        val data = item(id)
        mediaRequire(!data.optBoolean("IsFolder") &&
            (data.optString("MediaType").equals("Photo", true) || data.optString("Type").equals("Photo", true)), "Photo unavailable")
        // Fetch the original bytes: artwork endpoints resize/re-encode and can lose stereo/EXIF/alpha metadata.
        return MediaStreamLink(account.endpoint("Items/${pathId(id)}/File"),
            "photo:$id:" + data.optString("Etag") + ":" + data.optString("DateModified"),
            basename = basename(data.optString("Path")))
    }
    override fun stream(id: String): MediaStreamLink = stream(id, "")
    override fun stream(id: String, sourceId: String): MediaStreamLink {
        val data = playbackInfo(id, sourceId, user())
        val sources = data.optJSONArray("MediaSources")
            ?: throw if (data.text("ErrorCode").isEmpty()) MediaServerFailure("Video unavailable") else refused(data, sourceId)
        // Direct play preserves the file and enables true byte seeking through our proxy.
        val candidates = if (sourceId.isEmpty()) sources else JSONArray(sources.records().filter { it.optString("Id") == sourceId })
        val source = directSource(candidates)
            ?: throw refused(data, sourceId)
        val selectedId = source.getString("Id")
        mediaRequire(selectedId.length in 1..1024)
        val playback = MediaServerPlaybackContext(rawId(id), selectedId,
            data.optString("PlaySessionId").ifBlank { UUID.randomUUID().toString().replace("-", "") },
            source.optJSONArray("MediaStreams").records().filter { it.optString("Type") == "Audio" && !it.optBoolean("IsExternal") }
                .mapNotNull { it.optInt("Index", -1).takeIf { index -> index >= 0 } }.toSet(),
            source.optJSONArray("MediaStreams").records().filter { it.optString("Type") == "Subtitle" && !it.optBoolean("IsExternal") }
                .mapNotNull { it.optInt("Index", -1).takeIf { index -> index >= 0 } }.toSet())
        val protocol = source.optString("Protocol", "File").lowercase()
        val remote = protocol in setOf("http", "https") || source.optBoolean("IsRemote")
        val url = if (remote) mediaAddress(source.optString("Path")) else null
        val refusal = if (remote) remoteRefusal(source.optString("Path"), url) else ""
        val identity = selectedId + ":" + source.optLong("Size") + ":" + source.optString("ETag")
        val subtitles = runCatching { subtitleLinks(id, source) }.getOrDefault(emptyList())
        val pictures = runCatching { pictureLinks(id, source) }.getOrDefault(emptyList())
        val audio = runCatching { audioLinks(source) }.getOrDefault(emptyList())
        val streamArgs = mapOf("Static" to true, "MediaSourceId" to selectedId,
            "PlaySessionId" to playback.playSessionId)
        // A remote source whose address this player cannot open itself still plays through its server.
        val basename = source.optString("Path").let { if (remote) it.substringBefore('?') else it }.ifBlank { source.optString("FileName") }
            .substringAfterLast('/').substringAfterLast('\\').ifBlank {
                if (source.optString("Container").equals("iso", true)) "video.iso" else ""
            }
        val server = MediaStreamLink(account.endpoint("Videos/${pathId(id)}/stream?" + mediaQuery(streamArgs)),
            identity, subtitles, audio, basename, playback = playback, refusal = refusal, pictures = pictures)
        if (url != null && refusal.isEmpty()) {
            val headerData = source.optJSONObject("RequiredHttpHeaders") ?: JSONObject()
            val headers = headerData.keys().asSequence().associateWith { headerData.getString(it) }
            // The source's own address may resolve only on the server's side (a Docker name, a LAN-only
            // host behind a .strm file); the server can still read it for us (Space Pro, 2026-12-11).
            return MediaStreamLink(url, identity, subtitles, audio,
                url.path.substringAfterLast('/'), remote = true, headers = headers, playback = playback, server = server, pictures = pictures)
        }
        return server
    }
    override fun beside(id: String, name: String): MediaStreamLink? {
        val data = item(id)
        fun named(row: JSONObject) = basename(row.optString("Path")).equals(name, true)
        // Files this alike may have become two versions of one item.
        data.optJSONArray("MediaSources").records().firstOrNull(::named)?.let { return stream(id, it.getString("Id")) }
        val parent = data.text("ParentId").ifBlank { return null }
        for (page in 0 until 10) {
            val rows = get("Users/${user()}/Items", mapOf("ParentId" to parent, "Recursive" to false, "Fields" to "Path",
                "StartIndex" to page * 500, "Limit" to 500)).optJSONArray("Items").records()
            rows.firstOrNull { !it.optBoolean("IsFolder") && named(it) }?.let { return stream(appId(it)) }
            if (rows.size < 500) return null
        }
        return null
    }
    /** Why a source's own address is not opened directly, as a fixed label; empty when it is. */
    private fun remoteRefusal(path: String, url: URI?): String = when {
        path.isBlank() -> "empty"
        url == null -> "unparsed"
        url.scheme !in setOf("http", "https") -> "scheme"
        url.host.isNullOrEmpty() -> "host"
        url.rawUserInfo != null -> "credentials"
        else -> ""
    }
    private fun audioLinks(source: JSONObject): List<MediaAudioLink> {
        val video = source.optString("Path").substringAfterLast('/').substringAfterLast('\\')
        if (video.isBlank()) return emptyList()
        val files = (source.optJSONArray("MediaStreams") ?: JSONArray()).objects().filter {
            it.optString("Type") == "Audio" && it.optBoolean("IsExternal") && it.optString("DeliveryUrl").isNotBlank()
        }.associateBy { it.optString("Path").substringAfterLast('/').substringAfterLast('\\') }
        return SidecarAudio.select(video, files.keys).mapNotNull { name ->
            val item = files.getValue(name)
            val url = account.endpoint("").resolve(item.getString("DeliveryUrl"))
            if (!account.accepts(url)) return@mapNotNull null
            MediaAudioLink(url, source.getString("Id") + ":audio:" + item.optInt("Index"), SidecarAudio.title(video, name))
        }
    }
    private fun playbackInfo(id: String, sourceId: String, userId: String): JSONObject {
        val args = linkedMapOf<String, Any>()
        if (userId.isNotEmpty()) args["UserId"] = userId
        if (sourceId.isNotEmpty()) args["MediaSourceId"] = sourceId
        // the server took over 15 seconds to answer while its browsing was fine; it probes
        // the file on this request. Ask once more before reporting it.
        return try { get("Items/${pathId(id)}/PlaybackInfo", args) } catch (error: MediaServerFailure) {
            if (error.transportError != "SocketTimeoutException") throw error
            get("Items/${pathId(id)}/PlaybackInfo", args)
        }
    }

    fun subtitlesForVersion(id: String, sourceId: String): List<MediaSubtitleLink> {
        val source = playbackInfo(id, sourceId, account.userId).optJSONArray("MediaSources")
            ?.objects()?.singleOrNull { it.optString("Id") == sourceId } ?: return emptyList()
        return subtitleLinks(id, source)
    }

    private fun subtitleUrl(id: String, source: JSONObject, index: Int, extension: String): URI {
        val sourceId = source.getString("Id")
        mediaRequire(sourceId != "." && sourceId != "..")
        val segment = URLEncoder.encode(sourceId, "UTF-8").replace("+", "%20")
        return account.endpoint("Videos/${pathId(id)}/$segment/Subtitles/$index/Stream.$extension")
    }
    /** Both servers hand out a SUP as it is (Jellyfin 12.2, Emby 4.10.3). Of an IDX with its SUB, Jellyfin gives
     *  only the index and Emby only the pictures, so those stay out. */
    private fun pictureLinks(id: String, source: JSONObject): List<MediaSubtitleLink> {
        if (account.provider !in setOf("emby", "jellyfin")) return emptyList()
        val names = HashSet<String>()
        return (source.optJSONArray("MediaStreams") ?: JSONArray()).objects().filter {
            it.optString("Type") == "Subtitle" && it.optBoolean("IsExternal") && it.optInt("Index", -1) >= 0 &&
                it.optString("Codec").lowercase() in setOf("sup", "pgssub", "hdmv_pgs_subtitle")
        }.distinctBy { it.getInt("Index") }.take(8).map { caption ->
            val index = caption.getInt("Index")
            val language = caption.optString("Language").take(80)
            // Named like a file beside the film: the language is read from it, and a choice is remembered by it.
            val stem = caption.optString("Path").substringAfterLast('/').substringAfterLast('\\').substringBeforeLast('.').ifBlank {
                listOf(caption.optString("DisplayTitle"), language).filter(String::isNotBlank).joinToString(".")
            }.map { if (it == '/' || it == '\\' || it.code < 32) ' ' else it }.joinToString("").trimStart('.', ' ').take(900).ifBlank { "PGS" }
            val title = "$stem.sup".takeIf { names.add(it.lowercase()) } ?: "$stem.$index.sup".also { names.add(it.lowercase()) }
            MediaSubtitleLink(subtitleUrl(id, source, index, "sup"), title, "sup", language)
        }
    }

    private fun subtitleLinks(id: String, source: JSONObject): List<MediaSubtitleLink> {
        val textCodecs = setOf("srt", "subrip", "ass", "ssa", "vtt", "webvtt", "smi", "sami", "subviewer", "microdvd", "mov_text")
        return (source.optJSONArray("MediaStreams") ?: JSONArray()).objects().filter {
            it.optString("Type") == "Subtitle" && it.optBoolean("IsExternal") && it.optInt("Index", -1) >= 0 &&
                (it.optBoolean("IsTextSubtitleStream") || it.optString("Codec").lowercase() in textCodecs)
        }.distinctBy { it.getInt("Index") }.take(8).map { caption ->
            val index = caption.getInt("Index")
            val title = caption.optString("DisplayTitle").ifBlank { caption.optString("Title") }
                .ifBlank { caption.optString("Language").ifBlank { "SRT ${index + 1}" } }.take(150)
            MediaSubtitleLink(subtitleUrl(id, source, index, "srt"), title,
                language = caption.optString("Language").take(80))
        }
    }
    private companion object {
        /** Folders that timed out with every field, for this run of the app. */
        val slowFolders: MutableSet<String> = java.util.concurrent.ConcurrentHashMap.newKeySet()
        /** Servers that gave their first pictures only without a number, for this run of the app. */
        val plainImages: MutableSet<String> = java.util.concurrent.ConcurrentHashMap.newKeySet()
        const val DELETE_PATHS_MAX = 512
        const val DELETE_NAMES_SHOWN = 6
    }
}
