package org.vrpassthroughplayer.plugin

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class OpenListListingTest {
    private val mount = "/12345678-1234-1234-1234-123456789abc"
    @Test fun creationTimeOnlyAppliesTo115ClientAndPreservesModificationTime() {
        for (provider in listOf(CloudDrive.CLIENT115, CloudDrive.OPEN115, CloudDrive.WEBDAV)) {
            val client = OpenListBackend.Client(mount, provider) { _, route, body ->
                assertEquals(CloudDrive.CLIENT115, provider)
                assertEquals("/list115", route)
                assertTrue(body!!.getBoolean("refresh"))
                assertEquals("mixed_created_desc", body.getString("order"))
                val row = JSONObject().put("id", "42").put("name", "movie.mp4").put("is_dir", false)
                    .put("modified_ms", 222L).put("created_ms", 111L)
                JSONObject().put("data", JSONObject().put("total", 1).put("content", JSONArray().put(row)))
            }
            val orders = CloudLibrary.sortOrders(provider)
            val supported = (0 until orders.length()).map { orders.getString(it) }
            for (order in listOf("mixed_created_desc", "created_asc", "mixed_created_asc", "created_desc"))
                assertEquals(provider == CloudDrive.CLIENT115, order in supported)
            assertEquals(provider == CloudDrive.WEBDAV, "mixed_source" in supported)
            if (provider == CloudDrive.CLIENT115) {
                val file = CloudSortedPages().page(client, "/", 0, true, "mixed_created_desc").files.single()
                val entry = CloudLibrary.directoryEntry("/account", file, client)!!
                assertEquals(222L, entry.getLong("modified"))
                assertEquals(111L, entry.getLong("created"))
            } else {
                assertThrows(IllegalArgumentException::class.java) { client.sizedPage("/", 0, true, "created_desc", 200) }
            }
        }
    }
    @Test fun directoryFreshnessIsReturnedByBothRoutesAndNeverInferredFromRefresh() {
        for (provider in listOf(CloudDrive.OPEN115, CloudDrive.WEBDAV)) {
            var marker: Any? = true
            val client = OpenListBackend.Client(mount, provider) { _, _, _ ->
                val data = JSONObject().put("content", JSONArray()).put("total", 0).put("next_offset", -1)
                if (provider == CloudDrive.OPEN115) data.put("paging", JSONObject().put("cache_hit", marker))
                else data.put("cache_hit", marker)
                JSONObject().put("data", data)
            }
            assertEquals(ListingFreshness.CACHED, client.page("/", 0, true).freshness)
            marker = false
            assertEquals(ListingFreshness.FRESH, client.page("/", 0, false).freshness)
            marker = null
            assertEquals(ListingFreshness.UNKNOWN, client.page("/", 0, true).freshness)
            marker = "false"
            assertEquals(ListingFreshness.UNKNOWN, client.page("/", 0, true).freshness)
        }
    }
    @Test fun known115FolderIdReachesFirstPageNextPageSortAndRefreshWithoutStat() {
        val calls = ArrayList<Pair<Int, Boolean>>()
        val client = OpenListBackend.Client(mount, CloudDrive.OPEN115, "9007199254740993") { _, route, body ->
            assertEquals("/list115", route)
            assertEquals("9007199254740993", body!!.getString("folder_id"))
            assertEquals("/电影/3D/合集", body.getString("path"))
            calls.add(body.getInt("offset") to body.getBoolean("refresh"))
            JSONObject().put("data", JSONObject().put("total", 8000).put("content", JSONArray().put(JSONObject()
                .put("id", "1").put("name", "movie.mp4").put("is_dir", false).put("size", 12))))
        }
        for (order in CloudSortedPages.ORDERS + "source") {
            client.orderedPage("/电影/3D/合集", 0, false, order)
            client.orderedPage("/电影/3D/合集", 48, false, order)
            client.orderedPage("/电影/3D/合集", 0, true, order)
        }
        assertEquals(21, calls.size)
        assertEquals(listOf(0 to false, 48 to false, 0 to true), calls.take(3))
    }
    @Test fun everyOtherProviderAdapterSupportsNativeOrderAndCursors() {
        for (provider in listOf(CloudDrive.BAIDU, CloudDrive.ALIYUN, CloudDrive.QUARK, CloudDrive.ONEDRIVE, CloudDrive.WEBDAV)) {
            for (order in CloudSortedPages.ORDERS + "source") {
                if (provider == CloudDrive.QUARK && order.startsWith("size_")) continue
                val calls = ArrayList<Int>()
                val client = OpenListBackend.Client(mount, provider, "folder-id") { _, route, body ->
                    assertEquals("/directory", route)
                    assertEquals(mount, body!!.getString("mount"))
                    assertEquals("/Movies", body.getString("path"))
                    assertEquals("folder-id", body.getString("folder_id"))
                    assertEquals(order, body.getString("order"))
                    val offset = body.getInt("offset"); calls.add(offset)
                    val rows = JSONArray()
                    if (offset != 48) rows.put(JSONObject().put("id", "$offset").put("name", "movie$offset.mp4")
                        .put("is_dir", false).put("size", 90000000000L).put("modified_ms", 42))
                    JSONObject().put("data", JSONObject().put("content", rows).put("total", -1).put("next_offset", if (offset < 96) offset + 48 else -1))
                }
                val first = client.orderedPage("/Movies", 0, false, order)
                assertEquals(listOf(0), calls)
                assertEquals(-1, first.total)
                assertEquals("0", first.files.single().objectId)
                assertEquals(48, first.nextOffset)
                assertEquals(96, client.orderedPage("/Movies", 48, false, order).nextOffset)
                assertEquals(-1, client.orderedPage("/Movies", 96, false, order).nextOffset)
                assertEquals(listOf(0, 48, 96), calls)
            }
        }
    }

    @Test fun quarkUnsupportedSizeOrderMigratesToNameWithoutLocalMetadataSort() {
        assertEquals("name_asc", CloudLibrary.effectiveOrder(CloudDrive.QUARK, "size_desc"))
        assertEquals("modified_desc", CloudLibrary.effectiveOrder(CloudDrive.QUARK, "modified_desc"))
        val orders = CloudLibrary.sortOrders(CloudDrive.QUARK)
        assertEquals(5, orders.length())
        assertFalse(orders.toString().contains("size_"))
        assertEquals(7, CloudLibrary.sortOrders(CloudDrive.ONEDRIVE).length())
    }
    private fun client(names: List<String>, ids: List<String> = names.indices.map { "${9007199254740993L + it}" }): CloudClient = OpenListBackend.Client(mount, CloudDrive.OPEN115) { method, route, body ->
        assertEquals("POST", method)
        assertEquals(mount, body!!.getString("mount"))
        fun item(i: Int) = JSONObject().put("name", names[i]).put("id", ids[i]).put("is_dir", false)
            .put("size", 12).put("modified_ms", 10).put("can_delete", true)
        if (route == "/stat115") {
            val matches = names.indices.filter { names[it] == body.getString("path").substringAfterLast('/') }
            if (matches.size > 1) throw CloudFailure("cloud_file_ambiguous")
            if (matches.isEmpty()) throw CloudFailure("cloud_file_missing")
            JSONObject().put("code", 200).put("stream", "http://127.0.0.1:1234/capability-115/lease/file").put("data", item(matches.single()))
        } else {
            assertEquals("/list115", route)
            val offset = body.getInt("offset")
            val items = JSONArray()
            for (i in offset until minOf(offset + CloudDrive.PAGE_SIZE, names.size)) items.put(item(i))
            JSONObject().put("code", 200).put("data", JSONObject().put("total", names.size).put("content", items))
        }
    }

    @Test fun similarNamesAndBothParenthesisWidthsSurviveListingSortingAndUris() {
        val names = listOf("test.mp4", "test(2).mp4", "test（2）.mp4", "test (2).mp4", "test[2].mp4", "test.srt", "港／台＼版.mp4", "q.mp4")
        val client = client(names)
        assertEquals(names, client.list("/").map { it.name })
        for (order in CloudSortedPages.ORDERS + "source") {
            val files = CloudSortedPages().page(client, "/", 0, false, order).files
            assertEquals(names.filter { it != "test.srt" }.toSet(), files.filter { MediaKinds.supported(it.name) }.map { it.name }.toSet())
            for (file in files) {
                val path = mount + file.id
                assertEquals(path, CloudPaths.path(CloudPaths.uri(path)))
                assertEquals(file.objectId, client.find(file.id).objectId)
            }
        }
    }

    @Test fun exactDuplicateNamesDoNotHideOtherFilesButCannotResolveAnAmbiguousPath() {
        val client = client(listOf("test.mp4", "test.mp4", "test(2).mp4", "q.mp4"))
        assertEquals(4, client.page("/").files.size)
        val files = CloudSortedPages().page(client, "/", 0, false, "name_asc").files
        assertEquals(4, files.size)
        assertEquals(4, files.map { it.objectId }.toSet().size)
        assertEquals("q.mp4", client.find("/q.mp4").name)
        assertEquals("cloud_file_ambiguous", assertThrows(CloudFailure::class.java) { client.find("/test.mp4") }.reason)
        assertThrows(CloudFailure::class.java) { client.resolve(files.first { it.name == "test.mp4" }) }
    }

    @Test fun duplicateNamesAcrossRequestedPagesRemainVisibleAndRejectAmbiguousPlayback() {
        val names = (0 until 55).map { if (it == 0 || it == 54) "test.mp4" else "test($it).mp4" }
        val client = client(names)
        assertEquals(names, client.list("/").map { it.name })
        val pages = CloudSortedPages()
        val first = pages.page(client, "/", 0, false, "name_asc")
        val second = pages.page(client, "/", 48, false, "name_asc")
        assertEquals(55, first.total)
        assertEquals(55, (first.files + second.files).map { it.objectId }.toSet().size)
        assertThrows(CloudFailure::class.java) { client.find("/test.mp4") }
    }

    /** A drive without 115's object routes: the generic /directory pages (Quark). */
    private fun drive(names: List<String>, ids: List<String>, provider: String = "quark_open"): CloudClient = OpenListBackend.Client(mount, provider) { _, route, body ->
        assertEquals("/directory", route)
        val offset = body!!.getInt("offset")
        val size = body.getInt("page_size")
        val items = JSONArray()
        for (i in offset until minOf(offset + size, names.size)) items.put(JSONObject().put("name", names[i]).put("is_dir", false)
            .put("size", 12).put("modified_ms", 10).also { if (ids[i] != "-") it.put("id", ids[i]) })
        JSONObject().put("code", 200).put("data", JSONObject().put("total", -1).put("content", items)
            .put("next_offset", if (offset + size < names.size) offset + size else -1))
    }

    @Test fun sameNamedObjectsOnOtherDrivesStayVisibleAndOnlyARepeatedRowIsRejected() {
        val twins = drive(listOf("film.mp4", "film.mp4", "other.mp4"), listOf("a", "b", "c"))
        assertEquals(listOf("a", "b", "c"), twins.page("/").files.map { it.objectId })
        assertEquals(3, twins.list("/").size)
        assertEquals("other.mp4", twins.find("/other.mp4").name)
        assertEquals("cloud_file_ambiguous", assertThrows(CloudFailure::class.java) { twins.find("/film.mp4") }.reason)
        val repeated = assertThrows(CloudFailure::class.java) { drive(listOf("film.mp4", "film.mp4"), listOf("a", "a")).page("/") }
        assertEquals("directory.page: provider repeated a row", repeated.detail)
    }

    /** the row that was pressed decides, where the file is then opened by its ID. A drive whose stream
     * is addressed by the name alone would hand out the first of the two, so there it stays ambiguous. */
    @Test fun thePressedRowDecidesBetweenTwoFilesWithOneNameWhereTheyOpenById() {
        fun row(id: String, path: String = "/film.mp4") = CloudFile("film.mp4", false, 12, path, objectId = id)
        fun twins(provider: String) = drive(listOf("film.mp4", "film.mp4", "other.mp4"), listOf("a", "b", "c"), provider)
        fun refused(provider: String, chosen: CloudFile?) = assertThrows(CloudFailure::class.java) { twins(provider).findForPlayback("/film.mp4", chosen) }.reason
        for (provider in listOf(CloudDrive.THUNDER, CloudDrive.GUANGYA, CloudDrive.PIKPAK)) {
            for (id in listOf("a", "b")) assertEquals(id, twins(provider).findForPlayback("/film.mp4", row(id)).objectId)
            for (chosen in listOf(null, row("gone"), row("b", "/elsewhere/film.mp4"))) assertEquals("cloud_file_ambiguous", refused(provider, chosen))
            assertEquals("c", twins(provider).findForPlayback("/other.mp4", row("a", "/other.mp4")).objectId)
        }
        assertEquals("cloud_file_ambiguous", refused("quark_open", row("b")))
    }

    @Test fun repeatedPathOnlyNamesCannotSelectAnArbitraryFileOrHideTheirSiblings() {
        for (ids in listOf(listOf("-", "-"), listOf("", ""), listOf("", "-", ""))) {
            val client = drive(List(ids.size) { "film.mp4" } + "other_1.mp4", ids + "")
            val page = client.page("/")
            assertEquals(ids.size + 1, page.rawCount)
            assertEquals(page.rawCount, page.rawIds.toSet().size)
            assertEquals("other_1.mp4", page.files.single().name)
            assertEquals("other_1.mp4", client.find("/other_1.mp4").name)
            assertThrows(CloudFailure::class.java) { client.find("/film.mp4") }
        }
    }

    @Test fun repeatedObjectIdsStillRejectInvalidProviderPages() {
        val repeated = client(listOf("test.mp4", "test(2).mp4"), listOf("1", "1"))
        assertThrows(CloudFailure::class.java) { repeated.page("/") }
        val names = (0 until 55).map { "test($it).mp4" }
        val ids = names.indices.map { if (it == 54) "1" else "${it + 1}" }
        assertThrows(CloudFailure::class.java) { client(names, ids).list("/") }
        assertEquals(48, client(names, ids).page("/").files.size) // The raw adapter remains lazy.
        assertEquals(48, CloudSortedPages().page(client(names, ids), "/", 0, false, "name_asc").files.size) // API paging does not fetch an unseen page to validate the whole directory.
    }

    @Test fun ambiguousSidecarPathsAreRejectedBeforePublishingAnyStream() {
        val client = client(listOf("movie.mp4", "movie.srt", "movie.srt", "movie.si.mix.m4a", "movie.si.mix.m4a"))
        var published = 0
        assertTrue(SidecarSubtitles.forCloud("/movie.mp4", client.page("/").files) { published++; "unexpected" }.isEmpty())
        assertTrue(SidecarAudio.forCloud("/movie.mp4", client.page("/").files) { published++; "unexpected" }.isEmpty())
        assertEquals(0, published)
        assertEquals("movie.mp4", client.find("/movie.mp4").name)
    }

    @Test fun largeFolderAdapterRequestsOnlyTheRequestedProviderPage() {
        for (total in listOf(8000, 50000)) for (order in CloudSortedPages.ORDERS + "source") {
            val offsets = ArrayList<Int>()
            val client = OpenListBackend.Client(mount, CloudDrive.OPEN115) { _, route, body ->
                assertEquals("/list115", route)
                assertEquals("/3D大片合集原盘", body!!.getString("path"))
                assertEquals(order, body.getString("order"))
                offsets.add(body.getInt("offset"))
                val rows = JSONArray()
                repeat(48) { rows.put(JSONObject().put("id", "${offsets.last() + it + 1}")
                    .put("name", "3D${offsets.last() + it}.mp4").put("is_dir", false).put("size", 90000000000L)) }
                JSONObject().put("data", JSONObject().put("content", rows).put("total", total))
            }
            assertEquals(total, client.orderedPage("/3D大片合集原盘", 0, false, order).total)
            assertEquals(listOf(0), offsets)
            assertEquals(48, client.orderedPage("/3D大片合集原盘", 48, false, order).files.size)
            assertEquals(listOf(0, 48), offsets)
        }
    }

    @Test fun shortProviderPageAndUnavailableNamesAdvanceByRawRowsWithoutFailingTheFolder() {
        val offsets = ArrayList<Int>()
        val client = OpenListBackend.Client(mount, CloudDrive.OPEN115) { _, _, body ->
            val offset = body!!.getInt("offset"); offsets.add(offset)
            val names = if (offset == 0) listOf("bad/name.mp4", "good.mp4") else listOf("last.mp4")
            val rows = JSONArray()
            names.forEachIndexed { i, name -> rows.put(JSONObject().put("id", "${offset+i+1}")
                .put("name", name).put("is_dir", false).put("size", 12)) }
            JSONObject().put("data", JSONObject().put("content", rows).put("total", 3))
        }
        val first = client.orderedPage("/", 0, false, "name_asc")
        assertEquals(listOf("good.mp4"), first.files.map { it.name })
        assertEquals(2, first.nextOffset)
        assertEquals(-1, client.orderedPage("/", 2, false, "name_asc").nextOffset)
        assertEquals(listOf(0, 2), offsets)
        for (name in listOf("", ".", "..", "bad/name.mp4", "bad\\name.mp4", "bad\u0000name.mp4"))
            assertFalse(CloudPaths.validName(name))
    }
}
