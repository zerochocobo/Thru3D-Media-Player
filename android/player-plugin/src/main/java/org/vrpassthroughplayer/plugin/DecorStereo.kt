package org.vrpassthroughplayer.plugin

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import org.json.JSONObject
import java.io.Closeable
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.ExecutionException
import java.util.concurrent.Executors
import java.util.concurrent.FutureTask
import java.util.concurrent.TimeUnit

/** Only the completed SBS rows live here. No PhotoSource lease: it owns its input's
 * whole directory, whereas every original in scene_props/sources must survive. */
internal class DecorStereoStore(cache: File, private val limit: Long = 256L * 1024 * 1024) {
    private val root = File(cache, NAME)

    class Picture(val key: String, val edge: Int, val strength: Float, width: Int, height: Int, val eyes: Int = 0) {
        init {
            require(valid(key, edge, strength) && width > 0 && height > 0)
        }
        private val longest = maxOf(width, height)
        private fun fit(length: Int) = if (longest <= edge) length else maxOf(1, (length.toLong() * edge / longest).toInt())
        val w = fit(width)
        val h = fit(height)
        val sample = Integer.highestOneBit(maxOf(1, longest / edge))
        val bytes = w * h * 8
        val file = "$key-v1-$edge-${strength.toBits()}${if (eyes == 0) "" else "-e$eyes"}-${w*2}x$h.rgba"

        fun ready(path: File): String = JSONObject().put("path", path.path).put("width", 2*w).put("height", h).toString()
    }

    fun find(picture: Picture): File? {
        val target = File(root, picture.file)
        if (!target.isFile || target.length() != picture.bytes.toLong()) return null
        target.setLastModified(System.currentTimeMillis())
        return target
    }

    fun save(picture: Picture, pixels: ByteBuffer, checkCurrent: () -> Unit): File {
        require(pixels.remaining() == picture.bytes && picture.bytes <= limit)
        root.mkdirs()
        val target = File(root, picture.file)
        val part = File.createTempFile("pair-", ".tmp", root)
        try {
            part.outputStream().channel.use { channel -> while (pixels.hasRemaining()) channel.write(pixels) }
            checkCurrent()
            check(part.renameTo(target))
        } finally { part.delete() }
        // Only one writer. Discard unfinished writes left over from a previous process.
        val entries = root.listFiles().orEmpty()
        entries.filter { it.extension == "tmp" }.forEach { it.delete() }
        var used = target.length()
        for (other in entries.filter { it.extension == "rgba" && it != target }.sortedByDescending { it.lastModified() }) {
            used += other.length()
            if (used > limit) other.delete()
        }
        return target
    }

    fun forget(key: String) {
        if (KEY.matches(key)) root.listFiles()?.filter { it.name.startsWith("$key-") }?.forEach { it.delete() }
    }

    companion object {
        const val NAME = "decor-stereo"
        private val KEY = Regex("[0-9a-f]{32}")
        fun valid(key: String, edge: Int, strength: Float) =
            KEY.matches(key) && edge in 1..2048 && strength in 0.1f..2f

        fun source(files: File, path: String, key: String): File {
            val file = File(path).canonicalFile
            require(KEY.matches(key) && file.parentFile == File(files, "scene_props/sources").canonicalFile &&
                file.nameWithoutExtension == key && file.extension in setOf("jpg", "jpeg", "png", "webp") &&
                file.isFile && file.length() in 1..64L * 1024 * 1024)
            return file
        }
    }
}

/** Cache hits never queue behind video depth. On a miss, admit a single still
 * at a time on the shared photo worker and defer it while the player needs depth. */
