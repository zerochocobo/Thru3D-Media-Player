package org.vrpassthroughplayer.plugin

import android.content.Context
import android.graphics.SurfaceTexture
import android.opengl.EGL14
import android.opengl.EGLConfig
import android.opengl.GLES30
import android.os.Handler
import android.os.HandlerThread
import android.os.Looper
import android.util.Log
import android.view.Surface
import org.json.JSONArray
import org.json.JSONObject
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import kotlin.math.abs
import kotlin.math.min
import kotlin.math.roundToInt

/** The immersive app's 2D to 3D settings. They come with every switch, also without a film. */
internal data class WindowDepthView(val strength: Float = 1f, val convergence: Float = .35f, val foreground: Float = 0f,
                                    val stretch: Boolean = true, val steady: Boolean = true, val fade: Boolean = true,
                                    val motion: Int = 3, val cpu: Boolean = true, val own: Boolean = true, val eyes: Int = 0) {
    companion object {
        fun parse(text: String?): WindowDepthView? = runCatching {
            val view = JSONObject(text.orEmpty()).getJSONObject("depth_view")
            fun number(key: String, low: Double, high: Double) = view.getDouble(key).also { require(it.isFinite()) }.coerceIn(low, high).toFloat()
            WindowDepthView(number("strength", 0.0, 3.0), number("convergence", 0.0, 1.0), number("foreground", -1.0, 1.0),
                view.getBoolean("stretch"), view.getBoolean("steady"), view.getBoolean("fade"), view.getInt("motion").coerceIn(0, 3), view.getBoolean("cpu"),
                view.optBoolean("own", true), view.optInt("eyes", 0).coerceIn(0, 2))
        }.getOrNull()

        /** One eye of the converted picture: the film's shape, no larger than a window shows. */
        fun eye(width: Int, height: Int): Pair<Int, Int> {
            val scale = min(1.0, EYE_MAX.toDouble() / maxOf(width, height))
            fun even(value: Int) = ((value * scale / 2).roundToInt() * 2).coerceAtLeast(16)
            return even(width) to even(height)
        }
        private const val EYE_MAX = 1920
    }
}

/** 2D to 3D in the system window: mpv draws into [input], and the side by side pair goes to [output]. The depth
 *  pipeline (DepthVideoProbe) and the pair's renderer (RenderBridgeNative) are the immersive player's own, so a
 *  frame waits for its own depth map. Everything here runs on one GL thread. Until the model runs, or if it
 *  cannot, both eyes get the same picture. */
