package org.vrpassthroughplayer.plugin

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class PcEndpointTest {
    @Test fun profilesKeepExistingIdsAndAllowDoubleWide1080p() {
        val profiles = listOf(
            PcConnection.StreamProfile(1920,1080,20000,false),
            PcConnection.StreamProfile(1280,720,10000,false),
            PcConnection.StreamProfile(2560,1440,40000,true),
            PcConnection.StreamProfile(3840,2160,80000,true),
            PcConnection.StreamProfile(3840,1080,44000,true))
        profiles.forEachIndexed { id, expected -> org.junit.Assert.assertEquals(expected, PcConnection.streamProfile(id)) }
        org.junit.Assert.assertEquals(profiles.first(), PcConnection.streamProfile(99))
    }

    @Test fun bitrateOverridesOnlyTheRateAndInvalidValuesKeepThePreset() {
        for (id in 0..4) {
            val preset = PcConnection.streamProfile(id)
            for (rate in listOf(5, 37, 150)) {
                org.junit.Assert.assertEquals(preset.copy(kbps = rate * 1000), PcConnection.streamProfile(id, rate))
            }
            for (rate in listOf(-1, 0, 4, 151, Int.MAX_VALUE)) {
                org.junit.Assert.assertEquals(preset, PcConnection.streamProfile(id, rate))
            }
        }
    }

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
