package org.vrpassthroughplayer.plugin

import java.net.URI
import java.net.URLDecoder
import java.util.concurrent.CopyOnWriteArrayList
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class EmbyFolderBrowseTest {
    @Test fun underscoreIdsSurviveBrowsingCoversAndPlaybackWithoutRelaxingServerHostsOrPaths() {
        val id = "film_" + "Ab7".repeat(7) + "_9"
        assertEquals(28, id.length)
        val movie = JSONObject().put("Id", id).put("Type", "Movie").put("ParentId", "dir_1")
            .put("ImageTags", JSONObject().put("Primary", "rev"))
            .put("MediaSources", JSONArray().put(JSONObject().put("Id", "source_1").put("Protocol", "File")))
        val paths = CopyOnWriteArrayList<String>()
        MediaServerClientTest.Fixture { request, _, _ ->
            val path = URI(request.split(' ')[1]).path
            paths.add(path)
            when {
                path.endsWith("/Items") && query(request)["ParentId"] == "dir_1" -> reply(listOf(movie), query(request))
                path.endsWith("/Images") -> MediaServerClientTest.Reply(body = "[]".toByteArray())
                else -> MediaServerClientTest.Reply(body = movie.toString().toByteArray())
            }
        }.use { fixture ->
            val account = MediaServerAccount("test", "Test", fixture.url, "fake", "emby", "user1")
            MediaServerHttp(account).use { http ->
                val client = EmbyClient(account, http)
                val request = JSONObject().put("mode", "folders").put("parent_id", "dir_1")
                val row = client.browse(request).getJSONArray("entries").getJSONObject(0)
                assertEquals("dir_1", row.getString("parent_id"))
                assertEquals("test" to id, MediaLibraryUri.parse(row.getString("uri")))
                assertEquals("test" to id, MediaLibraryUri.photoIdentity(MediaLibraryUri.photo("test", id)))
                assertEquals(Triple("test", id, "src_1"), MediaLibraryUri.identity(MediaLibraryUri.scene("test", id, "src_1")))
                assertEquals(id, row.getJSONObject("cover_image").getString("id"))
                assertEquals("/Items/$id/Images/Primary/0", client.image(id, "Primary", 0, "rev", 512).path)
                assertEquals(row.getString("uri"), client.detail(id).getString("uri"))
                assertEquals("/Videos/$id/stream", client.stream(id, "source_1").url.path)
                assertTrue("/Users/user1/Items/$id" in paths && "/Items/$id/PlaybackInfo" in paths)
                val count = paths.size
                for (bad in listOf(".", "..", "../x", "a/b", "a\\b", "a?x", "a#x", "a%2fb", "a:b", "a b", "a".repeat(129))) {
                    assertThrows(MediaServerFailure::class.java) { client.browse(request.put("parent_id", bad)) }
                    assertThrows(MediaServerFailure::class.java) { client.stream(bad) }
                    assertThrows(MediaServerFailure::class.java) { client.cover(bad) }
                    assertThrows(MediaServerFailure::class.java) { MediaLibraryUri.scene("test", bad) }
                    assertThrows(MediaServerFailure::class.java) { MediaLibraryUri.photo("test", bad) }
                }
                assertEquals(count, paths.size)
                assertThrows(MediaServerFailure::class.java) { MediaLibraryUri.scene("bad_host", id) }
                assertThrows(MediaServerFailure::class.java) { MediaLibraryUri.photo("bad_host", id) }
            }
        }
    }

    @Test fun malformedItemsAreIsolatedAndStillCountTowardsTheServerOffset() {
        fun movie(id: String) = JSONObject().put("Type", "Movie").put("Id", id)
        val movies = (1..50).map { movie("video_$it") }
        movies[36].put("Id", "../unsafe")
        val requests = CopyOnWriteArrayList<Map<String, String>>()
        MediaServerClientTest.Fixture { request, _, _ ->
            val args = query(request)
            requests.add(args)
            when (args["ParentId"]) {
                "bad" -> reply(listOf(movie("bad\npath")), args)
                "empty" -> reply(emptyList(), args)
                "mixed" -> {
                    val rows = JSONArray().put(movie("ok_1")).put(JSONObject.NULL).put(JSONObject()).put(movie("x").put("Id", JSONObject.NULL))
                        .put(movie("bad").put("MediaSources", JSONArray().put(1))).put(movie("ok_2"))
                    MediaServerClientTest.Reply(body = JSONObject().put("Items", rows).put("TotalRecordCount", 6).toString().toByteArray())
                }
                else -> reply(movies, args)
            }
        }.use { fixture ->
            val account = MediaServerAccount("test", "Test", fixture.url, "fake", "emby", "user1")
            MediaServerHttp(account).use { http ->
                val client = EmbyClient(account, http)
                val request = JSONObject().put("mode", "folders").put("parent_id", "dir_1")
                val first = client.browse(request)
                assertEquals(50, first.getInt("total"))
                assertEquals(1, first.getInt("skipped"))
                val rows = first.getJSONArray("entries")
                assertEquals(47, rows.length())
                val second = client.browse(request.put("page", 2).put("start_index", rows.length() + first.getInt("skipped")))
                assertEquals("48", requests.last()["StartIndex"])
                assertEquals((1..50).filter { it != 37 }.map { "video_$it" },
                    (rows.objects() + second.getJSONArray("entries").objects()).map { it.getString("id") })
                request.put("page", 1)
                val mixed = client.browse(request.put("parent_id", "mixed"))
                // A list inside an item holding something else costs that entry, not the item.
                assertEquals(3, mixed.getInt("skipped"))
                assertEquals(listOf("ok_1", "bad", "ok_2"), mixed.getJSONArray("entries").objects().map { it.getString("id") })
                assertEquals(0, client.browse(request.put("parent_id", "empty")).getJSONArray("entries").length())
                val wholly = assertThrows(MediaServerFailure::class.java) { client.browse(request.put("parent_id", "bad")) }
                // a page of unreadable rows says which part of the ids was wrong, in numbers only.
                assertEquals("Invalid server response", wholly.code)
                val check = JSONObject(wholly.serverDetail)
                assertEquals(1, check.getInt("rows")); assertEquals(1, check.getInt("chars")); assertEquals(8, check.getInt("longest"))
                assertEquals(0, check.getInt("missing")); assertEquals(0, check.getInt("long"))
                assertFalse(wholly.serverDetail.contains("bad"))
                assertEquals(3, mixed.getJSONObject("id_check").getInt("missing"))
            }
        }
    }

    @Test fun deleteRequiresFreshPermissionAndExactlyTheConfirmedFile() {
        val file = "/fixture/Disposable Part 2.mp4"
        val item = JSONObject().put("Id", "123").put("Name", "Disposable").put("CanDelete", true)
            .put("Type", "Video").put("MediaType", "Video").put("PartCount", 1).put("Path", file)
            .put("MediaSources", JSONArray().put(JSONObject().put("Id", "source").put("Protocol", "File").put("Path", file)))
        var paths = listOf(file)
        var additional = emptyList<JSONObject>()
        val second = "/fixture/Disposable Part 3.mp4"
        var revision = "original"
        var deletes = 0
        MediaServerClientTest.Fixture { request, headers, _ ->
            assertEquals("fake", headers["x-emby-token"])
            val path = URI(request.split(' ')[1]).path
            when {
                request.startsWith("DELETE ") -> {
                    assertEquals("/emby/Items/123", path)
                    deletes++
                    MediaServerClientTest.Reply(204, body = byteArrayOf())
                }
                path.endsWith("/DeleteInfo") -> {
                    assertEquals("user1", query(request)["UserId"])
                    MediaServerClientTest.Reply(body = JSONObject().put("Paths", JSONArray(paths)).toString().toByteArray())
                }
                path.endsWith("/AdditionalParts") -> reply(additional, emptyMap())
                else -> MediaServerClientTest.Reply(body = item.put("Etag", revision).toString().toByteArray())
            }
        }.use { fixture ->
            val account = MediaServerAccount("test", "Test", fixture.url + "/emby", "fake", "emby", "user1")
            MediaServerHttp(account).use { http ->
                val client = EmbyClient(account, http)
                val plan = client.detail("123").getJSONObject("delete_plan")
                assertEquals("Disposable Part 2.mp4", plan.getJSONArray("names").getString(0))
                assertEquals(1, plan.getInt("count")); assertFalse(plan.getBoolean("folder"))
                assertFalse(plan.toString().contains(file))
                val request = JSONObject().put("scene_id", "123").put("token", plan.getString("token"))
                assertThrows(MediaServerFailure::class.java) { client.deleteFile(JSONObject().put("scene_id", "123")) }
                // Nothing named, the top of a drive, a file elsewhere, a way out of the folder, or not this film at all.
                for ((unsafe, reason) in listOf(emptyList<String>() to "empty", listOf("/fixture") to "outside", listOf(file, "/other/a.srt") to "outside",
                    listOf(file, "/fixture/../other/a.srt") to "path", listOf("relative.mp4") to "path", listOf("$file.srt") to "other")) {
                    paths = unsafe
                    val detail = client.detail("123")
                    assertFalse(detail.has("delete_plan"))
                    assertEquals(reason, detail.getString("delete_refused"))
                    assertThrows(MediaServerFailure::class.java) { client.deleteFile(request) }
                }
                // The confirmed list was the film alone: a subtitle added since asks again.
                paths = listOf(file, "$file.srt")
                assertEquals("File changed; refresh the folder", assertThrows(MediaServerFailure::class.java) { client.deleteFile(request) }.code)
                // The server names one part only: the rest of the film would be left behind.
                paths = listOf(file)
                additional = listOf(JSONObject(item.toString()).put("Id", "124").put("Path", second))
                assertEquals("part", client.detail("123").getString("delete_refused"))
                assertThrows(MediaServerFailure::class.java) { client.deleteFile(request) }
                paths = listOf(file, second)
                assertEquals(2, client.detail("123").getJSONObject("delete_plan").getInt("count"))
                paths = listOf(file); additional = emptyList()
                item.put("CanDelete", false)
                val denied = client.detail("123")
                assertFalse(denied.has("delete_plan"))
                assertFalse(denied.has("delete_refused"))
                assertThrows(MediaServerFailure::class.java) { client.deleteFile(request) }
                item.put("CanDelete", true)
                revision = "changed"
                assertThrows(MediaServerFailure::class.java) { client.deleteFile(request) }
                assertEquals(0, deletes)
                request.put("token", client.detail("123").getJSONObject("delete_plan").getString("token"))
                assertTrue(client.deleteFile(request).getBoolean("deleted"))
                assertEquals(1, deletes)
            }
        }
    }

    /** As Emby 4.10.3 answers: a film in a folder of its own, whatever else lies there, is deleted with the whole folder. */
    @Test fun deleteNamesWhatTheServerWouldRemoveWithTheFilm() {
        var film = ""; var paths = emptyList<Any>(); var status = 200; var deletes = 0
        var inside = listOf<Pair<String, String>>(); var insideTotal: Int? = null
        MediaServerClientTest.Fixture { request, _, _ ->
            val path = URI(request.split(' ')[1]).path
            when {
                request.startsWith("DELETE ") -> { deletes++; MediaServerClientTest.Reply(204, body = byteArrayOf()) }
                path.endsWith("/DeleteInfo") -> MediaServerClientTest.Reply(status, body = JSONObject().put("Paths", JSONArray(paths)).toString().toByteArray())
                path.endsWith("/Images") -> MediaServerClientTest.Reply(body = "[]".toByteArray())
                path.endsWith("/Items") -> {
                    assertEquals("folder9", query(request)["ParentId"]); assertEquals("true", query(request)["Recursive"])
                    val rows = inside.map { JSONObject().put("Id", it.first).put("Type", "Movie").put("Path", it.second) }
                    MediaServerClientTest.Reply(body = JSONObject().put("Items", JSONArray(rows)).put("TotalRecordCount", insideTotal ?: rows.size).toString().toByteArray())
                }
                else -> MediaServerClientTest.Reply(body = JSONObject().put("Id", "7").put("ParentId", "folder9").put("Name", "Film").put("CanDelete", true).put("Type", "Movie")
                    .put("MediaType", "Video").put("Path", film).put("MediaSources", JSONArray().put(JSONObject().put("Id", "source").put("Protocol", "File")
                        .put("Path", film))).toString().toByteArray())
            }
        }.use { fixture ->
            val account = MediaServerAccount("test", "Test", fixture.url, "fake", "emby", "user1")
            MediaServerHttp(account).use { http ->
                val client = EmbyClient(account, http)
                fun plan(file: String, vararg listed: Any): JSONObject {
                    film = file; paths = listed.toList()
                    val detail = client.detail("7")
                    assertFalse(detail.optString("delete_refused"), detail.has("delete_refused"))
                    return detail.getJSONObject("delete_plan")
                }
                fun refusal(file: String, vararg listed: Any): String {
                    film = file; paths = listed.toList()
                    val detail = client.detail("7")
                    assertFalse(detail.has("delete_plan"))
                    return detail.getString("delete_refused")
                }
                fun JSONObject.shown() = getJSONArray("names").let { list -> (0 until list.length()).map(list::getString) }
                for ((file, folder) in listOf("/media/Movies/Film (2003)/Film.mkv" to "/media/Movies/Film (2003)", "/media/Movies/Film (2003)/Film.mkv" to "/media/Movies/Film (2003)/",
                    "D:\\Movies\\Film (2003)\\Film.mkv" to "D:\\Movies\\Film (2003)", "\\\\nas\\video\\Film (2003)\\Film.mkv" to "\\\\nas\\video\\Film (2003)",
                    "/media/Movies/Film (2003)/Film.strm" to "/media/Movies/Film (2003)")) {
                    val whole = plan(file, folder)
                    assertTrue(whole.getBoolean("folder")); assertEquals(listOf("Film (2003)"), whole.shown())
                    assertFalse(whole.toString().contains("Movies") || whole.toString().contains("video"))
                    val request = JSONObject().put("scene_id", "7").put("token", whole.getString("token"))
                    fun refused(vararg rows: Pair<String, String>, total: Int? = null): String {
                        inside = rows.toList(); insideTotal = total
                        return assertThrows(MediaServerFailure::class.java) { client.deleteFile(request) }.code
                    }
                    val before = deletes
                    val shared = "Emby would delete the whole folder, which also holds other videos."
                    // Another film below the folder, one without a path, more than the answer lists, and a list without this film.
                    assertEquals(shared, refused("7" to file, "8" to file.substringBeforeLast("Film.") + "Other.mkv"))
                    assertEquals(shared, refused("7" to file, "8" to ""))
                    assertEquals(shared, refused("7" to file, total = 2))
                    assertEquals("Emby did not say which files it would delete.", refused())
                    assertEquals(before, deletes)
                    inside = listOf("7" to file); insideTotal = null
                    assertTrue(client.deleteFile(request).getBoolean("deleted")); assertEquals(before + 1, deletes)
                }
                assertEquals(5, deletes)
                val loose = plan("/media/Movies/Film.mkv", "/media/Movies/Film.zh.srt", "/media/Movies/Film.mkv", "/media/Movies/Film.nfo")
                assertFalse(loose.getBoolean("folder")); assertEquals(3, loose.getInt("count"))
                assertEquals(listOf("Film.mkv", "Film.nfo", "Film.zh.srt"), loose.shown())
                val many = plan("/media/Movies/Film.mkv", "/media/Movies/Film.mkv", *(1..20).map { "/media/Movies/Film-$it.jpg" }.toTypedArray())
                assertEquals(21, many.getInt("count")); assertEquals("Film.mkv", many.shown()[0]); assertEquals(6, many.shown().size)
                // The top of a drive, a share or a mount, the folder above, a neighbour, and answers that are not paths.
                assertEquals("outside", refusal("D:\\Film.mkv", "D:\\"))
                assertEquals("outside", refusal("\\\\nas\\video\\Film.mkv", "\\\\nas\\video"))
                assertEquals("outside", refusal("/media/Film.mkv", "/media"))
                assertEquals("outside", refusal("/media/Movies/Film (2003)/Film.mkv", "/media/Movies"))
                assertEquals("outside", refusal("/media/Movies/Film (2003)/Film.mkv", "/media/Movies/Film (2003)", "/media/Movies/Film (2003) bonus"))
                assertEquals("path", refusal("/media/Movies/Film.mkv", 5)); assertEquals("path", refusal("http://host/Film.mkv", "http://host/Film.mkv"))
                assertEquals("empty", refusal("/media/Movies/Film.mkv"))
                status = 404
                assertEquals("http_404", refusal("/media/Movies/Film.mkv", "/media/Movies/Film.mkv"))
                assertEquals(5, deletes)
            }
        }
    }

    @Test fun randomSortTraversesFourPagesAndRespectsFilters() {
        val items = (1..177).map { id -> JSONObject().put("Id", "$id").put("Type", "Movie") }
        val expected = (1..177).filter { it % 13 != 0 }.map(Int::toString).toSet()
        MediaServerClientTest.Fixture { request, _, _ ->
            val args = query(request)
            assertEquals("Random", args["SortBy"])
            assertNull(args["SortOrder"])
            assertEquals("library", args["ParentId"])
            assertEquals("false", args["IsPlayed"])
            val seed = args.getValue("RandomSeed").toInt()
            reply(items.filter { it.getString("Id") in expected }.shuffled(kotlin.random.Random(seed)), args)
        }.use { fixture ->
            val account = MediaServerAccount("test", "Test", fixture.url, "fake", "emby", "user1")
            MediaServerHttp(account).use { http ->
                val client = EmbyClient(account, http)
                assertTrue("random" in client.capabilities().getJSONArray("sorts").toString())
                val jellyfin = EmbyClient(account.copy(provider = "jellyfin"), http)
                assertFalse("random" in jellyfin.capabilities().getJSONArray("sorts").toString())
                val request = JSONObject().put("sort", "random").put("direction", "DESC")
                    .put("library_id", "library").put("watched", false)
                fun page(seed: Int, page: Int): List<String> {
                    val result = client.browse(request.put("page", page).put("random_seed", seed))
                    assertEquals(expected.size, result.getInt("total"))
                    return result.getJSONArray("entries").objects().map { it.getString("id") }
                }
                val pages = (1..4).map { page(12345, it) }
                assertEquals(listOf(48, 48, 48, expected.size - 144), pages.map { it.size })
                assertEquals(expected.size, pages.flatten().size)
                assertEquals(expected, pages.flatten().toSet())
                assertEquals(pages[0], page(12345, 1))
                assertNotEquals(pages[0], page(67890, 1))
            }
        }
    }

    @Test fun photoLibrariesAndMixedFoldersPreservePhotosAndAlbums() {
        val photo = JSONObject().put("Id", "p1").put("Name", "No extension").put("Type", "Photo")
            .put("MediaType", "Photo").put("Width", 1365).put("Height", 2048).put("Path", "/private/picture_SBS.jpg")
        val album = folder(1, "PhotoAlbum")
        val libraries = listOf("homevideos", "photos", "", "movies", "music").mapIndexed { index, type ->
            folder(index + 10, "CollectionFolder").put("CollectionType", type)
        }
        for (provider in listOf("emby", "jellyfin")) {
            val queries = CopyOnWriteArrayList<Map<String, String>>()
            MediaServerClientTest.Fixture { request, _, _ ->
                val args = query(request); queries.add(args)
                if (URI(request.split(' ')[1]).path.endsWith("/Views")) reply(libraries, emptyMap())
                else reply(listOf(album, photo), args)
            }.use { fixture ->
                val account = MediaServerAccount("test", "Test", fixture.url, "fake", provider, "user1")
                MediaServerHttp(account).use { http ->
                    val client = EmbyClient(account, http)
                    val home = client.home(JSONObject())
                    assertEquals(4, home.getJSONArray("libraries").length())
                    assertTrue(home.getJSONObject("capabilities").getBoolean("photos"))
                    for (type in listOf("homevideos", "photos", "", "mixed")) {
                        val result = client.browse(JSONObject().put("mode", "library").put("collection_type", type).put("library_id", "library"))
                        assertEquals(2, result.getInt("total"))
                        assertEquals("false", queries.last()["Recursive"])
                        val nodes = result.getJSONArray("entries")
                        assertTrue(nodes.getJSONObject(0).getBoolean("container"))
                        val image = nodes.getJSONObject(1)
                        assertEquals("image", image.getString("kind"))
                        assertEquals("medialib://test/photo/p1", image.getString("uri"))
                        assertEquals(1365, image.getInt("width")); assertEquals(2048, image.getInt("height"))
                        assertEquals("picture_SBS.jpg", image.getString("basename"))
                        assertFalse(image.toString().contains("/private/"))
                    }
                    assertEquals(1, client.browse(JSONObject().put("mode", "photos")).getInt("total"))
                    assertEquals("Photo", queries.last()["IncludeItemTypes"])
                    assertEquals(0, client.browse(JSONObject().put("mode", "library").put("collection_type", "movies")).getInt("total"))
                }
            }
        }
    }

    @Test fun originalPhotoProxyPreservesBytesAndIndependentLifetimes() {
        val bytes = ByteArray(4096) { (it % 251).toByte() }
        val requests = CopyOnWriteArrayList<String>()
        for (provider in listOf("emby", "jellyfin")) {
            MediaServerClientTest.Fixture { request, headers, _ ->
                val path = URI(request.split(' ')[1]).path; requests.add(path)
                if (path.endsWith("/Items/p1")) MediaServerClientTest.Reply(body =
                    """{"Id":"p1","Name":"Photo","Type":"Photo","MediaType":"Photo","Path":"/private/image.heic"}""".toByteArray())
                else if (path.endsWith("/Items/p1/File")) {
                    val range = headers.getValue("range").removePrefix("bytes=").split('-')
                    val start = range[0].toInt(); val end = range[1].toIntOrNull() ?: bytes.lastIndex
                    MediaServerClientTest.Reply(206, "Content-Type: image/heic\r\nContent-Range: bytes $start-$end/${bytes.size}\r\n", bytes.copyOfRange(start, end + 1))
                } else MediaServerClientTest.Reply(404, body = byteArrayOf())
            }.use { fixture -> LocalStreamServer().use { local ->
                var account = MediaServerAccount("test", "Test", fixture.url, "fake", provider, "user1")
                val library = MediaServerLibrary({ null }, { local }, { 1 }, getAccount = { account }, emit = { _, _ -> })
                try {
                    val identity = MediaLibraryUri.photo("test", "p1")
                    assertEquals("test" to "p1", MediaLibraryUri.photoIdentity(identity))
                    for (bad in listOf("$identity?api_key=secret", "$identity/../p2", "medialib://user:pw@test/photo/p1"))
                        assertThrows(MediaServerFailure::class.java) { MediaLibraryUri.photoIdentity(bad) }
                    val first = library.playable(identity); val preview = library.playable(identity)
                    assertNotEquals(first, preview)
                    assertArrayEquals(bytes, URI(first).toURL().readBytes())
                    assertArrayEquals(bytes, URI(preview).toURL().readBytes())
                    library.release(preview)
                    assertArrayEquals(bytes, URI(first).toURL().readBytes())
                    assertTrue(library.sidecarAudio(identity).isEmpty())
                    assertFalse(requests.any { it.contains("PlaybackInfo") || it.contains("Images") || it.contains("Videos") })
                    MediaServerLibrary.invalidate(account.id)
                    val revoked = URI(first).toURL().openConnection() as java.net.HttpURLConnection
                    try { assertEquals(404, revoked.responseCode) } finally { revoked.disconnect() }
                } finally { library.close() }
            } }
        }
    }

    @Test fun optionalLivePhotoLibraryAndOriginal() {
        val base = System.getenv("VRPP_PHOTO_EMBY_URL").orEmpty()
        org.junit.Assume.assumeTrue(base.isNotBlank())
        val anonymous = MediaServerAccount("photo-live", "Test", base, "", "emby")
        val account = MediaServerHttp(anonymous).use { EmbyClient(anonymous, it).login(
            System.getenv("VRPP_PHOTO_EMBY_USER"), System.getenv("VRPP_PHOTO_EMBY_PASSWORD")) }
        MediaServerHttp(account).use { http ->
            val client = EmbyClient(account, http)
            val library = client.home(JSONObject()).getJSONArray("libraries").objects()
                .first { it.optString("collection_type") == "homevideos" }
            val root = client.browse(JSONObject().put("mode", "library").put("collection_type", "homevideos").put("library_id", library.getString("id")))
            assertTrue(root.getJSONArray("entries").length() > 0)
            val photos = client.browse(JSONObject().put("mode", "photos").put("library_id", library.getString("id")))
            val photo = photos.getJSONArray("entries").getJSONObject(0)
            assertEquals("image", photo.getString("kind"))
            val ids = mutableSetOf<String>(); var count = 0; var page = 1; var total: Int
            do {
                val result = client.browse(JSONObject().put("mode", "folders").put("parent_id", photo.getString("parent_id")).put("page", page++))
                total = result.getInt("total")
                val items = result.getJSONArray("entries").objects()
                assertTrue(items.isNotEmpty()); assertTrue(items.all { ids.add(it.getString("id")) })
                count += items.size
            } while (count < total)
            assertEquals(total, ids.size)
            HttpRangeStreamSource(account) { EmbyClient(account, it).photo(photo.getString("id")) }.use { source ->
                assertTrue(source.size > 0)
            }
            println("Live photo API: photos=${photos.getInt("total")}; album=$count; original Range verified")
        }
    }

    private fun query(request: String): Map<String, String> = URI(request.split(' ')[1]).rawQuery.orEmpty()
        .split('&').filter { it.contains('=') }.associate {
            val pair = it.split('=', limit = 2)
            URLDecoder.decode(pair[0], "UTF-8") to URLDecoder.decode(pair[1], "UTF-8")
        }

    private fun folder(id: Int, type: String = "Folder") = JSONObject()
        .put("Id", "folder$id").put("Name", "Folder $id").put("Type", type).put("IsFolder", true)
        .put("ChildCount", 0)

    // Apply the API's exact type filtering before counting/paging, unlike fixtures that
    // always return the same items regardless of IncludeItemTypes.
    private fun reply(items: List<JSONObject>, args: Map<String, String>): MediaServerClientTest.Reply {
        val include = args["IncludeItemTypes"]?.split(',')
        val exclude = args["ExcludeItemTypes"].orEmpty().split(',')
        val selected = items.filter { (include == null || it.optString("Type") in include) && it.optString("Type") !in exclude }
        return MediaServerClientTest.Reply(body = JSONObject()
            .put("Items", JSONArray(selected.drop(args["StartIndex"]?.toInt() ?: 0).take(args["Limit"]?.toInt() ?: 48)))
            .put("TotalRecordCount", selected.size).toString().toByteArray())
    }

    @Test fun folderTypesOutsideTheOldWhitelistRemainVisibleAndNavigable() {
        val folders = (1..48).map { folder(it, if (it <= 38) "Folder" else "UserView") }
        for (provider in listOf("emby", "jellyfin")) {
            val requests = CopyOnWriteArrayList<Map<String, String>>()
            MediaServerClientTest.Fixture { request, _, _ ->
                val args = query(request); requests.add(args)
                reply(if (args["ParentId"] == "library") folders else listOf(folder(49, "MusicAlbum")), args)
            }.use { fixture ->
                val account = MediaServerAccount("test", "Test", fixture.url, "fake", provider, "user1")
                MediaServerHttp(account).use { http ->
                    val client = EmbyClient(account, http)
                    val result = client.browse(JSONObject().put("mode", "folders").put("library_id", "library"))
                    assertEquals("$provider must count all 48 folders, not just the 38 known types", 48, result.getInt("total"))
                    val entries = result.getJSONArray("entries").objects()
                    assertEquals(folders.map { it.getString("Id") }, entries.map { it.getString("id") })
                    assertTrue(entries.all { it.getBoolean("container") && !it.has("uri") })
                    assertEquals("false", requests.last()["Recursive"])
                    assertEquals("library", requests.last()["ParentId"])

                    val child = client.browse(JSONObject().put("mode", "folders").put("library_id", "library")
                        .put("parent_id", entries.last().getString("id")))
                    assertEquals("folder48", requests.last()["ParentId"])
                    assertEquals("false", requests.last()["Recursive"])
                    assertEquals("folder49", child.getJSONArray("entries").getJSONObject(0).getString("id"))
                    assertTrue(child.getJSONArray("entries").getJSONObject(0).getBoolean("container"))
                }
            }
        }
    }

    @Test fun moviePosterWallKeepsFilmResultsSeparateFromFolderBrowsing() {
        val movie = JSONObject().put("Id", "movie").put("Name", "Movie").put("Type", "Movie")
        val video = JSONObject().put("Id", "video").put("Name", "Video").put("Type", "Video")
        val collection = folder(1, "BoxSet")
        val physical = folder(2)
        val album = folder(3, "PhotoAlbum")
        for (provider in listOf("emby", "jellyfin")) {
            val requests = mutableListOf<Map<String, String>>()
            MediaServerClientTest.Fixture { request, _, _ ->
                val args = query(request); requests.add(args)
                reply(listOf(movie, video, collection, physical, album), args)
            }.use { fixture ->
                val account = MediaServerAccount("test", "Test", fixture.url, "fake", provider, "user1")
                MediaServerHttp(account).use { http ->
                    val client = EmbyClient(account, http)
                    val request = JSONObject().put("mode", "library").put("collection_type", "movies").put("library_id", "library")
                    val result = client.browse(request)
                    assertEquals("true", requests.last()["Recursive"])
                    assertEquals("false", requests.last()["GroupItemsIntoCollections"])
                    assertEquals(2, result.getInt("total"))
                    val nodes = result.getJSONArray("entries").objects()
                    assertEquals(listOf("movie", "video"), nodes.map { it.getString("id") })
                    assertTrue(nodes.none { it.getBoolean("container") })
                    val folders = client.browse(request.put("mode", "folders"))
                    assertEquals("false", requests.last()["Recursive"])
                    assertFalse(requests.last().containsKey("GroupItemsIntoCollections"))
                    assertEquals(5, folders.getInt("total"))
                    assertTrue(folders.getJSONArray("entries").objects().any { it.getString("id") == "folder2" })
                }
            }
        }
    }

    @Test fun completeFolderPagingKeepsVideosAndExcludesUnsupportedLeafMedia() {
        val folders = (1..53).map { folder(it, if (it % 2 == 0) "UserView" else "Folder") }
        val videos = listOf("Movie", "Episode", "Video", "AdultVideo", "MusicVideo", "Trailer").map { type ->
            JSONObject().put("Id", type).put("Name", type).put("Type", type).put("MediaType", "Video").put("IsFolder", false)
        }
        val unsupported = listOf("Audio", "AudioBook", "Book", "Game").map { type ->
            JSONObject().put("Id", type).put("Name", type).put("Type", type).put("IsFolder", false)
        }
        for (provider in listOf("emby", "jellyfin")) {
            val requests = CopyOnWriteArrayList<Map<String, String>>()
            MediaServerClientTest.Fixture { request, _, _ ->
                val args = query(request); requests.add(args); reply(folders + videos + unsupported, args)
            }.use { fixture ->
                val account = MediaServerAccount("test", "Test", fixture.url, "fake", provider, "user1")
                MediaServerHttp(account).use { http ->
                    val client = EmbyClient(account, http)
                    val request = JSONObject().put("mode", "folders").put("parent_id", "parent")
                        .put("sort", "title").put("direction", "ASC")
                    val first = client.browse(request)
                    val second = client.browse(request.put("page", 2))
                    val entries = (first.getJSONArray("entries").objects() + second.getJSONArray("entries").objects())
                    assertEquals(59, first.getInt("total")); assertEquals(59, second.getInt("total"))
                    assertEquals(48, first.getJSONArray("entries").length()); assertEquals(11, second.getJSONArray("entries").length())
                    assertEquals((folders + videos).map { it.getString("Id") }, entries.map { it.getString("id") })
                    assertTrue(entries.take(53).all { it.getBoolean("container") && !it.has("uri") })
                    assertTrue(entries.drop(53).all { !it.getBoolean("container") && it.getString("uri").startsWith("medialib://test/scene/") })
                    assertEquals(listOf("0", "48"), requests.map { it["StartIndex"] })
                    assertTrue(requests.all { it["ParentId"] == "parent" && it["Recursive"] == "false" &&
                        it["SortBy"] == "SortName" && it["SortOrder"] == "Ascending" })
                }
            }
        }
    }
}
