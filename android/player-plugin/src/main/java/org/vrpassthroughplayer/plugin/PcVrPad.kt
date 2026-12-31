package org.vrpassthroughplayer.plugin

/** Both VR controllers as the one gamepad the computer sees, for as long as the user chooses them.
 * The buttons already carry the flags of Limelight.h. The caller holds back everything while a panel
 * is open, but the gamepad stays plugged in: many games pause or change their hints without it. */
internal class PcVrPad(
    private val send: (Int, Int, Int, Int, Int, Int, Int, Int) -> Int =
        { op, buttons, lt, rt, x, y, rx, ry -> PcNative.gamepad(op,buttons,lt,rt,x,y,rx,ry) }
) {
    companion object {
        /** Bits of the D-pad, Start, Back and the Xbox key: the row under the picture. */
        fun rowKey(bit: Int) = bit in 0..5 || bit == 10
        private const val CAN_VIBRATE = 1
    }

    private var chosen = false
    private var plugged = false
    private var keys = 0
    private var row = 0
    private var lt = 0
    private var rt = 0
    private var x = 0
    private var y = 0
    private var rx = 0
    private var ry = 0

    @Synchronized fun active(): Boolean = chosen

    @Synchronized fun choose(value: Boolean) {
        if (value == chosen) return
        neutral()
        chosen = value
        if (value) plug()
        else {
            if (plugged) send(0,0,0,0,0,0,0,0)
            plugged = false
        }
    }

    /** The arrival can fail while the control channel is busy, so every later change tries it again. */
    private fun plug(): Boolean {
        if (!plugged) plugged = send(1,CAN_VIBRATE,0,0,0,0,0,0) == 0
        return plugged
    }

    private fun update() {
        if (chosen && plug()) send(2,keys or row,lt,rt,x,y,rx,ry)
    }

    private fun neutral() { keys = 0; row = 0; lt = 0; rt = 0; x = 0; y = 0; rx = 0; ry = 0 }

    @Synchronized fun release() {
        if (keys or row or lt or rt or x or y or rx or ry == 0) return
        neutral()
        update()
    }

    @Synchronized fun sticks(buttons: Int, leftX: Int, leftY: Int, rightX: Int, rightY: Int) {
        fun axis(value: Int) = value.coerceIn(-32767,32767)
        keys = buttons and 0xffff
        x = axis(leftX); y = axis(leftY); rx = axis(rightX); ry = axis(rightY)
        update()
    }

    @Synchronized fun triggers(left: Int, right: Int) {
        val l = left.coerceIn(0,255)
        val r = right.coerceIn(0,255)
        if (l == lt && r == rt) return
        lt = l; rt = r
        update()
    }

    /** One key of the row goes down, or -1 lets it go. A held VR key stays as it is. */
    @Synchronized fun rowKey(bit: Int, down: Boolean) {
        val next = if (down && Companion.rowKey(bit)) 1 shl bit else 0
        if (next == row) return
        row = next
        update()
    }
}
