package org.vrpassthroughplayer.plugin

import android.view.InputDevice
import android.view.KeyEvent
import android.view.MotionEvent
import kotlin.math.abs
import kotlin.math.roundToInt

/** One physical gamepad, local until the user explicitly lends it to this stream.
 * Window callbacks and the render thread share the same lock, also used before native stop. */
internal class PcGamepad(
    private val motors: (Int) -> PadMotors? = PadMotors.Companion::of,
    private val send: (Int, Int, Int, Int, Int, Int, Int, Int) -> Int =
        { op, buttons, lt, rt, x, y, rx, ry -> PcNative.gamepad(op,buttons,lt,rt,x,y,rx,ry) }
) {
    companion object {
        const val ABSENT = 0
        const val LOCAL = 1
        const val REMOTE = 2
        const val WAITING = 3
        const val FAILED = 4
        /** From [send] while a PS5 stream is open but the console has not answered yet, as after a reconnect
         * with the gamepad still chosen. The same number is in remote_play.inc. */
        const val NOT_YET = -100
        private const val BOTH_STICKS = 0xc0
        private const val RETURN_MS = 1000L
        /** The game's vibration is asked for many times a second. An effect outlasts a few missed looks and
         * then ends by itself; an unchanged one is started again shortly before that. */
        private const val SHAKE_MS = 500L
        private const val AGAIN_MS = 350L
        private const val CAN_VIBRATE = 1
        private const val LT = 0x10000
        private const val RT = 0x20000

        // A keyboard may also claim a joystick and a mouse. Pointer capture renames that mouse source.
        fun eligible(external: Boolean, virtual: Boolean, sources: Int): Boolean {
            fun has(source: Int) = sources and source == source
            return external && !virtual && (has(InputDevice.SOURCE_GAMEPAD) ||
                (has(InputDevice.SOURCE_JOYSTICK) && !has(InputDevice.SOURCE_MOUSE) &&
                    !has(InputDevice.SOURCE_MOUSE_RELATIVE)))
        }

        // The low 16 bits follow the controller flags in Limelight.h.
        private fun flag(code: Int) = when (code) {
            KeyEvent.KEYCODE_DPAD_UP -> 1
            KeyEvent.KEYCODE_DPAD_DOWN -> 2
            KeyEvent.KEYCODE_DPAD_LEFT -> 4
            KeyEvent.KEYCODE_DPAD_RIGHT -> 8
            KeyEvent.KEYCODE_BUTTON_START -> 0x10
            KeyEvent.KEYCODE_BUTTON_SELECT, KeyEvent.KEYCODE_BACK -> 0x20
            KeyEvent.KEYCODE_BUTTON_THUMBL -> 0x40
            KeyEvent.KEYCODE_BUTTON_THUMBR -> 0x80
            KeyEvent.KEYCODE_BUTTON_L1 -> 0x100
            KeyEvent.KEYCODE_BUTTON_R1 -> 0x200
            KeyEvent.KEYCODE_BUTTON_MODE -> 0x400
            KeyEvent.KEYCODE_BUTTON_A -> 0x1000
            KeyEvent.KEYCODE_BUTTON_B -> 0x2000
            KeyEvent.KEYCODE_BUTTON_X -> 0x4000
            KeyEvent.KEYCODE_BUTTON_Y -> 0x8000
            KeyEvent.KEYCODE_BUTTON_L2 -> LT
            KeyEvent.KEYCODE_BUTTON_R2 -> RT
            else -> 0
        }
        private fun stick(v: Float) = if (v.isFinite()) (v.coerceIn(-1f,1f)*32767).roundToInt() else 0
        private fun trigger(v: Float) = if (v.isFinite()) (v.coerceIn(0f,1f)*255).roundToInt() else 0
    }

    private val devices = linkedSetOf<Int>()
    private var mode = ABSENT
    private var keys = 0
    private var hat = 0
    private var lt = 0
    private var rt = 0
    private var x = 0
    private var y = 0
    private var rx = 0
    private var ry = 0
    private var returnAt = 0L
    private var shaker: PadMotors? = null
    private var felt = 0
    private var feltAt = 0L

    // A single Android device may also present as a keyboard or mouse. The
    // activity must not pass those aliases to the headset's local bindings.
    @Synchronized fun ownsDevice(id: Int): Boolean =
        devices.firstOrNull() == id && forwarding()

    @Synchronized fun forwarding(): Boolean = mode == WAITING || mode == REMOTE

    @Synchronized fun device(id: Int, present: Boolean) {
        if (present) {
            if (devices.add(id) && devices.size == 1) mode = LOCAL
        } else {
            val selected = id == devices.firstOrNull()
            devices.remove(id)
            if (selected) reset()
        }
    }

    @Synchronized fun reset() {
        request(false)
        keys = 0; hat = 0; lt = 0; rt = 0; x = 0; y = 0; rx = 0; ry = 0
    }

    @Synchronized fun request(remote: Boolean) {
        if (remote) {
            if (mode == LOCAL || mode == FAILED) mode = WAITING
        } else {
            if (mode == REMOTE) send(0,0,0,0,0,0,0,0)
            still()
            shaker = null
            returnAt = 0
            mode = if (devices.isEmpty()) ABSENT else LOCAL
        }
    }

    @Synchronized fun poll(now: Long): Int {
        // Godot releases its local bindings at handoff. Keep tracking the
        // selecting trigger here until it is safe to send the first PC frame.
        if (mode == WAITING && keys == 0 && hat == 0 && lt < 24 && rt < 24 &&
            abs(x) < 6500 && abs(y) < 6500 && abs(rx) < 6500 && abs(ry) < 6500) {
            if (shaker == null) shaker = devices.firstOrNull()?.let(motors)
            mode = when (send(1,if (shaker != null) CAN_VIBRATE else 0,0,0,0,0,0,0)) {
                0 -> REMOTE
                NOT_YET -> WAITING
                else -> FAILED
            }
        }
        if (mode == REMOTE && returnAt != 0L && now >= returnAt) request(false)
        return mode
    }

    /** The gamepad that plays over there now. */
    @Synchronized fun lent(): Int? = if (mode == REMOTE) devices.firstOrNull() else null

    /** How often the gamepad was told how strong: still, up to 4, 8, 16, 32, 64, 128, below full, full. Then
     * the same nine for what the game asked. Tells a gamepad that always shakes from one that is told to. */
    private val strengths = IntArray(18)
    @Synchronized fun strengths(): List<Int> = strengths.toList()
    private fun step(level: Int) = when {
        level <= 0 -> 0; level <= 4 -> 1; level <= 8 -> 2; level <= 16 -> 3; level <= 32 -> 4
        level <= 64 -> 5; level <= 128 -> 6; level < 255 -> 7; else -> 8
    }

    /** How many motors the lent gamepad has that this headset can reach, -1 while none is lent. */
    @Synchronized fun motorCount(): Int = if (mode == REMOTE) shaker?.count ?: 0 else -1

    /** The game's vibration, as from [Ps5Native.rumble]: the left grip or heavy motor << 8 | the right one.
     * [asked] is the strength before it was fitted to motors. False when there is no gamepad for it. */
    @Synchronized fun shake(value: Int, now: Long, asked: Int = 0): Boolean {
        if (mode != REMOTE) return false
        val next = value and 0xffff
        ++strengths[step(maxOf(next shr 8,next and 255))]
        ++strengths[9 + step(asked)]
        if (next == 0) still()
        else if (next != felt || now - feltAt >= AGAIN_MS) {
            felt = next
            feltAt = now
            shaker?.run(next shr 8,next and 255,SHAKE_MS)
        }
        return true
    }

    private fun still() {
        if (felt != 0) shaker?.stop()
        felt = 0
    }

    @Synchronized fun key(id: Int, code: Int, down: Boolean, now: Long, analog: Boolean = false): Boolean {
        if (devices.firstOrNull() != id) return false
        val bit = flag(code)
        if (bit == 0) return forwarding() && when (code) {
            KeyEvent.KEYCODE_VOLUME_UP, KeyEvent.KEYCODE_VOLUME_DOWN, KeyEvent.KEYCODE_VOLUME_MUTE,
            KeyEvent.KEYCODE_POWER, KeyEvent.KEYCODE_HOME, KeyEvent.KEYCODE_APP_SWITCH -> false
            else -> true
        }
        // Android may report a full key press *and* a partial trigger axis on the same squeeze.
        if (analog && (bit == LT || bit == RT)) return forwarding()
        val previous = keys
        keys = if (down) keys or bit else keys and bit.inv()
        if (mode != REMOTE) return mode == WAITING
        if (keys != previous) {
            if (keys and BOTH_STICKS != BOTH_STICKS) returnAt = 0
            else if (returnAt == 0L) returnAt = now + RETURN_MS
            update()
        }
        return true
    }

    @Synchronized fun axes(id: Int, leftX: Float, leftY: Float, rightX: Float, rightY: Float,
                           left: Float, right: Float, hatX: Float, hatY: Float): Boolean {
        if (devices.firstOrNull() != id) return false
        x = stick(leftX); y = stick(-leftY); rx = stick(rightX); ry = stick(-rightY)
        lt = trigger(left); rt = trigger(right)
        hat = (if (hatX < -.5f) 4 else if (hatX > .5f) 8 else 0) or
            (if (hatY < -.5f) 1 else if (hatY > .5f) 2 else 0)
        if (mode != REMOTE) return mode == WAITING
        update()
        return true
    }

    private fun update() {
        if (send(2, (keys and 0xffff) or hat, if (keys and LT != 0) 255 else lt,
                if (keys and RT != 0) 255 else rt, x, y, rx, ry) != 0) {
            request(false)
            mode = FAILED
        }
    }

    fun capture(event: KeyEvent): Boolean {
        val misnamed = PadLayout.misnamed(event.device)
        val code = if (misnamed) PadLayout.key(event.scanCode,event.keyCode) else event.keyCode
        val analog = when (code) {
            KeyEvent.KEYCODE_BUTTON_L2 -> misnamed || event.device?.let { it.hasAxis(MotionEvent.AXIS_LTRIGGER) || it.hasAxis(MotionEvent.AXIS_BRAKE) } == true
            KeyEvent.KEYCODE_BUTTON_R2 -> misnamed || event.device?.let { it.hasAxis(MotionEvent.AXIS_RTRIGGER) || it.hasAxis(MotionEvent.AXIS_GAS) } == true
            else -> false
        }
        return key(event.deviceId,code,event.action == KeyEvent.ACTION_DOWN && !event.isCanceled,
            event.eventTime,analog)
    }

    private fun InputDevice.hasAxis(axis: Int) = getMotionRange(axis,InputDevice.SOURCE_JOYSTICK) != null

    fun capture(event: MotionEvent): Boolean {
        if (event.actionMasked != MotionEvent.ACTION_MOVE || (!event.isFromSource(InputDevice.SOURCE_JOYSTICK) &&
                !event.isFromSource(InputDevice.SOURCE_GAMEPAD))) return ownsDevice(event.deviceId)
        val device = event.device ?: return ownsDevice(event.deviceId)
        fun axis(first: Int, fallback: Int) = event.getAxisValue(if (device.hasAxis(first)) first else fallback)
        val misnamed = PadLayout.misnamed(device)
        fun trigger(first: Int, fallback: Int, plain: Int) =
            if (misnamed) PadLayout.trigger(event.getAxisValue(plain)) else axis(first,fallback)
        return axes(event.deviceId, event.getAxisValue(MotionEvent.AXIS_X), event.getAxisValue(MotionEvent.AXIS_Y),
            axis(MotionEvent.AXIS_Z, MotionEvent.AXIS_RX), axis(MotionEvent.AXIS_RZ, MotionEvent.AXIS_RY),
            trigger(MotionEvent.AXIS_LTRIGGER,MotionEvent.AXIS_BRAKE,MotionEvent.AXIS_RX),
            trigger(MotionEvent.AXIS_RTRIGGER,MotionEvent.AXIS_GAS,MotionEvent.AXIS_RY),
            event.getAxisValue(MotionEvent.AXIS_HAT_X),event.getAxisValue(MotionEvent.AXIS_HAT_Y))
    }
}
