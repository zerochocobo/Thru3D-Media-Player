package org.vrpassthroughplayer.plugin

import android.view.MotionEvent
import org.junit.Assert.*
import org.junit.Test

class PcTouchpadTest {
    private val pad = PcTouchpad()
    private val buttons = mutableListOf<Int>()
    private val moves = mutableListOf<Pair<Float,Float>>()
    private val scrolls = mutableListOf<Pair<Float,Float>>()
    private fun sample(action: Int, n: Int, x: Float, y: Float, time: Long, mask: Int = 0) {
        pad.update(action, n, x, y, mask, time, { buttons += it }, { dx,dy -> moves += dx to dy },
            { v,h -> scrolls += v to h })
    }

    @Test fun tapAndPhysicalClickAreNeverBothSent() {
        sample(MotionEvent.ACTION_DOWN,1,50f,30f,1)
        sample(MotionEvent.ACTION_UP,1,50f,30f,95)
        sample(MotionEvent.ACTION_DOWN,1,80f,30f,200)
        sample(MotionEvent.ACTION_BUTTON_PRESS,1,80f,30f,220,1)
        sample(MotionEvent.ACTION_MOVE,1,100f,32f,235,1)
        sample(MotionEvent.ACTION_BUTTON_RELEASE,1,100f,32f,250)
        sample(MotionEvent.ACTION_UP,1,100f,32f,260)
        assertEquals(listOf(1,0,1,0),buttons)
        assertEquals(listOf(20f to 2f),moves)
    }

    @Test fun twoFingerTapOrScrollDoesNotMoveThePointer() {
        sample(MotionEvent.ACTION_DOWN,1,50f,30f,0)
        sample(MotionEvent.ACTION_POINTER_DOWN,2,100f,50f,25)
        sample(MotionEvent.ACTION_POINTER_UP,2,100f,50f,75)
        sample(MotionEvent.ACTION_UP,1,50f,30f,90)
        sample(MotionEvent.ACTION_DOWN,1,50f,30f,200)
        sample(MotionEvent.ACTION_POINTER_DOWN,2,100f,50f,210)
        sample(MotionEvent.ACTION_MOVE,2,124f,98f,240)
        sample(MotionEvent.ACTION_POINTER_UP,2,124f,98f,250)
        sample(MotionEvent.ACTION_UP,1,50f,30f,260)
        assertEquals(listOf(2,0),buttons)
        assertEquals(listOf(-1f to .5f),scrolls)
        assertTrue(moves.isEmpty())
    }

    @Test fun noTapAfterCancelOrHeldContact() {
        sample(MotionEvent.ACTION_DOWN,1,1f,2f,1)
        sample(MotionEvent.ACTION_CANCEL,1,1f,2f,2)
        sample(MotionEvent.ACTION_UP,1,1f,2f,3)
        sample(MotionEvent.ACTION_DOWN,1,2f,2f,100)
        sample(MotionEvent.ACTION_UP,1,2f,2f,800)
        assertTrue(buttons.isEmpty())
    }

    @Test fun indirectHoverRebasesAfterLeavingThePad() {
        sample(MotionEvent.ACTION_HOVER_MOVE,1,30f,10f,1)
        sample(MotionEvent.ACTION_HOVER_MOVE,1,34f,15f,2)
        sample(MotionEvent.ACTION_HOVER_EXIT,1,34f,15f,3)
        sample(MotionEvent.ACTION_HOVER_MOVE,1,130f,110f,4)
        assertEquals(listOf(4f to 5f),moves)
        assertTrue(buttons.isEmpty())
    }
}
