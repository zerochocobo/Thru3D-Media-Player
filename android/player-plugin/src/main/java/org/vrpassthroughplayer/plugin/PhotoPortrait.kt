package org.vrpassthroughplayer.plugin

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.Rect
import android.media.ExifInterface
import org.json.JSONObject
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.roundToInt

/** A fresh still-image RVM state; the resulting matte uses the exact existing colour warp. */
internal object PhotoPortrait {
    const val EDGE = 512
    const val PROFILE = "512x512"
    fun cameraMasks(context: Context, left: ByteArray, right: ByteArray): Array<FloatArray>? {
        fun buffer(channels: Int) = ByteBuffer.allocateDirect(EDGE*EDGE*4*channels).order(ByteOrder.LITTLE_ENDIAN)
        fun planar(rgb: ByteArray) = buffer(3).apply {
            require(rgb.size == EDGE*EDGE*3)
            for (c in 0..2) for (i in c until rgb.size step 3) putFloat((rgb[i].toInt() and 255)/255f)
            rewind()
        }
        val masks = Array(2) { buffer(1) }
        runtime(context, 1, {}, {}).use {
            val report = it.process(1,0,0,planar(left),planar(right),masks[0],masks[1],0,true)
            check(report.optString("state") == "ready")
        }
        return Array(2) { eye ->
            val alpha = masks[eye]
            alpha.rewind()
            FloatArray(EDGE*EDGE) { alpha.float.let { if (it.isFinite()) it.coerceIn(0f,1f) else 0f } }
        }.takeIf { pair -> pair.all { mask -> mask.count { it > .35f } >= 26 } }
    }
    fun alphaByte(value: Float): Int {
        require(value.isFinite() && value in 0f..1f)
        return (value * 255).roundToInt().coerceIn(0,255)
    }

    // A compiled program and an already rendered mask are separate caches. Both
    // must follow the actual model bytes, including when switching back to Standard.
    internal fun maskKey(model: String, cache: File): String {
        val tag = RvmWarmup.tag(cache) ?: cache.name.hashCode().toUInt().toString(16)
        return "v3-$model-$tag"
    }

    private fun maskDirectory(source: File, info: RvmWarmup.Preparation): File =
        File(File(source.parentFile, "portrait"), maskKey(info.model, info.cache)).apply { mkdirs() }

    private fun runtime(context: Context, token: Int, check: () -> Unit, progress: (String) -> Unit,
                        info: RvmWarmup.Preparation = RvmWarmup.inspect(context, PROFILE)): RvmRuntime {
        if (info.reason.isNotEmpty()) progress(info.reason)
        val prepared = ModelPreparationGate.run {
            check()
            if (info.model != RvmWarmup.selected) throw InterruptedException()
            RvmRuntime.prepare(context.assets,true,info.profile,token.toLong(),1)
        }
        try {
            check()
            if (info.model != RvmWarmup.selected) throw InterruptedException()
            info.completed(context)
            if (info.reason.isNotEmpty()) progress("")
            return prepared
        } catch (failure: Throwable) {
            prepared.close()
            throw failure
        }
    }

