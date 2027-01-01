package org.vrpassthroughplayer.plugin

import org.junit.Assert.*
import org.junit.Test

class PcVrPadTest {
    private val frames = mutableListOf<List<Int>>()
    private var fail = -1
    private val pad = PcVrPad { op, buttons, lt, rt, x, y, rx, ry ->
        frames.add(listOf(op,buttons,lt,rt,x,y,rx,ry))
        if (op == fail) -1 else 0
    }

    @Test fun nothingReachesTheComputerUntilChosen() {
        pad.sticks(0x1000,100,200,300,400)
        pad.triggers(255,255)
        pad.rowKeys(1 shl 4)
        pad.release()
        pad.choose(false)
        assertTrue(frames.isEmpty())
        assertFalse(pad.active())
    }

    @Test fun arrivesOnceThenSendsWholeStates() {
        pad.choose(true)
        pad.choose(true)
        assertEquals(listOf(listOf(1,1,0,0,0,0,0,0)),frames)
        pad.sticks(0x1100,-32768,32767,5,-6)
        assertEquals(listOf(2,0x1100,0,0,-32767,32767,5,-6),frames.last())
        pad.triggers(128,300)
        assertEquals(listOf(2,0x1100,128,255,-32767,32767,5,-6),frames.last())
        val sent = frames.size
        pad.triggers(128,255)
        assertEquals(sent,frames.size)
    }

    @Test fun stateFromBeforeTheChoiceIsNotCarriedOver() {
        pad.sticks(0x1000,1,2,3,4)
        pad.choose(true)
        pad.triggers(9,0)
        assertEquals(listOf(2,0,9,0,0,0,0,0),frames.last())
    }

    @Test fun rowKeyLeavesHeldKeysAlone() {
        pad.choose(true)
        pad.sticks(0x200,0,0,0,0)
        for (bit in listOf(0,1,2,3,4,5,10)) {
            assertTrue(PcVrPad.rowKey(bit))
            pad.rowKeys(1 shl bit)
            assertEquals(0x200 or (1 shl bit),frames.last()[1])
            pad.rowKeys(0)
            assertEquals(0x200,frames.last()[1])
        }
        val sent = frames.size
        for (bit in listOf(-1,6,9,11,12,40)) {
            assertFalse(PcVrPad.rowKey(bit))
        }
        for (bit in listOf(6,9,11,12)) {
            pad.rowKeys(1 shl bit)
        }
        assertEquals(sent,frames.size)
    }

    @Test fun panelReleasesEverythingButKeepsTheGamepad() {
        pad.choose(true)
        pad.sticks(0x1000,1,2,3,4)
        pad.triggers(7,8)
        pad.release()
        assertEquals(listOf(2,0,0,0,0,0,0,0),frames.last())
        val sent = frames.size
        pad.release()
        assertEquals(sent,frames.size)
        assertTrue(pad.active())
    }

    @Test fun leavingUnplugsItAndLateKeysAreDropped() {
        pad.choose(true)
        pad.sticks(0x1000,1,2,3,4)
        pad.rowKeys(1 shl 4)
        pad.choose(false)
        assertEquals(listOf(0,0,0,0,0,0,0,0),frames.last())
        val sent = frames.size
        pad.rowKeys(0)
        pad.sticks(0x1000,1,2,3,4)
        assertEquals(sent,frames.size)
        pad.choose(true)
        assertEquals(1,frames.last()[0])
    }

    @Test fun failedArrivalIsTriedAgainBeforeTheNextState() {
        fail = 1
        pad.choose(true)
        pad.sticks(0x1000,0,0,0,0)
        assertTrue(frames.all { it[0] == 1 })
        fail = -1
        pad.sticks(0x2000,0,0,0,0)
        assertEquals(listOf(1,2),frames.takeLast(2).map { it[0] })
        // Never plugged in: nothing to unplug.
        val other = mutableListOf<Int>()
        val never = PcVrPad { op,_,_,_,_,_,_,_ -> other.add(op); -1 }
        never.choose(true)
        never.choose(false)
        assertEquals(listOf(1),other)
    }
}
