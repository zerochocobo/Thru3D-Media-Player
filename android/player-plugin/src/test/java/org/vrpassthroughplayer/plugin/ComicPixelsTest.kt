package org.vrpassthroughplayer.plugin

import org.junit.Assert.*
import org.junit.Test

class ComicPixelsTest {
    @Test fun aStripKeepsItsWidthHoweverLongItIs() {
        assertEquals(800 to 20000, ComicPixels.size(800, 20000, 1024, true))
        assertEquals(1024 to 20480, ComicPixels.size(1600, 32000, 1024, true))
        // Beside one another the height decides.
        assertEquals(1000 to 1500, ComicPixels.size(2000, 3000, 1500, false))
        assertEquals(700 to 1000, ComicPixels.size(700, 1000, 1500, false))
    }

    @Test fun neverMorePixelsThanTheLimitNorNone() {
        val (width, height) = ComicPixels.size(4096, 65535, 4096, true)
        assertTrue(width.toLong() * height <= 64L * 1024 * 1024 + 65535 && width > 900)
        assertEquals(1, ComicPixels.size(2, 65000, 64, false).first)
        for (bad in listOf(0 to 10, 10 to 0, 70000 to 10)) assertTrue(runCatching { ComicPixels.size(bad.first, bad.second, 512, true) }.isFailure)
        assertTrue(runCatching { ComicPixels.size(100, 100, 8, true) }.isFailure)
    }
}
