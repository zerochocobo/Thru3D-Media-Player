package org.vrpassthroughplayer.plugin

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Matrix
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.roundToInt

/** 360 panorama 2D->3D (2026-12-05): the whole equirectangular picture through DA360 Small at 1036x518,
 * then an omnidirectional stereo pair made on the CPU (native/rvm/pano_stereo.h): parallax along each row,
 * fading towards the poles, wrapping round at the seam. docs/PANORAMA_2D3D_PROTOTYPE_20261205_CN.md.
 * Runs on the depth worker inside PhotoBridge.depth's job (its cancellation and events). */
internal object PanoramaDepth {
    const val WIDTH = 1036
    const val HEIGHT = 518
    // The complete SBS fallback fits the picture layer at 8192 x 2048.
    // PanoramaRegions adds original-resolution colour to the current view.
    private const val EYE_WIDTH = 4096
    /** [PhotoDepthStore] variant: the OpenCL and Vulkan graphs are one network, so either headset reuses it. */
    private const val STORE_VARIANT = "da360-1036x518-v1"

    /** A whole sphere: about 2:1. */
    fun shape(width: Int, height: Int): Boolean = width > 0 && height > 0 && width.toFloat() / height in 1.9f..2.1f

    fun orientationMatrix(orientation: Int) = Matrix().apply { when (orientation) {
        2 -> setScale(-1f, 1f); 3 -> setRotate(180f); 4 -> setScale(1f, -1f)
        5 -> { setRotate(90f); postScale(-1f, 1f) }; 6 -> setRotate(90f)
        7 -> { setRotate(90f); postScale(1f, -1f) }; 8 -> setRotate(270f)
    } }

    /** The upright picture scaled to [width] x [height], decoded at the smallest power-of-two that keeps it. */
    private fun decode(source: File, width: Int, height: Int, check: () -> Unit): Bitmap {
        val bounds = PhotoBitmap.bounds(source)
        require(bounds.outWidth > 0 && bounds.outHeight > 0) { "PHOTO_DECODE_FAILED" }
        var sample = 1
        while (bounds.outWidth / (sample * 2) >= width && bounds.outHeight / (sample * 2) >= height) sample *= 2
        val original = PhotoBitmap.decode(source, BitmapFactory.Options().apply { inSampleSize = sample; inPreferredConfig = Bitmap.Config.ARGB_8888 }, check)
            ?: error("PHOTO_DECODE_FAILED")
        var upright = original
        var result: Bitmap? = null
        try {
            // Both calls hand back their input when nothing changes (no rotation; already the asked size).
            upright = Bitmap.createBitmap(original, 0, 0, original.width, original.height, orientationMatrix(PhotoBitmap.orientation(source)), true)
            require(shape(upright.width, upright.height)) { "PANORAMA_SHAPE" }
            result = Bitmap.createScaledBitmap(upright, width, height, true)
            return result
        } finally {
            if (upright !== original && upright !== result) upright.recycle()
            if (original !== result) original.recycle()
        }
    }

    private class Colour(val key: String, val rgba: ByteBuffer, val width: Int, val height: Int, val originalWidth: Int, val originalHeight: Int)
    private var colour: Colour? = null
    /** Strength changes warp the kept colour again without decoding the file (an 8K picture: ~0.5 s). */
    @Synchronized fun releaseColour() { colour = null }

    @Synchronized private fun colourOf(source: File, check: () -> Unit): Colour {
        val bounds = PhotoBitmap.bounds(source)
        val width = minOf(EYE_WIDTH, maxOf(bounds.outWidth, bounds.outHeight)) and 1.inv()
        val height = width / 2
        val key = "${source.path}|${source.length()}|${source.lastModified()}|$width"
        colour?.takeIf { it.key == key }?.let { return it }
        colour = null // never hold two at once
        val bitmap = decode(source, width, height, check)
        try {
            val rgba = ByteBuffer.allocateDirect(width * height * 4).order(ByteOrder.LITTLE_ENDIAN)
            bitmap.copyPixelsToBuffer(rgba)
            rgba.rewind()
            return Colour(key, rgba, width, height, maxOf(bounds.outWidth, bounds.outHeight), minOf(bounds.outWidth, bounds.outHeight)).also { colour = it }
        } finally { bitmap.recycle() }
    }

    private fun modelInput(source: File, check: () -> Unit): ByteBuffer {
        val bitmap = decode(source, WIDTH, HEIGHT, check)
        try {
            val pixels = IntArray(WIDTH * HEIGHT)
            bitmap.getPixels(pixels, 0, WIDTH, 0, 0, WIDTH, HEIGHT)
            val rgb = ByteBuffer.allocateDirect(WIDTH * HEIGHT * 12).order(ByteOrder.LITTLE_ENDIAN)
            for (shift in listOf(16, 8, 0)) for (pixel in pixels) rgb.putFloat(((pixel shr shift) and 255) / 255f)
            rgb.rewind()
            return rgb
        } finally { bitmap.recycle() }
    }

