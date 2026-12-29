package org.vrpassthroughplayer.plugin

import org.junit.Assert.*
import org.junit.Test

class PcRadioTest {
    private val high = 3
    private val low = 4

    @Test fun aStreamHoldsBothModesAndLetsBothGo() {
        val held = mutableListOf<Int>()
        val radio = PcRadio { mode: Int -> held += mode; { held -= mode } }
        assertEquals("high_perf=true low_latency=true", radio.hold())
        assertEquals(listOf(high, low), held)
        // A second start without a stop in between must not leave a lock behind.
        radio.hold()
        assertEquals(listOf(high, low), held)
        radio.release()
        radio.release()
        assertTrue(held.isEmpty())
    }

    @Test fun aRefusedLockKeepsTheOtherOneAndNeverThrows() {
        val held = mutableListOf<Int>()
        val radio = PcRadio { mode: Int ->
            if (mode == high) throw UnsupportedOperationException("too many locks")
            held += mode;
            { held -= mode; throw RuntimeException("already gone") }
        }
        assertEquals("high_perf=false low_latency=true", radio.hold())
        assertEquals(listOf(low), held)
        radio.release()
        assertTrue(held.isEmpty())
    }
}
