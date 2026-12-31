package org.vrpassthroughplayer.plugin

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import java.nio.file.Files
import java.util.Date

class CaptureNameTest {
    private val now = Date(0)
    private fun view(eye: Int = 0, look: Boolean = false, apart: Boolean = false) = CaptureView.parse(
        JSONObject().put("view", JSONObject().put("eye", eye).put("apart", apart)
            .apply { if (look) put("look", JSONArray(listOf(1, 0, 0, 0, 1, 0, 0, 0, -1, 0, 0, 0, .7673, .4316, 0, 0))) }),
        JSONObject().put("version", 1).put("geometry", 1).put("stereo_sbs", true).put("top_bottom", false).put("stereo_half", false)
            .put("swap_eyes", false).put("fisheye_fov", 180))!!
    private fun picture(film: String, view: CaptureView? = null) = CaptureName.base("screenshot", film, view, 754_567_000, null, now)
    private fun film(name: String, view: CaptureView? = null) = picture(name, view).substringBefore("_00-12-34.567")

    @Test fun allThreeCarryTheFilmAndTheTimeInIt() {
        assertEquals("Film_00-12-34.567", picture("Film.mp4"))
        assertEquals("Film_00-12-34.567--00-13-00.000", CaptureName.base("recording", "Film.mp4", null, 754_567_000, 780_000_000, now))
        // Clips saved before keep their names, so that they are still found.
        for (name in listOf("Film.mp4", "Show.S01E02.1080p.mkv", "folder/演示:*?.mp4", "CON.mp4"))
            assertEquals(ClipExportName.base(name, 240_000_000, 480_000_000), CaptureName.base("clip", name, null, 240_000_000, 480_000_000, now))
        assertEquals("A recording's end is never before its start", "Film_00-00-05.000--00-00-05.000",
            CaptureName.base("recording", "Film.mp4", null, 5_000_000, 0, now))
    }

    @Test fun onlyAFilmsOwnExtensionIsTakenOff() {
        assertEquals("Dr. Strange", film("Dr. Strange"))
        assertEquals("Vol.2", film("Vol.2"))
        assertEquals("三体.第3集", film("三体.第3集.MKV"))
        assertEquals("Disc", film("Disc.iso"))
    }

    @Test fun aFilmThatMustNotBeNamedGivesTheDate() {
        for (kind in listOf("screenshot", "recording", "clip"))
            assertTrue(CaptureName.base(kind, "", view(), 754_567_000, 780_000_000, now).matches(Regex("${kind}_\\d{8}_\\d{6}_\\d{3}")))
    }

    @Test fun oneEyeIsNotCalledAPair() {
        assertEquals("film_180_00-12-34.567_left", picture("film_180_LR.mp4", view()))
        assertEquals("film_180_00-12-34.567_right", picture("film_180_3dh_LR.mp4", view(1)))
        assertEquals("Avatar.1080p", film("Avatar.3D.HSBS.1080p.mkv", view()))
        assertEquals("Film", film("Film [Half-SBS].mkv", view()))
        assertEquals("Eyes kept apart are cut nowhere, and not called left", "film_00-12-34.567", picture("film_FS3D.mkv", view(apart = true)))
        assertEquals("Alright Color 3Dfx", film("Alright Color 3Dfx.mp4", view()))
        assertEquals("The whole picture keeps its name", "film_180_LR", film("film_180_LR.mp4"))
    }

    @Test fun aFlatViewIsNeitherAPairNorASphere() {
        val ahead = view(look = true)
        assertEquals("film_00-12-34.567", picture("film_180_LR.mp4", ahead))
        assertEquals("film", film("film_MKX200_FISHEYE190_TB.mp4", ahead))
        assertEquals("Film (3840p) x", film("Film (180 3840p) x.mp4", ahead))
        assertEquals("Film x", film("Film [180_LR] x.mp4", ahead))
        assertEquals("Nothing but marks", "video", film("180_LR.mp4", ahead))
        for (name in listOf("film_180_LR", "360_TB_film", "film.vr180.3dh", "Film [fisheye190] sbs")) {
            val left = film("$name.mp4", ahead)
            assertFalse("$name -> $left", LocalLibraryNames.immersive(left))
        }
    }

    @Test fun aSecondFileIsNumbered() {
        val there = mutableSetOf<String>()
        repeat(3) { there += CaptureName.free("Film_00-12-34.567") { it in there } }
        assertEquals(setOf("Film_00-12-34.567", "Film_00-12-34.567_2", "Film_00-12-34.567_3"), there)
        // A rule without a time: a thousand of one name are not asked for one by one.
        val many = (2..1000).map { "Film_$it" }.toSet() + "Film"
        var asked = 0
        assertEquals("Film_1001", CaptureName.free("Film") { asked++; it in many })
        assertTrue("asked $asked times", asked < 30)
        val gaps = many - "Film_64" - "Film_700"
        assertFalse(CaptureName.free("Film") { it in gaps } in gaps)
    }

