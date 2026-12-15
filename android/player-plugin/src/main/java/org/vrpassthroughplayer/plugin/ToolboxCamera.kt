package org.vrpassthroughplayer.plugin

import android.Manifest
import android.app.Activity
import android.content.ContentValues
import android.content.Context
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import org.json.JSONObject
import java.util.UUID
import java.util.concurrent.Executors

/** One explicit capture session at a time. No device enumeration or permissions on library startup. */
internal class ToolboxCamera(private val host: () -> Activity?) {
    companion object {
        const val REQUEST = 0x56C1
        private const val HEADSET = "horizonos.permission.HEADSET_CAMERA"
        private const val DIRECTORY = "Pictures/Thru3D"
    }

    private val io = Executors.newSingleThreadExecutor { r -> Thread(r, "ToolboxPictures") }
    private val pico = UsbClaimPolicy.pico(Build.MANUFACTURER, Build.BRAND)
    private val permission = if (pico) Manifest.permission.CAMERA else HEADSET
    private var closed = false
    private var paused = false
    private var epoch = 0
    private var requesting = false
    private var startOnPoll = false
    private var stereo = false
    private var runningPico = false
    private var spatial: SpatialToolCamera? = null
    private var useSpatial = false
    private var quest: QuestToolCamera? = null
    private var result = """{"state":"idle","stereo":false}"""

    private fun state(value: String, detail: String = "") {
        result = JSONObject().put("state", value).put("stereo", stereo).put("detail", detail).toString()
    }

    @Synchronized fun start(both: Boolean) {
        if (closed) return
        stop()
        stereo = both
        val activity = host() ?: return state("error", "activity")
        // Don't offer camera permission on other OpenXR runtimes or camera-less distributions.
        val declared = runCatching {
            @Suppress("DEPRECATION")
            activity.packageManager.getPackageInfo(activity.packageName, PackageManager.GET_PERMISSIONS)
                .requestedPermissions?.contains(permission) == true
        }.getOrDefault(false)
        useSpatial = pico && !runCatching { ToolboxPico.available() }.getOrDefault(false)
        // Space Pro can offer the SpatialML service even when the XR runtime
        // lists neither direct camera access nor tensor readback extensions.
        if (!declared || (useSpatial && (Build.VERSION.SDK_INT < 36 || !runCatching {
                Class.forName("com.pico.spatial.ml.securemr.SpatialMLInstance", false, javaClass.classLoader)
                true
            }.getOrDefault(false)))) {
            return state("unsupported")
        }
        if (activity.checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED) {
            startOnPoll = true
            state("starting")
            return
        }
        val ticket = epoch
        requesting = true
        state("permission")
        activity.runOnUiThread {
            synchronized(this) {
                if (!requesting || ticket != epoch || closed) return@runOnUiThread
                try {
                    activity.requestPermissions(arrayOf(permission), REQUEST)
                } catch (_: Exception) {
                    requesting = false
                    state("denied")
                }
            }
        }
    }

    @Synchronized fun permissionResult(granted: Boolean) {
        if (closed || !requesting) return
        requesting = false
        startOnPoll = granted
        state(if (granted) "starting" else "denied")
    }

    @Synchronized fun status(): String {
        // Resume after permission on the Godot thread, never from an Android dialog callback.
        if (startOnPoll && !paused) {
            startOnPoll = false
            val activity = host()
            if (activity == null || activity.checkSelfPermission(permission) != PackageManager.PERMISSION_GRANTED) {
                state("denied")
            } else if (useSpatial) {
                runCatching {
                    spatial = SpatialToolCamera(activity.applicationContext, stereo).also { it.start() }
                }.onFailure { state("unsupported", "spatial") }
            } else if (pico) {
                runCatching {
                    ToolboxPico.start(stereo)
                    runningPico = true
                }.onFailure { state("unsupported") }
            } else {
                quest = QuestToolCamera(activity.applicationContext, stereo).also { it.start() }
            }
        }
        if (runningPico) return runCatching { ToolboxPico.status() }.getOrElse { """{"state":"error","stereo":false}""" }
        return spatial?.status ?: quest?.status ?: result
    }

