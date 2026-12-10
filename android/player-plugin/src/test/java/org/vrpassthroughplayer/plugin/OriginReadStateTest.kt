package org.vrpassthroughplayer.plugin

import org.junit.Assert.assertEquals
import org.junit.Test

class OriginReadStateTest {
    @Test fun aRequestWithoutHeadersStaysWaitingAndAgesWithoutBytes() {
        var now = 1_000_000_000L
        val state = OriginReadState { now }
        assertEquals(-1L, state.snapshot()["origin_idle_ms"])
        state.requestStarted(2_433_636_892L)
        now += 20_000_000_000L
        val waiting = state.snapshot()
        assertEquals(1L, waiting["origin_waiting"]); assertEquals(20_000L, waiting["origin_request_age_ms"])
        assertEquals(-1L, waiting["origin_idle_ms"]); assertEquals(2_433_636_892L, waiting["origin_offset"])
        state.requestEnded(206); state.bytesRead()
        now += 10_000_000_000L
        val stalled = state.snapshot()
        assertEquals(0L, stalled["origin_waiting"]); assertEquals(206L, stalled["origin_status"])
        assertEquals(10_000L, stalled["origin_idle_ms"])
        // A body that stops midway: no request is waiting, a reader is.
        assertEquals(0L, stalled["origin_reading"])
        state.bodyReadStarted()
        assertEquals(1L, state.snapshot()["origin_reading"]); assertEquals(0L, state.snapshot()["origin_waiting"])
        state.bodyReadEnded()
        assertEquals(0L, state.snapshot()["origin_reading"])
    }
}
