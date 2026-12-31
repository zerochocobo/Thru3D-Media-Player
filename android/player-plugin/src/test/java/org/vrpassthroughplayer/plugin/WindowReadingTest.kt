package org.vrpassthroughplayer.plugin

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class WindowReadingTest {
    private var clock = 0L
    /** Rows are "at", with "+" behind it when the sentence is carried over to the next page. */
    private inner class Pages(var pages: List<List<String>>, override var partial: Boolean = false) : WindowReading.Book {
        var open = 0
        var generation = 0
        val stops = ArrayList<WindowReading.Stop?>()
        val turned = ArrayList<Int>()
        override val count get() = pages.size
        override fun text(page: Int) = JSONObject().put("blocks", JSONArray(pages[page].mapIndexed { id, row -> JSONObject().put("id", id).put("at", row.trimEnd('+', '-')).put("text", row)
            .put("eligible", !row.endsWith("-")).put("hit_rect", JSONArray(listOf(1, 2, 3, 4))).apply { if (row.endsWith("+")) put("next", true) } })).toString()
        override fun key(page: Int) = "$generation:$page"
        override fun page(at: String) = BookPlace.find(pages.map { rows -> rows.first().trimEnd('+', '-') }, at)
        override fun first() = open
        override fun shown(page: Int) = page == open
        override fun open(page: Int) { open = page; turned.add(page) }
        override fun heard(stopped: WindowReading.Stop?) { if (stopped != null) stops.add(stopped) }
    }
    private class Voice : WindowReading.Voice {
        var status = WindowReading.Status("idle", 7)
        var willing = true
        val said = ArrayList<String>()
        val next = ArrayList<String>()
        val given = HashMap<Int, String>()
        var stopped = 0
        override fun begin() = willing
        override fun page(region: Int, key: String, text: String) { given[region] = key }
        override fun read(row: Int): Boolean { said.add("${given[0]}/$row"); status = status.copy(speech = "speaking"); return willing }
        override fun next(region: Int, row: Int) { next.add("${given[region]}/$row") }
        override fun status() = status
        override fun stop() { stopped++ }
        fun finish() { status = WindowReading.Status("idle", status.finished + 1) }
    }
    private val voice = Voice()
    private fun reading(book: Pages) = WindowReading(book, voice) { clock }

    @Test fun oneSentenceAfterAnotherAndOverThePage() {
        val book = Pages(listOf(listOf("0/0/0", "0/1/0-", "0/2/0"), listOf("0/3/0")))
        val reading = reading(book)
        reading.start()
        assertFalse(reading.sounding)
        reading.tick()
        assertTrue(reading.sounding)
        voice.finish(); reading.tick()
        assertEquals("0/2/0", reading.at) // symbols alone are passed over
        voice.finish(); reading.tick()
        assertEquals(listOf("0:0/0", "0:0/2", "0:1/0") to listOf("0:0/2", "0:1/0"), voice.said to voice.next)
        assertEquals(listOf(1), book.turned)
        voice.finish(); reading.tick()
        assertEquals(listOf(WindowReading.Stop.END), book.stops)
        assertFalse(reading.on)
        assertEquals("" to null, reading.at to reading.mark)
    }

    @Test fun theLeafTurnsWithTheSentenceThatRunsOverIt() {
        val book = Pages(listOf(listOf("0/0/0", "0/1/9+"), listOf("0/1/9", "0/2/0")).let { listOf(it[0], listOf("0/2/0")) })
        val reading = reading(book)
        reading.start()
        voice.finish(); reading.tick()
        assertEquals(listOf(1), book.turned)
        assertEquals(1, reading.mark!!.first)
        // Turning on or back by hand while the voice is on the page that is open changes nothing.
        voice.finish(); reading.tick()
        assertEquals(listOf(1), book.turned)
        assertEquals("0/2/0", reading.at)
    }

    @Test fun startsAtASentenceAlsoOneCarriedOver() {
        val book = Pages(listOf(listOf("0/0/0", "0/1/0", "0/1/40+"), listOf("0/1/80", "0/5/0")))
        val reading = reading(book)
        reading.start("0/1/0")
        assertEquals("0:0/1", voice.said.last())
        book.open = 1
        reading.start("0/1/40")
        assertEquals("0:0/2" to 1, voice.said.last() to book.open)
        // In another type size a sentence may begin elsewhere: the one that holds the place.
        reading.start("0/2/3")
        assertEquals("0/1/80", reading.at)
    }

    @Test fun moreOfTheBookDoesNotInterruptTheSentence() {
        val book = Pages(listOf(listOf("3/0/0", "3/1/0")), partial = true)
        val reading = reading(book)
        reading.start("3/1/0")
        book.pages = emptyList() // while the type changes
        voice.finish(); reading.tick()
        assertTrue(reading.on)
        book.pages = listOf(listOf("0/0/0"), listOf("3/0/0"), listOf("3/1/0", "3/2/0")); book.generation = 1; book.partial = false
        reading.renumbered()
        assertEquals(1, voice.said.size)
        assertEquals(2 to 2, reading.mark!!.first to book.open)
        reading.tick()
        assertEquals("1:2/1", voice.said.last())
    }

    @Test fun followsTheReader() {
        val book = Pages(listOf(listOf("0/0/0", "0/1/0"), listOf("0/2/0"), listOf("0/3/0")))
        val reading = reading(book)
        reading.start()
        reading.follow()
        assertEquals(1, voice.said.size)
        book.open = 2
        reading.follow()
        assertEquals("0/3/0", reading.at)
        reading.stop()
        book.open = 0
        reading.follow()
        assertFalse(reading.on)
    }

    @Test fun oneBadSentenceIsPassedOverSeveralEndTheReading() {
        val book = Pages(listOf(List(9) { "0/$it/0" }))
        val reading = reading(book)
        reading.start()
        repeat(3) { voice.status = voice.status.copy(speech = "error"); reading.tick() }
        assertEquals("0/1/0", reading.at)
        voice.finish(); reading.tick()
        repeat(9) { voice.status = voice.status.copy(speech = "error"); reading.tick() }
        assertEquals(listOf(WindowReading.Stop.FAILED), book.stops)
    }

    @Test fun waitsForASilentVoiceButNotForEver() {
        val reading = reading(Pages(listOf(listOf("0/0/0", "0/1/0"))))
        clock = 1_000
        reading.start()
        voice.status = voice.status.copy(speech = "preparing")
        clock += 19_000; reading.tick()
        assertEquals(1, voice.said.size)
        clock += 2_000; reading.tick()
        assertEquals(2, voice.said.size)
        voice.status = voice.status.copy(speech = "idle")
        reading.tick(); clock += 1_900; reading.tick()
        assertEquals(2, voice.said.size)
        clock += 200; reading.tick()
        assertEquals(3, voice.said.size)
    }

    @Test fun anotherAppsSoundOnlyPausesIt() {
        val reading = reading(Pages(listOf(listOf("0/0/0"))))
        reading.start()
        voice.status = WindowReading.Status("idle", 7, held = true)
        repeat(5) { clock += 60_000; reading.tick() }
        assertTrue(reading.on)
        voice.status = WindowReading.Status("idle", 7)
        reading.tick()
        assertEquals(listOf("0:0/0", "0:0/0"), voice.said)
    }

    @Test fun saysWhyNothingIsHeard() {
        val book = Pages(listOf(listOf("0/0/0")), partial = true)
        val reading = reading(book)
        voice.willing = false
        reading.start()
        voice.willing = true
        reading.start()
        voice.status = voice.status.copy(missing = true)
        reading.tick()
        voice.status = WindowReading.Status("idle", 7)
        reading.start(); voice.finish(); reading.tick()
        assertEquals(listOf(WindowReading.Stop.FAILED, WindowReading.Stop.MISSING, WindowReading.Stop.PARTIAL), book.stops)
        assertNull(reading.mark)
    }
}
