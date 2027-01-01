package org.vrpassthroughplayer.plugin

import android.app.ActivityManager
import android.content.ContentValues
import android.content.ContentUris
import android.content.Context
import android.graphics.Bitmap
import android.graphics.Matrix
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.os.Environment
import android.os.Build
import android.os.ParcelFileDescriptor
import android.os.StatFs
import android.os.SystemClock
import android.system.Os
import android.provider.MediaStore
import org.json.JSONObject
import java.io.File
import java.util.Date
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger
import java.util.function.BooleanSupplier

internal object OriginalClipNative {
    private val loaded = try { System.loadLibrary("quest_mpv"); version() == 1 } catch (_: UnsatisfiedLinkError) { false }
    @JvmStatic private external fun version(): Int
    fun supported() = loaded
    /** [marked]: the file's picture is laid out as [mode] says, and other players may be told. */
    @JvmStatic external fun exportToFd(id: Int, source: String, output: Int, startUs: Long, endUs: Long, audioIndex: Int,
                                       extraAudio: String, caFile: String, mode: String, eye: IntArray?, marked: Boolean, mp4: Boolean): String
    @JvmStatic external fun cancel(id: Int)
    @JvmStatic external fun prepare(id: Int)
    @JvmStatic external fun forget(id: Int)
    @JvmStatic external fun progress(id: Int): Int
    @JvmStatic external fun cover(id: Int, source: String, caFile: String): ByteArray
    @JvmStatic external fun frame(id: Int, source: String, positionUs: Long, caFile: String, keyframe: Boolean, divide: Int): Bitmap?
    @JvmStatic external fun thumbnail(input: ThumbnailVideoReader, size: Long, byteLimit: Int, maxPixels: Long, seekable: Boolean): Bitmap?
    @JvmStatic external fun thumbnailImageInput(bytes: ByteArray): Int
}

/** Which decoder takes a still. Android's own opens a second hardware decoder with its full set of output pictures:
 * beside an 8K film with AI passthrough that emptied Quest 3's memory within two screenshots, the system killed the
 * programs around the player and then the player (log TUEJR9JP, reproduced 2026-12-28). The software decoder holds
 * one picture for a key frame, and the film's reference pictures for an exact one. */
internal object StillDecoder {
    const val SYSTEM = "system"
    const val SOFTWARE = "software"
    const val SOFTWARE_KEYFRAME = "software_keyframe"
    private const val DEEP_PICTURE = 3L // bytes a pixel of a 10-bit picture; the depth is not known here
    private const val SYSTEM_PICTURES = 20L
    private const val REFERENCE_PICTURES = 8L
    private const val BITMAP = 4L // bytes a pixel of the picture handed to the JPEG encoder
    private const val MARGIN = 512L * 1024 * 1024 // for the film itself, and the system's own low-memory killing

    fun choose(pixels: Long, exact: Boolean, available: Long): String = when {
        pixels <= 0 || available <= 0 || available >= pixels * (DEEP_PICTURE * SYSTEM_PICTURES + BITMAP) + MARGIN -> SYSTEM
        exact && available >= pixels * (DEEP_PICTURE * REFERENCE_PICTURES + BITMAP) + MARGIN / 2 -> SOFTWARE
        else -> SOFTWARE_KEYFRAME
    }

    /** What the still's sides are divided by: 2 where even one decoded picture and its full-size bitmap would leave
     * the player short (a 10-bit 8K film with matting at 512 leaves Quest 3 some 500 MB). */
    fun divide(pixels: Long, choice: String, available: Long): Int =
        if (choice == SOFTWARE_KEYFRAME && available < pixels * (DEEP_PICTURE + BITMAP) + MARGIN) 2 else 1

    fun available(context: Context): Long = runCatching {
        val memory = ActivityManager.MemoryInfo()
        (context.getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager).getMemoryInfo(memory)
        memory.availMem
    }.getOrDefault(0L)
}

