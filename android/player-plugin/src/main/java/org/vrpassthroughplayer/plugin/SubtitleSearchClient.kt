package org.vrpassthroughplayer.plugin

import okhttp3.Call
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import org.json.JSONArray
import org.json.JSONObject
import java.io.IOException
import java.util.concurrent.TimeUnit

/** Called on a dedicated serial queue. Paid links and tickets never cross the Godot bridge. */
internal class SubtitleSearchClient(private val store: DownloadedSubtitleStore, private val transport: Call.Factory? = null) {
    companion object {
        // Listing or restoring local subtitles must not initialize the network stack.
        private val http by lazy {
            OkHttpClient.Builder().followRedirects(false).followSslRedirects(false)
                .retryOnConnectionFailure(false).callTimeout(25, TimeUnit.SECONDS).build()
        }
    }
    private class Failure(val code: String, val retryAt: String = "") : Exception()
    private data class Candidate(val item: JSONObject, val ticket: String)
    private val results = mutableMapOf<String, Candidate>()
    private var owner = ""
    private var lastQuery = ""
    private var lastSearch = 0L
    @Volatile private var call: Call? = null
    fun cancel() { call?.cancel() }

    private fun fetch(request: Request, max: Int, active: () -> Boolean): ByteArray {
        val current = (transport ?: http).newCall(request)
        call = current
        try {
            if (!active()) throw Failure("cancelled")
            current.execute().use { response ->
                if (response.code != 200) {
                    // Wyzie can return the same statuses. Only our relay knows the network and daily boundaries.
                    val scope = response.header("X-Subtitle-Limit")
                    val reason = when {
                        response.code == 429 && scope == "network-hour" -> "network_hour"
                        response.code == 402 && scope == "service-day" -> "service_day"
                        else -> ""
                    }
                    val retry = response.header("Retry-After")?.toLongOrNull()
                    if (reason.isNotEmpty() && retry != null && retry in 1L..86400L) {
                        val reset = (response.headers.getDate("Date")?.time ?: System.currentTimeMillis()) + retry * 1000L
                        throw Failure(reason, java.text.SimpleDateFormat("HH:mm", java.util.Locale.ROOT).format(java.util.Date(reset)))
                    }
                    throw Failure(when (response.code) {
                        404 -> "empty"
                        409, 410 -> "expired"
                        429 -> "limited"
                        402 -> "budget"
                        413, 422 -> "invalid"
                        else -> "unavailable"
                    })
                }
                val body = response.body ?: throw Failure("invalid")
                if (body.contentLength() > max) throw Failure("invalid")
                val source = body.source()
                if (source.request(max.toLong() + 1)) throw Failure("invalid")
                return source.readByteArray()
            }
        } catch (_: IOException) { throw Failure("offline") }
        finally { call = null }
    }
    private fun post(action: String, body: JSONObject, limit: Int, active: () -> Boolean): ByteArray =
        fetch(Request.Builder().url("https://subtitles.example.invalid/v1/subtitles/$action")
            .post(body.toString().toRequestBody("application/json".toMediaType())).build(), limit, active)

    private fun clean(value: String) = value.replace(Regex("""[\p{Cntrl}\p{Cf}]"""), " ").trim().take(150)
    private fun safeTitle(value: String): String {
        val text = clean(value)
        return if (text.any { it in "/\\?&#=@:" } || text.matches(Regex("[a-zA-Z0-9_-]{30,}"))) "" else text
    }
    private fun hint(name: String): JSONObject {
        val base = if (name.contains("://")) "" else name.substringAfterLast('/').substringAfterLast('\\')
        val number = LocalLibraryNames.episode(base)
        val query = safeTitle(LocalLibraryNames.title(base))
        return JSONObject().put("query", query).put("year", LocalLibraryNames.year(base))
            .put("season", number?.season ?: -1).put("episode", number?.episode ?: -1)
    }
    private val titleId = Regex("""(?:tt)?[1-9]\d{0,11}|tt0\d{5,11}""")
    private fun titles(input: JSONObject, active: () -> Boolean): JSONObject {
        val query = input.getString("query").trim()
        require(query.length in 2..150 && query == safeTitle(query))
        val locale = input.optString("locale").takeIf { it in setOf("zh-CN", "zh-TW", "ja-JP", "en-US") } ?: "en-US"
        val url = "https://sub.wyzie.io/api/tmdb/search".toHttpUrl().newBuilder()
            .addQueryParameter("q", query).addQueryParameter("language", locale).build()
        val data = JSONObject(fetch(Request.Builder().url(url).build(), 512 * 1024, active).toString(Charsets.UTF_8))
        val list = data.getJSONArray("results")
        val choices = JSONArray()
        for (i in 0 until minOf(10, list.length())) {
            val row = list.getJSONObject(i)
            val id = row.optString("id")
            val type = row.optString("mediaType")
            if (!titleId.matches(id) || type !in setOf("movie", "tv")) continue
            choices.put(JSONObject().put("id", id).put("type", type).put("title", clean(row.optString("title")))
                .put("year", row.optInt("releaseYear", 0)))
        }
        return JSONObject().put("titles", choices)
    }

