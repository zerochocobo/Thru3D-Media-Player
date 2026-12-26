package org.vrpassthroughplayer.plugin

import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class PcTrailTest {
    @get:Rule val folder = TemporaryFolder()

    @Test fun streamAudioSeparatesMissingPacketsSilenceAndFailedOutput() {
        val dir = folder.root
        val history = PcTrail { true }
        val trace = history.begin(dir, 5, "start")!!
        fun sample(ms: Long, bytes: Int, decoded: Int, nonzero: Int, written: Int, failures: Int = 0) {
            val stats = IntArray(17)
            stats[2] = written
            stats[11] = bytes
            stats[13] = decoded
            stats[14] = nonzero
            stats[15] = failures
            stats[16] = if (failures == 0) 0 else -899
            trace.audio(stats, ms)
        }
        trace.audio(IntArray(13), 0)
        sample(0, Int.MAX_VALUE, 0, 0, 0)
        sample(100, Int.MAX_VALUE, 0, 0, 0)
        sample(3000, Int.MAX_VALUE, 0, 0, 0)
        sample(6000, Int.MIN_VALUE, 0, 0, 0)
        sample(9000, 1, 1, 0, 1)
        sample(12000, 2, 2, 1, 1, 1)
        sample(15000, 3, 3, 2, 2, 1)
        sample(18000, 4, 4, 3, 3, 1)
        sample(21000, 5, 5, 4, 4, 2)
        trace.checkpoint(dir)
        val audio = PcTrail { true }.section(dir).lines().filter { "audio state=" in it }
        assertEquals(listOf("no_data","no_decode","silent","no_write","writing","writing"),
            audio.map { it.substringAfter("state=").substringBefore(' ') })
        assertTrue("bytes=1 " in audio[1])
        assertTrue("written=0 failures=1 last_error=-899" in audio[3])
        assertTrue("written=1 failures=2" in audio.last())
    }

    @Test fun inFlightAndFinishedRequestsSurviveLogcatRotation() {
        val dir = folder.root
        val history = PcTrail { true }
        val trace = history.begin(dir, 8, "repair")!!
        trace.note("request stage=wait_pin")
        assertTrue(history.section(dir).contains("epoch=8"))
        trace.note("request_failed stage=wait_pin reason=cancelled")
        trace.note("skip stage=cleanup reason=cancelled")
        trace.checkpoint(dir)
        val restored = PcTrail { true }.section(dir)
        assertEquals(history.section(dir),restored)
        assertTrue(restored.contains("begin op=repair"))
        assertTrue(restored.indexOf("request_failed") in 0 until restored.indexOf("skip stage=cleanup"))
    }

    @Test fun disabledAndClearedHistoryCannotBeRepublishedByLateCallbacks() {
        val dir = folder.root
        var enabled = true
        val history = PcTrail { enabled }
        val trace = history.begin(dir,1,"probe")!!
        trace.checkpoint(dir)
        enabled = false
        assertNull(history.begin(dir,2,"pair"))
        assertEquals("",history.section(dir))
        history.clear(dir)
        enabled = true
        trace.note("late reply")
        trace.checkpoint(dir)
        assertEquals("", history.section(dir))
        assertEquals("", PcTrail { true }.section(dir))
    }

    @Test fun historyIsBoundedAndFilesystemErrorsAreNonFatal() {
        val history = PcTrail { true }
        val dir = folder.root
        val trace = history.begin(dir,3,"scan")!!
        repeat(300) { trace.note("step=$it") }
        trace.checkpoint(folder.newFile())
        trace.checkpoint(dir)
        val rows = PcTrail { true }.section(dir).trim().lines()
        assertEquals(193,rows.size)
        assertTrue(rows[1].endsWith("step=108"))
        assertTrue(rows.last().endsWith("step=299"))
    }

    @Test fun cancelledHandshakeDoesNotLogPinAddressOrQuery() {
        val dir = folder.root
        val history = PcTrail { true }
        val trace = history.begin(dir,4,"secret-input")!!
        val host = PcHost("192.168.11.250",47989,null,trace)
        host.abortRequest()
        assertNull(host.exchange("/pair","uniqueid=sample-id&clientchallenge=private-value","",5000,"",null))
        assertNull(host.exchange("/unpair","test-pin=9876","",5000,"",null))
        assertEquals("client_challenge",host.stage)
        val report = history.section(dir)
        assertTrue(report.contains("skip stage=client_challenge"))
        assertTrue(report.contains("skip stage=cleanup"))
        for (secret in listOf("secret-input","192.168.11.250","sample-id","private-value","9876")) {
            assertFalse(report.contains(secret))
        }
    }
}
