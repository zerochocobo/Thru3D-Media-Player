package org.vrpassthroughplayer.plugin

import java.net.URI
import java.util.concurrent.CopyOnWriteArrayList
import org.junit.Assert.*
import org.junit.Test
import org.vrpassthroughplayer.plugin.MediaServerClientTest.Fixture
import org.vrpassthroughplayer.plugin.MediaServerClientTest.Reply

class WebVideoProxyTest {
    @Test fun extractorUsesBrowserRouteEvenIfTheChildInheritedDifferentLowercaseVariables() {
        val env = mutableMapOf("HOME" to "/home", "http_proxy" to "old", "HTTPS_PROXY" to "old",
            "no_proxy" to "*", "ALL_PROXY" to "old")
        val original = env.toMap()
        WebVideoResolver.extractorProxy(env, ProxyPolicy.DEFAULT)
        assertEquals(original, env)
        val policy = ProxyPolicy.create("127.0.0.1", 7890, bypassHosts = "direct.test")
        WebVideoResolver.extractorProxy(env, policy)
        assertEquals(mapOf("HOME" to "/home", "HTTP_PROXY" to policy.url, "HTTPS_PROXY" to policy.url,
            "NO_PROXY" to policy.pythonBypass, "THRU3D_PROXY_BYPASS" to policy.geckoBypass), env)
    }

    private fun Fixture.policy() = ProxyPolicy.create("127.0.0.1", URI(url).port)
    private fun read(local: String): ByteArray {
        assertEquals("127.0.0.1", URI(local).host)
        val c = ProxyPolicy.DEFAULT.openConnection(URI(local).toURL())
        return try { c.inputStream.use { it.readBytes() } } finally { c.disconnect() }
    }
    private fun video(url: String, transport: String) = WebVideoTrack(
        "video", URI(url), emptyMap(), "mp4", "avc1", if (transport == "file") "" else "mp4a",
        1280, 720, 25.0, transport = transport)

    @Test fun videoAndAudioRangeProbesAndSubsequentReadsTakeTheSameBrowserRoute() {
        val log = CopyOnWriteArrayList<String>()
        Fixture { request, headers, _ ->
            val path = request.split(' ')[1]
            val bytes = if (path.endsWith("m4a")) "audio" else "video"
            val range = headers.getValue("range")
            log.add("$path $range")
            val end = if (range == "bytes=0-0") 0 else 4
            Reply(206, "Content-Range: bytes 0-$end/5\r\n", bytes.take(end + 1).toByteArray())
        }.use { proxy -> LocalStreamServer().use { server ->
            WebVideoStreams({ server }, { true }).use { streams ->
                val page = WebVideoPage("web", "1", "https://example.invalid/video")
                val video = video("http://cdn.invalid/video.mp4", "file")
                val audio = WebVideoTrack("audio", URI("http://sound.invalid/a.m4a"), emptyMap(),
                    "m4a", "", "mp4a", 0, 0, 0.0)
                val local = streams.prepare(WebVideoDescriptor(page, "test", video, audio, 1.0), proxy.policy())
                assertEquals("video", read(local).decodeToString())
                assertEquals("audio", read(streams.audio(page.url).single().location).decodeToString())
                assertEquals(listOf("${audio.url} bytes=0-0", "${video.url} bytes=0-0",
                    "${video.url} bytes=0-4", "${audio.url} bytes=0-4"), log)
            }
        } }
    }

    @Test fun playlistsAndSegmentsUseTheBrowserRouteForVodAndLive() {
        val log = CopyOnWriteArrayList<String>()
        val segment = ByteArray(188 * 3).apply { for (i in indices step 188) this[i] = 0x47 }
        Fixture { request, _, _ ->
            val path = request.split(' ')[1]
            log.add(path)
            if (path.endsWith(".m3u8")) {
                val name = if ("live" in path) "live" else "vod"
                val text = "#EXTM3U\n#EXT-X-TARGETDURATION:2\n#EXT-X-MEDIA-SEQUENCE:1\n" +
                    "#EXTINF:2,\n$name-1.ts\n#EXTINF:2,\n$name-2.ts\n" + if (name == "vod") "#EXT-X-ENDLIST\n" else ""
                Reply(body = text.toByteArray())
            } else Reply(body = segment)
        }.use { proxy -> LocalStreamServer().use { server ->
            WebVideoStreams({ server }, { true }).use { streams ->
                for ((name, site, transport) in listOf(Triple("vod", "web", "hls"),
                        Triple("live", "tencent_sports_live", "live_hls"))) {
                    val page = WebVideoPage(site, "1", "https://example.invalid/$name")
                    val track = video("http://cdn.invalid/$name.m3u8", transport)
                    val local = streams.prepare(WebVideoDescriptor(page, "test", track, null, 0.0), proxy.policy())
                    val uri = read(local).decodeToString().lines().first { it.startsWith("http") }
                    assertArrayEquals(segment, read(uri))
                }
                assertEquals(listOf("http://cdn.invalid/vod.m3u8", "http://cdn.invalid/vod-1.ts",
                    "http://cdn.invalid/live.m3u8", "http://cdn.invalid/live-1.ts"), log)
            }
        } }
    }
}
