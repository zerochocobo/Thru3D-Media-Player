package org.vrpassthroughplayer.plugin

import org.junit.Assert.assertEquals
import org.junit.Test

class LiveCaptionMeterTest {
    private val meter = LiveCaptionMeter()
    private fun value(name: String) = meter.report().getLong(name)

    @Test fun nothingHeardYet() {
        assertEquals(-1, value("load_ms"))
        listOf("runs", "heard_ms", "work_ms", "lines", "delay_ms", "longest_delay_ms", "losses", "lost_ms", "gaps")
            .forEach { assertEquals(it, 0, value(it)) }
    }

    @Test fun addsUpRunsAndKeepsTheSlowest() {
        meter.loaded(640)
        meter.recognized(350, 20, 0); meter.recognized(360, 240, 1); meter.recognized(600, 400, 2)
        assertEquals(640, value("load_ms")); assertEquals(3, value("runs"))
        assertEquals(1310, value("heard_ms")); assertEquals(660, value("work_ms")); assertEquals(400, value("longest_work_ms"))
        // Silent runs do not make the wait for a line look shorter.
        assertEquals(3, value("lines")); assertEquals(800, value("delay_ms")); assertEquals(1000, value("longest_delay_ms"))
    }

    @Test fun lostSoundAndInterruptionsAreToldApart() {
        meter.lost(2900); meter.lost(3000); meter.interrupted()
        assertEquals(2, value("losses")); assertEquals(5900, value("lost_ms")); assertEquals(1, value("gaps"))
    }
}
