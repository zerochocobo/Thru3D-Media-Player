package org.vrpassthroughplayer.plugin

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import org.vrpassthroughplayer.plugin.MediaServerClientTest.Fixture
import org.vrpassthroughplayer.plugin.MediaServerClientTest.Reply

class MediaRowIdentityTest {
    @Test fun mediaServersKeepValidSiblingsAndOnlyAcceptTheirOwnKindsOfIds() {
        val book = """{"id":"book_1","media":{"mediaProfile":"PDF","status":"READY"},"metadata":{}}"""
        val videos = """{"Items":[{"Id":"../bad"},{"Id":"movie_1","Type":"Movie"}],"TotalRecordCount":2}"""
        val pages = mapOf(
            "emby" to videos, "fnos" to videos, "jellyfin" to videos,
            "komga" to """{"content":[{"id":"../bad"},$book],"totalElements":2}""",
            "plex" to """{"MediaContainer":{"Metadata":[{"ratingKey":"../bad","type":"movie"},{"ratingKey":"7","type":"movie"}],"totalSize":2}}""",
            "xbvr" to """{"scenes":[{"id":"../bad"},{"id":7}],"results":2}""",
            "stash" to """{"data":{"findScenes":{"scenes":[{"id":"../bad"},{"id":"movie_1"}],"count":2}}}"""
        )
        for ((provider, page) in pages) {
            Fixture { _, _, _ -> Reply(body = page.toByteArray()) }.use { fixture ->
                val account = MediaServerAccount("vr", "Test", fixture.url, "fixture", provider, "user1", "viewer")
                MediaServerHttp(account).use { http ->
                    val client = mediaClient(account, http)
                    val result = client.browse(JSONObject())
                    assertEquals(provider, 2, result.getInt("total"))
                    assertEquals(provider, 1, result.getInt("skipped"))
                    val row = result.getJSONArray("entries").objects().single()
                    val uri = row.getString("uri")
                    when (provider) {
                        "komga" -> {
                            assertEquals("vr" to "book_1", KomgaUri.parse(uri, true))
                            assertEquals("/api/v1/books/book_1/thumbnail", client.cover(row.getString("id")).path)
                            assertEquals("/api/v1/series/series_1/thumbnail", client.cover("s-series_1").path)
                            assertThrows(MediaServerFailure::class.java) { KomgaUri.book("bad_host", "book_1", false) }
                        }
                        "plex", "xbvr" -> assertEquals("vr" to "7", MediaLibraryUri.parse(uri))
                        else -> assertEquals(provider, "vr" to "movie_1", MediaLibraryUri.parse(uri))
                    }
                }
            }
        }
    }

    @Test fun longIdsAreAcceptedAndLongerOnesCounted() {
        val rows = JSONArray()
        for (id in listOf("a".repeat(65), "b".repeat(128), "c".repeat(129), "with space")) rows.put(JSONObject().put("Id", id))
        val check = rows.idCheck("Id")
        assertEquals(listOf(4, 0, 1, 1, 129), listOf("rows", "missing", "long", "chars", "longest").map { check.getInt(it) })
        assertTrue(MediaLibraryUri.validItemId("b".repeat(128)))
    }

    @Test fun stashSceneIdIsPreservedInDetailArtAndPlaybackQueries() {
        val calls = java.util.concurrent.CopyOnWriteArrayList<String>()
        Fixture { _, _, body ->
            calls.add(JSONObject(body).getJSONObject("variables").getString("id"))
            val scene = """{"id":"film_1","files":[{"basename":"video_1.mp4"}],"paths":{"screenshot":"/images/film_1.jpg","stream":"/scene/film_1/stream"}}"""
            Reply(body = """{"data":{"findScene":$scene}}""".toByteArray())
        }.use { fixture ->
            val account = MediaServerAccount("vr", "Test", fixture.url, "fixture", "stash")
            MediaServerHttp(account).use { http ->
                val client = StashClient(account, http)
                assertEquals("film_1", client.detail("film_1").getString("id"))
                assertEquals("/images/film_1.jpg", client.cover("film_1").path)
                val link = client.stream("film_1")
                assertEquals("/scene/film_1/stream", link.url.path)
                assertTrue(client.audio("film_1", link).isEmpty())
                assertTrue(client.subtitles("film_1", link).isEmpty())
                assertThrows(MediaServerFailure::class.java) { client.stream("../x") }
                assertEquals(List(5) { "film_1" }, calls)
            }
        }
    }

    @Test fun plexMachineIdentifierIsNotTheLocalProfileHostOrANumericPin() {
        val servers = PlexAuth.parseServers(JSONArray("""[null,{"clientIdentifier":"bad/path","provides":"server","accessToken":"x"},
            {"clientIdentifier":"machine_1","provides":"server","accessToken":"y","connections":[null]}]"""))
        assertEquals("machine_1", servers.single().id)
        assertThrows(MediaServerFailure::class.java) { PlexClient.numeric("pin_1") }
    }

