package org.vrpassthroughplayer.plugin

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import org.json.JSONObject
import java.io.File
import java.util.function.BooleanSupplier

internal object PipScreenshotNative {
    private val loaded = try { System.loadLibrary("quest_mpv"); version() == 3 } catch (_: UnsatisfiedLinkError) { false }
    @JvmStatic private external fun version(): Int
    fun available() = loaded
    @JvmStatic external fun compose(source: Bitmap, images: Array<Bitmap>, output: String, mode: IntArray,
                                    windows: FloatArray, cancelled: BooleanSupplier): Boolean
    @JvmStatic external fun region(source: Bitmap, images: Array<Bitmap>, target: Bitmap, mode: IntArray,
                                   windows: FloatArray, region: IntArray, cancelled: BooleanSupplier): Boolean
    @JvmStatic external fun look(source: Bitmap, target: Bitmap, mode: IntArray, region: IntArray, view: FloatArray,
                                 cancelled: BooleanSupplier): Boolean
}

/** Small immutable recipe and pinned preview files. No GPU access or second video/PiP source reader. */
internal class PipScreenshot(pip: JSONObject, retain: (Int) -> File?, private val release: (Int) -> Unit) : AutoCloseable {
    private val leases = mutableListOf<Pair<Int, File>>()
    private val parameters = mutableListOf<Float>()
    init {
        try {
            require(pip.getInt("version") == 1)
            val windows = pip.getJSONArray("windows")
            require(windows.length() in 0..3)
            for (i in 0 until windows.length()) {
                val window = windows.getJSONObject(i)
                fun values(key: String, count: Int) {
                    val array = window.getJSONArray(key)
                    require(array.length() == count)
                    for (j in 0 until count) {
                        val value = array.getDouble(j).toFloat()
                        require(value.isFinite() && kotlin.math.abs(value) < 1e8f)
                        parameters.add(value)
                    }
                }
                values("axes", 9); values("anchor", 3); values("left", 3); values("right", 3)
                values("size", 2); values("feather", 2); values("crop", 9); values("tangent", 2)
                val eye = window.getInt("source_eye"); require(eye in 0..1); parameters.add(eye.toFloat())
                val image = window.getJSONObject("image")
                // Optional for older, uncropped layouts. Both exports sample the oriented preview.
                val rect = if (image.has("rect")) {
                    val array = image.getJSONArray("rect")
                    require(array.length() == 4)
                    List(4) { array.getDouble(it).toFloat() }.also { (x, y, w, h) ->
                        // A side of at least a fifth, halved again for one eye of a stereo picture.
                        require(x >= 0f && y >= 0f && w >= .0999f && h >= .0999f &&
                            x + w <= 1.000001f && y + h <= 1.000001f)
                    }
                } else listOf(0f, 0f, 1f, 1f)
                if (image.length() > 0) {
                    val id = image.getInt("id"); require(id > 0)
                    val orientation = image.getInt("orientation"); require(orientation in 1..8)
                    val file = retain(id) ?: error("Picture in picture capture unavailable")
                    parameters.add(leases.size.toFloat()); parameters.add(orientation.toFloat())
                    leases.add(id to file)
                } else { parameters.add(-1f); parameters.add(1f) }
                parameters.addAll(rect)
            }
        } catch (error: Throwable) { close(); throw error }
    }
    fun hasWindows() = parameters.isNotEmpty()
    fun packed() = parameters.toFloatArray()
    fun previews() = leases.toList()
    fun compose(source: Bitmap, target: File, mode: JSONObject, cancelled: BooleanSupplier) = withPreviews(cancelled) { images ->
        PipScreenshotNative.compose(source, images, target.path, flags(mode), packed(), cancelled)
    }
    /** One part of the composed picture, for a still that keeps only that; null when no window is open. */
    fun region(source: Bitmap, region: IntArray, mode: JSONObject, cancelled: BooleanSupplier): Bitmap? {
        if (!hasWindows()) return null
        val target = Bitmap.createBitmap(region[2], region[3], Bitmap.Config.ARGB_8888)
        try {
            withPreviews(cancelled) { images -> PipScreenshotNative.region(source, images, target, flags(mode), packed(), region, cancelled) }
            return target
        } catch (failure: Throwable) { target.recycle(); throw failure }
    }
    private fun withPreviews(cancelled: BooleanSupplier, compose: (Array<Bitmap>) -> Boolean) {
        check(PipScreenshotNative.available()) { "Picture in picture capture unavailable" }
        val images = mutableListOf<Bitmap>()
        try {
            for ((_, file) in leases) {
                check(!cancelled.asBoolean)
                val options = PhotoBitmap.bounds(file)
                require(options.outWidth in 1..2048 && options.outHeight in 1..2048)
                images.add(PhotoBitmap.decode(file, BitmapFactory.Options().apply {
                    inPreferredConfig = Bitmap.Config.ARGB_8888; inScaled = false
                }) ?: error("Picture in picture capture unavailable"))
            }
            check(!cancelled.asBoolean && compose(images.toTypedArray())) { "Picture in picture capture unavailable" }
        } finally { images.forEach { it.recycle() } }
    }
    override fun close() {
        val held=leases.toList(); leases.clear()
        held.forEach { runCatching { release(it.first) } }
    }
    companion object {
        fun flags(mode: JSONObject) = intArrayOf(mode.getInt("geometry"), if (mode.optBoolean("stereo_sbs")) 1 else 0,
            if (mode.optBoolean("top_bottom")) 1 else 0, if (mode.optBoolean("stereo_half")) 1 else 0,
            if (mode.optBoolean("swap_eyes")) 1 else 0, mode.getInt("fisheye_fov"))
    }
}
