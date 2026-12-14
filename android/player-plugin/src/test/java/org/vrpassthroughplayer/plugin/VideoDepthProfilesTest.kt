package org.vrpassthroughplayer.plugin

import org.junit.Assert.assertEquals
import org.junit.Test

class VideoDepthProfilesTest {
    @Test fun adreno650StretchNeedsBothTheTargetPackageAndACpuSession() {
        val cpu = VideoDepthProfiles.forBackend(true)
        val gpu = VideoDepthProfiles.forBackend(false)
        for (platform in listOf("pico", "quest", "openxr", "")) {
            assertEquals(platform, platform == "pico" || platform == "quest",
                VideoDepthProfiles.allowStretch650(platform, cpu.threads))
            assertEquals(platform, false, VideoDepthProfiles.allowStretch650(platform, gpu.threads))
        }
    }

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
