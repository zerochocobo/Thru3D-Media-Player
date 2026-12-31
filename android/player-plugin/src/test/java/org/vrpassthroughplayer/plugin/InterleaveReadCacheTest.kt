package org.vrpassthroughplayer.plugin

import org.junit.Assert.*
import org.junit.Test
import java.io.IOException
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.Executors

class InterleaveReadCacheTest {
    private class Origin(private val bytesPerMs: Int = 0) : StreamSource {
        private var free = System.nanoTime()
        /** One connection line for everybody. */
        private fun pay(bytes: Int) {
            if (bytesPerMs == 0) return
            val due = synchronized(this) { free = maxOf(free, System.nanoTime()) + bytes * 1_000_000L / bytesPerMs; free }
            while (System.nanoTime() < due) Thread.onSpinWait()
        }
        override val size = 8L * 1024 * 1024 * 1024
        val opens = AtomicInteger(); val closes = AtomicInteger(); val reads = AtomicInteger()
        @Volatile var closed = false
        override fun open(): StreamSource.Reader {
            check(!closed); opens.incrementAndGet()
            return object : StreamSource.Reader {
                var done = false
                override fun read(offset: Long, buffer: ByteArray, length: Int): Int {
                    check(!closed && !done); reads.incrementAndGet(); pay(length)
                    for (i in 0 until length) buffer[i] = ((offset + i) % 251).toByte()
                    return length
                }
                override fun close() { if (!done) { done = true; closes.incrementAndGet() } }
            }
        }
        override fun close() { closed = true }
    }
    private fun verify(reader: StreamSource.Reader, offset: Long, count: Int) {
        val buffer = ByteArray(count)
        var at = offset
        while (at < offset + count) {
            val n = reader.read(at, buffer, minOf(count.toLong(), offset + count - at).toInt())
            assertTrue(n > 0)
            for (i in 0 until n) assertEquals(((at + i) % 251).toByte(), buffer[i])
            at += n
        }
    }
    /** A film of two tracks in turns of 100 KB. One reader takes a track with a new client for every piece, as MPV's
     * does; the other takes the other track, [pause] ms behind for every piece, and starts [late] ms after it. */
    private fun twoTracks(paired: Boolean, pieces: Int = 120, pause: Long = 1, late: Long = 0): Pair<Double, Long> {
        val origin = Origin(100_000); val piece = 100_000L
        InterleaveReadCache(origin, 1024 * 1024, paired = paired).use { cache ->
            val pool = Executors.newFixedThreadPool(2)
            val front = pool.submit { for (i in 0 until pieces) cache.open().use { verify(it, i * 2 * piece, piece.toInt()) } }
            val behind = pool.submit { Thread.sleep(late); for (i in 0 until pieces) cache.open().use { verify(it, (i * 2 + 1) * piece, piece.toInt()) }.also { Thread.sleep(pause) } }
            front.get(30, TimeUnit.SECONDS); behind.get(30, TimeUnit.SECONDS); pool.shutdown()
            val stats = cache.stats()
            return stats.getValue("upstream_bytes") / (pieces * 2.0 * piece) to stats.getValue("reader_opens")
        }
    }
    @Test fun twoReadersOfOneFilmFetchItOnce() {
        val (times, opens) = twoTracks(paired = true)
        assertTrue("fetched $times times", times < 1.06); assertTrue("$opens connections", opens <= 2)
        assertTrue("apart they fetch every piece on their own", twoTracks(paired = false).second > 100)
    }
    @Test fun theReaderInFrontLetsOneThatStartedLateCatchUp() {
        // By then the front is past what the window keeps: about a quarter of the film is fetched again, not all of it.
        val (times, _) = twoTracks(paired = true, late = 60, pause = 0)
        assertTrue("fetched $times times", times < 1.4)
    }
    @Test fun nobodyWaitsForAReaderThatHasStopped() {
        val origin = Origin()
        InterleaveReadCache(origin, 1024 * 1024, paired = true).use { cache ->
            cache.open().use { stopped ->
                verify(stopped, 0, 64 * 1024)
                val began = System.nanoTime()
                cache.open().use { verify(it, 0, 6_000_000) }
                assertTrue(System.nanoTime() - began < 2_000_000_000L)
            }
        }
    }
    @Test fun ordinarySourcesDelegateWithoutCacheOrPersistentReaders() {
        val origin = Origin()
        AdaptiveInterleaveSource(origin).use { source ->
            repeat(4) { i -> source.open().use { verify(it, i * 100000000L, 1024) } }
            assertNull(source.stats())
            assertEquals(4, origin.opens.get()); assertEquals(4, origin.closes.get())
        }
        assertTrue(origin.closed)
    }
    @Test fun alternatingTransientAudioVideoClientsReuseBothUpstreamsAndReadAhead() {
        val origin = Origin()
        InterleaveReadCache(origin, 1024 * 1024).use { source ->
            repeat(40) { i ->
                for (base in listOf(20_000_000L, 1_000_000_000L)) source.open().use {
                    verify(it, base + i * 8192L, 256 * 1024)
                }
            }
            assertEquals(2, origin.opens.get())
            assertEquals(0, origin.closes.get())
            assertTrue(source.stats().getValue("cached_bytes") > 19_000_000)
            assertEquals(2L * 1024 * 1024, source.stats().getValue("capacity_bytes"))
        }
        assertEquals(2, origin.closes.get()); assertTrue(origin.closed)
    }
    @Test fun wrapEvictionAndBackwardOrForwardSeeksKeepExactBytesAndBoundedStorage() {
        val origin = Origin()
        InterleaveReadCache(origin, 65536).use { source ->
            source.open().use { verify(it, 4_500_000_123L, 180000) }
            source.open().use { verify(it, 4_500_000_123L + 150000, 10000) }
            source.open().use { verify(it, 19L, 80000) }
            source.open().use { verify(it, 7_000_000_123L, 100000) }
            source.open().use { verify(it, 4_500_000_123L, 10000) }
            assertEquals(2L * 65536, source.stats().getValue("capacity_bytes"))
            assertTrue(origin.closes.get() >= 2)
        }
        assertEquals(origin.opens.get(), origin.closes.get())
    }
    @Test fun clientCloseDoesNotInvalidateAnotherClientAndActivationIsPerSource() {
        val origin = Origin(); val other = Origin()
        AdaptiveInterleaveSource(origin).use { source ->
            AdaptiveInterleaveSource(other).use { normal ->
                source.open().use { verify(it, 0, 16) }
                assertTrue(source.enable()); assertTrue(source.enable())
                val first = source.open(); val second = source.open()
                verify(first, 90000000, 100); first.close()
                try { first.read(0, ByteArray(1), 1); fail("closed client") } catch (_: IOException) {}
                verify(second, 90000050, 50); second.close()
                assertNotNull(source.stats()); assertNull(normal.stats())
                normal.open().use { verify(it, 0, 16) }
            }
        }
        assertEquals(other.opens.get(), other.closes.get())
    }
    /** An Insta360 recording with both lenses in one file: MPV reads one, the second lens's reader the other. */
    @Test fun twoReadersASecondApartFetchAFilmOnce() {
        val meter = TransferMeter()
        AdaptiveInterleaveSource(Origin(), meter).use { source ->
            assertTrue(source.enable(windowBytes = 1 shl 20))
            val lead = source.open(); val follow = source.open()
            val step = 200_000
            verify(lead, 0, step * 3)
            for (at in 0 until 40) { // the follower stays 600 kB behind, then overtakes and leads by as much
                verify(lead, (step * (at + 3)).toLong(), step); verify(follow, (step * at).toLong(), step)
            }
            verify(follow, step * 40L, step * 6)
            for (at in 0 until 20) { verify(lead, (step * (at + 43)).toLong(), step); verify(follow, (step * (at + 46)).toLong(), step) }
            assertEquals(step * 66L, meter.snapshot().bytes)
            assertEquals(1L, source.stats()!!.getValue("reader_opens"))
            lead.close(); follow.close()
        }
    }
    @Test fun cacheHitsDoNotInflateOriginTransferMeter() {
        val meter = TransferMeter()
        AdaptiveInterleaveSource(Origin(), meter).use { source ->
            source.enable()
            source.open().use { verify(it, 1000000, 1024) }
            source.open().use { verify(it, 1000000, 1024) }
            assertEquals(1024L, meter.snapshot().bytes)
            assertEquals(1024L, source.stats()!!.getValue("cached_bytes"))
        }
    }
    @Test fun playbackViewGapLimitAvoidsDownloadingLargeSkippedRegions() {
        for (limit in listOf(1024, 65536)) {
            val origin = Origin()
            InterleaveReadCache(origin, 65536, audioChunks = listOf(AudioReadSpan(0, 100)), maxForwardGapBytes = limit).use { source ->
                source.open().use { verify(it, 1_000_000, 100) }
                source.open().use { verify(it, 1_030_000, 100) }
                assertEquals(if (limit == 1024) 200L else 30100L, source.stats().getValue("upstream_bytes"))
            }
        }
    }
    @Test fun sourceCloseUnblocksPendingReadBeforeAcquiringCacheLock() {
        val entered = CountDownLatch(1); val cancelled = CountDownLatch(1); val finished = CountDownLatch(1)
        val source = InterleaveReadCache(object : StreamSource {
            override val size = 1000000L
            override fun open() = object : StreamSource.Reader {
                override fun read(offset: Long, buffer: ByteArray, length: Int): Int {
                    entered.countDown(); assertTrue(cancelled.await(3, TimeUnit.SECONDS)); throw IOException("cancelled")
                }
                override fun close() {}
            }
            override fun close() { cancelled.countDown() }
        })
        val worker = Thread {
            try { source.open().use { it.read(0, ByteArray(10), 10) }; fail("cancelled") }
            catch (_: IOException) {} finally { finished.countDown() }
        }.apply { start() }
        assertTrue(entered.await(2, TimeUnit.SECONDS))
        source.close()
        assertTrue(finished.await(1, TimeUnit.SECONDS)); worker.join(1000)
        try { source.open(); fail("closed source") } catch (_: IllegalStateException) {}
    }
    @Test fun upstreamCloseFailureStillReleasesWindowsAndReaders() {
        val origin = Origin()
        val source = InterleaveReadCache(object : StreamSource by origin {
            override fun close() { origin.close(); throw IOException("close failed") }
        })
        source.open().use { verify(it, 0, 100) }
        try { source.close(); fail("origin failure") } catch (_: IOException) {}
        assertEquals(origin.opens.get(), origin.closes.get())
        assertEquals(0L, source.stats().getValue("capacity_bytes"))
    }
    @Test fun sparseAudioPacketsReuseOneCloudConnectionAcrossVideoGaps() {
        for(limit in listOf(64*1024,2*1024*1024)) {
            val origin=Origin()
            InterleaveReadCache(origin,8*1024*1024,maxForwardGapBytes=limit,upstreams=1).use { cache ->
                cache.open().use {reader -> repeat(32){verify(reader,20_000_000L+it*512*1024L,350)} }
                assertEquals(if(limit==64*1024)32 else 1,origin.opens.get())
                assertEquals(origin.opens.get().toLong(),cache.readSnapshot()["reader_opens"])
            }
        }
    }
    @Test fun retainedAudioDoesNotWaitBehindBlockedVideoNetworkRead() {
        val entered=CountDownLatch(1);val release=CountDownLatch(1)
        val origin=object:StreamSource {
            override val size=8_000_000L
            override fun open()=object:StreamSource.Reader {
                override fun read(offset:Long,buffer:ByteArray,length:Int):Int {
                    if(offset>=2_000_000){entered.countDown();check(release.await(5,TimeUnit.SECONDS))}
                    repeat(length){buffer[it]=((offset+it)%251).toByte()};return length
                }
                override fun close(){}
            }
            override fun close(){release.countDown()}
        }
        val pool=Executors.newSingleThreadExecutor()
        InterleaveReadCache(origin,65536,audioChunks=listOf(AudioReadSpan(0,350))).use {cache ->
            cache.open().use {verify(it,0,1000)}
            val network=Thread {cache.open().use {verify(it,2_000_000,1000)}}.apply {start()}
            try {
                assertTrue(entered.await(2,TimeUnit.SECONDS))
                val result=pool.submit<Int>{cache.openAudio().use {r -> val b=ByteArray(350);val n=r.read(0,b,b.size)
                    assertArrayEquals(ByteArray(350){(it%251).toByte()},b);n}}
                assertEquals(350,result.get(500,TimeUnit.MILLISECONDS).toInt())
                assertTrue(network.isAlive)
            } finally {release.countDown();network.join(2000);pool.shutdownNow()}
        }
    }
    /** A drive that takes [answerMs] to answer every new connection, [gapMs] between two blocks of a body, and [blockMs] for each. */
    private class SlowOrigin(private val answerMs: Long, private val gapMs: Long = 0, private val gapEvery: Int = 8, private val blockMs: Long = 0) : StreamSource {
        override val size = 8L * 1024 * 1024 * 1024
        val opens = AtomicInteger(); val cut = AtomicInteger()
        override fun open(): StreamSource.Reader = object : StreamSource.Reader, OriginProgress {
            @Volatile override var awaitingResponse = false
            @Volatile private var closed = false
            private var next = -1L; private var blocks = 0
            init { opens.incrementAndGet() }
            private fun pass(ms: Long) {
                val until = System.nanoTime() + ms * 1_000_000
                while (System.nanoTime() < until) { if (closed) { cut.incrementAndGet(); throw IOException("closed") }; Thread.sleep(2) }
            }
            override fun read(offset: Long, buffer: ByteArray, length: Int): Int {
                if (next != offset) { awaitingResponse = true; try { pass(answerMs) } finally { awaitingResponse = false } }
                else if (gapMs > 0 && ++blocks % gapEvery == 0) pass(gapMs)
                if (blockMs > 0) pass(blockMs)
                for (i in 0 until length) buffer[i] = ((offset + i) % 251).toByte()
                next = offset + length; return length
            }
            override fun close() { closed = true }
        }
        override fun close() {}
    }
    /** As the cloud source shares a film between playback and live captions. Milliseconds until every reader has its bytes. */
    private fun share(origin: SlowOrigin, places: List<Long>, count: Int = 200_000, limitSeconds: Long = 15): Long {
        InterleaveReadCache(origin, 8 * 1024 * 1024, maxForwardGapBytes = 4 * 1024 * 1024, upstreams = 2,
            readAheadBytes = 2 * 1024 * 1024, windowCount = 4, readAheadBudgetMs = 500).use { cache ->
            val pool = Executors.newCachedThreadPool()
            val began = System.nanoTime()
            try {
                // The first place connects first. On a busy computer the threads can start the other way
                // round, and a reader behind the first connection rightly gets one of its own.
                places.map { place -> pool.submit { cache.open().use { verify(it, place, count) } }.also {
                    while (origin.opens.get() == 0 && !it.isDone) Thread.sleep(1)
                } }.forEach { it.get(limitSeconds, TimeUnit.SECONDS) }
            } finally { cache.close(); pool.shutdownNow() }
            return (System.nanoTime() - began) / 1_000_000
        }
    }
    /** playback and captions wanted the same place, the drive needed two seconds to answer, and each
     * ended the other's connection after 750 ms, some eighty times, until the drive refused and the film stopped. */
    @Test fun twoReadersOfOnePlaceDoNotEndEachOthersConnectionOnASlowLine() {
        val origin = SlowOrigin(1600)
        val ms = share(origin, listOf(199_600_000L, 199_620_000L), limitSeconds = 8)
        println("same place: $ms ms, ${origin.opens.get()} connections, ${origin.cut.get()} cut")
        assertEquals(1, origin.opens.get()); assertEquals(0, origin.cut.get())
    }
    @Test fun moreReadersThanConnectionsAllArriveOnASlowLine() {
        val origin = SlowOrigin(1600)
        val ms = share(origin, listOf(20_000_000L, 200_000_000L, 400_000_000L), limitSeconds = 14)
        println("three places: $ms ms, ${origin.opens.get()} connections, ${origin.cut.get()} cut")
        assertTrue("${origin.opens.get()} connections", origin.opens.get() <= 6)
    }
    /** An answered connection was ended at once for the time its answer had taken, and reading ahead opened another: 24 for three places. */
    @Test fun aSlowAnswerIsNotTakenForASilentBody() {
        val origin = SlowOrigin(1600, blockMs = 20)
        val ms = share(origin, listOf(20_000_000L, 200_000_000L, 400_000_000L), limitSeconds = 14)
        println("three places, slow blocks: $ms ms, ${origin.opens.get()} connections, ${origin.cut.get()} cut")
        assertTrue("${origin.opens.get()} connections", origin.opens.get() <= 6)
    }
    @Test fun aQuickLineStillEndsAConnectionThatHangs() {
        // The first two never answer; the third reader gets the connection of one of them.
        val origin = object : StreamSource {
            override val size = 8L * 1024 * 1024 * 1024
            val opened = AtomicInteger()
            override fun open(): StreamSource.Reader = object : StreamSource.Reader, OriginProgress {
                private val hangs = opened.incrementAndGet() <= 2
                @Volatile override var awaitingResponse = true
                private val ended = CountDownLatch(1)
                override fun read(offset: Long, buffer: ByteArray, length: Int): Int {
                    if (hangs) { ended.await(20, TimeUnit.SECONDS); throw IOException("closed") }
                    for (i in 0 until length) buffer[i] = ((offset + i) % 251).toByte()
                    return length
                }
                override fun close() = ended.countDown()
            }
            override fun close() {}
        }
        InterleaveReadCache(origin, 8 * 1024 * 1024, upstreams = 2, windowCount = 4).use { cache ->
            val pool = Executors.newCachedThreadPool()
            try {
                for (place in listOf(0L, 100_000_000L)) pool.submit { runCatching { cache.open().use { verify(it, place, 1000) } } }
                Thread.sleep(100)
                val began = System.nanoTime()
                pool.submit { cache.open().use { verify(it, 300_000_000L, 1000) } }.get(5, TimeUnit.SECONDS)
                val ms = (System.nanoTime() - began) / 1_000_000
                println("hanging connection given up after $ms ms")
                assertTrue("$ms ms", ms < 1500)
            } finally { cache.close(); pool.shutdownNow() }
        }
    }
    /** What a viewer waits for after a jump must not get longer: only measured, on lines from good to bad. */
    @Test fun sharedReadsOnOrdinaryLines() {
        for ((name, make) in listOf("answers in 100 ms" to { SlowOrigin(100) }, "answers in 450 ms" to { SlowOrigin(450) },
            "answers in 200 ms, pauses of 400 ms" to { SlowOrigin(200, 400) })) for ((what, places) in listOf(
                "one place" to listOf(199_600_000L, 199_620_000L), "two places" to listOf(20_000_000L, 200_000_000L),
                "three places" to listOf(20_000_000L, 200_000_000L, 400_000_000L))) {
            val origin = make()
            val ms = runCatching { share(origin, places, 1_000_000, 8) }.getOrDefault(-1)
            println("line $name, $what: $ms ms, ${origin.opens.get()} connections, ${origin.cut.get()} cut")
            assertTrue(name, ms >= 0)
        }
    }
}