    // ---- The viewer's own rule ----

    private fun rule(parts: List<String>, gap: String = "_", text: String = "") =
        JSONObject().put("parts", JSONArray(parts)).put("gap", gap).put("text", text)
    private fun mode(geometry: Int = 0, stereo: Boolean = false, stacked: Boolean = false, half: Boolean = false, swapped: Boolean = false, fov: Int = 180) =
        JSONObject().put("version", 1).put("geometry", geometry).put("stereo_sbs", stereo).put("top_bottom", stacked).put("stereo_half", half)
            .put("swap_eyes", swapped).put("fisheye_fov", fov)
    private fun ruled(rule: JSONObject?, kind: String = "screenshot", film: String = "Show.S01E02.1080p.mkv", title: String = "Show S01E02 Pilot",
                      view: CaptureView? = null, mode: JSONObject = mode(), packing: String = "") =
        CaptureName.base(kind, JSONObject().put("source_name", film).put("title", title).put("packing", packing).put("name_rule", rule ?: JSONObject()),
            mode, view, 754_567_000, if (kind == "screenshot") null else 780_000_000, now)

    @Test fun aRulePutsItsPartsInItsOrder() {
        assertEquals("Show S01E02 Pilot-00-12-34.567", ruled(rule(listOf("title", "time"), "-")))
        assertEquals("clip trip Show.S01E02.1080p 00-12-34.567--00-13-00.000", ruled(rule(listOf("kind", "text", "name", "time"), " ", " trip "), "clip"))
        assertTrue(ruled(rule(listOf("date", "name", "time"))).matches(Regex("\\d{8}_Show\\.S01E02\\.1080p_00-12-34\\.567")))
        assertTrue(ruled(rule(listOf("kind", "date", "clock")), "recording").matches(Regex("recording_\\d{8}_\\d{6}")))
        assertEquals("one eye still says which", "Show.S01E02.1080p-left", ruled(rule(listOf("name"), "-"), view = view()))
    }

    @Test fun noRuleOrTheUsualOneIsTheUsualName() {
        for (kind in listOf("screenshot", "recording", "clip")) {
            val usual = CaptureName.base(kind, "Show.S01E02.1080p.mkv", null, 754_567_000, if (kind == "screenshot") null else 780_000_000, now)
            for (same in listOf(null, rule(listOf("name", "time")), rule(emptyList()), rule(listOf("nonsense")), rule(listOf("text"), text = " . "), rule(listOf("name", "time"), "?")))
                assertEquals(usual, ruled(same, kind))
        }
    }

    @Test fun aRuleDoesNotNameAPrivateFilm() {
        assertTrue(ruled(rule(listOf("title", "text", "time"), text = "mine"), film = "").matches(Regex("screenshot_\\d{8}_\\d{6}_\\d{3}")))
    }

    @Test fun whatSaysNothingIsLeftOutWithItsSeparator() {
        assertEquals("Film_2D", ruled(rule(listOf("text", "name", "title", "layout"), text = "  "), film = "Film.mp4", title = "Film.mp4"))
        assertEquals("a film without a title goes by its file", "Film_00-12-34.567", ruled(rule(listOf("title", "time")), film = "Film.mp4", title = ""))
        assertEquals("a_b_c", ruled(rule(listOf("text"), text = "a/b:c")))
    }

    @Test fun theLayoutIsThatOfTheSavedPicture() {
        fun layout(mode: JSONObject, view: CaptureView? = null, packing: String = "", kind: String = "recording") =
            ruled(rule(listOf("layout")), kind, mode = mode, view = view, packing = packing)
        assertEquals("2D", layout(mode()))
        assertEquals("180_LR", layout(mode(1, true)))
        assertEquals("360_TB", layout(mode(3, true, true)))
        assertEquals("360", layout(mode(3)))
        assertEquals("180_RL", layout(mode(1, true, swapped = true)))
        assertEquals("FISHEYE190_LR", layout(mode(2, true, fov = 190)))
        assertEquals("Full-SBS", layout(mode(0, true)))
        assertEquals("Half-TB_BT", layout(mode(0, true, true, true, true)))
        assertEquals("180_left", layout(mode(1, true), view()))
        assertEquals("2D", layout(mode(1, true), view(look = true), kind = "screenshot"))
        assertEquals("FS3D", layout(mode(0, true), packing = "FS3D"))
        assertEquals("a still of alternating eyes is one of them", "2D", layout(mode(0, true), packing = "FS3D", kind = "screenshot"))
    }

