package org.vrpassthroughplayer.plugin

import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import java.io.ByteArrayOutputStream
import java.nio.ByteBuffer
import java.nio.ByteOrder

class ToolboxCameraTest {
    @Test fun spaceProStillPreservesBothSquareEyesAcrossEveryRow() {
        val n = SpaceProPhoto.SIDE
        assertEquals(2048, n)
        val plane = ByteArray(SpaceProPhoto.EYE_BYTES) { (it * 13 + it / (3*n)).toByte() }
        val pair = ByteArray(plane.size * 2)
        val source = ByteBuffer.wrap(plane)
        assertTrue(SpaceProPhoto.copyEye(source, pair, false))
        for (i in plane.indices) plane[i] = (plane[i].toInt() xor 255).toByte()
        source.rewind()
        assertTrue(SpaceProPhoto.copyEye(source, pair, true))
        for (y in 0 until n) {
            val row = y*n*3
            for (x in 0 until n*3) {
                val right = plane[row+x]
                if (pair[row*2+x] != right.toInt().inv().toByte() || pair[row*2+n*3+x] != right)
                    fail("RGB changed at row $y byte $x")
            }
        }
        plane.fill(0)
        source.rewind()
        assertFalse(SpaceProPhoto.copyEye(source, pair, true))
        assertEquals(0, source.position())
        plane[(n/32*n+n/32)*3+1] = 1
        assertTrue(SpaceProPhoto.copyEye(source, pair, false))
    }

    private fun lens(x: Float) = ToolLens(floatArrayOf(800f,810f,630f,650f,0f),
        floatArrayOf(1f,0f,0f,0f),floatArrayOf(x,0.01f,-0.05f),1280,1280)

    @Test fun stereoPacketUsesCentredSensorCropAndLeftFirst() {
        val layout = ToolFrameFormat(1280,960,lens(-.032f),lens(.032f))
        val data = layout.allocate()
        data[layout.offset] = 20
        data[layout.offset+layout.bytesPerEye] = 40
        val packet = ByteBuffer.wrap(layout.stamp(data,38)).order(ByteOrder.LITTLE_ENDIAN)
        val meta = JSONObject(String(ByteArray(packet.int).also { packet.get(it) }, Charsets.UTF_8))
        assertEquals(38,meta.getInt("age_ms"))
        assertTrue(meta.getBoolean("stereo"))
        assertEquals(.064,meta.getDouble("baseline"),.00001)
        assertEquals(490,meta.getInt("cy"))
        assertEquals(800,meta.getInt("right_fx"))
        assertEquals(630,meta.getInt("right_cx"))
        assertEquals(490,meta.getInt("right_cy"))
        assertEquals(.032,meta.getJSONArray("right_t").getDouble(0),.00001)
        assertEquals(-.05,meta.getJSONArray("right_t").getDouble(2),.00001)
        assertEquals(1.0,meta.getJSONArray("right_q").getDouble(3),.00001)
        assertEquals(1280*960*6,packet.remaining())
        assertEquals(20,packet.get().toInt())
        assertEquals(40,packet.get(packet.position()-1+layout.bytesPerEye).toInt())
    }

    @Test fun opticalRotationIsInvertedBeforeChangingCameraAxes() {
        // A right-facing lens: yaw -30 degrees about the headset's +Y axis.
        val s = .25881904f
        val c = .96592583f
        val lens = ToolLens(floatArrayOf(800f,810f,630f,650f),floatArrayOf(c,0f,s,0f),
            floatArrayOf(.032f,.01f,-.05f),1280,1280)
        val meta = JSONObject()
        lens.addTo(meta, "", 1280, 1280)
        val q = meta.getJSONArray("q")
        assertArrayEquals(floatArrayOf(0f,-s,0f,c),FloatArray(4) { q.getDouble(it).toFloat() },.00001f)
    }

