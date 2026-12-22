package org.vrpassthroughplayer.plugin

import org.junit.Assert.*
import org.junit.Test
import org.json.JSONArray
import org.json.JSONObject

class WebBrowserMediaPolicyTest {
    @Test fun onlyTheSourceTagMayChangeOnAnOrdinaryBilibiliVideo() {
        val url = "https://www.bilibili.com/video/BV1TQ2ABMET1/"
        val tag = "vd_source=" + "a".repeat(32)
        assertTrue(WebBrowserBilibiliPage.sameHandoffPage(url, "$url?$tag"))
        assertTrue(WebBrowserBilibiliPage.sameHandoffPage("$url?p=2&$tag&t=3#x", "$url?p=2&t=3#x"))
        for (different in listOf("$url?p=2&$tag", "$url?$tag&t=1", "$url?$tag#other", "$url?$tag&$tag",
                "$url?vd_source=", "$url?vd_source=foo%26p%3D2", url.replace("MET1", "MET2") + "?$tag")) {
            assertFalse(different, WebBrowserBilibiliPage.sameHandoffPage(url, different))
        }
        for (other in listOf("https://www.youtube.com/watch?v=1", "https://live.bilibili.com/123",
                "https://www.bilibili.com/bangumi/play/ep123", "https://www.bilibili.com/list/watchlater",
                "https://www.bilibili.com.example.org/video/BV1TQ2ABMET1/")) {
            assertEquals("$other?$tag", WebBrowserBilibiliPage.handoffPage("$other?$tag"))
        }
    }

    @Test fun pausedBilibiliReturnDoesNotReopenExtractionOrTargetAnotherVideo() {
        val page = "https://www.bilibili.com/video/BV1234567890/"
        val selection = "original:cid123"
        val data = JSONObject().put("page", page).put("cid", "123")
        val item = JSONObject().put("capture_identity", selection).put("frame", page)
            .put("bilibili", data).put("bilibili_source", "blob:original")
            .put("bilibili_enabled", true).put("bilibili_ready", false)
        assertNull(WebBrowserMediaPolicy.selectedCandidate(listOf(item), selection))
        assertSame(data, WebBrowserMediaPolicy.bilibiliReturnTarget(item, selection, page))
        assertSame(data, WebBrowserMediaPolicy.bilibiliReturnTarget(item, selection, "$page?vd_source=abc"))
        assertNull(WebBrowserMediaPolicy.bilibiliReturnTarget(item, selection, page + "?p=2"))
        for ((key, value) in listOf("capture_identity" to "other", "frame" to page + "?p=2",
                "protected" to true, "bilibili_enabled" to false, "bilibili_source" to "",
                "bilibili" to JSONObject().put("page", page).put("cid", "0"))) {
            assertNull(key, WebBrowserMediaPolicy.bilibiliReturnTarget(JSONObject(item.toString()).put(key, value), selection, page))
        }
    }

