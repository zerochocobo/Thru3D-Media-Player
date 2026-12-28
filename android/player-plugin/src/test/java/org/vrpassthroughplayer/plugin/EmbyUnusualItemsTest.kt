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

/** a NAS's Emby-compatible server whose folders of unrecognized files could not be listed. */
class EmbyUnusualItemsTest {
    private val folder = "/data_s001/media/My clips"
    private val film = "$folder/\u5bb6\u91cc\u5f55\u50cf 1+2=3 100%#?.mp4"
    private fun target(request: String) = URI(request.split(' ')[1])
    private fun args(uri: URI) = uri.rawQuery.orEmpty().split('&').filter { '=' in it }
        .associate { it.substringBefore('=') to URLDecoder.decode(it.substringAfter('='), "UTF-8") }
    private fun page(vararg rows: Any) = Reply(body = JSONObject().put("Items", JSONArray(rows.toList()))
        .put("TotalRecordCount", rows.size).toString().toByteArray())
    private fun account(url: String, provider: String = "emby") = MediaServerAccount("nas", "Test", url, "fake", provider, "user1")

    @Test fun anItemNamedByItsPathIsListedOpenedAndPlayedWithoutItsIdLeavingTheSafeForm() {
        val item = JSONObject().put("Id", film).put("Type", "Video").put("ParentId", folder).put("MediaType", "Video")
            .put("CanDelete", true).put("Path", film).put("ImageTags", JSONObject().put("Primary", "rev"))
            .put("MediaSources", JSONArray().put(JSONObject().put("Id", film).put("Protocol", "File").put("Path", film)))
        val asked = CopyOnWriteArrayList<URI>()
        Fixture { request, _, _ ->
            val uri = target(request); asked.add(uri)
            when {
                uri.path == "/Users/user1/Items" -> page(if (args(uri)["ParentId"] == folder) item else JSONObject().put("Id", folder).put("IsFolder", true).put("Name", "My clips"))
                uri.path.endsWith("/Images") -> Reply(body = "[]".toByteArray())
                else -> Reply(body = item.toString().toByteArray())
            }
        }.use { server ->
            MediaServerHttp(account(server.url)).use { http ->
                val client = EmbyClient(account(server.url), http)
                val parent = client.browse(JSONObject().put("mode", "folders")).getJSONArray("entries").getJSONObject(0).getString("id")
                assertTrue(MediaLibraryUri.validItemId(parent))
                val listed = client.browse(JSONObject().put("mode", "folders").put("parent_id", parent))
                assertEquals(0, listed.getInt("skipped"))
                assertEquals(1, listed.getJSONObject("id_check").getInt("chars"))
                assertFalse(listed.getJSONObject("id_check").toString().contains("data_s001"))
                val row = listed.getJSONArray("entries").getJSONObject(0)
                val id = row.getString("id")
                assertTrue(id.matches(Regex("[A-Za-z0-9_-]+")))
                assertEquals(parent, row.getString("parent_id"))
                assertEquals(film.substringAfterLast('/'), row.getString("title"))
                assertEquals("nas" to id, MediaLibraryUri.parse(row.getString("uri")))
                val segment = "/" + java.net.URLEncoder.encode(film, "UTF-8").replace("+", "%20")
                assertFalse(segment.drop(1).contains('/'))
                assertEquals(id, row.getJSONObject("cover_image").getString("id"))
                assertEquals("/Items$segment/Images/Primary/0", client.image(id, "Primary", 0, "rev", 512).rawPath)
                val detail = client.detail(id)
                assertEquals(row.getString("uri"), detail.getString("uri"))
                // The file is never offered for deletion under an id the app had to rewrite.
                assertFalse(detail.has("delete_plan"))
                assertThrows(MediaServerFailure::class.java) { client.deleteFile(JSONObject().put("scene_id", id).put("token", "a".repeat(64))) }
                val link = client.stream(id)
                assertEquals("/Videos$segment/stream", link.url.rawPath)
                assertEquals(film, args(link.url)["MediaSourceId"])
                assertEquals(film, link.playback!!.itemId)
                assertTrue(asked.any { it.rawPath == "/Items$segment/PlaybackInfo" } && asked.any { it.rawPath == "/Users/user1/Items$segment" })
                assertTrue(asked.none { it.toString().contains("id64-") })
            }
        }
    }

