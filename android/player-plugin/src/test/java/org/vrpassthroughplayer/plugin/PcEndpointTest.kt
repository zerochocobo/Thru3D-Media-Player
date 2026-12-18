package org.vrpassthroughplayer.plugin

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class PcEndpointTest {
    @Test fun acceptsPrivateIPv4AndCustomPorts() {
        for (address in listOf("10.0.0.1","172.16.0.1","172.31.255.254","192.168.1.10")) {
            assertTrue(PcEndpoint.valid(address, 47989))
            assertTrue(PcEndpoint.valid(address, 48100))
        }
    }

    @Test fun rejectsMalformedOrExternalDestinations() {
        for (address in listOf("","127.0.0.1","169.254.169.254","172.15.0.1","172.32.0.1","8.8.8.8",
                "192.168.2.256","10.01.0.1","10.0.0.1/path","10.0.0.1:47989","192.168.1","10.0.0.1@host",
                "192.168.1.1\n","[::1]")) {
            assertFalse(address, PcEndpoint.valid(address,47989))
        }
        for (port in listOf(-1,0,65536)) assertFalse(PcEndpoint.valid("192.168.1.5",port))
    }
}
