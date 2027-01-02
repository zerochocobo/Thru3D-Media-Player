package org.vrpassthroughplayer.plugin

import android.view.KeyEvent
import org.junit.Assert.*
import org.junit.Test

class PadLayoutTest {
    private val sony = PadLayout.SONY

    @Test fun onlyAPlayStationControllerUnderThePlainTableIsPutRight() {
        for (model in listOf(0x0ce6,0x0df2,0x05c4,0x09cc,0x0ba0)) assertTrue(PadLayout.misnamed(sony,model,true,true))
        assertFalse("The system knows it",PadLayout.misnamed(sony,0x0ce6,false,false))
        assertFalse(PadLayout.misnamed(sony,0x0ce6,true,false))
        assertFalse("A PS3 controller counts its keys in another order",PadLayout.misnamed(sony,0x0268,true,true))
        assertFalse("Six face keys of another maker are six face keys",PadLayout.misnamed(0x045e,0x0ce6,true,true))
        assertFalse(PadLayout.misnamed(null))
    }

    /** What the plain table makes of each key, and the flag the console and the computer should get. */
    @Test fun everyKeyOfTheControllerGoesWhereItBelongs() {
        val plain = mapOf(304 to KeyEvent.KEYCODE_BUTTON_A, 305 to KeyEvent.KEYCODE_BUTTON_B, 306 to KeyEvent.KEYCODE_BUTTON_C,
            307 to KeyEvent.KEYCODE_BUTTON_X, 308 to KeyEvent.KEYCODE_BUTTON_Y, 309 to KeyEvent.KEYCODE_BUTTON_Z,
            310 to KeyEvent.KEYCODE_BUTTON_L1, 311 to KeyEvent.KEYCODE_BUTTON_R1, 312 to KeyEvent.KEYCODE_BUTTON_L2,
            313 to KeyEvent.KEYCODE_BUTTON_R2, 314 to KeyEvent.KEYCODE_BUTTON_SELECT, 315 to KeyEvent.KEYCODE_BUTTON_START,
            316 to KeyEvent.KEYCODE_BUTTON_MODE)
        // Square is X, cross A, circle B, triangle Y; L1 R1; Create, Options; the sticks; PS.
        val flags = mapOf(304 to 0x4000, 305 to 0x1000, 306 to 0x2000, 307 to 0x8000, 308 to 0x100, 309 to 0x200,
            312 to 0x20, 313 to 0x10, 314 to 0x40, 315 to 0x80, 316 to 0x400)
        for ((scan, flag) in flags) {
            val frames = mutableListOf<List<Int>>()
            val pad = PcGamepad({ null }) { op, buttons, lt, rt, _, _, _, _ -> frames.add(listOf(op,buttons,lt,rt)); 0 }
            pad.device(3,true)
            pad.request(true)
            pad.poll(0)
            assertTrue(pad.key(3,PadLayout.key(scan,plain.getValue(scan)),true,10))
            assertEquals("Key $scan",listOf(2,flag,0,0),frames.last())
        }
        assertEquals(KeyEvent.KEYCODE_BUTTON_L2,PadLayout.key(310,KeyEvent.KEYCODE_BUTTON_L1))
        assertEquals(KeyEvent.KEYCODE_BUTTON_R2,PadLayout.key(311,KeyEvent.KEYCODE_BUTTON_R1))
        assertEquals(KeyEvent.KEYCODE_BUTTON_1,PadLayout.key(317,KeyEvent.KEYCODE_BUTTON_THUMBL))
        assertEquals("The microphone key is no stick",KeyEvent.KEYCODE_UNKNOWN,PadLayout.key(318,KeyEvent.KEYCODE_BUTTON_THUMBR))
        assertEquals("Volume and the rest stay",KeyEvent.KEYCODE_VOLUME_UP,PadLayout.key(115,KeyEvent.KEYCODE_VOLUME_UP))
    }

    @Test fun aTriggerThatHasNotMovedIsNotHalfPulled() {
        assertEquals(0f,PadLayout.trigger(0f),0f)
        assertEquals(0f,PadLayout.trigger(-1f),0f)
        assertEquals(1f,PadLayout.trigger(1f),0f)
        assertEquals(.25f,PadLayout.trigger(-.5f),.001f)
        assertEquals(0f,PadLayout.trigger(Float.NaN),0f)
    }
}
