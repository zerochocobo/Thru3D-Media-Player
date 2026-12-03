package org.vrpassthroughplayer.plugin

import org.junit.Assert.*
import org.junit.Test

class TsMvcPreflightTest {
    @Test fun sourceNamesOnlySelectInspection() {
        assertTrue(TsMvcPreflight.candidate("file:///sdcard/PRIVATE/AVCHD/BDMV/STREAM/00024.MTS"))
        assertTrue(TsMvcPreflight.candidate("http://127.0.0.1/token/clip%203D.m2ts?x=1"))
        assertTrue(TsMvcPreflight.candidate("content://provider/123", "holiday.ts"))
        assertFalse(TsMvcPreflight.candidate("https://server/movie.mp4?name=3d.mts"))
        assertFalse(TsMvcPreflight.candidate("movie3D.iso", "movie.mkv", "notes.mts.txt", "playlist.m3u8"))
    }
    @Test fun ordinaryTransportStreamDoesNotSelectMvc() {
        assertNull(TsMvcPreflight.parse("""{"mvc":false,"present":false,"width":0,"height":0,"header_bytes":65536,"reason":""}"""))
        assertEquals(TsMvcPreflight.Result(3840, 1080),
            TsMvcPreflight.parse("""{"mvc":true,"present":true,"width":3840,"height":1080,"header_bytes":900000,"reason":""}"""))
    }
    @Test fun bothViewsOutsideTheDecoderKeepOrdinaryPlaybackAndSayWhy() {
        val reasons = mutableListOf<String>()
        assertNull(TsMvcPreflight.parse("""{"mvc":false,"present":true,"width":0,"height":0,"reason":"interlaced"}""", reasons::add))
        assertNull(TsMvcPreflight.parse("""{"mvc":false,"present":false,"width":0,"height":0,"reason":""}""", reasons::add))
        assertEquals(listOf("interlaced"), reasons)
    }
    @Test fun unsupportedOrMissingDimensionsAreRejected() {
        for ((w, h) in listOf(0 to 1080, 3839 to 1080, 7680 to 2160, 3840 to 0)) {
            assertTrue(runCatching { TsMvcPreflight.parse("""{"mvc":true,"width":$w,"height":$h}""") }.isFailure)
        }
        assertTrue(runCatching { TsMvcPreflight.parse("""{"mvc":true}""") }.isFailure)
    }
    @Test fun failedInspectionKeepsOrdinaryPlayback() {
        val failures = mutableListOf<Throwable>()
        val unreadable = IllegalStateException("TS header source open failed: -5")
        assertNull(TsMvcPreflight.inspect({ throw unreadable }, failures::add))
        assertNull(TsMvcPreflight.inspect({ """{"mvc":true,"width":7680,"height":2160}""" }, failures::add))
        assertNull(TsMvcPreflight.inspect({ "not json" }, failures::add))
        assertSame(unreadable, failures.first())
        assertEquals(3, failures.size)
    }
    @Test fun confirmedMvcSelectsItsRoute() {
        assertEquals(TsMvcPreflight.Result(3840, 1080),
            TsMvcPreflight.inspect({ """{"mvc":true,"present":true,"width":3840,"height":1080}""" }, { throw it }))
        assertNull(TsMvcPreflight.inspect({ """{"mvc":false,"present":false,"width":0,"height":0}""" }, { throw it }))
    }
}
