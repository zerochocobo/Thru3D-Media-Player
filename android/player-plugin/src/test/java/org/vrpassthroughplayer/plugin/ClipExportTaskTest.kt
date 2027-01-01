package org.vrpassthroughplayer.plugin

import org.junit.Assert.*
import org.junit.Test
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit

class ClipExportTaskTest {
    @Test fun acceptedCancellationInterruptsOnceAndPreventsPublication() {
        val task = ClipExportTask()
        var interrupts = 0
        assertTrue(task.cancel { interrupts++ })
        assertFalse(task.cancel { interrupts++ })
        assertEquals(1, interrupts)
        var published = false
        try { task.commit { published = true }; fail("Cancelled clip published") }
        catch (expected: IllegalStateException) { assertEquals("Clip export cancelled", expected.message) }
        assertFalse(published)
        assertTrue(task.finish())
    }

    @Test fun completedOrFailedJobsRejectLateCancellation() {
        val saved = ClipExportTask()
        saved.commit { }
        assertFalse(saved.cancel { fail("Saved clip interrupted") })
        assertFalse(saved.finish())
        val failed = ClipExportTask()
        assertFalse(failed.finish())
        assertFalse(failed.cancel { fail("Finished job interrupted") })
    }

    /** The render thread asks for a cancel: it must get its answer while the gallery is still busy with the file. */
    @Test fun cancellingDoesNotWaitForARunningPublication() {
        val task = ClipExportTask()
        val entered = CountDownLatch(1); val release = CountDownLatch(1)
        val pool = Executors.newFixedThreadPool(2)
        try {
            val publication = pool.submit { task.commit { entered.countDown(); release.await(10, TimeUnit.SECONDS) } }
            assertTrue(entered.await(5, TimeUnit.SECONDS))
            assertTrue(task.publishing)
            assertFalse(pool.submit<Boolean> { task.cancel { fail("Interrupted a clip being published") } }.get(1, TimeUnit.SECONDS))
            release.countDown()
            publication.get(5, TimeUnit.SECONDS)
            assertFalse(task.publishing)
            assertFalse(task.finish())
        } finally { release.countDown(); pool.shutdownNow() }
    }

    @Test fun publicationAndCancellationCannotBothWin() {
        val pool = Executors.newFixedThreadPool(2)
        try {
            repeat(100) {
                val task = ClipExportTask()
                val start = CountDownLatch(1)
                val publication = pool.submit<Boolean> {
                    assertTrue(start.await(5, TimeUnit.SECONDS))
                    try { task.commit { }; true } catch (_: IllegalStateException) { false }
                }
                val cancellation = pool.submit<Boolean> {
                    assertTrue(start.await(5, TimeUnit.SECONDS))
                    task.cancel { }
                }
                start.countDown()
                assertNotEquals(publication.get(5, TimeUnit.SECONDS), cancellation.get(5, TimeUnit.SECONDS))
            }
        } finally { pool.shutdownNow() }
    }
}
