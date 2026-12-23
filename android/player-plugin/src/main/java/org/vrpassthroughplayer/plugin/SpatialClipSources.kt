package org.vrpassthroughplayer.plugin

import android.Manifest
import android.annotation.SuppressLint
import android.content.Context
import android.content.pm.PackageManager
import android.graphics.SurfaceTexture
import android.hardware.camera2.CameraCaptureSession
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraDevice
import android.hardware.camera2.CameraManager
import android.hardware.camera2.CaptureRequest
import android.os.Handler
import android.os.SystemClock
import android.util.Log
import android.util.Size
import android.view.Surface
import com.pico.spatial.ml.readback.readbackContentSuspend
import com.pico.spatial.ml.securemr.GlobalTensor
import com.pico.spatial.ml.securemr.SpatialMLInstance
import com.pico.spatial.ml.securemr.SpatialMLSession
import com.pico.spatial.ml.securemr.Tensor
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.LinkedBlockingQueue
import kotlin.concurrent.thread
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeout
import org.json.JSONObject

/** What was asked for. A camera that lacks it answers with its nearest mode in [SpatialClipSource.Mode]. */
internal data class SpatialClipRequest(val w: Int, val h: Int, val fps: Int)

/** Delivers matched pairs into the two textures of the recorder's GL context. */
internal interface SpatialClipSource {
    /** [finder] is the still camera's calibration. Null when the eyes are rectified already. */
    class Mode(val w: Int, val h: Int, val fps: Int, val sizes: List<SpatialClipPlan.Size>, val rates: List<Int>,
               val finder: JSONObject?)
    interface Host {
        val gl: SpatialClipGl
        val handler: Handler
        /** GL thread for all three. */
        fun ready(mode: Mode)
        fun pair(timeNs: Long)
        fun fail(state: String, detail: String)
    }
    /** Both on the GL thread. */
    fun open()
    fun close()

    companion object {
        const val TAG = "Thru3DCamera"
        fun pick(sizes: List<SpatialClipPlan.Size>, asked: SpatialClipRequest, fallback: Int) =
            sizes.firstOrNull { it.w == asked.w && it.h == asked.h } ?: sizes.getOrNull(fallback) ?: sizes.firstOrNull()
        fun pick(rates: List<Int>, asked: Int) = if (asked in rates) asked else if (30 in rates) 30 else rates.firstOrNull()
    }
}

