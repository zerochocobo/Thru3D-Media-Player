package org.vrpassthroughplayer.plugin

import android.app.PendingIntent
import android.content.Intent
import android.os.SystemClock
import android.util.Log
import metavrx.os.MetaVrOsSdkVersion
import org.godotengine.godot.Godot
import org.godotengine.godot.plugin.GodotPlugin
import org.godotengine.godot.plugin.UsedByGodot
import java.util.concurrent.atomic.AtomicBoolean

/** Opens the system window (QuestPanelActivity) from the immersive app. Only the hybrid test APK registers this. */
class QuestHybrid(godot: Godot) : GodotPlugin(godot) {
    private val switching = AtomicBoolean()

    override fun getPluginName() = "QuestHybrid"
    @UsedByGodot fun busy(): Boolean = switching.get()

    // Only Horizon OS v69+ implements the Home pending intent for hybrid apps.
    private val supported by lazy {
        val host = activity ?: return@lazy false
        val home = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME)
        val panel = Intent(host, QuestPanelActivity::class.java)
        MetaVrOsSdkVersion.isAtOrAbove(69) &&
            home.resolveActivity(host.packageManager)?.packageName == "com.oculus.vrshell" &&
            host.packageManager.resolveActivity(panel, 0) != null
    }
    // The engine waits in the background behind the window: returning takes about a second instead of
    // sixteen. If the system reclaims it, the same launch simply starts it again.
    // adb shell setprop debug.vrpp.hybrid.keep 0 ends it with every switch, as before.
    private val keep get() = runCatching { Class.forName("android.os.SystemProperties").getMethod("get", String::class.java)
        .invoke(null, "debug.vrpp.hybrid.keep") != "0" }.getOrDefault(true)

    @UsedByGodot fun can_switch(): Boolean = supported && !busy()

    override fun onGodotSetupCompleted() {
        Log.i(TAG, "ready available=$supported task=${activity?.taskId}")
    }

    override fun onMainResume() {
        // Reached again only by an engine that was kept.
        if (switching.getAndSet(false)) Log.i(TAG, "resumed task=${activity?.taskId}")
    }

    /** The film the window was showing, once; see quest_hybrid.gd. */
    @UsedByGodot fun take_film(): String = activity?.let { WindowFilm.take(it.filesDir, SystemClock.elapsedRealtime()) }.orEmpty()

    /** [film] is what plays now, empty for none. */
    @UsedByGodot fun switch_mode(film: String) {
        val host = activity ?: return
        if (!supported || !switching.compareAndSet(false, true)) return
        host.runOnUiThread {
            try {
                check(!host.isFinishing && !host.isDestroyed)
                // Home dispatches the pending intent once the immersive session is gone.
                // A direct startActivity here would create an overlay in the VR scene.
                val panel = Intent(host, QuestPanelActivity::class.java)
                    .setAction(Intent.ACTION_MAIN).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK).putExtra(QuestPanelActivity.FILM, film)
                val pending = PendingIntent.getActivity(host, 0, panel,
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
                val kept = keep
                Log.i(TAG, "open window task=${host.taskId} keep=$kept film=${film.isNotEmpty()}")
                host.startActivity(Intent(Intent.ACTION_MAIN).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    .addCategory(Intent.CATEGORY_HOME).putExtra("extra_launch_in_home_pending_intent", pending))
                if (!kept) host.finishAndRemoveTask()
            } catch (error: RuntimeException) {
                switching.set(false)
                Log.e(TAG, "Could not open the window", error)
            }
        }
    }

    private companion object { const val TAG = "Thru3DHybrid" }
}
