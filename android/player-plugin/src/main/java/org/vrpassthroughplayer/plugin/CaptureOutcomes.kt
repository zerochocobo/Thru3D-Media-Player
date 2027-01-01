package org.vrpassthroughplayer.plugin

import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.ConcurrentLinkedQueue

/** What each capture came to, kept until the interface has asked. The last ones to finish stay, not the last ones to
 * begin: a long clip passed by eight screenshots lost its result the moment it was done, and the interface waited at
 * 99 % until the player was restarted. */
internal class CaptureOutcomes(private val kept: Int = 8) {
    private val states = ConcurrentHashMap<Int, String>()
    private val settled = ConcurrentLinkedQueue<Int>()
    operator fun get(id: Int): String? = states[id]
    operator fun set(id: Int, state: String) { states[id] = state }
    /** [id] has its last state. */
    fun settle(id: Int) {
        settled.add(id)
        while (settled.size > kept) settled.poll()?.let(states::remove)
    }
}
