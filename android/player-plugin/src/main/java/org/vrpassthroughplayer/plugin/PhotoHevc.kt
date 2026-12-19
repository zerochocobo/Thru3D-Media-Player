package org.vrpassthroughplayer.plugin

import android.media.Image
import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaFormat
import android.os.SystemClock
import java.io.ByteArrayOutputStream
import java.nio.ByteBuffer

/** Encode each eye independently, with its own parameter sets and no temporal references. */
internal object PhotoHevc {
    fun encode(rgb: ByteArray, width: Int, height: Int, eye: Int): StereoHeic.Eye {
        require(eye in 0..1 && rgb.size == width*height*6 && width%2 == 0 && height%2 == 0)
        val type = MediaFormat.MIMETYPE_VIDEO_HEVC
        val format = MediaFormat.createVideoFormat(type,width,height).apply {
            setInteger(MediaFormat.KEY_COLOR_FORMAT, MediaCodecInfo.CodecCapabilities.COLOR_FormatYUV420Flexible)
            setInteger(MediaFormat.KEY_BIT_RATE, (width*height*15).coerceIn(8_000_000,65_000_000))
            setInteger(MediaFormat.KEY_FRAME_RATE, 10)
            setInteger(MediaFormat.KEY_I_FRAME_INTERVAL, 0)
            setInteger(MediaFormat.KEY_COLOR_STANDARD, MediaFormat.COLOR_STANDARD_BT709)
            setInteger(MediaFormat.KEY_COLOR_RANGE, MediaFormat.COLOR_RANGE_LIMITED)
            setInteger(MediaFormat.KEY_COLOR_TRANSFER, MediaFormat.COLOR_TRANSFER_SDR_VIDEO)
        }
        val codec = MediaCodec.createEncoderByType(type)
        try {
            codec.configure(format,null,null,MediaCodec.CONFIGURE_FLAG_ENCODE)
            codec.start()
            val index = codec.dequeueInputBuffer(2_000_000)
            check(index >= 0)
            val image = checkNotNull(codec.getInputImage(index))
            fill(image, rgb, width, height, eye)
            codec.queueInputBuffer(index,0,width*height*3/2,0,MediaCodec.BUFFER_FLAG_END_OF_STREAM)
            val info = MediaCodec.BufferInfo()
            val stream = ByteArrayOutputStream()
            fun append(source: ByteBuffer) {
                val data = ByteArray(source.remaining())
                source.get(data)
                stream.write(data)
            }
            val until = SystemClock.elapsedRealtime()+5000
            while (SystemClock.elapsedRealtime() < until) {
                val i = codec.dequeueOutputBuffer(info,100_000)
                if (i == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                    codec.outputFormat.getByteBuffer("csd-0")?.let { append(it.duplicate()) }
                } else if (i >= 0) {
                    try {
                        if (info.size > 0) append(checkNotNull(codec.getOutputBuffer(i)))
                    } finally { codec.releaseOutputBuffer(i,false) }
                    if ((info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0) return StereoHeic.eye(stream.toByteArray())
                }
            }
            error("HEVC timeout")
        } finally { codec.release() }
    }

    // Limited-range BT.709. The two chroma planes may share memory.
    private fun fill(image: Image, pair: ByteArray, w: Int, h: Int, eye: Int) {
        val (y,u,v) = image.planes
        val yy = y.buffer; val uu = u.buffer; val vv = v.buffer
        val yr = y.rowStride; val ur = u.rowStride; val vr = v.rowStride
        val yp = y.pixelStride; val up = u.pixelStride; val vp = v.pixelStride
        val startY = yy.position(); val startU = uu.position(); val startV = vv.position()
        for (j in 0 until h step 2) for (i in 0 until w step 2) {
            var red = 0; var green = 0; var blue = 0
            for (dy in 0..1) for (dx in 0..1) {
                val p = ((j+dy)*w*2 + eye*w+i+dx)*3
                val r = pair[p].toInt() and 255; val g = pair[p+1].toInt() and 255; val b = pair[p+2].toInt() and 255
                red+=r; green+=g; blue+=b
                yy.put(startY+(j+dy)*yr+(i+dx)*yp, (16+((47*r+157*g+16*b+128) shr 8)).coerceIn(16,235).toByte())
            }
            uu.put(startU+j/2*ur+i/2*up, (128+((-26*red-86*green+112*blue+512) shr 10)).toByte())
            vv.put(startV+j/2*vr+i/2*vp, (128+((112*red-102*green-10*blue+512) shr 10)).toByte())
        }
    }
}
