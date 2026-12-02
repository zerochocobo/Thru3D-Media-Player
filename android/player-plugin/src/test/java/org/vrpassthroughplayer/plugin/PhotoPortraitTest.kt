package org.vrpassthroughplayer.plugin

import org.junit.Assert.*
import org.junit.Test
import java.nio.file.Files
import java.io.File

class PhotoPortraitTest {
    @Test fun quantizationPreservesTransparentOpaqueAndSoftEdges() {
        assertEquals(0, PhotoPortrait.alphaByte(0f))
        assertEquals(255, PhotoPortrait.alphaByte(1f))
        assertEquals(128, PhotoPortrait.alphaByte(0.5f))
        assertEquals(1, PhotoPortrait.alphaByte(1f/255))
        assertEquals(254, PhotoPortrait.alphaByte(254f/255))
    }
    @Test fun nativePlanKeepsThePhotosOwnPacking() {
        // VR180 side by side: one square share per eye, the mask SBS like the photo.
        val sbs = PhotoPortrait.nativePlan(8192, 4096, 1)
        assertEquals(listOf(0 to 0, 1 to 0), sbs.cells)
        assertEquals(PhotoDepthInput.Tile(0f, 0f, 0.5f, 1f), sbs.tiles[0])
        assertEquals(PhotoDepthInput.Tile(0.5f, 0f, 1f, 1f), sbs.tiles[1])
        assertEquals(2 * PhotoPortrait.EDGE, sbs.width); assertEquals(PhotoPortrait.EDGE, sbs.height)
        // Mono 360: two square-ish shares, so a person is not squeezed into half the input.
        val mono = PhotoPortrait.nativePlan(8192, 4096, 0)
        assertEquals(listOf(0 to 0, 1 to 0), mono.cells)
        assertEquals(PhotoDepthInput.Tile(0f, 0f, 0.5f, 1f), mono.tiles[0])
        // Top-bottom 360: each 2:1 eye in two shares, eyes stacked as in the photo.
        val tb = PhotoPortrait.nativePlan(4096, 4096, 2)
        assertEquals(listOf(0 to 0, 1 to 0, 0 to 1, 1 to 1), tb.cells)
        assertEquals(PhotoDepthInput.Tile(0.5f, 0.5f, 1f, 1f), tb.tiles[3])
        assertEquals(2 * PhotoPortrait.EDGE, tb.width); assertEquals(2 * PhotoPortrait.EDGE, tb.height)
        // Shares never exceed four per eye however wide the strip.
        assertEquals(4, PhotoPortrait.nativePlan(20000, 1000, 0).columns)
        try { PhotoPortrait.nativePlan(100, 100, 3); fail("unknown layout") } catch (_: IllegalArgumentException) { }
    }
    @Test fun invalidModelOutputsAreRejected() {
        for (value in listOf(Float.NaN,Float.POSITIVE_INFINITY,-0.01f,1.01f)) {
            try { PhotoPortrait.alphaByte(value); fail("invalid alpha $value") }
            catch (_: IllegalArgumentException) { }
        }
    }
    @Test fun liveAdjustmentsKeepOnlyThreeMatteFilesAndPreserveSourceMask() {
        val directory = Files.createTempDirectory("photo-portrait-cache").toFile()
        try {
            val source = File(directory,"mask.png").apply { writeBytes(byteArrayOf(1)) }
            val unrelated = File(directory,"other.r8").apply { writeBytes(byteArrayOf(2)) }
            val mattes = (0..5).map { value ->
                File(directory,"matte-$value-2x1.r8").apply {
                    writeBytes(byteArrayOf(1,2)); assertTrue(setLastModified(1000L+value))
                }
            }
            // The active pair stays alive even when its timestamp is older than cached pairs.
            PhotoPortrait.retainRecentMattes(directory,mattes.first())
            assertEquals(listOf(mattes[0],mattes[4],mattes[5]).toSet(),mattes.filter { it.exists() }.toSet())
            assertTrue(source.exists()); assertTrue(unrelated.exists())
        } finally { directory.deleteRecursively() }
    }

}
