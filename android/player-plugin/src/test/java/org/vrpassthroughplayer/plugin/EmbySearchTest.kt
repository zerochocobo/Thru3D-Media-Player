package org.vrpassthroughplayer.plugin

import java.net.URI
import java.net.URLDecoder
import java.util.concurrent.CopyOnWriteArrayList
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import org.vrpassthroughplayer.plugin.MediaServerClientTest.Fixture
import org.vrpassthroughplayer.plugin.MediaServerClientTest.Reply

/** "Search does not show everything": Emby 4.10.3 gives 0 as the size of a search for up to three characters. */
class EmbySearchTest {
    private fun args(request: String) = URI(request.split(' ')[1]).rawQuery.orEmpty().split('&').filter { '=' in it }
        .associate { it.substringBefore('=') to URLDecoder.decode(it.substringAfter('='), "UTF-8") }
    private fun account(url: String, provider: String = "emby") = MediaServerAccount("search", "Test", url, "fake", provider, "user1")
    private fun film(index: Int) = JSONObject().put("Id", "film$index").put("Name", "Film $index").put("Type", "Movie")
    private fun page(items: List<JSONObject>, total: Int) =
        Reply(body = JSONObject().put("Items", JSONArray(items)).put("TotalRecordCount", total).toString().toByteArray())

    /** Pages through [count] results as the list does, from a server that reports [size]. */
    private fun read(count: Int, size: (Int) -> Int, provider: String = "emby"): List<JSONObject> {
        Fixture { request, _, _ ->
            val start = args(request)["StartIndex"]!!.toInt()
            page((start until minOf(count, start + 48)).map(::film), size(start))
        }.use { server ->
            MediaServerHttp(account(server.url, provider)).use { http ->
                val client = EmbyClient(account(server.url, provider), http)
                val pages = mutableListOf<JSONObject>()
                while (true) {
                    val shown = pages.sumOf { it.getJSONArray("entries").length() }
                    if (pages.isNotEmpty() && (shown >= pages.last().getInt("total") || pages.last().getJSONArray("entries").length() < 48)) return pages
                    pages.add(client.browse(JSONObject().put("q", "ab").put("page", pages.size + 1)))
                }
            }
        }
    }

    @Test fun aSearchWithoutASizeIsReadToItsEnd() {
        for (provider in listOf("emby", "jellyfin")) {
            val pages = read(110, { 0 }, provider)
            assertEquals(listOf(48, 48, 14), pages.map { it.getJSONArray("entries").length() })
            assertEquals(listOf(49, 97, 110), pages.map { it.getInt("total") })
            assertEquals(listOf(true, true, false), pages.map { it.optBoolean("total_open") })
        }
        // Exactly one full page: the next one is empty and settles the size.
        assertEquals(listOf(49 to true, 48 to false), read(48, { 0 }).map { it.getInt("total") to it.optBoolean("total_open") })
        assertEquals(listOf(3 to false), read(3, { 0 }).map { it.getInt("total") to it.optBoolean("total_open") })
        assertEquals(listOf(60 to false, 60 to false), read(60, { 60 }).map { it.getInt("total") to it.optBoolean("total_open") })
    }

    @Test fun aSearchAlsoAsksForWhatHoldsTheVideos() {
        val asked = CopyOnWriteArrayList<Map<String, String>>()
        Fixture { request, _, _ -> asked.add(args(request)); page(emptyList(), 0) }.use { server ->
            fun types(request: JSONObject, provider: String = "emby"): Set<String> {
                asked.clear()
                MediaServerHttp(account(server.url, provider)).use { EmbyClient(account(server.url, provider), it).browse(request) }
                return asked.single().getValue("IncludeItemTypes").split(',').toSet()
            }
            val videos = setOf("Movie", "Episode", "Video", "Photo")
            assertEquals(videos, types(JSONObject()))
            assertEquals(videos + setOf("Series", "BoxSet", "Folder", "PhotoAlbum"), types(JSONObject().put("q", "ab")))
            for (library in listOf("movies", "tvshows"))
                assertEquals(videos + setOf("Series", "BoxSet"), types(JSONObject().put("q", "ab").put("collection_type", library)))
            assertEquals(videos + setOf("Series", "BoxSet"), types(JSONObject().put("q", "ab"), "fnos"))
            // "I only see my starred films": a starred series carries the star itself, its episodes do not.
            val starred = JSONObject().put("favorites", true)
            assertEquals(videos + setOf("Series", "Season", "BoxSet", "Folder", "PhotoAlbum"), types(starred))
            assertEquals("IsFavorite", asked.single()["Filters"])
            assertEquals(videos + setOf("Series", "Season", "BoxSet"), types(starred, "fnos"))
            for (facet in listOf("genres", "tags", "performers", "studios")) {
                assertEquals(videos + "Series", types(JSONObject().put(facet, JSONArray(listOf("a1")))))
                assertEquals(videos, types(JSONObject().put(facet, JSONArray())))
            }
            assertEquals(videos, types(JSONObject().put("watched", false)))
            asked.clear()
            MediaServerHttp(account(server.url)).use { EmbyClient(account(server.url), it).candidates(JSONObject().put("category", "performers").put("kind", "performers")) }
            assertTrue("Series" in asked.single().getValue("IncludeItemTypes").split(','))
        }
    }

