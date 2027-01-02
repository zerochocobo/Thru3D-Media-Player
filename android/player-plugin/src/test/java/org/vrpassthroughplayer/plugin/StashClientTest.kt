package org.vrpassthroughplayer.plugin

import org.json.JSONArray
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.*
import org.junit.Assume.assumeTrue
import org.junit.Before
import org.junit.Test
import java.net.URI
import java.util.concurrent.CopyOnWriteArrayList

/** Scenes of several files, what was watched, groups, starred performers and seek-bar stills of a Stash server. */
class StashClientTest {
    /** A Stash that remembers which file is primary, as the real one does: it names that one first and streams no other. */
    private class Server(private val refused: List<String> = emptyList(), private val ui: String = "{}") : AutoCloseable {
        val asked = CopyOnWriteArrayList<JSONObject>()
        val files = mapOf("1" to file("11", "/films/Trip/film_2.mp4", 30.0) , "2" to file("12", "/films/Trip/film_10.mp4", 25.0), "3" to file("13", "/films/Trip/film_1.mp4", 20.0))
        val copies = mapOf("1" to file("21", "/films/8K/solo.mp4", 60.0), "2" to file("22", "/films/4K/solo.mp4", 60.4))
        @Volatile var primary = "11"
        val fixture = MediaServerClientTest.Fixture { request, headers, body ->
            val path = request.split(' ')[1]
            if (path.startsWith("/scene/4/stream")) {
                val bytes = content(primary); val (from, to) = headers.getValue("range").removePrefix("bytes=").split('-')
                val last = to.toIntOrNull() ?: bytes.lastIndex
                return@Fixture MediaServerClientTest.Reply(206, "Content-Type: video/mp4\r\nContent-Range: bytes $from-$last/${bytes.size}\r\n", bytes.copyOfRange(from.toInt(), last + 1))
            }
            if (path == "/sheet.vtt") return@Fixture MediaServerClientTest.Reply(body = "WEBVTT\n\n00:00:00.000 --> 00:00:10.000\nsheet.jpg#xywh=0,0,160,80\n\n00:00:10.000 --> 01:00:00.500\nsheet.jpg#xywh=160,0,160,80\n".toByteArray())
            if (path == "/sheet.jpg") return@Fixture MediaServerClientTest.Reply(body = byteArrayOf(7))
            val sent = JSONObject(body); asked += sent
            val query = sent.getString("query"); val vars = sent.getJSONObject("variables")
            if (refused.any { query.contains(it) }) return@Fixture MediaServerClientTest.Reply(422, body = """{"errors":[{"message":"Cannot query field"}]}""".toByteArray())
            val data = JSONObject()
            when {
                query.contains("sceneUpdate") -> { primary = vars.getString("file"); data.put("sceneUpdate", JSONObject().put("id", "4")) }
                query.contains("sceneAddPlay") -> data.put("sceneAddPlay", JSONObject().put("count", 1))
                query.contains("sceneSaveActivity") -> data.put("sceneSaveActivity", true)
                query.contains("performerUpdate") -> data.put("performerUpdate", person("5", "Ann", vars.getBoolean("favorite")))
                query.contains("findPerformers") -> data.put("findPerformers", JSONObject().put("count", 2).put("performers", JSONArray(listOf(person("5", "Ann", true), person("6", "Bo", true)))))
                query.contains("findPerformer(") -> data.put("findPerformer", person("5", "Ann", true))
                query.contains("findTags") -> data.put("findTags", JSONObject().put("count", 1).put("tags", JSONArray().put(JSONObject().put("id", "9").put("name", "VR").put("scene_count", 12))))
                query.contains("Home") -> {
                    val seen = scene("8", files).put("play_count", 1).put("last_played_at", "2026-10-06T12:36:24Z")
                    data.put("newest", JSONObject().put("count", 2).put("scenes", JSONArray(listOf(scene("4", files), scene("8", files)))))
                        .put("opened", JSONObject().put("scenes", JSONArray(listOf(seen))))
                        .put("begun", JSONObject().put("scenes", JSONArray(listOf(scene("7", copies).put("resume_time", 12.5), seen))))
                        .put("groups", JSONObject().put("count", 3).put("groups", JSONArray().put(JSONObject().put("id", "2"))))
                    for (part in listOf("newest", "opened", "begun", "groups")) if (!query.contains("$part:")) data.remove(part)
                }
                query.contains("findGroups") -> data.put("findGroups", JSONObject().put("count", 1).put("groups", JSONArray().put(JSONObject().put("id", "2").put("name", "Whole film").put("scene_count", 3).put("front_image_path", "/group/2/front?default=true"))))
                query.contains("findGroup(") -> data.put("findGroup", JSONObject().put("front_image_path", "/group/2/front?default=true"))
                query.contains("First") -> data.put("findScenes", JSONObject().put("scenes", JSONArray().put(JSONObject().put("paths", JSONObject().put("screenshot", "/scene/4/screenshot")))))
                query.contains("findScenes") -> data.put("findScenes", JSONObject().put("count", 1).put("scenes", JSONArray().put(scene("4", files))))
                else -> data.put("findScene", if (vars.getString("id") == "7") scene("7", copies) else scene("4", files)).apply {
                    if (query.contains("configuration")) put("configuration", JSONObject().put("ui", JSONObject(ui)))
                }
            }
            MediaServerClientTest.Reply(body = JSONObject().put("data", data).toString().toByteArray())
        }
        fun content(file: String) = ByteArray(1000 + file.toInt()) { file.toByte() }
        private fun person(id: String, name: String, star: Boolean) = JSONObject().put("id", id).put("name", name).put("favorite", star).put("image_path", "/performer/$id/image?t=1&sig=${System.nanoTime()}")
        private fun file(id: String, path: String, seconds: Double) = JSONObject().put("id", id).put("path", path).put("basename", path.substringAfterLast('/'))
            .put("width", 4096).put("height", 2048).put("duration", seconds).put("size", 1000 + id.toInt())
        private fun scene(id: String, all: Map<String, JSONObject>): JSONObject {
            val ordered = all.values.sortedBy { it.getString("id") != primary }
            return JSONObject().put("id", id).put("title", "Trip").put("updated_at", System.nanoTime().toString()).put("files", JSONArray(ordered))
                .put("resume_time", 5.5).put("play_count", 0).put("last_played_at", JSONObject.NULL)
                .put("scene_markers", JSONArray().put(JSONObject().put("id", "1").put("title", "Start").put("seconds", 2)))
                .put("paths", JSONObject().put("stream", "/scene/4/stream?expires=${System.nanoTime()}").put("vtt", "/sheet.vtt"))
        }
        fun told(what: String) = asked.filter { it.getString("query").contains(what) }
        override fun close() = fixture.close()
    }
    private fun <T> with(server: Server, id: String = "nas", use: (StashClient) -> T): T {
        val account = MediaServerAccount(id, "Stash", server.fixture.url, "")
        return MediaServerHttp(account).use { use(StashClient(account, it)) }
    }
    private fun until(what: String, ready: () -> Boolean) {
        val end = System.nanoTime() + 5_000_000_000
        while (!ready()) { assertTrue(what, System.nanoTime() < end); Thread.sleep(10) }
    }
    @Before fun quick() { StashPrimary.restoreAfterMs = 50; StashClient.forgetVersions(); MediaServerPreview.clear(); MediaServerPreview.crop = { sheet, x, _, _, _ -> sheet + x.toByte() } }
    @After fun usual() { StashPrimary.restoreAfterMs = 3000; StashClient.forgetVersions(); MediaServerPreview.clear() }

