package org.vrpassthroughplayer.plugin

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class CaptureOutcomesTest {
    @Test fun aLongClipKeepsItsResultWhateverWasTakenMeanwhile() {
        val outcomes = CaptureOutcomes()
        outcomes[1] = "saving"
        for (id in 2..40) { outcomes[id] = "saved"; outcomes.settle(id) }
        assertEquals("saving", outcomes[1])
        outcomes[1] = "saved"; outcomes.settle(1)
        assertEquals("saved", outcomes[1])
        for (id in 41..47) { outcomes[id] = "saved"; outcomes.settle(id) }
        assertEquals("saved", outcomes[1])
    }

    @Test fun onlyTheLastOnesToFinishAreKept() {
        val outcomes = CaptureOutcomes(3)
        for (id in 1..5) { outcomes[id] = "saved $id"; outcomes.settle(id) }
        assertNull(outcomes[1]); assertNull(outcomes[2])
        for (id in 3..5) assertEquals("saved $id", outcomes[id])
    }
}
