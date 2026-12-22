package org.vrpassthroughplayer.plugin

import android.app.PendingIntent
import android.content.Intent
import android.util.Log
import metavrx.os.MetaVrOsSdkVersion
import org.godotengine.godot.Godot
import org.godotengine.godot.GodotActivity
import org.godotengine.godot.plugin.GodotPlugin
import org.godotengine.godot.plugin.UsedByGodot
import org.godotengine.godot.xr.XRMode
import java.util.concurrent.atomic.AtomicBoolean

/** Same project and native player as the immersive host. Only the hybrid test APK registers this. */
class QuestPanelActivity : GodotActivity() {
    override fun getCommandLine(): MutableList<String> {
        // Same override as MpvDiagnosticActivity, without its diagnostic scene or flags.
        val args = super.getCommandLine().filterNot { it == XRMode.OPENXR.cmdLineArg }.toMutableList()
        args.addAll(listOf(XRMode.REGULAR.cmdLineArg, "--xr-mode", "off"))
        return args
    }
}

class QuestHybrid(godot: Godot) : GodotPlugin(godot) {
    private val switching = AtomicBoolean()

    override fun getPluginName() = "QuestHybrid"
    @UsedByGodot fun is_panel(): Boolean = activity is QuestPanelActivity
    @UsedByGodot fun busy(): Boolean = switching.get()

    // Only Horizon OS v69+ implements the Home pending intent for hybrid apps.
    // A panel must still be able to return to VR if Home becomes unavailable.
    private val supported by lazy {
        val host = activity ?: return@lazy false
        if (host is QuestPanelActivity) return@lazy true
        val home = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME)
        val panel = Intent(host, QuestPanelActivity::class.java)
        MetaVrOsSdkVersion.isAtOrAbove(69) &&
            home.resolveActivity(host.packageManager)?.packageName == "com.oculus.vrshell" &&
            host.packageManager.resolveActivity(panel, 0) != null
    }

    @UsedByGodot fun can_switch(): Boolean = supported && !busy()

    override fun onGodotSetupCompleted() {
        Log.i(TAG, "ready panel=${is_panel()} available=$supported task=${activity?.taskId}")
    }

    @UsedByGodot fun switch_mode() {
        val host = activity ?: return
        if (!supported || !switching.compareAndSet(false, true)) return
        host.runOnUiThread {
            try {
                check(!host.isFinishing && !host.isDestroyed)
                val launch = Intent(Intent.ACTION_MAIN).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                val toPanel = host !is QuestPanelActivity
                if (toPanel) {
                    // Home dispatches the pending intent once the immersive session is gone.
                    // A direct startActivity here would create an overlay in the VR scene.
                    val panel = Intent(host, QuestPanelActivity::class.java)
                        .setAction(Intent.ACTION_MAIN).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    val pending = PendingIntent.getActivity(host, 0, panel,
                        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
                    launch.addCategory(Intent.CATEGORY_HOME)
                        .putExtra("extra_launch_in_home_pending_intent", pending)
                } else {
                    launch.setClassName(host.packageName, "com.godot.game.GodotAppLauncher")
                        .addCategory("com.oculus.intent.category.VR")
                }
                Log.i(TAG, "switch toPanel=$toPanel task=${host.taskId}")
                host.startActivity(launch)
                host.finishAndRemoveTask()
            } catch (error: RuntimeException) {
                switching.set(false)
                Log.e(TAG, "Could not switch mode", error)
            }
        }
    }

    private companion object { const val TAG = "Thru3DHybrid" }
}
