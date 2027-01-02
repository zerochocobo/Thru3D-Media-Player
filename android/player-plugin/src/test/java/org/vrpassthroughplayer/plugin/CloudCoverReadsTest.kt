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

    @Test fun aSmallPictureBelongsToOneUnchangedListedFile() {
        val path = "/films/a.mp4"
        val request = LocalThumbnailPrefetch.Request("cloud://test$path", "video", 0, 1, emptyList(), size = 100, cloudId = "9", modified = 7, thumb = true)
        val file = CloudFile("a.mp4", false, 100, path, modified = 7, objectId = "9", thumb = true)
        val listed = CloudPlaybackPages.Selection(listOf(file))
        assertSame(file, listed.pictured(path, request))
        for (other in listOf(request.copy(size = 99), request.copy(modified = 8), request.copy(cloudId = "10"))) assertNull(listed.pictured(path, other))
        assertNull(listed.pictured("/films/b.mp4", request))
        assertNull(CloudPlaybackPages.Selection(listOf(CloudFile("a.mp4", false, 100, path, modified = 7, objectId = "9"))).pictured(path, request))
        // Pictures are kept by path: of two films of one name neither may lend the other its picture.
        val pages = CloudPlaybackPages()
        pages.replace("test", "owner", "/films", listOf(file, CloudFile("a.mp4", false, 100, path, modified = 7, objectId = "10", thumb = true)))
        assertNull(pages.forVideo("test", "owner", path).pictured(path, request))
    }

    @Test fun aSmallPictureGivesWayAndMayBeAskedForAgain() {
        val request = LocalThumbnailPrefetch.Request("cloud://test/a.mp4", "video", 0, 1, emptyList(), thumb = true)
        val reads = CloudCoverReads()
        val quiet = LocalThumbnailPrefetch.Work(1, request)
        assertEquals(5, quiet.givingWay(reads, CloudCancellation()) { 5 })
        assertEquals("", quiet.outcome)
        val refused = LocalThumbnailPrefetch.Work(2, request)
        assertNull(reads.foreground { refused.givingWay(reads, CloudCancellation()) { fail("read beside a folder being opened") } })
        assertEquals("busy", refused.outcome)
        val stopped = LocalThumbnailPrefetch.Work(3, request)
        val started = CountDownLatch(1)
        val released = CountDownLatch(1)
        val pool = Executors.newFixedThreadPool(2)
        try {
            val picture = pool.submit<Boolean> {
                runCatching { stopped.givingWay(reads, CloudCancellation()) { stop ->
                    stop.attachAction { released.countDown() }
                    started.countDown()
                    assertTrue(released.await(3, TimeUnit.SECONDS))
                    stop.checkActive()
                } }.isFailure
            }
            assertTrue(started.await(3, TimeUnit.SECONDS))
            assertEquals(true, pool.submit<Boolean> { reads.foreground { true } }.get(3, TimeUnit.SECONDS))
            assertTrue(picture.get(3, TimeUnit.SECONDS))
            assertEquals("busy", stopped.outcome)
        } finally { released.countDown(); pool.shutdownNow() }
        // Cancelled by the list itself, the job reports that and nothing else.
        val cancelled = LocalThumbnailPrefetch.Work(4, request)
        cancelled.cancelled.set(true)
        assertTrue(runCatching { cancelled.givingWay(reads, CloudCancellation()) { 5 } }.isFailure)
        assertEquals("", cancelled.outcome)
    }
}
