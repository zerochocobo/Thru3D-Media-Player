package org.vrpassthroughplayer.plugin

import android.graphics.Bitmap
import android.graphics.Matrix
import android.graphics.Rect
import android.os.Handler
import android.os.HandlerThread
import android.view.PixelCopy
import android.view.Surface
import java.nio.ByteBuffer
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/**
 * Library pictures and lighting or crop samples from a video on the compositor layer. The decoder writes straight into the
 * layer's surface, so neither Godot nor MPV ever holds the frame. PixelCopy reads the surface's last
 * queued buffer once (one GPU draw into a small bitmap); nothing changes on the per-frame path.
 */
internal object LayerThumbnail {
    /** The copy is scaled to the crop's needs, at most this many pixels on its longer side. */
    private const val MAX_COPY = 2048
    private val handler by lazy { Handler(HandlerThread("LayerThumbnail").apply { start() }.looper) }
    /** Finished requests: RGBA8 rows of the requested size, or "failed:<reason>". */
    private val results = FrameCopyResults()
    /** Relight samples of a browser page, kept apart so their steady stream never evicts a video picture. */
    private val surfaceResults = FrameCopyResults()

    /** A full coded frame for a mode transition, never a library crop or a single-eye view. */
    fun snapshot(surface: Surface?, outWidth: Int, outHeight: Int): Int =
        request(surface, outWidth, outHeight, 0, floatArrayOf(0f, 0f, 1f, 1f), outWidth, outHeight, MAX_COPY)

    /** [width] x [height] is the displayed frame (after [rotation], clockwise); [crop] is (x, y, w, h)
     * of it in UV, row 0 on top. Returns a request id for [take], or 0 when nothing was requested. */
    fun request(surface: Surface?, width: Int, height: Int, rotation: Int, crop: FloatArray, outWidth: Int, outHeight: Int,
                maxOutput: Int = 1024, results: FrameCopyResults = this.results, background: Boolean = false): Int {
        if (surface == null || !surface.isValid || width <= 0 || height <= 0 || crop.size != 4 ||
            outWidth !in 1..maxOutput || outHeight !in 1..maxOutput || rotation % 90 != 0) return 0
        val turned = rotation % 180 != 0
        val bufferWidth = if (turned) height else width
        val bufferHeight = if (turned) width else height
        // Enough pixels for the crop to fill the output, never more than the source has.
        val scale = min(min(1.0, MAX_COPY.toDouble() / max(bufferWidth, bufferHeight)),
            max(outWidth / (crop[2] * width).toDouble(), outHeight / (crop[3] * height).toDouble()))
        val id = results.reserve()
        if (id == 0) return 0
        val copyWidth = max(1, (bufferWidth * scale).roundToInt())
        val copyHeight = max(1, (bufferHeight * scale).roundToInt())
        // PixelCopy may do GPU work before returning. The caller chooses how
        // to start it since library pictures and periodic samples can be the same size.
        if (background) {
            if (!handler.post {
                    if (results.state(id) == "pending")
                        startCopy(id, results, surface, copyWidth, copyHeight, rotation, crop, outWidth, outHeight)
                }) {
                results.cancel(id)
                return 0
            }
        } else startCopy(id, results, surface, copyWidth, copyHeight, rotation, crop, outWidth, outHeight)
        return id
    }

    /** Copy only the requested one-pixel lines, in display order. Each row in the
     * result has the same stride. The shader addresses the native-width prefix.
     * Issue the whole batch on the copy thread, never on the XR frame thread. */
    fun edges(surface: Surface?, lines: IntArray, stride: Int): Int {
        if (surface == null || !surface.isValid || stride !in 1..8192 || (lines.size != 16 && lines.size != 32)) return 0
        val rows = lines.size / 4
        val id = results.reserve()
        if (id == 0) return 0
        if (!handler.post {
                if (results.state(id) != "pending") return@post
                val rgba = ByteBuffer.allocate(stride * rows * 4)
                var remaining = rows
                // All callbacks and the submission loop run on the same looper.
                fun fail() {
                    remaining = 0
                    results.complete(id, "failed:edge_copy")
                }
                for (row in 0 until rows) {
                    val i = row * 4
                    val x = lines[i]
                    val y = lines[i + 1]
                    val endX = lines[i + 2]
                    val endY = lines[i + 3]
                    val area = Rect(min(x, endX), min(y, endY), max(x, endX) + 1, max(y, endY) + 1)
                    val length = max(area.width(), area.height())
                    if (area.left < 0 || area.top < 0 || min(area.width(), area.height()) != 1 || length !in 1..stride) {
                        fail()
                        break
                    }
                    val bitmap = try {
                        Bitmap.createBitmap(area.width(), area.height(), Bitmap.Config.ARGB_8888)
                    } catch (_: Throwable) { fail(); break }
                    try {
                        PixelCopy.request(surface, area, bitmap, { status ->
                            try {
                                if (remaining > 0 && status == PixelCopy.SUCCESS) {
                                    val pixels = IntArray(length)
                                    bitmap.getPixels(pixels, 0, bitmap.width, 0, 0, bitmap.width, bitmap.height)
                                    rgba.position(row * stride * 4)
                                    val reverse = x > endX || y > endY
                                    for (n in pixels.indices) {
                                        val argb = pixels[if (reverse) length - n - 1 else n]
                                        rgba.putInt(Integer.rotateLeft(argb, 8)) // big endian RGBA
                                    }
                                    if (--remaining == 0) results.complete(id, rgba.array())
                                } else if (remaining > 0) fail()
                            } catch (_: Throwable) { fail() } finally { bitmap.recycle() }
                        }, handler)
                    } catch (_: Throwable) {
                        bitmap.recycle()
                        fail()
                        break
                    }
                }
            }) {
            results.cancel(id)
            return 0
        }
        return id
    }

