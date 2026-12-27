package org.vrpassthroughplayer.plugin

import org.junit.After
import org.junit.Assert.*
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File
import java.util.concurrent.ArrayBlockingQueue
import java.util.concurrent.CountDownLatch
import java.util.concurrent.ThreadPoolExecutor
import java.util.concurrent.TimeUnit

class CapabilityRefreshTest {
    @get:Rule val folder = TemporaryFolder()
    private val mode = PlaybackPrivacy.mode
    private val errors = mutableListOf<String>()
    private val taken = CountDownLatch(1)
    private val release = CountDownLatch(1)
    // Park the job after dequeue. Cancelling the queue alone would not stop this write.
    private val io = object : ThreadPoolExecutor(1, 1, 0, TimeUnit.SECONDS, ArrayBlockingQueue<Runnable>(4)) {
        override fun beforeExecute(thread: Thread, task: Runnable) {
            taken.countDown()
            try {
                check(release.await(15, TimeUnit.SECONDS))
            } catch (_: InterruptedException) {
                // Model a job already executing when Android closes the plugin.
            }
        }
    }
    private val writer = CapabilityRefresh({ errors.add(it) }, io)
    private val dir get() = File(folder.root, "diagnostics")
    private val targets get() = listOf("capabilities_latest.json", "capabilities.json").map { File(dir, it) }
    private val small = """{"schema_version":1}"""
    private val full = "{\n\t\"title\": \"银河🎵\",\n\t\"data\": \"" + "a".repeat(102400) + "\"\n}"

    @Before fun setup() { PlaybackPrivacy.mode = "all" }

    @After fun finish() {
        release.countDown()
        writer.close()
        assertTrue(io.awaitTermination(15, TimeUnit.SECONDS))
        PlaybackPrivacy.mode = mode
    }

    private fun submitted() {
        assertEquals(1, writer.schedule(dir, full))
        assertTrue(taken.await(15, TimeUnit.SECONDS))
    }

    private fun drain() {
        release.countDown()
        io.submit {}.get(15, TimeUnit.SECONDS)
    }

    @Test fun bothReadersSeeTheExactSameUtf8Document() {
        submitted()
        assertFalse(dir.exists())
        drain()
        for (file in targets) assertArrayEquals(full.toByteArray(), file.readBytes())
        assertEquals(1, writer.schedule(dir, small))
        drain()
        for (file in targets) assertEquals(small, file.readText())
        assertEquals(targets.toSet(), dir.listFiles()!!.toSet())
        assertTrue(errors.isEmpty())
    }

    @Test fun newerRefreshWinsEvenWhenOldOneHasStarted() {
        submitted()
        assertEquals(1, writer.schedule(dir, small))
        drain()
        for (file in targets) assertEquals(small, file.readText())
        assertTrue(errors.isEmpty())
    }

    @Test fun clearAndReenableCannotResurrectAReport() {
        submitted()
        writer.discard()
        PlaybackPrivacy.mode = "none"
        assertEquals(-1, writer.schedule(dir, small))
        PlaybackPrivacy.mode = "all"
        drain()
        assertFalse(dir.exists())
    }

    @Test fun privacyIsCheckedAgainJustBeforePublishing() {
        submitted()
        PlaybackPrivacy.mode = "local"
        drain()
        assertFalse(dir.exists())
        assertEquals(-1, writer.schedule(dir, small))
    }

    @Test fun synchronousSnapshotWinsAgainstAnOlderJob() {
        submitted()
        writer.discard()
        assertTrue(dir.mkdirs())
        for (file in targets) file.writeText(small)
        drain()
        for (file in targets) assertEquals(small, file.readText())
    }

    @Test fun malformedJsonNeverReplacesACompleteDocument() {
        submitted()
        drain()
        assertEquals(1, writer.schedule(dir, "{bad input"))
        drain()
        assertEquals(listOf("JSONException"), errors)
        for (file in targets) assertEquals(full, file.readText())
    }

    private fun obstruct(index: Int) {
        val blocked = targets[index]
        assertTrue(blocked.mkdirs())
        File(blocked, "occupied").writeText("keep")
        submitted()
        drain()
        assertEquals(1, errors.size)
        assertTrue(errors.single().startsWith(blocked.name + " "))
        assertEquals(targets.toSet(), dir.listFiles()!!.toSet())
        assertEquals("keep", File(blocked, "occupied").readText())
        assertEquals(full, targets[1-index].readText())
    }

    @Test fun latestFailureStillUpdatesAndroid() = obstruct(0)
    @Test fun androidFailureStillUpdatesLatest() = obstruct(1)

    @Test fun shutdownIsIdempotentAndRejectsAllLaterWrites() {
        submitted()
        writer.close()
        writer.close()
        release.countDown()
        assertTrue(io.awaitTermination(15, TimeUnit.SECONDS))
        assertFalse(dir.exists())
        assertEquals(-1, writer.schedule(dir, small))
    }
}