/** One independent source lease per request; no access to the decoder or headset eye buffers. */
internal class OriginalCapture(private val context: () -> Context?, private val resolve: (String) -> String,
                               private val release: (String) -> Unit,
                               private val sidecars: (String, String) -> List<SidecarAudio.Track>,
                               owner: (Int)->Long,flushAudio: (Int)->Unit,
                               private val retainPip: (Int)->File?, private val releasePip: (Int)->Unit,
                               private val retainClip: (String) -> String?) {
    private val screenshots = Executors.newSingleThreadExecutor { Thread(it, "OriginalScreenshot") }
    private val clips = Executors.newSingleThreadExecutor { Thread(it, "OriginalClip") }
    private val pictureBusy = AtomicBoolean()
    private val clipBusy = AtomicBoolean()
    private val next = AtomicInteger()
    private val results = CaptureOutcomes()
    private val active = ConcurrentHashMap<Int, String>()
    private val exports = ConcurrentHashMap<Int, ClipExportTask>()
    private val encoding = ConcurrentHashMap<Int, Int>() // percent of a loop whose one eye is encoded anew
    @Volatile private var closed = false
    private val live=LiveClipCapture(context,owner,flushAudio,retainPip,releasePip){id,json->results[id]=json}
    fun supported() = !closed && OriginalClipNative.supported() && LiveCaptureNative.available()
    fun clock(id: Int,position: Long,playing: Boolean)=live.clock(id,position,playing)
    fun pip(id: Int,position: Long,recipe: String)=live.pip(id,position,recipe)
    fun stop(id: Int,end: Long)=live.stop(id,end)
    fun cancel(id: Int): Boolean = exports[id]?.cancel { OriginalClipNative.cancel(id) } ?: live.cancel(id)
    fun status(id: Int): String {
        val result = results[id] ?: return "{}"
        val state = JSONObject(result)
        if (state.optString("state") == "saving" && state.optBoolean("range_clip"))
            state.put("publishing", exports[id]?.publishing == true).put("progress", encoding[id].let { encoded ->
                val copied = OriginalClipNative.progress(id).coerceIn(0, 99)
                if (encoded == null) copied else if (encoded == 0) copied * COPY_SHARE / 100 else COPY_SHARE + encoded * (99 - COPY_SHARE) / 100
            })
        else if (state.optString("state") in listOf("preparing", "recording", "saving")) {
            val progress=live.progress(id)
            if(progress>=0)state.put("state","saving").put("progress",progress).put("publishing",live.publishing(id))
        }
        return state.toString()
    }
    fun names(json: String): String = CaptureName.examples(json)
    fun uses(uri: String) = active.values.any { it == uri || it.startsWith(uri.trimEnd('/') + "/") }
    fun request(json: String): Int {
        val request = runCatching { JSONObject(json) }.getOrNull() ?: return 0
        val liveMovie=request.optString("kind")=="live_clip"
        val movie = liveMovie || request.optString("kind") == "clip"
        val busy = if (movie) clipBusy else pictureBusy
        val source = request.optString("uri")
        if (!supported() || source.isEmpty() || !busy.compareAndSet(false, true)) return 0
        val id = next.incrementAndGet()
        if(liveMovie) {
            active[id]=source;results[id]="{\"state\":\"preparing\",\"kind\":\"clip\"}"
            live.prepare(id,request)
            clips.execute {try{live.run(id)}finally{active.remove(id);clipBusy.set(false);results.settle(id)}}
            return id
        }
        OriginalClipNative.prepare(id)
        val task = if (movie) ClipExportTask().also { exports[id] = it } else null
        // Pin displayed previews before returning to Godot: closing/replacing a window cannot
        // delete the files under an accepted screenshot. This performs no image/source I/O.
        var composition: PipScreenshot? = null
        var invalidComposition = false
        if (!movie && request.has("pip") && request.optJSONObject("mode")?.optInt("geometry", -1) != 0) {
            try { composition = PipScreenshot(request.getJSONObject("pip"), retainPip, releasePip) }
            catch (_: Exception) { invalidComposition = true }
        }
        active[id] = source
        results[id] = JSONObject().put("state", "saving").put("kind", if (movie) "clip" else "screenshot")
            .put("range_clip", movie).put("progress", if (movie) 0 else -1).toString()
        val requestedAt = SystemClock.elapsedRealtime()
        (if (movie) clips else screenshots).execute {
            val startedAt = SystemClock.elapsedRealtime()
            val timings = JSONObject().put("queue_ms", startedAt - requestedAt)
            var lease = ""
            var descriptor: ParcelFileDescriptor? = null
            var pending: Uri? = null
            var app: Context? = null
            var temporary: File? = null
            var extraFiles = emptyList<SidecarAudio.Track>()
            var terminal: String? = null
            try {
                // A requested still is a short foreground operation. Background scheduling can
                // stretch its decoder/encoder work several seconds during 8K playback.
                android.os.Process.setThreadPriority(if (movie) android.os.Process.THREAD_PRIORITY_BACKGROUND
                    else android.os.Process.THREAD_PRIORITY_DEFAULT)
                check(!closed)
                task?.checkActive()
                check(!invalidComposition) { "Picture in picture capture unavailable" }
                app = context() ?: error("Capture unavailable")
                val mode = CaptureFormat.clean(request.getJSONObject("mode"), allowFlat = true)
                val directory = (if (movie) Environment.DIRECTORY_MOVIES else Environment.DIRECTORY_PICTURES) + "/Thru3D"
                val collection = if (movie) MediaStore.Video.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
                    else MediaStore.Images.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
                val film = request.optString("source_name")
                val namedRange = movie && film.isNotBlank()
                val view = CaptureView.parse(request, mode)
                val from = if (movie) request.getLong("start_us") else request.optLong("position_us")
                val until = if (movie) request.getLong("end_us") else null
                require(until == null || from >= 0 && until > from) { "Invalid loop range" }
                val now = Date()
                // The same range again is the same clip: known by the usual name, and by a record where the viewer's own
                // rule makes the names. Anything else is one more file.
                val rule = if (namedRange) CaptureRule.parse(request.optJSONObject("name_rule")) else null
                val byName = namedRange && rule == null
                val saved = SavedClips(File(app.filesDir, "saved_clips.json"))
                fun named(kept: CaptureView?): String {
                    val name = CaptureName.base(if (movie) "clip" else "screenshot", request, mode, kept, from, until, now)
                    return if (byName) name else CaptureName.free(name) { each ->
                        (if (movie) ClipExportName.CONTAINERS.keys else listOf("jpg")).any { CaptureName.taken(app!!.contentResolver, collection, directory, "$each.$it") }
                    }
                }
                fun record(kept: CaptureView?) = SavedClips.key(film, request.optString("title"), from, until!!, kept?.suffix.orEmpty(), rule!!)
                // A clip of a film that keeps its eyes apart is always whole.
                var cut = if (movie && view?.cut == null) null else view
                var base = named(cut)
                // Until 2027-01-01 every loop was Matroska and began up to some seconds before its A. Such a file is this
                // clip only where Matroska is again all the film allows, which is known once the copy is made.
                fun existing(matroska: Boolean = false): ClipExportName.Existing? = when {
                    byName -> existingClip(app!!, directory, base)
                    rule != null -> saved.find(record(cut))?.let { savedClip(app!!, it) }
                    else -> null
                }?.takeIf { matroska || !it.name.endsWith(".mkv", ignoreCase = true) }
                fun alreadySaved(bothEyes: Boolean, matroska: Boolean = false): Boolean {
                    val found = existing(matroska) ?: return false
                    task!!.commit {
                        terminal = JSONObject().put("state", "exists").put("kind", "clip").put("progress", 100).put("both_eyes", bothEyes)
                            .put("directory", found.directory.ifEmpty { directory }).put("name", found.name).put("uri", found.uri).toString()
                    }
                    return true
                }
                if (namedRange && alreadySaved(view != null && view.cut == null)) return@execute
                require(StatFs(app.filesDir.path).availableBytes > 64L * 1024 * 1024) { "Not enough storage" }
                // Both paths own a lease that outlives the current playback session.
                val shared = if (movie) retainClip(source) else null
                val resolved = shared ?: resolve(source)
                if (resolved.startsWith("http://127.0.0.1:")) lease = resolved
                if (movie) android.util.Log.i("OriginalClip", "shared_115=${shared != null}")
                task?.checkActive()
                val uri = Uri.parse(resolved)
                val path = when (uri.scheme) {
                    "file" -> uri.path ?: error("Capture source unavailable")
                    "content" -> {
                        descriptor = app.contentResolver.openFileDescriptor(uri, "r") ?: error("Capture source unavailable")
                        "/proc/self/fd/${descriptor!!.fd}"
                    }
                    "http", "https" -> resolved
                    else -> error("This source cannot export clips")
                }
                var extraAudio = ""
                if (movie && request.optString("audio_title").isNotEmpty()) {
                    extraFiles = sidecars(source, resolved)
                    val selected = extraFiles.filter { it.title == request.getString("audio_title") }.singleOrNull()
                        ?: error("Audio track unavailable for export")
                    val location = selected.location
                    extraAudio = when {
                        location.startsWith("fd://") -> "/proc/self/fd/" + location.removePrefix("fd://")
                        location.startsWith("file://") -> Uri.parse(location).path ?: error("Audio track unavailable for export")
                        else -> location
                    }
                }
                timings.put("resolve_ms", SystemClock.elapsedRealtime() - startedAt)
                task?.checkActive()
                val values = ContentValues().apply {
                    put(MediaStore.MediaColumns.DISPLAY_NAME, "$base.${if (movie) "mp4" else "jpg"}")
                    put(MediaStore.MediaColumns.MIME_TYPE, if (movie) "video/mp4" else "image/jpeg")
                    put(MediaStore.MediaColumns.RELATIVE_PATH, directory)
                    put(MediaStore.MediaColumns.IS_PENDING, 1)
                }
                val resolver = app.contentResolver
                pending = resolver.insert(collection, values) ?: error("Capture save failed")
                if (byName) assertClipName(app, pending, "$base.mp4")
                val report = if (movie) {
                    resolver.openFileDescriptor(pending, "rw")!!.use { output ->
                        check(!closed)
                        val stopped = { closed || task!!.cancelled }
                        fun copy(target: ParcelFileDescriptor, kept: JSONObject, eye: IntArray?, mp4: Boolean = true): JSONObject {
                            Os.ftruncate(target.fileDescriptor, 0)
                            return JSONObject(OriginalClipNative.exportToFd(id, path, target.fd, request.getLong("start_us"),
                                request.getLong("end_us"), request.optInt("audio_index", -1), extraAudio, MpvTlsTrust.prepare(app), kept.toString(), eye,
                                !request.optBoolean("unmarked"), mp4))
                        }
                        CaptureView.save(view, mode, { kept, eye ->
                            // Both eyes after all: under the name that says so, unless that clip is there already.
                            if (eye == null && cut != null) {
                                cut = null; base = named(null)
                                if (existing() != null) return@save JSONObject().put("state", "exists")
                            }
                            copy(output, kept, eye)
                        }, {
                            val local = File.createTempFile("clip-source-", ".mkv", app.cacheDir)
                            val encoded = File(local.path + ".mp4")
                            encoding[id] = 0
                            try {
                                val original = ParcelFileDescriptor.open(local, ParcelFileDescriptor.MODE_READ_WRITE).use { copy(it, mode, null, mp4 = false) } // the encoder knows no hidden pictures
                                task!!.checkActive()
                                check(original.optString("state") == "saved") { original.optString("error", "Clip export failed") }
                                val timeline = PipClipTimeline(0, { null }, {})
                                PipClipEncoder.encode(local, encoded, "/proc/self/fd/${output.fd}", 0, mode, timeline,
                                    original.getLong("end_us") - original.getLong("start_us"), BooleanSupplier(stopped), view) { encoding[id] = it.coerceIn(1, 100) }
                                    .put("start_us", original.getLong("start_us")).put("end_us", original.getLong("end_us")).put("lead_us", original.optLong("lead_us"))
                            } finally { local.delete(); encoded.delete() }
                        }, stopped)
                    }.also {
                        if (it.optString("state") == "exists" && alreadySaved(true)) return@execute
                        check(it.optString("state") == "saved") {
                            android.util.Log.w("OriginalClip", "stage=${it.optString("stage")} code=${it.optInt("code")}")
                            it.optString("error", "Clip export failed")
                        }
                        if (namedRange && it.optString("extension") == "mkv" && alreadySaved(it.optBoolean("both_eyes"), matroska = true)) return@execute
                    }
                } else {
                    val retriever = MediaMetadataRetriever()
                    var retrieverOpen = true
                    var bitmap: Bitmap? = null
                    try {
                        val setupAt = SystemClock.elapsedRealtime()
                        if (uri.scheme == "content") retriever.setDataSource(descriptor!!.fileDescriptor)
                        else if (uri.scheme in listOf("http", "https")) retriever.setDataSource(path, emptyMap())
                        else retriever.setDataSource(path)
                        check(!closed)
                        val params = MediaMetadataRetriever.BitmapParams().apply { preferredConfig = Bitmap.Config.ARGB_8888 }
                        val width = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH)?.toIntOrNull() ?: 0
                        val height = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT)?.toIntOrNull() ?: 0
                        check(width > 0 && height > 0 && width.toLong() * height <= 40L * 1024 * 1024) { "Full resolution capture unavailable" }
                        val position = request.getLong("position_us")
                        timings.put("source_setup_ms", SystemClock.elapsedRealtime() - setupAt)
                        val decodeAt = SystemClock.elapsedRealtime()
                        // Android 10 (QIYU) hands back an all-black bitmap for 10-bit HEVC instead of null
                        // (user, 2026-11-20): a uniform frame goes to the independent decoder too.
                        fun systemFrame(option: Int): Bitmap? = (if (Build.VERSION.SDK_INT >= 30)
                            retriever.getFrameAtTime(position, option, params) else retriever.getFrameAtTime(position, option))
                            ?.let { frame -> if (uniformFrame(frame)) { frame.recycle(); null } else frame }
                        // Playing: fast independent sync frame. User-paused: the displayed PTS first.
                        val exact = request.optBoolean("exact_frame", false)
                        var selection = if (exact) "closest_frame" else "keyframe"
                        val available = StillDecoder.available(app)
                        val choice = StillDecoder.choose(width.toLong() * height, exact, available)
                        val system = choice == StillDecoder.SYSTEM
                        val divide = StillDecoder.divide(width.toLong() * height, choice, available)
                        // Before the decoder opens: a player killed for memory leaves nothing after it.
                        android.util.Log.i("Thru3DCapture", "still ${width}x$height decoder=$choice divide=$divide exact=$exact memory_mb=${available shr 20}")
                        if (system) bitmap = systemFrame(if (exact) MediaMetadataRetriever.OPTION_CLOSEST else MediaMetadataRetriever.OPTION_CLOSEST_SYNC)
                        if (system && bitmap == null && exact && !closed) {
                            bitmap = systemFrame(MediaMetadataRetriever.OPTION_CLOSEST_SYNC)
                            selection = "keyframe"
                        }
                        val software = bitmap == null
                        if (software) {
                            // Without memory for more, or for a playing film: one key picture, as the system's would be.
                            val single = choice == StillDecoder.SOFTWARE_KEYFRAME || !system && !exact
                            selection = if (single) "keyframe" else "closest_frame"
                            val rotation = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_ROTATION)?.toIntOrNull() ?: 0
                            // Release the system decoder before allocating the independent fallback.
                            retriever.release()
                            retrieverOpen = false
                            check(!closed)
                            bitmap = OriginalClipNative.frame(id, path, position, MpvTlsTrust.prepare(app), single, divide)
                                ?: error("Could not capture source frame")
                            if (rotation % 360 != 0) {
                                val original = bitmap
                                bitmap = Bitmap.createBitmap(original, 0, 0, original.width, original.height,
                                    Matrix().apply { postRotate(rotation.toFloat()) }, false)
                                if (bitmap !== original) original.recycle()
                            }
                        }
                        val captured = bitmap ?: error("Could not capture source frame")
                        check(captured.width.toLong() * captured.height == (width / divide).toLong() * (height / divide)) { "Full resolution capture unavailable" }
                        timings.put("frame_ms", SystemClock.elapsedRealtime() - decodeAt)
                        val encodeAt = SystemClock.elapsedRealtime()
                        if (view != null) {
                            check(PipScreenshotNative.available()) { "Capture save failed" }
                            bitmap = view.picture(captured, composition, BooleanSupplier { closed })
                            captured.recycle()
                            timings.put("view_ms", SystemClock.elapsedRealtime() - encodeAt)
                        } else if (composition?.hasWindows() == true) {
                            temporary = File.createTempFile("source-frame-", ".jpg", app.cacheDir)
                            composition!!.compose(captured, temporary!!, mode, java.util.function.BooleanSupplier { closed })
                            timings.put("compose_encode_ms", SystemClock.elapsedRealtime() - encodeAt)
                        }
                        check(!closed)
                        val picture = checkNotNull(bitmap)
                        val bytes = resolver.openOutputStream(pending, "w")!!.buffered(65536).use { output ->
                            CaptureFormat.jpeg(output, view?.mode ?: mode) { encoded ->
                                val composed = temporary
                                if (composed != null) composed.inputStream().use { it.copyTo(encoded, 65536) }
                                else check(picture.compress(Bitmap.CompressFormat.JPEG, 100, encoded))
                            }
                        }
                        timings.put("encode_write_ms", SystemClock.elapsedRealtime() - encodeAt)
                        check(!closed)
                        JSONObject().put("state", "saved").put("extension", "jpg").put("width", picture.width).put("height", picture.height)
                            .put("other_eye", view?.otherEye == true)
                            .put("bytes", bytes).put("jpeg_quality", 100).put("timings_ms", timings)
                            .put("frame_decoder", if (software) "ffmpeg" else "android").put("frame_selection", selection)
                            .put("memory_mb", available shr 20)
                    } finally { bitmap?.recycle(); if (retrieverOpen) runCatching { retriever.release() } }
                }
                check(!closed)
                task?.checkActive()
                val extension = report.getString("extension")
                val publishAt = SystemClock.elapsedRealtime()
                val outputUri = checkNotNull(pending)
                val publish = {
                    check(!closed)
                    val made = ContentValues().apply {
                        put(MediaStore.MediaColumns.DISPLAY_NAME, "$base.$extension")
                        put(MediaStore.MediaColumns.MIME_TYPE, if (!movie) {
                            if (extension == "jpg") "image/jpeg" else "image/png"
                        } else ClipExportName.CONTAINERS.getValue(extension))
                        put(MediaStore.MediaColumns.IS_PENDING, 0)
                    }
                    check(ClipPublication.await({ resolver.update(outputUri, made, null, null) == 1 },
                        { ClipPublication.isPublic(resolver, outputUri) })) { "Capture save failed" }
                    if (byName) assertClipName(app, outputUri, "$base.$extension")
                    // The clip is saved whatever becomes of the note.
                    if (rule != null) runCatching { saved.add(record(cut), outputUri.toString()) }
                    timings.put("publish_ms", SystemClock.elapsedRealtime() - publishAt)
                        .put("total_ms", SystemClock.elapsedRealtime() - requestedAt)
                    if (movie) android.util.Log.i("OriginalClip", "publish_ms=${timings.optLong("publish_ms")} total_ms=${timings.optLong("total_ms")} hidden_us=${report.optLong("hidden_us")}")
                    if (BuildConfig.DEBUG && !movie) {
                        val diagnostic = JSONObject()
                        for (key in listOf("width", "height", "bytes", "jpeg_quality", "frame_decoder", "frame_selection", "memory_mb", "timings_ms"))
                            diagnostic.put(key, report.get(key))
                        android.util.Log.i("Thru3DCapture", diagnostic.toString())
                    }
                    // Both URI and local file browsing can reopen the published result.
                    report.put("uri", outputUri.toString()).put("directory", directory)
                        .put("name", CaptureName.published(resolver, outputUri) ?: "$base.$extension")
                        .put("kind", if (movie) "clip" else "screenshot").put("progress", 100)
                    terminal = report.toString(); pending = null
                }
                if (task != null) task.commit(publish) else publish()
            } catch (failure: Throwable) {
                if (PlaybackPrivacy.diagnostics && task?.cancelled != true) android.util.Log.w("Thru3DCapture", CaptureSaveFailure.trace(failure,
                    JSONObject().put("kind", if (movie) "clip" else "screenshot").put("entry", pending != null)
                        .put("error", failure.message?.takeIf { it in errors } ?: "other").put("exception", failure.javaClass.simpleName)).toString())
                terminal = JSONObject().put("state", "error").put("kind", if (movie) "clip" else "screenshot")
                    .put("error", when (failure) {
                        is OutOfMemoryError -> "Full resolution capture unavailable"
                        else -> failure.message?.takeIf { it in errors } ?: "Capture save failed"
                    }).toString()
            } finally {
                OriginalClipNative.forget(id)
                val cleanupFailed = pending?.let { row -> app?.let { !ClipPublication.discard(it.contentResolver, row) } } ?: false
                temporary?.delete()
                val cancelled = task?.finish() == true
                exports.remove(id); encoding.remove(id)
                busy.set(false)
                results[id] = if (cleanupFailed) JSONObject().put("state", "error").put("error", "Capture save failed").toString()
                    else if (cancelled) JSONObject().put("state", "cancelled").put("kind", "clip").toString()
                    else terminal ?: JSONObject().put("state", "error").put("error", "Capture save failed").toString()
                // A network source can take long to close. The outcome is known and the next export may start; only the
                // source itself stays marked as in use until it is let go.
                ClipPublication.later {
                    runCatching { descriptor?.close() }
                    runCatching { composition?.close() }
                    if (lease.isNotEmpty()) runCatching { release(lease) }
                    extraFiles.forEach { track ->
                        runCatching { track.descriptor?.close() }
                        if (track.location.startsWith("http://127.0.0.1:")) runCatching { release(track.location) }
                    }
                    active.remove(id)
                }
                results.settle(id)
            }
        }
        return id
    }
    fun close() {
        closed = true
        live.close()
        active.keys.forEach { OriginalClipNative.cancel(it) }
        screenshots.shutdown(); clips.shutdown()
    }
    private fun existingClip(app: Context, directory: String, base: String): ClipExportName.Existing? {
        val collection = MediaStore.Video.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
        return ClipExportName.existing(File(Environment.getExternalStorageDirectory(), directory), base) { name ->
            app.contentResolver.query(collection, arrayOf(MediaStore.MediaColumns._ID, MediaStore.MediaColumns.IS_PENDING,
                MediaStore.MediaColumns.SIZE), "${MediaStore.MediaColumns.DISPLAY_NAME}=? AND ${MediaStore.MediaColumns.RELATIVE_PATH} IN (?,?)",
                arrayOf(name, directory, "$directory/"), null)?.use { cursor ->
                var found: ClipExportName.Existing? = null
                while (cursor.moveToNext()) {
                    check(cursor.getInt(1) == 0) { "Capture is busy" }
                    if (cursor.getLong(2) > 0) found = ClipExportName.Existing(name, ContentUris.withAppendedId(collection, cursor.getLong(0)).toString())
                }
                found
            }
        }
    }
    /** The file behind an address kept from before, wherever and by whatever name it is now; null once it is gone. */
    private fun savedClip(app: Context, address: String): ClipExportName.Existing? = runCatching {
        val uri = Uri.parse(address)
        val readable = app.contentResolver.openFileDescriptor(uri, "r")?.use { it.statSize > 0 } ?: false
        if (!readable) null else app.contentResolver.query(uri, arrayOf(MediaStore.MediaColumns.DISPLAY_NAME, MediaStore.MediaColumns.RELATIVE_PATH,
            MediaStore.MediaColumns.IS_PENDING), null, null, null)?.use {
            if (it.moveToFirst() && it.getInt(2) == 0) ClipExportName.Existing(it.getString(0), address, it.getString(1).orEmpty().trimEnd('/')) else null
        }
    }.getOrNull()
    private fun assertClipName(app: Context, uri: Uri, expected: String) {
        // Do not publish an automatically suffixed duplicate if another writer won a race.
        val exact = app.contentResolver.query(uri, arrayOf(MediaStore.MediaColumns.DISPLAY_NAME), null, null, null)?.use {
            it.moveToFirst() && it.getString(0) == expected
        } ?: false
        check(exact) { "Capture save failed" }
    }
    companion object {
        private val errors = setOf("Not enough storage", "This source cannot export clips", "Capture source unavailable", "Capture save failed",
            "Recording is empty", "Recording is too short", "Clip export failed", "Clip export cancelled", "Source interrupted during export",
            "Audio track unavailable for export", "Could not capture source frame", "Full resolution capture unavailable", "Lossless container unavailable",
            "Keyframe too far from recording start", "Clip timestamps unavailable", "Picture in picture capture unavailable", "Capture is busy", "Invalid loop range")

        /** A 32×32 grid of one color: a failed system decode, or a flat frame the fallback decodes as well. */
        private fun uniformFrame(frame: Bitmap): Boolean = uniformPixels(IntArray(GRID * GRID) { index ->
            frame.getPixel((index % GRID * 2 + 1) * frame.width / (GRID * 2), (index / GRID * 2 + 1) * frame.height / (GRID * 2))
        })
        internal fun uniformPixels(pixels: IntArray): Boolean = pixels.all { it == pixels[0] }
        private const val GRID = 32
        private const val COPY_SHARE = 20 // of the progress shown, when encoding follows the copy
    }
}
