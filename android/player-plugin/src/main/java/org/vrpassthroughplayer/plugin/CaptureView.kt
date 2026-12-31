package org.vrpassthroughplayer.plugin

import android.graphics.Bitmap
import android.graphics.Matrix
import org.json.JSONObject
import java.util.function.BooleanSupplier
import kotlin.math.PI
import kotlin.math.roundToInt

/** What a screenshot or clip keeps of a film the viewer did not want whole: one eye, or (stills only) the view
 * ahead as an ordinary flat picture. A request without it saves the file's own picture, both eyes. */
internal class CaptureView private constructor(private val source: JSONObject, eye: Int, private val packed: Int,
                                               apart: Boolean, val look: FloatArray?) {
    private val stacked = source.getBoolean("top_bottom")
    private val half = source.getBoolean("stereo_half")

    /** How the saved picture is to be opened again: never as a pair. */
    val mode: JSONObject = JSONObject(source.toString()).put("stereo_sbs", false).put("top_bottom", false)
        .put("stereo_half", false).put("swap_eyes", false).apply { if (look != null) put("geometry", 0).put("fisheye_fov", 180) }

    /** For the native cut: which picture, one above the other, squeezed. Null when the file keeps its eyes apart, in
     * layers or alternate frames, and there is no half to cut away. */
    val cut: IntArray? = if (apart) null else intArrayOf(packed, if (stacked) 1 else 0, if (half) 1 else 0)

    /** Kept in a file's name, so one film and range can be saved each way. */
    val suffix = if (cut == null) "" else if (eye == 0) "_left" else "_right"

    /** Asked for the right eye of a film whose picture on its own is the other one. */
    val otherEye = apart && eye == 1

    /** x, y, width and height of the kept eye in the decoded picture. */
    fun region(width: Int, height: Int): IntArray {
        if (packed < 0) return intArrayOf(0, 0, width, height)
        val w = if (stacked) width else width / 2
        val h = if (stacked) height / 2 else height
        return intArrayOf(if (stacked) 0 else packed * w, if (stacked) packed * h else 0, w, h)
    }

    /** As fine as the film itself straight ahead: larger would only be blur, smaller would lose detail. */
    fun lookSize(width: Int, height: Int): IntArray {
        val view = checkNotNull(look)
        val across = when (source.getInt("geometry")) { 3 -> 2 * PI; 2 -> source.getInt("fisheye_fov") * PI / 180; else -> PI }
        val lens = source.getInt("geometry") == 2
        val squeezed = lens && source.getBoolean("stereo_sbs") && half
        val density = if (lens) (if (squeezed) maxOf(width, height) else minOf(width, height)) / across else maxOf(width / across, height / PI)
        val w = (2 * view[12] * density).roundToInt().coerceIn(1920, 3840) and 1.inv()
        return intArrayOf(w, (w * view[13] / view[12]).roundToInt() and 1.inv())
    }

    /** The saved picture as a new bitmap; the caller owns both. */
    fun picture(captured: Bitmap, composition: PipScreenshot?, cancelled: BooleanSupplier): Bitmap {
        val kept = region(captured.width, captured.height)
        val composed = composition?.region(captured, kept, source, cancelled)
        try {
            val from = composed ?: captured
            val at = if (composed != null) intArrayOf(0, 0, kept[2], kept[3]) else kept
            if (look != null) {
                val size = lookSize(kept[2], kept[3])
                val target = Bitmap.createBitmap(size[0], size[1], Bitmap.Config.ARGB_8888)
                if (PipScreenshotNative.look(from, target, PipScreenshot.flags(source), at, look, cancelled)) return target
                target.recycle()
                error("Capture save failed")
            }
            // A squeezed eye gets its own shape back.
            val wide = Matrix().apply { if (half && packed >= 0) setScale(if (stacked) 1f else 2f, if (stacked) 2f else 1f) }
            return Bitmap.createBitmap(from, at[0], at[1], at[2], at[3], wide, true).let { if (it === from) it.copy(Bitmap.Config.ARGB_8888, false) else it }
        } finally { composed?.recycle() }
    }

    companion object {
        const val CANNOT_CUT = "This film cannot be cut to one eye"
        const val LOOK_VALUES = 16

        /** One eye by the stream's own cropping; where the codec has none (AV1, VP9), by encoding that eye anew; and
         * failing both, the clip whole with both_eyes set: a recording is never lost to this choice. */
        fun save(view: CaptureView?, mode: JSONObject, copy: (JSONObject, IntArray?) -> JSONObject, encode: () -> JSONObject,
                 stopped: () -> Boolean): JSONObject {
            if (view == null) return copy(mode, null)
            if (view.cut != null) {
                val saved = copy(view.mode, view.cut)
                if (saved.optString("error") != CANNOT_CUT) return saved
                try { return encode() } catch (failure: Throwable) { if (stopped()) throw failure }
            }
            return copy(mode, null).put("both_eyes", true)
        }

        /** Null: nothing to take away. [mode] is the film's cleaned layout. */
        fun parse(request: JSONObject, mode: JSONObject): CaptureView? {
            val value = request.optJSONObject("view") ?: return null
            val eye = value.getInt("eye"); require(eye in 0..1)
            val stereo = mode.getBoolean("stereo_sbs")
            val apart = stereo && value.optBoolean("apart")
            val look = value.optJSONArray("look")?.let { array ->
                require(array.length() == LOOK_VALUES && mode.getInt("geometry") != 0)
                FloatArray(LOOK_VALUES) { array.getDouble(it).toFloat().also { number -> require(number.isFinite()) } }
            }
            if (!stereo && look == null) return null
            return CaptureView(mode, eye, if (!stereo || apart) -1 else if (mode.getBoolean("swap_eyes")) 1 - eye else eye, apart, look)
        }
    }
}
