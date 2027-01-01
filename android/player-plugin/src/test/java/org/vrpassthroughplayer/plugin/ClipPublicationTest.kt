package org.vrpassthroughplayer.plugin

import org.junit.Assert.*
import org.junit.Test
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger

class ClipPublicationTest {
    private fun took(work: () -> Unit): Long { val from = System.nanoTime(); work(); return (System.nanoTime() - from) / 1_000_000 }

    @Test fun anAnswerInTimeIsTakenAsItIs() {
        val asked = AtomicInteger()
        assertTrue(ClipPublication.await({ true }, { asked.incrementAndGet(); false }))
        assertFalse(ClipPublication.await({ false }, { asked.incrementAndGet(); true }))
        assertEquals(0, asked.get())
        assertEquals("refused", assertThrows(IllegalStateException::class.java) { ClipPublication.await({ error("refused") }, { true }) }.message)
    }

    @Test fun aClipThatIsPublicIsSavedThoughTheGalleryNeverAnswers() {
        val never = CountDownLatch(1); val asked = AtomicInteger()
        try {
            val waited = took {
                assertTrue(ClipPublication.await({ never.await(30, TimeUnit.SECONDS) }, { asked.incrementAndGet() >= 3 }, graceMs = 40, limitMs = 10_000))
            }
            assertEquals(3, asked.get())
            assertTrue("waited $waited ms", waited < 5_000)
        } finally { never.countDown() }
    }

    @Test fun aGalleryThatIsStuckAltogetherFailsInsteadOfHolding() {
        val never = CountDownLatch(1)
        try {
            val waited = took { assertFalse(ClipPublication.await({ never.await(30, TimeUnit.SECONDS) }, { never.await(30, TimeUnit.SECONDS) }, graceMs = 40, limitMs = 300)) }
            assertTrue("waited $waited ms", waited in 250..5_000)
        } finally { never.countDown() }
    }

    @Test fun whatComesAfterTheOutcomeNeverDelaysIt() {
        val never = CountDownLatch(1); val done = CountDownLatch(1)
        try {
            assertTrue(took { ClipPublication.later { never.await(30, TimeUnit.SECONDS) } } < 1_000)
            ClipPublication.later { error("a source that fails to close") }
            ClipPublication.later { done.countDown() }
            assertTrue(done.await(5, TimeUnit.SECONDS))
        } finally { never.countDown() }
    }
}
