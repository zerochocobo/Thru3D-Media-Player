package org.vrpassthroughplayer.plugin

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class WindowArrivalTest {
    @Test fun hiddenSoonAfterOpeningIsTheSystem() {
        val arrival = WindowArrival().apply { opened(1_000) }
        assertTrue(arrival.early(1_490)) // PICO 4
        assertTrue(arrival.early(3_760)) // PICO 4 Ultra
        assertTrue(arrival.callBack(4_160))
    }

    @Test fun laterTheUserLeftIt() = assertFalse(WindowArrival().apply { opened(1_000) }.early(7_001))

    @Test fun withoutTheFirstCallNothingIsDone() { // Quest and PICO OS 6 never send it
        val arrival = WindowArrival()
        assertFalse(arrival.early(0))
        assertFalse(arrival.callBack(0))
    }

    @Test fun threeCallsAndThenNoMoreUntilTheNextOpening() {
        val arrival = WindowArrival().apply { opened(0) }
        repeat(3) { assertTrue(arrival.callBack(3_000L + it)) }
        assertFalse(arrival.callBack(3_010))
        arrival.opened(5_000)
        assertTrue(arrival.callBack(5_400))
    }

    @Test fun noCallThatAndroidWouldRefuse() = assertFalse(WindowArrival().apply { opened(0) }.callBack(9_001))
}
