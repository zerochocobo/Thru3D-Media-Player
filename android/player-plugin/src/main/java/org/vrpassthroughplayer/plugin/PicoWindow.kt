package org.vrpassthroughplayer.plugin

import android.app.Activity
import android.app.ActivityManager
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Handler
import android.util.Log

/** The system window on PICO OS 5 (Neo3, PICO 4, 4 Pro and 4 Ultra; only the PICO 4 was tested) and on OS 6 (Space Pro).
 *  Verified with an isolated PICO window probe. */
internal object PicoWindow {
    private const val SHELL = "com.pvr.vrshell"
    private const val SHELL_6 = "com.picoxr.launcher"
    private const val STEP_MS = 350L

    fun home(context: Context): String? =
        Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME).resolveActivity(context.packageManager)?.packageName

    private fun isHome6(home: String?) = home == SHELL_6 && Build.VERSION.SDK_INT >= 36
    /** On OS 6 a window called from a VR app opens wherever the head points at that moment. Going home first, where it
     *  would line up with the system's windows, is refused as a start from the background. */
    fun followsHead(home: String?) = isHome6(home)
    /** The home app tells the two systems apart, not Android: OS 5 is Android 10 on a PICO 4 and 14 on a PICO 4 Ultra. */
    fun isHome(home: String?) = home == SHELL || isHome6(home)

    /** The order matters. On OS 5 the system ends a VR app that goes home without ever having had a 2D window, and it hides
     *  the window with the app that leaves, so the window is called twice. The second call has to follow soon:
     *  Android refuses a window from the background about 10 s after the last one was started. OS 6 does neither, and
     *  a second call would leave a second, empty window beside the first.
     *  The system hides the window when its home takes over: on a PICO 4 0.1 s after the immersive task left, before the
     *  second call. On a PICO 4 Ultra it came about 2.4 s after it, when nobody called any more: WindowArrival. */
    fun open(host: Activity, panel: Intent, main: Handler, failed: (RuntimeException) -> Unit) {
        fun step(delay: Long, action: () -> Unit) = main.postDelayed({
            try { action() } catch (error: RuntimeException) { failed(error) }
        }, delay)
        if (isHome6(home(host))) {
            host.startActivity(panel)
            step(STEP_MS) { check(host.moveTaskToBack(true)) { "The immersive task did not leave" } }
            return
        }
        // Only keeps the film: the window pauses when it is hidden, and would come back with it paused.
        host.startActivity(Intent(panel).putExtra(QuestPanelActivity.HOLD, true))
        CrashTrail.mark("window.call", "hold")
        step(STEP_MS) {
            check(host.moveTaskToBack(true)) { "The immersive task did not leave" }
            CrashTrail.mark("window.leave")
        }
        step(STEP_MS * 2) {
            host.startActivity(panel)
            CrashTrail.mark("window.call", "film")
        }
    }

    /** The immersive task as it was left: starting its activity again would add a second engine on Android 10.
     *  False where a launch does it, as on a Quest, and when the task is gone. */
    fun back(context: Context): Boolean {
        if (!isHome(home(context))) return false
        val manager = context.getSystemService(ActivityManager::class.java)
        val task = manager.appTasks.firstOrNull {
            it.taskInfo?.baseIntent?.component?.className?.startsWith("com.godot.game.") == true
        } ?: return false
        Log.i("Thru3DWindow", "immersive task=${task.taskInfo?.taskId} to the front")
        task.moveToFront()
        return true
    }
}
