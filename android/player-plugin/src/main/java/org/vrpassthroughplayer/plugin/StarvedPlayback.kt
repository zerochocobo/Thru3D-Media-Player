package org.vrpassthroughplayer.plugin

/** Whether a film keeps running out of data in the middle of playing: at least three waits of together four seconds
 * within two minutes. The wait after a jump, or right after the start, is how every film begins and does not count. */
internal class StarvedPlayback {
    private class Wait(val startNs: Long, var lastedNs: Long = 0)
    private val waits = ArrayDeque<Wait>()
    private var current: Wait? = null
    private var ignoring = false
    private var waitingBefore = false
    private var epoch = Long.MIN_VALUE
    private var settledNs = 0L
    private var lastNs = 0L

    fun observe(nowNs: Long, waiting: Boolean, epochFloor: Long): Boolean {
        // A headset that slept, or a thread that was held up, was not waiting for data all that time.
        val passed = if (lastNs == 0L) 0L else (nowNs - lastNs).coerceIn(0, STEP_NS)
        lastNs = nowNs
        if (epochFloor != epoch) { epoch = epochFloor; settledNs = nowNs + SETTLE_NS; current = null; ignoring = waiting }
        if (!waiting) { current = null; ignoring = false }
        else if (!waitingBefore && !ignoring) {
            if (nowNs < settledNs) ignoring = true else current = Wait(nowNs).also { waits.addLast(it) }
        } else current?.let { it.lastedNs += passed }
        waitingBefore = waiting
        while (waits.isNotEmpty() && nowNs - waits.first().startNs > WINDOW_NS) waits.removeFirst()
        return waits.size >= WAITS && waits.sumOf { it.lastedNs } >= STARVED_NS
    }

    companion object {
        private const val WAITS = 3
        private const val STARVED_NS = 4_000_000_000L
        private const val WINDOW_NS = 120_000_000_000L
        private const val SETTLE_NS = 5_000_000_000L
        private const val STEP_NS = 1_000_000_000L
    }
}
