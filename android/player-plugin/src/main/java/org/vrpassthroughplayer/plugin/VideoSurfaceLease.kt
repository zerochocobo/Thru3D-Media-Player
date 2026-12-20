package org.vrpassthroughplayer.plugin

/** A wait counted in the time the render thread was running. Asleep or paused it makes no checks, and the
 * decoder being waited for closes no further either: the headset woke to a wait that had "lasted" its ten
 * seconds and the open failed at once. A longer step between two checks is not waiting. */
internal class RunningWait(private val limitMs: Long, private val longestStepMs: Long = 3_000L) {
    private var checkedAt = -1L
    private var waited = 0L
    fun expired(now: Long): Boolean {
        if (checkedAt >= 0 && now - checkedAt in 0..longestStepMs) waited += now - checkedAt
        checkedAt = now
        return waited >= limitMs
    }
}

/** The decoder's asynchronous close owns its Surface until native MPV acknowledges release.
 * Claim and destroy both run on the render thread; a replacement never borrows that ownership. */
internal class VideoSurfaceLease<T : Any> {
    var owner: T? = null
        private set

    enum class Output { WAIT, LAYER, EYE_BUFFER, SLOTS_FULL, SURFACE_TIMEOUT }

    /** Both resources share the open deadline. Only the compositor output needs this lease. A Surface
     * still held at the deadline fails the open: in the field such a source had wedged the
     * whole process, and eye-buffer opens beside it showed no frame either. */
    fun selectOutput(candidate: T, wantsLayer: Boolean, slotsClosing: Boolean, expired: Boolean): Output {
        if (slotsClosing) return if (expired) Output.SLOTS_FULL else Output.WAIT
        if (!wantsLayer) return Output.EYE_BUFFER
        if (acquire(candidate)) return Output.LAYER
        return if (expired) Output.SURFACE_TIMEOUT else Output.WAIT
    }

    fun acquire(candidate: T): Boolean {
        if (owner != null && owner !== candidate) return false
        owner = candidate
        return true
    }

    fun release(candidate: T, destroy: () -> Unit): Boolean {
        if (owner !== candidate) return false
        destroy()
        owner = null
        return true
    }
}