    @Test fun aFilmsOwnFolderIsNotASecondResult() {
        val film = film(1).put("Path", "/media/One (2001)/One.mkv")
        val disc = film(2).put("Path", "D:\\films\\Two")
        fun folder(id: String, path: String, count: Int?) = JSONObject().put("Id", id).put("Name", id).put("Type", "Folder").put("IsFolder", true)
            .put("Path", path).apply { if (count != null) put("ChildCount", count) }
        val rows = listOf(film, disc, folder("own", "/media/One (2001)", 1), folder("disc", "D:\\films\\Two", 1),
            folder("shelf", "/media", 9), folder("crowded", "/media/One (2001)", 4), folder("uncounted", "/media/One (2001)", null),
            folder("other", "/clips/One day", 1))
        Fixture { _, _, _ -> page(rows, rows.size) }.use { server ->
            MediaServerHttp(account(server.url)).use { http ->
                val client = EmbyClient(account(server.url), http)
                val found = client.browse(JSONObject().put("q", "One"))
                assertEquals(listOf("film1", "film2", "shelf", "crowded", "uncounted", "other"), found.getJSONArray("entries").objects().map { it.getString("id") })
                // The list counts the two it left out as read, so the next page starts in the right place.
                assertEquals(2, found.getInt("filtered_out")); assertEquals(8, found.getInt("total"))
                val listed = client.browse(JSONObject().put("mode", "folders").put("parent_id", "x"))
                assertEquals(8, listed.getJSONArray("entries").length()); assertFalse(listed.has("filtered_out"))
            }
        }
    }

    /** Only with EMBY_SEARCH_PROBE=<base url>|<user id>|<token>. Reads only, and prints counts and times: no names. */
    @Test fun searchesARealServer() {
        val probe = System.getenv("EMBY_SEARCH_PROBE").orEmpty().split('|')
        org.junit.Assume.assumeTrue(probe.size == 3)
        val account = MediaServerAccount("probe", "Probe", probe[0], probe[2], "emby", probe[1])
        MediaServerHttp(account).use { http ->
            val client = EmbyClient(account, http)
            var found = emptyList<JSONObject>()
            fun read(label: String, request: JSONObject): List<JSONObject> {
                val items = mutableListOf<JSONObject>(); var left = 0; var page = 1; val started = System.nanoTime(); var first = 0L; var end = false
                while (!end && page <= 10) {
                    val result = client.browse(JSONObject(request.toString()).put("page", page).put("start_index", items.size + left))
                    if (page == 1) first = (System.nanoTime() - started) / 1_000_000
                    val entries = result.getJSONArray("entries").objects(); items += entries; left += result.optInt("filtered_out")
                    end = entries.size + result.optInt("filtered_out") < 48 || items.size + left >= result.getInt("total")
                    page++
                }
                println("PROBE $label: ${items.size}${if (end) "" else "+"} ${items.groupingBy { it.getString("type") }.eachCount().toSortedMap()} repeated=${items.size - items.distinctBy { it.getString("id") }.size} left_out=$left first_page=${first}ms")
                found = items; return items
            }
            val libraries = client.home(JSONObject()).getJSONArray("libraries").objects()
            println("PROBE libraries: " + libraries.groupingBy { it.optString("collection_type").ifBlank { "none" } }.eachCount().toSortedMap())
            fun inside(library: JSONObject) = JSONObject().put("library_id", library.getString("id")).put("mode", "library").put("collection_type", library.optString("collection_type"))
            read("favorites, whole server", JSONObject().put("favorites", true))
            val films = libraries.firstOrNull { it.optString("collection_type") == "movies" }
            if (films != null) read("favorites, as before inside films", inside(films).put("favorites", true))
            val shows = libraries.firstOrNull { it.optString("collection_type") == "tvshows" } ?: return
            val sample = client.browse(inside(shows)).getJSONArray("entries").objects().filter { it.getString("type") == "Series" }
            for ((number, series) in listOf(sample.firstOrNull(), sample.lastOrNull()).withIndex()) {
                val title = series?.getString("title")?.trim() ?: continue
                for (words in listOf(title.take(2), title.take(40)).distinct()) {
                    val label = "series $number, ${words.length} characters"
                    if (films != null) read("$label, as before inside films", inside(films).put("q", words))
                    read("$label, whole server", JSONObject().put("q", words))
                    println("PROBE $label, series found: ${found.any { it.getString("id") == series.getString("id") }}")
                }
                val folder = JSONObject().put("mode", "folders").put("parent_id", series.getString("id"))
                read("series $number opened", folder)
                read("series $number opened, as before with the words", JSONObject(folder.toString()).put("q", title.take(2)))
            }
        }
    }
}
