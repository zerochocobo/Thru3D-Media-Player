package org.vrpassthroughplayer.plugin

import org.json.JSONArray
import org.json.JSONObject
import java.io.OutputStream
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.abs
import kotlin.math.sqrt

/** Space Pro SpatialML stretches the same field to the requested tensor size.
 * The system photo comparison on swan shows square eyes, despite the reported
 * fx/fy ratio. Copy rectified RGB rows without another lens transform. */
internal object SpaceProPhoto {
    const val SIDE = 2048
    const val EYE_BYTES = SIDE * SIDE * 3

    fun hasTexture(src: ByteBuffer, side: Int): Boolean {
        require(side in 320..SIDE && src.remaining() == side*side*3)
        // A new time stamp can precede usable pixels. Reject a constant plane
        // without an exposure threshold that would exclude real dark scenes.
        val start = src.position()
        val spacing = side / 16
        for (y in spacing/2 until side step spacing) {
            for (x in spacing/2 until side step spacing) {
                val i = start + (y*side+x)*3
                if (src[i] != src[start] || src[i+1] != src[start+1] || src[i+2] != src[start+2]) {
                    return true
                }
            }
        }
        return false
    }

    fun copyEye(src: ByteBuffer, pair: ByteArray, right: Boolean, side: Int = SIDE): Boolean {
        require(pair.size == 6*side*side)
        if (!hasTexture(src, side)) return false
        val row = side * 3
        val offset = if (right) row else 0
        for (y in 0 until side) src.get(pair, y*row*2 + offset, row)
        return true
    }
}

/** Pure image operations shared by the Android capture and export paths. */
internal object ToolboxImage {
    // Keep the immediate viewer layout, embedded CaptureFormat and file name in sync.
    enum class Output(val layout: Int, private val tag: String) {
        MONO_360(0, "360_Mono"),
        FLAT_SBS(1, "Flat_FullSBS"),
        STEREO_360(2, "360_FullTB");

        val stereo get() = layout != 0
        fun name(id: String) = "Thru3D-${id}_$tag.jpg"

        fun jpeg(output: OutputStream, encode: (OutputStream) -> Unit) {
            if (this != STEREO_360) return encode(output)
            // A square file alone is ambiguous after renaming. Stream the same small
            // APP15 layout tag as OriginalCapture, without buffering another image.
            val mode = JSONObject().put("geometry", 3).put("stereo_sbs", true).put("top_bottom", true)
            CaptureFormat.jpeg(output, mode, encode)
        }
    }

    fun output(size: Int, width: Int, height: Int, panorama: Boolean): Output? {
        if (width !in 2..8192 || height !in 2..4096 || width%2 != 0 || size != width*height*3) return null
        return when {
            !panorama -> Output.FLAT_SBS
            width == height*2 -> Output.MONO_360
            // Two full 2:1 equirectangular images, left above right. No resampling.
            width == height -> Output.STEREO_360
            else -> null
        }
    }

    fun argbRow(rgb: ByteArray, start: Int, row: IntArray) {
        var i = start
        for (x in row.indices) {
            row[x] = -0x1000000 or ((rgb[i++].toInt() and 255) shl 16) or
                ((rgb[i++].toInt() and 255) shl 8) or (rgb[i++].toInt() and 255)
        }
    }

    class Plane {
        var bytes = ByteArray(0)
        var row = 0
        var pixel = 0
        fun load(buffer: ByteBuffer, stride: Int, step: Int, width: Int, height: Int) {
            val size = buffer.remaining()
            require(step in 1..2 && stride >= (width-1)*step+1 && size >= (height-1)*stride+(width-1)*step+1)
            if (bytes.size < size) bytes = ByteArray(size)
            buffer.get(bytes, 0, size)
            row = stride
            pixel = step
        }
    }

