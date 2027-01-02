package org.vrpassthroughplayer.plugin

import android.view.InputDevice
import android.view.KeyEvent
import org.junit.Assert.*
import org.junit.Test

class PcGamepadTest {
    private val frames = mutableListOf<List<Int>>()
    private var fail = -1
    private val shakes = mutableListOf<List<Int>>()
    private var motors: PadMotors? = null
    private val pad = PcGamepad({ motors }) { op, buttons, lt, rt, x, y, rx, ry ->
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

    private fun plugMotors() {
        motors = object : PadMotors {
            override val count = 2
            override fun run(heavy: Int, light: Int, ms: Long) { shakes.add(listOf(heavy,light,ms.toInt())) }
            override fun stop() { shakes.add(emptyList()) }
        }
    }

    @Test fun theGamesVibrationGoesToTheLentGamepad() {
        plugMotors()
        assertFalse("Nobody to shake yet",pad.shake(0xff00,0))
        pad.device(11,true)
        assertFalse(pad.shake(0xff00,0))
        pad.request(true)
        assertEquals(PcGamepad.REMOTE,pad.poll(0))
        assertEquals("The computer learns that it can vibrate",1,frames.single()[1])
        assertEquals(2,pad.motorCount())
        assertTrue(pad.shake(0,10))
        assertTrue(shakes.isEmpty())
        pad.shake(0xff40,20)
        pad.shake(0xff40,70)
        assertEquals(listOf(listOf(255,64,500)),shakes)
        // Bit 16 marks a wave for each grip; the strengths are in the same places.
        pad.shake(0x1ff40,120)
        assertEquals(1,shakes.size)
        pad.shake(0xff40,370)
        assertEquals("Goes on without a gap",2,shakes.size)
        pad.shake(0x0040,420)
        assertEquals(listOf(0,64,500),shakes.last())
        pad.shake(0,470)
        pad.shake(0,520)
        assertEquals(listOf(emptyList<Int>()),shakes.drop(3))
    }

    @Test fun aSlowGamepadIsToldOnlyTheLatestStrength() {
        val line = ArrayDeque<Runnable>()
        val told = mutableListOf<Int>()
        val latest = LatestOnly { line.addLast(it) }
        latest { told.add(1); latest { told.add(2) }; latest { told.add(3) } }
        latest { told.add(0); latest { told.add(2) }; latest { told.add(3) } }
        assertEquals("One waits at a time",1,line.size)
        while (line.isNotEmpty()) line.removeFirst().run()
        assertEquals(listOf(0,3),told)
        latest { error("") }
        latest { told.add(4) }
        while (line.isNotEmpty()) line.removeFirst().run()
        assertEquals(listOf(0,3,4),told)
    }

    @Test fun howOftenHowStrongIsCounted() {
        plugMotors()
        pad.shake(0xffff,0)
        assertEquals("Not while nobody plays",List(18) { 0 },pad.strengths())
        attach()
        assertEquals(11,pad.lent())
        for (value in listOf(0,0x0100,0x3f3f,0x0040,0x8000,0x00c0,0x1fe00,0xff00,0x00ff)) pad.shake(value,10)
        assertEquals(listOf(1,1,0,0,0,2,1,2,2, 9,0,0,0,0,0,0,0,0),pad.strengths())
        for (asked in listOf(3,8,20,255)) pad.shake(0,20,asked)
        assertEquals(listOf(5,1,0,0,0,2,1,2,2, 9,1,1,0,1,0,0,0,1),pad.strengths())
        pad.request(false)
        assertNull(pad.lent())
    }

    @Test fun aGamepadGivenBackOrLostStopsShaking() {
        plugMotors()
        attach()
        pad.shake(0x8080,0)
        pad.request(false)
        assertEquals(emptyList<Int>(),shakes.last())
        assertEquals(-1,pad.motorCount())
        assertFalse(pad.shake(0x8080,50))
        pad.request(true)
        pad.poll(60)
        pad.shake(0x8080,70)
        assertEquals(listOf(128,128,500),shakes.last())
        pad.device(11,false)
        assertEquals(emptyList<Int>(),shakes.last())
        assertFalse(pad.shake(0x8080,90))
    }

    @Test fun aGamepadWithoutMotorsStillPlays() {
        attach()
        assertEquals(0,frames.single()[1])
        assertEquals(0,pad.motorCount())
        assertTrue("The VR controllers lie aside, they stay still",pad.shake(0xffff,0))
    }

    @Test fun oneMotorWithoutStrengthsIsPulsed() {
        assertEquals(1,PadMotors.together(0,1))
        assertEquals(255,PadMotors.together(255,255))
        assertEquals(204,PadMotors.together(255,0))
        assertArrayEquals(longArrayOf(0,500),PadMotors.pulses(255,500))
        val half = PadMotors.pulses(128,500)
        assertEquals(50,half.size)
        assertEquals(listOf(0L,10L,10L,10L),half.take(4))
        assertEquals(1L,PadMotors.pulses(3,500)[1])
        for (strength in 1..255) assertTrue(PadMotors.pulses(strength,500).sum() in 480..500)
    }
}
