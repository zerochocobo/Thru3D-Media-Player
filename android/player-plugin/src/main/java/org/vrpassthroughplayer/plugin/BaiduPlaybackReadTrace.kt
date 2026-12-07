package org.vrpassthroughplayer.plugin

import java.util.concurrent.atomic.AtomicLong

/** Anonymous IDs shared across the loopback layers for one Baidu playback. */
internal class BaiduPlaybackReadTrace {
    private val id = playbacks.incrementAndGet()
    private val playerRequests = AtomicLong()
    private val originRequests = AtomicLong()

    fun originRequest(): String? = if (PlaybackPrivacy.diagnostics) "$id.${originRequests.incrementAndGet()}" else null

    fun playerRange(start: Long, requestedEnd: Long, end: Long): PlayerRange? {
        if (!PlaybackPrivacy.diagnostics) return null
        return PlayerRange("baidu_read layer=player playback=$id range=${playerRequests.incrementAndGet()}" +
            " start=$start end=$end requested_end=$requestedEnd")
    }

    internal class PlayerRange(private val fields: String) {
        private val started = System.nanoTime()
        private var first = -1L
        private var last = 0L
        private var bytes = 0L

        init { CloudRequestTrail.record("$fields stage=open") }

        fun firstByte() { first = System.nanoTime() }

        fun sent(count: Int) {
            last = System.nanoTime()
            bytes += count
        }

        fun finish(complete: Boolean) {
            val elapsed = System.nanoTime() - started
            val firstMs = if (first < 0) -1L else (first - started) / 1_000_000
            val rate = if (bytes == 0L) 0L else (bytes * 1e9 / (last - started).coerceAtLeast(1)).toLong()
            CloudRequestTrail.record("$fields stage=end complete=$complete bytes=$bytes" +
                " first_byte_ms=$firstMs elapsed_ms=${elapsed / 1_000_000} bytes_per_sec=$rate")
        }
    }

    companion object {
        const val ORIGIN_HEADER = "X-Thru3D-Baidu-Read"
        private val playbacks = AtomicLong()
    }
}
