package org.vrpassthroughplayer.plugin

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.nio.file.Files

class WebBrowserSitesTest {
    private val sites = WebBrowserSites

    @Test
    fun aStoredFolderNamesTheSiteItWasVisitedUnder() {
        assertEquals("www.youtube.com", sites.host("https+++www.youtube.com"))
        assertEquals("192.168.1.5", sites.host("http+++192.168.1.5+8096"))
        assertEquals("nas", sites.host("http+++nas+5000"))
        assertEquals("bilibili.com", sites.host("https+++cdn.example.net^partitionKey=%28https%2Cbilibili.com%29"))
        assertEquals("bilibili.com", sites.host("https+++cdn.example.net^partitionKey=%28https%2Cbilibili.com%2Cf%29"))
        assertEquals("nas.local", sites.host("http+++frame.test^partitionKey=%28http%2Cnas.local%2C8080%29"))
        assertEquals("shop.test", sites.host("https+++shop.test^userContextId=2"))
        assertEquals("[::1]", sites.host("http+++[++1]+8080"))
    }

    @Test
    fun extensionsAndPrivatePagesAreNotWebsites() {
        assertNull(sites.host("moz-extension+++0e2a3f7a-0000-4000-8000-000000000000^userContextId=4294967295"))
        assertNull(sites.host("https+++www.youtube.com^privateBrowsingId=1"))
        assertNull(sites.host("chrome"))
        assertNull(sites.host("file++++sdcard+a.html"))
    }

    @Test
    fun storedBytesAddUpPerHostAcrossAreas() {
        val root = Files.createTempDirectory("sites").toFile()
        try {
            fun put(path: String, size: Int) = File(root, path).run { parentFile!!.mkdirs(); writeBytes(ByteArray(size)) }
            put("a.default/storage/default/https+++video.test/idb/1.sqlite", 100)
            put("a.default/storage/default/https+++video.test/ls/data.sqlite", 20)
            put("a.default/storage/temporary/https+++video.test/cache/x", 5)
            put("a.default/storage/default/moz-extension+++1/idb/x", 900)
            put("a.default/storage/default/https+++other.test/.metadata-v2", 3)
            val found = sites.stored(root)
            assertEquals(mapOf("video.test" to 125L, "other.test" to 3L),
                (0 until found.length()).associate { found.getJSONObject(it).getString("host") to found.getJSONObject(it).getLong("bytes") })
            assertEquals(0, sites.stored(File(root, "missing")).length())
        } finally { root.deleteRecursively() }
    }

    @Test
    fun visitedSitesComeFirstAndTheRestByName() {
        val all = JSONArray()
        for (name in listOf("tracker.test", "ads.test", "bilibili.com", "youtube.com", "")) all.put(JSONObject().put("site", name).put("cookies", 2).put("bytes", 10))
        val listed = sites.ordered(all, listOf("https://www.youtube.com/watch?v=1", "not an address", "https://bilibili.com/"))
        assertEquals(listOf("youtube.com", "bilibili.com", "ads.test", "tracker.test"), (0 until listed.length()).map { listed.getJSONObject(it).getString("site") })
        assertEquals(2, listed.getJSONObject(0).getInt("cookies"))
        val many = JSONArray().apply { repeat(500) { put(JSONObject().put("site", "s$it.test")) } }
        assertEquals(WebBrowserSites.MAX_LISTED, sites.ordered(many, emptyList()).length())
    }

    @Test
    fun aSiteCoversItsSubdomainsOnly() {
        assertTrue(sites.covers("youtube.com", "https://www.youtube.com/watch?v=1"))
        assertTrue(sites.covers("youtube.com", "https://YouTube.com/"))
        assertTrue(sites.covers("192.168.1.5", "http://192.168.1.5:8096/web"))
        assertFalse(sites.covers("youtube.com", "https://notyoutube.com/"))
        assertFalse(sites.covers("youtube.com", "about:blank"))
        assertFalse(sites.covers("", "https://youtube.com/"))
        assertTrue(sites.valid("youtube.com"))
        assertTrue(sites.valid("192.168.1.5"))
        assertFalse(sites.valid(""))
        assertFalse(sites.valid("https://youtube.com/"))
        assertFalse(sites.valid("*.com"))
    }
}