    private fun search(key: String, input: JSONObject, active: () -> Boolean): JSONObject {
        val id = input.getString("id")
        val type = input.getString("type")
        val language = input.getString("language")
        require(titleId.matches(id) && type in setOf("movie", "tv") && language.matches(Regex("[a-z]{2,3}(,[a-z]{2,3})?")))
        val selected = JSONObject().put("id", id).put("type", type)
        if (type == "tv") {
            val season = input.getInt("season")
            val episode = input.getInt("episode")
            require(season in 0..999 && episode in 1..9999)
            selected.put("season", season).put("episode", episode)
        }
        val work = "$type/$id/" + selected.optInt("season", -1) + "/" + selected.optInt("episode", -1)
        val body = JSONObject(selected.toString()).put("language", language).put("more", input.optBoolean("more"))
        selected.put("title", clean(input.optString("title"))).put("year", input.optInt("year", 0))
        val query = "$work/$language/" + input.optBoolean("more")
        if (owner == key && lastQuery == query && System.nanoTime() - lastSearch < TimeUnit.MINUTES.toNanos(9))
            return options(selected)
        lastQuery = ""
        results.clear()
        owner = key
        val rows = JSONObject(post("search", body, 1024 * 1024, active).toString(Charsets.UTF_8)).getJSONArray("items")
        if (!active()) throw Failure("cancelled")
        if (input.optBoolean("remember")) store.remember(key, selected)
        for (i in 0 until minOf(100, rows.length())) {
            val row = rows.getJSONObject(i)
            val format = row.getString("format")
            val ref = row.getString("ref")
            val lang = row.getString("language")
            val ticket = row.getString("ticket")
            if (format !in setOf("srt", "ass", "ssa", "vtt") || ref.length !in 1..160 || lang.length !in 2..24 ||
                ticket.length !in 1..8192 || ref in results) continue
            val version = clean(row.optString("release")).replace('/', '-').replace('\\', '-')
            val item = JSONObject().put("work", work).put("ref", ref).put("language", lang).put("format", format)
                .put("label", "$lang $version".trim()).put("release", version)
                .put("machine", row.optBoolean("machine")).put("hi", row.optBoolean("hi"))
            results[ref] = Candidate(item, ticket)
        }
        lastQuery = query
        lastSearch = System.nanoTime()
        return options(selected)
    }

    private fun options(selected: JSONObject): JSONObject {
        val items = JSONArray()
        val local = store.references()
        for ((ref, candidate) in results) {
            val item = candidate.item
            items.put(JSONObject(item.toString()).put("local", (item.getString("work") to ref) in local))
        }
        return JSONObject().put("items", items).put("choice", selected)
    }

    fun run(key: String, input: JSONObject, active: () -> Boolean): JSONObject = try {
        when (input.getString("action")) {
            "list" -> store.list(key).put("hint", hint(input.optString("name")))
            "titles" -> titles(input, active)
            "search" -> search(key, input, active)
            "download" -> {
                val ref = input.getString("ref")
                val match = results[ref]?.takeIf { key == owner } ?: throw Failure("expired")
                val found = store.find(match.item.getString("work"), ref)
                if (found == null) lastQuery = "" // A redeemed ticket cannot be issued again from memory.
                val bytes = if (found != null) null else post("download", JSONObject().put("ticket", match.ticket),
                    SubtitleEncoding.MAX_BYTES, active)
                if (!active()) throw Failure("cancelled")
                val uri = try { store.link(key, found ?: match.item, bytes) }
                    catch (_: IllegalArgumentException) { throw Failure("invalid") }
                store.list(key).put("saved", uri).put("ref", ref)
            }
            "remove" -> {
                store.remove(key, input.getString("uri"))
                store.list(key)
            }
            else -> throw Failure("invalid")
        }
    } catch (e: Exception) {
        JSONObject().put("error", when (e) {
            is Failure -> e.code
            is IOException -> "storage"
            is IllegalArgumentException -> "invalid"
            else -> "unavailable"
        }).also { if (e is Failure && e.retryAt.isNotEmpty()) it.put("retry_at", e.retryAt) }
    }
}
