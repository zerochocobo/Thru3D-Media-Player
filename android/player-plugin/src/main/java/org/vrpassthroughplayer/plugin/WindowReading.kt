package org.vrpassthroughplayer.plugin

import org.json.JSONObject

/** Reads the window's book aloud, sentence after sentence, and turns the page as the voice reaches it: what
 *  book_narration.gd does in the immersive app, by the same rules. One thread; [tick] about ten times a second. */
internal class WindowReading(private val book: Book, private val voice: Voice, private val now: () -> Long) {
    /** The open book as it is laid out now. */
    interface Book {
        val count: Int
        /** Only the chapters around the open one are laid out yet. */
        val partial: Boolean
        /** BookPages.text, and a name for it that no other page has. */
        fun text(page: Int): String
        fun key(page: Int): String
        fun page(at: String): Int
        fun first(): Int
        fun shown(page: Int): Boolean
        fun open(page: Int)
        /** The voice began, stopped or reached another sentence. */
        fun heard(stopped: Stop?)
    }

    interface Voice {
        fun begin(): Boolean
        /** [region] 0 is the page being read, 1 the one after it. */
        fun page(region: Int, key: String, text: String)
        fun read(row: Int): Boolean
        /** To be synthesised while the sentence before it plays. */
        fun next(region: Int, row: Int)
        fun status(): Status
        fun stop()
    }

    /** [held]: another app has the sound for a moment. */
    data class Status(val speech: String, val finished: Long, val held: Boolean = false, val missing: Boolean = false)
    enum class Stop { END, PARTIAL, FAILED, MISSING }

    /** One sentence. [area] is its paragraph on the page, [over]: it was carried over from here to the next page. */
    private class Row(val id: Int, val at: String, val area: List<Float>, val over: Boolean)

    var on = false
        private set
    /** Something was heard since [start]; until then the voice is being loaded. */
    var sounding = false
        private set
    private var cursor = -1
    private var rows = emptyList<Row>()
    private var index = 0
    private var finished = 0L
    private var waiting = false
    private var held = false
    private var quietSince = 0L
    private var spokenAt = 0L
    private var attempts = 0
    private var skipped = 0

    private val row get() = rows.getOrNull(index)
    /** The sentence being read, or "". */
    val at get() = if (on) row?.at.orEmpty() else ""
    /** Its page, and where on that page it stands: left, top, right, bottom of 1200 by 1600. */
    val mark get() = row?.takeIf { on }?.let { (if (it.over) cursor + 1 else cursor) to it.area }

    /** From the sentence at [from], else from the top of the first open page. */
    fun start(from: String = "") {
        halt()
        if (book.count <= 0 || !voice.begin()) return book.heard(Stop.FAILED)
        on = true
        finished = voice.status().finished
        attempts = 0
        skipped = 0
        if (from.isEmpty()) take(book.first()) else find(from)
        show()
        speak()
    }
    private fun show() { mark?.first?.let { if (!book.shown(it)) book.open(it) } }

    fun stop(why: Stop? = null) {
        halt()
        book.heard(why)
    }
    private fun halt() {
        if (on) voice.stop()
        on = false
        sounding = false
        waiting = false
        held = false
    }

    private fun read(page: Int) = if (page !in 0 until book.count) emptyList() else runCatching {
        val blocks = JSONObject(book.text(page)).getJSONArray("blocks")
        (0 until blocks.length()).map(blocks::getJSONObject).filter { it.optBoolean("eligible") }.map { block ->
            val area = block.getJSONArray("hit_rect")
            Row(block.getInt("id"), block.getString("at"), (0..3).map { area.getDouble(it).toFloat() }, block.optBoolean("next"))
        }
    }.getOrDefault(emptyList())

    /** The end of a sentence that runs over the leaf is read with the page before it. */
    private fun find(at: String) {
        val page = book.page(at)
        take(if (read(page - 1).any { it.at == at }) page - 1 else page, at)
    }
    private fun take(page: Int, from: String = "") {
        cursor = page
        rows = read(page)
        index = if (from.isEmpty()) 0 else BookPlace.find(rows.map { it.at }, from)
        voice.page(0, book.key(page), book.text(page))
        if (page + 1 < book.count) voice.page(1, book.key(page + 1), book.text(page + 1))
    }

    private fun speak() {
        val row = row ?: return turn()
        if (!voice.read(row.id)) return stop(Stop.FAILED)
        waiting = true
        quietSince = 0
        spokenAt = now()
        // The leaf turns as the voice reaches the words carried over, not after the sentence has ended there.
        if (row.over && cursor + 1 < book.count && !book.shown(cursor + 1)) book.open(cursor + 1)
        if (index + 1 < rows.size) voice.next(0, rows[index + 1].id)
        else read(cursor + 1).firstOrNull()?.let { voice.next(1, it.id) }
        book.heard(null)
    }

    private fun turn() {
        val next = cursor + 1
        if (next >= book.count) return stop(if (book.partial) Stop.PARTIAL else Stop.END)
        if (!book.shown(next)) book.open(next)
        take(next)
        speak()
    }

    /** The reader turned the page by hand: reading goes on there. */
    fun follow() {
        if (on && !book.shown(cursor)) start()
    }

    /** The same words on other pages: more of the book is laid out, or the type has another size. The sentence is not interrupted. */
    fun renumbered() {
        val at = row?.at ?: return
        if (!on) return
        find(at)
        show()
        book.heard(null)
    }

    fun tick() {
        if (!on || book.count == 0) return // being laid out anew
        val status = voice.status()
        if (status.missing) return stop(Stop.MISSING)
        // A call or a system sound: the same sentence again when it is over.
        if (status.held) { held = true; return }
        if (held) { held = false; return speak() }
        if (waiting && status.speech == "speaking" && !sounding) { sounding = true; book.heard(null) }
        if (waiting && status.finished > finished) {
            finished = status.finished
            waiting = false
            attempts = 0
            skipped = 0
            index++
            return speak()
        }
        when {
            status.speech == "error" -> retry(status)
            waiting && status.speech == "preparing" && now() - spokenAt > STALL_MS -> retry(status)
            waiting && status.speech == "idle" -> if (quietSince == 0L) quietSince = now() else if (now() - quietSince > QUIET_MS) retry(status)
            else -> quietSince = 0
        }
    }

    /** One bad sentence must not end an hour of reading; several in a row mean that the voice itself fails. */
    private fun retry(status: Status) {
        finished = status.finished
        if (++attempts < ATTEMPTS) return speak()
        attempts = 0
        if (++skipped >= SKIPS) return stop(Stop.FAILED)
        index++
        speak()
    }

    private companion object {
        const val QUIET_MS = 2000L
        const val STALL_MS = 20_000L
        const val ATTEMPTS = 3
        const val SKIPS = 3
    }
}
