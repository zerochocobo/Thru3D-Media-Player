package org.vrpassthroughplayer.plugin

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class WindowPairingTest {
    private fun grid(first: String) = FrameSequentialPreflight.parse(
        """{"usable":true,"tagged":false,"width":1920,"height":1080,"fps_num":48000,"fps_den":1001,"start_us":21333,"first":"$first"}""")!!

    @Test fun theFirstEyeCanBeExchanged() {
        assertEquals("start=0.021333:fps=48000/1001:first=left", WindowPairing.spec(grid("left"), false))
        assertEquals("start=0.021333:fps=48000/1001:first=right", WindowPairing.spec(grid("left"), true))
        assertEquals("start=0.021333:fps=48000/1001:first=right", WindowPairing.spec(grid("right"), false))
        assertEquals("start=0.021333:fps=48000/1001:first=left", WindowPairing.spec(grid("right"), true))
    }

    @Test fun onlyFilmsThatCouldAlternateAreLookedInto() {
        fun could(codec: String = "h264", container: String = "", fps: Double = 47.952, width: Int = 1920, height: Int = 1080) = WindowPairing.couldAlternate(codec, container, fps, width, height)
        assertTrue(could() && could("hevc", "mono", 120.0, 1280, 720))
        assertFalse(could(fps = 23.976) || could(fps = 0.0) || could(codec = "av1") || could(container = "sbs2l") || could(width = 3840, height = 2160))
    }

    @Test fun readAheadLeavesMemoryToTheHeadset() {
        val gib = 1L shl 30
        assertEquals(64, WindowPairing.cacheMiB(4 * gib, true))
        assertEquals(64, WindowPairing.cacheMiB(gib - 1, false))
        assertEquals(128, WindowPairing.cacheMiB(gib, false))
        assertEquals(256, WindowPairing.cacheMiB(gib * 3 / 2, false))
    }

    /** window_player.cpp counts on this order. */
    @Test fun routesKeepTheirNumbers() =
        assertEquals("ORDINARY MVC_MKV MVC_TS SEQUENTIAL", WindowPairing.Kind.entries.joinToString(" "))
}
