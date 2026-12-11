package org.vrpassthroughplayer.plugin

import org.junit.Assert.*
import org.junit.Test
import kotlin.math.PI
import kotlin.math.sin
import kotlin.math.sqrt

class VoiceChangerTest {
    private val rate = CoWatchVoice.RATE.toDouble()

    /** One second of a 200 Hz voice-like tone, through the changer frame by frame. */
    private fun run(style: Int, note: Double = 200.0): ShortArray {
        val changer = VoiceChanger()
        val out = ShortArray(CoWatchVoice.RATE)
        var at = 0
        while (at + CoWatchVoice.FRAME <= out.size) {
            val frame = ShortArray(CoWatchVoice.FRAME) { i ->
                val t = (at + i) / rate
                ((sin(2 * PI * note * t) + 0.5 * sin(4 * PI * note * t)) * 8000).toInt().toShort()
            }
            changer.apply(frame, style)
            frame.copyInto(out, at)
            at += CoWatchVoice.FRAME
        }
        return out
    }

    /** Pitch from the autocorrelation peak between 70 and 500 Hz, over the second half. */
    private fun pitch(samples: ShortArray): Double {
        val from = samples.size / 2
        var best = 0
        var bestValue = Double.NEGATIVE_INFINITY
        for (lag in (rate / 500).toInt()..(rate / 70).toInt()) {
            var sum = 0.0
            for (i in from until samples.size - lag) sum += samples[i].toDouble() * samples[i + lag]
            if (sum > bestValue) { bestValue = sum; best = lag }
        }
        return rate / best
    }

    private fun loudness(samples: ShortArray): Double {
        var sum = 0.0
        for (i in samples.size / 2 until samples.size) sum += samples[i].toDouble() * samples[i]
        return sqrt(sum / (samples.size / 2)) / 32768.0
    }

    @Test fun ownVoiceIsUntouched() {
        assertEquals(200.0, pitch(run(0)), 4.0)
    }

    @Test fun deeperAndBrighterMoveThePitch() {
        assertEquals(160.0, pitch(run(1)), 8.0)
        assertEquals(250.0, pitch(run(2)), 10.0)
        assertTrue(loudness(run(1)) > 0.1 && loudness(run(2)) > 0.1)
    }

    @Test fun robotSingsOneNoteWhateverTheVoice() {
        val low = pitch(run(3, 150.0))
        val high = pitch(run(3, 260.0))
        assertEquals(120.0, low, 6.0)
        assertEquals(120.0, high, 6.0)
        assertTrue(loudness(run(3)) > 0.02)
    }

    @Test fun whisperIsHeardButNotLoud() {
        val level = loudness(run(4))
        assertTrue("level $level", level > 0.01 && level < 0.9)
    }
}
