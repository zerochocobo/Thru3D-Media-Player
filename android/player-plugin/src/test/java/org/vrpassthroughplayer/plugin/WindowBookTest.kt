package org.vrpassthroughplayer.plugin

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class WindowBookTest {
    @get:Rule val folder = TemporaryFolder()
    // As book_reader.gd, carried() writes it: Godot's numbers may arrive as 3.0.
    private val sent = """{"subtitle_rule":{},"book":{"uri":"smb://nas/书 #1.epub","name":"书 #1.epub","at":"4/12/30","look":{"paper":"#E9E2D0","ink":"#1D1B18","spacing":1.75},
        "sizes":[14.0,16.0,18.0],"size":1.0,"single":true,"light":"e6dccc","speech":{"voice":"Xiaoyu","language":"zh","speeds":[0.8,1.0,1.5],"speed":2.0},"reading":true,"reading_at":"4/13/0"}}"""
    private val book = WindowBook.parse(sent)!!

    @Test fun placesAreInReadingOrder() {
        val places = listOf("0/0/0", "0/9/0", "0/10/5", "1/0/0", "2/0/40")
        assertEquals(listOf(0, 0, 1, 2, 2, 3, 4), listOf("0/0/0", "0/8/99", "0/9/99", "0/10/5", "0/11/0", "1/5/0", "9/0/0").map { BookPlace.find(places, it) })
        assertTrue(BookPlace.behind("0/10/0", "0/9/0"))
        for (at in listOf("", "1/2", "a/b/c", "1/-2/3", "1/2/3/4")) assertFalse(at, BookPlace.valid(at))
        assertEquals(0, BookPlace.find(emptyList(), "1/0/0"))
    }

    @Test fun theOpenBookReachesTheWindow() {
        assertEquals("smb://nas/书 #1.epub", book.uri)
        assertEquals(listOf(14, 16, 18) to 1, book.sizes to book.size)
        assertEquals(0xFFE6DCCC.toInt(), book.light)
        assertEquals(WindowBook.Speech("Xiaoyu", "zh", listOf(.8, 1.0, 1.5), 2), book.speech)
        assertTrue(book.single && book.reading && book.open && book.remember)
        val style = JSONObject(book.copy(size = 2).style())
        assertEquals("18 4/12/30 #1D1B18", "${style.getInt("columns")} ${style.getString("at")} ${style.getString("ink")}")
        // It is no film, whatever its name.
        assertNull(WindowFilm.parse(sent))
    }

    @Test fun nothingToReadIsNoBook() {
        for (text in listOf(null, "", "{}", """{"book":{}}""", """{"book":{"uri":"","name":"a","look":{},"sizes":[1],"size":0}}""", """{"book":{"uri":"file:///a.txt","name":"a","look":{},"sizes":[],"size":0}}""")) assertNull(WindowBook.parse(text))
        val plain = WindowBook.parse("""{"book":{"uri":"file:///a.txt","name":"a","look":{},"sizes":[20],"size":7,"at":"?","reading_at":"x","light":"?","remember":false}}""")!!
        assertEquals(WindowBook("file:///a.txt", "a", "0/0/0", "{}", listOf(20), 0, remember = false), plain)
    }

    @Test fun itsPlaceGoesBack() {
        WindowLeft(null, book.copy(at = "5/0/0", size = 2, readingAt = "5/1/7").back()).leave(folder.root, 1_000)
        val back = JSONObject(WindowLeft.take(folder.root, 5_000))
        assertFalse(back.has("uri"))
        val read = back.getJSONObject("book")
        assertEquals("5/0/0 2 2 5/1/7", "${read.getString("at")} ${read.getInt("size")} ${read.getInt("speed")} ${read.getString("reading_at")}")
        assertTrue(read.getBoolean("open") && read.getBoolean("reading") && read.getBoolean("remember"))
        assertEquals("", WindowLeft.take(folder.root, 5_000))
        // Closed there: nothing is read aloud here either.
        assertFalse(book.copy(open = false).back().getBoolean("reading"))
    }

    @Test fun aBookAndAFilmGoBackTogether() {
        val film = WindowFilm("file:///sdcard/a.mkv", "a.mkv", 5_000, 90_000, playing = true)
        WindowLeft(film, book.copy(open = false).back()).leave(folder.root, 1_000)
        val back = JSONObject(WindowLeft.take(folder.root, 2_000))
        assertEquals(film.uri to 5_000L, back.getString("uri") to back.getLong("position_ms"))
        assertEquals("4/12/30", back.getJSONObject("book").getString("at"))
    }

    // As book_reader.gd, desk() writes it with every switch.
    private val desk = """{"books":{"look":{"paper":"#23211E","ink":"#B9B2A4"},"fonts":{"zh":"/f/song.ttf"},"sizes":[14.0,16.0],"size":1.0,"single":false,"light":"ffffff",
        "speech":{"voices":{"zh":"Xiaoyu","en":"Emma","ja":"Aoi"},"speeds":[0.8,1.0],"speed":1.0},"history":"HISTORY"}}"""

    @Test fun aBookFromTheListLooksAsOverThere() {
        val listed = WindowBook.listed(desk.replace("HISTORY", "all"), "smb://n/a.txt", "a.txt", "2/0/0")!!
        assertEquals("smb://n/a.txt a.txt 2/0/0 1 true", "${listed.uri} ${listed.name} ${listed.at} ${listed.size} ${listed.remember}")
        assertEquals("", listed.font)
        // Its pages say which language it is in.
        val chinese = listed.known("zh", "zh") { "夜里下起了雨，他没有带伞。" }
        assertEquals("/f/song.ttf Xiaoyu zh", "${chinese.font} ${chinese.speech!!.voice} ${chinese.speech!!.language}")
        val english = listed.known("en", "en") { "It rained that night." }
        assertEquals(" Emma en", "${english.font} ${english.speech!!.voice} ${english.speech!!.language}")
        assertEquals("Emma", listed.known("", "en") { "" }.speech!!.voice)
        // Known already, or handed over open: it keeps what it has.
        assertEquals(chinese, chinese.known("ja", "ja") { "English" })
        assertEquals(book, book.known("en", "en") { "English" })
        assertEquals("2/0/0", chinese.back().getString("at"))
    }

    @Test fun placesAreKeptAsTheHistoryAllows() {
        fun kept(history: String, uri: String) = WindowBook.listed(desk.replace("HISTORY", history), uri, "a", "")!!.remember
        assertEquals(listOf(true, true, false, false), listOf(kept("all", "smb://n/a"), kept("local", "file:///a"), kept("local", "smb://n/a"), kept("none", "file:///a")))
        // Opened by itself, before any switch: it can be read all the same, without a voice.
        val plain = WindowBook.listed(null, "file:///a.txt", "a.txt", "")!!
        assertEquals("0/0/0 20 false", "${plain.at} ${plain.sizes[plain.size]} ${plain.remember}")
        assertNull(plain.speech)
        folder.newFile("window_books.json").writeText("""{"file:///sdcard/%E4%B9%A6.txt":"3/1/0"}""")
        assertEquals("3/1/0", WindowBook.place(folder.root, "file:///sdcard/%E4%B9%A6.txt"))
        assertEquals("", WindowBook.place(folder.root, "file:///other"))
    }

    @Test fun languagesAreToldApartAsOverThere() {
        assertEquals(listOf("zh", "ja", "en", "zh", ""), listOf("他没有带伞。", "雨が降っていた。", "It rained.", "他说 OK，然后走了出去", "12…").map(WindowBook::language))
    }

    @Test fun notesAndLogsStayAside() {
        fun aside(name: String, size: Long = 100_000) = WindowBookFile("file:///$name", name, "/$name", size).aside
        assertEquals(listOf(false, false, true, true, true, true), listOf(aside("雾岛来信.txt"), aside("a.epub", 900), aside("便条.txt", 900), aside("README.txt"), aside("thru3d-log-1231.txt"), aside("app_crash.txt")))
        assertFalse(aside("The Logan Diaries.txt") || aside("Catalogue.txt") || aside("readme.epub"))
    }

    @Test fun theBooksReadBeforeGoBackToo() {
        val books = org.json.JSONArray("[{\"uri\":\"file:///b.txt\",\"name\":\"b.txt\",\"at\":\"1/0/0\"}]")
        WindowLeft(null, null, books).leave(folder.root, 1_000)
        assertEquals("1/0/0", JSONObject(WindowLeft.take(folder.root, 500_000)).getJSONArray("books").getJSONObject(0).getString("at"))
        assertTrue(WindowLeft().empty)
        // The eye chosen for 2D to 3D belongs to the whole app: it goes back alone, too, and however late.
        WindowLeft(eyes = 1).leave(folder.root, 1_000)
        assertEquals(1, JSONObject(WindowLeft.take(folder.root, 500_000)).getInt("depth_eyes"))
        assertFalse(JSONObject(WindowLeft(null, null, books).json()).has("depth_eyes"))
    }

    @Test fun lateBookKeepsItsPlaceButDoesNotOpen() {
        WindowLeft(null, book.back()).leave(folder.root, 1_000)
        val read = JSONObject(WindowLeft.take(folder.root, 400_000)).getJSONObject("book")
        assertFalse(read.getBoolean("open") || read.getBoolean("reading"))
        assertEquals("4/12/30", read.getString("at"))
    }
}
