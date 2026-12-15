package org.vrpassthroughplayer.plugin

import okhttp3.OkHttpClient
import okhttp3.Protocol
import okhttp3.Response
import okhttp3.ResponseBody.Companion.toResponseBody
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.util.concurrent.TimeUnit

class SubtitleSearchTest {
    @get:Rule val folder = TemporaryFolder()
    private val srt = "1\n00:00:01,000 --> 00:00:03,000\n你好\n"
    private fun item() = JSONObject("""{"work":"movie/1","ref":"x","label":"中文","format":"srt","language":"zh"}""")
    @Test fun privateFilesSurviveReopenAndShareOnlyByExplicitLink() {
        val root = folder.newFolder()
        val first = DownloadedSubtitleStore(root)
        val uri = first.link("a", item(), srt.toByteArray())
        first.link("a", item().put("ref", "another"), srt.toByteArray())
        assertEquals(1, first.list("a").getJSONArray("files").length())
        val store = DownloadedSubtitleStore(root)
        assertTrue(runCatching { store.open("b", uri) }.isFailure)
        assertNull(store.find("movie/2", "x"))
        store.link("b", store.find("movie/1", "x")!!, null)
        store.remove("a", uri)
        assertEquals("中文.srt", store.open("b", uri).title)
        assertTrue(runCatching { store.open("a", uri) }.isFailure)
        store.remove("b", uri)
        assertNull(store.find("movie/1", "x"))
        assertFalse(root.listFiles()!!.any { it.extension == "srt" })
    }
    @Test fun rejectsUnsafeFilesAndKeepsDiscAndUsbIdentity() {
        for (input in listOf("", "<html>\n$srt", "PK\u0003\u0004", "1\n00:00:03,000 --> 00:00:02,000\nbad"))
            assertTrue(runCatching { DownloadedSubtitleStore.validate(input.toByteArray(), "srt", "en") }.isFailure)
        DownloadedSubtitleStore.validate("WEBVTT\n\n00:01.000 --> 00:03.000\nHi".toByteArray(), "vtt", "en")
        for (type in listOf("ass", "ssa")) DownloadedSubtitleStore.validate(
            "[Script Info]\n[Events]\nDialogue: 0,0:00:01.00,0:00:03.00,Default,,0,0,0,,Hi".toByteArray(), type, "en")
        assertNull(DownloadedSubtitleStore.filename("substore://local/../test.srt"))
        assertNotEquals(DownloadedSubtitleStore.videoKey("file:///test", "", 1), DownloadedSubtitleStore.videoKey("file:///test", "", 2))
        assertEquals(DownloadedSubtitleStore.videoKey("usb://one/a", "usb://stable/x/a", -1),
            DownloadedSubtitleStore.videoKey("usb://two/a", "usb://stable/x/a", -1))
    }
    @Test fun explicitStorageClearRemovesLinksAndFiles() {
        val root = folder.newFolder()
        val store = DownloadedSubtitleStore(root)
        store.link("a", item(), srt.toByteArray())
        assertEquals(srt.toByteArray().size.toLong(), store.storage(false))
        assertEquals(0L, store.storage(true))
        assertEquals(0, DownloadedSubtitleStore(root).list("a").getJSONArray("files").length())
    }
    @Test fun quotaFailuresShowLocalResetTimeOnlyForRelayLimits() {
        val store = DownloadedSubtitleStore(folder.newFolder())
        fun failWith(status: Int, scope: String, seconds: String): JSONObject {
            val http = OkHttpClient.Builder().addInterceptor { chain ->
                Response.Builder().request(chain.request()).protocol(Protocol.HTTP_1_1).code(status).message("limit")
                    .header("Date", "Thu, 01 Jan 1970 01:45:00 GMT").header("Retry-After", seconds)
                    .header("X-Subtitle-Limit", scope).body("private".toResponseBody()).build()
            }.build()
            return SubtitleSearchClient(store, http).run("film",
                JSONObject("""{"action":"search","type":"movie","id":"1","language":"zh"}""")) { true }
        }
        val clock = java.text.SimpleDateFormat("HH:mm", java.util.Locale.ROOT)
        val hour = failWith(429, "network-hour", "900")
        assertEquals("network_hour", hour.getString("error"))
        assertEquals(clock.format(java.util.Date(7200000L)), hour.getString("retry_at"))
        val day = failWith(402, "service-day", "80100")
        assertEquals("service_day", day.getString("error"))
        assertEquals(clock.format(java.util.Date(86400000L)), day.getString("retry_at"))
        assertEquals("limited", failWith(429, "", "60").getString("error"))
        assertEquals("budget", failWith(402, "", "60").getString("error"))
        assertFalse(failWith(429, "network-hour", "99999999").has("retry_at"))
    }
    @Test fun requestsNeverSendTheVideoPathAndNeverReturnTickets() {
        var calls = 0
        val http = OkHttpClient.Builder().callTimeout(2, TimeUnit.SECONDS).addInterceptor { chain ->
            val request = chain.request()
            calls++
            val result = when (request.url.encodedPath) {
                "/api/tmdb/search" -> {
                    assertEquals("三体", request.url.queryParameter("q"))
                    """{"results":[{"id":204541,"mediaType":"tv","title":"三体","releaseYear":"2023"}]}"""
                }
                "/v1/subtitles/search" -> {
                    val json = JSONObject(okio.Buffer().apply { request.body!!.writeTo(this) }.readUtf8())
                    assertEquals(0, json.getInt("season"))
                    assertEquals(2, json.getInt("episode"))
                    assertFalse(json.has("name"))
                    """{"items":[{"ref":"charlie:1","ticket":"SECRET","format":"srt","language":"zh","release":"WEB"}]}"""
                }
                "/v1/subtitles/download" -> srt
                else -> error("unexpected")
            }
            Response.Builder().request(request).protocol(Protocol.HTTP_1_1).code(200).message("ok").body(result.toResponseBody()).build()
        }.build()
        val client = SubtitleSearchClient(DownloadedSubtitleStore(folder.newFolder()), http)
        fun run(text: String) = client.run("film", JSONObject(text)) { true }
        val hint = run("""{"action":"list","name":"三体.S00E02.WEB.mkv"}""").getJSONObject("hint")
        assertEquals("三体", hint.getString("query"))
        assertEquals(0, calls)
        val show = run("""{"action":"titles","query":"三体"}""").getJSONArray("titles").getJSONObject(0)
        assertEquals("204541", show.getString("id"))
        val result = run("""{"action":"search","type":"tv","id":"204541","season":0,"episode":2,"language":"zh"}""")
        assertEquals(1, result.getJSONArray("items").length())
        assertFalse(result.toString().contains("SECRET"))
        run("""{"action":"search","type":"tv","id":"204541","season":0,"episode":2,"language":"zh"}""")
        assertEquals(2, calls)
        val download = """{"action":"download","ref":"charlie:1"}"""
        assertTrue(client.run("wrong", JSONObject(download)) { true }.has("error"))
        repeat(2) { assertEquals(1, run(download).getJSONArray("files").length()) }
        assertEquals(3, calls)
    }
}
