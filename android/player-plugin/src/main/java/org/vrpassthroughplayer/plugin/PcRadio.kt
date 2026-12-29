package org.vrpassthroughplayer.plugin

import android.content.Context
import android.net.wifi.WifiManager

/**
 * Keeps Wi-Fi out of power saving while a desktop is streaming, with the two locks Moonlight holds.
 * Between packets a sleeping radio delays the next one, which shows as stutter on a good network.
 * Used on the connection executor only. A refused lock never stops the stream.
 */
internal class PcRadio(private val take: (Int) -> () -> Unit) {
    constructor(context: () -> Context?) : this({ mode: Int -> lock(context(), mode) })
    private val held = mutableListOf<() -> Unit>()

    /** Returns fixed labels for the diagnostic log. */
    fun hold(): String {
        release()
        return MODES.joinToString(" ") { (name, mode) ->
            "$name=" + runCatching { held += take(mode) }.isSuccess
        }
    }

    fun release() {
        held.forEach { runCatching(it) }
        held.clear()
    }

    companion object {
        @Suppress("DEPRECATION")
        private val MODES = listOf("high_perf" to WifiManager.WIFI_MODE_FULL_HIGH_PERF,
            "low_latency" to WifiManager.WIFI_MODE_FULL_LOW_LATENCY)

        private fun lock(app: Context?, mode: Int): () -> Unit {
            val lock = (app?.getSystemService(Context.WIFI_SERVICE) as WifiManager).createWifiLock(mode, "Thru3D:PC")
            lock.setReferenceCounted(false)
            lock.acquire()
            return { lock.release() }
        }
    }
}