    @Test fun monoPacketOmitsSecondEyeAndScalesCalibration() {
        val layout = ToolFrameFormat(640,640,lens(-.032f),null)
        val packet = ByteBuffer.wrap(layout.stamp(layout.allocate(),0)).order(ByteOrder.LITTLE_ENDIAN)
        val meta = JSONObject(String(ByteArray(packet.int).also { packet.get(it) },Charsets.UTF_8))
        assertFalse(meta.has("right_q"))
        assertFalse(meta.getBoolean("stereo"))
        assertEquals(405,meta.getInt("fy"))
        assertEquals(640*640*3,packet.remaining())
        assertTrue(runCatching { ToolFrameFormat(640,640,lens(.03f),lens(-.03f)) }.isFailure)
        assertTrue(runCatching { ToolFrameFormat(640,640,lens(0f),lens(0f)) }.isFailure)
    }

    @Test fun handlesYuv420WithChromaPixelStrideAndShortFinalRow() {
        val planes = Array(3) { ToolboxImage.Plane() }
        planes[0].load(ByteBuffer.wrap(byteArrayOf(16,-21,82,82,0,0,16,-21,82,82)),6,1,4,2)
        planes[1].load(ByteBuffer.wrap(byteArrayOf(-128,0,90)),4,2,2,1)
        planes[2].load(ByteBuffer.wrap(byteArrayOf(-128,0,-16)),4,2,2,1)
        val bytes = ByteArray(28){42}
        ToolboxImage.convert(planes,4,2,bytes,4)
        assertEquals(42,bytes[3].toInt())
        assertArrayEquals(bytes.copyOfRange(4,16),bytes.copyOfRange(16,28))
        val argb = IntArray(4)
        ToolboxImage.argbRow(bytes,16,argb)
        assertEquals(0xff000000.toInt(),argb[0])
        assertEquals(0xffffffff.toInt(),argb[1])
        assertEquals(0xff0000,argb[2] and 0xff0000)
        assertTrue(argb[2] and 255 < 2)
    }

    @Test fun rejectsTruncatedOddOrUnsupportedImages() {
        assertNull(ToolboxImage.output(3*1280*960,1280,960,true))
        assertNull(ToolboxImage.output(16,4096,2048,true))
        assertNull(ToolboxImage.output(0,Int.MAX_VALUE,Int.MAX_VALUE,false))
        assertNull(ToolboxImage.output(3*3072*3072-1,3072,3072,true))
        assertNull(ToolboxImage.output(3*3071*3071,3071,3071,true))
        assertNull(ToolboxImage.output(3*4098*4098,4098,4098,true))
    }

    @Test fun savedNameViewerLayoutAndReopenedJpegAgree() {
        fun checkFormat(w: Int, h: Int, panorama: Boolean, layout: Int, tag: String) {
            val format = checkNotNull(ToolboxImage.output(w*h*3,w,h,panorama))
            assertEquals("Thru3D-x_$tag.jpg",format.name("x"))
            assertEquals(layout,format.layout)
            assertEquals(layout != 0,format.stereo)
            // Read back through PhotoBridge's layout parser without any filename hint.
            val jpeg = ByteArrayOutputStream()
            val original = byteArrayOf(-1,-40,-1,-39)
            format.jpeg(jpeg) { it.write(original) }
            if (layout != 2) {
                assertArrayEquals(original,jpeg.toByteArray())
                return
            }
            assertTrue(jpeg.size() - original.size < 256)
            val mode = checkNotNull(CaptureFormat.read(jpeg.toByteArray().inputStream()))
            assertEquals(3,mode.getInt("geometry"))
            assertTrue(mode.getBoolean("stereo_sbs"))
            assertTrue(mode.getBoolean("top_bottom"))
            assertFalse(mode.getBoolean("swap_eyes"))
            assertFalse(mode.getBoolean("stereo_half"))
        }
        checkFormat(3072,3072,true,2,"360_FullTB")
        checkFormat(3072,1536,true,0,"360_Mono")
        checkFormat(2560,960,false,1,"Flat_FullSBS")
        checkFormat(3840,1920,false,1,"Flat_FullSBS")
        checkFormat(4096,2048,false,1,"Flat_FullSBS")
        checkFormat(1024,1024,false,1,"Flat_FullSBS")
    }
}
