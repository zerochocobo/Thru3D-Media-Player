package org.vrpassthroughplayer.plugin

import org.junit.Assert.*
import org.junit.Test

class FrameSequentialPreflightTest {
    private fun report(usable: Boolean = true, first: String = "left", width: Int = 1920, height: Int = 1080, rate: Int = 48000,
                       scale: Int = 1001, startUs: Long = 0, tagged: Boolean = false, reason: String = "") =
        """{"usable":$usable,"tagged":$tagged,"tag":"","first":"$first","width":$width,"height":$height,"fps_num":$rate,""" +
            """"fps_den":$scale,"start_us":$startUs,"frames":40,"read_bytes":900000,"codec":"h264","reason":"$reason"}"""

    @Test fun measuredGridBecomesThePairedPictureAndTheFilterDescription() {
        assertEquals(FrameSequentialPreflight.Result(3840, 1080, "start=0.000000:fps=48000/1001:first=left", false, false),
            FrameSequentialPreflight.parse(report()))
        assertEquals(FrameSequentialPreflight.Result(2560, 720, "start=0.041708:fps=120/1:first=right", true, true),
            FrameSequentialPreflight.parse(report(first = "right", width = 1280, height = 720, rate = 120, scale = 1, startUs = 41708, tagged = true)))
        // A transport stream's clock starts anywhere; an edit list can start just before zero.
        assertEquals("start=95443.717689:fps=60000/1001:first=left",
            FrameSequentialPreflight.parse(report(rate = 60000, startUs = 95_443_717_689))!!.spec)
        assertEquals("start=-0.020854:fps=48000/1001:first=left", FrameSequentialPreflight.parse(report(startUs = -20854))!!.spec)
    }
    @Test fun descriptionUsesOnlyWhatTheNativeSourceAccepts() {
        val allowed = "abcdefghijklmnopqrstuvwxyz0123456789=:/.-"
        for (text in listOf(report(), report(first = "right", startUs = -20854), report(rate = 7001, scale = 146, startUs = 359_999_999_999))) {
            val spec = FrameSequentialPreflight.parse(text)!!.spec
            assertTrue(spec, spec.length <= 96 && spec.all { it in allowed })
        }
    }
    @Test fun aFileOutsideTheRouteKeepsOrdinaryPlaybackAndSaysWhy() {
        val reasons = mutableListOf<String>()
        assertNull(FrameSequentialPreflight.parse(report(usable = false, reason = "variable frame rate"), reasons::add))
        assertEquals(listOf("variable frame rate"), reasons)
    }
    @Test fun implausibleReportsAreRejected() {
        for (text in listOf(report(width = 3840, height = 2160), report(width = 1919), report(height = 0), report(rate = 0), report(scale = 0),
            report(rate = 5), report(rate = 1000), report(first = "both"), report(startUs = 400_000_000_000), """{"usable":true}""")) {
            assertTrue(text, runCatching { FrameSequentialPreflight.parse(text) }.isFailure)
        }
    }
    @Test fun failedInspectionKeepsOrdinaryPlayback() {
        val failures = mutableListOf<Throwable>()
        val unreadable = IllegalStateException("Stereo preflight source open failed: -5")
        assertNull(FrameSequentialPreflight.inspect({ throw unreadable }, failures::add))
        assertNull(FrameSequentialPreflight.inspect({ report(width = 4096) }, failures::add))
        assertNull(FrameSequentialPreflight.inspect({ "not json" }, failures::add))
        assertSame(unreadable, failures.first())
        assertEquals(3, failures.size)
    }
}
