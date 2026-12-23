package org.vrpassthroughplayer.plugin

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import java.net.HttpURLConnection
import java.net.URI
import java.util.concurrent.ConcurrentLinkedQueue
import org.vrpassthroughplayer.plugin.MediaServerClientTest.Fixture
import org.vrpassthroughplayer.plugin.MediaServerClientTest.Reply

/** The other lens of an Insta360 recording on a media server: an item of its own, or a version of the same one. */
class EmbyInsvBesideTest {
    private val front = "VID_20010101_120000_00_008.mp4"
    private val back = "VID_20010101_120000_10_008.mp4"
    private val films = mapOf("1" to ByteArray(4096) { 1 }, "2" to ByteArray(3000) { 2 })
    private fun source(id: String, name: String) = JSONObject().put("Id", "s$id").put("Path", "/films/$name")
    private fun json(value: JSONObject) = Reply(body = value.toString().toByteArray())
    private fun read(url: String, length: Int): ByteArray {
        val connection = URI(url).toURL().openConnection() as HttpURLConnection
        try { connection.setRequestProperty("Range", "bytes=0-${length - 1}"); return connection.inputStream.use { it.readBytes() } }
        finally { connection.disconnect() }
    }
    private fun serve(versions: Boolean, requests: ConcurrentLinkedQueue<String>, use: (MediaServerLibrary) -> Unit) {
        Fixture { request, headers, _ ->
            val target = URI(request.split(' ')[1])
            requests.add(target.path + "?" + target.query.orEmpty())
            val sources = if (versions) listOf(source("1", front), source("2", back)) else null
            when (target.path) {
                "/Items/1/PlaybackInfo" -> json(JSONObject().put("MediaSources", JSONArray(sources ?: listOf(source("1", front)))))
                "/Items/2/PlaybackInfo" -> json(JSONObject().put("MediaSources", JSONArray(listOf(source("2", back)))))
                "/Users/user1/Items/1" -> json(JSONObject().put("Id", "1").put("ParentId", "77").put("Path", "/films/$front")
                    .put("MediaSources", JSONArray(sources ?: listOf(source("1", front)))))
                "/Users/user1/Items" -> json(JSONObject().put("Items", JSONArray(listOf(
                    JSONObject().put("Id", "9").put("IsFolder", true).put("Path", "/films/$back"),
                    JSONObject().put("Id", "1").put("Path", "/films/$front"), JSONObject().put("Id", "2").put("Path", "/films/$back")))))
                "/Videos/1/stream", "/Videos/2/stream" -> {
                    val bytes = films.getValue(Regex("MediaSourceId=s(\\d)").find(target.query)!!.groupValues[1])
                    val range = LocalStreamServer.parseRange(headers["range"], bytes.size.toLong())!!
                    Reply(206, "Content-Type: video/mp4\r\nContent-Range: bytes ${range.first}-${range.second}/${bytes.size}\r\n",
                        bytes.copyOfRange(range.first.toInt(), range.second.toInt() + 1))
                }
                else -> Reply(404, "", byteArrayOf())
            }
        }.use { server -> LocalStreamServer().use { local ->
            val account = MediaServerAccount("fixture", "Test", server.url, "private-server-token", "emby", "user1")
            val library = MediaServerLibrary({ null }, { local }, { 1 }, emit = { _, _ -> }, getAccount = { account })
            try { use(library) } finally { library.close() }
        } }
    }
    @Test fun theOtherLensIsFoundInTheSameFolder() {
        val requests = ConcurrentLinkedQueue<String>()
        serve(false, requests) { library ->
            val uri = MediaLibraryUri.scene("fixture", "1")
            assertNull("Nothing is open yet", library.insvFolder(uri))
            val film = library.playable(uri)
            val folder = library.insvFolder(uri)!!
            assertEquals(front, folder.name)
            assertTrue("A server's folder is not listed", folder.names.isEmpty())
            val other = folder.open(InsvPreflight.otherLens(folder.name)!!)!!
            assertArrayEquals(films.getValue("1").copyOf(16), read(film, 16)); assertArrayEquals(films.getValue("2").copyOf(16), read(other.location, 16))
            assertTrue(requests.any { it.startsWith("/Users/user1/Items?") && "ParentId=77" in it && "Recursive=false" in it })
            assertNull(folder.open("VID_20010101_120000_10_009.mp4"))
        }
    }
    @Test fun twoVersionsOfOneItemAreTheTwoLenses() {
        val requests = ConcurrentLinkedQueue<String>()
        serve(true, requests) { library ->
            val uri = MediaLibraryUri.scene("fixture", "1")
            library.playable(uri)
            val other = library.insvFolder(uri)!!.open(back)!!
            assertArrayEquals(films.getValue("2").copyOf(16), read(other.location, 16))
            assertFalse("No folder query", requests.any { it.startsWith("/Users/user1/Items?") })
        }
    }
    /** Against a real server when EMBY_INSV_PROBE names it: url|token|user id|item id. */
    @Test fun aRealServerKeepsTheOtherLensBeside() {
        val probe = System.getenv("EMBY_INSV_PROBE")?.split('|')
        org.junit.Assume.assumeTrue(probe?.size == 4)
        val (url, token, user, id) = probe!!
        LocalStreamServer().use { local ->
            val account = MediaServerAccount("fixture", "Test", url, token, "emby", user)
            val library = MediaServerLibrary({ null }, { local }, { 1 }, emit = { _, _ -> }, getAccount = { account })
            try {
                val uri = MediaLibraryUri.scene("fixture", id)
                val film = library.playable(uri); val folder = library.insvFolder(uri)!!
                assertEquals(front, folder.name)
                val other = folder.open(back)!!
                fun size(address: String) = (URI(address).toURL().openConnection() as HttpURLConnection).let {
                    it.setRequestProperty("Range", "bytes=0-15"); it.inputStream.use { body -> assertEquals(16, body.readBytes().size) }
                    it.getHeaderField("Content-Range").substringAfter('/').toLong()
                }
                assertEquals(359791698L, size(film)); assertEquals(356515840L, size(other.location))
            } finally { library.close() }
        }
    }
}
