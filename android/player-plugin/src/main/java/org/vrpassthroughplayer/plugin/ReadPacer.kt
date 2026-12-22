package org.vrpassthroughplayer.plugin

/**
 * When the player may ask a source again that did not deliver (a WebDAV drive answered 403 to every
 * read after a jump; TPCUJGFT: a media server that had stopped). mpv sends the next request the moment one
 * fails: five a second for 30 s, each asking the drive twice, which can only prolong a drive's own limit. The
 * first failure is answered at once; from then on requests wait until their turn. Data, or the user's next
 * jump, ends the wait.
 */
internal class ReadPacer(private val clock: () -> Long = { System.nanoTime() / 1_000_000 }) {
    private var streak = 0
    private var total = 0L
    private var status = 0
    private var failedAt = 0L
    private var notBefore = 0L

    /** Milliseconds until the next request may go out; 0 for now. */
    @Synchronized fun waitMs(): Long = if (streak == 0) 0 else maxOf(0, notBefore - clock())

    fun now(): Long = clock()

    /** asked: [now] when the failed request went out; httpStatus: the source's answer, or 0 when it gave none. */
    @Synchronized fun failed(asked: Long, httpStatus: Int) {
        total++
        if (streak > 0 && asked < failedAt) return // sent beside the one already counted
        streak++; status = httpStatus; failedAt = clock()
        // No answer at all may be the headset's Wi-Fi coming back: look again sooner.
        val waits = if (httpStatus > 0) REFUSED_MS else UNANSWERED_MS
        notBefore = failedAt + waits[minOf(streak, waits.size) - 1]
    }

    @Synchronized fun delivered() { streak = 0; status = 0 }
    @Synchronized fun jumped() { streak = 0; status = 0 }

    /** The source answered every request of the whole schedule with a refusal. */
    @Synchronized fun refused(): Boolean = status > 0 && streak > REFUSED_MS.size

    @Synchronized fun snapshot(): Map<String, Long> =
        mapOf("proxy_failed" to total, "proxy_failed_in_row" to streak.toLong(), "proxy_failed_status" to status.toLong())

    companion object {
        val REFUSED_MS = longArrayOf(1000, 2000, 4000, 8000)
        val UNANSWERED_MS = longArrayOf(0, 1000, 2000)
    }
}