    @Test fun differentFilesOfOneSceneAreParts() = Server().use { server -> with(server) { client ->
        val row = client.browse(JSONObject()).getJSONArray("entries").getJSONObject(0)
        assertEquals("film_2.mp4", row.getString("basename")); assertEquals(30000, row.getInt("duration_ms")); assertEquals(4096, row.getInt("width"))
        assertEquals(3, row.getInt("part_count")); assertEquals(5500, row.getInt("position_ms")); assertFalse(row.has("server_played_ms"))
        val detail = client.detail("4"); val parts = detail.getJSONArray("parts").objects()
        assertFalse(detail.has("versions"))
        assertEquals("By name, as numbers", listOf("film_1.mp4", "film_2.mp4", "film_10.mp4"), parts.map { it.getString("basename") })
        assertEquals("Opens on the scene's own file", 1, detail.getInt("part_index"))
        assertEquals("medialib://nas/scene/4", parts[1].getString("uri")); assertEquals("medialib://nas/scene/4?source=13", parts[0].getString("uri"))
        assertEquals("The place is the own file's", listOf(0, 5500, 0), parts.map { it.getInt("position_ms") })
        assertEquals("So are the markers", listOf(0, 1, 0), parts.map { it.getJSONArray("markers").length() })
    } }

    @Test fun filesOfOneLengthAreVersions() = Server().use { server -> with(server) { client ->
        val detail = client.detail("7"); val versions = detail.getJSONArray("versions").objects()
        assertFalse(detail.has("parts")); assertFalse(detail.has("part_count"))
        assertEquals("The same name is told apart by its folder", listOf("8K", "4K"), versions.map { it.getString("version_name") })
        assertEquals(listOf(true, false), versions.map { it.getBoolean("default_version") })
        assertEquals(listOf("medialib://nas/scene/7", "medialib://nas/scene/7?source=22"), versions.map { it.getString("uri") })
        assertTrue(versions.all { it.getJSONArray("markers").length() == 1 })
    } }

