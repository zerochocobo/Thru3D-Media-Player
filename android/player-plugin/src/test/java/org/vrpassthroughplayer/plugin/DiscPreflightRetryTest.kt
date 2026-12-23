package org.vrpassthroughplayer.plugin

import org.junit.Assert.*
import org.junit.Test

class DiscPreflightRetryTest {
    private val remote = "http://127.0.0.1:41234/stream/abc"

    @Test fun networkReadFailuresOfARemoteDiscAreRetried() {
        assertTrue(DiscPreflightRetry.worthRetry(remote, "Disc preflight -1094995529: Invalid data found when processing input"))
        assertTrue(DiscPreflightRetry.worthRetry(remote, "Disc preflight -5: I/O error"))
        assertEquals(-1094995529, DiscPreflightRetry.code("Disc preflight -1094995529: Invalid data"))
    }

    @Test fun layoutRefusalsLocalFilesAndOtherErrorsAreNot() {
        val repeated = "Disc preflight -1094995529: Invalid data (check=volume_repeats_4g)"
        assertTrue(DiscPreflightRetry.repeatingVolume(repeated))
        assertFalse(DiscPreflightRetry.worthRetry(remote, repeated))
        assertFalse(DiscPreflightRetry.repeatingVolume("Disc preflight -1094995529: Invalid data (check=volume_unreadable)"))
        assertFalse(DiscPreflightRetry.worthRetry(remote, "Disc preflight -38: Function not implemented (check=video_format)"))
        assertFalse(DiscPreflightRetry.worthRetry("/storage/emulated/0/Movies/a.iso", "Disc preflight -5: I/O error"))
        assertFalse(DiscPreflightRetry.worthRetry("fd://42", "Disc preflight -5: I/O error"))
        assertFalse(DiscPreflightRetry.worthRetry(remote, "Disc decoder build unavailable"))
        assertNull(DiscPreflightRetry.code("Disc preflight timed out"))
    }
}
