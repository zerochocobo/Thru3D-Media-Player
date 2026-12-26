package org.vrpassthroughplayer.plugin

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File

class WindowQueueTest {
    @get:Rule val folder = TemporaryFolder()
    private fun film(name: String) = WindowQueue.Film("smb://n/$name", name)
    private val more = JSONObject().put("source", "cloud")
    private fun queue(vararg names: String, more: JSONObject? = null) = WindowQueue(names.map(::film), more)
    private fun WindowQueue.next(name: String, mode: String) = after("smb://n/$name", mode).film?.name

    @Test fun whatFollowsIsTheSetting() {
        val list = queue("a", "b", "c")
        for (mode in listOf("single", "", "?")) assertNull(list.next("a", mode))
        assertEquals("a", list.next("a", "repeat_one"))
        assertEquals(listOf("b", "c", null), listOf("a", "b", "c").map { list.next(it, "sequence") })
        assertEquals(listOf("b", "c", "a"), listOf("a", "b", "c").map { list.next(it, "repeat_all") })
        assertEquals("a", queue("a").next("a", "repeat_all"))
    }

    @Test fun aFilmFromElsewhereEndsAlone() {
        for (mode in listOf("sequence", "repeat_all", "shuffle", "repeat_one")) assertNull(queue("a", "b").next("z", mode))
    }

    @Test fun shuffleShowsEveryFilmBeforeAnyTwice() {
        val names = arrayOf("a", "b", "c", "d", "e")
        val list = queue(*names)
        var at = "c"
        repeat(3) {
            val round = arrayListOf<String>()
            repeat(4) { at = list.next(at, "shuffle")!!; round.add(at) }
            assertEquals(4, round.toSet().size)
            val before = at
            at = list.next(at, "shuffle")!!
            assertNotEquals(before, at)
            repeat(3) { at = list.next(at, "shuffle")!! }
        }
        assertEquals("a", queue("a").next("a", "shuffle"))
    }

    @Test fun theNextPageComesBeforeTheEnd() {
        for (mode in listOf("sequence", "repeat_all")) {
            val list = queue("a", "b", more = more)
            assertEquals("b", list.next("a", mode))
            assertEquals(more, list.after("smb://n/b", mode).page)
            list.append(listOf(film("b"), film("c")), null)
            assertEquals("c", list.next("b", mode))
            assertEquals(if (mode == "sequence") null else "a", list.next("c", mode))
        }
        assertEquals(more, queue("a", more = more).after("smb://n/a", "shuffle").page)
        assertNull(queue("a", "b", more = more).after("smb://n/b", "single").page)
    }

    @Test fun readsWhatTheImmersiveAppLeft() {
        assertNull(WindowQueue.read(folder.root))
        val file = File(folder.root, WindowQueue.FILE)
        file.writeText("""{"films":[{"uri":"smb://n/a","name":"a","title":"A"},{"uri":"usb://1/x.mkv","name":"x"},{"uri":"smb://n/d.iso","name":"d.iso"},{"uri":"smb://n/b","name":"b"}],"more":null}""")
        val list = WindowQueue.read(folder.root)!!
        assertEquals(WindowQueue.Film("smb://n/b", "b"), list.after("smb://n/a", "sequence").film)
        assertNull(list.after("smb://n/b", "sequence").run { film ?: page })
        file.writeText("""{"films":[{"uri":"smb://n/a","name":"a"}],"more":{"source":"cloud","offset":100}}""")
        assertEquals(100, WindowQueue.read(folder.root)!!.after("smb://n/a", "sequence").page!!.getInt("offset"))
        file.writeText("{")
        assertNull(WindowQueue.read(folder.root))
    }
}
