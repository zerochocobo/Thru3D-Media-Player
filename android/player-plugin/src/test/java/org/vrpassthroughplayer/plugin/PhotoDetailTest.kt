package org.vrpassthroughplayer.plugin

import org.junit.Assert.*
import org.junit.Test
import java.io.ByteArrayInputStream

/** How a large VR photo is divided for the compositor, and what preparing it may use. */
class PhotoDetailTest {
    private val mib = 1024L * 1024
    private fun plan(width: Int, height: Int, shown: Int, limit: Int = 8192) = PhotoDetail.plan(width, height, limit, limit, shown)

    @Test fun eachEyeOfA16KPictureIsOnePart() {
        assertEquals(PhotoDetail.Plan(1, 2, 1, 8192, 8192, 9), plan(16384, 8192, 8192))
        assertEquals(PhotoDetail.Plan(1, 1, 1, 8192, 4096, 9), plan(8192, 4096, 6000))
        assertEquals(PhotoDetail.Plan(1, 1, 2, 8192, 8192, 9), plan(8192, 16384, 4096))
    }
    @Test fun aTopBottomPanoramaNeedsFourParts() {
        val it = plan(16384, 16384, 5792)!!
        assertEquals(4, it.parts); assertEquals(1, it.sample); assertEquals(16384, it.width); assertEquals(16384, it.height)
    }
    @Test fun moreThanFourPartsAreHalved() {
        val it = plan(24000, 12000, 8192)!!
        assertEquals(2, it.sample); assertEquals(12000, it.width); assertEquals(6000, it.height)
        val small = plan(16384, 8192, 4096, 4096)!!
        assertEquals(2, small.sample); assertEquals(2, small.across); assertEquals(4096, small.partWidth)
    }
    @Test fun nothingToGainIsNoPlan() {
        assertNull(plan(8192, 4096, 8192)); assertNull(plan(8192, 4096, 7600)); assertNull(plan(0, 4096, 1)); assertNull(plan(16384, 8192, 8192, 512))
        assertNull(plan(20000, 40, 8192))
    }
    @Test fun eachLensCircleIsOnePartAsDenseAsItWas() {
        fun lens(width: Int, height: Int, shown: Int, fov: Int, across: Int, down: Int, limit: Int = 8192) =
            PhotoDetail.lensPlan(width, height, limit, limit, shown, PhotoDetail.Lens(fov, across, down))
        // The pictures of 2026-12-28: two circles of 180 degrees.
        assertEquals(PhotoDetail.Plan(1, 2, 1, 6944, 6944, 9), lens(13888, 6944, 8192, 180, 2, 1))
        assertEquals(PhotoDetail.Plan(1, 1, 2, 6944, 6944, 9), lens(6944, 13888, 4096, 180, 1, 2))
        assertEquals(PhotoDetail.Plan(1, 1, 1, 8192, 8192, 9), lens(12000, 9000, 8192, 180, 1, 1))
        // A wider lens has the same pixels over more degrees; the sphere is still 180 high.
        val wide = lens(16384, 8192, 8192, 200, 2, 1)!!
        assertEquals(8192, wide.partWidth); assertEquals(8192 * 180 / 200 / 4 * 4, wide.partHeight)
        // Padding beside the circles is no detail.
        assertEquals(6000, lens(16000, 6000, 8192, 180, 2, 1)!!.partWidth)
        assertNull("nothing to gain", lens(8192, 4096, 8192, 180, 2, 1)); assertNull(lens(9000, 4500, 8192, 180, 2, 1))
        assertNull("the runtime's limit leaves nothing", lens(13888, 6944, 8192, 180, 2, 1, 4096))
        assertNull(lens(13888, 6944, 8192, 0, 2, 1)); assertNull(lens(13888, 6944, 8192, 360, 2, 1)); assertNull(lens(13888, 6944, 8192, 180, 0, 1)); assertNull(lens(0, 0, 1, 180, 1, 1))
    }
    @Test fun partsStayInsideTheSource() {
        for ((width, height) in listOf(16383 to 8191, 13001 to 6501, 20001 to 9999, 11520 to 11520)) {
            val it = plan(width, height, 1024)!!
            assertTrue(it.width * it.sample <= width && it.height * it.sample <= height)
            assertTrue(it.partWidth <= 8192 && it.partHeight <= 8192 && it.parts <= PhotoDetail.MAX_PARTS)
        }
    }
    @Test fun levelsFollowEachOther() {
        val it = plan(16384, 8192, 8192)!!
        assertEquals(32 * mib, it.levelBytes(0)); assertEquals(16384L, it.rowBytes(0)); assertEquals(32 * mib, it.levelOffset(1))
        assertEquals(it.levelOffset(8) + 32L / 4 * 8 * 8, it.partBytes)
        assertEquals(it.partBytes * 2, it.bytes); assertTrue(it.bytes in 85 * mib..86 * mib)
        // Sizes that do not divide by four, as thru3d_etc2_level_size counts them.
        val odd = PhotoDetail.Plan(1, 1, 1, 334, 2053, 2)
        assertEquals(84L * 514 * 8, odd.levelBytes(0)); assertEquals(42L * 257 * 8, odd.levelBytes(1))
    }
    @Test fun moreMemoryDecodesMoreRowsAtOnce() {
        val it = plan(16384, 8192, 8192)!!
        assertEquals(4096, PhotoDetail.bandRows(it, 600 * mib, false)); assertEquals(2048, PhotoDetail.bandRows(it, 300 * mib, false))
        assertEquals(1024, PhotoDetail.bandRows(it, 64 * mib, false)); assertEquals(0, PhotoDetail.bandRows(it, 63 * mib, false))
        assertEquals(0, PhotoDetail.bandRows(it, -1, false))
        assertEquals(-1024, PhotoDetail.bandRows(it, 64 * mib, true)); assertEquals(0, PhotoDetail.bandRows(it, 63 * mib, true))
        assertEquals("a wider picture keeps bands to 256 MB", 2048, PhotoDetail.bandRows(PhotoDetail.Plan(1, 4, 1, 8192, 4096, 9), 4096 * mib, false))
    }

