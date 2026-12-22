package org.vrpassthroughplayer.plugin

import org.junit.Assert.*
import org.junit.Test
import java.net.Socket
import java.net.URI
import java.util.concurrent.atomic.AtomicInteger
import kotlin.concurrent.thread

class ReadPacerTest {
    @Test fun refusalsAreAskedAgainAtGrowingIntervals() {
        var now = 100L
        val pace = ReadPacer { now }
        assertEquals(0, pace.waitMs())
        val waits = (1..6).map { pace.failed(now, 403); val left = pace.waitMs(); now += left; left }
        assertEquals(listOf(1000L, 2000L, 4000L, 8000L, 8000L, 8000L), waits)
        pace.delivered()
        assertEquals(0, pace.waitMs()); assertFalse(pace.refused())
        pace.failed(now, 403)
        assertEquals("Data starts the schedule over", 1000, pace.waitMs())
        pace.jumped()
        assertEquals("So does the user's next jump", 0, pace.waitMs())
    }

    @Test fun anUnansweredSourceIsLookedForSoonerAndNeverCountsAsRefused() {
        var now = 0L
        val pace = ReadPacer { now }
        val waits = (1..8).map { pace.failed(now, 0); val left = pace.waitMs(); now += left; left }
        assertEquals(listOf(0L, 1000L, 2000L, 2000L, 2000L, 2000L, 2000L, 2000L), waits)
        assertFalse(pace.refused())
    }

    @Test fun refusedOnlyOnceTheWholeScheduleWasUsedAndParallelRequestsCountOnce() {
        var now = 0L
        val pace = ReadPacer { now }
        val asked = now
        now += 100
        pace.failed(asked, 403); pace.failed(asked, 403); pace.failed(asked, 403)
        assertEquals("Three requests sent together are one refusal", 1000, pace.waitMs())
        repeat(3) { now += pace.waitMs(); pace.failed(now, 403) }
        assertFalse(pace.refused())
        now += pace.waitMs(); pace.failed(now, 403)
        assertTrue(pace.refused())
        assertEquals(7L, pace.snapshot()["proxy_failed"]); assertEquals(5L, pace.snapshot()["proxy_failed_in_row"])
        assertEquals(403L, pace.snapshot()["proxy_failed_status"])
    }

    private class Refusing : StreamSource {
        val asked = AtomicInteger()
        val times = java.util.Collections.synchronizedList(ArrayList<Long>())
        @Volatile var refuse = true
        override val size = 1000L
        override fun open() = object : StreamSource.Reader {
            override fun read(offset: Long, buffer: ByteArray, length: Int): Int {
                asked.incrementAndGet(); times.add(System.nanoTime() / 1_000_000)
                if (refuse) throw PlaybackFailureException(PlaybackFailure.http(403))
                buffer.fill(7, 0, length); return length
            }
            override fun close() {}
        }
    }
    private fun ask(uri: URI, socket: Socket = Socket(uri.host, uri.port)): String = socket.use {
        it.soTimeout = 15000
        it.getOutputStream().write("GET ${uri.path} HTTP/1.1\r\nRange: bytes=100-199\r\n\r\n".toByteArray())
        it.getInputStream().bufferedReader(Charsets.ISO_8859_1).readLine().orEmpty()
    }

    /** mpv asked again at once, about five times a second. */
    @Test fun aPlayerThatAsksWithoutPauseReachesTheSourceOnlyWhenItIsDue() {
        LocalStreamServer().use { server ->
            val source = Refusing()
            val url = server.publish(source, "film.mkv"); val uri = URI(url)
            repeat(3) { assertTrue(ask(uri).contains("502")) }
            assertEquals(3, source.asked.get())
            assertTrue("One second, then two: ${source.times}", source.times[1] - source.times[0] >= 950 && source.times[2] - source.times[1] >= 1950)
            assertNull("Not yet refused throughout", server.refusal(url))
            source.refuse = false
            server.jumped(url)
            assertTrue(ask(uri).contains("206"))
            assertTrue("A jump does not wait out the four seconds due next: ${source.times}", source.times[3] - source.times[2] < 3900)
            assertEquals(0L, server.readState(url)["proxy_failed_in_row"])
        }
    }

    @Test fun aRequestThePlayerDroppedWhileItWaitedNeverReachesTheSource() {
        LocalStreamServer().use { server ->
            val source = Refusing()
            val uri = URI(server.publish(source, "film.mkv"))
            repeat(2) { ask(uri) }
            Socket(uri.host, uri.port).use {
                it.getOutputStream().write("GET ${uri.path} HTTP/1.1\r\nRange: bytes=100-199\r\n\r\n".toByteArray())
                Thread.sleep(200)
            }
            Thread.sleep(2300)
            assertEquals(2, source.asked.get())
        }
    }

    @Test fun closingTheFileEndsAWaitingRequest() {
        val server = LocalStreamServer()
        val source = Refusing()
        val url = server.publish(source, "film.mkv"); val uri = URI(url)
        repeat(2) { ask(uri) }
        val waiting = thread { runCatching { ask(uri) } }
        Thread.sleep(100)
        server.revoke(url)
        waiting.join(15000)
        assertFalse(waiting.isAlive)
        Thread.sleep(2300)
        assertEquals(2, source.asked.get())
        server.close()
    }
}
