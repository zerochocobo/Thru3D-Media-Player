package org.vrpassthroughplayer.plugin

import org.junit.Assert.*
import org.junit.Test

class EyeFilmLightTest {
    @Test fun stagedOnceAndConsumedOnceEvenAfterTheDisplayMovesOn() {
        val stages = mutableListOf<Long>()
        var ready = false
        val expected = ByteArray(16 * 9 * 4) { it.toByte() }
        val light = EyeFilmLight({ _, token, warped -> stages += token; assertTrue(warped) },
            { _, out -> if (ready) out!!.put(expected); ready })
        val first = light.request(0L)
        assertTrue(first > 0)
        assertEquals(-1, light.request(1L))
        light.draw(1, 7, true, 2L)
        light.draw(1, 10, false, 3L)
        assertTrue(light.take(first).isEmpty())
        assertSame(EyeFilmLight.FAILED, light.take(first + 1))
        ready = true
        light.draw(1, 0, false, 4L)
        assertEquals(listOf(7L), stages)
        assertArrayEquals(expected, light.take(first))
        assertSame(EyeFilmLight.FAILED, light.take(first))
        val next = light.request(5L)
        light.draw(1, 11, true, 6L)
        light.draw(1, 12, false, 7L)
        assertSame(EyeFilmLight.FAILED, light.take(first))
        assertArrayEquals(expected, light.take(next))
    }

    @Test fun failedStagePollAndTimeoutEachClearThePrivatePbo() {
        var clears = 0
        var mode = "stage"
        val light = EyeFilmLight({ _, _, _ -> if (mode == "stage") error(mode) },
            { _, out -> if (out == null) clears++ else if (mode == "poll") error(mode); false })
        for (failure in listOf("stage", "poll", "timeout", "noFrame")) {
            mode = failure
            val request = light.request(0)
            light.draw(1, if (mode == "noFrame") 0 else 1, false, 0)
            light.draw(1, 2, false, if (mode == "timeout") 250_000_000L else 1L)
            assertFalse(light.pending)
            assertSame(EyeFilmLight.FAILED, light.take(request))
        }
        assertEquals(4, clears)
    }
}
