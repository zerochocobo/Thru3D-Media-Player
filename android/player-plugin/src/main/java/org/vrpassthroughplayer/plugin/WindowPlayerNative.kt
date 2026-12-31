package org.vrpassthroughplayer.plugin

import android.content.Context
import android.graphics.Bitmap
import android.graphics.RectF
import android.os.Handler
import android.os.HandlerThread
import android.os.Looper
import android.util.Log
import android.view.Surface
import org.json.JSONObject
import java.nio.ByteBuffer
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

/** libmpv drawing into the system window's own surface (native/mpv/window_player.cpp). */
internal object WindowPlayerNative {
    init { System.loadLibrary("quest_mpv") }
    @JvmStatic external fun open(context: Context, around: Boolean, ears: Int): Long
    @JvmStatic external fun load(handle: Long, path: ByteArray, start: Double, audio: Int, route: Int, spec: ByteArray, bothEyes: Boolean, cacheMiB: Int): Boolean
    @JvmStatic external fun prepared(handle: Long): Boolean
    @JvmStatic external fun surface(handle: Long, surface: Surface?): Boolean
    @JvmStatic external fun status(handle: Long): ByteArray
    @JvmStatic external fun play(handle: Long, playing: Boolean)
    @JvmStatic external fun seek(handle: Long, seconds: Double, mode: Int)
    @JvmStatic external fun audioDelay(handle: Long, seconds: Double)
    @JvmStatic external fun oneEye(handle: Long, layout: Int)
    @JvmStatic external fun surfaceSize(surface: Surface, reset: Boolean): Long
    @JvmStatic external fun addSubtitle(handle: Long, location: ByteArray, title: ByteArray)
    @JvmStatic external fun subtitle(handle: Long, track: Int, delay: Double)
    @JvmStatic external fun captionText(handle: Long): ByteArray?
    @JvmStatic external fun captionPicture(handle: Long, width: Int, height: Int, place: IntArray): ByteArray?
    @JvmStatic external fun close(handle: Long)
}

