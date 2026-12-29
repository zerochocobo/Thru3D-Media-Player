package org.vrpassthroughplayer.plugin

import org.junit.Assert.*
import org.junit.Test
import java.io.IOException
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicLong

class ReadAheadSourceTest {
    private companion object { const val SMB_READ = 64_866 } // what jcifs asks a server for at most by one request
    /** Answers one request at a time after [roundTripMs], as an SMB server does; the client makes several of a large one. */
    private class Origin(override val size: Long, private val roundTripMs: Long = 0, private val most: Int = Int.MAX_VALUE) : StreamSource {
        val opens = AtomicInteger(); val closes = AtomicInteger(); val bytes = AtomicLong(); val busy = AtomicInteger(); val together = AtomicInteger(); val split = AtomicInteger()
        @Volatile var failAt = -1L
        @Volatile var hold: CountDownLatch? = null
        override val requestPerRead get() = true
        override val forkable get() = true
        override fun fork() = Origin(size, roundTripMs, most)
        override fun open(): StreamSource.Reader {
            opens.incrementAndGet()
            return object : StreamSource.Reader {
                private val done = AtomicInteger()
                override fun read(offset: Long, buffer: ByteArray, length: Int): Int {
                    check(done.get() == 0)
                    together.accumulateAndGet(busy.incrementAndGet(), ::maxOf); if (length > SMB_READ) split.incrementAndGet()
                    try {
                        hold?.await(10, TimeUnit.SECONDS)
                        if (roundTripMs > 0) Thread.sleep(roundTripMs * ((length + SMB_READ - 1) / SMB_READ))
                        if (failAt in offset until offset + length) throw IOException("origin")
                        val count = minOf(length.toLong(), size - offset, most.toLong()).toInt()
                        for (i in 0 until count) buffer[i] = ((offset + i) % 251).toByte()
                        bytes.addAndGet(count.toLong()); return count
                    } finally { busy.decrementAndGet() }
                }
                override fun close() { if (done.getAndSet(1) == 0) closes.incrementAndGet() }
            }
        }
    }
    private fun verify(reader: StreamSource.Reader, offset: Long, count: Int, step: Int = 64 * 1024) {
        val buffer = ByteArray(step); var at = offset; val end = offset + count
        while (at < end) {
            val n = reader.read(at, buffer, minOf(step.toLong(), end - at).toInt())
            assertTrue(n > 0)
            for (i in 0 until n) if (((at + i) % 251).toByte() != buffer[i]) fail("byte ${at + i}")
            at += n
        }
    }
    private fun settled(what: String, until: () -> Boolean) {
        val end = System.nanoTime() + 5_000_000_000
        while (!until()) { assertTrue(what, System.nanoTime() < end); Thread.sleep(2) }
    }