    fun prepare(context: Context, source: File, strength: Float, token: Int, check: () -> Unit, rotation: Int = 0,
                eyes: Int = 0, progress: (String) -> Unit = {}): JSONObject {
        require(PhotoStereo.validRotation(rotation))
        val nearFile = File(source.parentFile,"depth.bin")
        val depth = JSONObject(File(source.parentFile,"depth.json").readText())
        require(PhotoDepthModel.ofCache(depth.optString("photo_cache")) != null && nearFile.length() == 518L*518*4)
        val info = RvmWarmup.inspect(context, PROFILE)
        val directory = maskDirectory(source, info)
        val sourceMask = File(directory,"mask.t3di")
        if (!sourceMask.isFile) {
            check()
            val rgb = PhotoDepthInput.prepare(source,EDGE,EDGE).rgb
            val alpha = ByteBuffer.allocateDirect(EDGE*EDGE*4).order(ByteOrder.LITTLE_ENDIAN)
            val other = ByteBuffer.allocateDirect(EDGE*EDGE*4).order(ByteOrder.LITTLE_ENDIAN)
            val dual = info.model == "lite"
            val secondRgb = if (dual) PhotoPortraitFusion.second(rgb)
                else ByteBuffer.allocateDirect(rgb.capacity()).order(ByteOrder.LITTLE_ENDIAN).apply {
                    put(rgb.duplicate()); rewind()
                }
            runtime(context, token, check, progress, info).use {
                check()
                val report = it.process(1,0,0,rgb,secondRgb,alpha,other,0,true)
                require(report.optString("state") == "ready")
            }
            check()
            alpha.rewind()
            val fused = if (dual) PhotoPortraitFusion.merge(alpha, other) else null
            var foreground = 0
            val pixels = IntArray(EDGE*EDGE) {
                val byte = alphaByte(fused?.get(it) ?: alpha.float)
                if (byte > 89) foreground++
                (0xff000000.toInt() or (byte shl 16) or (byte shl 8) or byte)
            }
            require(foreground >= 26) { "PHOTO_NO_PERSON" }
            val small = Bitmap.createBitmap(pixels,EDGE,EDGE,Bitmap.Config.ARGB_8888)
            val bounds = PhotoBitmap.bounds(source)
            val orientation = PhotoBitmap.orientation(source)
            val (w,h) = if (orientation in 5..8) PhotoStereo.size(bounds.outHeight,bounds.outWidth) else PhotoStereo.size(bounds.outWidth,bounds.outHeight)
            val full = Bitmap.createBitmap(w,h,Bitmap.Config.ARGB_8888)
            try {
                Canvas(full).drawBitmap(small,null,Rect(0,0,w,h),Paint(Paint.FILTER_BITMAP_FLAG))
                val temporary = File(directory,"mask-$token.tmp")
                try {
                    BitmapTransfer.write(temporary, full, check)
                    check(); require(temporary.renameTo(sourceMask))
                } finally { temporary.delete() }
            } finally { full.recycle(); small.recycle() }
        }
        check()
        val maskBounds = PhotoBitmap.bounds(sourceMask)
        val (eyeWidth,h) = PhotoStereo.size(maskBounds.outWidth,maskBounds.outHeight)
        val w = eyeWidth*2
        val target = File(directory,"matte-v2-r$rotation-${(strength*100).roundToInt()}${if (eyes == 0) "" else "-e$eyes"}-${w}x$h.r8")
        // Repeated slider values reuse the per-eye matte, not another GPU colour warp.
        if (target.length() == w.toLong()*h) return metadata(target,w,h,rotation)
        val near = ByteBuffer.allocateDirect(518*518*4).order(ByteOrder.LITTLE_ENDIAN)
        near.put(nearFile.readBytes()); near.rewind()
        val rect = depth.getJSONArray("rect")
        // Same oriented dimensions, gradient limits, convergence and disocclusion as colour.
        val pair = PhotoStereo.prepare(sourceMask,near,FloatArray(4) { rect.getDouble(it).toFloat() },strength,token,rotation,keepColour = false,eyes = eyes)
        require(pair.getInt("stereo_width") == w && pair.getInt("stereo_height") == h)
        val raw = File(pair.getString("stereo_path"))
        if (target.length() != w.toLong()*h) {
            val pixels = raw.readBytes(); require(pixels.size == w*h*4)
            val red = ByteArray(w*h) { pixels[it*4] }
            check(); target.writeBytes(red)
        }
        raw.delete() // Godot retains only one byte per mask texel; no second full RGBA pair.
        check()
        retainRecentMattes(directory,target)
        return metadata(target,w,h,rotation)
    }

    /** Where each matted share of an already-stereo or panoramic photo lies, in the photo's own packing
     * (layout 0 mono, 1 side by side, 2 top and bottom). A wide eye (a 360 panorama) is cut into
     * square-ish shares so a person is not squeezed into a sliver of the model input. The mask is
     * one [EDGE] square per share in the same grid, so its UV is the photo's UV. */
    internal class NativePlan(val tiles: List<PhotoDepthInput.Tile>, val cells: List<Pair<Int, Int>>, val columns: Int, val rows: Int) {
        val width get() = columns * EDGE
        val height get() = rows * EDGE
    }

