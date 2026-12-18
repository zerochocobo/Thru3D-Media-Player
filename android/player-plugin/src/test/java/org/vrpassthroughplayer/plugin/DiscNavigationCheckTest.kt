package org.vrpassthroughplayer.plugin

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

class DiscNavigationCheckTest {
    private val sector = UdfImage.SECTOR
    private val start = UdfImage.START
    private val tail = UdfImage.TAIL
    private fun image(files: Map<String, ByteArray>) = UdfImage.of(files)

    private fun header(text: String, size: Int) = ByteArray(size).also { text.toByteArray().copyInto(it) }
    private val disc = linkedMapOf("BDMV/index.bdmv" to header("INDX0200", 120), "BDMV/MovieObject.bdmv" to header("MOBJ0200", 290),
        "BDMV/PLAYLIST/00000.mpls" to header("MPLS0200", 640), "BDMV/CLIPINF/00000.clpi" to header("HDMV0200", 1500),
        "BDMV/STREAM/00000.m2ts" to ByteArray(2000))

    private fun walk(image: ByteArray, size: Int = image.size) = DiscNavigationCheck.walk({ offset, length ->
        if (offset >= size) DiscVolumeCheck.Read(ByteArray(0), total = size.toLong())
        else DiscVolumeCheck.Read(image.copyOfRange(offset.toInt(), minOf(size.toLong(), offset + length).toInt()), total = size.toLong())
    })

    @Test fun aSoundDiscIsNotCalledIncomplete() {
        // The blank stream file is never looked at: a black or unwritten clip is not this check's business.
        assertEquals(DiscNavigationCheck.Result("Disc navigation check: present/4", false), walk(image(disc)))
    }

    @Test fun anEndThatWasNeverWrittenIsIncomplete() {
        val image = image(disc)
        image.fill(0, (start + tail) * sector)
        assertEquals(DiscNavigationCheck.Result("Disc navigation check: index=blank", true), walk(image))
    }

    @Test fun aCopyThatStopsBeforeTheFilesIsIncomplete() {
        assertEquals(DiscNavigationCheck.Result("Disc navigation check: index=outside", true), walk(image(disc), (start + tail) * sector))
    }

    @Test fun eachNavigationFileCounts() {
        for ((name, kind) in listOf("BDMV/MovieObject.bdmv" to "objects", "BDMV/PLAYLIST/00000.mpls" to "playlist", "BDMV/CLIPINF/00000.clpi" to "clipinfo")) {
            val result = walk(image(LinkedHashMap(disc).also { it[name] = ByteArray(disc.getValue(name).size) }))
            assertEquals("Disc navigation check: $kind=blank", result.line); assertTrue(result.incomplete)
        }
        assertTrue(walk(image(mapOf("VIDEO_TS/VIDEO_TS.IFO" to ByteArray(2048)))).incomplete)
        assertFalse(walk(image(mapOf("VIDEO_TS/VIDEO_TS.IFO" to header("DVDVIDEO-VMG", 2048)))).incomplete)
    }

    @Test fun whatCannotBeReadProvesNothing() {
        val image = image(disc)
        val failing = DiscNavigationCheck.walk({ offset, length ->
            if (offset >= 10 * 65536) DiscVolumeCheck.Read(ByteArray(0), total = image.size.toLong(), error = "SocketTimeoutException")
            else DiscVolumeCheck.Read(image.copyOfRange(offset.toInt(), offset.toInt() + length), total = image.size.toLong())
        })
        assertEquals(DiscNavigationCheck.Result("Disc navigation check: unknown/read", false), failing)
        assertEquals("Disc navigation check: unknown/timeout", DiscNavigationCheck.walk({ _, _ -> error("not read") }, { true }).line)
        assertFalse(walk(ByteArray(600 * sector)).incomplete)
        assertFalse(walk(ByteArray(600 * sector) { (it * 31).toByte() }).incomplete)
        assertFalse(walk(image(mapOf("readme.txt" to header("x", 20)))).incomplete)
        assertFalse(DiscNavigationCheck.inspect(File("gone.iso").absolutePath).incomplete)
    }

    @Test fun otherKnownCausesKeepTheirOwnReport() {
        assertTrue(DiscNavigationCheck.applies("Disc preflight -13: Permission denied (check=not_bluray)"))
        assertTrue(DiscNavigationCheck.applies("Disc preflight -1094995529: Invalid data (check=volume_unreadable)"))
        assertFalse(DiscNavigationCheck.applies("Disc preflight -13: Permission denied (check=encrypted)"))
        assertFalse(DiscNavigationCheck.applies("Disc preflight -38: Function not implemented (check=video_format)"))
    }

    @Test fun theReportNamesTheImageEvenWhenTheReaderHasItsOwnError() {
        val failure = PlaybackFailureException(PlaybackFailure("disc_image_incomplete", "parsing", "Disc preflight -13: x"), IllegalStateException("x"))
        val report = PlaybackFailure.report("MPV_FRAME_PIPELINE_FAILED", failure, "parsing", PlaybackFailure("http_error", "reading"))
        assertEquals("disc_image_incomplete", report.getString("reason"))
    }
}
