package org.vrpassthroughplayer.plugin

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class CloudPagingOptionsTest {
    private val mount = "/12345678-1234-1234-1234-123456789abc"

    @Test fun native115DirectoryIncludesUppercaseVobFilesInVideoRows() {
        val folder = "/乐曲－MTV（卡拉OK及MV）》"
        val names = (1..34).map { "歌手&合唱.-.[第${it}首(MTV)].VOB" }
        val client = OpenListBackend.Client(mount, CloudDrive.OPEN115, "42") { method, route, body ->
            assertEquals("POST", method)
            assertEquals("/list115", route)
            assertEquals(folder, body!!.getString("path"))
            assertEquals("42", body.getString("folder_id"))
            assertTrue(body.getBoolean("refresh"))
            val items = JSONArray(names.mapIndexed { index, name ->
                JSONObject().put("id", (9007199254740993L + index).toString())
                    .put("name", name).put("size", 165_031_936).put("is_dir", false)
            })
            JSONObject().put("data", JSONObject().put("total", names.size).put("content", items))
        }

        val page = client.sizedPage(folder, 0, true, "name_asc", 200)
        assertEquals(-1, page.nextOffset)
        assertEquals(34, page.rawCount)
        val rows = page.files.mapNotNull { CloudLibrary.directoryEntry("/account$folder", it, client) }
        assertEquals(names, rows.map { it.getString("title") })
        assertEquals(names.map { "/account$folder/$it" }, rows.map { CloudPaths.path(it.getString("uri")) })
        assertTrue(rows.all { it.getString("kind") == "video" && !it.getBoolean("container") })
    }

    @Test fun groupingTravelsWithOrderAndCannotBypassProviderCapabilities() {
        for (provider in listOf(CloudDrive.OPEN115, CloudDrive.WEBDAV)) {
            var calls = 0
            val client = OpenListBackend.Client(mount, provider) { _, _, body ->
                calls++
                assertEquals("mixed_name_asc", body!!.getString("order"))
                JSONObject().put("data", JSONObject().put("total", 0).put("next_offset", -1).put("content", JSONArray()))
            }
            client.sizedPage("/", 0, false, "mixed_name_asc", 200)
            assertEquals(1, calls)
        }
        val client = OpenListBackend.Client(mount, CloudDrive.QUARK) { _, _, _ -> throw AssertionError("Unsupported grouping reached network") }
        assertThrows(IllegalArgumentException::class.java) { client.orderedPage("/", 0, false, "mixed_name_asc") }
    }

    @Test fun providerDefaultsReachNativeRequestsAndKeepRawRows() {
        for ((provider, size) in mapOf(CloudDrive.OPEN115 to 200, CloudDrive.BAIDU to 1000,
            CloudDrive.ALIYUN to 200, CloudDrive.QUARK to 100, CloudDrive.ONEDRIVE to 200, CloudDrive.WEBDAV to 200)) {
            var calls = 0
            val client = OpenListBackend.Client(mount, provider, "folder") { _, route, body ->
                calls++
                assertEquals(if (provider == CloudDrive.OPEN115) "/list115" else "/directory", route)
                assertEquals(size, body!!.getInt("page_size"))
                assertEquals(size * 527, body.getInt("offset"))
                val items = JSONArray()
                repeat(size) { i -> items.put(JSONObject().put("id", "id-$i").put("name", if (i == 0) "bad/name" else "$i.txt").put("is_dir", false)) }
                JSONObject().put("data", JSONObject().put("total", if (provider == CloudDrive.OPEN115) size * 600 else -1)
                    .put("next_offset", size * 528).put("content", items))
            }
            val page = client.sizedPage("/Movies", size * 527, false, "name_asc", 0)
            assertEquals(1, calls)
            assertEquals(size, page.pageSize)
            assertEquals(size, page.rawCount)
            assertEquals(size, page.rawIds.size)
            assertEquals(size - 1, page.files.size)
            assertEquals(size * 528, page.nextOffset)
        }
    }

    @Test fun unsupportedSizesAndMisalignedCursorsNeverReachNetwork() {
        val client = OpenListBackend.Client(mount, CloudDrive.QUARK) { _, _, _ -> error("Network must not run") }
        assertThrows(IllegalArgumentException::class.java) { client.sizedPage("/", 0, false, "name_asc", 200) }
        assertThrows(IllegalArgumentException::class.java) { client.sizedPage("/", 48, false, "name_asc", 100) }
        assertThrows(IllegalArgumentException::class.java) { client.sizedPage("/", 0, false, "name_asc", -1) }
        assertEquals(48, CloudDrive.PAGE_SIZE)
        assertFalse(CloudPaging.direct(CloudDrive.ALIYUN))
        assertTrue(CloudPaging.direct(CloudDrive.BAIDU))
    }

    @Test fun companionPagesRetainTheirLegacySizeAfterSizedBrowsing() {
        val sizes = ArrayList<Int>()
        val client = OpenListBackend.Client(mount, CloudDrive.ONEDRIVE) { _, _, body ->
            sizes.add(body!!.getInt("page_size"))
            JSONObject().put("data", JSONObject().put("total", -1).put("next_offset", -1).put("content", JSONArray()))
        }
        client.sizedPage("/", 0, false, "name_asc", 200)
        client.page("/", 0, false)
        assertEquals(listOf(200, 48), sizes)
    }

    @Test fun aListedPictureIsOnlyAFlagAndOnlyOnFiles() {
        val items = JSONArray()
        for ((name, folder, thumb) in listOf(Triple("a.mp4", false, true), Triple("b.mp4", false, false), Triple("c", true, true), Triple("d.srt", false, true)))
            items.put(JSONObject().put("id", "id-$name").put("name", name).put("size", 9).put("is_dir", folder).put("modified_ms", 5).put("thumb", thumb))
        val client = OpenListBackend.Client(mount, CloudDrive.QUARK) { _, _, _ ->
            JSONObject().put("data", JSONObject().put("total", -1).put("next_offset", -1).put("content", items))
        }
        val files = client.sizedPage("/", 0, false, "name_asc", 100).files
        assertEquals(listOf(true, false, false, true), files.map { it.thumb })
        val rows = files.mapNotNull { CloudLibrary.directoryEntry("/account", it, client) }
        assertEquals(listOf("a.mp4"), rows.filter { it.optBoolean("thumb") && it.getString("kind") == "video" }.map { it.getString("title") })
        // An address here would end up in the picture's version and in the history.
        assertTrue(rows.none { it.has("cover") || it.has("thumbnail_uri") })
        assertFalse(CloudLibrary.directoryEntry("/account", files[3], client, subtitlesOnly = true)!!.has("thumb"))
    }

    @Test fun aSmallPictureIsAskedForByIdAndItsAnswerSaysWhatWasLearned() {
        val file = CloudFile("a.mp4", false, 9, "/a.mp4", modified = 5, objectId = "id-a", thumb = true)
        fun ask(data: JSONObject): ByteArray? = OpenListBackend.Client(mount, CloudDrive.PIKPAK) { method, route, body ->
            assertEquals("POST /thumbnail", "$method $route")
            assertEquals(setOf("mount", "id", "size", "modified_ms"), body!!.keys().asSequence().toSet())
            assertEquals(listOf(mount, "id-a", 9L, 5L), listOf(body.getString("mount"), body.getString("id"), body.getLong("size"), body.getLong("modified_ms")))
            JSONObject().put("code", 200).put("data", data)
        }.thumbnail(file)
        assertArrayEquals(byteArrayOf(1, 2, 3), ask(JSONObject().put("result", "ready").put("picture", "AQID")))
        assertNull(ask(JSONObject().put("result", "none")))
        for (result in listOf("expired", "limited", "failed"))
            assertEquals(result, assertThrows(CloudThumbnailFailure::class.java) { ask(JSONObject().put("result", result)) }.result)
    }
}