    private fun jpeg(frame: Int, width: Int, height: Int, vararg sampling: Int): ByteArray {
        val head = mutableListOf(0xFF, 0xD8, 0xFF, 0xE0, 0, 6, 1, 2, 3, 4, 0xFF, 0xC4, 0, 4, 9, 9,
            0xFF, frame, 0, 8 + sampling.size * 3, 8, height shr 8, height and 255, width shr 8, width and 255, sampling.size)
        sampling.forEachIndexed { i, s -> head += listOf(i + 1, s, 0) }
        head += listOf(0xFF, 0xDA, 0, 2, 0xFF, 0xD9)
        return ByteArray(head.size) { head[it].toByte() }
    }
    @Test fun aProgressiveJpegKeepsTheWholePictureWhileDecoding() {
        fun bytes(data: ByteArray) = PhotoDetail.progressiveBytes(ByteArrayInputStream(data))
        assertEquals(16384L * 8192 * 3, bytes(jpeg(0xC2, 16384, 8192, 0x22, 0x11, 0x11)))
        assertEquals(16384L * 8192 * 6, bytes(jpeg(0xC2, 16384, 8192, 0x11, 0x11, 0x11)))
        assertEquals(16384L * 8192 * 2, bytes(jpeg(0xC2, 16384, 8192, 0x11)))
        assertEquals(0L, bytes(jpeg(0xC0, 16384, 8192, 0x22, 0x11, 0x11)))
        val whole = jpeg(0xC2, 16384, 8192, 0x22, 0x11, 0x11)
        for (length in 0 until 30) bytes(whole.copyOf(length)) // truncated files end, whatever they say
        assertEquals(0L, bytes(byteArrayOf(1, 2, 3)))
    }
}
