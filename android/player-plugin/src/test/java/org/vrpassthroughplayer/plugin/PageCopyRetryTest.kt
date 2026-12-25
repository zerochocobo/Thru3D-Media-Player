package org.vrpassthroughplayer.plugin

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class PageCopyRetryTest {
    @Test fun aCopiedFrameNeedsNothingMore() {
        assertFalse(PageCopyRetry().again(true))
    }

    @Test fun aStillPageIsTriedUntilItGetsThrough() {
        val retry = PageCopyRetry()
        assertTrue(retry.again(false))
        assertTrue(retry.due()); assertTrue(retry.again(false))
        assertTrue(retry.due()); assertFalse(retry.again(true))
    }

    @Test fun manyFailingFramesShareOneAttempt() {
        val retry = PageCopyRetry()
        assertEquals(1, (1..20).count { retry.again(false) })
    }

    @Test fun aNewerFrameThatGotThroughEndsIt() {
        val retry = PageCopyRetry()
        retry.again(false); retry.again(true)
        assertFalse(retry.due())
        assertTrue("The next failure starts afresh", retry.again(false))
    }

    @Test fun itStopsAskingARuntimeThatNeverAnswers() {
        val retry = PageCopyRetry()
        var asked = 0
        while (retry.again(false)) { asked++; retry.due() }
        assertEquals(PageCopyRetry.LIMIT, asked)
        retry.again(true)
        assertTrue("until a frame gets through again", retry.again(false))
    }
}
