package org.vrpassthroughplayer.plugin

import android.app.Activity
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.util.Log
import metavrx.os.MetaVrOsSdkVersion
import org.godotengine.godot.Godot
import org.godotengine.godot.plugin.GodotPlugin
import org.godotengine.godot.plugin.UsedByGodot
import java.util.concurrent.atomic.AtomicBoolean

/** Opens the system window (QuestPanelActivity) from the immersive app. The Quest and PICO packages register this. */
class QuestHybrid(godot: Godot) : GodotPlugin(godot) {
    private val switching = AtomicBoolean()
    private val main = Handler(Looper.getMainLooper())
    @Volatile private var asked = 0 // the question waiting for its answer, 0 for none
    @Volatile private var answer: String? = null
    private var questions = 0

    override fun getPluginName() = "QuestHybrid"
    @UsedByGodot fun busy(): Boolean = switching.get()

    private val home by lazy { activity?.let(PicoWindow::home) }
    private val supported by lazy {
        val host = activity ?: return@lazy false
        val panel = Intent(host, QuestPanelActivity::class.java)
        // Only Horizon OS v69+ implements the Home pending intent for hybrid apps.
        (PicoWindow.isHome(home) || home == "com.oculus.vrshell" && MetaVrOsSdkVersion.isAtOrAbove(69)) &&
            host.packageManager.resolveActivity(panel, 0) != null
    }
    // The engine waits in the background behind the window: returning takes about a second instead of
    // sixteen. If the system reclaims it, the same launch simply starts it again.
    // adb shell setprop debug.vrpp.hybrid.keep 0 ends it with every switch, as before.
    private val keep get() = runCatching { Class.forName("android.os.SystemProperties").getMethod("get", String::class.java)
        .invoke(null, "debug.vrpp.hybrid.keep") != "0" }.getOrDefault(true)

    @UsedByGodot fun can_switch(): Boolean = supported && !busy()
    /** The window opens where the head points: quest_hybrid.gd waits until that is the film, not the button. */
    @UsedByGodot fun follows_head(): Boolean = PicoWindow.followsHead(home)

    override fun onGodotSetupCompleted() {
        Log.i(TAG, "ready available=$supported task=${activity?.taskId}")
    }

    override fun onMainResume() {
        // Reached again only by an engine that was kept.
        if (switching.getAndSet(false)) Log.i(TAG, "resumed task=${activity?.taskId}")
    }

    /** This app has the headset: a window that is still open says what it shows and closes. Ordered, so the
     *  system answers at once when there is none and wakes a window it had put to sleep. */
    @UsedByGodot fun ask_window() {
        val host = activity ?: return
        val question = ++questions
        answer = null
        asked = question
        val done = object : BroadcastReceiver() {
            override fun onReceive(context: Context, intent: Intent) {
                if (asked != question) return
                answer = resultData
                asked = 0
                if (resultCode == Activity.RESULT_OK) Log.i(TAG, "window closed film=${resultData != null}")
            }
        }
        host.sendOrderedBroadcast(Intent(QuestPanelActivity.CLOSE).setPackage(host.packageName).addFlags(Intent.FLAG_RECEIVER_FOREGROUND),
            null, done, main, Activity.RESULT_CANCELED, null, null)
        main.postDelayed({ if (asked == question) { asked = 0; Log.w(TAG, "window did not answer") } }, ANSWER_MS)
    }
    @UsedByGodot fun asking(): Boolean = asked != 0

    /** The film and the book the window had last, once; see quest_hybrid.gd. What it left on closing is older than its answer. */
    @UsedByGodot fun take_film(): String {
        val left = activity?.let { WindowLeft.take(it.filesDir, SystemClock.elapsedRealtime()) }.orEmpty()
        return (answer ?: left).also { answer = null }
    }

    /** [film] is what plays now; without a "uri" nothing does. A "book" goes along as well. */
    @UsedByGodot fun switch_mode(film: String) {
        val host = activity ?: return
        if (!supported || !switching.compareAndSet(false, true)) return
        host.runOnUiThread {
            try {
                check(!host.isFinishing && !host.isDestroyed)
                // Home dispatches the pending intent once the immersive session is gone.
                // A direct startActivity here would create an overlay in the VR scene.
                val panel = Intent(host, QuestPanelActivity::class.java)
                    .setAction(Intent.ACTION_MAIN).putExtra(QuestPanelActivity.FILM, film)
                    // Without SINGLE_TOP a window that is still open only comes forward and never gets this film.
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
                if (PicoWindow.isHome(home)) {
                    Log.i(TAG, "open window task=${host.taskId} film=${"\"uri\"" in film}")
                    PicoWindow.open(host, panel, main) { error ->
                        switching.set(false)
                        Log.e(TAG, "Could not open the window", error)
                    }
                    return@runOnUiThread
                }
                val pending = PendingIntent.getActivity(host, 0, panel,
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
                val kept = keep
                Log.i(TAG, "open window task=${host.taskId} keep=$kept film=${"\"uri\"" in film}")
                host.startActivity(Intent(Intent.ACTION_MAIN).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    .addCategory(Intent.CATEGORY_HOME).putExtra("extra_launch_in_home_pending_intent", pending))
                if (!kept) host.finishAndRemoveTask()
            } catch (error: RuntimeException) {
                switching.set(false)
                Log.e(TAG, "Could not open the window", error)
            }
        }
    }

    private companion object {
        const val TAG = "Thru3DHybrid"
        const val ANSWER_MS = 2000L
    }
}
