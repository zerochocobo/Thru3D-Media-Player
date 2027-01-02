package org.vrpassthroughplayer.plugin

/** A window of PICO OS 5 that has only just opened can still be hidden by the system, see PicoWindow.open: then it calls
 *  itself back. Later on, hidden means that the user left it. */
internal class WindowArrival {
    private var opened = -1L
    private var calls = 0

    fun opened(now: Long) { opened = now; calls = 0 }

    /** Hidden at [now]: is that still the system's doing? */
    fun early(now: Long) = opened >= 0 && now - opened in 0..EARLY_MS

    /** One more call, while Android still takes one from the background and not for ever against the system. */
    fun callBack(now: Long): Boolean {
        if (opened < 0 || now - opened > CALL_MS || calls >= CALLS) return false
        calls++
        return true
    }

    companion object {
        const val WAIT_MS = 400L // on a PICO 4 the second call has brought it back by then
        private const val EARLY_MS = 6000L // 2.8 s on a PICO 4 Ultra
        private const val CALL_MS = 9000L
        private const val CALLS = 3
    }
}
