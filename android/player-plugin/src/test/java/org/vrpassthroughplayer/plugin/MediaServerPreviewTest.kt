package org.vrpassthroughplayer.plugin

import java.net.URI
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.Base64
import java.util.concurrent.CopyOnWriteArrayList
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.*
import org.junit.Before
import org.junit.Test

class MediaServerPreviewTest {
    private val crop = MediaServerPreview.crop
    @Before fun reset() { MediaServerPreview.clear() }
    @After fun restore() { MediaServerPreview.crop = crop; MediaServerPreview.clear() }

    /** A BIF file whose frame n is the bytes "frame-n", ten seconds apart. */
    private fun bif(frames: Int, interval: Int = 10000): ByteArray {
        val bodies = (0 until frames).map { "frame-$it".toByteArray() }
        val start = 64 + (frames + 1) * 8
        val buffer = ByteBuffer.allocate(start + bodies.sumOf { it.size }).order(ByteOrder.LITTLE_ENDIAN)
        buffer.put(byteArrayOf(0x89.toByte(), 0x42, 0x49, 0x46, 0x0d, 0x0a, 0x1a, 0x0a)).putInt(0).putInt(frames).putInt(interval)
        buffer.position(64)
        var offset = start
        bodies.forEachIndexed { index, body -> buffer.putInt(index).putInt(offset); offset += body.size }
        buffer.putInt(-1).putInt(offset)
        bodies.forEach { buffer.put(it) }
        return buffer.array()
    }
    private fun ranged(file: ByteArray, headers: Map<String, String>, honour: Boolean = true): MediaServerClientTest.Reply {
        val range = headers["range"]?.removePrefix("bytes=")?.split('-')
        if (range == null || !honour) return MediaServerClientTest.Reply(body = file)
        val from = range[0].toInt(); val to = minOf(range[1].toInt(), file.size - 1)
        return MediaServerClientTest.Reply(206, "Content-Range: bytes $from-$to/${file.size}\r\n", file.copyOfRange(from, to + 1))
    }
    private fun still(result: JSONObject) = String(Base64.getDecoder().decode(result.getString("image")))
    private fun ask(client: EmbyClient, position: Long, source: String = "") =
        client.preview(JSONObject().put("scene_id", "42").put("source_id", source).put("position_ms", position))

    @Test fun bifIndexIsReadOnceAndEachStillIsOneRangedRead() {
        val file = bif(30); val requests = CopyOnWriteArrayList<String>()
        MediaServerClientTest.Fixture { request, headers, _ -> requests.add(request.split(' ')[1] + " " + headers["range"]); ranged(file, headers) }.use { fixture ->
            val account = MediaServerAccount("test", "Test", fixture.url, "fake", "emby", "user1")
            MediaServerHttp(account).use { http ->
                val client = EmbyClient(account, http)
                val first = ask(client, 125000)
                assertTrue(first.getBoolean("available"))
                assertEquals("frame-12", still(first))
                assertEquals("12/30/120000/130000", "${first.getInt("index")}/${first.getInt("count")}/${first.getLong("start_ms")}/${first.getLong("end_ms")}")
                assertEquals(3, requests.size)
                assertTrue(requests.all { it.startsWith("/Videos/42/index.bif?Width=320 bytes=") })
                assertEquals("frame-0", still(ask(client, 0)))
                val last = ask(client, 99999999)
                assertEquals("frame-29", still(last))
                // The last still's span stays a number every JSON reader holds exactly.
                assertEquals(290000L + 86400000L, last.getLong("end_ms"))
                assertEquals(5, requests.size)
                requests.clear()
                assertEquals("frame-3", still(ask(client, 30000, "mediasource_77")))
                assertTrue(requests.all { it.startsWith("/Videos/77/index.bif") })
                assertFalse(ask(client, 0, "some-other-source").getBoolean("available"))
            }
        }
    }

    @Test fun videosWithoutStillsAnswerUnavailableAndAreNotAskedAgain() {
        for (reply in listOf(MediaServerClientTest.Reply(body = bif(0)), MediaServerClientTest.Reply(404, body = ByteArray(0)),
                MediaServerClientTest.Reply(body = "<html>".toByteArray()))) {
            MediaServerPreview.clear()
            val requests = CopyOnWriteArrayList<String>()
            MediaServerClientTest.Fixture { request, _, _ -> requests.add(request); reply }.use { fixture ->
                val account = MediaServerAccount("test", "Test", fixture.url, "fake", "emby", "user1")
                MediaServerHttp(account).use { http ->
                    val client = EmbyClient(account, http)
                    assertFalse(ask(client, 5000).getBoolean("available"))
                    assertFalse(ask(client, 9000).getBoolean("available"))
                    assertEquals(1, requests.size)
                }
            }
        }
    }

