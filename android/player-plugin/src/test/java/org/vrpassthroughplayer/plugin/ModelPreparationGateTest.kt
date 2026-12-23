package org.vrpassthroughplayer.plugin

import org.junit.Assert.*
import org.junit.Test
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger

class ModelPreparationGateTest {
    @Test fun serializeWorkersAndReleaseAfterFailure() {
        val running=AtomicInteger(); val maximum=AtomicInteger()
        val workers=Executors.newFixedThreadPool(4)
        try {
            val jobs=(1..40).map { workers.submit {
                ModelPreparationGate.run {
                    val n=running.incrementAndGet(); maximum.accumulateAndGet(n,::maxOf)
                    try { Thread.yield() } finally { running.decrementAndGet() }
                }
            } }
            jobs.forEach { it.get(5,TimeUnit.SECONDS) }
            assertEquals(1,maximum.get())
            try { ModelPreparationGate.run { throw IllegalStateException("test") } } catch (_: IllegalStateException) {}
            assertEquals(7,ModelPreparationGate.run { 7 })
        } finally { workers.shutdownNow() }
    }

    @Test fun aCpuModelDoesNotWaitForACompile() {
        val workers=Executors.newFixedThreadPool(2)
        val holding=CountDownLatch(1); val release=CountDownLatch(1)
        try {
            val compile=workers.submit { ModelPreparationGate.run { holding.countDown(); release.await(10,TimeUnit.SECONDS) } }
            assertTrue(holding.await(5,TimeUnit.SECONDS))
            assertEquals(5,workers.submit<Int> { ModelPreparationGate.run(compiles=false) { 5 } }.get(5,TimeUnit.SECONDS))
            assertFalse(compile.isDone)
            release.countDown(); compile.get(5,TimeUnit.SECONDS)
            // Its failure leaves the lock alone too.
            try { ModelPreparationGate.run(false) { throw IllegalStateException("test") } } catch (_: IllegalStateException) {}
            assertEquals(6,ModelPreparationGate.run { 6 })
        } finally { release.countDown(); workers.shutdownNow() }
    }
}
