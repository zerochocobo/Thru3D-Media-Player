package org.vrpassthroughplayer.plugin

import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Assume.assumeTrue
import org.junit.Test
import java.net.URI
import java.nio.file.Files
import java.nio.file.Path
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.TimeUnit

class WebVideoServerSubtitlesTest {
    @Test fun browserHandoffLoadsOnlyTheSelectedVersionsExternalAss() {
        val subtitle = "1\n00:00:01,000 --> 00:00:04,000\nSelected version ASS\n".toByteArray()
        for (provider in listOf("emby", "jellyfin")) {
            val product = if (provider == "emby") "Emby Server" else "Jellyfin Server"
            val requests = CopyOnWriteArrayList<String>()
            val tokens = CopyOnWriteArrayList<String>()
            MediaServerClientTest.Fixture { request, headers, _ ->
                val uri = URI(request.split(' ')[1])
                requests.add(uri.toString())
                val authorization = if (provider == "emby") headers["x-emby-token"].orEmpty()
                    else headers["authorization"].orEmpty().substringAfter("Token=\"", "").substringBefore('"')
                if (authorization.isNotEmpty()) tokens.add(authorization)
                when (uri.path) {
                    "/server/System/Info/Public" -> MediaServerClientTest.Reply(body = """{"ProductName":"$product"}""".toByteArray())
                    "/server/Videos/film/stream", "/server/Videos/film/original.mkv" ->
                        MediaServerClientTest.Reply(206, "Content-Range: bytes 0-0/256\r\n", byteArrayOf(0))
                    "/server/Items/film/PlaybackInfo" -> MediaServerClientTest.Reply(body = """{"MediaSources":[
                        {"Id":"first-version","MediaStreams":[{"Type":"Subtitle","Index":1,"IsExternal":true,"Codec":"ass"}]},
                        {"Id":"web-version","MediaStreams":[
                            {"Type":"Subtitle","Index":3,"IsExternal":true,"Codec":"ass","DisplayTitle":"Signs · ASS","Language":"eng"},
                            {"Type":"Subtitle","Index":4,"IsExternal":false,"Codec":"ass"},
                            {"Type":"Subtitle","Index":5,"IsExternal":true,"Codec":"pgs"}]}]}""".toByteArray())
                    "/server/Videos/film/web-version/Subtitles/3/Stream.srt" ->
                        MediaServerClientTest.Reply(headers = "Content-Type: text/plain\r\n", body = subtitle)
                    else -> MediaServerClientTest.Reply(404, body = byteArrayOf())
                }
            }.use { fixture ->
                LocalStreamServer().use { local -> WebVideoStreams { local }.use { streams ->
                    val frame = fixture.url + "/server/web/index.html"
                    fun open(version: String, token: String): String {
                        val path = if (provider == "emby") "original.mkv" else "master.m3u8"
                        val media = JSONObject().put("server", true).put("frame", frame).put("width", 1920).put("height", 1080)
                            .put("source", fixture.url + "/server/Videos/film/$path?MediaSourceId=$version&api_key=$token")
                        val page = requireNotNull(WebVideoBrowserCapture.serverPage(frame, media))
                        val descriptor = WebVideoFormats.select(page, requireNotNull(WebVideoBrowserCapture.formats(media))) { true }
                        assertFalse(descriptor.publicJson().toString().contains(token))
                        return streams.prepare(descriptor)
                    }
                    val video = open("web-version", "first-secret")
                    val newer = open("web-version", "newer-secret")
                    val track = streams.serverSubtitles(video)!!.single()
                    assertEquals("Signs · ASS", track.title)
                    assertEquals("eng", track.language)
                    assertFalse(track.location.contains("first-secret"))
                    assertArrayEquals(subtitle, URI(track.location).toURL().readBytes())
                    local.revoke(track.location)
                    assertEquals(listOf("first-secret", "first-secret"), tokens.toList())
                    assertEquals(1, requests.count { it == "/server/Items/film/PlaybackInfo?MediaSourceId=web-version" })
                    assertEquals(listOf("/server/Videos/film/web-version/Subtitles/3/Stream.srt"), requests.filter { "/Subtitles/" in it })
                    streams.release(video)
                    assertNull(streams.serverSubtitles(video))
                    streams.release(newer)

                    val missing = open("missing-version", "first-secret")
                    assertTrue(streams.serverSubtitles(missing)!!.isEmpty())
                    assertEquals(1, requests.count { "/Subtitles/" in it })
                } }
            }
        }
    }

