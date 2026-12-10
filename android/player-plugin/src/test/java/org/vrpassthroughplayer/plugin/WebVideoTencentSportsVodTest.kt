package org.vrpassthroughplayer.plugin

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class WebVideoTencentSportsVodTest {
    @Test fun replayKeepsItsMatchPageAndRequiresTheChosenVideoAndObservedSegment() {
        val id = "v3380i1i9ki"
        val match = "https://sports.qq.com/kbsweb/game.htm?mid=17459:4673292"
        val frame = "https://sports.qq.com/kbsweb/video-player.htm?vid=$id"
        val base = "https://cdn.example/hls/replay.m3u8"
        val playlist = "#EXTM3U\n#EXTINF:8,\nfirst.ts\n#EXT-X-ENDLIST\n"
        val data = JSONObject().put("page", "https://v.qq.com/x/page/$id.html").put("id", id)
            .put("filename", "replay.ts").put("revision", "aa12").put("full", true).put("clear", true)
            .put("width", 864).put("height", 486).put("duration", 8).put("playlist", playlist)
            .put("manifest_url", base).put("urls", JSONArray().put(base))
        val segment = JSONObject().put("kind", "segment").put("url", "https://cdn.example/hls/first.ts")
        val media = JSONObject().put("frame", frame).put("sports_owner", match).put("tencent", data)
            .put("tencent_enabled", true).put("tencent_ready", true).put("capture_identity", "selected")
            .put("width", 864).put("height", 486).put("duration", 8).put("blob", true)
            .put("network", JSONArray().put(segment))
        val page = WebVideoPage("tencent", id, match)
        assertEquals(page, WebVideoTencentCapture.page(match, media))
        assertNotNull(WebVideoTencentCapture.candidate(page, media))
        assertNull(WebVideoTencentCapture.page(match.replace("4673292", "4673293"), media))
        media.put("frame", frame.replace(id, "i1412ft5vao"))
        assertNull(WebVideoTencentCapture.page(match, media))
        media.put("frame", frame)
        segment.put("url", "https://cdn.example/hls/other.ts")
        assertNull(WebVideoTencentCapture.candidate(page, media))
    }
}
