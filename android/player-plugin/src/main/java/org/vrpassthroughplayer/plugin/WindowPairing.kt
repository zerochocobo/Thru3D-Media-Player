package org.vrpassthroughplayer.plugin

import android.app.ActivityManager
import android.content.Context
import android.util.Log

/** Films whose two views only a decoder can join: 3D Blu-ray and camcorder MVC, and frame-sequential 3D. Found the
 *  way the immersive player finds them (MpvVideoBridge.kt); whatever goes wrong here, the film plays as an ordinary
 *  one. Spatial video needs no look beforehand, see native/mpv/window_player.cpp. One per film; [find] and
 *  [alternates] read the film and must not run on the main thread. */
internal class WindowPairing(private val context: Context, private val address: String, private val name: String,
                             private val sequential: Boolean?, private val swapped: Boolean) {
    enum class Kind { ORDINARY, MVC_MKV, MVC_TS, SEQUENTIAL } // Route in window_player.cpp
    /** [single]: it has two views, of which only one is decoded. */
    data class Route(val kind: Kind = Kind.ORDINARY, val spec: String = "", val single: Boolean = false)

    private var probe = 0L // both under this object's lock
    private var closed = false

    fun find(location: String): Route {
        val stated = WindowStereo.fromName(name)
        if (sequential ?: stated.sequential) grid(location)?.let { found ->
            // The immersive player's answer includes the exchange its viewer sees. Here the film's own tag comes before its name.
            return Route(Kind.SEQUENTIAL, spec(found, if (sequential != null) swapped else !found.tagged && stated.swapped))
        }
        val kind = when {
            MkvMvcPreflight.candidate(address, name, location) && MkvMvcPreflight.inspect({ ask { MpvSourceNative.probeMkvMvc(it, location, ca(location), "") } }, ::failed) != null -> Kind.MVC_MKV
            TsMvcPreflight.candidate(address, name, location) && switch("debug.vrpp.mvc.ts") -> {
                var present = false
                val found = TsMvcPreflight.inspect({ ask { MpvSourceNative.probeTsMvc(it, location, ca(location), "") } }, ::failed) { present = true }
                if (found == null) return Route(single = present)
                Kind.MVC_TS
            }
            else -> return Route()
        }
        // One eye is all this window shows: the hardware decodes the view every decoder knows.
        return if (WindowStereo.supported) Route(kind) else Route(single = true)
    }

    /** Whether the film itself says that its frames alternate between the eyes. */
    fun alternates(location: String): Boolean = grid(location)?.tagged == true

    private fun grid(location: String): FrameSequentialPreflight.Result? = if (!switch("debug.vrpp.fs3d")) null else
        FrameSequentialPreflight.inspect({ ask { MpvSourceNative.probeFrameSequential(it, location, ca(location), "") } }, ::failed) { Log.i(TAG, "frames not paired: $it") }

    private fun ca(location: String) = MpvTlsTrust.forInput(context, location)
    private fun failed(error: Throwable) { Log.w(TAG, "film not examined: ${error.javaClass.simpleName}") }

    private fun ask(run: (Long) -> String): String {
        val handle = synchronized(this) {
            check(!closed)
            MpvSourceNative.beginDiscProbe().also { probe = it }
        }
        try { return run(handle) } finally {
            synchronized(this) { probe = 0 }
            MpvSourceNative.closeDiscProbe(handle)
        }
    }

    /** Ends a look that still waits for its source. */
    fun close() {
        val running = synchronized(this) { closed = true; probe }
        if (running != 0L) MpvSourceNative.closeDiscProbe(running)
    }

    companion object {
        private const val TAG = "Thru3DWindow"

        fun spec(found: FrameSequentialPreflight.Result, exchange: Boolean): String =
            found.spec.substringBeforeLast(":first=") + ":first=" + if (found.rightFirst != exchange) "right" else "left"

        /** An ordinary file the pairing could belong to although nothing said so: worth a look at its tag. */
        fun couldAlternate(codec: String, container: String, fps: Double, width: Int, height: Int) =
            codec in setOf("h264", "hevc") && container in setOf("", "no", "mono") && fps in 47.0..121.0 && width in 2..1920 && height in 2..1088

        /** Read ahead of a network film. The immersive app stays in memory behind this window, so less than it takes itself. */
        fun cacheMiB(available: Long, low: Boolean): Int = when {
            low || available < 1L shl 30 -> 64
            available < 3L shl 29 -> 128
            else -> 256
        }
        fun cacheMiB(context: Context): Int {
            val memory = ActivityManager.MemoryInfo()
            (context.getSystemService(Context.ACTIVITY_SERVICE) as? ActivityManager)?.getMemoryInfo(memory) ?: return 64
            return cacheMiB(memory.availMem, memory.lowMemory)
        }

        private fun switch(name: String): Boolean = runCatching { Class.forName("android.os.SystemProperties").getMethod("get", String::class.java).invoke(null, name) }.getOrNull() != "0"
    }
}
