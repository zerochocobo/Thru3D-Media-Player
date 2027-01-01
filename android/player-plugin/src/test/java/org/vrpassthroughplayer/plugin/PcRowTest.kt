package org.vrpassthroughplayer.plugin

import org.junit.Assert.assertEquals
import org.junit.Test

class PcRowTest {
    private var time = 1000L
    private val plans = mutableListOf<Pair<Long, () -> Unit>>()
    private val sent = mutableListOf<List<Int>>()
    private val row = PcRow({ time }, { ms, act -> plans += time + ms to act }) { keys, x, y -> sent += listOf(keys,x,y) }

    private fun pass(ms: Long) {
        val until = time + ms
        while (true) {
            val next = plans.filter { it.first <= until }.minByOrNull { it.first } ?: break
            plans.remove(next)
            time = next.first
            next.second()
        }
        time = until
    }

    @Test fun aQuickPullLastsLongEnoughForAGame() {
        row.key(15,true)
        pass(20)
        row.key(15,false)
        assertEquals(listOf(listOf(1 shl 15,-1,-1)),sent)
        pass(99)
        assertEquals(1,sent.size)
        pass(1)
        assertEquals(listOf(0,-1,-1),sent.last())
        assertEquals(2,sent.size)
    }

    @Test fun aHeldKeyStaysDownUntilItIsLetGo() {
        row.key(13,true)
        row.key(13,true)
        pass(3000)
        assertEquals(1,sent.size)
        row.key(13,false)
        assertEquals(listOf(0,-1,-1),sent.last())
        assertEquals(2,sent.size)
        row.key(13,false)
        assertEquals(2,sent.size)
    }

    @Test fun twoQuickPullsAreTwoPresses() {
        row.key(6,true); pass(30); row.key(6,false); pass(30)
        row.key(6,true); pass(30); row.key(6,false)
        assertEquals(listOf(64,0,64),sent.map { it[0] })
        // The first pull's time is up while the second still has to last.
        pass(60)
        assertEquals(3,sent.size)
        pass(60)
        assertEquals(listOf(64,0,64,0),sent.map { it[0] })
    }

    @Test fun eachHandHasItsOwnKey() {
        row.key(4,true); row.key(12,true)
        assertEquals(1 shl 4 or (1 shl 12),sent.last()[0])
        pass(200)
        row.key(4,false)
        assertEquals(1 shl 12,sent.last()[0])
    }

    @Test fun aPressOnTheTouchpadKeepsItsFinger() {
        row.touch(480,540)
        row.key(14,true)
        row.key(14,false)
        row.touch(-1,0)
        assertEquals(listOf(listOf(0,480,540),listOf(1 shl 14,480,540)),sent)
        pass(120)
        assertEquals(listOf(listOf(0,480,540),listOf(0,-1,-1)),sent.takeLast(2))
        assertEquals(4,sent.size)
    }

    @Test fun aSwipePressesNothing() {
        row.touch(900,500); row.touch(900,500); row.touch(1100,500); row.touch(-1,0); row.touch(-1,0)
        assertEquals(listOf(listOf(0,900,500),listOf(0,1100,500),listOf(0,-1,-1)),sent)
    }

    @Test fun anotherFingerDoesNotJumpThere() {
        row.touch(100,100); row.key(14,true); row.key(14,false); row.touch(-1,0)
        row.touch(1800,900)
        assertEquals(listOf(listOf(1 shl 14,-1,-1),listOf(1 shl 14,1800,900)),sent.takeLast(2))
        pass(120)
        assertEquals(listOf(0,1800,900),sent.last())
    }

    @Test fun clearingLetsGoOfEverythingAtOnce() {
        row.clear()
        assertEquals(0,sent.size)
        row.touch(5,6); row.key(14,true); row.key(14,false); row.touch(-1,0)
        row.clear()
        assertEquals(listOf(0,-1,-1),sent.last())
        val count = sent.size
        pass(500)
        row.key(14,true)
        pass(20)
        assertEquals(count+1,sent.size)
    }

    @Test fun keysThatAreNotThereAreIgnored() {
        row.key(-1,true); row.key(16,true)
        assertEquals(0,sent.size)
    }
}
