package org.vrpassthroughplayer.plugin

/**
 * The receiver waits for senders only while somebody can see it. Taken off with nobody sending, it leaves
 * the network and gives back its service and multicast lock; an open mirror stays until it ends.
 * Decisions only, on the receiver's worker thread; [shown] is read from any thread.
 */
internal class AirplayStandby {
    companion object {
        /** A sender that drops and comes straight back (video reset, short Wi-Fi gap) still finds the receiver. */
        const val LINGER_MS = 10_000L
    }
    @Volatile var parked = false; private set
    @Volatile private var returning = false
    /** True once, when the receiver has to stop waiting. */
    fun park(wanted: Boolean, foreground: Boolean, mirroring: Boolean, state: String): Boolean {
        if (parked || !wanted || foreground || mirroring) return false
        parked = true; returning = state == "ready"
        return true
    }
    fun due(wanted: Boolean, foreground: Boolean) = parked && wanted && foreground
    fun back() { parked = false }
    fun settled() { returning = false }
    fun reset() { parked = false; returning = false }
    /** Coming back takes a moment. Reporting it would redraw the open menu each time the headset is put on. */
    fun shown(state: String) = if (returning && (state == "off" || state == "starting")) "ready" else state
}