internal class WindowDepth(private val context: Context, private val output: Surface, @Volatile private var view: WindowDepthView,
                           private val onDelay: (Double) -> Unit, private val onFailed: () -> Unit) {
    private class Copy(val ticket: DecodedFrameGate.Ticket, val token: Long)
    private class Frame(val id: Long, val token: Long, val left: ByteBuffer, val right: ByteBuffer, val ran: Boolean, val own: Boolean) { var texture = 0; var pair = false }

    private val thread = HandlerThread("WindowDepth").apply { start() }
    private val gl = Handler(thread.looper)
    private val main = Handler(Looper.getMainLooper())
    private val source = SurfaceTexture(false)
    val input: Surface
    private val model: DepthNative.VideoModel
    private val scope = MediaSessionGate.Scope(1, 1, 1)
    private val probe: DepthVideoProbe
    @Volatile private var closed = false

    private var display = EGL14.EGL_NO_DISPLAY
    private var egl = EGL14.EGL_NO_CONTEXT
    private var target = EGL14.EGL_NO_SURFACE
    private var config: EGLConfig? = null
    private var targetSize = 0L
    private var program = 0
    private var vao = 0
    private var renderer = 0L
    private var content = JSONArray()
    private val matrix = FloatArray(16)
    private val rgb: ByteBuffer
    private var arrivals = 0
    private var latched = false       // the newest picture still has to be copied
    private var lastStamp = Long.MIN_VALUE
    private var arrivedNs = 0L
    private var frameId = 0L
    private val arrived = HashMap<Long, Long>()
    private val copying = ArrayDeque<Copy>()
    private val finished = ArrayDeque<Frame>() // synchronized: from the depth threads
    private val drawing = ArrayDeque<Frame>()
    private val retiring = ArrayList<Long>()
    private var waiting = 0           // frames inside the depth pipeline
    private var shown: Frame? = null
    private var drawnWidth = 0
    private var drawnHeight = 0
    private var again = 0             // redraws owed after a change of the window's size
    private var tries = 0             // of a paused picture, for its own map
    private var restyled = false      // a paused picture still has the old strength
    @Volatile private var ready = false
    private var scheduled = false
    private var latencyMs = 0.0
    private var measured = 0
    private var sentMs = 0.0
    @Volatile private var frames = 0L
    @Volatile private var flat = 0L
    @Volatile private var ownMaps = 0L
    @Volatile private var error = ""

    init {
        DepthNative.cpu = view.cpu
        DepthNative.own = view.own
        MpvVideoBridge.depthMotion = view.motion
        model = DepthNative.videoModel(view.cpu, view.own)
        rgb = ByteBuffer.allocateDirect(model.width * model.height * 12).order(ByteOrder.LITTLE_ENDIAN)
        source.setDefaultBufferSize(1920, 1080)
        source.setOnFrameAvailableListener({ arrivals++; pump() }, gl)
        input = Surface(source)
        probe = DepthVideoProbe(scope, { context }, { token -> gl.post { waiting--; retire(token) } }, { ready = true; gl.post { tries = 0; pump() } }, ::finish,
            { gl.post { pump() } }, model)
        gl.post { guard { create() } }
        probe.start()
    }

    /** The film's displayed size, once it is known. */
    fun size(width: Int, height: Int) {
        if (width > 0 && height > 0) gl.post { guard { if (renderer == 0L) open(width, height) } }
    }

    /** From the next picture on; a paused one is drawn again. */
    fun strength(value: Float) = restyle(view.copy(strength = value))
    fun eyes(value: Int) = restyle(view.copy(eyes = value))
    private fun restyle(next: WindowDepthView) {
        view = next
        gl.post { restyled = true; tries = 0; pump() }
    }

    /** The view changed its size or was covered: a paused film sends no new picture. */
    fun redraw() { for (wait in longArrayOf(0, 100, 400)) gl.postDelayed({ again = 1; pump() }, wait) }

    fun report(): JSONObject = JSONObject().put("frames", frames).put("flat", flat).put("own_maps", ownMaps).put("latency_ms", latencyMs)
        .put("audio_delay_ms", sentMs).put("ready", ready).put("error", error).put("buffer_width", drawnWidth).put("buffer_height", drawnHeight)
        .also { report -> probe.stats().let { stats -> for (key in REPORTED) report.put(key, stats[key]) } }

    private fun create() {
        display = EGL14.eglGetDisplay(EGL14.EGL_DEFAULT_DISPLAY)
        check(EGL14.eglInitialize(display, IntArray(2), 0, IntArray(2), 1))
        val configs = arrayOfNulls<EGLConfig>(1)
        val wanted = intArrayOf(EGL14.EGL_RENDERABLE_TYPE, 0x40, EGL14.EGL_SURFACE_TYPE, EGL14.EGL_WINDOW_BIT,
            EGL14.EGL_RED_SIZE, 8, EGL14.EGL_GREEN_SIZE, 8, EGL14.EGL_BLUE_SIZE, 8, EGL14.EGL_ALPHA_SIZE, 8, EGL14.EGL_NONE)
        check(EGL14.eglChooseConfig(display, wanted, 0, configs, 0, 1, IntArray(1), 0))
        egl = EGL14.eglCreateContext(display, configs[0], EGL14.EGL_NO_CONTEXT, intArrayOf(EGL14.EGL_CONTEXT_CLIENT_VERSION, 3, EGL14.EGL_NONE), 0)
        config = configs[0]
        check(egl != EGL14.EGL_NO_CONTEXT)
        follow()
        program = link()
        val names = IntArray(1)
        GLES30.glGenVertexArrays(1, names, 0)
        vao = names[0]
    }

    /** The driver keeps the size a surface was made with, while the window's buffer changes with its layout. */
    private fun follow() {
        val size = WindowPlayerNative.surfaceSize(output, false)
        if (target != EGL14.EGL_NO_SURFACE && (size == targetSize || size == 0L)) return
        if (target != EGL14.EGL_NO_SURFACE) {
            EGL14.eglMakeCurrent(display, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_CONTEXT)
            EGL14.eglDestroySurface(display, target)
        }
        WindowPlayerNative.surfaceSize(output, true)
        target = EGL14.eglCreateWindowSurface(display, config, output, intArrayOf(EGL14.EGL_NONE), 0)
        check(target != EGL14.EGL_NO_SURFACE) { "window surface ${EGL14.eglGetError()}" }
        check(EGL14.eglMakeCurrent(display, target, target, egl))
        EGL14.eglSwapInterval(display, 0)
        targetSize = size
        Log.i(TAG, "3D buffer ${size shr 32}x${size and 0xffffffffL}")
    }

    private fun open(width: Int, height: Int) {
        val (eyeWidth, eyeHeight) = WindowDepthView.eye(width, height)
        renderer = RenderBridgeNative.create(eyeWidth, eyeHeight, model.width, model.height, false)
        check(renderer != 0L)
        RenderBridgeNative.enableEdgeFill(renderer)
        RenderBridgeNative.setSlotLimit(renderer, SLOTS)
        content = JSONArray(RenderBridgeNative.fullInputRect(renderer).toList())
        source.attachToGLContext(RenderBridgeNative.oesTexture(renderer))
        source.setDefaultBufferSize(eyeWidth, eyeHeight)
        Log.i(TAG, "2D to 3D ${width}x$height eye=${eyeWidth}x$eyeHeight model=${model.tag} strength=${view.strength}")
        pump()
    }

    private fun pump(): Unit = guard {
        if (renderer == 0L) return@guard
        retiring.removeAll { RenderBridgeNative.retired(renderer, it) }
        take()
        while (copying.isNotEmpty() && RenderBridgeNative.ready(renderer, copying.first().token)) submit(copying.removeFirst())
        while (true) upload(synchronized(finished) { finished.removeFirstOrNull() } ?: break)
        while (drawing.isNotEmpty() && (!drawing.first().ran || RenderBridgeNative.alphaReady(renderer, drawing.first().token))) {
            val next = drawing.removeFirst()
            draw(next)
            shown?.let { retire(it.token) }
            shown = next
            count(next)
        }
        if (again > 0) shown?.let { again = 0; draw(it) }
        settle()
        if ((arrivals > 0 || latched || copying.isNotEmpty() || drawing.isNotEmpty() || retiring.isNotEmpty()) && !scheduled) {
            scheduled = true
            gl.postDelayed({ scheduled = false; pump() }, POLL_MS)
        }
    }

    private fun take() {
        while (latched || arrivals > 0) {
            if (!latched) {
                arrivals--
                source.updateTexImage()
                if (source.timestamp == lastStamp) continue
                lastStamp = source.timestamp
                source.getTransformMatrix(matrix)
                latched = true
                tries = 0
                arrivedNs = System.nanoTime()
            }
            val token = RenderBridgeNative.capture(renderer, matrix)
            if (token == 0L) return // every slot is held; mpv waits
            latched = false
            frameId++
            arrived[frameId] = arrivedNs
            copying.addLast(Copy(DecodedFrameGate.Ticket(scope, frameId, arrivedNs / 1000, 1, 1), token))
        }
    }

    private fun submit(copy: Copy) {
        val wanted = probe.wantsInput(copy.ticket.frameId, copy.ticket.ptsUs)
        if (wanted) check(RenderBridgeNative.readMonoInput(renderer, copy.token, rgb))
        waiting++
        probe.submit(copy.ticket, copy.token, if (wanted) rgb else null, JSONObject().put("token", copy.token).put("frame_id", copy.ticket.frameId).put("model_content_rect", content))
    }

    /** From the depth threads, in frame order. */
    private fun finish(pair: JSONObject, left: ByteBuffer, right: ByteBuffer): Boolean {
        if (closed) return false
        val id = pair.getLong("frame_id")
        val frame = Frame(id, pair.getLong("token"), left, right, pair.getBoolean("depth_ran"), pair.getJSONObject("depth_kernel").getLong("near_frame_id") == id)
        if (frame.ran) RenderBridgeNative.prepareNear(renderer, left) // outside the lock the players share
        synchronized(finished) { finished.addLast(frame) }
        return gl.post { waiting--; pump() }
    }

    private fun upload(frame: Frame) {
        if (frame.ran && view.strength > 0f) {
            val shift = DEPTH_SHIFT * view.strength
            check(RenderBridgeNative.foreground(renderer, view.foreground, view.convergence))
            check(RenderBridgeNative.limitNear(renderer, 0L, shift))
            check(RenderBridgeNative.steadyEdges(renderer, view.steady && view.stretch))
            check(RenderBridgeNative.edgeFade(renderer, view.fade, view.convergence))
            check(RenderBridgeNative.eyes(renderer, view.eyes))
            check(RenderBridgeNative.uploadAlpha(renderer, frame.token, frame.left, frame.right))
            if (view.stretch) frame.texture = RenderBridgeNative.stretch(renderer, frame.token, shift, view.convergence,
                VideoDepthProfiles.allowStretch650("quest", model.threads))
            // A GPU without the stretched pair still has the layered one.
            if (frame.texture == 0) frame.texture = RenderBridgeNative.warp(renderer, frame.token, shift, view.convergence)
            frame.pair = frame.texture != 0
        }
        if (!frame.pair) frame.texture = RenderBridgeNative.texture(renderer, frame.token)
        drawing.addLast(frame)
    }

    private fun draw(frame: Frame) {
        follow()
        val size = IntArray(2)
        EGL14.eglQuerySurface(display, target, EGL14.EGL_WIDTH, size, 0)
        EGL14.eglQuerySurface(display, target, EGL14.EGL_HEIGHT, size, 1)
        drawnWidth = size[0]
        drawnHeight = size[1]
        GLES30.glBindFramebuffer(GLES30.GL_FRAMEBUFFER, 0)
        GLES30.glViewport(0, 0, size[0], size[1])
        for (state in intArrayOf(GLES30.GL_BLEND, GLES30.GL_DEPTH_TEST, GLES30.GL_SCISSOR_TEST, GLES30.GL_CULL_FACE)) GLES30.glDisable(state)
        GLES30.glUseProgram(program)
        GLES30.glBindVertexArray(vao)
        GLES30.glActiveTexture(GLES30.GL_TEXTURE0)
        GLES30.glBindTexture(GLES30.GL_TEXTURE_2D, frame.texture)
        GLES30.glUniform1i(GLES30.glGetUniformLocation(program, "color"), 0)
        GLES30.glUniform1f(GLES30.glGetUniformLocation(program, "copies"), if (frame.pair) 1f else 2f)
        GLES30.glDrawArrays(GLES30.GL_TRIANGLES, 0, 3)
        check(EGL14.eglSwapBuffers(display, target)) { "window swap ${EGL14.eglGetError()}" }
    }

    private fun count(frame: Frame) {
        frames++
        if (!frame.pair) flat++ else if (frame.own) ownMaps++
        val began = arrived.remove(frame.id) ?: return
        arrived.keys.removeAll { it < frame.id }
        if (!frame.pair) return
        // The sound waits as long as the picture does.
        latencyMs = (System.nanoTime() - began) / 1e6 * .05 + (if (measured == 0) (System.nanoTime() - began) / 1e6 else latencyMs) * .95
        if (++measured < SETTLED || abs(latencyMs - sentMs) < 8) return
        sentMs = latencyMs
        onDelay(latencyMs / 1000)
    }

    /** A paused picture whose own map came too late, or before the model was ready, is taken once more. */
    private fun settle() {
        val frame = shown ?: return
        if (frame.own && frame.pair && !restyled || !ready || tries >= 3 || latched || arrivals > 0 || copying.isNotEmpty() || drawing.isNotEmpty() || waiting > 0) return
        val idleMs = (System.nanoTime() - arrivedNs) / 1_000_000
        if (idleMs < IDLE_MS) { gl.postDelayed({ pump() }, IDLE_MS - idleMs); return }
        tries++
        restyled = false
        latched = true
        arrivedNs = System.nanoTime()
        take()
    }

    private fun retire(token: Long) {
        if (renderer == 0L) return
        RenderBridgeNative.retire(renderer, token)
        retiring.add(token)
    }

    private fun guard(run: () -> Unit) {
        if (closed || error.isNotEmpty()) return
        try { run() } catch (failure: Throwable) {
            error = failure.message ?: failure.javaClass.simpleName
            Log.e(TAG, "2D to 3D unavailable", failure)
            main.post { if (!closed) onFailed() }
        }
    }

    /** After mpv has let go of [input]. Returns once [output] is free again. */
    fun close() {
        if (closed) return
        closed = true
        probe.close()
        val done = CountDownLatch(1)
        gl.post {
            try {
                input.release()
                source.release()
                if (renderer != 0L) RenderBridgeNative.close(renderer)
                renderer = 0L
                if (program != 0) GLES30.glDeleteProgram(program)
                if (vao != 0) GLES30.glDeleteVertexArrays(1, intArrayOf(vao), 0)
                if (display != EGL14.EGL_NO_DISPLAY) {
                    EGL14.eglMakeCurrent(display, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_CONTEXT)
                    if (target != EGL14.EGL_NO_SURFACE) EGL14.eglDestroySurface(display, target)
                    if (egl != EGL14.EGL_NO_CONTEXT) EGL14.eglDestroyContext(display, egl)
                }
            } catch (failure: Throwable) { Log.w(TAG, "2D to 3D not released cleanly", failure) } finally {
                done.countDown()
                thread.quitSafely()
            }
        }
        if (!done.await(2, TimeUnit.SECONDS)) Log.w(TAG, "2D to 3D release timed out")
    }

    private fun link(): Int {
        fun shader(type: Int, code: String): Int = GLES30.glCreateShader(type).also {
            GLES30.glShaderSource(it, code)
            GLES30.glCompileShader(it)
            val ok = IntArray(1)
            GLES30.glGetShaderiv(it, GLES30.GL_COMPILE_STATUS, ok, 0)
            check(ok[0] != 0) { GLES30.glGetShaderInfoLog(it) }
        }
        val parts = listOf(shader(GLES30.GL_VERTEX_SHADER, VERTEX), shader(GLES30.GL_FRAGMENT_SHADER, FRAGMENT))
        val made = GLES30.glCreateProgram()
        parts.forEach { GLES30.glAttachShader(made, it) }
        GLES30.glLinkProgram(made)
        parts.forEach(GLES30::glDeleteShader)
        val ok = IntArray(1)
        GLES30.glGetProgramiv(made, GLES30.GL_LINK_STATUS, ok, 0)
        check(ok[0] != 0) { GLES30.glGetProgramInfoLog(made) }
        return made
    }

    private companion object {
        const val TAG = "Thru3DWindow"
        const val DEPTH_SHIFT = .0175f // mpv_video_display.gd
        const val SLOTS = 10 // as the immersive player's
        const val POLL_MS = 2L
        const val IDLE_MS = 150L
        const val SETTLED = 48
        val REPORTED = listOf("depth_infer_ms_avg", "depth_latency_ms_avg", "depth_updates", "depth_held_own", "depth_held_late", "depth_moved", "depth_error")
        const val VERTEX = """#version 300 es
out vec2 uv;
void main() { vec2 p = vec2(float((gl_VertexID << 1) & 2), float(gl_VertexID & 2)); uv = vec2(p.x, 1.0 - p.y); gl_Position = vec4(p * 2.0 - 1.0, 0, 1); }
"""
        const val FRAGMENT = """#version 300 es
precision highp float;
uniform sampler2D color; uniform float copies;
in vec2 uv; out vec4 result;
void main() { result = vec4(textureLod(color, vec2(copies > 1.5 ? fract(uv.x * copies) : uv.x, uv.y), 0.0).rgb, 1.0); }
"""
    }
}
