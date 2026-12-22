package org.vrpassthroughplayer.plugin

import org.junit.Assert.*
import org.junit.Test

class BilibiliAdaptiveSizeTest {
    @Test fun onlyDirectBilibiliVideos() {
        val url = "https://www.bilibili.com/video/BV1TQ2ABMET1/"
        assertTrue(BilibiliAdaptiveSize.videoPage(url))
        assertTrue(BilibiliAdaptiveSize.videoPage(url + "?p=2"))
        for (other in listOf("https://www.youtube.com/watch?v=ZUAUn-o2cYE", "https://www.bilibili.com/",
            "https://www.bilibili.com/bangumi/play/ep123", "https://www.bilibili.com/list/watchlater?oid=1",
            "https://example.org/?page=$url", url.replace(".com/", ".com.example.org/"),
            url.replace("www.", "m."), url.replace("https:", "http:"), url + "other")) {
            assertFalse(other, BilibiliAdaptiveSize.videoPage(other))
        }
    }

    @Test fun only8kOnTheTestedDeviceWithGeckoAdaptiveDefaults() {
        fun allowed(model: String = "Quest 3", mime: String = "video/av01", width: Int = 8192, height: Int = 4096,
                    maxWidth: Int = 1920, maxHeight: Int = 1080) =
            BilibiliAdaptiveSize.candidate(model, mime, width, height, maxWidth, maxHeight)
        assertTrue(allowed())
        assertTrue(allowed(mime = "video/hevc", width = 7680, height = 3840))
        assertTrue(allowed(width = 7680, height = 4320))
        for (device in listOf("Quest 2", "Quest 3S", "Quest Pro", "PICO 4")) assertFalse(allowed(model = device))
        for (codec in listOf("video/avc", "video/x-vnd.on2.vp9", "audio/mp4a-latm")) assertFalse(allowed(mime = codec))
        assertFalse(allowed(width = 4096, height = 2048))
        assertFalse(allowed(width = 6144))
        assertFalse(allowed(height = 2160))
        assertFalse(allowed(height = 8192))
        assertFalse(allowed(maxWidth = 8192))
        assertFalse(allowed(maxHeight = 0))
    }
}
