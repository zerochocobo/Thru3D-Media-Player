package org.vrpassthroughplayer.plugin

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class CaptureViewTest {
    private fun layout(geometry: Int = 1, stereo: Boolean = true, stacked: Boolean = false, half: Boolean = false, swap: Boolean = false, fov: Int = 180) =
        JSONObject().put("version", 1).put("geometry", geometry).put("stereo_sbs", stereo).put("top_bottom", stacked)
            .put("stereo_half", half).put("swap_eyes", swap).put("fisheye_fov", fov)
    private fun request(eye: Int, apart: Boolean = false, look: Boolean = false) = JSONObject().put("view", JSONObject().put("eye", eye).put("apart", apart)
        .apply { if (look) put("look", JSONArray(listOf(1, 0, 0, 0, 1, 0, 0, 0, -1, 0, 0, 0, .7673, .4316, 0, 0))) })
    private fun parse(eye: Int, mode: JSONObject, apart: Boolean = false, look: Boolean = false) = CaptureView.parse(request(eye, apart, look), mode)

    @Test fun nothingIsTakenAwayUnlessAsked() {
        assertNull(CaptureView.parse(JSONObject(), layout()))
        assertNull(parse(1, layout(stereo = false)))
    }
    @Test fun eachEyeIsItsOwnHalfAndOpensAsOnePicture() {
        assertArrayEquals(intArrayOf(0, 0, 2048, 2048), parse(0, layout())!!.region(4096, 2048))
        assertArrayEquals(intArrayOf(2048, 0, 2048, 2048), parse(1, layout())!!.region(4096, 2048))
        assertArrayEquals(intArrayOf(0, 960, 1920, 960), parse(1, layout(3, stacked = true))!!.region(1920, 1920))
        assertArrayEquals(intArrayOf(2048, 0, 2048, 2048), parse(0, layout(swap = true))!!.region(4096, 2048))
        val right = parse(1, layout(2, half = true, swap = true, fov = 200))!!
        assertArrayEquals(intArrayOf(0, 0, 1), right.cut)
        assertEquals(2, right.mode.getInt("geometry")); assertEquals(200, right.mode.getInt("fisheye_fov"))
        for (flag in listOf("stereo_sbs", "top_bottom", "stereo_half", "swap_eyes")) assertFalse(right.mode.getBoolean(flag))
        assertEquals("_left", parse(0, layout())!!.suffix); assertEquals("_right", right.suffix)
    }
    @Test fun eyesKeptApartAreNeverHalved() {
        for (eye in 0..1) {
            val view = parse(eye, layout(), apart = true)!!
            assertNull(view.cut)
            assertArrayEquals(intArrayOf(0, 0, 4096, 4096), view.region(4096, 4096))
            assertFalse(view.mode.getBoolean("stereo_sbs")); assertEquals("", view.suffix); assertEquals(eye == 1, view.otherEye)
        }
    }
    @Test fun aViewIsFlatAndAsFineAsTheFilm() {
        val view = parse(0, layout(), look = true)!!
        assertEquals(0, view.mode.getInt("geometry"))
        val (width, height) = view.lookSize(2880, 2880)
        // 2880 pixels over 180 degrees are 917 a radian; the middle of a flat picture holds as many.
        assertEquals(917 * 2 * .7673, 1407.0, 1.0)
        assertEquals(1920, width); assertEquals(1080, height)
        assertEquals(2000, view.lookSize(4096, 4096)[0])
        assertEquals(3840, view.lookSize(8192, 8192)[0]); assertEquals(2160, view.lookSize(8192, 8192)[1])
        assertEquals(2000, parse(0, layout(3, stereo = false), look = true)!!.lookSize(8192, 4096)[0])
        assertEquals(2000, parse(0, layout(half = true), look = true)!!.lookSize(2048, 4096)[0])
        assertThrows(IllegalArgumentException::class.java) { parse(0, layout(0), look = true) }
        assertThrows(IllegalArgumentException::class.java) { parse(2, layout()) }
    }
    private fun saved() = JSONObject().put("state", "saved")
    private fun refused() = JSONObject().put("state", "error").put("error", CaptureView.CANNOT_CUT)

    @Test fun aClipIsCutElseEncodedElseKeptWhole() {
        val film = layout(); val eye = parse(1, film)
        val copies = mutableListOf<Pair<Boolean, Boolean>>() // still a pair, cut
        var encoded = 0
        fun save(view: CaptureView?, cuts: Boolean, encodes: Boolean, stopped: Boolean = false) = CaptureView.save(view, film, { mode, cut ->
            copies.add(mode.getBoolean("stereo_sbs") to (cut != null)); if (cut != null && !cuts) refused() else saved()
        }, { encoded++; if (encodes) saved().put("encoded", true) else error("HDR picture in picture recording unavailable") }) { stopped }

        assertFalse(save(null, true, true).optBoolean("both_eyes")); assertEquals(listOf(true to false), copies); copies.clear()
        assertFalse(save(eye, true, true).optBoolean("both_eyes")); assertEquals(listOf(false to true), copies); assertEquals(0, encoded); copies.clear()
        assertTrue(save(eye, false, true).getBoolean("encoded")); assertEquals(listOf(false to true), copies); copies.clear()
        assertTrue(save(eye, false, false).getBoolean("both_eyes")); assertEquals(listOf(false to true, true to false), copies); copies.clear()
        assertThrows(IllegalStateException::class.java) { save(eye, false, false, stopped = true) }; assertEquals(1, copies.size); copies.clear()
        assertTrue(save(parse(0, film, apart = true), true, true).getBoolean("both_eyes")); assertEquals(listOf(true to false), copies)
    }
    @Test fun otherFailuresAreNotHiddenByASecondTry() {
        var tries = 0
        val result = CaptureView.save(parse(0, layout()), layout(), { _, _ -> tries++; JSONObject().put("state", "error").put("error", "Not enough storage") },
            { fail("Encoded after a storage failure"); saved() }) { false }
        assertEquals("Not enough storage", result.getString("error")); assertEquals(1, tries)
    }
}
