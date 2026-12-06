package org.vrpassthroughplayer.plugin

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class WebVideoBilibiliCaptureTest {
    @Test fun hevcDiagnosticDeclarationsNeverReplaceTheObservedPair() {
        val media = fixture().put("width", 7680).put("height", 3840)
        val data = media.getJSONObject("bilibili").put("quality", 127)
        val av1 = data.getJSONArray("video").getJSONObject(0).put("id", 127)
            .put("width", 7680).put("height", 3840).put("codec", "av01.0.16M.10")
        val hevc = JSONObject(av1.toString()).put("codec", "hev1.1.6.L180.90")
            .put("urls", JSONArray().put(url(127)))
        data.getJSONArray("video").put(hevc)
        fun candidates() = WebVideoBilibiliHevcDiagnostics.candidates(page, media)
        val candidate = candidates().single()
        assertEquals(7680, candidate.width); assertFalse(candidate.observed)
        assertEquals("hev1.1.6.L180.90", candidate.probe().videoCodec)
        assertEquals("capability.invalid", candidate.probe().url.host)
        assertTrue(candidate.probe().headers.isEmpty())
        // Declaration plus hardware acceptance alone must not become a native handoff.
        val captured = WebVideoBilibiliCapture.formats(page, media)!!
        assertThrows(WebVideoFormats.DecoderRejected::class.java) {
            WebVideoFormats.select(page, captured) { it.videoCodec.startsWith("hev1") }
        }
        hevc.put("id", 120); assertTrue(candidates().isEmpty()); hevc.put("id", 127)
        hevc.put("height", 2160); assertTrue(candidates().isEmpty()); hevc.put("height", 3840)
        hevc.put("fps", 60); assertTrue(candidates().isEmpty()); hevc.put("fps", 30)
        media.put("protected", true); assertTrue(candidates().isEmpty()); media.remove("protected")
        assertTrue(WebVideoBilibiliHevcDiagnostics.candidates(WebVideoPage.parse(page.url + "?p=2"), media).isEmpty())
        // Historical exact requests are visible as observations, but the later AV1 still wins.
        media.getJSONArray("network").put(JSONObject().put("url", url(127)).put("kind", "file")
            .put("at", 500).put("headers", JSONObject().put("referer", page.url)))
        assertTrue(candidates().single().observed)
        assertEquals("av01.0.16m.10", WebVideoFormats.select(page,
            WebVideoBilibiliCapture.formats(page, media)!!) { true }.video.videoCodec)
    }

    @Test fun playlistCaptureKeepsExactPageAndPartAndRejectsThePreviousSelection() {
        for (route in listOf("list/watchlater", "list/ml1234", "medialist/play/1234")) {
            val url = "https://www.bilibili.com/$route?bvid=BV1234567890"
            val selected = WebVideoPage.parse(url)
            assertEquals(page, selected)
            val media = fixture().put("frame", url)
            media.getJSONObject("bilibili").put("page", url)
            assertNotNull(WebVideoBilibiliCapture.formats(selected, media))
            val nextPart = WebVideoPage.parse("$url&p=2")
            assertNull(WebVideoBilibiliCapture.formats(nextPart, media))
            media.put("frame", "$url&p=2")
            assertNull(WebVideoBilibiliCapture.formats(selected, media))
        }
        assertThrows(IllegalArgumentException::class.java) { WebVideoPage.parse("https://www.bilibili.com/list/watchlater") }
    }
    @Test fun observed8kAv1SdrRetainsItsExactVideoAndAudioPair() {
        val media = fixture().put("width", 7680).put("height", 3840)
        media.getJSONArray("network").getJSONObject(1).put("at", 1000)
            .put("bilibili_http_status", 206).put("bilibili_range_shape", "bounded")
        val data = media.getJSONObject("bilibili").put("quality", 127)
        data.getJSONArray("video").getJSONObject(0).put("id", 127)
            .put("width", 7680).put("height", 3840)
            .put("codec", "av01.0.01M.10.0.110.01.01.01.0")
        val selected = WebVideoFormats.select(page, WebVideoBilibiliCapture.formats(page, media)!!) {
            WebVideoCapabilities.av1SdrProfile(it.videoCodec) != null
        }
        assertEquals(7680, selected.video.width)
        assertEquals(3840, selected.video.height)
        assertEquals(url(80), selected.video.url.toString())
        val audio = requireNotNull(selected.audio)
        assertEquals(url(30280), audio.url.toString())
        assertEquals(BilibiliAudioObservation(1000, 206, "bounded", false), audio.bilibiliAudioObservation)
        assertNull(selected.video.bilibiliAudioObservation)
        assertFalse(selected.publicJson().has("bilibili_audio_observation"))
        val unsupported = assertThrows(WebVideoFormats.DecoderRejected::class.java) {
            WebVideoFormats.select(page, WebVideoBilibiliCapture.formats(page, media)!!) { false }
        }
        assertEquals(selected.video.videoCodec, unsupported.track.videoCodec)
        assertEquals(7680, unsupported.track.width)
        assertEquals(3840, unsupported.track.height)
        media.getJSONArray("network").remove(0)
        assertNull(WebVideoBilibiliCapture.formats(page, media))
    }

    @Test fun automaticQualityUsesObservedRepresentationAndAvidMustMatchPage() {
        val media = fixture(); val data = media.getJSONObject("bilibili")
        data.put("quality", 120).put("avid", "1").put("aid", "1")
        assertNotNull(WebVideoBilibiliCapture.formats(page, media))
        val diagnostic = WebVideoBilibiliCapture.diagnostics(media)
        assertEquals(1, diagnostic.getJSONObject("video").getInt("exact_matches"))
        assertFalse(diagnostic.toString().contains("synthetic"))
        data.put("aid", "2")
        assertNull(WebVideoBilibiliCapture.formats(page, media))
    }
    private val page = WebVideoPage.parse("https://www.bilibili.com/video/BV1234567890/")
    private fun url(id: Int, cid: String = "12345") = "https://upos-test.bilivideo.com/upgcxcode/$cid-$id.m4s?token=synthetic"
    private fun fixture(): JSONObject {
        fun track(id: Int, video: Boolean) = JSONObject().put("id", id).put("urls", JSONArray().put(url(id)))
            .put("codec", if (video) "avc1.640028" else "mp4a.40.2").put("width", if (video) 1920 else 0)
            .put("height", if (video) 1080 else 0).put("fps", if (video) 30 else 0)
        fun request(id: Int) = JSONObject().put("url", url(id)).put("kind", "file").put("at", 1000)
            .put("headers", JSONObject().put("referer", page.url).put("cookie", "exact=synthetic"))
        return JSONObject().put("capture_identity", "tab:document:port:video:epoch").put("bilibili_enabled", true).put("frame", page.url).put("duration", 120)
            .put("width", 1920).put("height", 1080).put("title", "Fixture")
            .put("network", JSONArray().put(request(80)).put(request(30280)))
            .put("bilibili", JSONObject().put("id", "BV1234567890").put("part", 1).put("cid", "12345")
                .put("page", page.url).put("duration", 120).put("expected_duration", 120).put("quality", 80)
                .put("video", JSONArray().put(track(80, true))).put("audio", JSONArray().put(track(30280, false))))
    }
    @Test fun restoredPageWaitsForDimensionsAndBothTracksWithoutReusingPreviousPair() {
        val incomplete = fixture().put("width", 0).put("height", 0)
        incomplete.getJSONArray("network").remove(1)
        val states = listOf(null, incomplete, fixture().put("width", 0), fixture())
        var reads = 0; var clock = 0L
        val result = WebVideoBilibiliCapture.awaitReady(page, { states[reads++] }, {}, { clock }, { clock += it })
        assertSame(states.last(), result)
        assertEquals(4, reads); assertEquals(600L, clock)
        // A later takeover must sample the newly restored document, not retain the result.
        val next = fixture().put("capture_identity", "new-document")
        assertSame(next, WebVideoBilibiliCapture.awaitReady(page, { next }, {}, { clock }, { fail("Ready pair should not wait") }))
    }
    @Test fun waitingNeverCrossesDocumentOrMediaReplacementEvenAtTheSamePageUrl() {
        for (replacement in listOf(null, fixture().put("capture_identity", "new-document"))) {
            var reads = 0
            assertNull(WebVideoBilibiliCapture.awaitReady(page,
                { if (reads++ == 0) fixture().put("width", 0) else replacement }, {}, { 0L }, {}))
            assertEquals(2, reads)
        }
    }
    @Test fun incompleteCaptureHasABoundedWaitAndChecksCancellationBeforeEveryRead() {
        var clock = 0L; var reads = 0
        assertNull(WebVideoBilibiliCapture.awaitReady(page, { reads++; fixture().put("width", 0) }, {},
            { clock }, { clock += it }, timeoutMs = 500))
        assertEquals(500L, clock); assertEquals(4, reads)
        var cancelled = false; reads = 0
        try {
            WebVideoBilibiliCapture.awaitReady(page, { reads++; fixture().put("width", 0) },
                { if (cancelled) throw InterruptedException() }, { 0L }, { cancelled = true })
            fail("Cancellation should stop polling")
        } catch (_: InterruptedException) { assertEquals(1, reads) }
    }
    @Test fun protectedDisabledAndUnscopedSnapshotsDoNotWaitOrQualify() {
        val protected = fixture().put("protected", true)
        assertSame(protected, WebVideoBilibiliCapture.awaitReady(page, { protected }, {}, { 0L }, { fail("Protected content should not wait") }))
        for (media in listOf(fixture().put("bilibili_enabled", false), fixture().put("capture_identity", "")))
            assertNull(WebVideoBilibiliCapture.awaitReady(page, { media }, {}, { 0L }, { fail("Invalid context should not wait") }))
    }
    @Test fun pgcRestoreWaitsForTheSelectedWholeEpisode() {
        val source = WebVideoPage.parse("https://www.bilibili.com/bangumi/play/ss456")
        val ready = fixture().put("frame", source.url)
        ready.getJSONObject("bilibili").put("page", source.url).put("id", "ss456")
            .put("pgc", true).put("whole", true).put("ep", "123").put("season", "456")
        var reads = 0
        assertSame(ready, WebVideoBilibiliCapture.awaitReady(source,
            { if (reads++ == 0) JSONObject(ready.toString()).put("width", 0) else ready }, {}, { 0L }, {}))
        assertEquals(2, reads)
    }
    @Test fun fullPairUsesExistingSelectorWithoutExtractorAndCredentialsStayPrivate() {
        val media = fixture()
        val (_, descriptor) = WebVideoResolution.select(page, { WebVideoBilibiliCapture.formats(page, media) },
            { error("Extractor must not start") }, { true }, {})
        assertEquals(1080, descriptor.video.height); assertNotNull(descriptor.audio)
        assertEquals("exact=synthetic", descriptor.video.headers["cookie"])
        assertFalse(descriptor.publicJson().toString().contains("synthetic"))
        assertFalse(descriptor.toString().contains("token"))
        val headers = descriptor.video.browserHeaders!!
        assertFalse(headers.forUrl(java.net.URI("https://other.bilivideo.com/12345-80.m4s"), descriptor.video.headers).containsKey("cookie"))
    }
    @Test fun timeoutReportsTheMissingEvidenceInsteadOfGenericWebsitePlayback() {
        val cases = listOf(
            fixture().put("bilibili_binding", "page_map_mismatch") to "browser_video_identity_unavailable",
            fixture().put("bilibili", JSONObject.NULL) to "browser_playinfo_unavailable",
            fixture().put("width", 0) to "browser_video_loading",
            fixture().also { it.getJSONArray("network").remove(1) } to "browser_audio_missing",
            fixture().also { it.getJSONArray("network").remove(0) } to "browser_video_missing")
        for ((media, expected) in cases) assertEquals(expected, WebVideoBilibiliCapture.unavailableReason(media))
        var code = ""
        assertNull(WebVideoBilibiliCapture.awaitReady(page, { cases[2].first }, {}, { 0L }, {}, 0, { code = it }))
        assertEquals("browser_video_loading", code)
    }
    @Test fun advertisedButUnrequestedBackupDoesNotQualify() {
        val media = fixture(); media.getJSONArray("network").remove(1)
        assertNull(WebVideoBilibiliCapture.formats(page, media))
    }
    @Test fun decoratedAudioFilenameUsesVerifiedCidDirectoryAndExactObservedUrl() {
        val media = fixture()
        val url = "https://upos-test.bilivideo.com/upgcxcode/45/23/12345/12345_nb3-1-30280.m4s?token=synthetic"
        media.getJSONObject("bilibili").getJSONArray("audio").getJSONObject(0).put("urls", JSONArray().put(url))
        media.getJSONArray("network").getJSONObject(1).put("url", url)
        assertNotNull(WebVideoBilibiliCapture.formats(page, media))
        assertNull(WebVideoNetworkCapture.group(java.net.URI(url.replace("/12345/", "/999/").replace("12345_nb3", "12345"))))
        media.getJSONArray("network").getJSONObject(1).put("url", url.replace("/12345/", "/999/"))
        assertNull(WebVideoBilibiliCapture.formats(page, media))
    }
    @Test fun partAndCidMustMatchBothPageAndObservedPair() {
        val media = fixture()
        assertNull(WebVideoBilibiliCapture.formats(WebVideoPage.parse(page.url + "?p=2"), media))
        media.getJSONObject("bilibili").put("cid", "99999")
        assertNull(WebVideoBilibiliCapture.formats(page, media))
    }
    @Test fun previewAndUnknownFullDurationCannotMasqueradeAsFullVideo() {
        for (expected in listOf(0, 300)) {
            val media = fixture(); media.getJSONObject("bilibili").put("expected_duration", expected)
            assertNull(WebVideoBilibiliCapture.formats(page, media))
        }
    }
    @Test fun dimensionsMustEqualCurrentWebpageRatherThanMerelyExceedingThem() {
        for (height in listOf(720, 2160)) {
            val media = fixture(); media.put("height", height)
            assertNull(WebVideoBilibiliCapture.formats(page, media))
        }
    }

    @Test fun anamorphicTrackRequiresExactPresentedSizeAndQuality() {
        val media = fixture().put("width", 960).put("height", 720).put("bilibili_quality", 64)
        val track = media.getJSONObject("bilibili").getJSONArray("video").getJSONObject(0)
        track.put("id", 64).put("width", 1280).put("height", 720)
        assertNull(WebVideoBilibiliCapture.formats(page, media))
        media.put("bilibili_frame_width", 1280)
        assertNull(WebVideoBilibiliCapture.formats(page, media))
        media.put("bilibili_frame_height", 720)
        assertEquals(1280, WebVideoBilibiliCapture.formats(page, media)!!.getJSONArray("formats").getJSONObject(0).getInt("width"))
        for (width in listOf(1281, 1280.25, 8193, "1280")) {
            val invalid = JSONObject(media.toString()).put("bilibili_frame_width", width)
            assertNull(WebVideoBilibiliCapture.formats(page, invalid))
        }
        media.put("bilibili_quality", 80)
        assertNull(WebVideoBilibiliCapture.formats(page, media))
    }

    @Test fun widerDisplayPixelsDoNotRejectTheAlreadyBoundCodedQuality() {
        val media = fixture().put("width", 2560).put("height", 1080)
            .put("bilibili_frame_width", 1920).put("bilibili_frame_height", 1080)
        val info = WebVideoBilibiliCapture.formats(page, media)
        assertNotNull(info)
        val selected = WebVideoFormats.select(page, info!!) { true }
        assertTrue(WebVideoNetworkCapture.keepsQuality(selected.video, media))
        fun otherSize(width: Int, height: Int) = WebVideoTrack("other", selected.video.url, emptyMap(),
            "mp4", "avc1.640028", "none", width, height, 30.0)
        assertFalse(WebVideoNetworkCapture.keepsQuality(otherSize(1280, 720), media))
        assertFalse(WebVideoNetworkCapture.keepsQuality(otherSize(3840, 2160), media))
        media.put("bilibili_frame_width", "1920")
        assertFalse(WebVideoNetworkCapture.keepsQuality(selected.video, media))
    }

    @Test fun outgoingQualityFinishingLastDoesNotOverrideTheDecodedQuality() {
        val media = fixture()
        val tracks = media.getJSONObject("bilibili").getJSONArray("video")
        tracks.put(JSONObject(tracks.getJSONObject(0).toString()).put("id", 120)
            .put("width", 3840).put("height", 2160).put("urls", JSONArray().put(url(120))))
        val requests = media.getJSONArray("network")
        requests.put(JSONObject(requests.getJSONObject(0).toString()).put("url", url(120)).put("at", 2000))
        fun selectedUrl() = WebVideoBilibiliCapture.formats(page, media)
            ?.getJSONArray("formats")?.getJSONObject(0)?.getString("url")
        assertEquals(url(80), selectedUrl())
        media.put("width", 3840).put("height", 2160)
        requests.getJSONObject(0).put("at", 3000)
        assertEquals(url(120), selectedUrl())
        requests.remove(2)
        assertNull(selectedUrl())
    }

    @Test fun explicitQualityDistinguishesTwoTiersWithIdenticalDimensions() {
        val media = fixture().put("bilibili_quality", 112)
        val tracks = media.getJSONObject("bilibili").getJSONArray("video")
        tracks.put(JSONObject(tracks.getJSONObject(0).toString()).put("id", 112)
            .put("urls", JSONArray().put(url(112))))
        assertNull(WebVideoBilibiliCapture.formats(page, media))
        val requests = media.getJSONArray("network")
        requests.put(JSONObject(requests.getJSONObject(0).toString()).put("url", url(112)).put("at", 500))
        val formats = WebVideoBilibiliCapture.formats(page, media)!!.getJSONArray("formats")
        assertEquals(url(112), formats.getJSONObject(0).getString("url"))
        assertEquals(url(30280), formats.getJSONObject(1).getString("url"))
    }
    @Test fun encryptedDisabledAndCorruptPayloadsRemainInBrowser() {
        assertNull(WebVideoBilibiliCapture.formats(page, fixture().put("protected", true)))
        assertNull(WebVideoBilibiliCapture.formats(page, fixture().put("bilibili_enabled", false)))
        assertNull(WebVideoBilibiliCapture.formats(page, fixture().put("bilibili", "invalid")))
    }
    @Test fun latestObservedCodecWinsWithoutUpgradingQuality() {
        val media = fixture(); val data = media.getJSONObject("bilibili")
        val second = JSONObject(data.getJSONArray("video").getJSONObject(0).toString())
            .put("urls", JSONArray().put(url(81))).put("codec", "hev1.1.6.L120.90")
        data.getJSONArray("video").put(second)
        val request = JSONObject(media.getJSONArray("network").getJSONObject(0).toString()).put("url", url(81)).put("at", 2000)
        media.getJSONArray("network").put(request)
        val descriptor = WebVideoFormats.select(page, WebVideoBilibiliCapture.formats(page, media)!!, { true })
        assertEquals(url(81), descriptor.video.url.toString())
    }

    @Test fun newCdnAndPortNeedExactApiAndObservedUrlRatherThanAHostAllowlist() {
        for (port in listOf(443, 4483, 8082, 19443, 65535)) {
            val media = fixture()
            for ((index, key) in listOf("video", "audio").withIndex()) {
                val url = "https://new-cdn.example:$port/opaque/$key.m4s?token=synthetic"
                media.getJSONObject("bilibili").getJSONArray(key).getJSONObject(0).put("urls", JSONArray().put(url))
                media.getJSONArray("network").getJSONObject(index).put("url", url)
            }
            val formats = WebVideoBilibiliCapture.formats(page, media)
            assertNotNull(formats)
            val descriptor = WebVideoFormats.select(page, formats!!, { true })
            assertEquals(port, descriptor.video.url.port)
            assertFalse(descriptor.video.browserHeaders!!.forUrl(java.net.URI("https://unobserved.example:$port/opaque/video.m4s"), emptyMap()).containsKey("cookie"))
            media.getJSONArray("network").getJSONObject(0).put("url", "https://unobserved.example:$port/opaque/video.m4s?token=synthetic")
            assertNull(WebVideoBilibiliCapture.formats(page, media))
        }
    }
    @Test fun pgcSeasonResolvesOnlyBoundWholeEpisodeAndNeverTheSeasonPlaylist() {
        val media = fixture()
        val source = WebVideoPage.parse("https://www.bilibili.com/bangumi/play/ss456?tracking=removed")
        val episode = WebVideoPage.parse("https://www.bilibili.com/bangumi/play/ep123")
        media.put("frame", source.url)
        val data = media.getJSONObject("bilibili").put("page", source.url).put("id", "ss456")
            .put("pgc", true).put("whole", true).put("ep", "123").put("season", "456")
        assertEquals(episode, WebVideoBilibiliCapture.episodePage(source, media))
        assertNotNull(WebVideoBilibiliCapture.formats(episode, media))
        assertNull(WebVideoBilibiliCapture.formats(source, media))
        data.put("whole", false)
        assertNull(WebVideoBilibiliCapture.episodePage(source, media))
        data.put("whole", true).put("season", "457")
        assertNull(WebVideoBilibiliCapture.episodePage(source, media))
    }
}
