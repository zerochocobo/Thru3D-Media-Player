package org.vrpassthroughplayer.plugin

/**
 * The touchpad of a PS5 controller: two fingers and a press. [send] takes whether it is pressed and x, y
 * of both fingers in the console's 1920 by 1079 points, -1 for none. A press ends before its finger
 * leaves: the other way round a game sees a click that is nowhere.
 */
internal class PadTouch(private val send: (Boolean, IntArray) -> Unit) {
    companion object {
        const val WIDE = 1919
        const val HIGH = 1078
        private const val NOBODY = -1
    }

    private val who = intArrayOf(NOBODY,NOBODY)
    private val places = intArrayOf(-1,-1,-1,-1)
    private var pressed = false
    private var middle = false // the finger was made up for a press that came without one

    /** All fingers that are down now: [ids], and [spots] as x and y from 0 to 1. */
    fun update(ids: IntArray, spots: FloatArray, press: Boolean) {
        val next = places.copyOf()
        for (slot in 0..1) if (who[slot] != NOBODY && who[slot] !in ids) {
            who[slot] = NOBODY
            next[slot * 2] = -1
            next[slot * 2 + 1] = -1
        }
        for ((i, id) in ids.withIndex()) {
            val x = spots[i * 2]
            val y = spots[i * 2 + 1]
            if (!x.isFinite() || !y.isFinite()) continue
            var slot = who.indexOf(id)
            if (slot < 0) slot = who.indexOf(NOBODY)
            if (slot < 0) continue
            who[slot] = id
            next[slot * 2] = (x.coerceIn(0f,1f) * WIDE).toInt()
            next[slot * 2 + 1] = (y.coerceIn(0f,1f) * HIGH).toInt()
        }
        middle = false
        tell(next,press)
    }

    /** A headset without the touchpad's driver only says that it was pressed. */
    fun click(down: Boolean) {
        if (down == pressed) return
        val next = places.copyOf()
        if (down && next[0] < 0 && next[2] < 0) {
            middle = true
            next[0] = WIDE / 2
            next[1] = HIGH / 2
        } else if (!down && middle) {
            middle = false
            next[0] = -1
            next[1] = -1
        }
        tell(next,down)
    }

    fun clear() {
        who.fill(NOBODY)
        middle = false
        tell(intArrayOf(-1,-1,-1,-1),false)
    }

    private fun tell(next: IntArray, press: Boolean) {
        val lifted = (0..1).any { places[it * 2] >= 0 && next[it * 2] < 0 }
        if (pressed && !press && lifted) send(false,places.copyOf())
        else if (pressed == press && places.contentEquals(next)) return
        // A finger is there before it presses.
        if (press && !pressed && !places.contentEquals(next)) send(false,next.copyOf())
        pressed = press
        next.copyInto(places)
        send(press,next)
    }
}