    @Test fun wrappedIdsAreReversibleAndNothingElseIsAccepted() {
        for (raw in listOf("42", "film_1", "a".repeat(128))) assertEquals(raw, MediaLibraryUri.wrapItemId(raw))
        for (raw in listOf("a".repeat(129), "a/b", "a/..b", "bGk=", "id64-42", film, " x", "\ud83c\udfac", "x".repeat(1024))) {
            val id = MediaLibraryUri.wrapItemId(raw)
            assertNotEquals(raw, id)
            assertTrue(MediaLibraryUri.validItemId(id))
            assertEquals(raw, MediaLibraryUri.serverItemId(id))
            assertEquals("nas" to id, MediaLibraryUri.parse(MediaLibraryUri.scene("nas", id)))
            assertTrue(MediaLibraryUri.fileStem(id).matches(Regex("[A-Za-z0-9_-]{1,128}")))
        }
        assertNotEquals(MediaLibraryUri.fileStem(MediaLibraryUri.wrapItemId("x".repeat(1023))), MediaLibraryUri.fileStem(MediaLibraryUri.wrapItemId("x".repeat(1024))))
        for (raw in listOf("", " ", ".", "..", "../x", "/a/../b", "a\\..\\b", "/a/.", "a\nb", "\ud83c", "x".repeat(1025)))
            assertThrows(raw, MediaServerFailure::class.java) { MediaLibraryUri.wrapItemId(raw) }
        // Not base64, not the canonical spelling, or a wrapping of an id that needs none.
        for (id in listOf("id64-", "id64-a", "id64-YS9i_", "id64-" + java.util.Base64.getUrlEncoder().encodeToString("42".toByteArray()).trimEnd('='), "a/b"))
            assertThrows(id, MediaServerFailure::class.java) { MediaLibraryUri.serverItemId(id) }
    }

    @Test fun nullsAndStrayValuesInsideAnItemCostOnlyThemselves() {
        val stray = JSONArray().put(JSONObject.NULL).put(1).put("x")
        val item = JSONObject().put("Id", "clip").put("Type", "Video").put("Name", JSONObject.NULL).put("Path", "/media/trip.mp4")
            .put("Overview", JSONObject.NULL).put("ParentId", JSONObject.NULL).put("People", stray).put("GenreItems", stray)
            .put("Genres", JSONArray().put(JSONObject.NULL).put("Home")).put("Studios", stray).put("Chapters", stray)
            .put("MediaSources", JSONArray().put(JSONObject.NULL).put(JSONObject().put("Id", "source").put("Protocol", "File")
                .put("Path", JSONObject.NULL).put("MediaStreams", JSONArray().put(JSONObject.NULL)
                    .put(JSONObject().put("Type", "Video").put("Width", 3840).put("Height", 1920)))))
        Fixture { request, _, _ ->
            val uri = target(request)
            if (uri.path == "/Users/user1/Items") page(item) else if (uri.path.endsWith("/Images")) Reply(404, body = byteArrayOf())
            else Reply(body = item.toString().toByteArray())
        }.use { server ->
            MediaServerHttp(account(server.url)).use { http ->
                val client = EmbyClient(account(server.url), http)
                val row = client.browse(JSONObject().put("mode", "folders")).getJSONArray("entries").getJSONObject(0)
                assertEquals("trip.mp4", row.getString("title")); assertEquals("trip.mp4", row.getString("basename"))
                assertEquals(3840, row.getInt("width")); assertEquals("", row.getString("description"))
                assertFalse(row.has("parent_id"))
                assertEquals(listOf("Home"), row.getJSONArray("genres").objects().map { it.getString("name") })
                assertEquals("clip", client.detail("clip").getString("id"))
                assertEquals("/Videos/clip/stream", client.stream("clip").url.path)
            }
        }
    }