    @Test fun theFilmGivesWayInALongName() {
        val every = listOf("name", "title", "time", "date", "clock", "kind", "layout", "text")
        val name = ruled(rule(every, " ", "长".repeat(60)), "recording", "电影".repeat(80) + ".mkv", "😀".repeat(100), view(), mode(2, true, fov = 220))
        assertTrue(name.toByteArray(Charsets.UTF_8).size <= 228)
        assertEquals("whole letters", name, String(name.toByteArray(Charsets.UTF_8), Charsets.UTF_8))
        assertTrue(name.startsWith("电影") && "😀" in name && "长".repeat(40) in name && "长".repeat(41) !in name)
        assertTrue("00-12-34.567--00-13-00.000" in name && " recording 180 " in name && name.endsWith(" left"))
        assertTrue(ruled(rule(listOf("text", "name"), text = "😀".repeat(40))).toByteArray(Charsets.UTF_8).size <= 228)
    }

    @Test fun theSettingsPageIsToldWhatWouldBeSaved() {
        fun request() = JSONObject().put("source_name", "Film_180_LR.mp4").put("title", "Film").put("mode", mode(1, true)).put("start_us", 754_567_000L)
            .put("end_us", 780_000_000L).put("name_rule", rule(listOf("name", "layout", "time")))
        val both = JSONObject().put("screenshot", request()).put("recording", request())
        val told = JSONObject(CaptureName.examples(both.toString(), now))
        assertEquals("Film_180_LR_180_LR_00-12-34.567.jpg", told.getString("screenshot"))
        assertEquals("Film_180_LR_180_LR_00-12-34.567--00-13-00.000.mkv", told.getString("recording"))
        assertEquals("Film", told.getJSONObject("parts").getString("title")); assertEquals("180_LR", told.getJSONObject("parts").getString("layout"))
        both.getJSONObject("screenshot").put("view", JSONObject().put("eye", 1))
        assertEquals("Film_180_180_00-12-34.567_right.jpg", JSONObject(CaptureName.examples(both.toString(), now)).getString("screenshot"))
        assertEquals("{}", CaptureName.examples("{}")); assertEquals("{}", CaptureName.examples("nonsense"))
    }

    @Test fun aLoopIsKnownAgainByWhatWasAskedFor() {
        val file = Files.createTempDirectory("saved-clips").resolve("saved_clips.json").toFile()
        val titled = CaptureRule.parse(rule(listOf("title")))!!
        val key = SavedClips.key("Film.mp4", "Film", 1, 2, "", titled)
        assertNull(SavedClips(file).find(key))
        SavedClips(file).add(key, "content://a/1"); assertEquals("content://a/1", SavedClips(file).find(key))
        SavedClips(file).add(key, "content://a/2"); assertEquals("exported anew after the file was gone", "content://a/2", SavedClips(file).find(key))
        assertEquals("the text does not matter where it is not used", titled.key, CaptureRule.parse(rule(listOf("title"), text = "x"))!!.key)
        val others = listOf(SavedClips.key("Other.mp4", "Film", 1, 2, "", titled), SavedClips.key("Film.mp4", "Film", 1, 3, "", titled),
            SavedClips.key("Film.mp4", "Film", 1, 2, "_left", titled), SavedClips.key("Film.mp4", "Film", 1, 2, "", CaptureRule.parse(rule(listOf("title"), "-"))!!))
        assertEquals(4, (others.toSet() - key).size)
        assertTrue(others.all { SavedClips(file).find(it) == null })
        for (i in 1..SavedClips.MOST) SavedClips(file).add("k$i", "content://b/$i")
        assertNull("only the latest are kept", SavedClips(file).find(key)); assertEquals("content://b/1", SavedClips(file).find("k1"))
        assertFalse("no film is named in it", "Film" in file.readText())
        file.writeText("broken"); assertNull(SavedClips(file).find("k1")); SavedClips(file).add("k1", "content://c"); assertEquals("content://c", SavedClips(file).find("k1"))
        file.parentFile!!.deleteRecursively()
    }

    @Test fun theLongestNameStillHasItsTimeAndFits() {
        val name = CaptureName.base("recording", "😀".repeat(200) + ".mp4", view(1), 754_567_000, 780_000_000, now) + "_12.mkv"
        assertTrue(name.endsWith("_00-12-34.567--00-13-00.000_right_12.mkv"))
        assertTrue(name.toByteArray(Charsets.UTF_8).size <= 240)
        assertEquals(name, String(name.toByteArray(Charsets.UTF_8), Charsets.UTF_8))
    }
}
