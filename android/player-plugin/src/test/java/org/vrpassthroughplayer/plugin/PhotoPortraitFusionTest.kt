package org.vrpassthroughplayer.plugin

import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.io.File
import org.junit.Assert.*
import org.junit.Test

class PhotoPortraitFusionTest {
    private val n = PhotoPortrait.EDGE
    private val s = n * n
    private fun bytes(channels: Int = 1) = ByteBuffer.allocateDirect(s * channels * 4).order(ByteOrder.LITTLE_ENDIAN)
    private fun flat(value: Float) = bytes().apply { asFloatBuffer().put(FloatArray(s) { value }) }

    @Test fun reducedInputIsCentredPlanarRgbWithBlackMargin() {
        val image = bytes(3)
        val x = image.asFloatBuffer()
        for (c in 0..2) for (i in 0 until s) x.put((c + (i % n) / 512f) / 3f)
        val copy = PhotoPortraitFusion.second(image)
        assertTrue(copy.isDirect)
        assertEquals(0, copy.position())
        assertEquals(0, image.position())
        val y = copy.asFloatBuffer()
        for (c in 0..2) {
            val p = c * s + 96 * n + 96
            assertEquals(0f,y[p - 1],0f)
            assertEquals(0f,y[p - n],0f)
            assertEquals(0f,y[p + 320],0f)
            assertEquals(0f,y[p + 320 * n],0f)
            assertEquals((c + .3f / 512f) / 3f, y[p], 1e-6f)
            assertEquals((c + 510.7f / 512f) / 3f, y[p + 319 * n + 319], 1e-6f)
        }
    }

    @Test fun restoresSurroundedDropoutsWithoutFillingRealGapsOrDistantObjects() {
        val a = flat(0f)
        val b = flat(0f)
        val x = a.asFloatBuffer()
        val y = b.asFloatBuffer()
        for (j in 90..400) for (i in 90..400) x.put(j*n+i, .98f)
        for (j in 160..340) for (i in 160..340) y.put(j*n+i, 1f)
        for (j in 192..207) for (i in 192..207) x.put(j*n+i, .02f)
        // A deliberate gap observed by both scales.
        for (j in 240..272) for (i in 240..272) {
            x.put(j*n+i, 0f)
            y.put(j*n+i, 0f)
        }
        // Isolated secondary false positive and a thin high-confidence primary limb.
        for (j in 103..122) for (i in 103..122) y.put(j*n+i, 1f)
        x.put(450*n+240, .95f)
        val out = PhotoPortraitFusion.merge(a,b)
        assertEquals(1f,out[200*n+200],1e-5f)
        assertEquals(0f,out[256*n+256],0f)
        assertEquals(0f,out[25*n+25],0f)
        assertTrue(out[450*n+240] >= .92f)
        assertTrue(out.all { it.isFinite() && it in 0f..1f })
    }

    @Test fun oneSidedContourCannotGrowAcrossTheBackground() {
        val a = flat(0f)
        val other = flat(1f)
        val primary = a.asFloatBuffer()
        // End a tall, solid arm just to the left of the probe. For the
        // probe at y=256 the arm must be far enough away that neither the
        // top nor bottom strip can use it.
        for (y in 224..288) for (x in 192..223) primary.put(y*n+x,1f)
        assertEquals(0f,PhotoPortraitFusion.merge(a,other)[256*n+256],1e-6f)
        for (y in 224..288) for (x in 289..320) primary.put(y*n+x,1f)
        assertEquals(1f,PhotoPortraitFusion.merge(a,other)[256*n+256],1e-6f)
    }

    @Test fun localAgreementAndFiniteSecondaryRequired() {
        assertEquals(.2f,PhotoPortraitFusion.combine(.2f,1f,.1f,1f,.96f,.9f,1f),0f)
        assertEquals(.2f,PhotoPortraitFusion.combine(.2f,1f,1f,1f,.96f,0f,1f),0f)
        assertEquals(.2f,PhotoPortraitFusion.combine(.2f,1f,1f,1f,.96f,.9f,.2f),0f)
        assertEquals(.98f,PhotoPortraitFusion.combine(.98f,.1f,.02f,.1f,.02f,0f,0f),0f)
        assertEquals(.3f,PhotoPortraitFusion.combine(.3f,.03f,.01f,.1f,.9f,0f,0f),0f)
        assertTrue(PhotoPortraitFusion.combine(.3f,.01f,0f,.02f,.1f,0f,0f)<.02f)
        val b = flat(1f)
        b.asFloatBuffer().put(256*n+256, Float.NaN)
        assertTrue(PhotoPortraitFusion.merge(flat(.48f),b).all { it == .48f })
    }

    @Test fun maskIdentityFollowsModelBytesAndProcessingRevision() {
        val a = File("mnn_rvm_512x512_fp16_0123456789abcdef.cache")
        val batch = File("mnn_rvm_512x512_fp32_0123456789abcdef_b2.cache")
        val updated = File("mnn_rvm_512x512_fp16_1123456789abcdef.cache")
        val key = PhotoPortrait.maskKey("lite",a)
        assertTrue(key.startsWith("v3-"))
        assertEquals(key,PhotoPortrait.maskKey("lite",batch))
        assertNotEquals(key,PhotoPortrait.maskKey("fast",a))
        assertNotEquals(key,PhotoPortrait.maskKey("lite",updated))
    }
}
