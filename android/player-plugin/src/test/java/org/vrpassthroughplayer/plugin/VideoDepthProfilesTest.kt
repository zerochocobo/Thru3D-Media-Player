package org.vrpassthroughplayer.plugin

import org.junit.Assert.assertEquals
import org.junit.Test

class VideoDepthProfilesTest {
    @Test fun adreno650StretchNeedsBothTheTargetPackageAndACpuSession() {
        for (own in listOf(true, false)) for (platform in listOf("pico", "quest", "openxr", "")) {
            val cpu = VideoDepthProfiles.forBackend(true, own)
            val gpu = VideoDepthProfiles.forBackend(false, own)
            assertEquals(platform, platform == "pico" || platform == "quest",
                VideoDepthProfiles.allowStretch650(platform, cpu.threads))
            assertEquals(platform, false, VideoDepthProfiles.allowStretch650(platform, gpu.threads))
        }
    }

    @Test fun gpuSessionsUseCompatibleZipDepth() {
        val gpu = VideoDepthProfiles.forBackend(cpu = false, own = false)
        assertEquals("384x224", gpu.shape)
        assertEquals("depth-mnn/depth_compat.mnn", gpu.asset)
        assertEquals(0, gpu.threads)
    }

    @Test fun cpuSessionsUseTheSmallerGraphOnTwoThreads() {
        val cpu = VideoDepthProfiles.forBackend(cpu = true, own = false)
        assertEquals("320x192", cpu.shape)
        assertEquals("depth-mnn/depth_cpu.mnn", cpu.asset)
        assertEquals(2, cpu.threads)
    }

    /** Behind the model everything works on maps of its size: the two models must not differ in it. */
    @Test fun ownModelTakesTheSamePicturesOnTheSameThreads() {
        assertEquals("depth-mnn/thru3d_depth.mnn", VideoDepthProfiles.forBackend(cpu = false, own = true).asset)
        assertEquals("depth-mnn/thru3d_depth_cpu.mnn", VideoDepthProfiles.forBackend(cpu = true, own = true).asset)
        for (cpu in listOf(true, false)) {
            val own = VideoDepthProfiles.forBackend(cpu, true); val zip = VideoDepthProfiles.forBackend(cpu, false)
            assertEquals(zip.shape, own.shape); assertEquals(zip.threads, own.threads)
        }
    }

    /** It gives way to the model without where it cannot run, with buffers already made for it. */
    @Test fun theModelWithAMemoryTakesTheSamePicturesOnTheSameThreads() {
        assertEquals("depth-mnn/thru3d_memory.mnn", VideoDepthProfiles.forBackend(cpu = false, own = true, memory = true).asset)
        assertEquals("depth-mnn/thru3d_memory_cpu.mnn", VideoDepthProfiles.forBackend(cpu = true, own = true, memory = true).asset)
        for (cpu in listOf(true, false)) {
            val memory = VideoDepthProfiles.forBackend(cpu, true, memory = true); val own = VideoDepthProfiles.forBackend(cpu, true)
            assertEquals(own.shape, memory.shape); assertEquals(own.threads, memory.threads)
            assertEquals("ZipDepth has none", VideoDepthProfiles.forBackend(cpu, false), VideoDepthProfiles.forBackend(cpu, false, memory = true))
        }
    }
}
