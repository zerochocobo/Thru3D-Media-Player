package org.vrpassthroughplayer.plugin

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import java.net.URI

/** What Stash and XBVR hand to the home, wall and detail pages first drawn for Emby. */
class StashXbvrPagesTest {
    private fun JSONObject.bytes() = toString().toByteArray()

    private fun stashScene() = JSONObject().put("id", "7").put("title", JSONObject.NULL).put("details", JSONObject.NULL)
        .put("date", "2024-05-06").put("updated_at", "2024-06-01T00:00:00Z").put("rating100", 80)
        .put("studio", JSONObject().put("id", "3").put("name", "North Shore"))
        .put("files", JSONArray().put(JSONObject().put("id", "1").put("basename", "film_180.mp4").put("width", 4096).put("height", 2048).put("duration", 60.5)))
        .put("tags", JSONArray().put(JSONObject().put("id", "9").put("name", "Tag")))

    private fun stash(old: Boolean, seen: MutableList<String>) = MediaServerClientTest.Fixture { request, _, body ->
        val path = request.split(' ')[1]
        if (path == "/marker/21") return@Fixture MediaServerClientTest.Reply(headers = "Content-Type: image/png\r\n", body = byteArrayOf(1))
        if (path == "/marker/22") return@Fixture MediaServerClientTest.Reply(headers = "Content-Type: image/jpeg\r\n", body = byteArrayOf(2))
        val query = JSONObject(body).getString("query"); seen.add(query)
        if (old && (query.contains("image_path") || query.contains("seconds screenshot")))
            return@Fixture MediaServerClientTest.Reply(422, body = """{"errors":[{"message":"Cannot query field"}]}""".toByteArray())
        val data = when {
            query.contains("findPerformer") -> JSONObject().put("findPerformer", JSONObject().put("image_path", "/performer/5/image?t=1"))
            query.contains("findScenes") -> JSONObject().put("newest", JSONObject().put("count", 30).put("scenes", JSONArray((1..24).map { stashScene().put("id", "$it") })))
            else -> JSONObject().put("findScene", stashScene().put("performers", JSONArray()
                .put(JSONObject().put("id", "5").put("name", "Ann").put("image_path", "/performer/5/image?t=1"))
                .put(JSONObject().put("id", "6").put("name", "Bo").put("image_path", "/performer/6/image?t=1&default=true")))
                .put("scene_markers", JSONArray()
                    .put(JSONObject().put("id", "21").put("title", "Start").put("seconds", 1.5).put("screenshot", "/marker/21"))
                    .put(JSONObject().put("id", "22").put("title", JSONObject.NULL).put("seconds", 30).put("screenshot", "/marker/22")))
                .put("paths", JSONObject().put("screenshot", "/scene/7/screenshot").put("stream", "/scene/7/stream")))
        }
        MediaServerClientTest.Reply(body = JSONObject().put("data", data).bytes())
    }

    @Test fun bothServersUseTheLandscapePages() {
        val account = MediaServerAccount("profile", "Test", "http://127.0.0.1:1", "")
        MediaServerHttp(account).use { http ->
            for (capabilities in listOf(StashClient(account, http).capabilities(), XbvrClient(account, http).capabilities())) {
                assertEquals("libraries", capabilities.getString("home_layout"))
                assertTrue(capabilities.getBoolean("artwork"))
                assertEquals("wide", capabilities.getString("cover_shape"))
                assertEquals("local", capabilities.getString("favorite_scope"))
            }
        }
    }

    @Test fun stashDetailNamesEveryPictureAndReadsNullAsNothing() {
        stash(false, mutableListOf()).use { fixture ->
            val account = MediaServerAccount("id", "test", fixture.url, "")
            MediaServerHttp(account).use { http ->
                val client = StashClient(account, http); val detail = client.detail("7")
                assertEquals("film_180.mp4", detail.getString("title")); assertEquals("", detail.getString("description"))
                assertEquals(2024, detail.getInt("year")); assertEquals("North Shore", detail.getJSONArray("studios").getJSONObject(0).getString("name"))
                assertTrue(detail.getBoolean("has_cover")); assertEquals("Thumb", detail.getJSONObject("cover_image").getString("image_type"))
                assertEquals("Thumb", detail.getJSONArray("backdrops").getJSONObject(0).getString("image_type"))
                val (known, unknown) = detail.getJSONArray("actors").objects()
                assertTrue(known.getBoolean("has_cover")); assertEquals("Performer", known.getJSONObject("cover_image").getString("image_type"))
                assertFalse("Stash's own silhouette is no portrait", unknown.getBoolean("has_cover"))
                assertFalse("Filters keep names only", detail.getJSONArray("performers").toString().contains("image_path"))
                val (first, second) = detail.getJSONArray("markers").objects()
                assertEquals(1500, first.getInt("position_ms")); assertEquals("", second.getString("title"))
                assertEquals(22, second.getJSONObject("image").getInt("image_index"))

                assertEquals("/scene/7/screenshot", client.image("7", "Thumb", 0, "", 1024).path)
                assertEquals("/performer/5/image", client.image("5", "Performer", 0, "", 320).path)
                assertEquals("/marker/22", client.readImage("7", "Chapter", 22, "", 320) { it }.path)
                assertThrows("A still nobody generated", MediaServerFailure::class.java) { client.readImage("7", "Chapter", 21, "", 320) { it } }
                assertThrows(MediaServerFailure::class.java) { client.image("7", "Chapter", 99, "", 320) }
                assertThrows(MediaServerFailure::class.java) { client.image("7", "Logo", 0, "", 320) }
            }
        }
    }

