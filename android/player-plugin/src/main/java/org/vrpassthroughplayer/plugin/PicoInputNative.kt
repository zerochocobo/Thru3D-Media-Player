package org.vrpassthroughplayer.plugin

import android.os.Build
import android.util.Log

/**
 * PICO's system keyboard takes XR input focus from immersive apps, and the shell ignores clicks
 * outside it, so OpenXR stops reporting controllers while it is shown. The PICO runtime in this
 * process reads them through libtrackingclient.pxr.so, which keeps answering; quest_pico_input
 * copies its raw controller pose and key blocks for Godot (pico_keyboard_outside.gd).
 */
object PicoInputNative {
    const val SIZE = 4 + 2 * 0x70 + 2 * (4 + 80)
    @Volatile private var loaded = 0 // 0 untried, 1 ready, -1 unavailable

    @JvmStatic private external fun sample(out: ByteArray): Int

    private fun load(): Boolean {
        if (loaded != 0) return loaded > 0
        synchronized(this) {
            if (loaded != 0) return loaded > 0
            loaded = try {
                // Layout read on PICO OS 5 (Android 10–14) only.
                check(Build.VERSION.SDK_INT in 29..34) { "sdk ${Build.VERSION.SDK_INT}" }
                System.loadLibrary("quest_pico_input")
                1
            } catch (error: Throwable) {
                Log.w("PicoInput", "unavailable: ${error.javaClass.simpleName}: ${error.message}")
                -1
            }
        }
        return loaded > 0
    }

    /** Raw blocks, or empty when the library or the tracking client is unavailable. */
    fun read(): ByteArray {
        if (!load()) return ByteArray(0)
        val out = ByteArray(SIZE)
        return try {
            if (sample(out) == SIZE) out else ByteArray(0)
        } catch (error: Throwable) {
            Log.w("PicoInput", "read failed: ${error.message}")
            loaded = -1
            ByteArray(0)
        }
    }
}