    // YUV_420_888 may have interleaved chroma and omit the last row's padding.
    fun convert(planes: Array<Plane>, w: Int, h: Int, dest: ByteArray, from: Int) {
        val (luma, u, v) = planes
        require(luma.pixel == 1)
        var out = from
        for (y in 0 until h) {
            val yr = y*luma.row
            val ur = y/2*u.row
            val vr = y/2*v.row
            for (x in 0 until w) {
                val c = ((luma.bytes[yr+x].toInt() and 255) - 16)*298+128
                val d = (u.bytes[ur+x/2*u.pixel].toInt() and 255) - 128
                val e = (v.bytes[vr+x/2*v.pixel].toInt() and 255) - 128
                dest[out++] = ((c+409*e) shr 8).coerceIn(0,255).toByte()
                dest[out++] = ((c-100*d-208*e) shr 8).coerceIn(0,255).toByte()
                dest[out++] = ((c+516*d) shr 8).coerceIn(0,255).toByte()
            }
        }
    }
}

/** The stream sees a centred crop of the calibration array. */
internal class ToolLens(
    val intrinsics: FloatArray, cameraFromHead: FloatArray, val t: FloatArray,
    private val sensorWidth: Int, private val sensorHeight: Int
) {
    private val headFromCamera: FloatArray
    init {
        require(intrinsics.size >= 4 && intrinsics.all(Float::isFinite) &&
            intrinsics[0] > 0 && intrinsics[1] > 0 && sensorWidth > 0 && sensorHeight > 0)
        require(cameraFromHead.size == 4 && cameraFromHead.sumOf { (it*it).toDouble() } in 0.98..1.02)
        require(t.size == 3 && t.all { abs(it) < 0.5f })
        // Meta's Spatial Scanner CameraController and PassthroughCameraUtils:
        // LENS_POSE_ROTATION takes headset axes into the optical frame (+Y down,
        // +Z forward). Godot needs its inverse times a half-turn around X.
        // Unlike Unity, Godot already shares the headset frame, so t stays as-is.
        val (x, y, z, w) = cameraFromHead
        headFromCamera = floatArrayOf(w, -z, y, x)
    }

    fun addTo(json: JSONObject, prefix: String, w: Int, h: Int) {
        val scale = maxOf(w.toDouble()/sensorWidth, h.toDouble()/sensorHeight)
        val dx = (sensorWidth * scale - w)/2
        val dy = (sensorHeight * scale - h)/2
        json.put(prefix+"fx", intrinsics[0]*scale).put(prefix+"fy", intrinsics[1]*scale)
            .put(prefix+"cx", intrinsics[2]*scale-dx).put(prefix+"cy", intrinsics[3]*scale-dy)
            .put(prefix+"q", JSONArray(headFromCamera)).put(prefix+"t", JSONArray(t))
    }
}

/** Convert straight into the response buffer and stamp its age only when the consumer polls.
 * JSON whitespace fills the age slot so the render thread need not copy a multi-MB frame. */
internal class ToolFrameFormat(val w: Int, val h: Int, left: ToolLens, right: ToolLens?) {
    private val header: ByteArray
    val offset: Int
    val bytesPerEye = w*h*3
    private val size: Int
    init {
        require(w in 2..2048 && h in 2..2048)
        val json = JSONObject().put("w",w).put("h",h).put("stereo",right != null)
        left.addTo(json, "", w, h)
        val baseline = if (right == null) 0.0 else {
            right.addTo(json, "right_", w, h)
            val length = sqrt((0..2).sumOf { val d = (right.t[it]-left.t[it]).toDouble(); d*d })
            require(length in .015..0.25 && right.t[0] > left.t[0])
            length
        }
        val prefix = json.put("baseline",baseline).toString().dropLast(1) + ""","age_ms":"""
        header = prefix.toByteArray(Charsets.UTF_8)
        offset = 4 + header.size + 5 + 1
        size = offset + bytesPerEye*(if (right == null) 1 else 2)
    }
    fun allocate() = ByteArray(size)
    fun stamp(data: ByteArray, age: Long): ByteArray {
        val buffer = ByteBuffer.wrap(data).order(ByteOrder.LITTLE_ENDIAN)
        buffer.putInt(offset-4).put(header)
        buffer.put(age.coerceIn(0,99999).toString().padStart(5).toByteArray())
        buffer.put('}'.code.toByte())
        return data
    }
}