    @Test fun explicitBilibiliButtonKeepsItsExactReadyPartAcrossPause() {
        val page="https://www.bilibili.com/video/BV1234567890/"
        val main=JSONObject().put("capture_identity","clicked:cid123").put("frame",page)
            .put("bilibili_enabled",true).put("bilibili_ready",true)
            .put("bilibili",JSONObject().put("page",page).put("cid","123"))
        val preview=JSONObject(main.toString()).put("capture_identity","preview").put("playing",true).put("fullscreen",true)
        assertSame(main,WebBrowserMediaPolicy.selectedCandidate(listOf(preview,main),"clicked:cid123"))
        main.put("playing",false)
        assertSame(main,WebBrowserMediaPolicy.selectedCandidate(listOf(preview,main),"clicked:cid123"))
        for (item in listOf(JSONObject(main.toString()).put("bilibili_ready",false),
            JSONObject(main.toString()).put("protected",true),JSONObject(main.toString()).put("bilibili_enabled",false),
            JSONObject(main.toString()).put("capture_identity","changed:cid456"),JSONObject(main.toString()).put("frame",page+"?p=2")))
            assertNull(WebBrowserMediaPolicy.selectedCandidate(listOf(item,preview),"clicked:cid123"))
    }
    @Test fun boundBilibiliPartWinsOverPlayingOrLargerPreviews() {
        val main = JSONObject().put("bilibili_enabled", true).put("bilibili", JSONObject())
            .put("width", 852).put("height", 480).put("playing", false)
        val preview = JSONObject().put("width", 3840).put("height", 2160).put("playing", true).put("fullscreen", true)
        assertSame(main, WebBrowserMediaPolicy.extractionCandidate(listOf(preview, main)))
        main.remove("bilibili")
        assertSame(preview, WebBrowserMediaPolicy.extractionCandidate(listOf(preview, main)))
        assertNull(WebBrowserMediaPolicy.extractionCandidate(emptyList()))
    }
    @Test fun legacyHandoffRequiresCaptureForTheCurrentVideo() {
        val page = "https://watch.example.test/view"
        val main = JSONObject().put("playing", true).put("blob", true).put("network_enabled", true)
            .put("width", 1280).put("height", 720)
        val manifest = JSONObject().put("kind", "hls").put("url", "https://media.example.test/current.m3u8")
        val preview = JSONObject().put("network_enabled", true).put("network", JSONArray().put(manifest))
        val current = WebBrowserMediaPolicy.extractionCandidate(listOf(preview, main))
        assertSame(main, current)
        assertFalse(WebBrowserMediaPolicy.legacyCaptureAvailable(page, current))
        main.put("network", JSONArray().put(JSONObject(manifest.toString()).put("kind", "segment")))
        assertFalse(WebBrowserMediaPolicy.legacyCaptureAvailable(page, current))
        main.put("network", JSONArray().put(manifest))
        assertTrue(WebBrowserMediaPolicy.legacyCaptureAvailable(page, current))
        main.put("protected", true)
        assertFalse(WebBrowserMediaPolicy.legacyCaptureAvailable(page, current))
    }
    @Test fun subscriptionPlaybackUsesOnlyItsOwnSecureOrigins() {
        for (host in listOf("www.netflix.com", "www.disneyplus.com", "www.primevideo.com", "www.max.com",
            "play.hbomax.com", "www.hulu.com", "www.paramountplus.com", "tv.apple.com")) {
            val origin = "https://$host"
            assertTrue(host, WebBrowserMediaPolicy.permitsKeys("$origin/watch/example", origin, null))
            for (bad in listOf("http://$host", "https://$host.evil.test", "https://user@$host", "https://$host:8443")) {
                assertFalse(bad, WebBrowserMediaPolicy.permitsKeys(origin, bad, null))
                assertFalse(bad, WebBrowserMediaPolicy.permitsKeys(bad, origin, null))
            }
            // Subscription sessions remain inside Gecko, never exported to the extractor.
            assertTrue(host, WebVideoSessionScope.domains(origin).isEmpty())
        }
        assertFalse(WebBrowserMediaPolicy.permitsKeys("https://www.netflix.com/watch/1", "https://www.disneyplus.com", null))
        assertFalse(WebBrowserMediaPolicy.permitsKeys("https://www.netflix.com/watch/1", "https://www.netflix.com", "https://other.test"))
    }
    @Test fun onlyLegacyFirstPartyNetflixDenialsCanBeReevaluated() {
        assertTrue(WebBrowserMediaPolicy.resetsLegacyDenial("https://www.netflix.com/watch/1", "https://www.netflix.com", null))
        assertFalse(WebBrowserMediaPolicy.resetsLegacyDenial("https://www.disneyplus.com", "https://www.disneyplus.com", null))
        assertFalse(WebBrowserMediaPolicy.resetsLegacyDenial("https://netflix.com.evil.test", "https://netflix.com.evil.test", null))
        assertFalse(WebBrowserMediaPolicy.resetsLegacyDenial("https://www.netflix.com", "https://other.test", null))
        assertFalse(WebBrowserMediaPolicy.resetsLegacyDenial("https://www.netflix.com", "https://www.netflix.com", "https://other.test"))
    }
    @Test fun emeStaysOnKnownHttpsFirstPartyOrigins() {
        assertTrue(WebBrowserMediaPolicy.permitsKeys("https://www.primevideo.com/detail/1", "https://www.primevideo.com", null))
        assertTrue(WebBrowserMediaPolicy.permitsKeys("https://tv.apple.com/", "https://tv.apple.com/", "https://tv.apple.com"))
        assertFalse(WebBrowserMediaPolicy.permitsKeys("https://disneyplus.com.evil/", "https://disneyplus.com.evil/", null))
        assertFalse(WebBrowserMediaPolicy.permitsKeys("https://www.hulu.com/", "https://other.test/", null))
        assertFalse(WebBrowserMediaPolicy.permitsKeys("http://www.hulu.com/", "https://www.hulu.com/", null))
        assertFalse(WebBrowserMediaPolicy.permitsKeys("https://www.hulu.com/", "https://www.hulu.com/", "https://unrelated.test"))
    }
    @Test fun cookieDomainGroupsAreExplicitAndDoNotMixAccounts() {
        assertEquals(listOf("weibo.com", "weibo.cn"), WebVideoSessionScope.domains("https://m.weibo.cn/detail/1"))
        assertEquals(listOf("douyin.com", "iesdouyin.com"), WebVideoSessionScope.domains("https://v.douyin.com/share"))
        assertEquals(listOf("twitter.com", "x.com"), WebVideoSessionScope.domains("https://x.com/i/status/12345"))
        assertEquals(listOf("facebook.com", "fb.watch"), WebVideoSessionScope.domains("https://fb.watch/example/"))
        assertEquals(listOf("instagram.com"), WebVideoSessionScope.domains("https://www.instagram.com/reel/example/"))
        assertEquals(listOf("nicovideo.jp", "nico.ms"), WebVideoSessionScope.domains("https://nico.ms/sm8628149"))
        for (url in listOf("https://weibo.com.evil/", "https://user@douyin.com/", "file:///youtube.com", "https://www.primevideo.com/"))
            assertTrue(WebVideoSessionScope.domains(url).isEmpty())
    }
}
