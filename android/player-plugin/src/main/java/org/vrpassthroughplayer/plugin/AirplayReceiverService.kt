package org.vrpassthroughplayer.plugin

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.net.wifi.WifiManager
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.util.Log

/** Same connected-device lifetime as WebBookmarkService, owned only by the receive switch.
 * It ends when the app leaves the front with nobody sending ([AirplayStandby]) and starts again on return,
 * so a start and a stop can follow each other at once. CPU/Wi-Fi locks cover active senders only. */
class AirplayReceiverService : Service() {
    companion object {
        private const val CHANNEL = "airplay_receiver"
        private class Lease(val stop: () -> Unit) { @Volatile var active = false; var shown = false }
        @Volatile private var lease: Lease? = null
        private val gate = Any()
        /** Which removed task ends reception: the player's own, not the window of window mode, which goes at every return. */
        internal fun endsWith(root: String?) = root != QuestPanelActivity::class.java.name
        internal fun begin(context: Context, stop: () -> Unit) {
            val next = Lease(stop); lease = next
            try { context.startForegroundService(Intent(context, AirplayReceiverService::class.java)) }
            catch (failure: Exception) { if (lease === next) lease = null; throw failure }
        }
        internal fun active(context: Context, value: Boolean) {
            val current = lease ?: return
            if (current.active == value) return
            current.active = value
            runCatching { context.startService(Intent(context, AirplayReceiverService::class.java)) }
                .onFailure { Log.e("Thru3D-Airplay", "Service active update failed exception=${it.javaClass.simpleName}") }
        }
        /** Android ends the whole app when a foreground service is stopped before it has shown its notification.
         * A service still on its way there finds no lease and stops itself. */
        internal fun end(context: Context) { synchronized(gate) {
            val shown = lease?.shown == true
            lease = null
            if (shown) context.stopService(Intent(context, AirplayReceiverService::class.java))
        } }
    }
    private var owner: Lease? = null
    private var cpu: PowerManager.WakeLock? = null
    private var wifi: WifiManager.WifiLock? = null
    private val handler = Handler(Looper.getMainLooper())
    private val renew = object : Runnable {
        override fun run() {
            if (owner !== lease || owner?.active != true) return
            if (runCatching { cpu?.acquire(4 * 60 * 1000L) }
                .onFailure { Log.e("Thru3D-Airplay", "Service CPU lease failed exception=${it.javaClass.simpleName}") }
                .isFailure) { finish(); return }
            handler.postDelayed(this, 3 * 60 * 1000L)
        }
    }
    override fun onBind(intent: Intent?) = null
    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        try {
            val current = synchronized(gate) {
                val held = lease
                if (held != null) owner = held
                show()
                held?.shown = true
                held
            }
            if (current == null) { releaseLocks(); stopSelf(startId); return START_NOT_STICKY }
            handler.removeCallbacks(renew)
            if (current.active) {
                if (cpu == null) cpu = getSystemService(PowerManager::class.java).newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "Thru3D:Airplay").apply { setReferenceCounted(false) }
                renew.run()
                @Suppress("DEPRECATION")
                if (wifi == null) wifi = (applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager)
                    .createWifiLock(WifiManager.WIFI_MODE_FULL_HIGH_PERF, "Thru3D:Airplay").apply { setReferenceCounted(false); acquire() }
            } else releaseLocks()
        } catch (failure: Exception) {
            Log.e("Thru3D-Airplay", "Foreground service failed exception=${failure.javaClass.simpleName}")
            finish()
        }
        return START_NOT_STICKY
    }
    private fun show() {
        val manager = getSystemService(NotificationManager::class.java)
        manager.createNotificationChannel(NotificationChannel(CHANNEL, "Cast reception", NotificationManager.IMPORTANCE_LOW))
        val notification = Notification.Builder(this, CHANNEL).setSmallIcon(android.R.drawable.ic_menu_share)
            .setContentTitle("Thru3D").setContentText("Cast reception").setOngoing(true).build()
        startForeground(8792, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE)
    }
    private fun releaseLocks() {
        handler.removeCallbacks(renew)
        runCatching { if (cpu?.isHeld == true) cpu?.release() }; cpu = null
        runCatching { if (wifi?.isHeld == true) wifi?.release() }; wifi = null
    }
    private fun finish() {
        val current = owner
        if (current != null && lease === current) { lease = null; current.stop() }
        stopSelf()
    }
    override fun onTaskRemoved(rootIntent: Intent?) { if (endsWith(rootIntent?.component?.className)) finish() }
    override fun onDestroy() {
        releaseLocks()
        val current = owner; owner = null
        if (current != null && lease === current) { lease = null; current.stop() }
        super.onDestroy()
    }
}