    @Synchronized fun take(): ByteArray {
        if (runningPico) return runCatching { ToolboxPico.take() }.getOrElse { ByteArray(0) }
        return spatial?.take() ?: quest?.take() ?: ByteArray(0)
    }

    @Synchronized fun stop() {
        ++epoch
        requesting = false
        startOnPoll = false
        if (runningPico) runCatching { ToolboxPico.stop() }
        runningPico = false
        spatial?.stop()
        spatial = null
        quest?.stop()
        quest = null
        stereo = false
        state("idle")
    }

    @Synchronized fun pause() {
        paused = true
        // Permission dialogs can pause the Activity. Leave a pending user request intact.
        if (runningPico || spatial != null || quest != null) stop()
    }
    @Synchronized fun resume() { paused = false }

    @Synchronized fun close() {
        closed = true
        stop()
        io.shutdown()
    }

    @Synchronized fun save(rgb: ByteArray, width: Int, height: Int, panorama: Boolean) {
        if (closed) return
        stop()
        val context = host()?.applicationContext ?: return state("error", "save")
        val format = ToolboxImage.output(rgb.size, width, height, panorama) ?: return state("error", "save")
        val ticket = epoch
        stereo = format.stereo
        state("saving")
        io.execute {
            val name = format.name(UUID.randomUUID().toString())
            val uri = runCatching { publish(context, name, rgb, width, height, format) }.getOrNull()
            synchronized(this) {
                if (ticket != epoch) return@synchronized
                if (uri == null) state("error", "save")
                else result = JSONObject().put("state", "saved").put("stereo", format.stereo)
                    .put("layout", format.layout).put("path", uri)
                    .put("directory", DIRECTORY).put("name", name).put("width", width).put("height", height).toString()
            }
        }
    }

    /** Same pending-file protocol as PanoramaPictures. Only the finished image enters MediaStore. */
    private fun publish(context: Context, name: String, rgb: ByteArray, width: Int, height: Int,
                        format: ToolboxImage.Output): String {
        val resolver = context.contentResolver
        val values = ContentValues().apply {
            put(MediaStore.Images.Media.DISPLAY_NAME, name)
            put(MediaStore.Images.Media.MIME_TYPE, "image/jpeg")
            put(MediaStore.Images.Media.WIDTH, width)
            put(MediaStore.Images.Media.HEIGHT, height)
            put(MediaStore.Images.Media.RELATIVE_PATH, Environment.DIRECTORY_PICTURES + "/Thru3D")
            put(MediaStore.Images.Media.IS_PENDING, 1)
        }
        val uri = checkNotNull(resolver.insert(MediaStore.Images.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY), values))
        try {
            val bitmap = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
            try {
                val row = IntArray(width)
                for (y in 0 until height) {
                    ToolboxImage.argbRow(rgb, y*width*3, row)
                    bitmap.setPixels(row, 0, width, 0, y, width, 1)
                }
                checkNotNull(resolver.openOutputStream(uri, "w")).use { output ->
                    format.jpeg(output) { encoded ->
                        check(bitmap.compress(Bitmap.CompressFormat.JPEG, 96, encoded))
                    }
                }
            } finally { bitmap.recycle() }
            values.clear()
            values.put(MediaStore.Images.Media.IS_PENDING, 0)
            check(resolver.update(uri, values, null, null) == 1)
            return uri.toString()
        } catch (e: Throwable) {
            runCatching { resolver.delete(uri, null, null) }
            throw e
        }
    }
}

internal object ToolboxPico {
    init { System.loadLibrary("quest_video_layer") }
    external fun available(): Boolean
    external fun start(stereo: Boolean)
    external fun stop()
    external fun status(): String
    external fun take(): ByteArray
}
