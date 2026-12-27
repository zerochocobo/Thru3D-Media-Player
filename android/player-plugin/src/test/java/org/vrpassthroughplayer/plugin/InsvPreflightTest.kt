package org.vrpassthroughplayer.plugin

import org.junit.Assert.*
import org.junit.Test

class InsvPreflightTest {
    private val film = "VID_20010102_120000_00_054.insv"
    private val preview = "LRV_20010102_120000_01_054.lrv"

    @Test fun onlyTheCamerasOwnFilesAreLookedInto() {
        assertTrue(InsvPreflight.candidate("smb://1/a/$film"))
        assertTrue(InsvPreflight.candidate("content://x/1", "", "", preview.uppercase()))
        assertTrue(InsvPreflight.candidate("http://127.0.0.1:80/v.insv?token=a.mp4"))
        assertTrue(InsvPreflight.candidate("smb://1/a/CAM_20200101120000_0001_D.OSV"))
        assertFalse(InsvPreflight.candidate("/sdcard/a.mp4", "/sdcard/insv/film.mkv", "http://h/x.mp4?name=a.insv"))
    }
    @Test fun aFilmCarriesItsPanorama() {
        val value = InsvPreflight.parse("""{"handle":7,"width":3840,"height":3840,"panorama_width":7680,"camera":"Insta360 X6",
            "ten_bit":true,"two_tracks":true,"can_steady":true}""")
        assertEquals(InsvPreflight.Film(7, 7680, "Insta360 X6", true, true, true), value)
        assertTrue(InsvPreflight.parse("""{"handle":8,"panorama_width":6144,"two_tracks":true,"two_files":true}""").twoFiles)
    }
    @Test fun aRefusalKeepsItsReasonForTheViewer() {
        fun reason(json: String, remote: Boolean = false): String {
            val refused = assertThrows(InsvPreflight.Refused::class.java) { InsvPreflight.parse(json) }
            return InsvPreflight.failure(refused, remote).reason
        }
        assertEquals("insv_one_lens", reason("""{"handle":0,"reason":"one_lens","detail":"x"}"""))
        assertEquals("insv_decoder", reason("""{"handle":0,"reason":"second_decoder","detail":""}"""))
        assertEquals("insv_unsupported", reason("""{"handle":0,"reason":"calibration","detail":"no trailer"}"""))
        assertEquals("insv_one_lens", reason("""{"handle":0,"reason":"other_unreadable","detail":""}"""))
        assertEquals("stream_interrupted", reason("""{"handle":0,"reason":"other_unreadable","detail":""}""", true))
        assertEquals("unknown_format", reason("""{"handle":0,"reason":"unreadable","detail":""}"""))
        assertEquals("stream_interrupted", reason("""{"handle":0,"reason":"unreadable","detail":""}""", true))
    }
    @Test fun aMissingLensSaysWhatWasLookedForWithoutNames() {
        val front = "VID_20010101_120000_00_008.insv"; val back = "VID_20010101_120000_10_008.insv"
        assertEquals("camera's name yes, other listed no, insv beside 1 of 3", InsvPreflight.lensSearch(front, listOf(front, "VID_20220625_150000_00_009.insv", "a.mp4")))
        assertEquals("camera's name yes, other listed yes, insv beside 1 of 2", InsvPreflight.lensSearch(front, listOf(front, back.uppercase())))
        assertEquals("camera's name no, other listed no, insv beside 0 of 0", InsvPreflight.lensSearch("holiday.insv", emptyList()))
    }
    @Test fun aDjiFileIsNotToldAboutInstasFiles() {
        fun reason(given: String, remote: Boolean = false) = InsvPreflight.failure(InsvPreflight.Refused(given, ""), remote, InsvPreflight.dji("CAM_1.OSV?t=1")).reason
        assertEquals("osv_unsupported", reason("calibration")); assertEquals("osv_unsupported", reason("layout"))
        assertEquals("osv_unsupported", reason("one_lens")); assertEquals("osv_decoder", reason("second_decoder"))
        assertEquals("unknown_format", reason("unreadable")); assertEquals("stream_interrupted", reason("unreadable", true))
        assertFalse(InsvPreflight.dji("a.osv.mp4"))
        assertTrue(InsvPreflight.renamed("CAM_20200101120000_0001_D.mp4")); assertTrue(InsvPreflight.renamed("CAM_20200102120000_0002_D_1.MP4"))
        assertFalse(InsvPreflight.renamed("DJI_20200101120000_0001_D.mp4"))
    }
    @Test fun aPreviewBelongsToTheRecordingItWasMadeWith() {
        assertTrue(InsvPreflight.previewOf(film, preview))
        assertTrue(InsvPreflight.previewOf("VID_20010101_120000_10_008.insv", "LRV_20010101_120000_11_008.insv"))
        assertFalse(InsvPreflight.previewOf(film, "LRV_20010102_120000_01_055.lrv"))
        assertFalse(InsvPreflight.previewOf(film, "LRV_20261001_135800_01_054.lrv"))
        assertFalse(InsvPreflight.previewOf("holiday.insv", preview))
    }
    @Test fun aFolderShowsOneEntryPerRecording() {
        val names = listOf(film, preview, "LRV_20261001_140000_01_055.lrv", "b.mp4")
        assertEquals(setOf(preview), InsvPreflight.hidden(names, false))
        assertEquals(emptySet<String>(), InsvPreflight.hidden(names, true))
    }
    @Test fun aCameraWithAFilePerLensIsOneEntryToo() {
        val front = "VID_20010101_120000_00_008.insv"; val back = "VID_20010101_120000_10_008.insv"
        val small = "LRV_20010101_120000_11_008.insv"
        assertEquals(setOf(back, small), InsvPreflight.hidden(listOf(front, back, small, "a.mp4"), false))
        assertEquals(setOf(back), InsvPreflight.hidden(listOf(front, back, small), true))
        // One lens is missing: what is left stays in sight, the preview because it is what plays.
        assertEquals(emptySet<String>(), InsvPreflight.hidden(listOf(front, small), false))
        assertEquals(emptySet<String>(), InsvPreflight.hidden(listOf(back, small), false))
        // Another recording's file is not this one's, and flat clips keep every entry.
        assertEquals(emptySet<String>(), InsvPreflight.hidden(listOf(front, back.replace("_008", "_009")), false))
        assertEquals(emptySet<String>(), InsvPreflight.hidden(listOf(front, back).map { it.replace("insv", "mp4") }, false))
        assertEquals(setOf(back.lowercase()), InsvPreflight.hidden(listOf(front, back.lowercase()), false))
    }
    @Test fun theOtherLensHasItsOwnName() {
        val front = "VID_20010101_120000_00_008.insv"; val back = "VID_20010101_120000_10_008.insv"
        assertEquals(back, InsvPreflight.otherLens(front)); assertEquals(front, InsvPreflight.otherLens(back))
        assertEquals("vid_20010101_120000_10_008.MP4", InsvPreflight.otherLens("vid_20010101_120000_00_008.MP4"))
        assertTrue(InsvPreflight.secondLens(back)); assertFalse(InsvPreflight.secondLens(front))
        for (name in listOf(preview, "holiday.insv", "VID_20010101_120000_01_008.insv", "VID_20010101_120000_00_008.lrv", ""))
            assertNull(name, InsvPreflight.otherLens(name))
        assertEquals("LRV_20010101_120000_11_008.insv", InsvPreflight.preview(front, listOf("x", back, "LRV_20010101_120000_11_008.insv")))
        assertNull(InsvPreflight.preview(preview, listOf(film, preview)))
    }
    @Test fun aRenamedOriginalIsOnlyLookedInto() {
        assertTrue(InsvPreflight.renamed(film.replace("insv", "mp4"))); assertTrue(InsvPreflight.renamed("vid_20010102_120000_10_054.MOV"))
        for (name in listOf(film, "VID_20010102_120000.mp4", "my VID_20010102_120000_00_054.mp4", "VID_20010102_120000_00_054(1).mp4", ""))
            assertFalse(name, InsvPreflight.renamed(name))
        assertFalse(InsvPreflight.candidate(film.replace("insv", "mp4")))
    }
    @Test fun aFolderIsListedOnceAndAFailureIsAnAbsentFile() {
        var listed = 0
        val beside = InsvFolder(film, { listed++; listOf(film, preview) }) { name -> if (name == preview) SidecarAudio.Track("/a/$name", name) else error("gone") }
        assertEquals(0, listed)
        assertEquals(listOf(film, preview), beside.names); assertEquals(2, beside.names.size); assertEquals(1, listed)
        assertEquals("/a/$preview", beside.open(preview)?.location); assertNull(beside.open("other"))
        assertEquals(emptyList<String>(), InsvFolder(film, { error("offline") }) { null }.names.toList())
    }
    @Test fun thePanoramaKeepsTheLensesDetailWithinTheLimits() {
        assertEquals(7680, InsvPreflight.outputWidth(7680, 0, layer = true))
        assertEquals(5760, InsvPreflight.outputWidth(7680, 5760, layer = true))
        assertEquals(5120, InsvPreflight.outputWidth(7680, 0, layer = false))
        assertEquals(4096, InsvPreflight.outputWidth(7680, 4096, layer = true))
        assertEquals(3840, InsvPreflight.outputWidth(3840, 0, layer = true))
    }
}
