package org.vrpassthroughplayer.plugin

import org.junit.Assert.*
import org.junit.Test

class StarvedPlaybackTest {
    private val step = 250_000_000L
    /** Plays [seconds] from [from], waiting where [waits] says, and returns the second it was called starving, or -1. */
    private fun run(seconds: Int, epoch: (Double) -> Long = { 1 }, waits: (Double) -> Boolean): Double {
        val watch = StarvedPlayback()
        var at = 1_000_000_000L
        for (i in 0 until seconds * 4) {
            if (watch.observe(at, waits(i / 4.0), epoch(i / 4.0))) return i / 4.0
            at += step
        }
        return -1.0
    }

    @Test fun waitsAgainAndAgainAreStarving() {
        // US8Z8X66: 17 waits, 26 of 92 seconds.
        val found = run(92) { it % 5.4 < 1.5 && it > 6 }
        assertTrue("$found", found in 10.0..25.0)
    }
    @Test fun aFilmThatPlaysIsLeftAlone() {
        assertEquals(-1.0, run(7200) { false }, 0.0)
        assertEquals("the start", -1.0, run(600) { it < 4.5 }, 0.0)
        assertEquals("one long wait", -1.0, run(600) { it in 60.0..90.0 }, 0.0)
        assertEquals("a short wait now and then", -1.0, run(3600) { it % 300 in 100.0..102.0 }, 0.0)
        assertEquals("three blinks", -1.0, run(600) { it % 30 in 10.0..10.5 }, 0.0)
    }
    @Test fun jumpsByTheUserDoNotCount() {
        // A jump every ten seconds, each with three seconds of filling up.
        assertEquals(-1.0, run(600, { (it / 10).toLong() }) { it % 10 < 3 }, 0.0)
        // A wait that was there when the jump came belongs to it as well.
        assertEquals(-1.0, run(600, { ((it + 1) / 20).toLong() }) { it % 20 >= 18.75 || it % 20 < 3 }, 0.0)
    }
    @Test fun aSleepingHeadsetWasNotWaiting() {
        val watch = StarvedPlayback()
        var at = 1_000_000_000L
        assertFalse(watch.observe(at, false, 1))
        for (i in 0 until 3) {
            at += 6_000_000_000L; assertFalse(watch.observe(at, false, 1))
            at += step; assertFalse(watch.observe(at, true, 1))
            at += 8 * 3600_000_000_000L; assertFalse("asleep for hours", watch.observe(at, true, 1))
            at += step; watch.observe(at, false, 1)
        }
    }
}
