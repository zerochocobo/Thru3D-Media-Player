package org.vrpassthroughplayer.plugin

import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File

class WebMatteWarmupTest {
    @get:Rule val folder = TemporaryFolder()
    private val tag = "87f1ac2998db4e63"

    @Test fun shippedWeightsCannotSatisfyANewPortraitRequest() {
        for (width in listOf(256, 320, 384, 512)) {
            val prefix = "mnn_rvm_${width}x${width}_fp16_"
            val shipped = if (width == 256) "b6b49deb7ef1d37c" else "3d85c8af9d22af9f"
            folder.newFile("$prefix${shipped}_b2.cache").writeBytes(ByteArray(5000))
            val cache = File(folder.root, "${prefix}fab0abcd12345678_b2.cache")
            assertEquals("updated", RvmWarmup.reason(cache, "lite", null))
            assertEquals("updated", RvmWarmup.reason(cache, "lite", shipped))
            assertEquals("first", RvmWarmup.reason(cache, "fast", null))
            RvmWarmup.borrow(cache)
            assertEquals(false, cache.exists())
        }
    }

    @Test fun previousLiteDoesNotWarmEitherNewModel() {
        for (width in listOf(256, 320, 384, 512)) {
            val prefix = "mnn_rvm_${width}x${width}_fp16_"
            folder.newFile("$prefix$tag.cache").writeBytes(ByteArray(4097))
            val next = if (width == 256) "b6b49deb7ef1d37c" else "3d85c8af9d22af9f"
            val cache = File(folder.root, "$prefix$next.cache")
            assertEquals("updated", RvmWarmup.reason(cache, "lite", null))
            assertEquals("updated", RvmWarmup.reason(cache, "lite", tag))
            if (width > 256) folder.root.listFiles()!!.filter { it.name.endsWith("$next.cache") }
                .forEach { it.delete() }
            RvmWarmup.borrow(cache)
            assertEquals(false, cache.exists())
            cache.writeBytes(ByteArray(4097))
            assertEquals("", RvmWarmup.reason(cache, "lite", tag))
        }
    }

    @Test fun videoAndPhotoProfilesCanUpgradeEvenAfterTheBrowserIsReady() {
        folder.newFile("mnn_rvm_256x256_fp16_$tag.cache").writeBytes(ByteArray(4097))
        for (profile in listOf("320x320", "512x512")) {
            val cache = File(folder.root, "mnn_rvm_${profile}_fp16_$tag.cache")
            assertEquals("warming", RvmWarmup.reason(cache, "lite", null))
            folder.newFile("mnn_rvm_${profile}_fp16_2adfdf45a4e594ba.cache").writeBytes(ByteArray(4097))
            assertEquals("updated", RvmWarmup.reason(cache, "lite", null))
            cache.writeBytes(ByteArray(4097))
            assertEquals("", RvmWarmup.reason(cache, "lite", null))
        }
    }

    @Test fun oldCacheDistinguishesAnUpgradeFromFirstUse() {
        val cache = File(folder.root, "mnn_rvm_256x256_fp16_$tag.cache")
        assertEquals("first", RvmWarmup.reason(cache, "lite", null))
        val old = folder.newFile("mnn_rvm_256x256_fp16_2adfdf45a4e594ba.cache")
        old.writeBytes(ByteArray(4096))
        assertEquals("first", RvmWarmup.reason(cache, "lite", null))
        old.appendBytes(byteArrayOf(1))
        assertEquals("first", RvmWarmup.reason(cache, "fast", null))
        assertEquals("updated", RvmWarmup.reason(cache, "lite", null))
        cache.writeBytes(ByteArray(4097))
        assertEquals("", RvmWarmup.reason(cache, "lite", "2adfdf45a4e594ba"))
    }

    @Test fun precisionAndBackendChangesDoNotCountAsNewWeights() {
        val cache = File(folder.root, "mnn_rvm_vk_portable_v1_256x256_fp32_${tag}_m4.cache")
        assertEquals("warming", RvmWarmup.reason(cache, "lite", tag))
        assertEquals("updated", RvmWarmup.reason(cache, "lite", "abcd123456780000"))
        folder.newFile("mnn_rvm_320x320_fp16_${tag}_b2.cache").writeBytes(ByteArray(4097))
        assertEquals("warming", RvmWarmup.reason(cache, "lite", null))
    }
}
