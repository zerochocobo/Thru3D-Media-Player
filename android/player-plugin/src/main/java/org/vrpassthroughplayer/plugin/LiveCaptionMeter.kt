package org.vrpassthroughplayer.plugin

import org.json.JSONObject

/**
 * What one run of live captions took and lost, for the diagnostic log: numbers only, never what was said.
 * Its owner guards it with one lock.
 */
internal class LiveCaptionMeter {
    private var loadMs = -1L
    private var runs = 0
    private var heardMs = 0L
    private var workMs = 0L
    private var longestWorkMs = 0L
    private var lines = 0
    private var delayMs = 0L
    private var longestDelayMs = 0L
    private var spoken = 0
    private var losses = 0
    private var lostMs = 0L
    private var gaps = 0

    /** The model is ready; sound that came before it was not recognized. */
    fun loaded(ms: Long) { loadMs = ms }

    /** [heard] ms of sound were taken at once and recognized in [work] ms, which gave [found] lines. */
    fun recognized(heard: Long, work: Long, found: Int) {
        runs++; heardMs += heard; workMs += work; longestWorkMs = maxOf(longestWorkMs, work)
        if (found == 0) return
        // From the first sound of this batch to its text. The pause that ends a sentence comes on top.
        val delay = heard + work
        lines += found; spoken++; delayMs += delay; longestDelayMs = maxOf(longestDelayMs, delay)
    }

    /** Unread sound thrown away because recognition had fallen behind. */
    fun lost(ms: Long) { losses++; lostMs += ms }

    /** The sender stopped or changed its sound, so a sentence may have been cut. */
    fun interrupted() { gaps++ }

    fun report(): JSONObject = JSONObject().put("load_ms", loadMs).put("runs", runs).put("heard_ms", heardMs)
        .put("work_ms", workMs).put("longest_work_ms", longestWorkMs).put("lines", lines)
        .put("delay_ms", if (spoken == 0) 0 else delayMs / spoken).put("longest_delay_ms", longestDelayMs)
        .put("losses", losses).put("lost_ms", lostMs).put("gaps", gaps)
}