    @Test fun anotherFileIsPrimaryOnlyWhileItPlays() = Server().use { server ->
        val account = MediaServerAccount("nas", "Stash", server.fixture.url, "")
        fun link(source: String) = with(server) { it.stream("4", source) }
        fun bytes(link: MediaStreamLink) = MediaServerHttp(account).use { http -> http.open(link.url, range = "bytes=0-").let { c -> c.inputStream.use { it.readBytes() }.also { http.release(c) } } }
        StashPrimary.hold(account, "4")
        val second = link("12")
        assertEquals("film_10.mp4", second.basename); assertArrayEquals(server.content("12"), bytes(second))
        // The next part is opened before the last one is let go.
        StashPrimary.hold(account, "4")
        val third = link("13"); StashPrimary.release(account, "4")
        assertArrayEquals(server.content("13"), bytes(third)); assertNotEquals(second.identity, third.identity)
        Thread.sleep(150)
        assertEquals("Still playing", "13", server.primary); assertEquals("11", StashPrimary.owed(account, "4"))
        // Meanwhile the scene is described as before, and its plain address is still its own file.
        with(server) { client -> assertEquals("film_2.mp4", client.browse(JSONObject()).getJSONArray("entries").getJSONObject(0).getString("basename"))
            assertEquals(1, client.detail("4").getInt("part_index")) }
        assertEquals("A new address or date is no other film", third.identity, link("13").identity)
        StashPrimary.release(account, "4")
        until("The scene gets its own file back") { server.primary == "11" }
        assertEquals("", StashPrimary.owed(account, "4"))
        val count = server.told("sceneUpdate").size
        link(""); link("11"); assertEquals("The primary file needs no change", count, server.told("sceneUpdate").size)
        assertThrows(MediaServerFailure::class.java) { link("99") }
        // Back to the own file by its plain address, without waiting for the other to be let go.
        StashPrimary.hold(account, "4"); link("12"); assertArrayEquals(server.content("11"), bytes(link(""))); StashPrimary.release(account, "4")
        Thread.sleep(150); assertEquals("11", server.primary)
        // Someone picks another file on the server's own page while one is lent: that choice stands.
        StashPrimary.hold(account, "4"); link("12"); server.primary = "13"; StashPrimary.release(account, "4")
        until("The loan is over") { StashPrimary.owed(account, "4").isEmpty() }; Thread.sleep(100)
        assertEquals("13", server.primary)
    }

