package org.vrpassthroughplayer.plugin

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class RelaunchActivityTest {
    @Test fun picoRestartsThroughTheHelper() {
        assertTrue(RelaunchActivity.preferred("PICO", "Pico", ""))
        assertTrue(RelaunchActivity.preferred("Pico", null, null))
    }

    @Test fun otherHeadsetsKeepGodotsRestart() {
        assertFalse(RelaunchActivity.preferred("Oculus", "oculus", ""))
        assertFalse(RelaunchActivity.preferred(null, null, null))
    }

    @Test fun theDebugPropertyOverridesTheDevice() {
        assertTrue(RelaunchActivity.preferred("Oculus", "oculus", "1"))
        assertFalse(RelaunchActivity.preferred("PICO", "Pico", "0"))
    }
}
