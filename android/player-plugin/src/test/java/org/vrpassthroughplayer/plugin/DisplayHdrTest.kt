package org.vrpassthroughplayer.plugin

import org.junit.Assert.assertEquals
import org.junit.Test

class DisplayHdrTest {
    @Test fun namesHdrTypesAndKeepsUnknownOnes() {
        assertEquals("none", DisplayHdr.types(null))
        assertEquals("none", DisplayHdr.types(intArrayOf()))
        // HDR_TYPE_DOLBY_VISION=1, HDR10=2, HLG=3, HDR10_PLUS=4.
        assertEquals("hdr10,hlg,hdr10+,type9", DisplayHdr.types(intArrayOf(2, 3, 4, 9)))
    }

    @Test fun keepsOnlyHdrPropertiesWithPrintableValues() {
        val text = "[ro.build.version.sdk]: [36]\n[persist.pxr.hdr.enable]: [1]\n" +
            "[vendor.display.hdr_mode]: [auto]\n[ro.serialno]: [PA1234]\n[sys.hdr.note]: [bad\u0001value]\nnoise"
        assertEquals(listOf("persist.pxr.hdr.enable=1", "vendor.display.hdr_mode=auto"), DisplayHdr.properties(text))
    }
}