    @Test fun aNameThatLooksLikeAPartOpensWhenTheServerCannotListParts() {
        val path = "/media/trip part1.mp4"
        fun item(count: Int?) = JSONObject().put("Id", "clip").put("Type", "Video").put("MediaType", "Video").put("Path", path).put("CanDelete", true)
            .apply { if (count != null) put("PartCount", count) }
            .put("MediaSources", JSONArray().put(JSONObject().put("Id", "source").put("Protocol", "File").put("Path", path)))
        val refusals = listOf(Reply(404, body = byteArrayOf()), Reply(403, body = byteArrayOf()), Reply(500, body = byteArrayOf()),
            Reply(body = byteArrayOf()), Reply(body = "<html></html>".toByteArray()), page(JSONObject.NULL), page(JSONObject().put("Name", "no id")))
        for ((index, refusal) in refusals.withIndex()) for (count in listOf(null, 2)) {
            val asked = CopyOnWriteArrayList<String>()
            Fixture { request, _, _ ->
                val uri = target(request); asked.add(uri.path)
                when {
                    uri.path.endsWith("/AdditionalParts") -> refusal
                    uri.path.endsWith("/Images") -> Reply(body = "[]".toByteArray())
                    uri.path.endsWith("/DeleteInfo") -> Reply(body = JSONObject().put("Paths", JSONArray().put(path)).toString().toByteArray())
                    else -> Reply(body = item(count).toString().toByteArray())
                }
            }.use { server ->
                MediaServerHttp(account(server.url)).use { http ->
                    val client = EmbyClient(account(server.url), http)
                    if (count == null) {
                        val detail = client.detail("clip")
                        assertEquals("$index", "clip", detail.getString("id")); assertFalse(detail.has("parts"))
                        // Nothing says whether other files belong to it, so deleting stays unavailable.
                        assertFalse(detail.has("delete_plan")); assertEquals("parts", detail.getString("delete_refused"))
                        assertEquals(1, asked.count { it.endsWith("/AdditionalParts") })
                        assertTrue(asked.none { it.endsWith("/DeleteInfo") })
                        assertEquals("/Videos/clip/stream", client.stream("clip").url.path)
                    } else assertThrows("$index", Exception::class.java) { client.detail("clip") }
                }
            }
        }
    }

    @Test fun aFolderThatTimesOutIsListedAgainByNameAndSoAreItsLaterPages() {
        val fields = CopyOnWriteArrayList<Pair<String, String>>()
        var dead = false
        Fixture { request, _, _ ->
            val query = args(target(request))
            val lean = query["Fields"] == "Path,ParentId"
            fields.add(query["ParentId"].orEmpty() + "/" + query["StartIndex"] to if (lean) "lean" else "full")
            if (dead || (!lean && query["ParentId"] != "quick")) Thread.sleep(900)
            page(JSONObject().put("Id", "clip").put("Type", "Video").put("Path", "/media/trip.mp4"))
        }.use { server ->
            fun <T> ask(run: (EmbyClient) -> T) = MediaServerHttp(account(server.url), 2000, 300).use { run(EmbyClient(account(server.url), it)) }
            fun request(parent: String, page: Int = 1, mode: String = "folders") = JSONObject().put("mode", mode).put("parent_id", parent).put("page", page)
            assertFalse(ask { it.browse(request("quick")) }.has("lean"))
            val first = ask { it.browse(request("slow_dir")) }
            assertTrue(first.getBoolean("lean"))
            assertEquals("trip.mp4", first.getJSONArray("entries").getJSONObject(0).getString("title"))
            assertTrue(ask { it.browse(request("slow_dir", 2)) }.getBoolean("lean"))
            assertEquals(listOf("quick/0" to "full", "slow_dir/0" to "full", "slow_dir/0" to "lean", "slow_dir/48" to "lean"), fields.toList())
            // A listing that searches a whole library is not a folder and keeps its single request.
            fields.clear()
            assertEquals("Server unavailable", assertThrows(MediaServerFailure::class.java) { ask { it.browse(request("whole", mode = "")) } }.code)
            assertEquals(1, fields.size)
            // A server that answers neither request is reported as before, and the next visit starts over.
            fields.clear(); dead = true
            assertEquals("Server unavailable", assertThrows(MediaServerFailure::class.java) { ask { it.browse(request("dead_dir")) } }.code)
            dead = false
            assertTrue(ask { it.browse(request("dead_dir")) }.getBoolean("lean"))
            assertEquals(listOf("full", "lean", "full", "lean"), fields.map { it.second })
        }
    }

