package org.vrpassthroughplayer.plugin

import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import org.vrpassthroughplayer.plugin.SpaceProMediaVolume.Route

class SpaceProMediaVolumeTest {
    private class Headset : SpaceProMediaVolume.Output {
        var speaker = Route("speaker", 5, 15)
        var app = 9
        val steps = mutableListOf<Int>()
        val appWrites = mutableListOf<Int>()
        var afterStep: () -> Unit = {}
        override fun route() = speaker
        override fun step(from: Route, up: Boolean, current: () -> Boolean): Boolean {
            assertEquals(speaker, from)
            speaker = from.copy(index = from.index + if (up) 1 else -1)
            steps.add(speaker.index)
            afterStep()
            return true
        }
        override fun appLevel() = app
        override fun restoreAppLevel(level: Int) { appWrites.add(level); app = level }
        override fun close() {}
    }

    private val device = Headset()
    private val volume = SystemMediaVolume(SpaceProMediaVolume(device))
    private fun poll(): JSONObject { volume.poll(); return JSONObject(volume.status()) }

    @Test fun readsHeadsetKeysAndMovesTheSameOutputWithoutTouchingAppGain() {
        assertEquals(33, poll().getInt("percent"))
        device.speaker = device.speaker.copy(index = 4)
        assertEquals(27, poll().getInt("percent"))
        assertTrue(device.steps.isEmpty())
        volume.set(0.0, true)
        assertTrue(poll().getBoolean("muted"))
        volume.set(33.0, true)
        assertEquals(5, poll().getInt("index"))
        assertEquals(listOf(3, 2, 1, 0, 1, 2, 3, 4, 5), device.steps)
        assertTrue(device.appWrites.isEmpty())
    }

    @Test fun onlyAnExplicitIncreaseClearsAnOldAppMute() {
        poll()
        device.app = 0
        volume.set(20.0, true); poll()
        volume.set(33.0, false); poll()
        volume.set(33.0, true); poll()
        assertTrue(device.appWrites.isEmpty())
        volume.set(40.0, true); poll()
        assertEquals(listOf(9), device.appWrites)
    }

    @Test fun dragReversalCancelsTheInFlightClimbBeforeBoostCanBeAcknowledged() {
        device.afterStep = { device.afterStep = {}; volume.set(27.0, true) }
        volume.set(100.0, true)
        assertFalse(poll().getBoolean("write_ok"))
        assertEquals(4, poll().getInt("index"))
        assertEquals(listOf(6, 5, 4), device.steps)
    }

    @Test fun repeatingTheSameTargetBeforeTheFirstStepArrivesStillClearsAppMuteOnce() {
        poll()
        device.app = 0
        device.afterStep = { volume.set(40.0, true) }
        volume.set(40.0, true); poll(); poll()
        assertEquals(listOf(6), device.steps)
        assertEquals(listOf(9), device.appWrites)
    }

    @Test fun changingOutputsOrMissingAConfirmationStopsTheSequence() {
        device.afterStep = { device.speaker = Route("headphones", 6, 15) }
        volume.set(100.0, true)
        assertFalse(poll().getBoolean("write_ok"))
        assertEquals(listOf(6), device.steps)
        device.afterStep = { device.speaker = device.speaker.copy(index = 6) }
        volume.set(100.0, true)
        assertFalse(poll().getBoolean("write_ok"))
        assertEquals(listOf(6, 7), device.steps)
    }

    @Test fun followsTheRouteRangeAndConfirmsMaximumBeforeBoost() {
        device.speaker = Route("headphones", 18, 20)
        volume.set(100.0, true)
        val status = poll()
        assertTrue(status.getBoolean("write_ok"))
        assertEquals(100, status.getInt("percent"))
        assertEquals(listOf(19, 20), device.steps)
        assertTrue(device.appWrites.isEmpty())
    }
}
