package org.vrpassthroughplayer.plugin

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class WindowFilmTest {
    @get:Rule val folder = TemporaryFolder()
    private val film = WindowFilm("file:///sdcard/Movies/%E7%89%87%20%231.mkv", "片 #1.mkv", 61_250, 90_000, playing = true)

    @Test fun immersiveFilmReachesTheWindow() {
        val sent = """{"uri":"file:///sdcard/a.mkv","name":"a.mkv","position_ms":1500,"playing":true,"layout":2,"half":true,"audio":3,"remember":false}"""
        assertEquals(WindowFilm("file:///sdcard/a.mkv", "a.mkv", 1500, 0, true, WindowLayout.TOP_BOTTOM, true, 3, false), WindowFilm.parse(sent))
    }

    @Test fun rightEyeFirstKeepsItsPacking() {
        val film = WindowFilm.parse("""{"uri":"file:///sdcard/a.mkv","name":"a.mkv","layout":0,"packed":1}""")!!
        assertEquals(WindowLayout.FLAT to WindowLayout.SIDE_BY_SIDE, film.layout to film.packed)
    }

    @Test fun aDecodersPairIsNamedAsOne() {
        val plain = WindowFilm.parse("""{"uri":"file:///sdcard/a.mkv","name":"a.mkv","layout":1}""")!!
        assertFalse(plain.paired || plain.swapped)
        assertNull(plain.sequential)
        val sent = WindowFilm.parse("""{"uri":"file:///sdcard/a.mkv","name":"a.mkv","layout":1,"paired":true,"sequential":true,"swapped":true}""")!!
        assertTrue(sent.paired && sent.sequential == true && sent.swapped)
        assertEquals(false, WindowFilm.parse("""{"uri":"file:///sdcard/a.mkv","name":"a","sequential":false}""")!!.sequential)
    }

    @Test fun nothingToCarryIsNoFilm() {
        for (text in listOf(null, "", "{}", "[]", """{"uri":"usb://1/a.mkv","name":"a"}""", """{"uri":"cloud://hidden115-1/a.mkv","name":"a"}""", """{"uri":"https://a/b.mkv","name":"a"}""")) assertNull(WindowFilm.parse(text))
    }

    @Test fun networkFilmsMoveToo() {
        for (uri in listOf("smb://nas/片 #1.mkv", "cloud://id/%E7%89%87.mkv", "medialib://nas/scene/7?source=1", "http://192.168.1.2:8200/MediaItems/1.mp4")) {
            val moved = WindowFilm.parse(JSONObject().put("uri", uri).put("name", "a").toString())!!
            assertEquals(uri, moved.uri)
            WindowLeft(moved).leave(folder.root, 1_000)
            assertEquals(uri, JSONObject(WindowLeft.take(folder.root, 2_000)).getString("uri"))
        }
    }

    @Test fun strengthMovesOnlyWhenChosen() {
        assertFalse(JSONObject(film.json()).has("depth_strength"))
        assertEquals(1.2f, WindowFilm.parse(film.copy(strength = 1.2f).json())!!.strength!!, .001f)
    }

    @Test fun theFilmsBeforeItComeAlong() {
        assertFalse(JSONObject(film.json()).has("passed"))
        WindowLeft(film.copy(passed = listOf(WindowFilm.Passed("smb://n/a.mkv", 5_000, 60_000)))).leave(folder.root, 1_000)
        assertEquals("smb://n/a.mkv|5000|60000", JSONObject(WindowLeft.take(folder.root, 2_000)).getJSONArray("passed").getJSONObject(0)
            .run { getString("uri") + "|" + getLong("position_ms") + "|" + getLong("duration_ms") })
    }

    @Test fun returningFilmIsReadOnce() {
        WindowLeft(film).leave(folder.root, 1_000)
        val back = JSONObject(WindowLeft.take(folder.root, 17_000))
        assertEquals(film.uri, back.getString("uri"))
        assertEquals(61_250, back.getLong("position_ms"))
        assertTrue(back.getBoolean("playing") && back.getBoolean("open"))
        assertEquals("", WindowLeft.take(folder.root, 17_000))
        assertEquals(0, folder.root.list()!!.size)
    }

    @Test fun conversionMovesOnlyWhenChosen() {
        val sent = """{"uri":"file:///sdcard/a.mkv","name":"a.mkv","depth":true}"""
        assertEquals(true, WindowFilm.parse(sent)!!.depth)
        assertNull(film.depth)
        assertFalse(JSONObject(film.json()).has("depth"))
        for (on in listOf(true, false)) assertEquals(on, JSONObject(film.copy(depth = on).json()).getBoolean("depth"))
    }

    @Test fun soundSettings() {
        assertEquals(WindowSound(false, 3), WindowSound.parse("""{"sound":{"around":false,"ears":3}}"""))
        assertEquals(WindowSound(true, 0), WindowSound.parse("""{"sound":{"around":true,"ears":-1}}"""))
        // An app that was updated has sent none yet: as a fresh one, from around.
        for (text in listOf(null, "", "{}", """{"sound":true}""", """{"sound":{"ears":1}}""")) assertNull(WindowSound.parse(text))
        assertTrue(WindowSound().around)
    }

    @Test fun aFilmsOwnSoundComesAlong() {
        fun sent(field: String) = WindowFilm.parse("""{"uri":"file:///sdcard/a.mkv","name":"a.mkv"$field}""")!!.around
        assertEquals(listOf(null, true, false), listOf(sent(""), sent(""","around":true"""), sent(""","around":false""")))
    }

    @Test fun conversionSettings() {
        val sent = """{"depth_view":{"strength":1.5,"convergence":0.32,"foreground":-0.2,"stretch":false,"steady":false,"fade":true,"motion":1,"cpu":false}}"""
        assertEquals(WindowDepthView(1.5f, .32f, -.2f, false, false, true, 1, false), WindowDepthView.parse(sent))
        assertEquals(false, WindowDepthView.parse(sent.replace("\"cpu\":false", "\"cpu\":false,\"own\":false"))!!.own)
        for (text in listOf(null, "", "{}", """{"depth_view":{"strength":1}}""")) assertNull(WindowDepthView.parse(text))
        assertEquals(3f, WindowDepthView.parse(sent.replace("1.5", "99"))!!.strength, 0f)
        // Which eye moves (depth_eyes.gd): both where an older app says nothing.
        for ((given, eyes) in listOf(0 to 0, 1 to 1, 2 to 2, 9 to 2))
            assertEquals(eyes, WindowDepthView.parse(sent.replace("\"cpu\":false", "\"cpu\":false,\"eyes\":$given"))!!.eyes)
        assertEquals(0, WindowDepthView.parse(sent)!!.eyes)
    }

    @Test fun convertedEyeKeepsTheFilmsShape() {
        assertEquals(1920 to 1080, WindowDepthView.eye(3840, 2160))
        assertEquals(1280 to 720, WindowDepthView.eye(1280, 720))
        assertEquals(1920 to 804, WindowDepthView.eye(3840, 1608))
        assertEquals(1080 to 1920, WindowDepthView.eye(2160, 3840))
        assertEquals(854 to 480, WindowDepthView.eye(853, 480))
    }

    @Test fun lateFilmKeepsItsPlaceButDoesNotOpen() {
        for (now in listOf(200_000L, 500L)) { // long after, and after a restart of the headset
            WindowLeft(film).leave(folder.root, 1_000)
            val back = JSONObject(WindowLeft.take(folder.root, now))
            assertFalse(back.getBoolean("open"))
            assertEquals(61_250, back.getLong("position_ms"))
        }
    }
}
