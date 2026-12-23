package org.vrpassthroughplayer.plugin

import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicLong

/** Diagnostics for one remote source's upstream range requests: whether a stalled first frame
 * waits on response headers, a body that stopped, or nothing at all. Lock-free; the loading
 * status reads it every 500 ms and must never wait on IO. Numbers only, never an address. */
internal class OriginReadState(private val clock: () -> Long = System::nanoTime) {
    private val requests = AtomicLong()
    private val waiting = AtomicInteger()
    private val reading = AtomicInteger()
    private val bodyRetries = AtomicLong()
    private val timeoutRetries = AtomicLong()
    private val failures = AtomicLong()
    private val busyWaits = AtomicLong()
    @Volatile private var lastRequestNs = 0L
    @Volatile private var lastByteNs = 0L
    @Volatile private var lastOffset = -1L
    @Volatile private var lastStatus = 0

    fun requestStarted(offset: Long) {
        requests.incrementAndGet(); waiting.incrementAndGet()
        lastOffset = offset; lastRequestNs = clock()
    }
    /** Pairs with requestStarted, whatever the outcome; status 0 when no response arrived. */
    fun requestEnded(status: Int) { waiting.decrementAndGet(); lastStatus = status }
    /** Around each wait for response body bytes: a body that stops midway is waited on here, not in [requestStarted]. */
    fun bodyReadStarted() { reading.incrementAndGet() }
    fun bodyReadEnded() { reading.decrementAndGet() }
    fun bytesRead() { lastByteNs = clock() }
    fun bodyRetried() { bodyRetries.incrementAndGet() }
    /** A range request that got no response in time and was sent again once. */
    fun timeoutRetried() { timeoutRetries.incrementAndGet() }
    fun failed() { failures.incrementAndGet() }
    /** The drive had no connection free; the same range is asked for again after a wait. */
    fun busyWaited() { busyWaits.incrementAndGet() }

    fun snapshot(): Map<String, Long> {
        val now = clock()
        fun age(stamp: Long) = if (stamp == 0L) -1L else (now - stamp) / 1_000_000
        return mapOf("origin_requests" to requests.get(), "origin_waiting" to waiting.get().toLong(), "origin_reading" to reading.get().toLong(),
            "origin_body_retries" to bodyRetries.get(), "origin_timeout_retries" to timeoutRetries.get(),
            "origin_failures" to failures.get(), "origin_busy_waits" to busyWaits.get(),
            "origin_request_age_ms" to age(lastRequestNs), "origin_idle_ms" to age(lastByteNs),
            "origin_offset" to lastOffset, "origin_status" to lastStatus.toLong())
    }
}
