package org.vrpassthroughplayer.plugin

import android.view.InputDevice
import android.view.KeyEvent
import org.junit.Assert.*
import org.junit.Test

class PcKeyboardTest {
    private val events = mutableListOf<Triple<Int,Boolean,Int>>()
    private val keys = PcKeyboard { vk, down, modifiers -> events += Triple(vk, down, modifiers) }
    private fun press(code: Int, down: Boolean = true) = keys.key(1, code, down)

    @Test fun panelCommandOptionAndRightControl() {
        keys.route(false)
        for ((key, mask) in listOf(0x5b to 8, 0x5c to 8, 0xa4 to 4, 0xa5 to 4, 0xa3 to 2)) {
            val extended = if (key == 0xa5 || key == 0xa3) 16 else 0
            events.clear()
            keys.panelKey(key, true)
            keys.panelKey(0x43, true)
            keys.panelKey(0x43, false)
            keys.panelKey(key, false)
            assertEquals(listOf(Triple(key, true, mask or extended), Triple(0x43, true, mask),
                Triple(0x43, false, mask), Triple(key, false, extended)), events)
        }
    }

    @Test fun panelChordsKeepModifiersWhilePhysicalRoutingIsOff() {
        keys.route(false)
        keys.panelKey(0xa2,true)
        keys.panelKey(0xa0,true)
        keys.panelKey(0x25,true)
        keys.releasePanel()
        assertEquals(listOf(Triple(0xa2,true,2), Triple(0xa0,true,3), Triple(0x25,true,19),
            Triple(0x25,false,19), Triple(0xa0,false,2), Triple(0xa2,false,0)),events)
        events.clear()
        keys.panelKey(0x5b,true)
        keys.panelKey(0x5b,true)
        keys.focus(false)
        keys.panelKey(0x5b,false)
        keys.panelKey(0x2e,true)
        keys.focus(true)
        keys.panelKey(0xa4,true)
        keys.panelKey(0x09,true)
        keys.panelKey(0x09,false)
        keys.panelKey(0xa4,false)
        assertEquals(listOf(Triple(0x5b,true,8), Triple(0x5b,false,0), Triple(0xa4,true,4),
            Triple(0x09,true,4), Triple(0x09,false,4), Triple(0xa4,false,0)),events)
    }

    @Test fun onlyRealExternalKeyboardsEnterTheStream() {
        val alpha = InputDevice.KEYBOARD_TYPE_ALPHABETIC
        val kb = InputDevice.SOURCE_KEYBOARD
        assertTrue(PcKeyboard.eligible(true, false, alpha, kb))
        assertTrue(PcKeyboard.eligible(true, false, alpha, kb or InputDevice.SOURCE_MOUSE))
        assertFalse(PcKeyboard.eligible(false, false, alpha, kb))
        assertFalse(PcKeyboard.eligible(true, true, alpha, kb))
        assertFalse(PcKeyboard.eligible(true, false, alpha, kb or InputDevice.SOURCE_GAMEPAD))
        assertFalse(PcKeyboard.eligible(true, false, InputDevice.KEYBOARD_TYPE_NON_ALPHABETIC, kb))
        keys.device(1, true)
        assertFalse(press(KeyEvent.KEYCODE_SPACE))
        keys.route(true)
        assertFalse(keys.key(2, KeyEvent.KEYCODE_A, true))
        assertFalse(press(KeyEvent.KEYCODE_VOLUME_DOWN))
        assertFalse(press(KeyEvent.KEYCODE_HOME))
        assertTrue(press(KeyEvent.KEYCODE_UNKNOWN))
        assertTrue(events.isEmpty())
    }

    @Test fun combinationsUseVkAndReleaseInReverseOrderOnMenu() {
        keys.device(1, true)
        keys.route(true)
        assertTrue(press(KeyEvent.KEYCODE_CTRL_LEFT))
        assertTrue(press(KeyEvent.KEYCODE_SHIFT_LEFT))
        assertTrue(press(KeyEvent.KEYCODE_Z))
        keys.key(1, KeyEvent.KEYCODE_Z, true, 1)
        keys.route(false)
        assertEquals(listOf(Triple(0xa2,true,2), Triple(0xa0,true,3), Triple(0x5a,true,3),
            Triple(0x5a,false,3), Triple(0xa0,false,2), Triple(0xa2,false,0)),events)
        keys.route(true)
        keys.key(1, KeyEvent.KEYCODE_Z, true, 5)
        press(KeyEvent.KEYCODE_Z, false)
        assertEquals(6, events.size)
    }

    @Test fun lossOfFocusAndDisconnectReleaseOnlyOwnedKeys() {
        keys.device(1, true)
        keys.device(2, true)
        keys.route(true)
        press(KeyEvent.KEYCODE_SPACE)
        keys.key(2, KeyEvent.KEYCODE_SPACE, true)
        keys.device(1, false)
        assertEquals(1, events.size)
        keys.focus(false)
        assertEquals(Triple(0x20,false,0),events.last())
        assertFalse(keys.key(2, KeyEvent.KEYCODE_A, true))
        keys.focus(true)
        keys.key(2, KeyEvent.KEYCODE_ALT_RIGHT, true)
        keys.device(2, false)
        assertEquals(Triple(0xa5,false,16),events.last())
        assertFalse(keys.key(2, KeyEvent.KEYCODE_A, true))
    }

    @Test fun panelPassesStandaloneShiftPinyinAndNumberKeysWithNoStuckModifiers() {
        val codes = listOf(0xa0, 0x4e, 0x49, 0x48, 0x41, 0x4f, 0x31, 0x20)
        for (code in codes) {
            keys.panelKey(code,true)
            keys.panelKey(code,false)
        }
        keys.releasePanel()
        assertEquals(codes.flatMap { listOf(Triple(it,true,if (it==0xa0) 1 else 0),Triple(it,false,0)) },events)
    }

    @Test fun localShortcutsAndNumpadEnterAreRealKeysOnTheHost() {
        keys.device(1, true)
        keys.route(true)
        for ((android,vk) in listOf(KeyEvent.KEYCODE_ESCAPE to 27, KeyEvent.KEYCODE_DEL to 8,
            KeyEvent.KEYCODE_SPACE to 32, KeyEvent.KEYCODE_ENTER to 13, KeyEvent.KEYCODE_F12 to 123,
            KeyEvent.KEYCODE_9 to 57, KeyEvent.KEYCODE_NUMPAD_7 to 103, KeyEvent.KEYCODE_SLASH to 191)) {
            assertTrue(press(android))
            assertEquals(Triple(vk,true,0), events.last())
            assertTrue(press(android,false))
            assertEquals(Triple(vk,false,0), events.last())
        }
        press(KeyEvent.KEYCODE_NUMPAD_ENTER)
        assertEquals(Triple(13,true,16), events.last())
        press(KeyEvent.KEYCODE_DPAD_LEFT)
        assertEquals(Triple(37,true,16), events.last())
    }
}