    internal fun nativePlan(width: Int, height: Int, layout: Int): NativePlan {
        require(width > 0 && height > 0 && layout in 0..2)
        val eyeWidth = if (layout == 1) width / 2f else width.toFloat()
        val eyeHeight = if (layout == 2) height / 2f else height.toFloat()
        val across = (eyeWidth / eyeHeight).roundToInt().coerceIn(1, 4)
        val tiles = mutableListOf<PhotoDepthInput.Tile>()
        val cells = mutableListOf<Pair<Int, Int>>()
        for (eye in 0 until if (layout == 0) 1 else 2) {
            val left = if (layout == 1) eye * 0.5f else 0f
            val span = if (layout == 1) 0.5f else 1f
            val top = if (layout == 2) eye * 0.5f else 0f
            val bottom = if (layout == 2) top + 0.5f else 1f
            for (share in 0 until across) {
                tiles += PhotoDepthInput.Tile(left + span * share / across, top, if (share == across - 1) left + span else left + span * (share + 1) / across, bottom)
                cells += (if (layout == 1) eye * across + share else share) to (if (layout == 2) eye else 0)
            }
        }
        return NativePlan(tiles, cells, if (layout == 1) across * 2 else across, if (layout == 2) 2 else 1)
    }

    /** A photo that already holds both eyes, or a VR180/360 picture: each eye is matted from its own
     * pixels. No depth and no generated pair; the mask follows the photo's own packing. */
    fun prepareNative(context: Context, source: File, layout: Int, token: Int, check: () -> Unit,
                      progress: (String) -> Unit = {}): JSONObject {
        val bounds = PhotoBitmap.bounds(source)
        require(bounds.outWidth > 0 && bounds.outHeight > 0) { "PHOTO_DECODE_FAILED" }
        val (w,h) = if (PhotoBitmap.orientation(source) in 5..8) bounds.outHeight to bounds.outWidth else bounds.outWidth to bounds.outHeight
        val plan = nativePlan(w, h, layout)
        val info = RvmWarmup.inspect(context, PROFILE)
        val directory = maskDirectory(source, info)
        val target = File(directory,"native-v1-l$layout-${plan.width}x${plan.height}.r8")
        if (target.length() == plan.width.toLong()*plan.height) return nativeMetadata(target, plan, layout)
        check()
        val inputs = PhotoDepthInput.prepareTiles(source, EDGE, EDGE, plan.tiles)
        val mask = ByteArray(plan.width*plan.height)
        var foreground = 0
        runtime(context, token, check, progress, info).use {
            for (first in inputs.indices step 2) {
                check()
                val pair = listOf(first, minOf(first + 1, inputs.size - 1))
                val right = ByteBuffer.allocateDirect(inputs[pair[1]].rgb.capacity()).order(ByteOrder.LITTLE_ENDIAN)
                right.put(inputs[pair[1]].rgb.duplicate()); right.rewind()
                val alphas = List(2) { ByteBuffer.allocateDirect(EDGE*EDGE*4).order(ByteOrder.LITTLE_ENDIAN) }
                val report = it.process(1,first.toLong(),0,inputs[first].rgb,right,alphas[0],alphas[1],0,true)
                require(report.optString("state") == "ready")
                for (side in pair.distinct().indices) {
                    val (column, row) = plan.cells[pair[side]]
                    val alpha = alphas[side]; alpha.rewind()
                    for (y in 0 until EDGE) {
                        val offset = (row*EDGE + y)*plan.width + column*EDGE
                        for (x in 0 until EDGE) {
                            val value = alpha.float
                            val byte = alphaByte(if (value.isFinite()) value.coerceIn(0f,1f) else 0f)
                            if (byte > 89) foreground++
                            mask[offset + x] = byte.toByte()
                        }
                    }
                }
            }
        }
        require(foreground >= 26) { "PHOTO_NO_PERSON" }
        check()
        val temporary = File(directory,"native-$token.tmp")
        try {
            temporary.writeBytes(mask)
            check(); require(temporary.renameTo(target))
        } finally { temporary.delete() }
        return nativeMetadata(target, plan, layout)
    }

    private fun nativeMetadata(file: File, plan: NativePlan, layout: Int) = JSONObject()
        .put("path",file.path).put("width",plan.width).put("height",plan.height)
        .put("format","r8_native").put("layout",layout)

    internal fun retainRecentMattes(directory: File, current: File) {
        // A 0..200% drag must not accumulate 201 full-resolution mattes on disk.
        directory.listFiles()?.filter { it.name.startsWith("matte-") && it.extension == "r8" && it != current }
            ?.sortedByDescending { it.lastModified() }?.drop(2)?.forEach { it.delete() }
    }

    private fun metadata(file: File, width: Int, height: Int, rotation: Int) = JSONObject()
        .put("path",file.path).put("width",width).put("height",height)
        .put("format","r8_sbs").put("strategy","video_soft_shift_gpu")
        .put("source_mask", File(file.parentFile, "mask.t3di").path)
        .put("rotation",rotation)
}
