package org.vrpassthroughplayer.plugin

import android.Manifest.permission.CAMERA
import android.content.Context
import android.content.pm.PackageManager.PERMISSION_GRANTED
import android.os.SystemClock
import android.util.Log
import com.pico.spatial.ml.readback.readbackContentSuspend
import com.pico.spatial.ml.securemr.GlobalTensor
import com.pico.spatial.ml.securemr.SpatialMLInstance
import com.pico.spatial.ml.securemr.SpatialMLSession
import com.pico.spatial.ml.securemr.Tensor
import java.nio.ByteOrder
import java.util.concurrent.atomic.AtomicReference
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.TimeoutCancellationException
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeout
import org.json.JSONObject

/**
 * PICO SpatialML fallback for sessions without XR_PICO_camera_image. Uses
 * permission-gated CPU snapshots without a
 * Spatial UI or any scene. VST supplies intrinsics but no measured camera-to-head
 * transforms. Model scale is approximate. The ruler never uses camera data.
 */
internal class SpatialToolCamera(context: Context, private val stereo: Boolean, private val mode: ToolboxCamera.Mode) {
    private val app = context.applicationContext
    private var active: Capture? = null
    val status: String
        @Synchronized get() = active?.status ?: """{"state":"idle","stereo":false}"""

    @Synchronized fun start() {
        if (active != null) return
        active = Capture(app, stereo, mode).also { it.start() }
    }

    @Synchronized fun take(): ByteArray = active?.take() ?: EMPTY

    @Synchronized fun stop() {
        val old = active ?: return
        active = null
        old.stop()
    }

    private companion object {
        const val TAG = "Thru3DCamera"
        // Depth scanning and camera probes keep their original stream size.
        const val WIDTH = 1024
        const val HEIGHT = 768
        const val NOMINAL_BASELINE_M = .064f
        val EMPTY = ByteArray(0)
    }

    private class Frame(val packet: ByteArray, val format: ToolFrameFormat?, val submitted: Long)

    // Each start owns its own mailbox, status and job. A suspended SDK call from
    // a stopped session can never publish a frame or an error to the next one.
    private class Capture(val context: Context, val stereo: Boolean, mode: ToolboxCamera.Mode) {
        private val directPhoto = mode == ToolboxCamera.Mode.PHOTO
        private val high = mode.photoResolution
        private val requests = Channel<Unit>(Channel.RENDEZVOUS)
        private val latest = AtomicReference<Frame?>()
        private lateinit var worker: Job
        private var stage = "connect"
        private var side = SpaceProPhoto.SIDE
        private val width get() = if (high) side else WIDTH
        private val height get() = if (high) side else HEIGHT
        @Volatile var status = json("starting")
            private set

        private fun json(state: String, detail: String = "") = JSONObject()
            .put("state", state).put("detail", detail).put("stereo", stereo)
            .put("rectified", true).put("baseline_estimated", stereo).put("direct_photo", directPhoto)
            .put("eye_width", width).put("eye_height", height).toString()

        fun start() {
            worker = CoroutineScope(Dispatchers.IO).launch {
                try {
                    capture()
                } catch (_: TimeoutCancellationException) {
                    fail("error", "timeout")
                } catch (e: CancellationException) {
                    throw e
                } catch (_: SecurityException) {
                    fail("denied", "permission")
                } catch (_: LinkageError) {
                    fail("unsupported", "spatial_sdk")
                } catch (e: Exception) {
                    fail("error", e.javaClass.simpleName)
                } finally {
                    requests.close()
                    latest.set(null)
                }
            }
        }

        private fun fail(state: String, reason: String) {
            status = json(state, stage)
            Log.i(TAG, "SpatialML state=$state stage=$stage reason=$reason")
        }

        fun take(): ByteArray {
            val current = latest.getAndSet(null)
            if (current != null) {
                val age = SystemClock.elapsedRealtime() - current.submitted
                if (age in 0..350 || directPhoto) return current.format?.stamp(current.packet, age) ?: current.packet
            }
            // Only a waiting worker accepts a request. Polls during a read
            // cannot enqueue extra captures after the shutter has fired.
            requests.trySend(Unit)
            return EMPTY
        }

        fun stop() {
            worker.cancel()
            requests.close()
            latest.set(null)
        }

        private suspend fun authorized() {
            currentCoroutineContext().ensureActive()
            if (context.checkSelfPermission(CAMERA) != PERMISSION_GRANTED) throw SecurityException()
        }

        private suspend fun capture() {
            authorized()
            val instance = SpatialMLInstance.create(context)
            withTimeout(8000) { while (!instance.ready) delay(75) }
            if (!high) return stream(instance)
            // The SDK accepts a tensor size but provides no sensor mode list.
            // Only step down if graph creation or the first read fails.
            for (size in listOf(SpaceProPhoto.SIDE,1920,1728,1536,1280,1024,768,512)) {
                side = size
                try {
                    return stream(instance)
                } catch (e: Exception) {
                    if (e is SecurityException || (e is CancellationException && e !is TimeoutCancellationException)
                        || delivered || size == 512) throw e
                    authorized()
                    Log.i(TAG, "SpatialML photo rejected size=$size stage=$stage")
                }
            }
        }