    /** The photo-depth payload Godot reads (photo_display._read_depth), with "panorama": true.
     * [store]: depth maps kept between openings, as photos' (null when the privacy setting keeps none). */
    fun prepare(context: Context, source: File, strength: Float, eyes: Int, store: PhotoDepthStore?, check: () -> Unit, stage: (String) -> Unit): JSONObject {
        val started = System.nanoTime()
        val directory = source.parentFile ?: error("PHOTO_UNAVAILABLE")
        val near = ByteBuffer.allocateDirect(WIDTH * HEIGHT * 4).order(ByteOrder.LITTLE_ENDIAN)
        val depthFile = File(directory, "pano-depth.bin")
        val result = JSONObject().put("state", "ready").put("panorama", true)
        val local = depthFile.length() == near.capacity().toLong()
        // Hashing the file (an 8K picture: ~0.1 s) only when this opening has no map yet.
        val key = if (local || store == null) null else runCatching { store.key(source, STORE_VARIANT) }.getOrNull()
        val kept = if (key != null) store?.get(key, WIDTH, HEIGHT) else null
        if (local) {
            near.put(depthFile.readBytes()); near.rewind()
            result.put("depth_cached", true)
        } else if (kept != null) {
            near.put(kept.near); near.rewind()
            depthFile.writeBytes(ByteArray(near.capacity()).also { near.get(it); near.rewind() })
            result.put("depth_cached", true).put("depth_kept", true)
        } else {
            stage("input")
            val inputStarted = System.nanoTime()
            val rgb = modelInput(source, check)
            result.put("input_ms", (System.nanoTime() - inputStarted) / 1_000_000.0)
            check()
            stage("inference")
            val inference = PhotoDepthRuntime.runPanorama(context, check) { handle -> JSONObject(DepthNative.processPanorama(handle, rgb, near)) }
            require(inference.optString("state") == "ready")
            result.put("depth_ms", inference.optDouble("depth_ms")).put("depth_cached", false)
            check()
            near.rewind(); val bytes = ByteArray(near.remaining()); near.get(bytes); near.rewind()
            depthFile.writeBytes(bytes)
            if (key != null) store?.put(key, near, WIDTH, HEIGHT, floatArrayOf(0f, 0f, 1f, 1f))
            near.rewind()
        }
        check()
        stage("stereo")
        val stereoStarted = System.nanoTime()
        val picture = colourOf(source, check)
        check()
        val w = picture.width; val h = picture.height
        val target = File(directory, "pano-stereo-${(strength * 100).roundToInt()}${if (eyes == 0) "" else "-e$eyes"}-${w * 2}x$h.rgba")
        var micros = 0L
        if (target.length() != w.toLong() * h * 8) {
            val pair = ByteBuffer.allocateDirect(w * h * 8).order(ByteOrder.LITTLE_ENDIAN)
            micros = DepthNative.panoStereo(picture.rgba.duplicate(), w, h, near, WIDTH, HEIGHT, strength, eyes, pair)
            require(micros > 0)
            check()
            val temporary = File(directory, "pano-stereo.tmp")
            try {
                java.io.FileOutputStream(temporary).channel.use { channel -> pair.rewind(); while (pair.hasRemaining()) channel.write(pair) }
                require(temporary.renameTo(target))
            } finally { temporary.delete() }
            // One pair per picture: another strength makes the old one useless.
            directory.listFiles()?.filter { it.name.startsWith("pano-stereo-") && it != target }?.forEach { it.delete() }
        }
        if (picture.originalWidth > EYE_WIDTH) {
            val original = File(directory, "regions.t3di").takeIf { it.isFile } ?: source
            result.put("detail_source", original.path).put("detail_width", picture.originalWidth).put("detail_height", picture.originalHeight)
        }
        return result.put("path", depthFile.path).put("width", WIDTH).put("height", HEIGHT).put("rect", JSONArray(listOf(0.0, 0.0, 1.0, 1.0)))
            .put("depth_model", "panorama").put("stereo_path", target.path).put("stereo_width", w * 2).put("stereo_height", h)
            .put("stereo_strength", strength.toDouble()).put("stereo_strategy", "panorama_ods").put("stereo_rotation", 0).put("stereo_eyes", eyes)
            .put("stereo_render_us", micros).put("stereo_total_ms", (System.nanoTime() - stereoStarted) / 1_000_000.0)
            .put("total_ms", (System.nanoTime() - started) / 1_000_000.0)
    }
}
