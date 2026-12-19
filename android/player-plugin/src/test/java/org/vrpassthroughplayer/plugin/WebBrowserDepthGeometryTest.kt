package org.vrpassthroughplayer.plugin

import org.junit.Assert.*
import org.junit.Test

class WebBrowserDepthGeometryTest {
    @Test fun onlyPcStereoAcceptsTwoUhdEyes() {
        for ((w, h) in listOf(2560 to 1440, 3840 to 2160)) {
            assertTrue(WebBrowserDepthGeometry.validEyeSize(w, h, 9))
            assertTrue(WebBrowserDepthGeometry.validSurfaceSize(9, 2 * w, h))
            for (id in listOf(1, 4, 8)) {
                assertFalse(WebBrowserDepthGeometry.validEyeSize(w, h, id))
                assertFalse(WebBrowserDepthGeometry.validSurfaceSize(id, 2 * w, h))
            }
        }
        assertTrue(WebBrowserDepthGeometry.validSurfaceSize(8, 3840, 2160))
        assertFalse(WebBrowserDepthGeometry.validSurfaceSize(9, 7679, 2160))
        assertFalse(WebBrowserDepthGeometry.validSurfaceSize(9, 7682, 2160))
        assertFalse(WebBrowserDepthGeometry.validSurfaceSize(9, 7680, 2161))
        assertFalse(WebBrowserDepthGeometry.validSurfaceSize(9, 30, 16))
    }

    @Test fun stereoOutputAllowsFullHdInEitherOrientation() {
        assertTrue(WebBrowserDepthGeometry.validEyeSize(1920, 1080))
        assertTrue(WebBrowserDepthGeometry.validEyeSize(1080, 1920))
        assertTrue(WebBrowserDepthGeometry.validEyeSize(1920, 1920))
        assertTrue(WebBrowserDepthGeometry.validEyeSize(2048, 16))
        assertFalse(WebBrowserDepthGeometry.validEyeSize(2049, 1080))
        assertFalse(WebBrowserDepthGeometry.validEyeSize(1080, 1921))
        assertFalse(WebBrowserDepthGeometry.validEyeSize(15, 1536))
        assertFalse(WebBrowserDepthGeometry.validEyeSize(1536, 15))
    }

    private val identity = floatArrayOf(1f,0f,0f,0f, 0f,1f,0f,0f, 0f,0f,1f,0f, 0f,0f,0f,1f)
    @Test fun focusedTopLeftCornersSurviveProducerTransform() {
        // SurfaceTexture's producer flip is composed with the top-left focus crop.
        val producer = identity.copyOf().apply { this[5] = -1f; this[13] = 1f }
        val out = FloatArray(16)
        WebBrowserDepthGeometry.transform(producer, floatArrayOf(.2f,.1f,.3f,.6f), out)
        fun point(x: Float, y: Float) = floatArrayOf(out[0]*x+out[4]*y+out[12], out[1]*x+out[5]*y+out[13])
        assertArrayEquals(floatArrayOf(.2f,.1f), point(0f,1f), .00001f)
        assertArrayEquals(floatArrayOf(.5f,.7f), point(1f,0f), .00001f)
    }
    @Test fun fullPageDoesNotAlterProducerTransform() {
        val producer = identity.copyOf().apply { this[0] = .9f; this[12] = .04f; this[13] = .08f }
        val out = FloatArray(16)
        WebBrowserDepthGeometry.transform(producer, floatArrayOf(0f,0f,1f,1f), out)
        assertArrayEquals(producer, out, .000001f)
    }
    @Test fun malformedRegionsNeverReachGpu() {
        for (c in listOf(floatArrayOf(0f,0f,1f), floatArrayOf(Float.NaN,0f,1f,1f),
            floatArrayOf(0f,0f,Float.POSITIVE_INFINITY,1f), floatArrayOf(-.1f,0f,.5f,.5f),
            floatArrayOf(.8f,0f,.3f,.5f), floatArrayOf(0f,0f,0f,.5f))) assertFalse(WebBrowserDepthGeometry.valid(c))
        assertTrue(WebBrowserDepthGeometry.valid(floatArrayOf(.8f,.8f,.2f,.2f)))
    }
}
