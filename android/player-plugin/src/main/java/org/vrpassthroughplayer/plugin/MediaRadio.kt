package org.vrpassthroughplayer.plugin

import android.content.Context
import android.net.wifi.WifiManager
import android.os.Build
import android.os.SystemClock
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean

/**
 * Asks the system to keep Wi-Fi out of power saving while a film is read from the network and while
 * the library is asking a network source. Three cloud logs from Space Pro headsets
 * have their answers arriving in batches two seconds apart, the pace of a radio that sleeps in
 * between; opening and jumping wait out one batch per read. The router could do the same, so the link
 * record says whether the lock was held. A refused lock never stops anything.
 *
 * [later] runs its tasks one after another on one thread; [take] returns how to let the lock go.
 */
internal class MediaRadio(
    private val take: () -> (() -> Unit),
    private val later: (Long, () -> Unit) -> Unit,
    private val clock: () -> Long,
    private val log: (String) -> Unit = {},
) {
    private val films = HashSet<Any>()
    private var until = Long.MIN_VALUE
    private var foreground = true
    private var letGo: (() -> Unit)? = null
    private var checking = false
    private val asked = AtomicBoolean()

    /** Fixed labels for the diagnostic log: off, held or refused. */
    @Volatile var state = "off"
        private set

    /** [film] is being read from the network, until the same key is reported as done. */
    fun reading(film: Any, active: Boolean) = later(0) {
        if (if (active) films.add(film) else films.remove(film)) settle()
    }

    /** The library asked a network source something; posters ask dozens of times a second. */
    fun browsing() {
        if (!asked.compareAndSet(false, true)) return
        later(0) {
            asked.set(false)
            until = clock() + BROWSE_MS
            settle()
            if (!checking) { checking = true; later(BROWSE_MS, ::check) }
        }
    }

    /** A headset that sleeps or shows another app has no use for a radio kept awake. */
    fun foreground(active: Boolean) = later(0) { foreground = active; settle() }

    private fun check() {
        val left = until - clock()
        if (left > 0) return later(left, ::check)
        checking = false
        settle()
    }

    private fun settle() {
        val wanted = foreground && (films.isNotEmpty() || clock() < until)
        val held = letGo
        if (wanted == (held != null)) return
        val now = if (wanted) runCatching { letGo = take() }.fold({ "held" }, { "refused" })
            else { letGo = null; runCatching { held?.invoke() }; "off" }
        if (now != state) { state = now; log("wifi_lock=$now films=${films.size}") }
    }

    companion object {
        const val BROWSE_MS = 20_000L
        @Volatile private var one: MediaRadio? = null

        /**
         * Before Android 14 the high performance lock only keeps the radio awake. From 14 on the system turns it
         * into the low latency one, which "may reduce throughput" (WifiManager reference), so there it is
         * asked for only on the headset whose logs show the pauses.
         */
        internal fun wanted(sdk: Int, device: String): Boolean = sdk < 34 || device == LayerAlphaPolicy.SPACE_PRO

        /** Null where the lock is not asked for. Debug builds: debug.vrpp.wifi.lock 0 = never, 1 = on any headset. */
        fun shared(context: Context?): MediaRadio? {
            one?.let { return it }
            val app = context?.applicationContext ?: return null
            when (debugChoice()) {
                "0" -> return null
                "1" -> Unit
                else -> if (!wanted(Build.VERSION.SDK_INT, Build.DEVICE.orEmpty())) return null
            }
            return synchronized(this) { one ?: create(app).also { one = it } }
        }

        /** For the link record: what the lock is doing, or that this headset does not ask for it. */
        fun state(): String = one?.state ?: "unused"

        private fun create(app: Context): MediaRadio {
            val thread = Executors.newSingleThreadScheduledExecutor { task -> Thread(task, "QuestMediaRadio").apply { isDaemon = true } }
            return MediaRadio({ lock(app) }, { delay, task -> thread.schedule({ runCatching(task) }, delay, TimeUnit.MILLISECONDS) },
                SystemClock::elapsedRealtime) { android.util.Log.i("QuestPlayer", "Media radio: $it") }
        }

        @Suppress("DEPRECATION")
        private fun lock(app: Context): () -> Unit {
            val lock = (app.getSystemService(Context.WIFI_SERVICE) as WifiManager)
                .createWifiLock(WifiManager.WIFI_MODE_FULL_HIGH_PERF, "Thru3D:Media")
            lock.setReferenceCounted(false)
            lock.acquire()
            return { lock.release() }
        }

        private fun debugChoice(): String = if (!BuildConfig.DEBUG) "" else try {
            Class.forName("android.os.SystemProperties").getMethod("get", String::class.java)
                .invoke(null, "debug.vrpp.wifi.lock") as? String ?: ""
        } catch (_: Throwable) { "" }
    }
}