    @Test fun aViewingIsToldAsStashTellsItself() = Server(ui = """{"minimumPlayPercent":50}""").use { server -> with(server) { client ->
        val context = client.stream("4").playback!!
        assertEquals("4", context.itemId); assertEquals(30000, context.activity!!.getInt("duration_ms")); assertTrue(context.activity!!.getBoolean("keeps_place"))
        assertFalse("Another film's place is not the scene's", client.stream("4", "12").playback!!.activity!!.getBoolean("keeps_place"))
        assertTrue("A copy of the same film shares it", client.stream("7", "22").playback!!.activity!!.getBoolean("keeps_place"))
        server.asked.clear()
        fun tell(place: Long, since: Long, total: Long, last: Boolean = false, rule: JSONObject = context.activity!!) = client.watched(JSONObject().put("ItemId", "4")
            .put("PositionTicks", place * 10000).put("PlayedMs", since).put("PlayedTotalMs", total).put("Activity", rule).put("Last", last))
        fun saved() = server.told("sceneSaveActivity").last().getJSONObject("variables")
        tell(0, 0, 0); assertEquals("Opened, nothing seen yet", 0, server.asked.size)
        tell(10000, 10000, 10000); assertEquals(0, server.told("sceneAddPlay").size); assertEquals(10.0, saved().getDouble("place"), 0.001); assertEquals(10.0, saved().getDouble("played"), 0.001)
        tell(20000, 10000, 20000); tell(25000, 5000, 25000); assertEquals("One play once half was seen", 1, server.told("sceneAddPlay").size)
        val before = server.asked.size; tell(25000, 0, 25000); assertEquals("Paused", before, server.asked.size)
        tell(29500, 0, 25000, last = true); assertEquals("Watched to the end", 0.0, saved().getDouble("place"), 0.0)
        tell(9000, 1000, 1000, rule = JSONObject().put("duration_ms", 30000).put("keeps_place", false)); assertFalse(saved().has("place"))
        assertEquals("No minimum: the first seconds count", 2, server.told("sceneAddPlay").size)
    } }

    @Test fun aServerThatKeepsNoActivityIsToldNothing() {
        Server(ui = """{"trackActivity":false}""").use { server -> with(server) { assertNull(it.stream("4").playback) } }
        Server(refused = listOf("resume_time", "configuration", "image_path")).use { server -> with(server) { client ->
            assertNull("An old one is not asked for it", client.stream("4").playback)
            val row = client.browse(JSONObject()).getJSONArray("entries").getJSONObject(0)
            assertEquals("film_2.mp4", row.getString("basename"))
            assertFalse(server.asked.last().getString("query").contains("resume_time")); client.detail("4")
            val asked = server.asked.size; client.detail("4"); assertEquals("What it refuses is asked once", asked + 1, server.asked.size)
            assertEquals(0, client.home(JSONObject()).getJSONArray("recent_opened").length())
        } }
    }

    @Test fun oneProcessTellsTheNextWhatIsLent() = Server().use { server -> with(server) { client ->
        val account = MediaServerAccount("nas-pc", "Stash", server.fixture.url, "")
        StashPrimary.adopt(account, JSONObject().put("scene", "4").put("own", "11").put("shown", "13")); server.primary = "13"
        val loan = StashPrimary.loan(account, "4")!!; assertEquals("11", loan.getString("own")); assertEquals("13", loan.getString("shown"))
        MediaServerHttp(account).use { http -> val next = StashClient(account, http)
            assertEquals("The address without a file is still the scene's own", "film_2.mp4", next.stream("4").basename)
            assertEquals("11", server.primary); assertNull(StashPrimary.loan(account, "4"))
        }
        assertEquals("film_2.mp4", client.stream("4").basename)
    } }

    @Test fun reporterAddsUpTheTimeWatched() {
        val now = java.util.concurrent.atomic.AtomicLong(1000); val sent = CopyOnWriteArrayList<Pair<String, JSONObject>>()
        val account = MediaServerAccount("nas", "Stash", "http://127.0.0.1:1", "")
        val context = MediaServerPlaybackContext("4", "11", "", activity = JSONObject().put("duration_ms", 60000))
        MediaServerPlaybackReporter({ true }, now::get, { _, path, body -> sent += path to body }).use { reporter ->
            fun at(ms: Long, paused: Boolean = false) { reporter.observe("1", account, context, MediaServerPlaybackState(ms, paused, true)); reporter.awaitIdle() }
            at(0); now.addAndGet(10000); at(10000); now.addAndGet(4000); at(14000, paused = true); now.addAndGet(60000); at(14000, paused = true)
            at(14000); now.addAndGet(500000); at(20000); reporter.stop("1"); reporter.awaitIdle()
        }
        assertEquals(listOf(0L, 10000L, 4000L, 0L, 0L, 20000L, 0L), sent.map { it.second.getLong("PlayedMs") })
        assertEquals(34000L, sent.last().second.getLong("PlayedTotalMs")); assertTrue(sent.last().second.getBoolean("Last"))
        assertEquals(200000000L, sent.last().second.getLong("PositionTicks"))
    }