/** Both passthrough cameras straight into GL textures. No picture passes through the CPU. */
internal class QuestClipSource(private val context: Context, private val asked: SpatialClipRequest,
                               private val host: SpatialClipSource.Host) : SpatialClipSource {
    private class Eye(val found: QuestEyes.Eye) {
        var texture: SurfaceTexture? = null
        var surface: Surface? = null
        var camera: CameraDevice? = null
        var session: CameraCaptureSession? = null
        var range: Pair<Int,Int>? = null
        var queued = 0
    }
    private var eyes = emptyList<Eye>()
    private var closed = false
    private var fps = 30
    private var offset: Long? = null
    private lateinit var pairs: SpatialClipPlan.Pairs

    private fun ranges(eye: QuestEyes.Eye) = eye.info[CameraCharacteristics.CONTROL_AE_AVAILABLE_TARGET_FPS_RANGES]
        .orEmpty().map { it.lower to it.upper }

    @SuppressLint("MissingPermission") // ToolboxCamera starts a source only with HEADSET_CAMERA granted
    override fun open() {
        val found = QuestEyes.find(context,2)
        if (found.problem.isNotEmpty()) return host.fail("unsupported",found.problem)
        val maps = found.eyes.map { checkNotNull(it.info[CameraCharacteristics.SCALER_STREAM_CONFIGURATION_MAP]) }
        val common = maps.map { it.getOutputSizes(SurfaceTexture::class.java).orEmpty().toSet() }.reduce { a,b -> a intersect b }
        val sizes = SpatialClipPlan.sizes(common.map { SpatialClipPlan.Size(it.width,it.height) })
        val size = SpatialClipSource.pick(sizes,asked,0) ?: return host.fail("unsupported","resolution")
        val slowest = maps.maxOf { runCatching { it.getOutputMinFrameDuration(SurfaceTexture::class.java,Size(size.w,size.h)) }.getOrDefault(0L) }
        val rates = found.eyes.map { SpatialClipPlan.rates(ranges(it),slowest) }.reduce { a,b -> a.filter { it in b } }
        fps = SpatialClipSource.pick(rates,asked.fps) ?: return host.fail("unsupported","fps")
        pairs = SpatialClipPlan.Pairs(fps)
        eyes = found.eyes.mapIndexed { index,eye ->
            Eye(eye).apply {
                range = SpatialClipPlan.range(ranges(eye),fps)
                val target = SurfaceTexture(host.gl.textures[index])
                texture = target
                target.setDefaultBufferSize(size.w,size.h)
                target.setOnFrameAvailableListener({
                    if (!closed) {
                        queued++
                        pump()
                    }
                },host.handler)
                surface = Surface(target)
            }
        }
        val finder = JSONObject().put("w",size.w).put("h",size.h)
        eyes[0].found.lens.addTo(finder,"",size.w,size.h)
        eyes[1].found.lens.addTo(finder,"right_",size.w,size.h)
        val mode = SpatialClipSource.Mode(size.w,size.h,fps,sizes,rates,finder)
        val manager = context.getSystemService(CameraManager::class.java)
        for (eye in eyes) manager.openCamera(eye.found.id,object : CameraDevice.StateCallback() {
            override fun onOpened(camera: CameraDevice) {
                if (closed) return camera.close()
                eye.camera = camera
                // For concurrent streaming open both devices before configuring either session.
                if (eyes.any { it.camera == null }) return
                try { eyes.forEach { configure(it,mode) } }
                catch (_: Exception) { host.fail("error","configure") }
            }
            override fun onDisconnected(camera: CameraDevice) { camera.close(); if (!closed) host.fail("error","disconnected") }
            override fun onError(camera: CameraDevice, error: Int) { camera.close(); if (!closed) host.fail("error","open_$error") }
        },host.handler)
    }

    @Suppress("DEPRECATION")
    private fun configure(eye: Eye, mode: SpatialClipSource.Mode) {
        val camera = checkNotNull(eye.camera)
        val surface = checkNotNull(eye.surface)
        val request = (runCatching { camera.createCaptureRequest(CameraDevice.TEMPLATE_RECORD) }.getOrNull()
            ?: camera.createCaptureRequest(CameraDevice.TEMPLATE_PREVIEW)).apply {
            addTarget(surface)
            eye.range?.let { set(CaptureRequest.CONTROL_AE_TARGET_FPS_RANGE,android.util.Range(it.first,it.second)) }
            eye.found.correction?.let { set(CaptureRequest.DISTORTION_CORRECTION_MODE,it) }
        }.build()
        camera.createCaptureSession(listOf(surface),object : CameraCaptureSession.StateCallback() {
            override fun onConfigured(session: CameraCaptureSession) {
                if (closed) return session.close()
                eye.session = session
                try {
                    session.setRepeatingRequest(request,null,host.handler)
                    if (eyes.all { it.session != null }) host.ready(mode)
                } catch (_: Exception) { host.fail("error","stream") }
            }
            override fun onConfigureFailed(session: CameraCaptureSession) {
                session.close()
                if (!closed) host.fail("error","configure")
            }
        },host.handler)
    }

    // Leave an eye's next picture in its queue while the current one still waits for
    // its partner. Latching both at once would lose every pair when one camera runs late.
    private fun pump() {
        while (true) {
            val index = eyes.indices.firstOrNull { eyes[it].queued > 0 && (!pairs.waiting(it) || eyes[it].queued > 2) } ?: return
            val eye = eyes[index]
            eye.queued--
            val texture = checkNotNull(eye.texture)
            texture.updateTexImage()
            texture.getTransformMatrix(host.gl.crops[index])
            val stamp = texture.timestamp
            val shift = offset ?: SpatialClipPlan.clockOffset(stamp,System.nanoTime(),SystemClock.elapsedRealtimeNanos()).also { offset = it }
            pairs.add(index,stamp)?.let { host.pair(it+shift) }
        }
    }

    override fun close() {
        closed = true
        for (eye in eyes) {
            runCatching { eye.session?.close() }
            runCatching { eye.camera?.close() }
            eye.texture?.setOnFrameAvailableListener(null)
            runCatching { eye.surface?.release() }
            runCatching { eye.texture?.release() }
        }
    }
}

