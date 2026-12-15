package org.vrpassthroughplayer.plugin

import org.junit.Assert.*
import org.junit.Test

class WebBrowserScreenEdgeTest {
    @Test fun optionalHaloAlphaMustLeaveRoomForThePage() {
        val edge = floatArrayOf(1.6f, 1f, .02f, .05f, .2f, .1f, .6f, .4f)
        for (peak in listOf(0f, .704f, .96f)) assertTrue(WebBrowserScreenEdge.from(edge + peak).enabled)
        for (peak in listOf(-.1f, .97f, 1f, Float.NaN)) assertFalse(WebBrowserScreenEdge.from(edge + peak).enabled)
        assertFalse(WebBrowserScreenEdge.from(edge + floatArrayOf(.6f, 0f)).enabled)
        assertTrue(WebBrowserScreenEdge.from(edge + floatArrayOf(0f, .35f)).enabled)
        assertTrue(WebBrowserScreenEdge.from(edge + floatArrayOf(.96f, .75f)).enabled)
        assertFalse(WebBrowserScreenEdge.from(edge + floatArrayOf(1f, .8f)).enabled)
        assertFalse(WebBrowserScreenEdge.from(edge + floatArrayOf(.6f, 1.01f)).enabled)
    }

    @Test fun shapeAndCropMustBeUsableTogether() {
        val edge = floatArrayOf(1.6f, 1f, .02f, .05f, .2f, .1f, .6f, .4f)
        assertTrue(WebBrowserScreenEdge.from(edge).enabled)
        for (i in edge.indices) {
            assertFalse(WebBrowserScreenEdge.from(edge.copyOf().apply { this[i] = Float.NaN }).enabled)
        }
        for (i in intArrayOf(0, 1, 6, 7)) {
            assertFalse(WebBrowserScreenEdge.from(edge.copyOf().apply { this[i] = 0f }).enabled)
        }
        assertFalse(WebBrowserScreenEdge.from(FloatArray(0)).enabled)
        assertFalse(WebBrowserScreenEdge.from(edge.copyOf(4)).enabled)
    }

    @Test fun radiusAndSoftEdgeCanBeUsedSeparately() {
        val fullEye = floatArrayOf(1f, 1.6f, .02f, 0f, 0f, 0f, 1f, 1f)
        assertTrue(WebBrowserScreenEdge.from(fullEye).enabled)
        fullEye[2] = 0f
        assertFalse(WebBrowserScreenEdge.from(fullEye).enabled)
        fullEye[3] = .04f
        assertTrue(WebBrowserScreenEdge.from(fullEye).enabled)
    }
}
