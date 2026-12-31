package org.vrpassthroughplayer.plugin

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class WindowStyleTest {
    private val sent = """{"play_mode":"","colors":{"panel":"111318","tile":"1b1f26","text":"edf2fa","muted":"8f9eb0","accent":"8aedc4","primary_ink":"0b1a16",
        "primary_hover":"a8f5d6","selected":"294f45","hover":"3b6e61","track":"3a4250","knob":"edf2fa","danger":"e0606c"}}"""

    @Test fun readsTheColoursOfTheImmersiveApp() {
        val colors = WindowColors.parse(sent)!!
        assertEquals(0xFF111318.toInt(), colors.panel)
        assertEquals(0xFFE0606C.toInt(), colors.danger)
        assertTrue(!colors.light && WindowColors.PEARL.light)
    }

    /** An immersive app from before the colours, or half of them, leaves the window with its own. */
    @Test fun needsAllOfThem() {
        assertNull(WindowColors.parse(null))
        assertNull(WindowColors.parse("""{"play_mode":""}"""))
        assertNull(WindowColors.parse(sent.replace("\"danger\"", "\"other\"")))
        assertNull(WindowColors.parse(sent.replace("e0606c", "red")))
        assertNull(WindowColors.parse(sent.replace("e0606c", "zzzzzz")))
    }

    @Test fun mixesAndFades() {
        assertEquals(0xFF808080.toInt(), WindowColors.mix(0xFF000000.toInt(), 0xFFFFFFFF.toInt(), .5f))
        assertEquals(0x80123456.toInt(), WindowColors.faded(0xFF123456.toInt(), 0x80))
    }

    @Test fun textsReadOnEverySurfaceTheyStandOn() = with(WindowColors.PEARL) {
        for (surface in listOf(panel, tile, empty, selected, hover)) assertTrue(WindowColors.contrast(text, surface) >= 4.5)
        assertTrue(WindowColors.contrast(muted, panel) >= 4.5 && WindowColors.contrast(primaryInk, accent) >= 4.5 && WindowColors.contrast(accent, panel) >= 3)
    }
}