/** A few reused buffers between a reading thread and the GL thread. No free buffer drops the pair. */
internal class ClipBuffers(private val host: SpatialClipSource.Host, private val w: Int, private val h: Int,
                           private val channels: Int, private val topFirst: Boolean) {
    class Slot(size: Int) { val eyes = Array(2) { ByteBuffer.allocateDirect(size).order(ByteOrder.nativeOrder()) } }
    private val free = LinkedBlockingQueue<Slot>().apply { repeat(3) { add(Slot(w*h*channels)) } }
    fun take(): Slot? = free.poll()?.also { slot -> slot.eyes.forEach { it.clear() } }
    fun give(slot: Slot) { free.add(slot) }
    fun submit(slot: Slot, timeNs: Long) {
        val posted = host.handler.post {
            for (eye in 0..1) {
                slot.eyes[eye].rewind()
                host.gl.upload(eye,slot.eyes[eye],w,h,channels,topFirst)
            }
            free.add(slot)
            host.pair(timeNs)
        }
        if (!posted) free.add(slot)
    }
}

/** XR_PICO_camera_image. The native worker keeps the newest pair, this thread fetches it. */
internal class PicoClipSource(private val asked: SpatialClipRequest, private val host: SpatialClipSource.Host) : SpatialClipSource {
    @Volatile private var closed = false
    private var reader: Thread? = null

    override fun open() {
        ToolboxPico.startVideo(asked.w,asked.h,asked.fps)
        reader = thread(name="PicoClip") {
            try { read() }
            catch (_: Throwable) { host.handler.post { if (!closed) host.fail("error","frames") } }
        }
    }

    private fun read() {
        var buffers: ClipBuffers? = null
        while (!closed) {
            val pool = buffers
            if (pool == null) {
                val info = JSONObject(ToolboxPico.status())
                when (info.optString("state")) {
                    "ready" -> {
                        val finder = info.getJSONObject("finder")
                        val modes = info.getJSONObject("modes")
                        val sizes = modes.getJSONArray("sizes").let { list -> List(list.length()) {
                            SpatialClipPlan.Size(list.getJSONArray(it).getInt(0),list.getJSONArray(it).getInt(1)) } }
                        val rates = modes.getJSONArray("rates").let { list -> List(list.length()) { list.getInt(it) } }
                        val w = finder.getInt("w")
                        val h = finder.getInt("h")
                        val mode = SpatialClipSource.Mode(w,h,modes.getInt("fps"),SpatialClipPlan.sizes(sizes),rates,finder)
                        // Raw rows run bottom to top, the direction GL counts in.
                        buffers = ClipBuffers(host,w,h,4,false)
                        host.handler.post { if (!closed) host.ready(mode) }
                    }
                    "starting" -> Thread.sleep(20)
                    else -> return host.handler.post { if (!closed) host.fail("error",info.optString("detail")) }.let {}
                }
                continue
            }
            val slot = pool.take()
            if (slot == null) {
                Thread.sleep(3)
                continue
            }
            val stamp = ToolboxPico.takeVideo(slot.eyes[0],slot.eyes[1])
            if (stamp > 0) pool.submit(slot,stamp)
            else {
                pool.give(slot)
                if (stamp < 0) error("stopped")
                Thread.sleep(3)
            }
        }
    }

    override fun close() {
        closed = true
        // The reader may still be copying out of the native frame.
        reader?.join(1000)
        ToolboxPico.stop()
    }
}

/** Space Pro has no camera stream, only tensors that are read back one pair at a time. The rate is
 * whatever that allows, so every pair keeps its own time and the size decides how smooth it is. */
