package org.vrpassthroughplayer.plugin

import org.junit.Assert.*
import org.junit.Test

class Ps5PadTest {
    private val said = mutableListOf<String>()
    private inner class Parts(override val sensors: Boolean = true, override val touchpad: Boolean = true,
                              override val light: Boolean = true) : PadParts {
        var tell: ((FloatArray, Long) -> Unit)? = null
        override fun owns(id: Int) = id == 11 || id == 12
        override fun listen(tell: (FloatArray, Long) -> Unit) { this.tell = tell; said.add("listen") }
        override fun deaf() { said.add("deaf") }
        override fun glow(rgb: Int) { said.add("glow %06x".format(rgb)) }
        override fun close() { said.add("close") }
    }
    private var parts: Parts? = Parts()
    private val pad = Ps5Pad({ parts },{ numbers, us -> said.add("sensors ${numbers.size} $us") },
        { press, at -> said.add("touch $press ${at.toList()}") }).apply { capture = { said.add("capture $it") } }
    private fun new(act: () -> Unit): List<String> { said.clear(); act(); return said.toList() }

    @Test fun nothingIsAskedOfAGamepadThatDoesNotPlay() {
        assertEquals(-1,pad.follow(null))
        pad.motion(true)
        assertFalse(pad.touch(11,intArrayOf(0),floatArrayOf(.5f,.5f),false))
        assertFalse(pad.click(11,true))
        assertTrue(said.isEmpty())
    }

    @Test fun theSensorsAreReadOnlyWhenChosen() {
        assertEquals(listOf("capture true"),new { assertEquals(7,pad.follow(11)) })
        assertEquals(listOf("listen"),new { pad.motion(true); pad.motion(true); pad.follow(11) })
        val tell = parts!!.tell!!
        assertEquals(listOf("sensors 6 5"),new { tell(FloatArray(6),5) })
        assertEquals(listOf("deaf","sensors 0 0"),new { pad.motion(false); pad.motion(false) })
        assertEquals("One still on its way",emptyList<String>(),new { tell(FloatArray(6),10) })
    }

    @Test fun chosenBeforeTheGamepadPlays() {
        pad.motion(true)
        assertEquals(listOf("capture true","listen"),new { pad.follow(11) })
    }

    @Test fun givenBackItIsLeftAsItWas() {
        pad.motion(true)
        pad.follow(11)
        pad.touch(12,intArrayOf(0),floatArrayOf(.5f,.5f),false)
        assertEquals(listOf("touch false [-1, -1, -1, -1]","deaf","sensors 0 0","capture false","close"),new { pad.follow(null); pad.follow(null) })
        assertEquals("Still chosen for the next one",listOf("capture true","listen"),new { pad.follow(11) })
    }

    @Test fun theLightFollowsTheConsole() {
        assertEquals(listOf("capture true"),new { pad.follow(11,0) })
        assertEquals(listOf("glow 0000ff"),new { repeat(3) { pad.follow(11,(1 shl 28) or (1 shl 24) or 0xff) } })
        assertEquals("Dark is a colour too",listOf("glow 000000"),new { pad.follow(11,1 shl 24) })
        pad.follow(null)
        assertEquals(listOf("capture true","glow 000000"),new { pad.follow(11,1 shl 24) })
    }

    @Test fun aHeadsetThatReachesNoneOfIt() {
        parts = Parts(false,false,false)
        pad.motion(true)
        assertEquals(emptyList<String>(),new { assertEquals(0,pad.follow(11,(1 shl 24) or 5)) })
        assertEquals("The press of the touchpad is a key there",
            listOf("touch false [959, 539, -1, -1]","touch true [959, 539, -1, -1]"),new { assertTrue(pad.click(11,true)) })
        parts = null
        pad.follow(null)
        assertEquals(0,pad.follow(11))
    }
}