    private fun poster(account: MediaServerAccount, type: String = "Primary", index: Int = 0): String = MediaServerHttp(account).use { http ->
        EmbyClient(account, http).readImage("film", type, index, "rev", 512) { uri ->
            String(http.picture(uri, 1024)).also { mediaRequire(it.startsWith("PIC"), "Cover unavailable") }
        }
    }

    @Test fun aPictureRefusedWithItsNumberIsAskedForWithoutItAndTheServerIsRemembered() {
        for ((name, refusal) in mapOf("missing" to Reply(404, body = ByteArray(0)), "broken" to Reply(500, body = ByteArray(0)),
            "empty" to Reply(body = ByteArray(0)), "text" to Reply(body = "{}".toByteArray()))) {
            val asked = CopyOnWriteArrayList<URI>()
            Fixture { request, _, _ ->
                val uri = target(request); asked.add(uri)
                if (uri.path.substringAfterLast('/').toIntOrNull() != null) refusal else Reply(body = "PIC".toByteArray())
            }.use { server ->
                val nas = account(server.url).copy(id = "plain-$name")
                assertEquals("PIC", poster(nas))
                assertEquals(listOf("/Items/film/Images/Primary/0", "/Items/film/Images/Primary"), asked.map { it.path })
                assertEquals(args(asked[0]), args(asked[1]))
                asked.clear()
                // Its other first pictures go straight there; a later one still needs its number.
                assertEquals("PIC", poster(nas, "Backdrop"))
                assertThrows(MediaServerFailure::class.java) { poster(nas, "Backdrop", 2) }
                assertEquals(listOf("/Items/film/Images/Backdrop", "/Items/film/Images/Backdrop/2"), asked.map { it.path })
            }
        }
    }

    @Test fun aPictureThatIsTrulyMissingNamesBothRefusalsAndOtherServersAreNotAskedTwice() {
        val asked = CopyOnWriteArrayList<URI>()
        var status = 404
        Fixture { request, _, _ -> asked.add(target(request)); Reply(status, body = ByteArray(0)) }.use { server ->
            fun refused(provider: String): MediaServerFailure {
                asked.clear()
                return assertThrows(MediaServerFailure::class.java) { poster(account(server.url, provider).copy(id = "missing-$provider")) }
            }
            assertEquals("http_404 http_404", coverRefusal(refused("emby"))); assertEquals(2, asked.size)
            // Nothing is remembered from a failure: the next picture starts with its number again.
            assertEquals("http_404 http_404", coverRefusal(refused("emby"))); assertEquals("/Items/film/Images/Primary/0", asked[0].path)
            assertEquals("http_404", coverRefusal(refused("jellyfin"))); assertEquals(1, asked.size)
            assertEquals("http_404", coverRefusal(refused("fnos"))); assertEquals(1, asked.size)
            status = 401
            assertEquals("Server authentication required", refused("emby").code); assertEquals(1, asked.size)
        }
    }

    @Test fun aPictureKeptElsewhereIsFollowedWithoutTheAccount() {
        val seen = CopyOnWriteArrayList<Map<String, String>>()
        Fixture { _, headers, _ -> seen.add(headers); Reply(body = "PIC".toByteArray()) }.use { store ->
            Fixture { _, headers, _ -> seen.add(headers); Reply(302, "Location: ${store.url}/poster.jpg\r\n", ByteArray(0)) }.use { server ->
                assertEquals("PIC", poster(account(server.url).copy(id = "elsewhere")))
                assertEquals(2, seen.size)
                assertEquals("fake", seen[0]["x-emby-token"])
                assertTrue(seen[1].keys.none { it.contains("emby") || it == "authorization" || it == "cookie" })
            }
        }
    }
}
