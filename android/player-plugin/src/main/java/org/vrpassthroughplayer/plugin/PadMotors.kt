package org.vrpassthroughplayer.plugin

import android.annotation.SuppressLint
import android.os.Build
import android.os.CombinedVibration
import android.os.VibrationEffect
import android.util.Log
import android.view.InputDevice
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicReference

/** What is asked while the last one is still under way replaces what waits. A strength changes with every
 * look at the game's vibration, and a gamepad that takes them slowly must not play them late. */
internal class LatestOnly(private val run: (Runnable) -> Unit) {
    private val next = AtomicReference<(() -> Unit)?>()
    operator fun invoke(act: () -> Unit) {
        if (next.getAndSet(act) == null) run { next.getAndSet(null)?.let { runCatching(it) } }
    }
}

/** The motors of a gamepad connected to the headset. Strengths are 0..255. */
internal interface PadMotors {
    val count: Int
    fun run(heavy: Int, light: Int, ms: Long)
    fun stop()

    companion object {
        private const val PERIOD = 20
        /** Android hands each effect to the input service and waits for it. The frame must not. */
        private val line = Executors.newSingleThreadExecutor { Thread(it,"PC-motors").apply { isDaemon = true } }

        private val latest = LatestOnly { line.execute(it) }

        private fun later(play: () -> Unit) = latest(play)

        /** Null when Android finds no motor: it has no driver for that gamepad, or the gamepad has none. */
        fun of(id: Int): PadMotors? = runCatching { InputDevice.getDevice(id)?.let(::find) }
            .onFailure { Log.w("Thru3D-PC","Gamepad motors: ${it.javaClass.simpleName}") }.getOrNull()

        private fun find(device: InputDevice): PadMotors? {
            if (Build.VERSION.SDK_INT >= 31 && device.vibratorManager.vibratorIds.size > 1) return Two(device)
            @Suppress("DEPRECATION")
            return if (device.vibrator.hasVibrator()) One(device) else null
        }

        /** One motor for both. The heavy one is what a player feels most. */
        fun together(heavy: Int, light: Int): Int = (heavy * .8f + light * .33f).toInt().coerceIn(1,255)

        /** A motor that only knows on and off runs for a part of every 20 ms: off, on, off, on … */
        fun pulses(strength: Int, ms: Long): LongArray {
            val on = (strength * PERIOD / 255).coerceIn(1,PERIOD)
            if (on == PERIOD) return longArrayOf(0,ms)
            return LongArray((ms / PERIOD).toInt() * 2) { if (it == 0) 0L else if (it % 2 == 1) on.toLong() else (PERIOD - on).toLong() }
        }
    }

    // Vibrating an input device asks for no permission, unlike the headset's own motor.
    @SuppressLint("MissingPermission","NewApi")
    private class Two(device: InputDevice) : PadMotors {
        private val manager = device.vibratorManager
        private val ids = manager.vibratorIds
        override val count = ids.size
        override fun run(heavy: Int, light: Int, ms: Long) {
            val both = CombinedVibration.startParallel()
            if (heavy > 0) both.addVibrator(ids[0],VibrationEffect.createOneShot(ms,heavy.coerceAtMost(255)))
            if (light > 0) both.addVibrator(ids[1],VibrationEffect.createOneShot(ms,light.coerceAtMost(255)))
            later { manager.vibrate(both.combine()) }
        }
        override fun stop() = later { manager.cancel() }
    }

    @SuppressLint("MissingPermission")
    @Suppress("DEPRECATION")
    private class One(device: InputDevice) : PadMotors {
        private val motor = device.vibrator
        override val count = 1
        override fun run(heavy: Int, light: Int, ms: Long) {
            val strength = together(heavy,light)
            later {
                motor.vibrate(if (motor.hasAmplitudeControl()) VibrationEffect.createOneShot(ms,strength)
                    else VibrationEffect.createWaveform(pulses(strength,ms),-1))
            }
        }
        override fun stop() = later { motor.cancel() }
    }
}
