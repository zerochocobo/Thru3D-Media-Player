package org.vrpassthroughplayer.plugin

import org.junit.Assert.assertEquals
import org.junit.Test

class VideoDepthProfilesTest {
    @Test fun gpuSessionsUseCompatibleZipDepth() {
        val gpu = VideoDepthProfiles.forBackend(cpu = false)
        assertEquals("384x224", gpu.shape)
        assertEquals("depth-mnn/depth_compat.mnn", gpu.asset)
        assertEquals(0, gpu.threads)
    }

    @Test fun cpuSessionsUseTheSmallerGraphOnTwoThreads() {
        val cpu = VideoDepthProfiles.forBackend(cpu = true)
        assertEquals("320x192", cpu.shape)
        assertEquals("depth-mnn/depth_cpu.mnn", cpu.asset)
        assertEquals(2, cpu.threads)
    }
}
