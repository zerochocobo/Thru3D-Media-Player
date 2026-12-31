package org.vrpassthroughplayer.plugin

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class WindowListingTest {
    private val calls = ArrayList<Pair<String, JSONObject>>()
    private fun listing(vararg answers: String?) = answers.iterator().let { next ->
        WindowListing { _, call, request -> calls.add(call to JSONObject(request.toString())); next.next()?.let(::JSONObject) }
    }
    private fun place(vararg fields: Pair<String, Any>) = JSONObject(fields.toMap())
    private fun entries(page: JSONObject) = page.getJSONArray("entries").let { rows -> (0 until rows.length()).map(rows::getJSONObject) }

    @Test fun smbFoldersAndFilms() {
        val servers = entries(listing("""{"state":"ready","servers":[{"id":"n1","name":"","host":"nas"}]}""").list(place("source" to "smb")))
        assertEquals("nas", servers[0].getString("title"))
        val rows = entries(listing("""{"state":"ready","entries":[{"id":"v/s","title":"s","container":true},
            {"id":"v/片.mkv","title":"片.mkv","container":false,"kind":"video","uri":"smb://n1/v/片.mkv"},
            {"id":"v/a.jpg","title":"a.jpg","container":false,"kind":"image","uri":"smb://n1/v/a.jpg"},
            {"id":"v/a.iso","title":"a.iso","container":false,"kind":"video","uri":"smb://n1/v/a.iso"}]}""").list(servers[0].getJSONObject("place")))
        assertEquals(listOf("s", "片.mkv"), rows.map { it.getString("title") })
        assertEquals("v/s", rows[0].getJSONObject("place").getString("path"))
        assertEquals("smb://n1/v/片.mkv", rows[1].getString("uri"))
    }

    @Test fun booksOfSharesAndDrivesAreListed() {
        val answer = """{"state":"ready","entries":[{"id":"1","title":"雾岛.epub","container":false,"kind":"book","uri":"URI1/1/雾岛.epub"},{"id":"2","title":"a.pdf","container":false,"kind":"pdf","uri":"URI1/1/a.pdf"}]}"""
        for ((source, scheme) in listOf("smb" to "smb://n", "cloud" to "cloud://c")) {
            val rows = entries(listing(answer.replace("URI1", scheme)).list(place("source" to source, "server" to "n", "path" to "v")))
            assertEquals(listOf("雾岛.epub"), rows.map { it.getString("title") })
            assertTrue(rows[0].getBoolean("book") && rows[0].getString("uri").startsWith(scheme))
        }
        // The hidden 115 space does not cross over.
        assertEquals(0, entries(listing(answer.replace("URI1", "cloud://hidden115-1")).list(place("source" to "cloud", "path" to "v"))).size)
    }

    @Test fun cloudPagesGoOn() {
        val first = listing("""{"state":"ready","next_offset":100,"entries":[{"id":"/a/d","title":"d","container":true,"cloud_id":"77"}]}""").list(place("source" to "cloud", "path" to "/a"))
        assertEquals(100, first.getJSONObject("next").getInt("offset"))
        assertEquals("77", entries(first)[0].getJSONObject("place").getString("folder"))
        assertFalse(listing("""{"state":"ready","next_offset":-1,"entries":[]}""").list(first.getJSONObject("next")).has("next"))
        assertEquals(100, calls.last().second.getInt("offset"))
    }

    @Test fun aListOpenInTheImmersiveAppGoesOn() {
        listing("""{"state":"ready","next_offset":-1,"entries":[]}""").list(place("source" to "cloud", "path" to "/a", "offset" to 100, "order" to "modified_desc", "folder" to "7"))
        assertEquals(100, calls.last().second.getInt("offset"))
        val page = listing("""{"state":"ready","total":150,"entries":[{"id":"8","title":"a","container":false,"kind":"video","uri":"medialib://e/8"}]}""")
            .list(place("source" to "server", "server" to "e", "page" to 2, "query" to JSONObject("""{"mode":"library","library_id":"9","sort":"title","direction":"DESC","page":1}""")))
        val sent = calls.last().second
        assertEquals("DESC 9 2 browse", listOf("direction", "library_id", "page", "action").joinToString(" ") { sent.get(it).toString() })
        assertEquals("medialib://e/8", entries(page)[0].getString("uri"))
        assertEquals(3, page.getJSONObject("next").getInt("page"))
    }

    @Test fun dlnaCoversComeFromTheServer() {
        val rows = entries(listing("""{"state":"ready","entries":[{"id":"7","title":"a","container":false,"kind":"video","uri":"http://h/7.mp4","cover":"http://h/7.jpg","duration_ms":5000}]}""")
            .list(place("source" to "dlna", "server" to "s", "path" to "0")))
        assertEquals("s", rows[0].getJSONObject("cover").getString("server"))
        assertEquals(5000, rows[0].getLong("duration"))
    }

    @Test fun serverFilmsCarryOnlyUsableResumePoints() {
        for (provider in listOf("jellyfin", "emby")) {
            val answer = listing("""{"state":"ready","provider":"$provider","total":3,"entries":[
                {"id":"a","kind":"video","uri":"medialib://s/scene/a","title":"Film","duration_ms":600000,"position_ms":123456},
                {"id":"b","kind":"video","uri":"medialib://s/scene/b","title":"End","duration_ms":600000,"position_ms":600000},
                {"id":"c","kind":"video","uri":"medialib://s/scene/c","title":"New"}]}""")
            val rows = entries(answer.list(place("source" to "server", "server" to "s", "query" to JSONObject(), "page" to 2)))
            assertEquals(listOf(123456L, 0L, 0L), rows.map { it.optLong("position_ms") })
            val film = WindowProgress(rows.first().getString("uri"), "1")
            assertEquals(123456L, film.resume(rows.first().getLong("position_ms"), null))
            assertEquals(45000L, film.resume(123456L, WindowFilm.Passed("medialib://s/scene/a", 45000, 600000)))
            assertEquals(0L, film.resume(123456L, WindowFilm.Passed("medialib://s/scene/a", 600000, 600000)))
        }
    }

    @Test fun serverLibrariesSeriesAndEpisodes() {
        val servers = entries(listing("""{"state":"ready","servers":[{"id":"e","name":"NAS","provider":"emby"},{"id":"k","name":"Books","provider":"komga"}]}""").list(place("source" to "server")))
        assertEquals(1, servers.size)
        val libraries = entries(listing("""{"state":"ready","libraries":[{"id":"9","title":"TV","collection_type":"tvshows","kind":"container"}]}""").list(servers[0].getJSONObject("place")))
        val library = listing("""{"state":"ready","total":49,"entries":[{"id":"5","title":"Show","container":true,"kind":"container","type":"Series","has_cover":true,
            "cover_image":{"id":"5","image_type":"Primary","image_index":0,"image_tag":"t"}}]}""").list(libraries[0].getJSONObject("place"))
        assertEquals("library", calls.last().second.getString("mode"))
        assertEquals("tvshows", calls.last().second.getString("collection_type"))
        assertEquals("ASC", calls.last().second.getString("direction"))
        assertEquals(2, library.getJSONObject("next").getInt("page"))
        val show = entries(library)[0]
        assertEquals("Primary", show.getJSONObject("cover").getString("image_type"))
        val season = entries(listing("""{"state":"ready","total":1,"entries":[{"id":"6","title":"S1","container":true,"kind":"container","type":"Season"}]}""").list(show.getJSONObject("place")))[0]
        assertEquals("Series", calls.last().second.getString("parent_type"))
        assertEquals("DESC", calls.last().second.getString("direction")) // asks Emby for the order of the show
        val page = listing("""{"state":"ready","total":1,"entries":[{"id":"8","title":"One","container":false,"kind":"video","uri":"medialib://e/scene/8","basename":"One.SBS.mkv","episode_number":3,"position_ms":23000}]}""").list(season.getJSONObject("place"))
        assertEquals(23000L, entries(page).single().getLong("position_ms"))
        assertEquals("5", calls.last().second.getString("series_id"))
        assertEquals("3. One", entries(page)[0].getString("title"))
        assertEquals("One.SBS.mkv", entries(page)[0].getString("name"))
        assertFalse(page.has("next"))
        for ((fields, title) in mapOf("\"search_season\":2,\"search_episode\":3" to "3. One", "\"season_number\":0,\"special_number\":2" to "S00E02  One",
            "\"search_season\":0,\"search_episode\":2" to "S00E02  One", "\"season_number\":1" to "One")) {
            val other = listing("{\"state\":\"ready\",\"total\":1,\"entries\":[{\"id\":\"8\",\"title\":\"One\",\"kind\":\"video\",\"uri\":\"medialib://e/scene/8\",$fields}]}").list(season.getJSONObject("place"))
            assertEquals(title, entries(other)[0].getString("title"))
        }
    }

    @Test fun serverWithoutLibrariesIsOneList() {
        val page = listing("""{"state":"ready","libraries":[]}""", """{"state":"ready","total":1,"entries":[{"id":"8","title":"One","kind":"video","uri":"medialib://s/scene/8"}]}""")
            .list(place("source" to "server", "server" to "s", "provider" to "stash"))
        assertEquals("One", entries(page)[0].getString("title"))
        assertFalse(calls.last().second.has("mode"))
    }

    @Test fun failuresSayWhatHelps() {
        fun error(answer: String?) = listing(answer).list(place("source" to "smb", "server" to "n", "path" to "")).getString("error")
        assertEquals("login", error("""{"state":"error","auth_required":true,"error":"x"}"""))
        assertEquals("login", error("""{"state":"error","error":"Server authentication required"}"""))
        assertEquals("failed", error("""{"state":"error","error":"smb://user:secret@nas failed"}"""))
        assertEquals("failed", error(null))
    }

    @Test fun answersLargerThanABinderCallFit() {
        val text = JSONObject().put("entries", JSONArray((0 until 20_000).map { JSONObject().put("title", "电影 $it.mkv").put("uri", "smb://n1/share/movies/电影 $it.mkv") })).toString()
        val packed = WindowSources.pack(text)
        assertTrue(text.length > 1_000_000 && packed.size < 500_000)
        assertEquals(text, WindowSources.unpack(packed))
    }
}