internal class DecorStereo(private val context: () -> Context?, private val busy: () -> Boolean,
                           private val emit: (Int, String) -> Unit) : Closeable {
    private class Job(val token: Int, val path: String, val key: String, val edge: Int, val strength: Float, val eyes: Int = MpvVideoBridge.depthEyes)
    private val jobs = ConcurrentHashMap<Int, Job>()
    private val io = Executors.newSingleThreadScheduledExecutor { Thread(it, "DecorStereo") }
    private class Deferred : InterruptedException()

    @Synchronized fun request(token: Int, path: String, key: String, edge: Int, strength: Float): Boolean {
        if (io.isShutdown || token <= 0 || !DecorStereoStore.valid(key, edge, strength)) return false
        val job = Job(token, path, key, edge, strength)
        if (jobs.putIfAbsent(token, job) != null) return false
        io.execute { prepare(job) }
        return true
    }

    fun cancel(token: Int) { jobs.remove(token) }

    @Synchronized fun forget(key: String) {
        jobs.values.filter { it.key == key }.forEach { jobs.remove(it.token, it) }
        if (!io.isShutdown) io.execute { context()?.let { DecorStereoStore(it.cacheDir).forget(key) } }
    }

    @Synchronized override fun close() {
        jobs.clear()
        io.shutdown()
    }

    // A whole set of prints may be waiting for a film to pause. Poll the
    // playback state alone, without reopening the files on every tick.
    @Synchronized private fun defer(job: Job) {
        if (jobs[job.token] !== job) return
        io.schedule({
            if (jobs[job.token] === job) {
                if (busy()) defer(job) else prepare(job)
            }
        }, 750, TimeUnit.MILLISECONDS)
    }

    private fun prepare(job: Job) {
        fun current() { if (jobs[job.token] !== job) throw InterruptedException() }
        fun available() {
            current()
            if (busy()) throw Deferred()
        }
        val result = try {
            current()
            val app = context() ?: error("NO_CONTEXT")
            val source = DecorStereoStore.source(app.filesDir, job.path, job.key)
            val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            BitmapFactory.decodeFile(source.path, bounds)
            val picture = DecorStereoStore.Picture(job.key, job.edge, job.strength, bounds.outWidth, bounds.outHeight, job.eyes)
            val store = DecorStereoStore(app.cacheDir)
            val pair = store.find(picture) ?: run {
                available()
                val work = FutureTask {
                    synchronized(BackgroundResourceBudget.photoWorkLock) {
                        available()
                        val peak = BackgroundResourceBudget.photoPeak(picture.w, picture.h)
                        check(BackgroundResourceBudget.snapshot(app).admits(peak))
                        render(app, source, picture, ::available)
                    }
                }
                check(DepthWorker.handler.post(work))
                val pixels = try { work.get() } catch (failure: ExecutionException) { throw failure.cause ?: failure }
                current()
                store.save(picture, pixels, ::current)
            }
            picture.ready(pair)
        } catch (_: Deferred) {
            defer(job)
            return
        } catch (error: Throwable) {
            if (jobs[job.token] !== job) return
            android.util.Log.w("DecorStereo", "Still conversion failed (${error.javaClass.simpleName})")
            """{"error":"3D unavailable"}"""
        }
        if (jobs.remove(job.token, job)) emit(job.token, result)
    }

    private fun render(app: Context, source: File, picture: DecorStereoStore.Picture, available: () -> Unit): ByteBuffer {
        val model = PhotoDepthModel.FAST
        val w = picture.w
        val h = picture.h
        // Match the prop's Image.load_from_file: raw image axes, no EXIF rotation.
        // Both the model and the colour use the same sampled bitmap.
        val original = BitmapFactory.decodeFile(source.path, BitmapFactory.Options().apply {
            inSampleSize = picture.sample
            inPreferredConfig = Bitmap.Config.ARGB_8888
        }) ?: error("PHOTO_DECODE_FAILED")
        val rgba: ByteBuffer
        val input: PhotoDepthInput.Input
        try {
            val eye = Bitmap.createScaledBitmap(original, w, h, true)
            try {
                require(eye.config == Bitmap.Config.ARGB_8888 && eye.rowBytes == w*4)
                rgba = bytes(w*h*4)
                eye.copyPixelsToBuffer(rgba)
                rgba.rewind()
                val small = Bitmap.createScaledBitmap(eye, model.width, model.height, true)
                try { input = PhotoDepthInput.encodeInput(small, model.width, model.height) }
                finally { if (small !== eye) small.recycle() }
            } finally { if (eye !== original) eye.recycle() }
        } finally { original.recycle() }
        available()
        val raw = bytes(model.width * model.height * 4)
        PhotoDepthRuntime.run(app, model, available) { handle, _ ->
            available()
            val status = DepthNative.processPhoto(handle, input.rgb, raw, 0, 0, model.width, model.height)
            check(JSONObject(status).optString("state") == "ready")
        }
        available()
        raw.rewind()
        val near = PhotoDepthInput.resample(raw, model.width, model.height)
        val pair = bytes(picture.bytes)
        // No GPU token: Godot owns the final texture. Leave the album's layer slots alone.
        check(RenderBridgeNative.photoStereo(rgba, w, h, near, PhotoDepthInput.WIDTH, PhotoDepthInput.HEIGHT,
            floatArrayOf(0f, 0f, 1f, 1f), picture.strength, 0.35f, 0, false, 0, false, picture.eyes, pair, IntArray(0)) > 0)
        pair.rewind()
        return pair
    }

    private fun bytes(size: Int) = ByteBuffer.allocateDirect(size).order(ByteOrder.LITTLE_ENDIAN)
}
