package org.vrpassthroughplayer.plugin

import org.junit.Assert.*
import org.junit.Test
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger

class FirstCompileTest {
    private fun await(latch: CountDownLatch) = assertTrue(latch.await(5, TimeUnit.SECONDS))

    @Test fun workWaitsForOneCompileAndTheCallerDoesNot() {
        val first = FirstCompile("test"); val compiles = AtomicInteger(); val works = AtomicInteger()
        val release = CountDownLatch(1); val both = CountDownLatch(2)
        repeat(2) { first.before({ false }, { false }, { release.await(5, TimeUnit.SECONDS); compiles.incrementAndGet(); true }) { works.incrementAndGet(); both.countDown() } }
        assertEquals(0, works.get()) // both calls returned while the compile still runs
        release.countDown(); await(both)
        assertEquals(1, compiles.get())
        val caller = Thread.currentThread(); var ran: Thread? = null
        first.before({ false }, { fail("asked again"); false }, { fail("compiled again"); true }) { ran = Thread.currentThread() }
        assertSame(caller, ran)
    }

    @Test fun compiledProgramsAreNotCompiledAgain() {
        val first = FirstCompile("test"); val done = CountDownLatch(1); val compiles = AtomicInteger()
        first.before({ false }, { true }, { compiles.incrementAndGet(); true }) { done.countDown() }
        await(done); assertEquals(0, compiles.get())
    }

    @Test fun cancelledWorkStillRunsAndLeavesTheCompileToTheNext() {
        val first = FirstCompile("test"); val compiles = AtomicInteger()
        val cancelled = CountDownLatch(1)
        first.before({ true }, { false }, { compiles.incrementAndGet(); true }) { cancelled.countDown() }
        await(cancelled); assertEquals(0, compiles.get())
        val next = CountDownLatch(1)
        first.before({ false }, { false }, { compiles.incrementAndGet(); true }) { next.countDown() }
        await(next); assertEquals(1, compiles.get())
    }

    @Test fun aFailedCompileLeavesTheErrorToTheWork() {
        val first = FirstCompile("test"); val done = CountDownLatch(1); val runs = AtomicInteger()
        first.before({ false }, { false }, { throw IllegalStateException("test") }) { runs.incrementAndGet(); done.countDown() }
        await(done)
        first.before({ false }, { false }, { fail("compiled again"); true }) { runs.incrementAndGet() }
        assertEquals(2, runs.get())
    }
}
