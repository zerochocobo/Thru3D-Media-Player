package org.vrpassthroughplayer.plugin

import org.json.JSONArray
import org.json.JSONObject
import java.io.File

/** Places in a book, "chapter/block/character" as BookPages counts them: the same ones in every type size. */
internal object BookPlace {
    private fun parts(at: String) = at.split('/').map { it.toIntOrNull() ?: -1 }.takeIf { it.size == 3 && it.all { part -> part >= 0 } }
    fun valid(at: String) = parts(at) != null

    /** Whether [one] comes behind [other]. */
    fun behind(one: String, other: String): Boolean {
        val a = parts(one) ?: return false
        val b = parts(other) ?: return false
        val differs = (0..2).firstOrNull { a[it] != b[it] } ?: return false
        return a[differs] > b[differs]
    }

    /** The last of [places], which stand in reading order, that does not come behind [at]; the first when all do. */
    fun find(places: List<String>, at: String): Int {
        var low = 0
        var high = places.size - 1
        var found = 0
        while (low <= high) {
            val middle = (low + high) / 2
            if (behind(places[middle], at)) high = middle - 1 else { found = middle; low = middle + 1 }
        }
        return found
    }
}

/** The book that moves with a switch between the immersive app and the window, either way: book_reader.gd, carried() and resume(). */
internal data class WindowBook(
    val uri: String, val name: String,
    val at: String, // where the open page starts
    val look: String, // the type settings, for BookBridge
    val sizes: List<Int>, val size: Int, // the type sizes offered, in characters to a line, and the one chosen
    val single: Boolean = false, // one page at a time
    val light: Int = -1, // brightness and warmth, a colour over the pages
    val speech: Speech? = null, // null: this book cannot be read aloud
    val reading: Boolean = false,
    val readingAt: String = "", // the sentence being read
    val open: Boolean = true, // false when it was closed here: only its place is worth keeping
    val remember: Boolean = true, // false: the history may not know it
    val fonts: Map<String, String> = emptyMap(), // of a book from a list here, by its language, until that is [known]
    val voices: Map<String, String> = emptyMap(),
) {
    data class Speech(val voice: String, val language: String, val speeds: List<Double>, val speed: Int)

    /** For BookBridge: as it looked over there, in the size chosen here, from [at] on. */
    fun style(): String = JSONObject(look).put("columns", sizes[size]).put("at", at).toString()

    val font: String get() = JSONObject(look).optString("font")

    /** Laid out for the first time, a book from a list here has a language: it gets the font and the voice chosen for that
     *  one over there. [variant] and [declared] are the pages' own, [words] some of the text. */
    fun known(variant: String, declared: String, words: () -> String): WindowBook {
        if (fonts.isEmpty() && voices.isEmpty()) return this
        val spoken = if (voices.isEmpty()) "" else language(words()).ifEmpty { declared }.takeIf { it in voices } ?: voices.keys.first()
        return copy(look = JSONObject(look).put("font", fonts[variant].orEmpty()).toString(), fonts = emptyMap(), voices = emptyMap(),
            speech = speech?.copy(voice = voices[spoken].orEmpty(), language = spoken))
    }

    /** What the immersive app takes over again. */
    fun back(): JSONObject = JSONObject().put("uri", uri).put("name", name).put("at", at).put("size", size).put("open", open).put("remember", remember)
        .put("reading", reading && open).put("reading_at", readingAt).apply { speech?.let { put("speed", it.speed) } }

    companion object {
        /** What quest_hybrid.gd sends along with a switch; null without a book. */
        fun parse(text: String?): WindowBook? = runCatching { JSONObject(text.orEmpty()).getJSONObject("book") }.getOrNull()?.let(::read)

        /** One from a list here, looking and read as books are over there: "books" of the last switch, book_reader.gd, desk(). */
        fun listed(sent: String?, uri: String, name: String, at: String): WindowBook? {
            val desk = runCatching { JSONObject(sent.orEmpty()).getJSONObject("books") }.getOrNull() ?: JSONObject(PLAIN)
            val history = desk.optString("history")
            return read(desk.put("uri", uri).put("name", name).put("at", at).put("remember", history == "all" || history == "local" && uri.startsWith("file://")))
        }

        /** Where reading [uri] stopped, as the immersive app left it beside the switch. */
        fun place(directory: File, uri: String): String = runCatching { JSONObject(File(directory, PLACES).readText()).optString(uri) }.getOrDefault("")

        /** Kana make Japanese; Han characters without them Chinese; otherwise English: book_narration.gd, detect(). */
        fun language(text: String): String {
            val sample = text.take(600)
            if (sample.count { it in '\u3040'..'\u30FF' } > 3) return "ja"
            val latin = sample.count { it in 'A'..'Z' || it in 'a'..'z' }
            return if (sample.count { it in '\u4E00'..'\u9FFF' } * 3 > latin) "zh" else if (latin > 0) "en" else ""
        }

        private const val PLACES = "window_books.json"
        private const val PLAIN = """{"look":{"paper":"#E9E2D0","ink":"#1D1B18","faint":"#8A8375"},"sizes":[14,16,18,20,22,25,28,32],"size":3}"""

        private fun texts(from: JSONObject?) = from?.let { row -> row.keys().asSequence().associateWith(row::getString) }.orEmpty()
        private fun read(book: JSONObject): WindowBook? = runCatching {
            val sizes = book.getJSONArray("sizes").let { rows -> (0 until rows.length()).map(rows::getInt) }
            require(sizes.isNotEmpty())
            WindowBook(book.getString("uri").also { require(it.isNotEmpty()) }, book.getString("name"), book.optString("at").takeIf(BookPlace::valid) ?: "0/0/0",
                book.getJSONObject("look").toString(), sizes, book.getInt("size").coerceIn(sizes.indices), book.optBoolean("single"),
                book.optString("light").takeIf { it.length == 6 }?.toIntOrNull(16)?.or(0xFF000000.toInt()) ?: -1,
                book.optJSONObject("speech")?.let { speech ->
                    val speeds = speech.getJSONArray("speeds").let { rows -> (0 until rows.length()).map(rows::getDouble) }
                    Speech(speech.optString("voice"), speech.optString("language"), speeds, speech.getInt("speed").coerceIn(speeds.indices))
                }, book.optBoolean("reading"), book.optString("reading_at").takeIf(BookPlace::valid).orEmpty(), remember = book.optBoolean("remember", true),
                fonts = texts(book.optJSONObject("fonts")), voices = texts(book.optJSONObject("speech")?.optJSONObject("voices")))
        }.getOrNull()
    }
}