    @Test fun smallReadsDoNotEachWaitOutARoundTrip() {
        val origin = Origin(64L shl 20, roundTripMs = 50)
        ReadAheadSource(origin).open().use { reader ->
            val began = System.nanoTime(); verify(reader, 0, 8 shl 20)
            val ms = (System.nanoTime() - began) / 1_000_000
            assertTrue("$ms ms", ms < 5000) // one at a time: 140 requests, 7 s; a busy computer took over 2 s for the 1 s this needs
        }
        assertEquals(12, origin.together.get())
        settled("handles") { origin.opens.get() == origin.closes.get() }
    }
    /** An ordinary film on a share, as MPV asks for it: 5 MB/s at 13 ms while each request waited for the last. */
    @Test fun anyFilmOnAShareIsReadAhead() {
        val origin = Origin(64L shl 20, roundTripMs = 30)
        LocalStreamServer().use { server ->
            val film = server.publish(origin, "a film.mkv")
            fun part(from: Long, count: Int) = java.net.URI(film).toURL().openConnection().run {
                setRequestProperty("Range", "bytes=$from-${from + count - 1}"); getInputStream().use { it.readBytes() }
            }
            val bytes = part(1_000_003, 8 shl 20)
            assertEquals(8 shl 20, bytes.size)
            for (i in bytes.indices) if (bytes[i] != ((1_000_003L + i) % 251).toByte()) fail("byte $i")
            assertEquals(12, origin.together.get()); assertEquals("one round trip each", 0, origin.split.get())
            assertTrue("nothing past the request", origin.bytes.get() <= (8L shl 20) + 240 * 1024)
            // A few bytes here and there, as an index is read, ask for no more than one block each.
            settled("reads") { origin.busy.get() == 0 }
            val before = origin.bytes.get()
            repeat(10) { assertEquals(500, part(20_000_000L + it * 1_000_000, 500).size) }
            settled("reads") { origin.busy.get() == 0 }
            assertTrue("${origin.bytes.get() - before}", origin.bytes.get() - before <= 10L * 256 * 1024)
        }
        settled("handles") { origin.opens.get() == origin.closes.get() }
    }
    @Test fun aFilmPlayedBackwardsIsReadAheadBesideItsOwnReaders() {
        val origin = Origin(16L shl 20); val direct = object : StreamSource by Origin(1000) { override val requestPerRead get() = false; override fun fork() = this }
        LocalStreamServer().use { server ->
            val film = server.publish(origin, "a film.mp4")
            val view = requireNotNull(server.reverseView(film))
            assertNotEquals(film, view); assertTrue(view.endsWith("/a%20film.mp4")); assertEquals(view, server.reverseView(film))
            fun part(url: String) = java.net.URI(url).toURL().openConnection().run {
                setRequestProperty("Range", "bytes=1000000-1099999"); getInputStream().use { it.readBytes() }
            }
            val bytes = part(view)
            assertEquals(100_000, bytes.size); assertEquals((1_000_000 % 251).toByte(), bytes[0])
            assertEquals(0, origin.opens.get()) // the film's own source was not touched
            assertArrayEquals(bytes, part(film))
            server.revoke(film)
            assertFalse(server.hasSource(view)); assertNull(server.reverseView(film))
            assertNull("already quick", server.reverseView(server.publish(direct, "b.mp4")))
            assertNull(server.reverseView("/sdcard/Movies/c.mp4"))
        }
    }
    @Test fun aJumpForAFewBytesFetchesLittle() {
        val origin = Origin(4L shl 30)
        ReadAheadSource(origin, firstBytes = 1000).open().use { reader ->
            repeat(20) { verify(reader, it * 100_000_000L + 7, 500) }
            settled("reads") { origin.busy.get() == 0 && origin.bytes.get() >= 20 * 1000L }
            assertEquals(20 * 1000L, origin.bytes.get())
        }
    }
    @Test fun readsBackAndPastTheEndOfWhatIsHeld() {
        val origin = Origin(10_000_019)
        ReadAheadSource(origin, blockBytes = 400_000, firstBytes = 100_000).open().use { reader ->
            verify(reader, 0, 3_000_000, 70_001); verify(reader, 2_999_000, 500_000) // into the block before
            verify(reader, 1_000_000, 900_000); verify(reader, 9_000_000, 1_000_019)  // to the last byte
            verify(reader, 0, 10)
        }
    }
    @Test fun anOriginThatAnswersInPieces() {
        ReadAheadSource(Origin(5_000_000, most = 65_536), blockBytes = 300_000, firstBytes = 90_000).open().use { verify(it, 11, 4_999_989, 50_000) }
    }
    @Test fun aFailureIsReportedWhereItIsAndReadingGoesOn() {
        val origin = Origin(8L shl 20).apply { failAt = 3_000_000 }
        ReadAheadSource(origin, blockBytes = 1 shl 20, firstBytes = 1 shl 18).open().use { reader ->
            verify(reader, 0, 2_000_000)
            assertEquals("origin", assertThrows(IOException::class.java) { verify(reader, 2_000_000, 2_000_000) }.message)
            origin.failAt = -1
            verify(reader, 2_000_000, 6_000_000)
        }
        settled("handles") { origin.opens.get() == origin.closes.get() }
    }
    @Test fun closingFreesAWaitingReader() {
        val hold = CountDownLatch(1); val origin = Origin(8L shl 20).apply { this.hold = hold }
        val reader = ReadAheadSource(origin).open(); val ended = CountDownLatch(1)
        Thread { runCatching { reader.read(0, ByteArray(10), 10) }.onFailure { ended.countDown() } }.start()
        settled("started") { origin.busy.get() > 0 }
        reader.close()
        assertTrue(ended.await(2, TimeUnit.SECONDS)); assertThrows(IOException::class.java) { reader.read(0, ByteArray(10), 10) }
        hold.countDown()
        settled("handles") { origin.opens.get() == origin.closes.get() }
    }
    /** What an Insta360 recording's two lens readers go through, on SMB and on a source that streams. */
    @Test fun thePairedCacheReadsAheadOnlyWhereEachReadIsARequest() {
        val origin = Origin(256L shl 20, roundTripMs = 50); val meter = TransferMeter()
        AdaptiveInterleaveSource(origin, meter).use { source ->
            assertTrue(source.enable(windowBytes = 16 shl 20))
            val lead = source.open(); val follow = source.open(); val began = System.nanoTime()
            verify(lead, 0, 1 shl 20)
            for (at in 1L until 8) { verify(lead, at shl 20, 1 shl 20); verify(follow, (at - 1) shl 20, 1 shl 20) }
            val ms = (System.nanoTime() - began) / 1_000_000
            assertTrue("$ms ms", ms < 3000) // one at a time: 128 requests
            assertEquals(8L shl 20, meter.snapshot().bytes)
            lead.close(); follow.close()
        }
        val streaming = object : StreamSource by Origin(1L shl 20) { override val requestPerRead get() = false }
        AdaptiveInterleaveSource(streaming).use { source ->
            source.enable(); source.open().use { verify(it, 0, 1 shl 20) }
            assertEquals(1L, source.stats()!!.getValue("reader_opens"))
        }
    }
}
