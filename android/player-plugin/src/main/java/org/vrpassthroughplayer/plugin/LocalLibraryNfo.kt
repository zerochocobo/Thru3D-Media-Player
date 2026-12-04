package org.vrpassthroughplayer.plugin

/** Kodi / Jellyfin / Emby style NFO, read without an XML library: no DOCTYPE, no external
 *  entities, bounded size and depth. Unknown tags are skipped; a broken file yields null. */
internal data class LocalNfo(
    val root: String,
    val title: String = "",
    val originalTitle: String = "",
    val sortTitle: String = "",
    val showTitle: String = "",
    val year: Int = 0,
    val premiered: String = "",
    val plot: String = "",
    val genres: List<String> = emptyList(),
    val studios: List<String> = emptyList(),
    val actors: List<Pair<String, String>> = emptyList(),
    val runtimeMinutes: Int = 0,
    val rating: Double = 0.0,
    val season: Int = -1,
    val episode: Int = -1,
    val episodeEnd: Int = -1,
    val posters: List<String> = emptyList(),
    val fanart: List<String> = emptyList(),
)

internal object LocalLibraryNfo {
    const val MAX_BYTES = 512 * 1024
    private const val MAX_DEPTH = 16
    private const val MAX_TEXT = 8000
    val roots = setOf("movie", "tvshow", "episodedetails", "season", "musicvideo")

    private class Element(val name: String, val attributes: Map<String, String>, val children: MutableList<Element> = mutableListOf()) {
        val text = StringBuilder()
        fun child(name: String) = children.firstOrNull { it.name == name }
        fun all(name: String) = children.filter { it.name == name }
        fun value(name: String) = child(name)?.text?.toString()?.trim().orEmpty()
    }

    fun parse(bytes: ByteArray): LocalNfo? {
        if (bytes.isEmpty() || bytes.size > MAX_BYTES) return null
        val text = decode(bytes) ?: return null
        val documents = elements(text) ?: return null
        // A file holding several <episodedetails> describes a multi-episode file: first one wins,
        // the last one's number closes the range.
        val root = documents.firstOrNull { it.name in roots } ?: return null
        val episodes = documents.filter { it.name == "episodedetails" }
        val year = root.value("year").take(4).toIntOrNull()
            ?: root.value("premiered").take(4).toIntOrNull() ?: root.value("aired").take(4).toIntOrNull() ?: 0
        val runtime = root.value("runtime").filter { it.isDigit() }.take(5).toIntOrNull() ?: 0
        val rating = root.value("rating").replace(',', '.').toDoubleOrNull()
            ?: root.child("ratings")?.children?.firstOrNull()?.value("value")?.replace(',', '.')?.toDoubleOrNull() ?: 0.0
        fun number(element: Element, name: String) = element.value(name).toIntOrNull()?.takeIf { it in 0..9999 } ?: -1
        val first = episodes.firstOrNull() ?: root
        val last = episodes.lastOrNull()
        val season = number(first, "season").let { if (it < 0 && root.name == "season") number(root, "seasonnumber") else it }
        val episode = number(first, "episode")
        val end = last?.let { number(it, "episode") }?.takeIf { it > episode && episodes.size > 1 } ?: -1
        fun images(names: Set<String>) = root.children.filter { it.name in names }.flatMap { thumb ->
            if (thumb.name == "fanart") thumb.all("thumb").map { it.text.toString().trim() } else listOf(thumb.text.toString().trim())
        }.filter { it.isNotEmpty() && it.length <= 2048 }.take(8)
        val posters = root.children.filter { it.name == "thumb" && it.attributes["aspect"].orEmpty().lowercase() in setOf("", "poster") }
            .map { it.text.toString().trim() }.filter { it.isNotEmpty() && it.length <= 2048 }.take(8)
        return LocalNfo(
            root = root.name,
            title = root.value("title").take(256),
            originalTitle = root.value("originaltitle").take(256),
            sortTitle = root.value("sorttitle").take(256),
            showTitle = first.value("showtitle").take(256),
            year = year.takeIf { it in 1870..2200 } ?: 0,
            premiered = (root.value("premiered").ifEmpty { root.value("aired") }).take(10),
            plot = (root.value("plot").ifEmpty { root.value("outline") }).take(4000),
            genres = root.all("genre").flatMap { it.text.split('/') }.map { it.trim().take(128) }.filter { it.isNotEmpty() }.distinct().take(32),
            studios = root.all("studio").map { it.text.toString().trim().take(128) }.filter { it.isNotEmpty() }.distinct().take(16),
            actors = root.all("actor").mapNotNull { actor ->
                val name = actor.value("name").take(128)
                if (name.isEmpty()) null else name to actor.value("role").take(128)
            }.distinctBy { it.first }.take(64),
            runtimeMinutes = runtime.coerceIn(0, 6000),
            rating = rating.takeIf { it.isFinite() && it in 0.0..10.0 } ?: 0.0,
            season = season, episode = episode, episodeEnd = end,
            posters = posters,
            fanart = images(setOf("fanart")),
        )
    }

