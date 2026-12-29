package org.vrpassthroughplayer.plugin

import org.junit.Assert.assertEquals
import org.junit.Test

/** The size a fisheye frame unrolls to on the layer copy: VideoLayer.fisheye_picture_size's rule (test_fisheye_layer.gd). */
class LayerCopyLensTest {
    private fun lens(layout: Int, fov: Double, density: Float, half: Boolean = false) = floatArrayOf(layout.toFloat(), if (half) 1f else 0f,
        fov.toFloat(), Math.toRadians(fov).toFloat(), Math.toRadians(minOf(fov, 180.0)).toFloat(), density)

    @Test fun takesTheDensityOfTheLens() {
        assertEquals(5760 to 2880, LayerCopy.lensSize(8192, 4096, lens(1, 180.0, 16f), 0))
        assertEquals(6080 to 2880, LayerCopy.lensSize(8192, 4096, lens(1, 190.0, 16f), 0))
        assertEquals(7616 to 3600, LayerCopy.lensSize(8192, 4096, lens(1, 190.0, 20f), 0))
        assertEquals("one above the other", 2880 to 5760, LayerCopy.lensSize(4096, 8192, lens(2, 180.0, 16f), 0))
        assertEquals("one picture", 2880 to 2880, LayerCopy.lensSize(4096, 4096, lens(0, 180.0, 16f), 0))
    }

    @Test fun isNeverFinerThanTheFrameNorWiderThanTheOutput() {
        assertEquals(3840 to 1920, LayerCopy.lensSize(3840, 1920, lens(1, 180.0, 20f), 0))
        assertEquals(4096 to 2048, LayerCopy.lensSize(8192, 4096, lens(1, 180.0, 16f), 4096))
        assertEquals("half-width eyes at their full width", 5760 to 2880, LayerCopy.lensSize(4096, 4096, lens(1, 180.0, 16f, true), 0))
    }
}
