package org.vrpassthroughplayer.plugin

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class LayerAlphaPolicyTest {
    private fun spacePro(incremental: String?, property: String = "") =
        LayerAlphaPolicy.allowed("Pico", "Pico", "swan", incremental, property)

    @Test fun spaceProLeavesTheLayerFromTheReportedSystemBuild() {
        assertFalse(spacePro("20261204022939"))
        assertFalse(spacePro("20270101000000"))
    }

    @Test fun anEarlierOrUnreadableSystemBuildKeepsTheLayer() {
        assertTrue(spacePro("20261128140327"))
        assertTrue(spacePro("20261204022938"))
        assertTrue(spacePro("eng.user"))
        assertTrue(spacePro(""))
        assertTrue(spacePro(null))
    }

    @Test fun everyOtherHeadsetKeepsTheLayer() {
        assertTrue(LayerAlphaPolicy.allowed("Pico", "Pico", "sparrow", "20270101000000"))
        assertTrue(LayerAlphaPolicy.allowed("Pico", "Pico", "swan2", "20270101000000"))
        assertTrue(LayerAlphaPolicy.allowed("Oculus", "oculus", "eureka", "51154110173600510"))
        assertTrue(LayerAlphaPolicy.allowed("Oculus", "oculus", "swan", "20270101000000"))
        assertTrue(LayerAlphaPolicy.allowed(null, null, null, null))
    }

    @Test fun theDebugPropertyDecidesOnAnyHeadset() {
        assertTrue(spacePro("20261204022939", "1"))
        assertFalse(spacePro("20261128140327", "0"))
        assertFalse(LayerAlphaPolicy.allowed("Oculus", "oculus", "eureka", "51154110173600510", "0"))
    }

    @Test fun picoHeadsetsBeforeThe4UltraLeaveTheLayerForTheEyeBuffers() {
        for (sdk in listOf(29, 32, 33)) {
            assertFalse(LayerAlphaPolicy.allowed("Pico", "Pico", "PICOA8110", "5.13.7", sdk = sdk))
            assertFalse(LayerAlphaPolicy.picture("Pico", "Pico", "PICOA8110", "5.13.7"))
        }
        assertTrue(LayerAlphaPolicy.allowed("Pico", "Pico", "sparrow", "5.14.0", sdk = 34))
        assertTrue(LayerAlphaPolicy.allowed("Oculus", "oculus", "hollywood", "5115", sdk = 32)) // Quest 2
        assertTrue(LayerAlphaPolicy.allowed("Pico", "Pico", "PICOA8110", "5.13.7", "1", 29))
    }

    @Test fun onlyFirstGenerationEyeBufferAlphaFollowsTheOutputSize() {
        for (first in listOf(true, false)) for (layer in listOf(true, false))
            assertTrue(LayerAlphaPolicy.outputSize(alpha = false, layerAlpha = layer, firstGeneration = first)) // unchanged
        assertTrue(LayerAlphaPolicy.outputSize(alpha = true, layerAlpha = false, firstGeneration = true)) // 4CANA2DB
        assertFalse(LayerAlphaPolicy.outputSize(alpha = true, layerAlpha = true, firstGeneration = true)) // Quest 2's mask layer
        assertFalse(LayerAlphaPolicy.outputSize(alpha = true, layerAlpha = false, firstGeneration = false))
    }

    @Test fun onlySpaceProsDecemberSystemTakesItsOwnPicture() {
        assertTrue(LayerAlphaPolicy.picture("Pico", "Pico", "swan", "20261204022939"))
        assertFalse(LayerAlphaPolicy.picture("Pico", "Pico", "swan", "20261128140327"))
        assertFalse(LayerAlphaPolicy.picture("Oculus", "oculus", "eureka", "51154110173600510"))
        assertTrue(LayerAlphaPolicy.picture("Oculus", "oculus", "eureka", "51154110173600510", "0"))
        assertFalse(LayerAlphaPolicy.picture("Pico", "Pico", "swan", "20261204022939", "1"))
    }
}
