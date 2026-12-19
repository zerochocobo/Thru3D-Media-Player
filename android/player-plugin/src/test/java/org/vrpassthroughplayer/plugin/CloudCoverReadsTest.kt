package org.vrpassthroughplayer.plugin

import org.junit.Assert.*
import org.junit.Test
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit

class CloudCoverReadsTest {
    @Test fun onlyOneExactListedPictureCanBeRead() {
        val path = "/album/Film-cover.JPG"
        val request = LocalThumbnailPrefetch.Request("cloud://test$path", "image", 0, 1, emptyList(),
            size = 100, cloudId = "9", modified = 7)
        val file = CloudFile("Film-cover.JPG", false, 100, path, modified = 7, objectId = "9")
        val page = CloudPlaybackPages()
        page.replace("test", "owner", "/album", listOf(file), complete = false)
        val listed = page.forVideo("test", "owner", path)
        assertSame(file, listed.cover(path, request))
        assertNull(listed.cover(path, request.copy(modified = 8)))
        assertNull(listed.cover(path, request.copy(cloudId = "10")))
        assertNull(listed.cover(path, request.copy(kind = "video")))
        assertNull(listed.cover(path, request.copy(size = 99)))
        assertNull(listed.copy(files = listOf(file, file)).cover(path, request))
        assertNull(page.forVideo("test", "owner", "/other/Film-cover.JPG").cover(path, request))
        assertNull(page.forVideo("test", "new-owner", path).cover(path, request))
        for ((name, size) in listOf("discover.jpg" to 10L, "private.jpg" to 10L, "folder.png" to 4194305L, "poster.jpg" to 0L)) {
            val other = CloudFile(name, false, size, "/album/$name", modified = 7, objectId = "9")
            assertNull(listed.copy(files = listOf(other)).cover(other.id, request.copy(size = size)))
        }
    }

    @Test fun foregroundCancelsThenWaitsForTheSingleCoverConnectionToClose() {
        val gate = CloudCoverReads()
        val stop = CloudCancellation()
        val opened = CountDownLatch(1)
        val cancelled = CountDownLatch(1)
        val finishClosing = CountDownLatch(1)
        val pool = Executors.newFixedThreadPool(2)
        try {
            val cover = pool.submit<Boolean> {
                gate.ifIdle(stop) {
                    stop.attachAction { cancelled.countDown() }
                    opened.countDown()
                    finishClosing.await(5, TimeUnit.SECONDS)
                } == true
            }
            assertTrue(opened.await(3, TimeUnit.SECONDS))
            assertNull(gate.ifIdle(CloudCancellation()) { fail("parallel cover") })
            val player = pool.submit<Boolean> {
                gate.foreground {
                    assertNull(gate.ifIdle(CloudCancellation()) { fail("started during playback open") })
                    true
                }
            }
            assertTrue(cancelled.await(3, TimeUnit.SECONDS))
            assertFalse(player.isDone)
            finishClosing.countDown()
            assertTrue(cover.get(3, TimeUnit.SECONDS))
            assertTrue(player.get(3, TimeUnit.SECONDS))
            assertEquals(true, gate.ifIdle(CloudCancellation()) { true })
        } finally { finishClosing.countDown(); pool.shutdownNow() }
    }
}
