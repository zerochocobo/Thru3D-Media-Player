package org.vrpassthroughplayer.plugin

import android.view.InputDevice
import android.view.KeyEvent
import org.junit.Assert.*
import org.junit.Test

class PcGamepadTest {
    private val frames = mutableListOf<List<Int>>()
    private var fail = -1
    private val pad = PcGamepad { op, buttons, lt, rt, x, y, rx, ry ->
        frames.add(listOf(op,buttons,lt,rt,x,y,rx,ry))
        if (connecting) PcGamepad.NOT_YET else if (op == fail) -1 else 0
    }
    private var connecting = false
    private fun attach() {
        pad.device(11,true)
        pad.request(true)
        assertEquals(PcGamepad.REMOTE,pad.poll(0))
        assertEquals(1,frames.single()[0])
    }
    @Test fun externalOnly() {
        val padSources = InputDevice.SOURCE_KEYBOARD or InputDevice.SOURCE_GAMEPAD or InputDevice.SOURCE_JOYSTICK or InputDevice.SOURCE_STYLUS
        assertTrue(PcGamepad.eligible(true,false,padSources))
        assertFalse(PcGamepad.eligible(false,false,padSources))
        assertFalse(PcGamepad.eligible(true,true,padSources))
        assertFalse(PcGamepad.eligible(true,false,InputDevice.SOURCE_MOUSE or InputDevice.SOURCE_JOYSTICK))
        assertFalse(PcGamepad.eligible(true,false,InputDevice.SOURCE_MOUSE_RELATIVE or InputDevice.SOURCE_JOYSTICK))
        assertFalse(PcGamepad.eligible(true,false,InputDevice.SOURCE_KEYBOARD))
        pad.request(true)
        assertEquals(PcGamepad.ABSENT,pad.poll(0))
        assertTrue(frames.isEmpty())
    }
    @Test fun anbernicTriggerUsedToActivateStaysLocalUntilNeutral() {
        pad.device(11,true)
        assertFalse(pad.key(11,KeyEvent.KEYCODE_BUTTON_R2,true,0,true))
        assertFalse(pad.axes(11,0f,0f,0f,0f,0f,.8f,0f,0f))
        pad.request(true)
        assertEquals(PcGamepad.WAITING,pad.poll(100))
        assertTrue(pad.axes(11,0f,0f,0f,0f,0f,0f,0f,0f))
        assertTrue(pad.key(11,KeyEvent.KEYCODE_BUTTON_R2,false,120,true))
        assertEquals(PcGamepad.REMOTE,pad.poll(200))
        assertTrue(pad.key(11,KeyEvent.KEYCODE_BUTTON_R2,true,220,true))
        assertEquals(1,frames.size)
        assertTrue(pad.axes(11,1f,-1f,-1f,1f,.25f,.5f,1f,-1f))
        assertEquals(listOf(2,9,64,128,32767,32767,-32767,-32767),frames.last())
        assertTrue(pad.key(11,KeyEvent.KEYCODE_BUTTON_A,true,230))
        assertEquals(0x1009,frames.last()[1])
        assertFalse(pad.key(11,KeyEvent.KEYCODE_VOLUME_UP,true,240))
    }
    @Test fun handoffConsumesAllLocalBindingsIncludingKeyboardAliases() {
        pad.device(11,true)
        assertFalse(pad.ownsDevice(11))
        pad.request(true)
        assertTrue(pad.ownsDevice(11))
        assertTrue(pad.key(11,KeyEvent.KEYCODE_BUTTON_A,true,0))
        assertEquals(PcGamepad.WAITING,pad.poll(10))
        assertTrue(pad.key(11,KeyEvent.KEYCODE_BUTTON_A,false,20))
        assertEquals(PcGamepad.REMOTE,pad.poll(30))
        for (code in listOf(KeyEvent.KEYCODE_SPACE, KeyEvent.KEYCODE_ENTER, KeyEvent.KEYCODE_DPAD_CENTER,
                KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE, KeyEvent.KEYCODE_BUTTON_16)) {
            assertTrue(pad.key(11,code,true,40))
            assertTrue(pad.key(11,code,false,50))
            assertFalse(pad.key(12,code,true,60))
        }
        assertEquals(1,frames.size)
        repeat(10) {
            assertTrue(pad.key(11,KeyEvent.KEYCODE_BUTTON_A,true,70))
            assertTrue(pad.key(11,KeyEvent.KEYCODE_BUTTON_A,false,80))
        }
        assertEquals(List(10) { listOf(0x1000,0) }.flatten(),frames.drop(1).map { it[1] })
        pad.request(false)
        assertFalse(pad.ownsDevice(11))
        assertFalse(pad.key(11,KeyEvent.KEYCODE_BUTTON_A,true,90))
    }
    @Test fun otherDevicesStayLocalAndUnplugDetaches() {
        attach()
        pad.device(12,true)
        assertFalse(pad.key(12,KeyEvent.KEYCODE_BUTTON_A,true,0))
        assertTrue(pad.key(11,KeyEvent.KEYCODE_BUTTON_L2,true,10))
        assertEquals(255,frames.last()[2])
        pad.device(11,false)
        assertEquals(List(8){0},frames.last())
        assertEquals(PcGamepad.LOCAL,pad.poll(110))
        assertFalse(pad.key(12,KeyEvent.KEYCODE_BUTTON_A,true,120))
        pad.device(12,false)
        assertEquals(PcGamepad.ABSENT,pad.poll(210))
    }
    @Test fun holdBothSticksToRecoverWithoutVrControllers() {
        attach()
        pad.key(11,KeyEvent.KEYCODE_BUTTON_THUMBL,true,0)
        pad.key(11,KeyEvent.KEYCODE_BUTTON_THUMBR,true,20)
        pad.key(11,KeyEvent.KEYCODE_BUTTON_THUMBR,false,310)
        assertEquals(PcGamepad.REMOTE,pad.poll(1300))
        pad.key(11,KeyEvent.KEYCODE_BUTTON_THUMBR,true,1400)
        assertEquals(PcGamepad.REMOTE,pad.poll(2399))
        assertEquals(PcGamepad.LOCAL,pad.poll(2400))
        assertEquals(List(8){0},frames.last())
    }
    @Test fun failedAttachNeverConsumesLocalInput() {
        fail = 1
        pad.device(11,true)
        pad.request(true)
        assertEquals(PcGamepad.FAILED,pad.poll(100))
        assertFalse(pad.key(11,KeyEvent.KEYCODE_BUTTON_A,true,120))
    }
    /** Back in a PS5 stream the gamepad is still chosen, and asked for seconds before the console is there. */
    @Test fun aGamepadChosenBeforeTheConsoleIsConnectedTakesOverOnceItIs() {
        connecting = true
        pad.device(11,true)
        pad.request(true)
        for (now in 0L..3000L step 100) assertEquals(PcGamepad.WAITING,pad.poll(now))
        assertTrue(pad.key(11,KeyEvent.KEYCODE_BUTTON_A,true,3010))
        connecting = false
        frames.clear()
        assertEquals("Not in the middle of a press",PcGamepad.WAITING,pad.poll(3100))
        assertTrue(pad.key(11,KeyEvent.KEYCODE_BUTTON_A,false,3110))
        assertEquals(PcGamepad.REMOTE,pad.poll(3200))
        assertEquals(listOf(1),frames.map { it.first() })
        assertTrue(pad.key(11,KeyEvent.KEYCODE_BUTTON_A,true,3210))
        assertEquals(0x1000,frames.last()[1])
    }
    @Test fun choosingSomethingElseWhileTheConsoleConnectsSendsNothing() {
        connecting = true
        pad.device(11,true)
        pad.request(true)
        pad.poll(0)
        frames.clear()
        pad.request(false)
        connecting = false
        assertEquals(PcGamepad.LOCAL,pad.poll(100))
        assertTrue(frames.isEmpty())
    }
    @Test fun focusLossAndSessionEndReleaseExactlyOnce() {
        attach()
        pad.key(11,KeyEvent.KEYCODE_BUTTON_A,true,0)
        pad.reset()
        pad.request(false)
        assertEquals(listOf(1,2,0),frames.map { it.first() })
        assertEquals(PcGamepad.LOCAL,pad.poll(10))
        assertFalse(pad.key(11,KeyEvent.KEYCODE_BUTTON_B,true,11))
    }
}
