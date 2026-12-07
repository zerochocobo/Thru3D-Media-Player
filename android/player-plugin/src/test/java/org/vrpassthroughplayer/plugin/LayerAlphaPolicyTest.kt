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
}
