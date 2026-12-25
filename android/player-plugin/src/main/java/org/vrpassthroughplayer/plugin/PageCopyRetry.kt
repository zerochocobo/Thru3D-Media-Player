package org.vrpassthroughplayer.plugin

/** When a page frame that could not be copied into its layer is tried again: one attempt under way at a time, not for ever. */
internal class PageCopyRetry {
    private var left = LIMIT
    private var waiting = false
    /** After a copy: whether to come back in [WAIT_MS]. */
    fun again(copied: Boolean): Boolean {
        if (copied) { left = LIMIT; return false }
        if (waiting || left <= 0) return false
        left--; waiting = true
        return true
    }
    /** That time is up. False: a newer frame got through meanwhile. */
    fun due(): Boolean {
        waiting = false
        return left < LIMIT
    }
    companion object {
        const val WAIT_MS = 30L
        const val LIMIT = 100
    }
}
