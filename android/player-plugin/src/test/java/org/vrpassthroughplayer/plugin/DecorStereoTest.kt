package org.vrpassthroughplayer.plugin

import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File
import java.nio.ByteBuffer
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

class DecorStereoTest {
    @get:Rule val folder = TemporaryFolder()
    private val key = "1234567890abcdef".repeat(2)
    private val other = "a".repeat(32)

    @Test fun leavingTheSceneCancelsJobsAndRejectsLateRequests() {
        val entered = CountDownLatch(1)
        val resume = CountDownLatch(1)
        val drained = CountDownLatch(1)
        val events = mutableListOf<Int>()
        val bridge = DecorStereo({
            if (entered.count > 0) {
                entered.countDown()
                resume.await(10, TimeUnit.SECONDS)
            } else drained.countDown()
            null
        }, { false }) { token, _ -> events.add(token) }
        bridge.use {
            try {
                assertFalse(it.request(0, "", key, 768, 0.6f))
                assertTrue(it.request(1, "", key, 768, 0.6f))
                assertTrue(entered.await(10, TimeUnit.SECONDS))
                assertFalse(it.request(1, "", key, 768, 0.6f))
                it.cancel(1)
                assertTrue(it.request(2, "", key, 768, 0.6f))
                it.forget(key) // also cancels queued requests for this image
            } finally { resume.countDown() }
            assertTrue(drained.await(10, TimeUnit.SECONDS))
            assertTrue(events.isEmpty())
        }
        assertFalse(bridge.request(3, "", key, 768, 0.6f))
    }

    @Test fun tenToTwoHundredPercentKeepsTheRequestedStrengthAndDistinctPairs() {
        val strengths = listOf(0.1f, 1f, 1.5f, 2f)
        val pictures = strengths.map { DecorStereoStore.Picture(key, 1280, it, 16, 10) }
        assertEquals(strengths, pictures.map { it.strength })
        assertEquals(strengths.size, pictures.map { it.file }.toSet().size)
        assertEquals(3, (0..2).map { DecorStereoStore.Picture(key, 1280, 1f, 16, 10, it).file }.toSet().size)
        for (invalid in listOf(0.09f, 2.01f, Float.POSITIVE_INFINITY, Float.NaN)) {
            assertFalse(DecorStereoStore.valid(key, 1280, invalid))
        }
    }

    @Test fun unrotatedEyeDimensionsAndFullPairMetadata() {
        for ((w, h, expected) in listOf(Triple(8192, 6144, 1024 to 768), Triple(360, 480, 360 to 480),
            Triple(1601, 1301, 1024 to 832), Triple(160, 32768, 5 to 1024))) {
            val p = DecorStereoStore.Picture(key, 1024, 0.5f, w, h)
            assertEquals(expected, p.w to p.h)
            assertTrue(p.sample > 0 && p.sample and (p.sample - 1) == 0)
            val payload = JSONObject(p.ready(File(folder.root, p.file)))
            assertEquals(p.w * 2, payload.getInt("width"))
            assertEquals(p.h, payload.getInt("height"))
            assertEquals(p.bytes, payload.getInt("width") * payload.getInt("height") * 4)
            assertEquals(p.file, File(payload.getString("path")).name)
        }
        assertFalse(DecorStereoStore.valid(key, 2049, 0.6f))
        assertFalse(DecorStereoStore.valid("../$key", 1024, 0.8f))
    }

    @Test fun onlyPrivatePropsCanBeConverted() {
        val files = folder.newFolder()
        val library = File(files, "scene_props/sources").apply { mkdirs() }
        val source = File(library, "$key.jpg").apply { writeText("original") }
        val elsewhere = File(files, source.name).apply { writeText("other") }
        assertEquals(source.canonicalFile, DecorStereoStore.source(files, source.path, key))
        assertThrows(IllegalArgumentException::class.java) { DecorStereoStore.source(files, source.path, other) }
        assertThrows(IllegalArgumentException::class.java) { DecorStereoStore.source(files, elsewhere.path, key) }
        assertThrows(IllegalArgumentException::class.java) { DecorStereoStore.source(files, File(library, "../../${source.name}").path, key) }
    }

    @Test fun hitsRequireTheSamePictureAndSettingsAndAnIntactPair() {
        val store = DecorStereoStore(folder.root)
        val a = DecorStereoStore.Picture(key, 1024, 0.5f, 16, 10)
        assertNull(store.find(a))
        val saved = store.save(a, ByteBuffer.allocate(a.bytes)) {}
        assertEquals(saved, store.find(a))
        assertNull(store.find(DecorStereoStore.Picture(other, 1024, 0.5f, 16, 10)))
        assertNull(store.find(DecorStereoStore.Picture(key, 2048, 0.5f, 16, 10)))
        assertNull(store.find(DecorStereoStore.Picture(key, 1024, 1f, 16, 10)))
        saved.writeBytes(ByteArray(10))
        assertNull(store.find(a))
        assertThrows(InterruptedException::class.java) {
            store.save(a, ByteBuffer.allocate(a.bytes)) { throw InterruptedException() }
        }
        assertNull(store.find(a))
        assertFalse(saved.parentFile!!.listFiles()!!.any { it.extension == "tmp" })
    }

    @Test fun evictionAndLibraryRemovalOnlyTouchDerivedPictures() {
        val cache = folder.newFolder("cache")
        val original = folder.newFile("$key.png").apply { writeText("unchanged") }
        val a = DecorStereoStore.Picture(key, 1024, 0.5f, 16, 10)
        val b = DecorStereoStore.Picture(key, 1024, 1f, 16, 10)
        val c = DecorStereoStore.Picture(other, 1024, 0.5f, 16, 10)
        val store = DecorStereoStore(cache, 2L * a.bytes)
        store.save(a, ByteBuffer.allocate(a.bytes)) {}.setLastModified(100000)
        store.save(b, ByteBuffer.allocate(b.bytes)) {}.setLastModified(200000)
        assertNotNull(store.find(a))
        store.save(c, ByteBuffer.allocate(c.bytes)) {}
        assertNull(store.find(b))
        assertNotNull(store.find(a))
        assertEquals(2L to 2L*a.bytes, PhotoCache.usage(cache, "photo"))
        PhotoCache.clear(cache, emptySet(), leftovers = true)
        assertNotNull(store.find(c))
        store.forget(key)
        assertNull(store.find(a))
        assertNotNull(store.find(c))
        PhotoCache.clear(cache, emptySet(), category = "photo")
        assertNull(store.find(c))
        assertEquals("unchanged", original.readText())
    }
}
