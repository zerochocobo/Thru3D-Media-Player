package org.vrpassthroughplayer.plugin

import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class SystemVideoPostProcessingTest {
    // Lines from Space Pro logs UY78PK7T and PEPNW2B9 (2026-12).
    private val log = listOf(
        "12-05 22:59:06.223 19825 21804 I QuestMpvSource: Decoder options priority=0,operating_rate=30",
        "12-05 22:59:06.269 19825 21850 I MediaPostProcPolicy: postproc policy result package=com.wapok.thru3d uid=10167 pid=19825 allowed=0x0 frcInterp=0 reason=global_features_disabled",
        "12-05 23:13:21.243 20101 25152 I MediaPostProcPolicy: skip postproc policy query package=com.wapok.thru3d uid=10167 pid=20101 component=c2.qti.hevc.decoder mime=video/hevc 8192x4096 fps=0.00 reason=unsupported_resolution",
        "--------- beginning of main",
        "12-03 10:00:00.000  4193  4200 I MediaPostProcPolicy: postproc policy result package=com.wapok.thru3d uid=10159 pid=4193 allowed=0x0 frcInterp=0 reason=app_features_disabled"
    ).joinToString("\n")
    private val saved = SystemVideoPostProcessing.logcat
    private val savedEnabled = SystemVideoPostProcessing.enabled

    @After fun restore() {
        SystemVideoPostProcessing.logcat = saved
        SystemVideoPostProcessing.enabled = savedEnabled
    }

    @Test fun decisionsKeepReasonSizeAndRateWithoutAppIdentity() {
        val rows = SystemVideoPostProcessing.decisions(log)
        assertEquals(3, rows.size)
        assertEquals("12-05 22:59:06 postproc policy result allowed=0x0 frcInterp=0 reason=global_features_disabled", rows[0])
        assertEquals("12-05 23:13:21 skip postproc policy query component=c2.qti.hevc.decoder mime=video/hevc 8192x4096 fps=0.00 reason=unsupported_resolution", rows[1])
        assertTrue(rows.none { it.contains("uid=") || it.contains("pid=") || it.contains("package=") })
    }

    @Test fun sectionMergesKeptAndBufferedDecisionsOldestFirst() {
        SystemVideoPostProcessing.enabled = true
        SystemVideoPostProcessing.keep(log)
        // The buffer has rolled over: only a newer decision is left in it.
        SystemVideoPostProcessing.logcat = { "12-06 09:00:00.000 1 2 I MediaPostProcPolicy: postproc policy result package=x uid=1 pid=1 allowed=0x1 frcInterp=1 reason=ok" }
        val section = SystemVideoPostProcessing.section()
        assertTrue(section.startsWith("== PICO system video enhancement"))
        val rows = section.lines().filter { it.matches(Regex("""^\d\d-\d\d .*""")) }
        assertEquals(listOf("12-03", "12-05", "12-05", "12-06"), rows.map { it.take(5) })
        assertTrue(section.contains("allowed=0x1 frcInterp=1 reason=ok"))
    }

    @Test fun nothingOffPico() {
        SystemVideoPostProcessing.enabled = false
        var read = false
        SystemVideoPostProcessing.logcat = { read = true; log }
        assertEquals("", SystemVideoPostProcessing.section())
        SystemVideoPostProcessing.capture()
        assertFalse(read)
    }
}
