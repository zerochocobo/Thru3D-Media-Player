package org.vrpassthroughplayer.plugin

import android.view.MotionEvent
import kotlin.math.abs

/** Only for an external touchpad providing raw contacts. Android's synthesized mouse events
 * already contain clicks, pointer acceleration and scrolling and never pass through this class. */
internal class PcTouchpad {
    private var lastX = 0f
    private var lastY = 0f
    private var contacts = 0
    private var maxContacts = 0
    private var downTime = 0L
    private var travel = 0f
    private var tap = false
    private var buttons = 0

    fun update(action: Int, count: Int, x: Float, y: Float, mask: Int, time: Long,
               button: (Int) -> Unit, move: (Float,Float) -> Unit, scroll: (Float,Float) -> Unit) {
        if (!x.isFinite() || !y.isFinite()) return
        if (action == MotionEvent.ACTION_DOWN) {
            downTime = time
            tap = mask == 0 && buttons == 0
            travel = 0f
            maxContacts = count
        }
        if (action == MotionEvent.ACTION_CANCEL) tap = false
        val current = if (action == MotionEvent.ACTION_CANCEL) 0 else mask
        if (current != buttons) {
            tap = false
            buttons = current
            button(current)
        }
        if (action == MotionEvent.ACTION_BUTTON_PRESS || action == MotionEvent.ACTION_BUTTON_RELEASE) return
        if (action == MotionEvent.ACTION_HOVER_EXIT) { contacts = 0; tap = false; return }
        if (action == MotionEvent.ACTION_CANCEL || action == MotionEvent.ACTION_UP) {
            if (tap && time - downTime in 0..250 && maxContacts in 1..2) {
                button(if (maxContacts == 1) 1 else 2)
                button(0)
            }
            tap = false
            contacts = 0
            return
        }
        maxContacts = maxOf(count, maxContacts)
        // Rebase on contact-count changes. A second finger must never warp the cursor.
        if ((action == MotionEvent.ACTION_MOVE || action == MotionEvent.ACTION_HOVER_MOVE) && contacts == count) {
            val dx = x - lastX
            val dy = y - lastY
            travel += abs(dx) + abs(dy)
            if (travel > 6f) tap = false
            if (!tap && (dx != 0f || dy != 0f)) {
                if (count == 1) move(dx, dy)
                if (count == 2) scroll(-dy / 48f, dx / 48f)
            }
        }
        contacts = if (action == MotionEvent.ACTION_POINTER_UP) 0 else count
        lastX = x
        lastY = y
    }
}
