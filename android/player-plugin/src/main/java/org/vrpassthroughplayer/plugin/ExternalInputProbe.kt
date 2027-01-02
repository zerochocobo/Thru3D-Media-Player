package org.vrpassthroughplayer.plugin

import android.app.Activity
import android.hardware.input.InputManager
import android.os.Handler
import android.os.Looper
import android.view.InputDevice
import android.view.KeyEvent
import android.view.MotionEvent
import android.view.Window
import org.json.JSONArray
import org.json.JSONObject

/** Observes keys, gamepads and mice as they reach the activity window, before Godot or the
 *  system fallback (volume) sees them. A live PC stream owns physical keyboards and mice.
 *  Evidence is codes and device
 *  classes only: printing keys are withheld and external device names are never recorded. */
internal class ExternalInputProbe private constructor(
    window: Window, private val inner: Window.Callback, private val pc: PcConnection,
    private val emit: (String) -> Unit) : Window.Callback by inner {
    private val keyboard = pc.keyboard
    private val gamepad = pc.gamepad
    private val axes = HashMap<String, Int>()
    private val hovered = HashMap<Int, Long>()
    private val positions = HashMap<Int, Pair<Float, Float>>()
    private val touchpads = HashMap<Int, PcTouchpad>()
    private val pressed = HashMap<Int, Int>()
    private val capture = MouseCapture(window) { pc.ps5Pad.capture(it) || touchpad(it) || captured(it) }

    override fun dispatchKeyEvent(event: KeyEvent): Boolean {
        if (pc.ps5Pad.capture(event) || gamepad.capture(event) || keyboard.capture(event)) return true
        // Android also synthesizes Back/Forward keys for some mouse buttons.
        if (keyboard.routing() && (event.isFromSource(InputDevice.SOURCE_MOUSE) ||
                event.isFromSource(InputDevice.SOURCE_MOUSE_RELATIVE)) &&
            (event.keyCode == KeyEvent.KEYCODE_BACK || event.keyCode == KeyEvent.KEYCODE_FORWARD)) return true
        if (event.repeatCount == 0) runCatching { emit(key(event).toString()) }
        return inner.dispatchKeyEvent(event)
    }

    override fun dispatchGenericMotionEvent(event: MotionEvent): Boolean {
        if (pc.ps5Pad.capture(event)) return true
        if (gamepad.capture(event)) return true
        if (touchpad(event)) return true
        runCatching { motion(event) }
        if (event.mouseSource() && keyboard.routing()) return true
        return inner.dispatchGenericMotionEvent(event)
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        if (!hasFocus) { touchpads.clear(); positions.clear() }
        pc.focus(hasFocus)
        inner.onWindowFocusChanged(hasFocus)
        capture.focus(hasFocus)
    }

    /** Captured mouse events that no focused view took. */
    override fun dispatchTrackballEvent(event: MotionEvent): Boolean =
        captured(event) || inner.dispatchTrackballEvent(event)

    // Kotlin delegation skips Java default methods, so the activity needs this passed on by hand.
    override fun onPointerCaptureChanged(hasCapture: Boolean) {
        capture.changed(hasCapture)
        // No release follows once the mouse belongs to the system again.
        if (!hasCapture) for (id in pressed.keys.toList()) emitButtons(id, "cancel", 0, InputDevice.SOURCE_MOUSE_RELATIVE)
        runCatching { emit(JSONObject().put("kind", "mouse_capture").put("layer", "android")
            .put("event", if (hasCapture) "held" else "lost").toString()) }
        inner.onPointerCaptureChanged(hasCapture)
    }

    /** Always consumed: Android turns an unhandled trackball event into arrow keys. */
    private fun captured(event: MotionEvent): Boolean {
        if (!event.isFromSource(InputDevice.SOURCE_MOUSE_RELATIVE)) return false
        if (capture.owns(event.deviceId) && !gamepad.ownsDevice(event.deviceId)) runCatching { mouse(event) }
        return true
    }

    override fun dispatchTouchEvent(event: MotionEvent): Boolean {
        if (gamepad.ownsDevice(event.deviceId)) return true
        if (touchpad(event)) return true
        if (event.mouseSource()) {
            runCatching { mouse(event) }
            if (keyboard.routing()) return true
        }
        return inner.dispatchTouchEvent(event)
    }

    private fun MotionEvent.mouseSource() = isFromSource(InputDevice.SOURCE_MOUSE) ||
        isFromSource(InputDevice.SOURCE_MOUSE_RELATIVE)

    // Some keyboard covers expose Android mouse events, others a separate indirect touch surface.
    // Do not interpret the headset touchscreen, XR taps or a controller touchpad as a PC mouse.
    private fun touchpad(event: MotionEvent): Boolean {
        if (event.mouseSource() || !event.isFromSource(InputDevice.SOURCE_TOUCHPAD)) return false
        val id = event.deviceId
        if (!keyboard.routing()) { touchpads.remove(id); return false }
        val device = event.device ?: return false
        if (!device.isExternal || device.isVirtual || PcGamepad.eligible(true,false,device.sources)) return false
        fun payload(kind: String) = JSONObject().put("kind",kind).put("device",id)
            .put("layer","android").put("pc_touchpad",true)
        fun scroll(v: Float, h: Float) {
            if (v.isFinite() && h.isFinite()) emit(payload("mouse_scroll").put("vertical",v.toDouble())
                .put("horizontal",h.toDouble()).toString())
        }
        if (event.actionMasked == MotionEvent.ACTION_SCROLL) {
            scroll(event.getAxisValue(MotionEvent.AXIS_VSCROLL),event.getAxisValue(MotionEvent.AXIS_HSCROLL))
            return true
        }
        val count = event.pointerCount
        if (count <= 0) return true
        var x = 0f
        var y = 0f
        for (i in 0 until count) { x += event.getX(i); y += event.getY(i) }
        val scale = device.getMotionRange(MotionEvent.AXIS_X,event.source)?.range?.takeIf { it > 0f }
            ?.let { 1600f / it } ?: 1f
        touchpads.getOrPut(id) { PcTouchpad() }.update(event.actionMasked, count, x * scale / count, y * scale / count,
            event.buttonState, event.eventTime,
            { mask -> emit(payload("mouse").put("buttons",mask).toString()) },
            { dx,dy -> emit(payload("mouse_motion").put("dx",dx.toDouble()).put("dy",dy.toDouble()).toString()) },
            ::scroll)
        return true
    }

    /** Raw key and scan codes tell a vendor remap (PICO head control) from the key it replaced. */
    private fun key(event: KeyEvent): JSONObject = JSONObject().put("kind", "key").put("layer", "android")
        .put("action", if (event.action == KeyEvent.ACTION_DOWN) "down" else "up")
        .put("code", keyCode(KeyEvent.keyCodeToString(event.keyCode), event.isPrintingKey))
        .put("keycode", if (event.isPrintingKey) 0 else event.keyCode).put("scan", if (event.isPrintingKey) 0 else event.scanCode)
        .put("source", sourceNames(event.source)).put("device", event.deviceId)
        .put("canceled", event.isCanceled).put("system", event.isSystem)

    private fun motion(event: MotionEvent) {
        if (event.mouseSource()) return mouse(event)
        if (event.actionMasked != MotionEvent.ACTION_MOVE) return
        if (!event.isFromSource(InputDevice.SOURCE_JOYSTICK) && !event.isFromSource(InputDevice.SOURCE_GAMEPAD)) return
        for (axis in AXES) {
            val id = "${event.deviceId}/$axis"
            val previous = axes[id] ?: 0
            val state = axisState(previous, event.getAxisValue(axis))
            if (state == previous) continue
            axes[id] = state
            emit(JSONObject().put("kind", "axis").put("layer", "android").put("axis", MotionEvent.axisToString(axis))
                .put("state", state).put("source", sourceNames(event.source)).put("device", event.deviceId).toString())
        }
    }

    /** Buttons and every move drive the in-app mouse cursor; the evidence record of a move ("mouse")
     *  only proves a pointer exists, at most every two seconds. */
    private fun mouse(event: MotionEvent) {
        val action = when (event.actionMasked) {
            MotionEvent.ACTION_DOWN -> "down"; MotionEvent.ACTION_UP -> "up"
            MotionEvent.ACTION_CANCEL -> "cancel"
            MotionEvent.ACTION_BUTTON_PRESS -> "button_press"; MotionEvent.ACTION_BUTTON_RELEASE -> "button_release"
            MotionEvent.ACTION_SCROLL -> "scroll"
            MotionEvent.ACTION_HOVER_MOVE, MotionEvent.ACTION_MOVE -> "move"
            else -> return
        }
        if (action == "scroll") {
            val vertical = event.getAxisValue(MotionEvent.AXIS_VSCROLL); val horizontal = event.getAxisValue(MotionEvent.AXIS_HSCROLL)
            if (vertical.isFinite() && horizontal.isFinite() && (vertical != 0f || horizontal != 0f))
                emit(JSONObject().put("kind", "mouse_scroll").put("layer", "android").put("vertical", vertical.toDouble())
                    .put("horizontal", horizontal.toDouble()).put("device", event.deviceId).toString())
        }
        if (action == "move") {
            val (dx, dy) = delta(event)
            if (dx != 0f || dy != 0f) emit(JSONObject().put("kind", "mouse_motion").put("layer", "android")
                .put("dx", dx.toDouble()).put("dy", dy.toDouble()).put("buttons", event.buttonState).put("device", event.deviceId).toString())
            val now = android.os.SystemClock.uptimeMillis()
            if (now - (hovered[event.deviceId] ?: Long.MIN_VALUE / 2) < MOVE_INTERVAL_MS) return
            hovered[event.deviceId] = now
        }
        // A touchpad presented as a mouse may deliver a tap as DOWN/UP with an empty mask.
        val buttons = when {
            action == "cancel" -> 0
            action == "down" && event.buttonState == 0 && keyboard.routing() -> MotionEvent.BUTTON_PRIMARY
            else -> event.buttonState
        }
        emitButtons(event.deviceId, action, buttons, event.source)
    }

    private fun emitButtons(device: Int, action: String, buttons: Int, source: Int) {
        if (buttons == 0) pressed.remove(device) else pressed[device] = buttons
        emit(JSONObject().put("kind", "mouse").put("layer", "android").put("action", action)
            .put("buttons", buttons).put("source", sourceNames(source)).put("device", device).toString())
    }

    /** Relative counts of this batched move: they keep coming when the system cursor has hit the
     *  window edge. Without them the change in position stands in. */
    private fun delta(event: MotionEvent): Pair<Float, Float> {
        var dx = 0f; var dy = 0f
        for (i in 0 until event.historySize) {
            dx += event.getHistoricalAxisValue(MotionEvent.AXIS_RELATIVE_X, i)
            dy += event.getHistoricalAxisValue(MotionEvent.AXIS_RELATIVE_Y, i)
        }
        dx += event.getAxisValue(MotionEvent.AXIS_RELATIVE_X); dy += event.getAxisValue(MotionEvent.AXIS_RELATIVE_Y)
        if (event.isFromSource(InputDevice.SOURCE_MOUSE_RELATIVE) && dx == 0f && dy == 0f) {
            dx = event.x; dy = event.y
            for (i in 0 until event.historySize) { dx += event.getHistoricalX(i); dy += event.getHistoricalY(i) }
            return relativeOrPosition(dx, dy, null, 0f, 0f)
        }
        val previous = positions.put(event.deviceId, event.x to event.y)
        return relativeOrPosition(dx, dy, previous, event.x, event.y)
    }

    companion object {
        fun relativeOrPosition(dx: Float, dy: Float, previous: Pair<Float, Float>?, x: Float, y: Float): Pair<Float, Float> = when {
            !dx.isFinite() || !dy.isFinite() -> 0f to 0f
            dx != 0f || dy != 0f -> dx to dy
            previous == null || !x.isFinite() || !y.isFinite() -> 0f to 0f
            else -> (x - previous.first) to (y - previous.second)
        }

        private val AXES = intArrayOf(MotionEvent.AXIS_X, MotionEvent.AXIS_Y, MotionEvent.AXIS_Z, MotionEvent.AXIS_RZ,
            MotionEvent.AXIS_RX, MotionEvent.AXIS_RY, MotionEvent.AXIS_HAT_X, MotionEvent.AXIS_HAT_Y,
            MotionEvent.AXIS_LTRIGGER, MotionEvent.AXIS_RTRIGGER, MotionEvent.AXIS_BRAKE, MotionEvent.AXIS_GAS)
        private const val MOVE_INTERVAL_MS = 2000L
        private val SOURCES = listOf(InputDevice.SOURCE_KEYBOARD to "keyboard", InputDevice.SOURCE_DPAD to "dpad",
            InputDevice.SOURCE_GAMEPAD to "gamepad", InputDevice.SOURCE_JOYSTICK to "joystick",
            InputDevice.SOURCE_MOUSE to "mouse", InputDevice.SOURCE_MOUSE_RELATIVE to "mouse_relative",
            InputDevice.SOURCE_TOUCHSCREEN to "touchscreen", InputDevice.SOURCE_TOUCHPAD to "touchpad",
            InputDevice.SOURCE_TRACKBALL to "trackball", InputDevice.SOURCE_STYLUS to "stylus",
            InputDevice.SOURCE_ROTARY_ENCODER to "rotary")
        private var listener: InputManager.InputDeviceListener? = null

        /** Capture itself renames a mouse's source to MOUSE_RELATIVE. */
        fun mouse(external: Boolean, virtual: Boolean, sources: Int) = external && !virtual &&
            (sources and InputDevice.SOURCE_MOUSE == InputDevice.SOURCE_MOUSE ||
                sources and InputDevice.SOURCE_MOUSE_RELATIVE == InputDevice.SOURCE_MOUSE_RELATIVE) &&
            !PcGamepad.eligible(external, virtual, sources)

        /** See [MouseCapture]. The scene releases it whenever the system or its keyboard is in front. */
        fun captureMouse(activity: Activity, enabled: Boolean) = activity.runOnUiThread {
            (activity.window?.callback as? ExternalInputProbe)?.capture?.request(enabled)
        }

        fun sourceNames(source: Int): JSONArray {
            val names = JSONArray()
            for ((mask, name) in SOURCES) if (source and mask == mask) names.put(name)
            return names
        }

        /** Unknown vendor codes stay numeric ("1001"); a printing key could be typed text. */
        fun keyCode(name: String, printing: Boolean): String = if (printing) "printable" else name

        /** Hysteresis keeps a resting stick near the threshold from flooding the log. */
        fun axisState(previous: Int, value: Float): Int = when {
            !value.isFinite() -> 0
            value > 0.6f -> 1
            value < -0.6f -> -1
            previous != 0 && value * previous > 0.4f -> previous
            else -> 0
        }

        private fun device(device: InputDevice, event: String): JSONObject {
            val record = JSONObject().put("kind", "device").put("layer", "android").put("event", event)
                .put("device", device.id).put("source", sourceNames(device.sources))
                .put("vendor", device.vendorId).put("product", device.productId)
                .put("external", device.isExternal).put("virtual", device.isVirtual)
                .put("keyboard", when (device.keyboardType) {
                    InputDevice.KEYBOARD_TYPE_ALPHABETIC -> "alphabetic"
                    InputDevice.KEYBOARD_TYPE_NON_ALPHABETIC -> "non_alphabetic"; else -> "none" })
            if (PadLayout.misnamed(device)) record.put("keys","renamed")
            // Built-in names identify hardware ("gpio-keys"); paired devices may carry a person's name.
            if (!device.isExternal) record.put("name", device.name)
            return record
        }

        fun install(activity: Activity, pc: PcConnection, emit: (String) -> Unit) = activity.runOnUiThread {
            val window = activity.window ?: return@runOnUiThread
            val current = window.callback ?: return@runOnUiThread
            if (current is ExternalInputProbe) return@runOnUiThread
            val probe = ExternalInputProbe(window, current, pc, emit)
            pc.ps5Pad.capture = { on -> activity.runOnUiThread { probe.capture.touchpad(on) } }
            val keyboard = pc.keyboard
            val gamepad = pc.gamepad
            window.callback = probe
            val input = activity.getSystemService(InputManager::class.java) ?: return@runOnUiThread
            fun note(id: Int, action: String) {
                val pad = input.getInputDevice(id) ?: return
                gamepad.device(id,PcGamepad.eligible(pad.isExternal,pad.isVirtual,pad.sources))
                keyboard.device(id,PcKeyboard.eligible(pad.isExternal,pad.isVirtual,pad.keyboardType,pad.sources))
                probe.capture.device(id,mouse(pad.isExternal,pad.isVirtual,pad.sources))
                runCatching { emit(device(pad,action).toString()) }
            }
            for (id in input.inputDeviceIds) note(id,"present")
            val watch = object : InputManager.InputDeviceListener {
                override fun onInputDeviceAdded(id: Int) = note(id,"added")
                override fun onInputDeviceRemoved(id: Int) {
                    gamepad.device(id,false)
                    PadLayout.forget(id)
                    keyboard.device(id,false)
                    probe.capture.device(id,false)
                    probe.pressed.remove(id)
                    probe.positions.remove(id)
                    probe.touchpads.remove(id)
                    probe.hovered.remove(id)
                    runCatching { emit(JSONObject().put("kind", "device").put("layer", "android").put("event", "removed").put("device", id).toString()) }
                }
                override fun onInputDeviceChanged(id: Int) = note(id,"changed")
            }
            input.registerInputDeviceListener(watch, Handler(Looper.getMainLooper()))
            listener = watch
        }

        fun close(activity: Activity) = activity.runOnUiThread {
            val window = activity.window
            (window?.callback as? ExternalInputProbe)?.let { it.capture.close(); window.callback = it.inner }
            listener?.let { activity.getSystemService(InputManager::class.java)?.unregisterInputDeviceListener(it) }
            listener = null
        }
    }
}