    @Test fun liveServerAssCanBeSelectedAndRenderedByDesktopMpv() {
        val base = System.getenv("VRPP_WEB_ASS_SERVER").orEmpty()
        val provider = System.getenv("VRPP_WEB_ASS_PROVIDER").orEmpty()
        val mpv = System.getenv("VRPP_WEB_ASS_MPV").orEmpty()
        assumeTrue("Optional live server with the black video and styled ASS test fixture", base.isNotEmpty() && mpv.isNotEmpty())
        val ffmpeg = requireNotNull(System.getenv("VRPP_WEB_ASS_FFMPEG"))
        assertTrue(provider in setOf("emby", "jellyfin"))
        val token = requireNotNull(System.getenv("VRPP_WEB_ASS_TOKEN"))
        val item = mediaId(requireNotNull(System.getenv("VRPP_WEB_ASS_ITEM")))
        val version = requireNotNull(System.getenv("VRPP_WEB_ASS_VERSION"))
        val frame = "$base/web/index.html"
        val file = if (provider == "emby") "original.mkv" else "stream.mkv"
        val media = JSONObject().put("server", true).put("frame", frame).put("width", 640).put("height", 360)
            .put("source", "$base/Videos/$item/$file?" + mediaQuery(mapOf("MediaSourceId" to version, "api_key" to token)))
        val page = requireNotNull(WebVideoBrowserCapture.serverPage(frame, media))
        val descriptor = WebVideoFormats.select(page, requireNotNull(WebVideoBrowserCapture.formats(media))) { true }
        LocalStreamServer().use { local -> WebVideoStreams { local }.use { streams ->
            val video = streams.prepare(descriptor)
            val track = streams.serverSubtitles(video)!!.single()
            assertFalse(track.location.contains(token))
            SubtitleTextSources { emptyList() }.use { texts ->
                verifyMpvCaption(mpv, ffmpeg, provider, video, texts.prepare(track))
            }
            local.revoke(track.location)
        } }
    }

    private fun verifyMpvCaption(mpv: String, ffmpeg: String, provider: String, video: String, track: SidecarSubtitles.Track) {
        val output = Files.createTempDirectory(Path.of(requireNotNull(System.getenv("VRPP_WEB_ASS_OUTPUT"))), "$provider-mpv-")
        val script = Files.writeString(output.resolve("select.lua"), """
            mp.register_event('file-loaded', function()
                local title = os.getenv('VRPP_LOCAL_ASS_TITLE')
                mp.commandv('sub-add', os.getenv('VRPP_LOCAL_ASS_URL'), 'auto', title)
                for _, entry in ipairs(mp.get_property_native('track-list')) do
                    if entry.type == 'sub' and entry.external and entry.title == title then
                        mp.set_property_number('sid', entry.id)
                        return
                    end
                end
                mp.commandv('quit', 2)
            end)
            mp.observe_property('sub-text', 'string', function(_, text)
                if text == 'Web ASS cue verified' then mp.msg.info('Verified selected subtitle cue') end
            end)
        """.trimIndent())
        val log = output.resolve("mpv.log").toFile()
        val process = ProcessBuilder(mpv, "--no-config", "--no-audio", "--sub-auto=no", "--vo=image", "--vo-image-format=png",
            "--vo-image-outdir=$output", "--script=$script", "--start=1.25", "--frames=12", video)
            .redirectErrorStream(true).redirectOutput(log).apply {
                environment().remove("VRPP_WEB_ASS_TOKEN")
                environment()["VRPP_LOCAL_ASS_URL"] = track.location
                environment()["VRPP_LOCAL_ASS_TITLE"] = track.title
            }.start()
        try {
            assertTrue("Desktop mpv timed out", process.waitFor(30, TimeUnit.SECONDS))
            assertEquals(log.readText(), 0, process.exitValue())
            assertTrue(log.readText(), log.readText().contains("Verified selected subtitle cue"))
        } finally {
            if (process.isAlive) process.destroyForcibly()
        }
        val pixels = output.resolve("frames.gray")
        val decoder = ProcessBuilder(ffmpeg, "-nostdin", "-v", "error", "-threads", "1", "-start_number", "1",
            "-i", output.resolve("%08d.png").toString(), "-pix_fmt", "gray", "-f", "rawvideo", pixels.toString())
            .redirectErrorStream(true).redirectOutput(output.resolve("ffmpeg.log").toFile()).apply {
                environment().remove("VRPP_WEB_ASS_TOKEN")
            }.start()
        try {
            assertTrue("Desktop frame decoding timed out", decoder.waitFor(30, TimeUnit.SECONDS))
            assertEquals(0, decoder.exitValue())
            assertTrue("No caption pixels on the black frames", Files.readAllBytes(pixels).count { (it.toInt() and 0xff) >= 224 } > 100)
        } finally {
            if (decoder.isAlive) decoder.destroyForcibly()
        }
    }
}