    @Test fun openListProvidersPreserveUnderscoresAndCountSkippedRowsTowardsOffsets() {
        val mount = "/12345678-1234-1234-1234-123456789abc"
        for (provider in CloudDrive.PROVIDERS.keys) {
            val numeric = provider in setOf(CloudDrive.OPEN115, CloudDrive.CLIENT115)
            val file = if (numeric) "123" else "file_123"
            val folder = if (numeric) "456" else "folder_456"
            val drive = OpenListBackend.Client(mount, provider, folder) { _, route, body ->
                assertEquals(if (numeric) "/list115" else "/directory", route)
                assertEquals(folder, body!!.getString("folder_id"))
                assertEquals("/my_folder", body.getString("path"))
                val rows = JSONArray().put(JSONObject().put("id", "12").put("is_dir", true))
                    .put(JSONObject().put("id", "13").put("name", "missing_type"))
                    .put(JSONObject().put("id", file).put("name", "a_b.mp4").put("is_dir", false))
                JSONObject().put("data", JSONObject().put("total", 70).put("content", rows).put("next_offset", 48))
            }
            val page = drive.page("/my_folder", 0, false)
            assertEquals(provider, 3, page.rawCount)
            assertEquals(provider, listOf("id:12", "id:13", "id:$file"), page.rawIds)
            assertEquals(provider, file, page.files.single().objectId)
            assertEquals(provider, "/my_folder/a_b.mp4", page.files.single().id)
            assertEquals(provider, if (numeric) 3 else 48, page.nextOffset)
        }
        val path = "$mount/my_folder/a_b.mp4"
        assertEquals(path, CloudPaths.path(CloudPaths.uri(path)))
        assertTrue(PdfSmbSource.supported("smb://profile/my_share/a_b.pdf"))
        assertEquals("https://example.org/my_dav", RemoteWebDav.address("https://example.org/my_dav"))
    }

    @Test fun blankWebDavIdsAndUnavailable115NamesKeepTheirPagePositions() {
        val drive = OpenListBackend.Client("/12345678-1234-1234-1234-123456789abc", CloudDrive.WEBDAV) { _, _, _ ->
            JSONObject("""{"data":{"content":[{"id":"","name":"a_b.mp4","is_dir":false},{"id":"","name":"x_y","is_dir":true}],"total":2,"next_offset":-1}}""")
        }
        assertEquals(listOf("name:a_b.mp4", "name:x_y"), drive.page("/", 0, false).rawIds)
        val legacy = CloudDrive(CloudDrive.P115, "UID=fixture", CloudTransport { _, _, _ ->
            CloudResponse(JSONObject("""{"state":true,"count":4,"data":[{"fid":"123"},{"fid":"124","n":"a_b.mp4","pc":"pick_code"}]}"""))
        })
        val page = legacy.page("/")
        assertEquals(2, page.nextOffset)
        assertEquals(listOf("id:123", "id:124"), page.rawIds)
        assertEquals("pick_code", page.files.single().pickCode)
        assertEquals("a_b.mp4", page.files.single().name)
    }

    @Test fun missingCloudIdentitiesStayInTheCursorOnlyAndCannotCollideWithRealIds() {
        val mount = "/12345678-1234-1234-1234-123456789abc"
        val drive = OpenListBackend.Client(mount, CloudDrive.WEBDAV) { _, _, body ->
            val offset = body!!.getInt("offset")
            val rows = JSONArray("""[null,42,{},{"name":"bad/name","is_dir":true},
                {"name":"file_$offset","is_dir":true},{"name":"a_$offset.mp4","id":"file_$offset","is_dir":false},
                {"name":"b_$offset.mp4","id":"skip:$offset:0","is_dir":false}]""")
            JSONObject().put("data", JSONObject().put("content", rows).put("total", 14).put("next_offset", if (offset == 0) 48 else -1))
        }
        val first = drive.page("/", 0, false)
        val second = drive.page("/", first.nextOffset, false)
        assertEquals(7, first.rawCount)
        assertEquals(14, (first.rawIds + second.rawIds).toSet().size)
        assertTrue((first.rawIds + second.rawIds).none { it.isEmpty() })
        assertEquals(listOf("/file_0", "file_0", "skip:0:0"), first.files.map { it.objectId })
        assertEquals(listOf("file_0", "a_0.mp4", "b_0.mp4"), first.files.map { it.name })
        assertEquals(first.rawIds, drive.page("/", 0, true).rawIds)
    }

    @Test fun both115AdaptersSkipNamelessRowsAndUnusableSameNameRowsWithoutLosingPositions() {
        val open = OpenListBackend.Client("/12345678-1234-1234-1234-123456789abc", CloudDrive.OPEN115) { _, _, _ ->
            JSONObject("""{"data":{"total":7,"content":[null,{},{"name":"a.mp4","is_dir":false},
                {"id":"","name":"a.mp4","is_dir":false},{"id":42,"name":"ok_1.mp4","is_dir":false}]}}""")
        }
        val legacy = CloudDrive(CloudDrive.P115, "UID=fixture", CloudTransport { _, _, _ ->
            CloudResponse(JSONObject("""{"state":true,"count":7,"data":[false,{"fid":{},"cid":42,"n":"bad.mp4"},
                {"n":"a.mp4"},{"n":"a.mp4"},{"fid":42,"n":"ok_1.mp4"}]}"""))
        })
        for (page in listOf(open.page("/"), legacy.page("/"))) {
            assertEquals(5, page.rawCount)
            assertEquals(5, page.nextOffset)
            assertEquals(listOf("skip:0:0", "skip:0:1", "skip:0:2", "skip:0:3", "id:42"), page.rawIds)
            assertEquals("ok_1.mp4", page.files.single().name)
            assertEquals("42", page.files.single().objectId)
        }
    }
}
