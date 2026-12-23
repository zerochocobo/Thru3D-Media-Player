package org.vrpassthroughplayer.plugin

import android.content.Context
import android.os.Handler
import android.os.HandlerThread
import android.os.Looper
import android.util.Log
import android.view.Surface
import org.json.JSONObject
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

/** libmpv drawing into the system window's own surface (native/mpv/window_player.cpp). */
internal object WindowPlayerNative {
    init { System.loadLibrary("quest_mpv") }
    @JvmStatic external fun open(context: Context): Long
    @JvmStatic external fun load(handle: Long, path: String, start: Double, audio: Int): Boolean
    @JvmStatic external fun surface(handle: Long, surface: Surface?): Boolean
    @JvmStatic external fun status(handle: Long): String
    @JvmStatic external fun play(handle: Long, playing: Boolean)
    @JvmStatic external fun seek(handle: Long, seconds: Double, mode: Int)
    @JvmStatic external fun close(handle: Long)
}

/** One film. Every native call runs on its own thread; [onStatus] arrives on the main thread. */
internal class WindowPlayer(private val context: Context, private val path: String, private val start: Double, private val audio: Int, private val onStatus: (JSONObject) -> Unit) {
    private val thread = HandlerThread("WindowPlayer").apply { start() }
    private val worker = Handler(thread.looper)
    private val main = Handler(Looper.getMainLooper())
    private var handle = 0L // worker thread
    private var loaded = false // worker thread
    private var playing = false // worker thread; asked for before the film is open
    @Volatile private var closed = false
    private val poll = object : Runnable {
        override fun run() {
            if (handle == 0L) return
            val status = runCatching { JSONObject(WindowPlayerNative.status(handle)) }.getOrNull()
            if (status != null) main.post { if (!closed) onStatus(status) }
            worker.postDelayed(this, POLL_MS)
        }
    }

    /** Returns once mpv has taken or released the surface: Android destroys it right after. */
    fun surface(surface: Surface?) {
        if (closed) return
        val done = CountDownLatch(1)
        worker.post {
            try { attach(surface) } finally { done.countDown() }
        }
        if (surface == null && !done.await(3, TimeUnit.SECONDS)) Log.w(TAG, "surface release timed out")
    }

    private fun attach(surface: Surface?) {
        if (surface == null) {
            if (handle != 0L) WindowPlayerNative.surface(handle, null)
            return
        }
        if (handle == 0L && !closed) handle = WindowPlayerNative.open(context)
        val ready = handle != 0L && surface.isValid && WindowPlayerNative.surface(handle, surface)
        if (ready && !loaded) {
            loaded = WindowPlayerNative.load(handle, path, start, audio)
            WindowPlayerNative.play(handle, playing)
            worker.removeCallbacks(poll)
            worker.post(poll)
        }
        if (!ready || !loaded) main.post { if (!closed) onStatus(JSONObject().put("state", "failed")) }
    }

    fun play(value: Boolean) {
        worker.post {
            playing = value
            if (handle != 0L) WindowPlayerNative.play(handle, value)
        }
    }
    fun seekTo(seconds: Double, exact: Boolean = false) = command { WindowPlayerNative.seek(it, seconds, if (exact) 1 else 0) }
    fun step(seconds: Double) = command { WindowPlayerNative.seek(it, seconds, 2) }
    private fun command(run: (Long) -> Unit) { worker.post { if (handle != 0L) run(handle) } }

    fun close() {
        if (closed) return
        closed = true
        worker.post {
            worker.removeCallbacks(poll)
            if (handle != 0L) WindowPlayerNative.close(handle)
            handle = 0L
            thread.quitSafely()
        }
    }

    private companion object { const val TAG = "Thru3DWindow"; const val POLL_MS = 250L }
}
