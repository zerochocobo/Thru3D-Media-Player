package org.vrpassthroughplayer.plugin

import android.app.Activity
import android.app.ActivityManager
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.Process
import android.os.SystemClock
import android.util.Log
import java.io.File

/**
 * Restart that starts the new instance only after the old process is gone.
 *
 * Godot's ProcessPhoenix starts the launch intent first and kills the old process right after. While
 * the old process is still alive the system can hand the new activity to it, and the kill then takes
 * the new activity with it. PICO OS 6 (Space Pro, Android 16, log FEQS6G48) ended there: both
 * processes gone and nothing relaunched; PICO 4 Ultra came back after 8 s. Here the old process is
 * killed first, and this activity, still visible in its own task, starts the launch intent once the
 * system no longer lists the process.
 */
class RelaunchActivity : Activity() {
    private val handler = Handler(Looper.getMainLooper())
    private var victim = -1
    private var deadline = 0L
    private var started = false

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        victim = intent?.getIntExtra(EXTRA_PID, -1) ?: -1
        deadline = SystemClock.elapsedRealtime() + WAIT_MS
        if (victim > 0 && victim != Process.myPid()) Process.killProcess(victim)
        handler.post(::poll)
    }

    private fun poll() {
        if (started) return
        if (alive(victim) && SystemClock.elapsedRealtime() < deadline) { handler.postDelayed(::poll, POLL_MS); return }
        // The system learns of the death through a binder callback; give it one more beat.
        handler.postDelayed(::relaunch, SETTLE_MS)
    }

    private fun relaunch() {
        if (started) return
        started = true
        runCatching {
            val launch = packageManager.getLaunchIntentForPackage(packageName) ?: error("no launch activity")
            launch.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TASK)
            startActivity(launch)
        }.onFailure { Log.w(TAG, "Relaunch failed", it) }
        finishAndRemoveTask()
        Runtime.getRuntime().exit(0)
    }

    private fun alive(pid: Int): Boolean {
        if (pid <= 0) return false
        if (File("/proc/$pid").exists()) return true
        val manager = getSystemService(Context.ACTIVITY_SERVICE) as? ActivityManager ?: return false
        return runCatching { manager.runningAppProcesses.orEmpty().any { it.pid == pid } }.getOrDefault(false)
    }

    companion object {
        private const val TAG = "QuestRelaunch"
        const val EXTRA_PID = "relaunch_pid"
        private const val WAIT_MS = 3000L
        private const val POLL_MS = 50L
        private const val SETTLE_MS = 250L
        /** How long the old process waits to be killed before it falls back to Godot's restart. */
        const val FALLBACK_MS = 5000L

        /**
         * PICO uses this path; elsewhere Godot's restart is kept, since it works there.
         * `adb shell setprop debug.vrpp.relaunch 1` forces this path, `0` forces Godot's.
         */
        fun preferred(manufacturer: String?, brand: String?, property: String?): Boolean = when (property) {
            "1" -> true
            "0" -> false
            else -> UsbClaimPolicy.pico(manufacturer, brand)
        }

        fun preferred(): Boolean = preferred(Build.MANUFACTURER, Build.BRAND, runCatching {
            Class.forName("android.os.SystemProperties").getMethod("get", String::class.java)
                .invoke(null, "debug.vrpp.relaunch") as? String
        }.getOrNull())

        /** Started from the visible old instance; false when the activity could not be started. */
        fun start(host: Activity): Boolean = runCatching {
            host.startActivity(Intent(host, RelaunchActivity::class.java)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_NO_ANIMATION)
                .putExtra(EXTRA_PID, Process.myPid()))
            true
        }.onFailure { Log.w(TAG, "Relaunch activity did not start", it) }.getOrDefault(false)
    }
}