internal class SpaceProClipSource(context: Context, private val asked: SpatialClipRequest,
                                  private val host: SpatialClipSource.Host) : SpatialClipSource {
    private val app = context.applicationContext
    private var worker: Job? = null
    @Volatile private var closed = false
    private var stage = "connect"

    override fun open() {
        val sizes = listOf(2048,1280,1024).map { SpatialClipPlan.Size(it,it) }
        val size = checkNotNull(SpatialClipSource.pick(sizes,asked,1))
        val mode = SpatialClipSource.Mode(size.w,size.h,30,sizes,listOf(30),null)
        worker = CoroutineScope(Dispatchers.IO).launch {
            try { stream(mode) }
            catch (e: CancellationException) { if (e !is kotlinx.coroutines.TimeoutCancellationException) throw e else problem("error","timeout") }
            catch (_: SecurityException) { problem("denied","permission") }
            catch (_: LinkageError) { problem("unsupported","spatial_sdk") }
            catch (e: Exception) { problem("error",e.javaClass.simpleName) }
        }
    }

    private fun problem(state: String, reason: String) {
        Log.i(SpatialClipSource.TAG,"SpatialML video state=$state stage=$stage reason=$reason")
        host.handler.post { if (!closed) host.fail(state,stage) }
    }

    private fun authorized() {
        if (app.checkSelfPermission(Manifest.permission.CAMERA) != PackageManager.PERMISSION_GRANTED) throw SecurityException()
    }

    private suspend fun stream(mode: SpatialClipSource.Mode) = kotlinx.coroutines.coroutineScope {
        val side = mode.w
        authorized()
        val instance = SpatialMLInstance.create(app)
        withTimeout(8000) { while (!instance.ready) delay(75) }
        stage = "session"
        val session = checkNotNull(instance.createSession(SpatialMLSession.InitInfo(
            side,side,0,0,0,SpatialMLSession.ContainerType.DISABLED)))
        stage = "graph"
        fun image() = session.newGlobalTensor(Tensor.MultiDimensionalInitInfo(
            Tensor.DataType.Image.R8G8B8_U,intArrayOf(side,side)))
        val left = image()
        val right = image()
        val stamp = session.newGlobalTensor(Tensor.TimeStampInitInfo())
        val calibration = session.newGlobalTensor(Tensor.MultiDimensionalInitInfo(
            Tensor.DataType.FLOAT32,intArrayOf(3,3)))
        val pipeline = session.newPipeline().apply { rectifiedVSTAccess(right,left,stamp,calibration) }
        val buffers = ClipBuffers(host,side,side,3,true)
        var previous = IntArray(4)
        var ready = false
        var stalls = 0
        while (!closed) {
            ensureActive()
            val slot = buffers.take()
            if (slot == null) {
                delay(4)
                continue
            }
            var submitted = false
            try {
                val began = System.nanoTime()
                val got = withTimeout(3000) {
                    stage = "submit"
                    pipeline.submit(emptyMap(),null,null)
                    // Stills wait a fixed time here. Ask instead, or that wait alone would halve the rate.
                    var token = previous
                    for (i in 0 until 12) {
                        delay(5)
                        token = token(stamp)
                        if (!token.contentEquals(previous)) break
                    }
                    if (token.contentEquals(previous)) return@withTimeout false
                    previous = token
                    if (!read(left,slot.eyes[0],side,ready) || !read(right,slot.eyes[1],side,ready)) return@withTimeout false
                    // Reject snapshots spanning an update to the backing tensors.
                    token.contentEquals(token(stamp))
                }
                if (!got) {
                    check(++stalls < 40) { "frames" }
                    continue
                }
                stalls = 0
                if (!ready) {
                    ready = true
                    host.handler.post { if (!closed) host.ready(mode) }
                }
                buffers.submit(slot,began)
                submitted = true
            } finally { if (!submitted) buffers.give(slot) }
        }
    }

    private suspend fun token(tensor: GlobalTensor): IntArray {
        authorized()
        stage = "timestamp"
        return tensor.readbackContentSuspend().use {
            val data = it.buffer.duplicate().order(ByteOrder.nativeOrder())
            data.rewind()
            check(data.remaining() == 16)
            IntArray(4) { data.int }
        }
    }

    private suspend fun read(tensor: GlobalTensor, into: ByteBuffer, side: Int, seen: Boolean): Boolean {
        authorized()
        stage = "pixels"
        return tensor.readbackContentSuspend().use {
            val data = it.buffer.duplicate()
            data.rewind()
            check(data.remaining() == side*side*3)
            if (!seen && !SpaceProPhoto.hasTexture(data,side)) return@use false
            into.clear()
            into.put(data)
            into.flip()
            true
        }
    }

    override fun close() {
        closed = true
        worker?.cancel()
    }
}
