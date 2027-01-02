package org.vrpassthroughplayer.plugin

import android.annotation.SuppressLint
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.lights.Light
import android.hardware.lights.LightState
import android.hardware.lights.LightsManager
import android.hardware.lights.LightsRequest
import android.os.Build
import android.os.Handler
import android.os.HandlerThread
import android.view.InputDevice
import android.view.KeyEvent
import android.view.MotionEvent

/** What a gamepad connected to the headset has beyond keys, sticks and motors. */
internal interface PadParts {
    val sensors: Boolean
    val touchpad: Boolean
    val light: Boolean
    /** Whether an event of device [id] is this gamepad's: its touchpad may be a device of its own. */
    fun owns(id: Int): Boolean
    /** Turning x y z in rad/s, pull x y z in g, and the sensor's own clock in microseconds. */
    fun listen(tell: (FloatArray, Long) -> Unit)
    fun deaf()
    fun glow(rgb: Int)
    fun close()
}

/**
 * Sensors, touchpad and light bar of the gamepad that plays on a PS5, through the headset's own driver, by
 * cable and by Bluetooth alike. A computer sees an Xbox gamepad, which has none of them. The sensors are
 * only read when the player chose them. Window callbacks, the sensor thread and the player share the lock.
 */
internal class Ps5Pad(
    private val find: (Int) -> PadParts? = AndroidPadParts.Companion::of,
    private val sensors: (FloatArray, Long) -> Unit = { numbers, us -> Ps5Native.sensors(numbers,us) },
    touch: (Boolean, IntArray) -> Unit = { press, at -> Ps5Native.touchpad(press,at[0],at[1],at[2],at[3]) }
) {
    companion object {
        const val SENSORS = 1
        const val TOUCHPAD = 2
        const val LIGHT = 4
        /** From [Ps5Native.pad]. */
        private const val COLOURED = 1 shl 24
    }

    private val fingers = PadTouch(touch)
    private var held: Int? = null
    private var parts: PadParts? = null
    private var wanted = false
    private var listening = false
    private var shown = -1

    /** Asks for the touchpad's own fingers. Without it Android makes a mouse pointer of them. */
    @Volatile var capture: (Boolean) -> Unit = {}

    /** [id] is the gamepad lent to the console, null for none, and [asked] what the console wants of it.
     * Returns what it has and this headset can reach, -1 while none is lent. */
    @Synchronized fun follow(id: Int?, asked: Int = 0): Int {
        if (id != held) {
            drop()
            held = id
            parts = id?.let(find)
            if (parts?.touchpad == true) capture(true)
            tune()
        }
        if (id == null) return -1
        val now = parts ?: return 0
        if (now.light && asked and COLOURED != 0) {
            val rgb = asked and 0xffffff
            if (rgb != shown) { shown = rgb; now.glow(rgb) }
        }
        return (if (now.sensors) SENSORS else 0) or (if (now.touchpad) TOUCHPAD else 0) or (if (now.light) LIGHT else 0)
    }

    @Synchronized fun motion(on: Boolean) {
        wanted = on
        tune()
    }

    private fun tune() {
        val on = wanted && parts?.sensors == true
        if (on == listening) return
        listening = on
        if (on) parts?.listen(::felt) else {
            parts?.deaf()
            sensors(floatArrayOf(),0)
        }
    }

    /** One more may be on its way when the gamepad is given back. */
    @Synchronized private fun felt(numbers: FloatArray, us: Long) {
        if (listening) sensors(numbers,us)
    }

    private fun drop() {
        if (held == null) return
        fingers.clear()
        if (listening) {
            listening = false
            parts?.deaf()
            sensors(floatArrayOf(),0)
        }
        if (parts?.touchpad == true) capture(false)
        parts?.close()
        parts = null
        shown = -1
    }

    /** All fingers that are down, see [PadTouch.update]. False when the touchpad is not the player's. */
    @Synchronized fun touch(device: Int, ids: IntArray, spots: FloatArray, press: Boolean): Boolean {
        if (parts?.owns(device) != true) return false
        fingers.update(ids,spots,press)
        return true
    }

    @Synchronized fun click(device: Int, down: Boolean): Boolean {
        if (held != device) return false
        fingers.click(down)
        return true
    }

    fun capture(event: MotionEvent): Boolean {
        if (!event.isFromSource(InputDevice.SOURCE_TOUCHPAD)) return false
        val range = { axis: Int -> event.device?.getMotionRange(axis,InputDevice.SOURCE_TOUCHPAD) }
        val across = range(MotionEvent.AXIS_X)
        val along = range(MotionEvent.AXIS_Y)
        fun part(value: Float, range: InputDevice.MotionRange?, size: Int) =
            if (range != null && range.range > 1f) (value - range.min) / range.range else value / size
        val leaving = when (event.actionMasked) {
            MotionEvent.ACTION_POINTER_UP -> event.actionIndex
            MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> -1
            else -> event.pointerCount
        }
        val down = (0 until event.pointerCount).filter { leaving >= 0 && it != leaving }
        val spots = FloatArray(down.size * 2)
        for ((i, at) in down.withIndex()) {
            spots[i * 2] = part(event.getX(at),across,PadTouch.WIDE)
            spots[i * 2 + 1] = part(event.getY(at),along,PadTouch.HIGH)
        }
        return touch(event.deviceId,IntArray(down.size) { event.getPointerId(down[it]) },spots,
            event.buttonState != 0 && leaving >= 0)
    }

    /** The press of the touchpad as a key: where there is no driver for it. */
    fun capture(event: KeyEvent): Boolean {
        val device = event.device ?: return false
        if (device.vendorId != PadLayout.SONY) return false
        val code = if (PadLayout.misnamed(device)) PadLayout.key(event.scanCode,event.keyCode) else event.keyCode
        return code == KeyEvent.KEYCODE_BUTTON_1 &&
            click(event.deviceId,event.action == KeyEvent.ACTION_DOWN && !event.isCanceled)
    }
}

