package org.vrpassthroughplayer.plugin

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class OriginalCaptureFrameTest {
    @Test
    fun blackGridIsAFailedSystemFrame() {
        assertTrue(OriginalCapture.uniformPixels(IntArray(1024) { 0xFF000000.toInt() }))
    }

    @Test
    fun anyDifferingSampleKeepsTheSystemFrame() {
        assertFalse(OriginalCapture.uniformPixels(IntArray(1024) { if (it == 700) 0xFF010000.toInt() else 0xFF000000.toInt() }))
    }

    private val eightK = 8192L * 4096
    private val mb = 1024L * 1024

    @Test
    fun aStillNeverOpensASecondHardwareDecoderWithoutTheMemoryForIt() {
        // An 8K film with AI passthrough on Quest 3 left 1290 MB (2026-12-28); the system's decoder took over 1100.
        assertEquals(StillDecoder.SOFTWARE_KEYFRAME, StillDecoder.choose(eightK, false, 1290 * mb))
        assertEquals(StillDecoder.SOFTWARE_KEYFRAME, StillDecoder.choose(eightK, false, 2000 * mb))
        assertEquals(StillDecoder.SYSTEM, StillDecoder.choose(eightK, false, 3850 * mb))
        assertEquals("a 4K film leaves room", StillDecoder.SYSTEM, StillDecoder.choose(3840L * 2160, false, 1290 * mb))
    }

    @Test
    fun aPausedStillIsTheShownPictureWhileItsReferencesFit() {
        assertEquals(StillDecoder.SOFTWARE, StillDecoder.choose(eightK, true, 1290 * mb))
        assertEquals("not at the cost of the player", StillDecoder.SOFTWARE_KEYFRAME, StillDecoder.choose(eightK, true, 700 * mb))
    }

    @Test
    fun aStillIsHalfSizedOnlyWhereItsFullPictureWouldLeaveThePlayerShort() {
        assertEquals(2, StillDecoder.divide(eightK, StillDecoder.SOFTWARE_KEYFRAME, 510 * mb))
        assertEquals(1, StillDecoder.divide(eightK, StillDecoder.SOFTWARE_KEYFRAME, 1290 * mb))
        assertEquals(1, StillDecoder.divide(3840L * 2160, StillDecoder.SYSTEM, 600 * mb))
    }

    @Test
    fun anUnknownSizeOrMemoryKeepsTheSystemDecoder() {
        assertEquals(StillDecoder.SYSTEM, StillDecoder.choose(0, false, 100 * mb))
        assertEquals(StillDecoder.SYSTEM, StillDecoder.choose(eightK, true, 0))
    }
}
