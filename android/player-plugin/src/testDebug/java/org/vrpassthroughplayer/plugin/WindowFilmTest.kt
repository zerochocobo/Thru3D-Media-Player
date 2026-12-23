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

    @Test fun lateFilmKeepsItsPlaceButDoesNotOpen() {
        for (now in listOf(200_000L, 500L)) { // long after, and after a restart of the headset
            film.leave(folder.root, 1_000)
            val back = JSONObject(WindowFilm.take(folder.root, now))
            assertFalse(back.getBoolean("open"))
            assertEquals(61_250, back.getLong("position_ms"))
        }
    }
}