    @Test fun aServerThatIgnoresRangesNeverDownloadsTheWholeFilePerStill() {
        val file = bif(30)
        MediaServerClientTest.Fixture { _, headers, _ -> ranged(file, headers, honour = false) }.use { fixture ->
            val account = MediaServerAccount("test", "Test", fixture.url, "fake", "emby", "user1")
            MediaServerHttp(account).use { http -> assertFalse(ask(EmbyClient(account, http), 5000).getBoolean("available")) }
        }
    }

    @Test fun signInFailuresAreReportedAndNotRememberedAsNoStills() {
        var status = 401
        val file = bif(3)
        MediaServerClientTest.Fixture { _, headers, _ -> if (status == 401) MediaServerClientTest.Reply(401, body = ByteArray(0)) else ranged(file, headers) }.use { fixture ->
            val account = MediaServerAccount("test", "Test", fixture.url, "fake", "emby", "user1")
            MediaServerHttp(account).use { http ->
                val client = EmbyClient(account, http)
                assertEquals("Server authentication required", assertThrows(MediaServerFailure::class.java) { ask(client, 0) }.code)
                status = 200
                assertEquals("frame-1", still(ask(client, 15000)))
            }
        }
    }

    @Test fun damagedIndexesAreRejected() {
        assertNull(MediaServerPreview.bifHeader(ByteArray(64)))
        val file = bif(4)
        val (count, interval) = MediaServerPreview.bifHeader(file.copyOf(64))!!
        assertEquals(4 to 10000L, count to interval)
        val index = file.copyOfRange(64, 64 + 40)
        assertNotNull(MediaServerPreview.bifIndex(index, count, interval))
        assertNull(MediaServerPreview.bifIndex(index.copyOf(32), count, interval))
        // An offset that runs backwards would make a still of negative size.
        ByteBuffer.wrap(index).order(ByteOrder.LITTLE_ENDIAN).putInt(20, 70)
        assertNull(MediaServerPreview.bifIndex(index, count, interval))
    }

    @Test fun jellyfinStillsAreCutOutOfTheirSheetAndTheSheetIsFetchedOnce() {
        val requests = CopyOnWriteArrayList<String>()
        MediaServerPreview.crop = { sheet, x, y, width, height -> "${String(sheet)}@$x,$y,$width,$height".toByteArray() }
        MediaServerClientTest.Fixture { request, _, _ ->
            val target = URI(request.split(' ')[1]); requests.add(target.path + "?" + target.rawQuery)
            if (target.path.contains("/Trickplay/")) MediaServerClientTest.Reply(body = ("sheet" + target.path.substringAfterLast('/')).toByteArray())
            else MediaServerClientTest.Reply(body = """{"Id":"42","Trickplay":{"src1":{"160":{"Width":160,"Height":90,"TileWidth":10,"TileHeight":10,"ThumbnailCount":250,"Interval":10000},
                "320":{"Width":320,"Height":180,"TileWidth":10,"TileHeight":10,"ThumbnailCount":250,"Interval":10000}}}}""".toByteArray())
        }.use { fixture ->
            val account = MediaServerAccount("test", "Test", fixture.url, "fake", "jellyfin", "user1")
            MediaServerHttp(account).use { http ->
                val client = EmbyClient(account, http)
                val first = ask(client, 1234000)
                // Still 123 sits on the second sheet, third row, fourth column.
                assertEquals("sheet1.jpg@960,360,320,180", still(first))
                assertEquals("123/250/1230000/1240000", "${first.getInt("index")}/${first.getInt("count")}/${first.getLong("start_ms")}/${first.getLong("end_ms")}")
                assertEquals("sheet1.jpg@1280,360,320,180", still(ask(client, 1240000)))
                assertEquals(2, requests.size)
                assertTrue(requests[0].startsWith("/Users/user1/Items/42?") && requests[0].contains("Fields=Trickplay"))
                assertEquals("/Videos/42/Trickplay/320/1.jpg?MediaSourceId=src1", requests[1])
                assertEquals("sheet2.jpg@2880,720,320,180", still(ask(client, 99999999)))
                assertFalse(ask(client, 0, "another-source").getBoolean("available"))
            }
        }
    }

    @Test fun jellyfinVideosWithoutTrickplayAndOtherServersHaveNoStills() {
        MediaServerClientTest.Fixture { _, _, _ -> MediaServerClientTest.Reply(body = """{"Id":"42"}""".toByteArray()) }.use { fixture ->
            for (provider in listOf("jellyfin", "fnos")) {
                val account = MediaServerAccount("test-$provider", "Test", fixture.url, "fake", provider, "user1")
                MediaServerHttp(account).use { http -> assertFalse(ask(EmbyClient(account, http), 5000).getBoolean("available")) }
            }
        }
    }
}
