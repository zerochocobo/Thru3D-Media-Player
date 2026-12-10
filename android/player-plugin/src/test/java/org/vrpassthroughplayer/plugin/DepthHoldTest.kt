package org.vrpassthroughplayer.plugin

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class DepthHoldTest {
    @Test fun fastHeadsetKeepsTheShortLimit() {
        val hold = DepthHold()
        for (latency in listOf(0.0, 28.0, 40.0)) { assertTrue(hold.holds(latency)); assertEquals(80L, hold.limitMs(latency)) }
    }

    @Test fun slowHeadsetKeepsWaitingForItsOwnMap() {
        val hold = DepthHold()
        // PICO 4 (60-90 ms) and Quest 2 (85-101 ms): the wait never switches off around the average.
        for (latency in listOf(60.0, 71.9, 72.1, 90.0, 101.0)) {
            assertTrue(hold.holds(latency))
            assertTrue(hold.limitMs(latency) >= latency * 1.5)
        }
        assertEquals(140L, hold.limitMs(70.0))
        assertEquals(160L, hold.limitMs(101.0))
    }

    @Test fun tooSlowPublishesAtOnce() {
        val hold = DepthHold()
        assertFalse(hold.holds(144.0)); assertFalse(hold.holds(1743.0))
    }

    @Test fun debugOverrideIsOneLimitAndZeroTurnsItOff() {
        assertFalse(DepthHold(0L).enabled); assertFalse(DepthHold(0L).holds(1.0))
        val old = DepthHold(80L)
        assertTrue(old.holds(71.9)); assertFalse(old.holds(72.1)); assertEquals(80L, old.limitMs(71.9))
    }

    @Test fun waitingFramesKeepTheirSpacing() {
        // 60 fps: the frame behind a held one goes out 15 ms later, on its own refresh of a 72 Hz display.
        assertEquals(15_014_999L, DepthHold.paceNs(16_683_333L))
        // 24 and 30 fps come in further apart than a refresh lasts: 20 ms is spacing enough.
        assertEquals(19_800_000L, DepthHold.paceNs(41_708_000L)); assertEquals(19_800_000L, DepthHold.paceNs(33_366_000L))
        // A pause or a seek between two frames is not a spacing to keep.
        assertEquals(19_800_000L, DepthHold.paceNs(3_000_000_000L)); assertEquals(0L, DepthHold.paceNs(-5L))
    }
}
