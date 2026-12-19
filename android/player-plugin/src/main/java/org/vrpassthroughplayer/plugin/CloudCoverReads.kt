package org.vrpassthroughplayer.plugin

import java.util.concurrent.CountDownLatch

/** One speculative transfer. Browse/open workers preempt it and wait for the reader to
 * release its connection. Foreground operations never queue behind one another here. */
internal class CloudCoverReads {
    private class Flight(val stop: CloudCancellation, val done: CountDownLatch = CountDownLatch(1))
    private var flight: Flight? = null
    private var foreground = 0

    fun <T> ifIdle(stop: CloudCancellation, read: () -> T): T? {
        val owner = synchronized(this) {
            if (flight != null || foreground != 0 || stop.cancelled) return null
            Flight(stop).also { flight = it }
        }
        return try { read() } finally {
            synchronized(this) { flight = null; owner.done.countDown() }
        }
    }

    fun <T> foreground(work: () -> T): T {
        val prior = synchronized(this) { foreground++; flight }
        return try {
            if (prior != null) {
                prior.stop.cancel()
                prior.done.await()
            }
            work()
        } finally {
            synchronized(this) { foreground-- }
        }
    }
}