    @Test fun homeHasWhatWasWatchedAndTheGroups() = Server().use { server -> with(server) { client ->
        val home = client.home(JSONObject())
        assertEquals("One question", 1, server.asked.size)
        assertEquals(listOf("8", "7"), home.getJSONArray("recent_opened").objects().map { it.getString("id") })
        assertEquals(1791290184000L, home.getJSONArray("recent_opened").getJSONObject(0).getLong("server_played_ms"))
        assertEquals("groups", home.getJSONArray("libraries").getJSONObject(0).getString("id")); assertEquals(2, home.getInt("total"))
    } }

    @Test fun groupsOpenInTheirOwnOrder() = Server().use { server -> with(server) { client ->
        val group = client.browse(JSONObject().put("library_id", "groups").put("sort", "title").put("direction", "ASC").put("watched", true).put("tags", JSONArray().put("9"))).getJSONArray("entries").getJSONObject(0)
        val sent = server.asked.last().getJSONObject("variables")
        assertEquals("name", sent.getJSONObject("page").getString("sort")); assertEquals(setOf("tags"), sent.getJSONObject("criteria").keys().asSequence().toSet())
        assertTrue(group.getBoolean("container")); assertEquals(3, group.getInt("child_count")); assertEquals("Whole film", group.getString("title"))
        assertEquals("No front of its own: its first film's still", "/scene/4/screenshot", client.image("2", "Group", 0, "", 320).path)
        client.browse(JSONObject().put("library_id", "groups").put("parent_id", "2").put("sort", "created_at"))
        val inside = server.asked.last().getJSONObject("variables")
        assertEquals("group_scene_number", inside.getJSONObject("page").getString("sort")); assertEquals("2", inside.getJSONObject("criteria").getJSONObject("groups").getJSONArray("value").getString(0))
        assertThrows(MediaServerFailure::class.java) { client.browse(JSONObject().put("parent_id", "x")) }
        client.browse(JSONObject().put("sort", "random").put("random_seed", 42)); assertEquals("random_42", server.asked.last().getJSONObject("variables").getJSONObject("page").getString("sort"))
    } }

    @Test fun performersAreStarredOnTheServer() = Server().use { server -> with(server) { client ->
        assertTrue(client.capabilities().getBoolean("favorite_people"))
        val people = client.browse(JSONObject().put("mode", "people").put("favorites", true).put("q", "a"))
        assertEquals(2, people.getInt("total")); val ann = people.getJSONArray("entries").getJSONObject(0)
        assertEquals("person", ann.getString("kind")); assertTrue(ann.getBoolean("favorite")); assertEquals("Performer", ann.getJSONObject("cover_image").getString("image_type"))
        assertEquals("A signed address is not a new picture", ann.getJSONObject("cover_image").toString(),
            client.person(JSONObject().put("scene_id", "5")).getJSONObject("person").getJSONObject("cover_image").toString())
        assertFalse(client.favorite(JSONObject().put("scene_id", "5").put("favorite", false)).getBoolean("favorite"))
        assertEquals(12, client.candidates(JSONObject().put("kind", "tags")).getJSONArray("entries").getJSONObject(0).getInt("count"))
    } }

    @Test fun seekBarStillsComeFromTheSpriteSheet() = Server().use { server -> with(server) { client ->
        fun still(ms: Long, source: String = "") = client.preview(JSONObject().put("scene_id", "4").put("source_id", source).put("position_ms", ms))
        val first = still(0); assertTrue(first.getBoolean("available")); assertEquals(0, first.getInt("index")); assertEquals(2, first.getInt("count"))
        val later = still(15000); assertEquals(1, later.getInt("index")); assertEquals(10000, later.getInt("start_ms")); assertEquals(3600500, later.getInt("end_ms"))
        assertArrayEquals(byteArrayOf(7, 160.toByte()), java.util.Base64.getDecoder().decode(later.getString("image")))
        assertEquals("The sheet's place is asked once", 1, server.told("Stills").size)
        assertFalse("It shows the primary file, not another one", still(0, "12").getBoolean("available"))
        assertNull(StashClient.spriteSheet(URI("http://nas.test/a.vtt"), "WEBVTT\n\n00:00:09.000 --> 00:00:10.000\na.jpg#xywh=0,0,1,1\n00:00:01.000 --> 00:00:02.000\na.jpg#xywh=0,0,1,1"))
    } }

