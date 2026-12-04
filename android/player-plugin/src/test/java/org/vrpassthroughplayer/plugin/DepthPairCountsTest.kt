package org.vrpassthroughplayer.plugin

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class DepthPairCountsTest {
    @Test fun signedGapsAreCountedApart() {
        val counts = DepthPairCounts()
        listOf(0L, 0L, 1L, 2L, -1L, -3L, null).forEach { counts.add(it) }
        assertEquals(7L, counts.frames)
        assertEquals(2L, counts.same); assertEquals(2L, counts.older); assertEquals(2L, counts.newer); assertEquals(1L, counts.none)
        assertEquals(2L, counts.behindMax); assertEquals(3L, counts.aheadMax)
        // the earlier meaning: a later map counts as 0 behind, frames without a map are left out
        assertEquals(3.0 / 6.0, counts.behindAverage!!, 1e-9)
        assertEquals("pair_same=2 pair_old=2 pair_new=2 pair_none=1 ahead_max=3", counts.fields())
    }

    @Test fun resetStartsAnEmptyWindow() {
        val counts = DepthPairCounts()
        counts.add(4L); counts.add(-2L); counts.reset()
        assertEquals(0L, counts.frames); assertEquals(0L, counts.behindMax); assertEquals(0L, counts.aheadMax)
        assertNull(counts.behindAverage)
        counts.add(null)
        assertNull(counts.behindAverage)
    }
}