/** A book file in a list, by the address both apps know it by. The rest only of one in shared storage; [modified] in seconds. */
internal data class WindowBookFile(val uri: String, val name: String, val path: String = "", val size: Long = 0, val modified: Long = 0) {
    val folder get() = path.substringBeforeLast('/')
    val title get() = name.substringBeforeLast('.')
    /** Notes and logs, as programs leave them everywhere: only their own folder shows them. */
    val aside get() = name.endsWith(".txt", true) && (size < 8 * 1024 || notes.containsMatchIn(name))

    private companion object { val notes = Regex("(^|[^a-z])(readme|licen[cs]e|changelog|crash|log)([^a-z]|$)", RegexOption.IGNORE_CASE) }
}

/** What goes back to the immersive app: the film and the book this window had last, either may be missing, and where
 *  the [books] read here before that one stopped. [eyes]: the eye chosen here to move in 2D to 3D, for the whole app. */
internal data class WindowLeft(val film: WindowFilm? = null, val book: JSONObject? = null, val books: JSONArray = JSONArray(), val eyes: Int? = null) {
    val empty get() = film == null && book == null && books.length() == 0 && eyes == null
    fun json(): String = JSONObject(film?.json() ?: "{}").apply { book?.let { put("book", it) }; if (books.length() > 0) put("books", books); eyes?.let { put("depth_eyes", it) } }.toString()

    /** Read once. The immersive app may still have to start before it can read this. */
    fun leave(directory: File, now: Long) {
        val part = File(directory, "$FILE.tmp")
        part.writeText(JSONObject(json()).put("at", now).toString())
        part.renameTo(File(directory, FILE))
    }

    companion object {
        private const val FILE = "window_film.json"
        private const val FRESH_MS = 120_000L

        /** Empty without anything. A switch that never arrived must not start a film or a voice much later. */
        fun take(directory: File, now: Long): String {
            val file = File(directory, FILE)
            if (!file.isFile) return ""
            val text = runCatching { file.readText() }.getOrDefault("")
            file.delete()
            val left = runCatching { JSONObject(text) }.getOrNull() ?: return ""
            val film = WindowFilm.parse(text)
            val fresh = now - left.optLong("at") in 0..FRESH_MS
            val book = left.optJSONObject("book")
            if (!fresh) book?.put("open", false)?.put("reading", false)
            return WindowLeft(film?.copy(open = film.open && fresh), book, left.optJSONArray("books") ?: JSONArray(),
                left.optInt("depth_eyes", -1).takeIf { it in 0..2 }).let { if (it.empty) "" else it.json() }
        }
    }
}