    private fun startCopy(id: Int, results: FrameCopyResults, surface: Surface, copyWidth: Int, copyHeight: Int,
                          rotation: Int, crop: FloatArray, outWidth: Int, outHeight: Int) {
        val copy = try {
            Bitmap.createBitmap(copyWidth, copyHeight, Bitmap.Config.ARGB_8888)
        } catch (failure: Throwable) {
            results.complete(id, "failed:${failure.javaClass.simpleName}")
            return
        }
        try {
            PixelCopy.request(surface, copy, { result ->
                val completed = try {
                    if (result == PixelCopy.SUCCESS) crop(copy, rotation, crop, outWidth, outHeight) else "failed:pixel_copy_$result"
                } catch (failure: Throwable) { "failed:${failure.javaClass.simpleName}" } finally { copy.recycle() }
                results.complete(id, completed)
            }, handler)
        } catch (failure: Throwable) {
            copy.recycle(); results.complete(id, "failed:${failure.javaClass.simpleName}")
        }
    }

    private fun crop(copy: Bitmap, rotation: Int, crop: FloatArray, outWidth: Int, outHeight: Int): ByteArray {
        val shown = if (rotation == 0) copy
            else Bitmap.createBitmap(copy, 0, 0, copy.width, copy.height, Matrix().apply { postRotate(rotation.toFloat()) }, true)
        val x = (crop[0] * shown.width).roundToInt().coerceIn(0, shown.width - 1)
        val y = (crop[1] * shown.height).roundToInt().coerceIn(0, shown.height - 1)
        val w = (crop[2] * shown.width).roundToInt().coerceIn(1, shown.width - x)
        val h = (crop[3] * shown.height).roundToInt().coerceIn(1, shown.height - y)
        val region = Bitmap.createBitmap(shown, x, y, w, h)
        val picture = Bitmap.createScaledBitmap(region, outWidth, outHeight, true)
        val pixels = ByteBuffer.allocate(outWidth * outHeight * 4)
        picture.copyPixelsToBuffer(pixels) // ARGB_8888 lies in memory as R, G, B, A
        for (bitmap in setOf(shown, region, picture)) if (bitmap !== copy) bitmap.recycle()
        return pixels.array()
    }

    /** "pending", "ready" (pixels in [pixels]) or "failed:<reason>"; a finished result is handed out once. */
    fun state(id: Int): String = results.state(id)

    fun pixels(id: Int): ByteArray = results.take(id)
    fun cancel(id: Int) = results.cancel(id)

    // Originally contributed by ghanshyam (github.com/ghanshyamv1) in public PR #9.
    // JavaClassWrapper entry points for a Surface Godot already holds (the browser page's
    // producer surface): passthrough relighting samples the focused page region like a video.
    @JvmStatic fun requestSurface(surface: Surface?, width: Int, height: Int, x: Float, y: Float, w: Float, h: Float,
                                  outWidth: Int, outHeight: Int): Int =
        runCatching {
            request(surface, width, height, 0, floatArrayOf(x, y, w, h), outWidth, outHeight, results = surfaceResults)
        }.getOrDefault(0)
    /** The whole page, tiny and off the caller's thread: whether it is black (layer_picture_look.gd). */
    @JvmStatic fun lookSurface(surface: Surface?, width: Int, height: Int, outWidth: Int, outHeight: Int): Int =
        runCatching {
            request(surface, width, height, 0, floatArrayOf(0f, 0f, 1f, 1f), outWidth, outHeight, results = surfaceResults, background = true)
        }.getOrDefault(0)
    @JvmStatic fun surfaceState(id: Int): String = surfaceResults.state(id)
    @JvmStatic fun takeSurface(id: Int): ByteArray = surfaceResults.take(id)
    @JvmStatic fun cancelSurface(id: Int) = surfaceResults.cancel(id)
}
