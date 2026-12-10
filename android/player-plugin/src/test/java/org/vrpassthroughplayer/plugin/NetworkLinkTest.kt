package org.vrpassthroughplayer.plugin

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Test

class NetworkLinkTest {
    @Test fun namesTheBandOfAChannelFrequency() {
        assertEquals("2.4", NetworkLink.band(2412))
        assertEquals("2.4", NetworkLink.band(2484))
        assertEquals("5", NetworkLink.band(5180))
        assertEquals("5", NetworkLink.band(5885))
        assertEquals("6", NetworkLink.band(5955))
        assertEquals("6", NetworkLink.band(7115))
        assertEquals("", NetworkLink.band(0))
        assertEquals("", NetworkLink.band(60480))
    }

    @Test fun namesTheWifiGeneration() {
        assertEquals("ax", NetworkLink.standard(6))
        assertEquals("ac", NetworkLink.standard(5))
        assertEquals("be", NetworkLink.standard(8))
        assertEquals("", NetworkLink.standard(0))
    }

    @Test fun aMissingNetworkIsNamed() {
        assertEquals("none", NetworkLink.transport(null))
    }

    @Test fun theLogRowCarriesOnlyTheKnownFields() {
        val link = JSONObject().put("transport", "wifi").put("band", "5").put("tx_mbps", 866).put("rssi_dbm", -52).put("ssid", "home")
        assertEquals("transport=wifi band=5 tx_mbps=866 rssi_dbm=-52", NetworkLink.row(link))
        assertEquals("transport=ethernet", NetworkLink.row(JSONObject().put("transport", "ethernet")))
    }
}