    private fun decode(bytes: ByteArray): String? {
        if (bytes.size >= 2 && bytes[0] == 0xFF.toByte() && bytes[1] == 0xFE.toByte()) return String(bytes, 2, bytes.size - 2, Charsets.UTF_16LE)
        if (bytes.size >= 2 && bytes[0] == 0xFE.toByte() && bytes[1] == 0xFF.toByte()) return String(bytes, 2, bytes.size - 2, Charsets.UTF_16BE)
        val start = if (bytes.size >= 3 && bytes[0] == 0xEF.toByte() && bytes[1] == 0xBB.toByte() && bytes[2] == 0xBF.toByte()) 3 else 0
        val decoder = Charsets.UTF_8.newDecoder()
        return try { decoder.decode(java.nio.ByteBuffer.wrap(bytes, start, bytes.size - start)).toString() }
        catch (_: java.nio.charset.CharacterCodingException) {
            // Older Chinese tools wrote GBK without declaring it; anything else falls back to the file name.
            runCatching { java.nio.charset.Charset.forName("GB18030").newDecoder().decode(java.nio.ByteBuffer.wrap(bytes, start, bytes.size - start)).toString() }.getOrNull()
        }
    }

    /** Top-level elements of the document; null when it is not well-formed enough to trust. */
    private fun elements(text: String): List<Element>? {
        val result = mutableListOf<Element>()
        val stack = ArrayList<Element>()
        var i = 0
        val n = text.length
        while (i < n) {
            val c = text[i]
            if (c != '<') {
                val next = text.indexOf('<', i).let { if (it < 0) n else it }
                stack.lastOrNull()?.let { if (it.text.length < MAX_TEXT) it.text.append(unescape(text.substring(i, next))) }
                i = next; continue
            }
            when {
                text.startsWith("<!--", i) -> { i = text.indexOf("-->", i + 4).let { if (it < 0) return null else it + 3 } }
                text.startsWith("<![CDATA[", i) -> {
                    val end = text.indexOf("]]>", i + 9)
                    if (end < 0) return null
                    stack.lastOrNull()?.let { if (it.text.length < MAX_TEXT) it.text.append(text, i + 9, end) }
                    i = end + 3
                }
                text.startsWith("<?", i) -> { i = text.indexOf("?>", i + 2).let { if (it < 0) return null else it + 2 } }
                text.startsWith("<!", i) -> { i = text.indexOf('>', i + 2).let { if (it < 0) return null else it + 1 } } // DOCTYPE: ignored, never expanded
                text.startsWith("</", i) -> {
                    val end = text.indexOf('>', i + 2)
                    if (end < 0) return null
                    val name = text.substring(i + 2, end).trim().lowercase()
                    val open = stack.indexOfLast { it.name == name }
                    if (open >= 0) while (stack.size > open) stack.removeAt(stack.size - 1)
                    i = end + 1
                }
                else -> {
                    val end = tagEnd(text, i + 1)
                    if (end < 0) return null
                    val body = text.substring(i + 1, end)
                    val selfClosing = body.endsWith("/")
                    val content = body.removeSuffix("/").trim()
                    val name = content.takeWhile { !it.isWhitespace() }.lowercase()
                    if (name.isEmpty()) return null
                    val element = Element(name, attributes(content.substring(name.length)))
                    val parent = stack.lastOrNull()
                    if (parent == null) result.add(element) else if (parent.children.size < 4000) parent.children.add(element)
                    if (!selfClosing) {
                        if (stack.size >= MAX_DEPTH) return null
                        stack.add(element)
                    }
                    i = end + 1
                }
            }
        }
        return result.takeIf { it.isNotEmpty() }
    }

    private fun tagEnd(text: String, from: Int): Int {
        var quote = 0.toChar()
        for (j in from until text.length) {
            val c = text[j]
            if (quote != 0.toChar()) { if (c == quote) quote = 0.toChar() }
            else if (c == '"' || c == '\'') quote = c
            else if (c == '>') return j
        }
        return -1
    }

    private val attribute = Regex("""([A-Za-z_:][-A-Za-z0-9_:.]*)\s*=\s*(?:"([^"]*)"|'([^']*)')""")
    private fun attributes(raw: String): Map<String, String> =
        attribute.findAll(raw).take(16).associate { it.groupValues[1].lowercase() to unescape(it.groupValues[2].ifEmpty { it.groupValues[3] }) }

    private val reference = Regex("&(#x[0-9A-Fa-f]{1,6}|#[0-9]{1,7}|amp|lt|gt|quot|apos);")
    fun unescape(value: String): String = if ('&' !in value) value else reference.replace(value) { match ->
        when (val name = match.groupValues[1]) {
            "amp" -> "&"; "lt" -> "<"; "gt" -> ">"; "quot" -> "\""; "apos" -> "'"
            else -> {
                val code = if (name.startsWith("#x")) name.drop(2).toIntOrNull(16) else name.drop(1).toIntOrNull()
                if (code == null || code !in 1..0x10FFFF || code in 0xD800..0xDFFF) "" else String(Character.toChars(code))
            }
        }
    }
}
