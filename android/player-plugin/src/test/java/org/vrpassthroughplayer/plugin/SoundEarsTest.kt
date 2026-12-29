package org.vrpassthroughplayer.plugin

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Test
import java.util.concurrent.Executor

class SoundEarsTest {
    private val waiting = mutableListOf<Runnable>()
    private val told = mutableListOf<Int>()
    private val made = mutableListOf<Int>()
    private var fails = false
    private val ears = SoundEars({ told.add(it) }, { made.add(it); if (fails) error("no memory") else byteArrayOf(it.toByte(), 9) }, Executor { waiting.add(it) })
    private fun work() { while (waiting.isNotEmpty()) waiting.removeAt(0).run() }

    @Test fun knocksAreMadeAndHandedOutOnce() {
        ears.prepare(2); ears.prepare(2); ears.prepare(4)
        assertEquals(0, ears.take(2).size)
        work()
        assertEquals(listOf(2, 4), made)
        ears.prepare(2); work()
        assertEquals(listOf(2, 4), made)
        assertArrayEquals(byteArrayOf(2, 9), ears.take(2))
        assertEquals(0, ears.take(2).size)
        assertArrayEquals(byteArrayOf(4, 9), ears.take(4))
        ears.prepare(2); work()
        assertArrayEquals(byteArrayOf(2, 9), ears.take(2))
        assertEquals(emptyList<Int>(), told)
    }

    @Test fun onlyTheLastChoiceCounts() {
        ears.choose(1); ears.choose(2); ears.choose(0)
        work()
        assertEquals(listOf(0), told)
    }

    @Test fun failedKnocksCanBeAskedForAgain() {
        fails = true
        ears.prepare(1); ears.choose(1); work()
        assertEquals(listOf(1), told); assertEquals(0, ears.take(1).size)
        fails = false
        ears.prepare(1); work()
        assertEquals(2, ears.take(1).size)
    }

    @Test fun ownThreadEndsWhenIdle() {
        val real = SoundEars({ told.add(it) }, { byteArrayOf(1) })
        real.prepare(3)
        val end = System.nanoTime() + 5_000_000_000
        var sound = ByteArray(0)
        while (sound.isEmpty() && System.nanoTime() < end) { Thread.sleep(5); sound = real.take(3) }
        assertEquals(1, sound.size)
    }
}