    /** On a library made for it only: this changes which file is primary, the play counts and a star. */
    @Test fun writingLiveStash() {
        val url = System.getenv("VRPP_STASH_WRITE_TEST_URL").orEmpty()
        assumeTrue("Optional throwaway Stash", url.isNotEmpty())
        val account = MediaServerAccount("live", "Stash", MediaServerAccount.address(url), "")
        MediaServerHttp(account).use { http ->
            val client = StashClient(account, http)
            val rows = client.browse(JSONObject()).getJSONArray("entries").objects(); val film = rows.first { it.optInt("part_count") > 1 }
            val id = film.getString("id"); val parts = client.detail(id).getJSONArray("parts").objects()
            val own = parts.first { !it.getString("uri").contains('?') }; val other = parts.first { it.getString("uri").contains('?') }
            fun size(part: JSONObject): Long {
                val source = MediaLibraryUri.identity(part.getString("uri")).third
                val link = client.stream(id, source); val c = http.open(link.url, range = "bytes=0-9")
                return try { c.getHeaderField("Content-Range").substringAfter('/').toLong().also { assertEquals(link.identity.split(':')[1].toLong(), it) } } finally { http.release(c) }
            }
            val ownSize = size(own); StashPrimary.hold(account, id)
            assertNotEquals(ownSize, size(other)); assertEquals(own.getString("basename"), client.detail(id).getString("basename"))
            StashPrimary.release(account, id); until("Given back") { StashPrimary.owed(account, id).isEmpty() && client.detail(id).getString("basename") == own.getString("basename") }
            val context = client.stream(id).playback!!
            client.watched(JSONObject().put("ItemId", id).put("PositionTicks", 7_000_0000L).put("PlayedMs", 7000).put("PlayedTotalMs", 7000).put("Activity", context.activity).put("Last", true))
            val seen = client.home(JSONObject()); val opened = seen.getJSONArray("recent_opened").objects().first { it.getString("id") == id }
            assertEquals(7000, opened.getInt("position_ms")); assertTrue(opened.getBoolean("watched")); assertTrue(opened.getLong("server_played_ms") > System.currentTimeMillis() - 120000)
            val groups = client.browse(JSONObject().put("library_id", "groups").put("sort", "title")).getJSONArray("entries").objects(); val group = groups.first { it.getInt("child_count") > 1 }
            val inside = client.browse(JSONObject().put("parent_id", group.getString("id"))).getJSONArray("entries").objects(); assertEquals(group.getInt("child_count"), inside.size)
            assertEquals(inside.map { it.getString("title") }.sorted(), inside.map { it.getString("title") })
            assertTrue(http.picture(client.image(group.getString("id"), "Group", 0, "", 320), 8 * 1024 * 1024).isNotEmpty())
            val person = client.candidates(JSONObject().put("kind", "performers")).getJSONArray("entries").getJSONObject(0).getString("id")
            assertTrue(client.favorite(JSONObject().put("scene_id", person).put("favorite", true)).getBoolean("favorite"))
            assertTrue(client.browse(JSONObject().put("mode", "people")).getJSONArray("entries").objects().any { it.getString("id") == person })
            assertTrue(client.person(JSONObject().put("scene_id", person)).getJSONObject("person").getBoolean("favorite")); client.favorite(JSONObject().put("scene_id", person).put("favorite", false))
            val still = client.preview(JSONObject().put("scene_id", inside[0].getString("id")).put("position_ms", 5000)); assertTrue(still.toString(), still.getBoolean("available"))
            assertEquals(rows.size, client.browse(JSONObject().put("sort", "random").put("random_seed", 5)).getJSONArray("entries").length())
        }
    }
}
