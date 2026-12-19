package org.vrpassthroughplayer.plugin

import android.graphics.BitmapFactory
import java.util.UUID

/** Only the URIs we published are offered for editing. A pair is one entry even
 * when both formats were requested. Never write changes back into the original. */
internal class PhotoRoll(private val readBytes: (String) -> ByteArray,
    private val matte: (ByteArray,ByteArray) -> Array<FloatArray>?, private val publish:
    (String, ByteArray, Int, Int, Boolean, Double, Double) -> String) {
    data class Lens(val w: Int, val h: Int, val focal: Double, val baseline: Double)
    data class Output(val uri: String, val name: String)
    data class Entry(val original: Output?, val lens: Lens, val display: Output,
                     val extraHeic: Output?, val thumbnail: ByteArray) {
        val uri get() = (original ?: display).uri
    }

    // Keep only a small left-eye preview of the actual result. A shutter press
    // never waits for a file to be opened again, or for a HEIC decoder.
    private fun thumbnail(rgb: ByteArray, lens: Lens): ByteArray {
        val edge = 128
        val result = ByteArray(edge*edge*3)
        for (y in 0 until edge) {
            val row = (2*y+1)*lens.h/(2*edge) * lens.w*2
            for (x in 0 until edge) {
                val start = (row+(2*x+1)*lens.w/(2*edge))*3
                val dst = (y*edge+x)*3
                result[dst] = rgb[start]
                result[dst+1] = rgb[start+1]
                result[dst+2] = rgb[start+2]
            }
        }
        return result
    }
    inner class Editor(val rgb: ByteArray, val lens: Lens) {
        private val left by lazy { PortraitGuides.reduce(rgb,lens.w,lens.h,0) }
        private val right by lazy { PortraitGuides.reduce(rgb,lens.w,lens.h,1) }
        private val guides by lazy {
            val masks = runCatching { matte(left,right) }.getOrNull()
            PortraitGuides(left,right,masks)
        }
        fun render(look: PhotoLook, preview: Boolean): ByteArray {
            if (!look.edited) return if (preview) left else rgb
            return guides.render(rgb,lens.w,lens.h,look,preview)
        }
    }

    fun save(editor: Editor, look: PhotoLook, warn: (String) -> Unit): Entry {
        val lens = editor.lens
        val key = UUID.randomUUID().toString()
        fun store(data: ByteArray, id: String, heic: Boolean): Output {
            val name = if (heic) "Thru3D-$id.heic" else ToolboxImage.Output.FLAT_SBS.name(id)
            val uri = publish(name,data,lens.w,lens.h,heic,lens.focal,lens.baseline)
            return Output(uri,name)
        }
        val edited = runCatching { editor.render(look,false) }.getOrElse {
            warn("original")
            editor.rgb
        }
        // A missing HEVC encoder must not cost a shutter press. Publish the
        // JPG first in dual mode and never remove it on a later codec failure.
        var source: Output? = null
        if (look.keep && edited !== editor.rgb) {
            source = runCatching { store(editor.rgb,"$key-original",look.format=="heic") }
                .getOrElse { store(editor.rgb,"$key-original",false) }
        }
        var display = if (look.format=="heic") null else store(edited,key,false)
        var extraHeic: Output? = null
        if (look.format!="jpg") {
            try {
                val heic = store(edited,key,true)
                if (display==null) display = heic else extraHeic = heic
            } catch (_: Exception) {
                if (display==null) display = store(edited,key,false)
                warn("jpg")
            }
        }
        val result = checkNotNull(display)
        return Entry(source,lens,result,extraHeic,thumbnail(edited,lens))
    }

    fun open(entry: Entry): Editor {
        val lens=entry.lens
        val bytes=readBytes(entry.uri)
        val info=HeifPhotoInfo.readPrefix(bytes)
        val rgb=ByteArray(lens.w*lens.h*6)
        fun read(eye: Int, width: Int) {
            val bitmap=checkNotNull(BitmapFactory.decodeByteArray(bytes,0,bytes.size))
            try {
                check(bitmap.width==width && bitmap.height==lens.h)
                val row=IntArray(width)
                for (y in 0 until lens.h) {
                    bitmap.getPixels(row,0,width,0,y,width,1)
                    var i=(2*y+eye)*lens.w*3
                    for (pixel in row) {
                        rgb[i++]=(pixel shr 16).toByte()
                        rgb[i++]=(pixel shr 8).toByte()
                        rgb[i++]=pixel.toByte()
                    }
                }
            } finally { bitmap.recycle() }
        }
        if (info?.stereo==true) {
            // Our writer emits two visible items. Change pitm in RAM only.
            val pos=info.primaryOffset.toInt()
            check(info.idBytes==2 && info.primary==info.left && info.right==2)
            read(0,lens.w)
            bytes[pos+1]=2
            read(1,lens.w)
        } else read(0,lens.w*2)
        return Editor(rgb,lens)
    }
}