    @Test fun anOlderStashStillOpensItsDetail() {
        val seen = mutableListOf<String>()
        stash(true, seen).use { fixture ->
            val account = MediaServerAccount("id", "test", fixture.url, "")
            MediaServerHttp(account).use { http ->
                StashClient.forgetVersions()
                StashClient(account, http).detail("7"); val first = seen.size
                val detail = StashClient(account, http).detail("7")
                assertEquals("What it refuses is not asked again", first + 1, seen.size); assertEquals("7", detail.getString("id"))
                assertEquals(2, detail.getJSONArray("markers").length()); assertTrue(detail.getBoolean("has_cover"))
            }
        }
    }

    @Test fun homeListsTheNewestAsOneRowWithoutALibrary() {
        stash(false, mutableListOf()).use { fixture ->
            val account = MediaServerAccount("id", "test", fixture.url, "")
            MediaServerHttp(account).use { http ->
                val home = StashClient(account, http).home(JSONObject()); val latest = home.getJSONArray("latest")
                assertEquals(1, latest.length()); assertEquals("", latest.getJSONObject(0).getJSONObject("library").getString("title"))
                assertEquals(24, latest.getJSONObject(0).getJSONArray("items").length()); assertEquals(30, home.getInt("total"))
            }
        }
    }

    @Test fun xbvrDetailCarriesStillsAndPortraitsThroughItsOwnCache() {
        val stills = """[{"url":"https://images.invalid/cover.jpg","type":"cover"},{"url":"https://images.invalid/a b.jpg","type":"gallery"},{"url":"https://images.invalid/2.jpg","type":"gallery"},{"url":"file:///etc/x","type":"gallery"}]"""
        val scene = JSONObject().put("id", 7).put("title", "Scene").put("synopsis", JSONObject.NULL).put("site", "North Shore")
            .put("release_date_text", "2023-01-02").put("cover_url", "https://images.invalid/cover.jpg").put("images", stills)
            .put("file", JSONArray().put(JSONObject().put("id", 12).put("type", "video").put("filename", "film.mp4").put("video_width", 4096).put("duration", 60).put("size", 100)))
            .put("tags", JSONArray()).put("cuepoints", JSONArray())
            .put("cast", JSONArray().put(JSONObject().put("name", "Ann").put("image_url", "https://images.invalid/ann.jpg")).put(JSONObject().put("name", "Bo").put("image_url", "")))
        var text = scene.toString()
        MediaServerClientTest.Fixture { _, _, _ -> MediaServerClientTest.Reply(body = text.toByteArray()) }.use { fixture ->
            val account = MediaServerAccount("xbvr", "XBVR", fixture.url, "", "xbvr")
            MediaServerHttp(account).use { http ->
                val client = XbvrClient(account, http); val detail = client.detail("7")
                assertEquals("", detail.getString("description")); assertEquals(2023, detail.getInt("year"))
                assertEquals("North Shore", detail.getJSONObject("studio").getString("name"))
                assertEquals(2, detail.getJSONArray("images").length())
                assertEquals(listOf(true, false), detail.getJSONArray("actors").objects().map { it.getBoolean("has_cover") })
                fun address(type: String, index: Int): URI = client.image("7", type, index, "", 320)
                assertEquals("/img/700x/https:/images.invalid/cover.jpg", address("Thumb", 0).rawPath)
                assertEquals("/img/700x/https:/images.invalid/a%20b.jpg", address("Screenshot", 0).rawPath)
                assertEquals("/img/700x/https:/images.invalid/ann.jpg", address("Performer", 0).rawPath)
                for ((type, index) in listOf("Screenshot" to 2, "Performer" to 1, "Performer" to 9, "Chapter" to 0))
                    assertThrows(MediaServerFailure::class.java) { address(type, index) }
                // A scene without any of it still opens.
                text = JSONObject().put("id", 7).put("title", "Bare").put("images", "not json").put("cast", JSONObject.NULL).toString()
                val bare = client.detail("7")
                assertEquals(0, bare.getJSONArray("images").length()); assertEquals(0, bare.getJSONArray("actors").length())
                assertEquals(0, bare.getJSONArray("studios").length()); assertEquals(0, bare.getInt("year"))
            }
        }
    }
}
