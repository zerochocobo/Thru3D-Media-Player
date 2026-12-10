package org.vrpassthroughplayer.plugin

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class WebBrowserTencentSportsTest {
    private val page = "https://sports.qq.com/kbsweb/game.htm?mid=17459:4673294"
    private val frame = "https://sports.qq.com/kbsweb/live-player.htm?mid=17459%3A4673294&pid=377695"
    private val stream = "https://txycdn5.video.qq.com/1398493901.m3u8?drmtype=0"
    private fun item(frameUrl: String = frame, vararg addresses: String) = JSONObject()
        .put("sports_player", true).put("sports_owner", page).put("capture_identity", "chosen")
        .put("width", 960).put("height", 540).put("network_epoch", 2).put("network_enabled", true).put("frame", frameUrl)
        .put("network", JSONArray().apply { for (address in addresses) put(JSONObject().put("url", address)
            .put("kind", if (address.contains(".mp4")) "file" else "hls").put("at", System.currentTimeMillis())) })

    @Test fun currentMatchAndSingleClearRenditionRequired() {
        val current = item(frame, stream)
        assertEquals(stream, WebBrowserTencentSports.resource(current, page)?.getString("url"))
        assertSame(current, WebBrowserMediaPolicy.selectedCandidate(listOf(current), "chosen"))
        assertNull(WebBrowserTencentSports.resource(current, page.replace("4673294", "4673292")))
        assertNull(WebBrowserTencentSports.resource(current, page.replace("sports.qq.com", "sports.qq.com.example")))
        assertNull(WebBrowserTencentSports.resource(item(frame, stream, stream.replace("3901", "3902")), page))
        assertNull(WebBrowserTencentSports.resource(item(frame, stream.replace("drmtype=0", "drmtype=1")), page))
        assertNull(WebBrowserTencentSports.resource(item(frame, stream.replace(".video.qq.com", ".example")), page))
        assertNull(WebBrowserTencentSports.resource(current.put("protected", true), page))
        assertNull(WebBrowserMediaPolicy.selectedCandidate(listOf(current), "chosen"))
    }

    @Test fun replayDoesNotAdvertiseLivePlayback() {
        val replay = "https://sports.qq.com/kbsweb/video-player.htm?vid=v3380i1i9ki"
        val file = "https://omex.tc.qq.com/current.mp4"
        assertNull(WebBrowserTencentSports.resource(item(replay, file), page))
        assertNull(WebBrowserTencentSports.resource(item(replay, stream), page))
        assertNull(WebBrowserTencentSports.resource(item(replay.replace("video-player", "other"), file), page))
    }

    @Test fun bindsVodToTheCurrentClipOrAnOfficialReplayFrame() {
        val clip = "https://v.sports.qq.com/#/page/i1412ft5vao"
        val replay = "https://sports.qq.com/kbsweb/video-player.htm?vid=v3380i1i9ki&covers=demo"
        assertEquals("i1412ft5vao", WebBrowserTencentSports.vodId(clip))
        assertEquals("v3380i1i9ki", WebBrowserTencentSports.vodId(replay))
        assertTrue(WebBrowserTencentSports.ownsVodFrame(clip, clip, clip.substringBefore('#'), true))
        assertTrue(WebBrowserTencentSports.ownsVodFrame(page, replay, replay, false))
        assertFalse(WebBrowserTencentSports.ownsVodFrame(clip.replace("i1412ft5vao", "x1111111111"), clip, clip, true))
        assertFalse(WebBrowserTencentSports.ownsVodFrame(page, replay, replay.replace("v3380i1i9ki", "x1111111111"), false))
        assertFalse(WebBrowserTencentSports.ownsVodFrame(page, replay, replay, true))
        assertFalse(WebBrowserTencentSports.ownsVodFrame(page, clip, clip, false))
        assertFalse(WebBrowserTencentSports.ownsVodFrame(page.replace(".qq.com", ".qq.com.example"), replay, replay, false))
        assertNull(WebBrowserTencentSports.vodId(replay + "&vid=v3380i1i9ki"))
    }
}
