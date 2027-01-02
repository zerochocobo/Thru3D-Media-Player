package org.vrpassthroughplayer.plugin

import org.junit.Assert.*
import org.junit.Test

class PadTouchTest {
    private val sent = mutableListOf<List<Int>>()
    private val pad = PadTouch { press, at -> sent.add(listOf(if (press) 1 else 0) + at.toList()) }
    private fun fingers(vararg of: Triple<Int, Float, Float>, press: Boolean = false) = pad.update(
        of.map { it.first }.toIntArray(), of.flatMap { listOf(it.second,it.third) }.toFloatArray(), press)

    @Test fun aFingerFromCornerToCorner() {
        fingers(Triple(0,0f,0f))
        fingers(Triple(0,0f,0f))
        fingers(Triple(0,1f,1f))
        fingers(Triple(0,1.2f,-1f))
        fingers()
        fingers()
        assertEquals(listOf(listOf(0,0,0,-1,-1),listOf(0,1919,1078,-1,-1),listOf(0,1919,0,-1,-1),listOf(0,-1,-1,-1,-1)),sent)
    }

    @Test fun theSecondFingerKeepsItsPlaceWhenTheFirstLeaves() {
        fingers(Triple(0,.5f,.5f))
        fingers(Triple(0,.5f,.5f),Triple(1,1f,0f))
        fingers(Triple(1,1f,.5f))
        assertEquals(listOf(0,-1,-1,1919,539),sent.last())
        fingers(Triple(1,1f,.5f),Triple(2,0f,0f))
        assertEquals("A new finger, not the old one",listOf(0,0,0,1919,539),sent.last())
        fingers(Triple(1,1f,.5f),Triple(2,0f,0f),Triple(3,.2f,.2f))
        assertEquals("The console knows two",listOf(0,0,0,1919,539),sent.last())
    }

    @Test fun aPressHasItsFingerFromBeginningToEnd() {
        fingers(Triple(0,.5f,.5f),press = true)
        assertEquals(listOf(listOf(0,959,539,-1,-1),listOf(1,959,539,-1,-1)),sent)
        sent.clear()
        fingers()
        assertEquals(listOf(listOf(0,959,539,-1,-1),listOf(0,-1,-1,-1,-1)),sent)
    }

    @Test fun aPressWithoutATouchpadDriverIsInTheMiddle() {
        pad.click(true)
        pad.click(true)
        pad.click(false)
        assertEquals(listOf(listOf(0,959,539,-1,-1),listOf(1,959,539,-1,-1),listOf(0,959,539,-1,-1),listOf(0,-1,-1,-1,-1)),sent)
    }

    @Test fun clearingLetsGoOnceAndOnlyOfWhatIsHeld() {
        pad.clear()
        assertTrue(sent.isEmpty())
        fingers(Triple(4,.1f,.1f),press = true)
        sent.clear()
        pad.clear()
        pad.clear()
        assertEquals(listOf(0,-1,-1,-1,-1),sent.last())
        assertEquals(2,sent.size)
        fingers(Triple(4,Float.NaN,.1f))
        assertEquals(2,sent.size)
    }
}
