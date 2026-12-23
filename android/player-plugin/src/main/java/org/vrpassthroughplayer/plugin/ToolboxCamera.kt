package org.vrpassthroughplayer.plugin

import android.Manifest
import android.app.Activity
import android.content.ContentUris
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
    enum class Mode(val photoResolution: Boolean) { STANDARD(false), PHOTO(true), PANORAMA(true), VIDEO(false) }

    companion object {
        const val REQUEST = 0x56C1
        private const val HEADSET = "horizonos.permission.HEADSET_CAMERA"
        private const val DIRECTORY = "Pictures/Thru3D"
        private val SAFE = SpatialClipRequest(1280,1280,30)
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
    private var directPhoto = false
    private var mode = Mode.STANDARD
    private var high = false
    private var streaming = false
    private val pending = java.util.concurrent.atomic.AtomicInteger()
    private val recent = mutableListOf<PhotoRoll.Entry>()
    private var photos: PhotoSession? = null
    private var quest: QuestToolCamera? = null
    private var video: SpatialClipSession? = null
    private var videoRequest = SpatialClipRequest(0,0,0)
    private var videoSound = SpatialClipSession.Sound.NONE
    private var askedSound = false
    private val clips = mutableListOf<SpatialClipRecorder.Clip>()
    private var result = """{"state":"idle","stereo":false}"""
    // Cameras close on threads of their own. The next one waits for that: the same device cannot
    // open twice, and a late close would end the new session on PICO.
    private var closing: (() -> Boolean)? = null
    private var closingUntil = 0L

    private fun leave(released: () -> Boolean) {
        closing = released
        closingUntil = android.os.SystemClock.elapsedRealtime()+3000
    }

    private fun busyClosing(): Boolean {
        val released = closing ?: return false
        if (android.os.SystemClock.elapsedRealtime() < closingUntil && !released()) return true
        closing = null
        return false
    }

    private fun state(value: String, detail: String = "") {
        result = JSONObject().put("state", value).put("stereo", stereo).put("detail", detail).toString()
    }

    @Synchronized fun start(both: Boolean, mode: Mode = Mode.STANDARD) {
        if (closed) return
        stop()
        stereo = both
        val activity = host() ?: return state("error", "activity")
        // Don't offer camera permission on other OpenXR runtimes or camera-less distributions.
        val declared = declares(activity,permission)
        useSpatial = pico && !runCatching { ToolboxPico.available() }.getOrDefault(false)
        this.mode = mode
        // Both photo tools prefer the largest mode. Only stills use the shutter
        // queue. A panorama needs time-stamped, calibrated planes for each pose.
        high = mode.photoResolution
        val still = mode == Mode.PHOTO
        directPhoto = useSpatial && still
        if (still) {
            val context = activity.applicationContext
            val roll = PhotoRoll({ uri ->
                checkNotNull(context.contentResolver.openInputStream(android.net.Uri.parse(uri))).use { it.readBytes() }
            }, { left,right -> PhotoPortrait.cameraMasks(context,left,right) }) { name,rgb,w,h,heic,focal,baseline ->
                publish(context,name,rgb,2*w,h,ToolboxImage.Output.FLAT_SBS,heic,focal,baseline)
            }
            photos = PhotoSession(io,roll,pending,recent).also { session ->
                session.loadFolder { cameraPictures(context) }
            }
        }
        // Space Pro can offer the SpatialML service even when the XR runtime
        // lists neither direct camera access nor tensor readback extensions.
        if (!declared || (useSpatial && (Build.VERSION.SDK_INT < 36 || !runCatching {
                Class.forName("com.pico.spatial.ml.securemr.SpatialMLInstance", false, javaClass.classLoader)
                true
            }.getOrDefault(false)))) {
            return state("unsupported")
        }
        val missing = mutableListOf<String>()
        if (activity.checkSelfPermission(permission) != PackageManager.PERMISSION_GRANTED) missing.add(permission)
        // Ask for the microphone before the camera opens. The dialog pauses the
        // activity, and that ends a running camera.
        if (mode == Mode.VIDEO && videoSound == SpatialClipSession.Sound.DENIED && !askedSound) {
            askedSound = true
            missing.add(Manifest.permission.RECORD_AUDIO)
        }
        if (missing.isEmpty()) {
            startOnPoll = true
            state("starting")
            return
        }
        val ticket = epoch
        requesting = true
        state("permission",if (permission in missing) "" else "microphone")
        activity.runOnUiThread {
            synchronized(this) {
                if (!requesting || ticket != epoch || closed) return@runOnUiThread
                try {
                    activity.requestPermissions(missing.toTypedArray(), REQUEST)
                } catch (_: Exception) {
                    requesting = false
                    state("denied")
                }
            }
        }
    }

    private fun declares(activity: Activity, name: String) = runCatching {
        @Suppress("DEPRECATION")
        activity.packageManager.getPackageInfo(activity.packageName, PackageManager.GET_PERMISSIONS)
            .requestedPermissions?.contains(name) == true
    }.getOrDefault(false)

    private fun hears(activity: Activity) =
        activity.checkSelfPermission(Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED

    /** Options: width, height and fps (0 for the camera's own choice), sound, and ask_sound
     * after the user switched sound on, which is worth another permission request. */
    @Synchronized fun startVideo(json: String) {
        val options = runCatching { JSONObject(json) }.getOrDefault(JSONObject())
        videoRequest = SpatialClipRequest(options.optInt("width"),options.optInt("height"),options.optInt("fps",30))
        val activity = host()
        videoSound = when {
            activity == null || !declares(activity,Manifest.permission.RECORD_AUDIO) -> SpatialClipSession.Sound.NONE
            !options.optBoolean("sound",true) -> SpatialClipSession.Sound.OFF
            hears(activity) -> SpatialClipSession.Sound.ON
            else -> SpatialClipSession.Sound.DENIED
        }
        if (options.optBoolean("ask_sound")) askedSound = false
        start(true,Mode.VIDEO)
    }

    @Synchronized fun record(json: String) = video?.record(json) ?: false
    @Synchronized fun finishRecording() = video?.finish() ?: false
    @Synchronized fun videoFiles() = video?.files() ?: "[]"

    // The microphone is optional. Only the camera decides whether the tool can go on.
    @Synchronized fun permissionResult() {
        if (closed || !requesting) return
        requesting = false
        val activity = host()
        val granted = activity?.checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED
        if (videoSound == SpatialClipSession.Sound.DENIED && activity != null && hears(activity))
            videoSound = SpatialClipSession.Sound.ON
        startOnPoll = granted
        state(if (granted) "starting" else "denied")
    }

    @Synchronized fun status(): String {
        // Resume after permission on the Godot thread, never from an Android dialog callback.
        if (startOnPoll && !paused && !busyClosing()) {
            startOnPoll = false
            val activity = host()
            if (activity == null || activity.checkSelfPermission(permission) != PackageManager.PERMISSION_GRANTED) {
                state("denied")
            } else if (mode == Mode.VIDEO) {
                video = openVideo(activity.applicationContext)
            } else if (useSpatial) {
                runCatching {
                    spatial = SpatialToolCamera(activity.applicationContext, stereo, mode).also { it.start() }
                }.onFailure { state("unsupported", "spatial") }
            } else if (pico) {
                runCatching {
                    // Allow space for a pair, rectification, portrait and encoder buffers.
                    val maxPixels = (Runtime.getRuntime().maxMemory()/36).coerceIn(1,4096L*4096).toInt()
                    ToolboxPico.start(stereo,if (high) maxPixels else 0)
                    runningPico = true
                }.onFailure { state("unsupported") }
            } else {
                quest = QuestToolCamera(activity.applicationContext, stereo, mode == Mode.PHOTO, high).also { it.start() }
            }
        }
        video?.let { session ->
            val status = session.status()
            // One retry with modest settings when the chosen ones never delivered a picture.
            if (!streaming && status.startsWith("{\"state\":\"error\"") && videoRequest != SAFE) {
                session.stop()
                leave { session.released }
                video = null
                videoRequest = SAFE
                startOnPoll = true
                state("starting")
                return result
            }
            if (status.startsWith("{\"state\":\"ready\"")) streaming = true
            return status
        }
        val raw = if (runningPico) runCatching { ToolboxPico.status() }.getOrElse { """{"state":"error","stereo":false}""" }
            else spatial?.status ?: quest?.status ?: result
        val canRetryQuest = !streaming && high && quest != null
        if (photos == null && !canRetryQuest) return raw
        val info = JSONObject(raw)
        if (canRetryQuest && info.optString("state") == "error") {
            quest?.let { old ->
                old.stop()
                leave { old.released }
            }
            quest = null
            high = false
            startOnPoll = true
            state("starting")
            return result
        }
        if (info.optString("state") != "ready") return raw
        streaming = true
        val session = photos ?: return raw
        return session.poll(info,directPhoto) { spatial?.take() ?: take() }
    }

    @Synchronized fun shoot(json: String): Boolean {
        if (!streaming || photos?.shoot(json) != true) return false
        // Wake request-driven cameras on the press, without waiting for
        // another XR render cycle. Subsequent polls collect the result.
        spatial?.take()
        quest?.take()
        return true
    }

    private fun openVideo(context: Context): SpatialClipSession {
        val asked = videoRequest
        val source: (SpatialClipSource.Host) -> SpatialClipSource = when {
            useSpatial -> { host -> SpaceProClipSource(context,asked,host) }
            pico -> { host -> PicoClipSource(asked,host) }
            else -> { host -> QuestClipSource(context,asked,host) }
        }
        return SpatialClipSession(context,asked,videoSound,io,clips,source,!pico).also { it.start() }
    }

    @Synchronized fun edit(index: Int, json: String) = photos?.edit(index,json) ?: false
    @Synchronized fun preview() = video?.thumbnail() ?: photos?.preview() ?: ByteArray(0)
    @Synchronized fun photoFiles() = photos?.files() ?: "[]"

    private fun cameraPictures(context: Context): List<PhotoRoll.Output> {
        val collection = MediaStore.Images.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
        val columns = arrayOf(MediaStore.Images.Media._ID,MediaStore.Images.Media.DISPLAY_NAME)
        val selection = "${MediaStore.Images.Media.RELATIVE_PATH}=? AND ${MediaStore.Images.Media.IS_PENDING}=0"
        val pictures = mutableListOf<PhotoRoll.Output>()
        context.contentResolver.query(collection,columns,selection,arrayOf("$DIRECTORY/"),
            "${MediaStore.Images.Media.DATE_ADDED} DESC, ${MediaStore.Images.Media._ID} DESC")?.use { cursor ->
            while (cursor.moveToNext()) {
                val name = cursor.getString(1) ?: continue
                if (!name.startsWith("Thru3D-") || !(name.endsWith("_Flat_FullSBS.jpg") || name.endsWith(".heic"))) continue
                pictures.add(PhotoRoll.Output(ContentUris.withAppendedId(collection,cursor.getLong(0)).toString(),name))
            }
        }
        return pictures
    }

    @Synchronized fun take(): ByteArray {
        if (directPhoto) return ByteArray(0)
        if (runningPico) return runCatching { ToolboxPico.take() }.getOrElse { ByteArray(0) }
        return spatial?.take() ?: quest?.take() ?: ByteArray(0)
    }

    @Synchronized fun stop() {
        ++epoch
        photos?.edit(-1,"")
        photos = null
        mode = Mode.STANDARD
        high = false
        streaming = false
        directPhoto = false
        requesting = false
        startOnPoll = false
        if (runningPico) runCatching { ToolboxPico.stop() }
        runningPico = false
        spatial?.stop()
        spatial = null
        quest?.let { old ->
            old.stop()
            leave { old.released }
        }
        quest = null
        // Returns at once. A running clip is finished and saved in the background.
        video?.let { old ->
            old.stop()
            leave { old.released }
        }
        video = null
        stereo = false
        state("idle")
    }

    @Synchronized fun pause() {
        paused = true
        // Permission dialogs can pause the Activity. Leave a pending user request intact.
        if (runningPico || spatial != null || quest != null || video != null) stop()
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
                        format: ToolboxImage.Output, heic: Boolean=false, focal: Double=0.0, baseline: Double=0.0): String {
        val started = android.os.SystemClock.elapsedRealtime()
        val resolver = context.contentResolver
        val values = ContentValues().apply {
            put(MediaStore.Images.Media.DISPLAY_NAME, name)
            put(MediaStore.Images.Media.MIME_TYPE, if (heic) "image/heic" else "image/jpeg")
            put(MediaStore.Images.Media.WIDTH, if (heic) width/2 else width)
            put(MediaStore.Images.Media.HEIGHT, height)
            put(MediaStore.Images.Media.RELATIVE_PATH, Environment.DIRECTORY_PICTURES + "/Thru3D")
            put(MediaStore.Images.Media.IS_PENDING, 1)
        }
        val uri = checkNotNull(resolver.insert(MediaStore.Images.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY), values))
        try {
            if (heic) {
                val eyes = List(2) { PhotoHevc.encode(rgb,width/2,height,it) }
                checkNotNull(resolver.openOutputStream(uri,"w")).use { output ->
                    StereoHeic.write(output,eyes,width/2,height,focal,baseline)
                }
            } else {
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
            }
            values.clear()
            values.put(MediaStore.Images.Media.IS_PENDING, 0)
            check(resolver.update(uri, values, null, null) == 1)
            if (format == ToolboxImage.Output.FLAT_SBS) android.util.Log.i("Thru3DCamera",
                "Photo published heic=$heic width=$width height=$height ms=${android.os.SystemClock.elapsedRealtime()-started}")
            return uri.toString()
        } catch (e: Throwable) {
            android.util.Log.w("Thru3DCamera","Publish failed heic=$heic reason=${e.javaClass.simpleName}")
            runCatching { resolver.delete(uri, null, null) }
            throw e
        }
    }
}

internal object ToolboxPico {
    init { System.loadLibrary("quest_video_layer") }
    external fun available(): Boolean
    external fun start(stereo: Boolean, photoMaxPixels: Int)
    external fun stop()
    external fun status(): String
    external fun take(): ByteArray
    external fun startVideo(width: Int, height: Int, fps: Int)
    /** Copies the newest pair as RGBA, bottom row first. Its exposure in CLOCK_MONOTONIC ns, 0 for none, -1 once stopped. */
    external fun takeVideo(left: java.nio.ByteBuffer, right: java.nio.ByteBuffer): Long
}