/** Sensors and lights of a gamepad are in Android from version 12 on. */
@SuppressLint("NewApi")
internal class AndroidPadParts private constructor(private val ids: Set<Int>, private val source: InputDevice?,
    private val lamp: InputDevice?, override val touchpad: Boolean) : PadParts {
    companion object {
        private const val GRAVITY = 9.80665f
        /** The console is told at most every 8 ms. */
        private const val PERIOD_US = 5000

        /** Closing a session darkens the light bar, so it stays open until the gamepad is gone. */
        private val lamps = HashMap<Int, Pair<LightsManager.LightsSession, LightState>>()

        fun of(id: Int): PadParts? = runCatching {
            val pad = InputDevice.getDevice(id) ?: return null
            // One controller can be several devices: keys, sensors and touchpad each have their own.
            val same = InputDevice.getDeviceIds().toList().mapNotNull(InputDevice::getDevice)
                .filter { it.vendorId == pad.vendorId && it.productId == pad.productId && !it.isVirtual }
            val all = listOf(pad) + same.filter { it.id != id && it.descriptor == pad.descriptor } +
                same.filter { it.id != id && it.descriptor != pad.descriptor }
            val modern = Build.VERSION.SDK_INT >= 31
            val pointer = all.firstOrNull { it.supportsSource(InputDevice.SOURCE_TOUCHPAD) || it.supportsSource(InputDevice.SOURCE_MOUSE) }
            AndroidPadParts(setOfNotNull(id,pointer?.id),
                if (modern) all.firstOrNull { it.sensor(Sensor.TYPE_GYROSCOPE) != null && it.sensor(Sensor.TYPE_ACCELEROMETER) != null } else null,
                if (modern) all.firstOrNull { it.bar() != null } else null, pointer != null)
        }.getOrNull()

        private fun InputDevice.sensor(type: Int): Sensor? = sensorManager.getDefaultSensor(type)
        private fun InputDevice.bar(): Light? = lightsManager.lights.firstOrNull {
            it.type == Light.LIGHT_TYPE_INPUT && it.hasRgbControl()
        }
    }

    override val sensors = source != null
    override val light = lamp != null
    override fun owns(id: Int) = id in ids

    private val line = if (sensors || light) HandlerThread("PS5-pad").apply { start() } else null
    private val work = line?.let { Handler(it.looper) }
    private fun later(act: () -> Unit) { work?.post { runCatching(act) } }

    private var ear: SensorEventListener? = null

    override fun listen(tell: (FloatArray, Long) -> Unit) {
        val pad = source ?: return
        val listener = object : SensorEventListener {
            private val numbers = FloatArray(6)
            private var pulled = false
            override fun onAccuracyChanged(sensor: Sensor, accuracy: Int) {}
            override fun onSensorChanged(event: SensorEvent) {
                if (event.values.size < 3) return
                if (event.sensor.type == Sensor.TYPE_ACCELEROMETER) {
                    for (i in 0..2) numbers[3 + i] = event.values[i] / GRAVITY
                    pulled = true
                } else if (event.sensor.type == Sensor.TYPE_GYROSCOPE && pulled) {
                    for (i in 0..2) numbers[i] = event.values[i]
                    tell(numbers.copyOf(),event.timestamp / 1000)
                }
            }
        }
        ear = listener
        later {
            for (type in intArrayOf(Sensor.TYPE_ACCELEROMETER,Sensor.TYPE_GYROSCOPE))
                pad.sensor(type)?.let { pad.sensorManager.registerListener(listener,it,PERIOD_US,work) }
        }
    }

    override fun deaf() {
        val listener = ear ?: return
        ear = null
        later { source?.sensorManager?.unregisterListener(listener) }
    }

    override fun glow(rgb: Int) = later {
        val pad = lamp ?: return@later
        val bar = pad.bar() ?: return@later
        val (session, _) = synchronized(lamps) {
            for (gone in lamps.keys - InputDevice.getDeviceIds().toSet()) lamps.remove(gone)?.first?.let { runCatching { it.close() } }
            lamps.getOrPut(pad.id) { pad.lightsManager.openSession() to pad.lightsManager.getLightState(bar) }
        }
        session.requestLights(LightsRequest.Builder()
            .addLight(bar,LightState.Builder().setColor(0xff000000.toInt() or rgb).build()).build())
    }

    override fun close() {
        // As it was before the console coloured it.
        later {
            val pad = lamp ?: return@later
            val bar = pad.bar() ?: return@later
            val (session, before) = synchronized(lamps) { lamps[pad.id] } ?: return@later
            session.requestLights(LightsRequest.Builder().addLight(bar,before).build())
        }
        line?.quitSafely()
    }
}
