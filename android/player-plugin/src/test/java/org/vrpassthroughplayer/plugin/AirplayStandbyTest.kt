package org.vrpassthroughplayer.plugin

import org.junit.Assert.*
import org.junit.Test

class AirplayStandbyTest {
    @Test fun takenOffWithNobodySendingItStopsOnceAndComesBackInFront() {
        val standby = AirplayStandby()
        assertFalse(standby.park(wanted = true, foreground = true, mirroring = false, state = "ready"))
        assertTrue(standby.park(wanted = true, foreground = false, mirroring = false, state = "ready"))
        assertFalse(standby.park(wanted = true, foreground = false, mirroring = false, state = "off"))
        assertFalse(standby.due(wanted = true, foreground = false))
        assertTrue(standby.due(wanted = true, foreground = true))
        standby.back()
        assertFalse(standby.due(wanted = true, foreground = true))
    }
    @Test fun anOpenMirrorIsLeftAloneUntilItEnds() {
        val standby = AirplayStandby()
        assertFalse(standby.park(wanted = true, foreground = false, mirroring = true, state = "ready"))
        assertFalse(standby.parked)
        assertTrue(standby.park(wanted = true, foreground = false, mirroring = false, state = "ready"))
    }
    @Test fun aSwitchedOffReceiverNeitherParksNorReturns() {
        val standby = AirplayStandby()
        assertFalse(standby.park(wanted = false, foreground = false, mirroring = false, state = "off"))
        assertTrue(standby.park(wanted = true, foreground = false, mirroring = false, state = "ready"))
        assertFalse(standby.due(wanted = false, foreground = true))
        standby.reset()
        assertFalse(standby.due(wanted = true, foreground = true))
    }
    @Test fun theMenuSeesNoChangeWhileItComesBackButStillSeesAFailure() {
        val standby = AirplayStandby()
        assertEquals("starting", standby.shown("starting"))
        standby.park(wanted = true, foreground = false, mirroring = false, state = "ready")
        assertEquals("ready", standby.shown("off"))
        standby.back()
        assertEquals("ready", standby.shown("starting"))
        assertEquals("failed", standby.shown("failed"))
        standby.settled()
        assertEquals("off", standby.shown("off"))
    }
    @Test fun aReceiverThatNeverWorkedIsNotShownAsReady() {
        val standby = AirplayStandby()
        standby.park(wanted = true, foreground = false, mirroring = false, state = "failed")
        assertEquals("starting", standby.shown("starting"))
    }
    /** Window mode's window is removed at every return. It ended reception, and once the app: the service was just starting. */
    @Test fun theWindowGoingAwayDoesNotEndReception() {
        assertFalse(AirplayReceiverService.endsWith("org.vrpassthroughplayer.plugin.QuestPanelActivity"))
        assertTrue(AirplayReceiverService.endsWith("com.godot.game.GodotAppLauncher"))
        assertTrue(AirplayReceiverService.endsWith(null))
        val manifest = java.io.File("src/main/AndroidManifest.xml").readText()
        val service = Regex("<service[^>]*AirplayReceiverService[^>]*>").find(manifest)!!.value
        assertFalse(service.contains("stopWithTask"))
    }
}
