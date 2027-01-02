package org.vrpassthroughplayer.plugin

import android.view.InputDevice
import android.view.KeyEvent

/**
 * A PlayStation controller on a headset whose system does not know it, as a PS5 controller on a PICO 4:
 * neither a driver nor a key table, so its keys are only counted through and named in the order of a
 * plain gamepad. Square then arrives as A, L2 as L1, and circle and R1 as keys no gamepad has. Told by
 * those names, not by the headset: a system that knows the controller never uses them.
 */
internal object PadLayout {
    const val SONY = 0x054c
    /** DualSense, DualSense Edge, both DualShock 4 and its USB adapter. They count their keys alike. */
    private val MODELS = setOf(0x0ce6,0x0df2,0x05c4,0x09cc,0x0ba0)
    private val known = HashMap<Int, Boolean>()

    fun misnamed(vendor: Int, product: Int, keyC: Boolean, keyZ: Boolean) =
        vendor == SONY && product in MODELS && keyC && keyZ

    fun misnamed(device: InputDevice?): Boolean {
        if (device == null || device.vendorId != SONY) return false
        return synchronized(known) {
            known.getOrPut(device.id) {
                val keys = device.hasKeys(KeyEvent.KEYCODE_BUTTON_C,KeyEvent.KEYCODE_BUTTON_Z)
                misnamed(device.vendorId,device.productId,keys[0],keys[1])
            }
        }
    }

    fun forget(id: Int) { synchronized(known) { known.remove(id) } }

    /** The key [scan] really is. */
    fun key(scan: Int, named: Int): Int = when (scan) {
        304 -> KeyEvent.KEYCODE_BUTTON_X // square
        305 -> KeyEvent.KEYCODE_BUTTON_A // cross
        306 -> KeyEvent.KEYCODE_BUTTON_B // circle
        307 -> KeyEvent.KEYCODE_BUTTON_Y // triangle
        308 -> KeyEvent.KEYCODE_BUTTON_L1
        309 -> KeyEvent.KEYCODE_BUTTON_R1
        310 -> KeyEvent.KEYCODE_BUTTON_L2
        311 -> KeyEvent.KEYCODE_BUTTON_R2
        312 -> KeyEvent.KEYCODE_BUTTON_SELECT // Create, Share
        313 -> KeyEvent.KEYCODE_BUTTON_START // Options
        314 -> KeyEvent.KEYCODE_BUTTON_THUMBL
        315 -> KeyEvent.KEYCODE_BUTTON_THUMBR
        316 -> KeyEvent.KEYCODE_BUTTON_MODE // PS
        317 -> KeyEvent.KEYCODE_BUTTON_1 // touchpad, as in Android's own table
        318 -> KeyEvent.KEYCODE_UNKNOWN // microphone
        else -> named
    }

    /** The triggers arrive as axes with a middle, -1..1. Until one has moved Android says exactly 0. */
    fun trigger(value: Float): Float = if (value == 0f || !value.isFinite()) 0f else (value + 1f) / 2f
}
