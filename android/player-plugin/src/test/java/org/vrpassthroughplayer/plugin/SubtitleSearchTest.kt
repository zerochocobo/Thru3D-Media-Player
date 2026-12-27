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

    // ---- Filling in the search ----

    private fun hint(name: String, vararg folders: String, known: String = "{}"): String {
        val result = SubtitleSearchNames.hint(JSONObject(known).put("name", name).put("folders", org.json.JSONArray(folders.toList())))
        return listOf("query", "year", "season", "episode").joinToString("|") { result.get(it).toString() }
    }
    @Test fun titlesKeepTheirSignsAndLoseSitesGroupsAndPictureDetails() {
        for ((name, title) in mapOf(
            "www.site.com@Avatar.2009.1080p.BluRay.mkv" to "Avatar|2009|-1|-1",
            "Avatar.2009.1080p.BluRay.x264-CHD@HDSky.mkv" to "Avatar|2009|-1|-1",
            "Avatar@2009.mkv" to "Avatar|2009|-1|-1",
            "@TGgroup 流浪地球2.2023.2160p.mkv" to "流浪地球2|2023|-1|-1",
            "流浪地球2@某某频道.mkv" to "流浪地球2|0|-1|-1",
            "Fast & Furious (2009).mkv" to "Fast & Furious|2009|-1|-1",
            "Who Framed Roger Rabbit? (1988).mkv" to "Who Framed Roger Rabbit?|1988|-1|-1",
            "Love, Death & Robots S01E02.mkv" to "Love, Death & Robots|0|1|2",
            "aVeryLongSingleWordMovieTitleWithoutSpaces.mkv" to "aVeryLongSingleWordMovieTitleWithoutSpaces|0|-1|-1",
            "【高清影视之家发布】奥本海默[中文字幕].Oppenheimer.2023.1080p.mkv" to "奥本海默 Oppenheimer|2023|-1|-1",
            "[www.dygod.net]阿凡达.BD.1280x720.国英双语.mkv" to "阿凡达|0|-1|-1",
            "Avatar.3D.HSBS.mkv" to "Avatar|0|-1|-1",
            "阿凡达 3D左右半宽 2009.mkv" to "阿凡达|2009|-1|-1",
            "《流浪地球》国语中字 2019.mp4" to "流浪地球|2019|-1|-1",
            "A.Complete.Unknown.2024.1080p.mkv" to "A Complete Unknown|2024|-1|-1",
            "Blade.Runner.2049.2017.2160p.mkv" to "Blade Runner 2049|2017|-1|-1",
            "1917.2019.1080p.mkv" to "1917|2019|-1|-1",
            "1917.mkv" to "1917|0|-1|-1",
            "[REC] 2007.mkv" to "REC|2007|-1|-1",
            "国语老师.mkv" to "国语老师|0|-1|-1")) assertEquals(name, title, hint(name))
    }
    @Test fun episodesAreReadFromTheFormsReleasesUse() {
        for ((name, title) in mapOf(
            "三体.第02集.mkv" to "三体|0|-1|2", "三体 第一季 第十二集.mkv" to "三体|0|1|12", "繁花EP05.mkv" to "繁花|0|-1|5",
            "繁花.E05.4K.mkv" to "繁花|0|-1|5", "Friends Season 1 Episode 2.mkv" to "Friends|0|1|2", "Friends.1x02.mkv" to "Friends|0|1|2",
            "[Nekomoe kissaten][Sousou no Frieren][05][1080p][CHS].mkv" to "Sousou no Frieren|0|-1|5",
            "[SubsPlease] Sousou no Frieren - 05 (1080p) [ABCD1234].mkv" to "Sousou no Frieren|0|-1|5",
            "Frieren S2 - 05 [1080p].mkv" to "Frieren|0|2|5")) assertEquals(name, title, hint(name))
        // Numbers that are part of a film's name, a picture height or a year.
        for ((name, title) in mapOf("Star.Wars.Episode.4.A.New.Hope.1977.1080p.mkv" to "Star Wars Episode 4 A New Hope|1977|-1|-1",
            "海贼王 [1080].mkv" to "海贼王|0|-1|-1", "Alien - 1979.mkv" to "Alien|1979|-1|-1", "Apollo 13 (1995).mkv" to "Apollo 13|1995|-1|-1",
            "Dune Part 2.mkv" to "Dune Part 2|0|-1|-1")) assertEquals(name, title, hint(name))
    }
    @Test fun foldersNameWhatTheFileDoesNot() {
        assertEquals("Avatar|2009|-1|-1", hint("BDMV", "Avatar (2009)", "Movies"))
        assertEquals("霸王别姬|1993|-1|-1", hint("VIDEO_TS.IFO", "VIDEO_TS", "霸王别姬 1993"))
        assertEquals("Avatar|2009|-1|-1", hint("00800.m2ts", "STREAM", "BDMV", "Avatar.2009.BluRay"))
        assertEquals("三体|0|1|2", hint("02.mkv", "Season 1", "三体"))
        assertEquals("三体|0|2|2", hint("02.mkv", "三体 第二季", "电视剧"))
        assertEquals("三体|2023|1|2", hint("S01E02.mkv", "三体 (2023)"))
        assertEquals("繁花|0|-1|2", hint("第02集.mkv", "繁花 4K 全30集"))
        assertEquals("300|0|-1|-1", hint("300.mkv", "300 (2006)"))
        assertEquals("A shared collection is no title", "|0|-1|2", hint("02.mkv", "Movies"))
        assertEquals("The file's own title wins", "Heat|1995|-1|-1", hint("Heat.1995.mkv", "Michael Mann"))
    }
    @Test fun theServersOwnNamesComeFirst() {
        assertEquals("三体|0|2|5", hint("02.mkv", known = """{"series":"三体","season":2,"episode":5,"year":2025}"""))
        assertEquals("三体|2023|1|2", hint("x.mkv", known = """{"series":"三体","season":1,"episode":2,"year":2023}"""))
        assertEquals("The file fills in what the server left out", "Love, Death & Robots|0|1|2", hint("S01E02.mkv", known = """{"series":"Love, Death & Robots"}"""))
        assertEquals("Mission: Impossible|1996|-1|-1", hint("mi1-x264.mkv", known = """{"title":"Mission: Impossible","year":1996}"""))
        assertEquals("An unmatched item is named after its file", "Avatar|2009|-1|-1", hint("a.mkv", known = """{"title":"Avatar.2009.1080p.BluRay"}"""))
    }
    @Test fun addressesPathsAndFileNumbersAreNeverOffered() {
        for (name in listOf("https://example.com/v.mp4?token=abc", "d41d8cd98f00b204e9800998ecf8427e.mp4", "1Kd8-9sJH2_77aXz0QpLmNbVcXyZ12345.mp4", "Video"))
            assertEquals(name, "|0|-1|-1", hint(name))
        assertEquals("Avatar|2009|-1|-1", hint("/storage/emulated/0/Movies/Avatar.2009.mkv"))
        assertEquals("AC/DC Live|1991|-1|-1", hint("AC/DC Live 1991"))
    }
    @Test fun typedTitlesKeepTheirSignsAndTheYearOnlyOrdersTheAnswer() {
        val asked = mutableListOf<okhttp3.HttpUrl>()
        val http = OkHttpClient.Builder().addInterceptor { chain ->
            asked += chain.request().url
            val rows = (1..12).joinToString(",") { """{"id":$it,"mediaType":"movie","title":"Avatar","releaseYear":${1990 + it}}""" }
            Response.Builder().request(chain.request()).protocol(Protocol.HTTP_1_1).code(200).message("ok")
                .body("""{"results":[$rows]}""".toResponseBody()).build()
        }.build()
        val client = SubtitleSearchClient(DownloadedSubtitleStore(folder.newFolder()), http)
        fun find(query: String, year: Int = 0) = client.run("film", JSONObject().put("action", "titles").put("query", query).put("year", year)) { true }
        for (query in listOf("Fast & Furious", "Mission: Impossible", "Face/Off", "Who Am I?", "#Alive", "name@home", "a=b")) {
            assertTrue(query, find(query).has("titles"))
            assertEquals(query, asked.last().queryParameter("q"))
        }
        val count = asked.size
        for (query in listOf("https://example.com/a?key=1", "C:\\Movies\\a.mkv", "/storage/emulated/0/a.mkv", "\\\\nas\\films", "magnet:?xt=1"))
            assertEquals(query, "invalid", find(query).getString("error"))
        assertEquals("Nothing was sent", count, asked.size)
        val plain = find("Avatar").getJSONArray("titles")
        assertEquals(1991, plain.getJSONObject(0).getInt("year"))
        val dated = find("Avatar", 2002).getJSONArray("titles") // the twelfth, past the ten shown
        assertEquals(listOf(2002, 1991, 1992), (0..2).map { dated.getJSONObject(it).getInt("year") })
        assertEquals(10, dated.length())
        assertEquals(setOf("q", "language"), asked.last().queryParameterNames)
    }
    @Test fun filmsFromOtherAppsHaveTheirOwnSubtitles() {
        val store = DownloadedSubtitleStore(folder.newFolder())
        val key = DownloadedSubtitleStore.videoKey("externalvideo://one/video", "", -1)
        assertNotEquals(key, DownloadedSubtitleStore.videoKey("externalvideo://two/video", "", -1))
        val uri = store.link(key, item(), srt.toByteArray())
        assertEquals("中文.srt", store.open(key, uri).title)
        assertTrue(runCatching { DownloadedSubtitleStore.videoKey("https://example.com/video.mp4", "", -1) }.isFailure)
    }
}