/** One film. Every native call runs on its own thread; [onStatus] and [onCaption] arrive on the main thread. */
internal class WindowPlayer(private val context: Context, private val start: Double, private val audio: Int, private val sound: WindowSound,
                            private val pairing: WindowPairing, private val files: WindowSubtitleFiles, private val onStatus: (JSONObject) -> Unit, private val onCaption: (WindowCaption) -> Unit) {
    private val thread = HandlerThread("WindowPlayer").apply { start() }
    private val worker = Handler(thread.looper)
    private val main = Handler(Looper.getMainLooper())
    private var handle = 0L // worker thread
    private var loaded = false // worker thread
    private var path = "" // worker thread; a network film has none until its source has answered
    private var route = WindowPairing.Route() // worker thread; known before [path]
    private var attached = false // worker thread
    private var playing = false // worker thread; asked for before the film is open
    private var packed = WindowLayout.FLAT // worker thread; the 3D film of which only one eye is drawn
    private var ready = emptyList<WindowSubtitleFiles.Added>() // worker thread; subtitle files waiting for the film to open
    private var searched = false // worker thread; the files beside the film are known
    private var added = false // worker thread; and mpv has them
    private var shown = "" // worker thread
    @Volatile private var canvas = 0 to 0
    @Volatile private var closed = false
    private val poll = object : Runnable {
        override fun run() {
            if (handle == 0L) return
            val status = runCatching { JSONObject(WindowPlayerNative.status(handle).toString(Charsets.UTF_8)) }.getOrNull()
            // This status was read before the files went in; the next one lists them.
            status?.put("subtitles_ready", added && ready.isEmpty())
            if (route.single) status?.put("single", true)
            if (searched && status != null && status.optString("state") !in setOf("loading", "failed")) {
                for (file in ready) WindowPlayerNative.addSubtitle(handle, file.location.toByteArray(), file.title.toByteArray())
                ready = emptyList()
                added = true
            }
            if (status != null) main.post { if (!closed) onStatus(status) }
            worker.postDelayed(this, POLL_MS)
        }
    }

    private val opening = object : Runnable {
        override fun run() { if (handle != 0L && !WindowPlayerNative.prepared(handle)) worker.postDelayed(this, OPENING_MS) }
    }

    /** What mpv reads. The film starts once there is a surface as well. */
    fun source(location: String) {
        Thread({
            val found = pairing.find(location)
            worker.post { path = location; route = found; begin() }
        }, "WindowPairing").start()
        findSubtitles()
    }

    /** Looks into the film itself whether its frames alternate between the eyes; [found] on the main thread if so. */
    fun findAlternating(found: () -> Unit) {
        worker.post {
            val location = path
            Thread({ if (pairing.alternates(location)) main.post { if (!closed) found() } }, "WindowPairing").start()
        }
    }

    /** Again after the user allowed access to the files. */
    fun findSubtitles() {
        Thread({
            val found = files.load()
            worker.post { ready = ready + found; searched = true }
        }, "WindowSubtitles").start()
    }

    /** [id] 0 for none. */
    fun subtitle(id: Int, picture: Boolean, delay: Double) = command {
        WindowPlayerNative.subtitle(it, id, delay)
        worker.removeCallbacks(captions)
        shown = ""
        main.post { if (!closed) onCaption(WindowCaption()) }
        pictures = picture
        if (id > 0) worker.post(captions)
    }
    /** For a window that shows both eyes the same: draws the left or upper picture alone, or all of it when flat. */
    fun oneEye(layout: WindowLayout) {
        worker.post {
            if (packed == layout) return@post
            packed = layout
            if (handle != 0L) WindowPlayerNative.oneEye(handle, layout.ordinal)
        }
    }
    /** Size on screen of the picture one eye sees. */
    fun canvas(width: Int, height: Int) { canvas = width to height }

    private var pictures = false // worker thread
    private val captions = object : Runnable {
        override fun run() {
            if (handle == 0L) return
            val next = runCatching { if (pictures) drawn() else spoken() }.onFailure { Log.w(TAG, "subtitle not read", it) }.getOrNull()
            if (next != null) main.post { if (!closed) onCaption(next) }
            worker.postDelayed(this, CAPTION_MS)
        }
    }
    private fun spoken(): WindowCaption? {
        val text = WindowPlayerNative.captionText(handle)?.toString(Charsets.UTF_8).orEmpty().trim().take(4096)
        if (text == shown) return null
        shown = text
        return WindowCaption(text)
    }
    private fun drawn(): WindowCaption? {
        val (width, height) = canvas
        val place = IntArray(4)
        val pixels = WindowPlayerNative.captionPicture(handle, width, height, place) ?: return null
        if (pixels.isEmpty()) return WindowCaption()
        val picture = Bitmap.createBitmap(place[2], place[3], Bitmap.Config.ARGB_8888)
        picture.copyPixelsFromBuffer(ByteBuffer.wrap(pixels)) // premultiplied RGBA, as the bitmap keeps it
        return WindowCaption(picture = picture, place = RectF(place[0].toFloat() / width, place[1].toFloat() / height,
            (place[0] + place[2]).toFloat() / width, (place[1] + place[3]).toFloat() / height))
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
            attached = false
            if (handle != 0L) WindowPlayerNative.surface(handle, null)
            return
        }
        if (handle == 0L && !closed) {
            handle = WindowPlayerNative.open(context, sound.around, sound.ears)
            if (handle != 0L && packed != WindowLayout.FLAT) WindowPlayerNative.oneEye(handle, packed.ordinal)
        }
        attached = handle != 0L && surface.isValid && WindowPlayerNative.surface(handle, surface)
        if (!attached) main.post { if (!closed) onStatus(JSONObject().put("state", "failed")) }
        begin()
    }

    private fun begin() {
        if (attached && !loaded && path.isNotEmpty() && !closed) {
            if (route.kind != WindowPairing.Kind.ORDINARY || route.single) Log.i(TAG, "two views: $route")
            loaded = WindowPlayerNative.load(handle, path.toByteArray(), start, audio, route.kind.ordinal, route.spec.toByteArray(), WindowStereo.supported,
                if (path.startsWith("http")) WindowPairing.cacheMiB(context) else 0)
            WindowPlayerNative.play(handle, playing)
            if (loaded) worker.post(opening)
            worker.removeCallbacks(poll)
            worker.post(poll)
            if (!loaded) main.post { if (!closed) onStatus(JSONObject().put("state", "failed")) }
        }
    }

    fun play(value: Boolean) {
        worker.post {
            playing = value
            if (handle != 0L) WindowPlayerNative.play(handle, value)
        }
    }
    fun seekTo(seconds: Double, exact: Boolean = false) = command { WindowPlayerNative.seek(it, seconds, if (exact) 1 else 0) }
    fun audioDelay(seconds: Double) = command { WindowPlayerNative.audioDelay(it, seconds) }
    fun step(seconds: Double) = command { WindowPlayerNative.seek(it, seconds, 2) }
    private fun command(run: (Long) -> Unit) { worker.post { if (handle != 0L) run(handle) } }

    fun close() {
        if (closed) return
        closed = true
        pairing.close()
        worker.post {
            worker.removeCallbacks(poll)
            worker.removeCallbacks(opening)
            worker.removeCallbacks(captions)
            if (handle != 0L) WindowPlayerNative.close(handle)
            handle = 0L
            files.close()
            thread.quitSafely()
        }
    }

    private companion object { const val TAG = "Thru3DWindow"; const val POLL_MS = 250L; const val OPENING_MS = 15L; const val CAPTION_MS = 50L }
}
