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

    @Test fun nothingToCarryIsNoFilm() {
        for (text in listOf(null, "", "{}", "[]", """{"uri":"smb://nas/a.mkv","name":"a"}""")) assertNull(WindowFilm.parse(text))
    }

    @Test fun returningFilmIsReadOnce() {
        film.leave(folder.root, 1_000)
        val back = JSONObject(WindowFilm.take(folder.root, 17_000))
        assertEquals(film.uri, back.getString("uri"))
        assertEquals(61_250, back.getLong("position_ms"))
        assertTrue(back.getBoolean("playing") && back.getBoolean("open"))
        assertEquals("", WindowFilm.take(folder.root, 17_000))
        assertEquals(0, folder.root.list()!!.size)
    }

    @Test fun conversionMovesOnlyWhenChosen() {
        val sent = """{"uri":"file:///sdcard/a.mkv","name":"a.mkv","depth":true}"""
        assertEquals(true, WindowFilm.parse(sent)!!.depth)
        assertNull(film.depth)
        assertFalse(JSONObject(film.json()).has("depth"))
        for (on in listOf(true, false)) assertEquals(on, JSONObject(film.copy(depth = on).json()).getBoolean("depth"))
    }

    @Test fun conversionSettings() {
        val sent = """{"depth_view":{"strength":1.5,"convergence":0.32,"foreground":-0.2,"stretch":false,"steady":false,"fade":true,"motion":1,"cpu":false}}"""
        assertEquals(WindowDepthView(1.5f, .32f, -.2f, false, false, true, 1, false), WindowDepthView.parse(sent))
        for (text in listOf(null, "", "{}", """{"depth_view":{"strength":1}}""")) assertNull(WindowDepthView.parse(text))
        assertEquals(2.5f, WindowDepthView.parse(sent.replace("1.5", "99"))!!.strength, 0f)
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
            film.leave(folder.root, 1_000)
            val back = JSONObject(WindowFilm.take(folder.root, now))
            assertFalse(back.getBoolean("open"))
            assertEquals(61_250, back.getLong("position_ms"))
        }
    }
}
