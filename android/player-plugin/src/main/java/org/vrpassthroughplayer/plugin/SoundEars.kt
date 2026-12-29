package org.vrpassthroughplayer.plugin

import java.util.concurrent.Executor
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.ThreadPoolExecutor
import java.util.concurrent.TimeUnit

/** Whose ears surround sound is made for. Working out a person's, or the knocks to try them with, takes up to a few
 * tenths of a second, so neither happens on the caller's thread. Of several choices only the last one counts. */
internal class SoundEars(private val set: (Int) -> Unit, private val knocks: (Int) -> ByteArray?, private val work: Executor = worker()) {
    private val lock = Any()
    private var last = 0
    private val asked = mutableSetOf<Int>()
    private val ready = mutableMapOf<Int, ByteArray>()

    fun choose(whose: Int) {
        val own = synchronized(lock) { ++last }
        work.execute { if (synchronized(lock) { own == last }) set(whose) }
    }

    fun prepare(whose: Int) {
        if (!synchronized(lock) { whose !in ready && asked.add(whose) }) return
        work.execute {
            val made = runCatching { knocks(whose) }.getOrNull()
            synchronized(lock) { asked.remove(whose); if (made != null) ready[whose] = made }
        }
    }

    fun take(whose: Int): ByteArray = synchronized(lock) { ready.remove(whose) } ?: ByteArray(0)

    private companion object {
        fun worker() = ThreadPoolExecutor(1, 1, 5, TimeUnit.SECONDS, LinkedBlockingQueue()) { Thread(it, "sound-ears") }.apply { allowCoreThreadTimeOut(true) }
    }
}
