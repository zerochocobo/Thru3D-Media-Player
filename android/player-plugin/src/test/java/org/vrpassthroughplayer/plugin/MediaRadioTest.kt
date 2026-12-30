package org.vrpassthroughplayer.plugin

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class MediaRadioTest {
    private var now = 1_000L
    private val waiting = mutableListOf<Pair<Long, () -> Unit>>()
    private var held = 0
    private var taken = 0
    private val lines = mutableListOf<String>()
    private var refuse = false
    private val radio = MediaRadio({
        if (refuse) throw UnsupportedOperationException("too many locks")
        held++; taken++; { held-- }
    }, { delay, task -> waiting += (now + delay) to task }, { now }, { lines += it })

    /** Runs what is due, in order, up to [ms] from now. */
    private fun pass(ms: Long = 0) {
        val end = now + ms
        while (true) {
            val next = waiting.filter { it.first <= end }.minByOrNull { it.first } ?: break
            waiting.remove(next); now = maxOf(now, next.first); next.second()
        }
        now = end
    }

    @Test fun aFilmHoldsTheLockUntilItsSourceIsClosed() {
        val film = Any(); val next = Any()
        radio.reading(film, true); radio.reading(film, true); pass()
        assertEquals(1, held); assertEquals("held", radio.state)
        // The next film opens before the last one has finished closing.
        radio.reading(next, true); radio.reading(film, false); radio.reading(film, false); pass()
        assertEquals(1, held); assertEquals(1, taken)
        radio.reading(next, false); pass()
        assertEquals(0, held); assertEquals("off", radio.state)
        assertEquals(listOf("wifi_lock=held films=1", "wifi_lock=off films=0"), lines)
    }

    @Test fun browsingHoldsItForAWhileAfterTheLastRequest() {
        repeat(50) { radio.browsing() }
        assertEquals("A burst is one task", 1, waiting.size)
        pass(); assertEquals(1, held)
        pass(MediaRadio.BROWSE_MS - 1000); radio.browsing(); pass()
        pass(MediaRadio.BROWSE_MS - 1000); assertEquals(1, held)
        pass(2000); assertEquals(0, held)
        assertTrue("Nothing keeps ticking", waiting.isEmpty())
        assertEquals(1, taken)
    }

    @Test fun aSleepingHeadsetLetsGoAndTakesItBack() {
        val film = Any()
        radio.reading(film, true); pass()
        radio.foreground(false); pass(); assertEquals(0, held)
        radio.browsing(); pass(); assertEquals(0, held)
        radio.foreground(true); pass(); assertEquals(1, held)
        radio.reading(film, false); radio.foreground(false); pass(60_000); assertEquals(0, held)
    }

    @Test fun aRefusedLockIsRecordedAndNeverThrows() {
        refuse = true
        val film = Any()
        radio.reading(film, true); radio.browsing(); pass()
        assertEquals("refused", radio.state); assertEquals(1, lines.size)
        radio.reading(film, false); pass(60_000)
        assertEquals(0, held)
    }

    @Test fun newerSystemsOnlyWhereThePausesWereSeen() {
        assertTrue(MediaRadio.wanted(29, "PICOA8110")); assertTrue(MediaRadio.wanted(33, "anything"))
        assertFalse(MediaRadio.wanted(34, "eureka")); assertFalse(MediaRadio.wanted(36, ""))
        assertTrue(MediaRadio.wanted(36, "swan"))
        assertEquals("unused", MediaRadio.state())
    }
}