        private var delivered = false
        private suspend fun stream(instance: SpatialMLInstance) {
            authorized()
            stage = "session"
            val session = checkNotNull(instance.createSession(SpatialMLSession.InitInfo(
                width, height, 0, 0, 0, SpatialMLSession.ContainerType.DISABLED)))
            stage = "graph"
            fun image() = session.newGlobalTensor(Tensor.MultiDimensionalInitInfo(
                Tensor.DataType.Image.R8G8B8_U, intArrayOf(height, width)))
            val left = image()
            val right = if (stereo) image() else null
            val stamp = session.newGlobalTensor(Tensor.TimeStampInitInfo())
            val calibration = session.newGlobalTensor(Tensor.MultiDimensionalInitInfo(
                Tensor.DataType.FLOAT32, intArrayOf(3, 3)))
            val pipeline = session.newPipeline().apply {
                rectifiedVSTAccess(right, left, stamp, calibration)
            }
            status = json("ready")
            var format: ToolFrameFormat? = null
            var previous = IntArray(4)
            var warming = high
            var pending: ByteArray? = null
            var count = 0
            var attempts = 0
            // SDK 6.3.4 sessions have no public close(). Keep graph handles
            // local to this coroutine and close every CPU snapshot with use().
            for (request in requests) {
                authorized()
                if (high && !delivered) check(++attempts <= 10)
                withTimeout(3000) {
                    stage = "submit"
                    // Four INT32s form an opaque exposure token. No Android
                    // clock conversion is documented, so age is estimated from
                    // submission to take(), including service and readback time.
                    val submitted = SystemClock.elapsedRealtime()
                    pipeline.submit(emptyMap(), null, null)
                    delay(40)
                    val before = timestamp(stamp)
                    if (before.contentEquals(previous)) return@withTimeout
                    if (high) previous = before
                    if (warming) {
                        warming = false
                        return@withTimeout
                    }
                    val bytes: ByteArray
                    if (directPhoto) {
                        bytes = pending ?: ByteArray(side*side*6).also { pending = it }
                        if (!readPhotoEye(left, bytes, false) || !readPhotoEye(checkNotNull(right), bytes, true))
                            return@withTimeout
                    } else {
                        val packetFormat = format ?: readFormat(calibration).also { format = it }
                        bytes = pending ?: packetFormat.allocate().also { pending = it }
                        if (!readEye(left, bytes, packetFormat.offset, packetFormat.bytesPerEye, "left")) return@withTimeout
                        if (right != null && !readEye(right, bytes, packetFormat.offset + packetFormat.bytesPerEye,
                            packetFormat.bytesPerEye, "right")) return@withTimeout
                    }
                    // Reject snapshots spanning an update to the backing tensors.
                    if (!before.contentEquals(timestamp(stamp))) return@withTimeout
                    authorized()
                    previous = before
                    delivered = true
                    latest.set(Frame(bytes, format, submitted))
                    pending = null
                    if (++count == 1 || count % 60 == 0)
                        Log.i(TAG, "SpatialML frames=$count stereo=$stereo read_ms=${SystemClock.elapsedRealtime()-submitted} size=${width}x$height direct_photo=$directPhoto")
                }
            }
        }

        private suspend fun timestamp(tensor: GlobalTensor): IntArray {
            authorized()
            stage = "timestamp"
            return tensor.readbackContentSuspend().use {
                val data = it.buffer.duplicate().order(ByteOrder.nativeOrder())
                data.rewind()
                check(data.remaining() == 16)
                IntArray(4) { data.int }
            }
        }

        private suspend fun readFormat(tensor: GlobalTensor): ToolFrameFormat {
            authorized()
            stage = "intrinsics"
            val k = tensor.readbackContentSuspend().use {
                val data = it.buffer.duplicate().order(ByteOrder.nativeOrder())
                data.rewind()
                check(data.remaining() == 36)
                FloatArray(9) { data.float }
            }
            // The Kotlin service returns pixel coordinates on Space Pro. Also
            // accept the normalized K described by PICO's native VST operator.
            val normalized = k[2] in 0f..1f && k[5] in 0f..1f
            val lens = if (normalized) floatArrayOf(k[0]*width, k[4]*height, k[2]*width-.5f, k[5]*height-.5f)
                else floatArrayOf(k[0], k[4], k[2], k[5])
            check(lens[2] in 0f..(width-1).toFloat() && lens[3] in 0f..(height-1).toFloat())
            Log.i(TAG, "SpatialML ${width}x$height K=${lens.contentToString()} estimated_baseline=$stereo")
            // Both rectified eyes share the same optical orientation (+Y down,
            // +Z forward). ToolLens converts this to identity in Godot.
            fun eye(x: Float) = ToolLens(lens, floatArrayOf(1f,0f,0f,0f),
                floatArrayOf(x,0f,0f), width, height)
            val half = if (stereo) NOMINAL_BASELINE_M / 2 else 0f
            return ToolFrameFormat(width, height, eye(-half), if (stereo) eye(half) else null)
        }

        private suspend fun readPhotoEye(tensor: GlobalTensor, rgb: ByteArray, right: Boolean): Boolean {
            authorized()
            stage = if (right) "right" else "left"
            return tensor.readbackContentSuspend().use {
                val data = it.buffer.duplicate()
                data.rewind()
                SpaceProPhoto.copyEye(data, rgb, right, side)
            }
        }

        private suspend fun readEye(tensor: GlobalTensor, packet: ByteArray, offset: Int, length: Int, eye: String): Boolean {
            authorized()
            stage = eye
            return tensor.readbackContentSuspend().use {
                val data = it.buffer.duplicate()
                data.rewind()
                check(data.remaining() == length)
                if (high && !delivered && !SpaceProPhoto.hasTexture(data, side)) return@use false
                data.get(packet, offset, length)
                true
            }
        }
    }
}
