package org.vrpassthroughplayer.plugin

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.ImageFormat
import android.hardware.camera2.CameraCaptureSession
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraDevice
import android.hardware.camera2.CameraManager
import android.hardware.camera2.CaptureRequest
import android.media.Image
import android.media.ImageReader
import android.os.Handler
import android.os.HandlerThread
import android.os.SystemClock
import android.util.Size
import org.json.JSONObject
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicReference
import kotlin.math.abs

/** A short-lived PCA session. All Camera2 resources live on the same looper. */
internal class QuestToolCamera(private val context: Context, private val stereo: Boolean,
                               private val photo: Boolean, private val high: Boolean) {
    private val thread = HandlerThread("ToolboxCamera")
    private lateinit var handler: Handler
    private lateinit var format: ToolFrameFormat
    private val running = AtomicBoolean(true)
    private val requested = AtomicBoolean(false)
    private val eyes = Array(if (stereo) 2 else 1) { Eye() }
    private val planes = Array(3) { ToolboxImage.Plane() }
    private class Frame(val data: ByteArray, val timeMs: Long)
    private val frame = AtomicReference<Frame?>()
    private var ready = false
    private var lastFrame = 0L
    @Volatile var status = json("starting")
        private set

    private fun json(state: String, detail: String = ""): String {
        val status = JSONObject().put("state", state).put("stereo", stereo).put("detail", detail)
        if (state == "ready" && stereo) {
            // Reuse the camera poses in the capture header. No preview image
            // or additional camera request is needed for the composition aid.
            val finder = JSONObject()
            eyes[0].lens.addTo(finder, "", format.w, format.h)
            eyes[1].lens.addTo(finder, "right_", format.w, format.h)
            status.put("finder", finder)
            status.put("eye_width", format.w).put("eye_height", format.h)
        }
        return status.toString()
    }

    fun start() {
        thread.start()
        handler = Handler(thread.looper)
        handler.post {
            if (!running.get()) return@post
            try {
                open()
                if (running.get()) handler.postDelayed(watchdog, 8_000L)
            } catch (_: SecurityException) {
                fail("denied")
            } catch (_: Exception) {
                fail("error", "camera")
            }
        }
    }

    private val watchdog = object : Runnable {
        override fun run() {
            if (!running.get()) return
            if (!ready || SystemClock.elapsedRealtime()-lastFrame > 4000) fail("error","frames")
            else handler.postDelayed(this, 2000L)
        }
    }

    @Synchronized fun take(): ByteArray {
        if (!running.get()) return ByteArray(0)
        val latest = frame.getAndSet(null)
        if (latest == null) {
            requested.set(true)
            return ByteArray(0)
        }
        val age = SystemClock.elapsedRealtime()-latest.timeMs
        if (!photo && age !in 0..350) return ByteArray(0)
        return format.stamp(latest.data, age)
    }

    @Synchronized private fun publish(current: Frame?) {
        if (running.get()) frame.set(current)
        requested.set(false)
    }

    fun stop() {
        if (!running.compareAndSet(true, false)) return
        frame.set(null)
        handler.post { release() }
    }

    private fun fail(state: String, reason: String = "") {
        if (!running.compareAndSet(true, false)) return
        status = json(state, reason)
        release()
    }

    private fun release() {
        handler.removeCallbacks(watchdog)
        for (eye in eyes) {
            runCatching { eye.pending?.close() }
            runCatching { eye.session?.close() }
            runCatching { eye.camera?.close() }
            runCatching { eye.reader?.close() }
        }
        frame.set(null)
        thread.quitSafely()
    }

    private class Eye {
        lateinit var id: String
        lateinit var lens: ToolLens
        var correction: Int? = null
        var reader: ImageReader? = null
        var camera: CameraDevice? = null
        var session: CameraCaptureSession? = null
        var pending: Image? = null
    }

    @SuppressLint("MissingPermission") // gated by horizonos.permission.HEADSET_CAMERA
    private fun open() {
        val manager = context.getSystemService(CameraManager::class.java)
        // Filter on both Meta vendor tags. Do not accidentally return the avatar camera.
        val source = CameraCharacteristics.Key("com.meta.extra_metadata.camera_source", Int::class.java)
        val position = CameraCharacteristics.Key("com.meta.extra_metadata.position", Int::class.java)
        val cameras = mutableMapOf<Int, Pair<String, CameraCharacteristics>>()
        for (id in manager.cameraIdList) {
            val info = manager.getCameraCharacteristics(id)
            if (runCatching { info.get(source) }.getOrNull() != 0) continue
            val side = runCatching { info.get(position) }.getOrNull() ?: continue
            cameras[side] = id to info
        }
        var sizes: Set<Size>? = null
        for ((index, eye) in eyes.withIndex()) {
            val (id, info) = cameras[index] ?: return fail("unsupported", "passthrough")
            val options = info[CameraCharacteristics.SCALER_STREAM_CONFIGURATION_MAP]
                ?.getOutputSizes(ImageFormat.YUV_420_888)?.toSet() ?: return fail("unsupported","format")
            sizes = sizes?.intersect(options) ?: options
            val sensor = info[CameraCharacteristics.SENSOR_INFO_PRE_CORRECTION_ACTIVE_ARRAY_SIZE]
                ?: info[CameraCharacteristics.SENSOR_INFO_ACTIVE_ARRAY_SIZE] ?: return fail("unsupported","lens")
            eye.id = id
            eye.lens = ToolLens(
                info[CameraCharacteristics.LENS_INTRINSIC_CALIBRATION] ?: return fail("unsupported","lens"),
                info[CameraCharacteristics.LENS_POSE_ROTATION] ?: return fail("unsupported","pose"),
                info[CameraCharacteristics.LENS_POSE_TRANSLATION] ?: return fail("unsupported","pose"),
                sensor.width(), sensor.height()
            )
            val corrections = info[CameraCharacteristics.DISTORTION_CORRECTION_AVAILABLE_MODES]
            eye.correction = listOf(CaptureRequest.DISTORTION_CORRECTION_MODE_FAST,
                CaptureRequest.DISTORTION_CORRECTION_MODE_HIGH_QUALITY).firstOrNull { corrections?.contains(it) == true }
        }
        val common = sizes.orEmpty().filter { it.width in 320..2048 && it.height in 240..2048 }
        val size = if (high) common.maxByOrNull { it.width*it.height }
            else listOf(Size(1280,1280), Size(1280,960), Size(1728,1728)).firstOrNull { it in common }
        if (size == null) return fail("unsupported","resolution")
        format = ToolFrameFormat(size.width, size.height, eyes[0].lens, eyes.getOrNull(1)?.lens)
        for (eye in eyes) {
            if (!running.get()) return
            val reader = ImageReader.newInstance(format.w, format.h, ImageFormat.YUV_420_888, 4)
            eye.reader = reader
            reader.setOnImageAvailableListener({ onFrame(eye, it) }, handler)
            manager.openCamera(eye.id, object : CameraDevice.StateCallback() {
                override fun onOpened(camera: CameraDevice) {
                    if (!running.get()) return camera.close()
                    eye.camera = camera
                    // For concurrent streaming open both devices before configuring either session.
                    if (eyes.all { it.camera != null }) {
                        try { eyes.forEach { configure(it) } }
                        catch (_: Exception) { fail("error","configure") }
                    }
                }
                override fun onDisconnected(camera: CameraDevice) { camera.close(); fail("error","disconnected") }
                override fun onError(camera: CameraDevice, error: Int) { camera.close(); fail("error","open_$error") }
            }, handler)
        }
    }

    @Suppress("DEPRECATION")
    private fun configure(eye: Eye) {
        val camera = checkNotNull(eye.camera)
        val surface = checkNotNull(eye.reader).surface
        val request = camera.createCaptureRequest(CameraDevice.TEMPLATE_PREVIEW).apply {
            addTarget(surface)
            eye.correction?.let { set(CaptureRequest.DISTORTION_CORRECTION_MODE, it) }
        }.build()
        camera.createCaptureSession(listOf(surface), object : CameraCaptureSession.StateCallback() {
            override fun onConfigured(session: CameraCaptureSession) {
                if (!running.get()) return session.close()
                eye.session = session
                try { session.setRepeatingRequest(request, null, handler) }
                catch (_: Exception) { fail("error","stream") }
            }
            override fun onConfigureFailed(session: CameraCaptureSession) {
                session.close()
                fail("error","configure")
            }
        }, handler)
    }

    private fun onFrame(eye: Eye, reader: ImageReader) {
        if (!running.get()) return
        try {
            val image = reader.acquireLatestImage() ?: return
            eye.pending?.close()
            eye.pending = image
            val left = eyes[0].pending ?: return
            val right = if (stereo) eyes[1].pending ?: return else null
            if (right != null && abs(left.timestamp-right.timestamp) > 8_000_000L) {
                val old = if (left.timestamp < right.timestamp) eyes[0] else eyes[1]
                old.pending?.close()
                old.pending = null
                return
            }
            try {
                lastFrame = SystemClock.elapsedRealtime()
                if (!ready) {
                    ready = true
                    status = json("ready")
                }
                if (!requested.get()) return
                // Most cameras timestamp against BOOTTIME. Some use MONOTONIC.
                val ts = left.timestamp
                val age = listOf(SystemClock.elapsedRealtimeNanos()-ts, System.nanoTime()-ts)
                    .firstOrNull { it in 0..1_000_000_000L }?.div(1_000_000L) ?: 0L
                val data = format.allocate()
                write(left, data, format.offset)
                if (right != null) write(right, data, format.offset+format.bytesPerEye)
                publish(Frame(data, lastFrame-age))
            } finally {
                for (e in eyes) { e.pending?.close(); e.pending = null }
            }
        } catch (_: Exception) { fail("error","frame") }
    }

    private fun write(image: Image, bytes: ByteArray, offset: Int) {
        require(image.width == format.w && image.height == format.h)
        for ((index, plane) in image.planes.withIndex()) {
            val divisor = if (index == 0) 1 else 2
            planes[index].load(plane.buffer, plane.rowStride, plane.pixelStride, format.w/divisor, format.h/divisor)
        }
        ToolboxImage.convert(planes,format.w,format.h,bytes,offset)
    }
}
