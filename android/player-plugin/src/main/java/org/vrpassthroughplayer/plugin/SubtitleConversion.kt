package org.vrpassthroughplayer.plugin

import org.w3c.dom.Element
import org.w3c.dom.Node
import java.io.StringReader
import java.util.Locale
import javax.xml.parsers.DocumentBuilderFactory
import org.xml.sax.InputSource

/** Text subtitles the player's library cannot read, or not whole, as WebVTT. Only the words and their times are
 *  kept, as for the other text subtitles here; places, colours and fonts are the player's own. */
internal object SubtitleConversion {
    private data class Cue(val begin: Double, val end: Double?, val text: String)
    private class Piece(val begin: Double, val end: Double?, val text: String)

    private const val PARAMETER = "#parameter"
    private const val STYLING = "#styling"
    private val clock = Regex("(\\d{1,4}):(\\d{1,2}):(\\d{1,2})(?:([.,])(\\d+)|[:;](\\d+)(?:\\.(\\d+))?)?")
    private val sbvTimes = Regex("(\\d{1,3}:\\d{1,2}:\\d{1,2}(?:\\.\\d{1,3})?)\\s*,\\s*(\\d{1,3}:\\d{1,2}:\\d{1,2}(?:\\.\\d{1,3})?)")
    private val offset = Regex("(\\d+(?:\\.\\d+)?)(h|ms|m|s|f|t)")

    /** Null for a file the library reads itself. */
    fun webVtt(name: String, text: String): String? = when (name.substringAfterLast('.', "").lowercase()) {
        "ttml" -> write(Ttml(parse(text)).cues())
        "sbv" -> write(sbv(text))
        else -> null
    }

    /** YouTube's own format. FFmpeg takes it for SubViewer, where a line that begins with a bracket is an
     *  instruction: "[Music]" would be gone. */
    private fun sbv(text: String): List<Cue> {
        val cues = ArrayList<Cue>()
        for (block in text.replace("\r\n", "\n").replace('\r', '\n').split(Regex("\n[ \t]*\n"))) {
            val lines = block.trim('\n').lines()
            val times = sbvTimes.matchEntire(lines.first().trim())?.groupValues?.drop(1)?.map { part ->
                part.split(':').fold(0.0) { sum, value -> sum * 60 + value.toDouble() }
            } ?: continue
            val words = lines.drop(1).flatMap { it.split("[br]") }.map(String::trim).filter(String::isNotEmpty).joinToString("\n")
            if (words.isNotEmpty() && times[1] > times[0]) cues.add(Cue(times[0], times[1], words))
        }
        return cues.sortedBy { it.begin }
    }

    private fun write(cues: List<Cue>): String {
        require(cues.isNotEmpty()) { "No text in this subtitle file" } // a TTML of pictures, or an empty one
        val starts = cues.map { it.begin }.distinct().sorted()
        return buildString {
            append("WEBVTT\n")
            for (cue in cues) {
                // Without an end a line stays until the next one, for a while.
                val end = cue.end ?: minOf(cue.begin + 10, starts.firstOrNull { it > cue.begin } ?: Double.MAX_VALUE)
                append('\n').append(time(cue.begin)).append(" --> ").append(time(end)).append('\n')
                append(cue.text.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;")).append('\n')
            }
        }
    }

    private fun time(seconds: Double): String {
        val ms = Math.round(seconds * 1000)
        return String.format(Locale.ROOT, "%02d:%02d:%02d.%03d", ms / 3_600_000, ms / 60_000 % 60, ms / 1000 % 60, ms % 1000)
    }

    /** FFmpeg writes TTML but cannot read it. The text is decoded already, so what the file says of its encoding no longer counts. */
    private fun parse(text: String): Element = DocumentBuilderFactory.newInstance().apply {
        isNamespaceAware = true
        // Files come from anywhere: no entities of their own. Android's parser rejects unknown features
        // but never fetches external entities either.
        try { setFeature("http://apache.org/xml/features/disallow-doctype-decl", true) } catch (_: Exception) {}
        isExpandEntityReferences = false
    }.newDocumentBuilder().apply {
        setEntityResolver { _, _ -> InputSource(StringReader("")) }
    }.parse(InputSource(StringReader(text.trimStart()))).documentElement

    private class Ttml(private val tt: Element) {
        private val smpte = parameter("timeBase") == "smpte"
        private val nominal = parameter("frameRate").toDoubleOrNull()?.takeIf { it > 0 } ?: 30.0
        private val rate = nominal * (parameter("frameRateMultiplier").split(' ', ':').mapNotNull(String::toDoubleOrNull)
            .takeIf { it.size == 2 && it.all { part -> part > 0 } }?.let { it[0] / it[1] } ?: 1.0)
        private val subFrames = parameter("subFrameRate").toDoubleOrNull()?.takeIf { it > 0 } ?: 1.0
        private val ticks = parameter("tickRate").toDoubleOrNull()?.takeIf { it > 0 } ?: if (parameter("frameRate").isEmpty()) 1.0 else rate * subFrames
        private val drops = parameter("dropMode") == "dropNTSC"
        private val cues = ArrayList<Cue>()
        private val ruby = HashMap<String, String>() // style -> its part in a reading aid

        fun cues(): List<Cue> {
            require(tt.localName == "tt")
            val styles = tt.getElementsByTagNameNS("*", "style")
            for (i in 0 until styles.length) (styles.item(i) as Element).let { style ->
                attribute(style, STYLING, "ruby").takeIf(String::isNotEmpty)?.let { ruby[style.getAttributeNS("http://www.w3.org/XML/1998/namespace", "id")] = it }
            }
            children(tt).filter { it.localName == "body" }.forEach { block(it, 0.0, null, space(tt, false)) }
            // Some files have a paragraph for every line of what is on screen.
            return cues.groupBy { it.begin to it.end }.map { (span, parts) -> Cue(span.first, span.second, parts.joinToString("\n") { it.text }) }
                .sortedBy { it.begin }
        }

        /** Times of a child count from its parent's begin, and nothing outlives its parent. */
        private fun span(element: Element, from: Double, until: Double?): Pair<Double, Double?> {
            val begin = from + (seconds(element.getAttribute("begin")) ?: 0.0)
            val ends = listOfNotNull(seconds(element.getAttribute("end"))?.let { from + it },
                seconds(element.getAttribute("dur"))?.let { begin + it }, until)
            return begin to ends.minOrNull()
        }

        /** Returns when it ends: in a sequence the next one begins there. */
        private fun block(element: Element, from: Double, until: Double?, keepSpace: Boolean): Double? {
            val (begin, end) = span(element, from, until)
            val space = space(element, keepSpace)
            if (element.localName == "p") { paragraph(element, begin, end, space); return end }
            val sequence = element.getAttribute("timeContainer") == "seq"
            var next: Double? = begin
            for (child in children(element)) if (child.localName in setOf("div", "p")) {
                val ended = block(child, (if (sequence) next else begin) ?: break, end, space)
                if (sequence) next = ended
            }
            return end ?: if (sequence) next else null
        }

        private fun paragraph(element: Element, begin: Double, end: Double?, keepSpace: Boolean) {
            val pieces = ArrayList<Piece>()
            collect(element, begin, end, keepSpace, pieces)
            // Parts of a line may come and go at times of their own.
            val times = pieces.filter { it.text.isNotBlank() }.flatMap { listOf(it.begin, it.end) }.distinct().sortedBy { it ?: Double.MAX_VALUE }
            for ((start, stop) in times.zipWithNext()) {
                val text = pieces.filter { it.begin <= start!! && (it.end == null || it.end > start) }.joinToString("") { it.text }
                    .split('\n').map { if (keepSpace) it.trimEnd() else it.replace(Regex("[ \\t\\r]+"), " ").trim() }.filter(String::isNotBlank).joinToString("\n")
                if (text.isNotEmpty()) cues.add(Cue(start!!, stop, text))
            }
        }

        private fun collect(element: Element, begin: Double, end: Double?, keepSpace: Boolean, pieces: MutableList<Piece>) {
            var child = element.firstChild
            while (child != null) {
                when {
                    child.nodeType == Node.TEXT_NODE || child.nodeType == Node.CDATA_SECTION_NODE ->
                        pieces.add(Piece(begin, end, child.nodeValue.orEmpty().let { if (keepSpace) it.replace("\r\n", "\n") else it.replace('\n', ' ') }))
                    child !is Element -> Unit
                    child.localName == "br" -> pieces.add(Piece(begin, end, "\n"))
                    child.localName == "span" && role(child) !in setOf("text", "textContainer", "delimiter") ->
                        span(child, begin, end).let { (from, until) -> collect(child, from, until, space(child, keepSpace), pieces) }
                }
                child = child.nextSibling
            }
        }

        /** The small characters that say how others are read would run into the line. */
        private fun role(element: Element): String = attribute(element, STYLING, "ruby").ifEmpty {
            element.getAttribute("style").split(' ').firstNotNullOfOrNull { ruby[it] }.orEmpty()
        }

        private fun space(element: Element, inherited: Boolean): Boolean =
            when (element.getAttributeNS("http://www.w3.org/XML/1998/namespace", "space")) { "preserve" -> true; "default" -> false; else -> inherited }

        private fun children(element: Element): List<Element> = generateSequence(element.firstChild) { it.nextSibling }.filterIsInstance<Element>().toList()
        /** The namespaces changed with each edition of the standard; how they end did not. */
        private fun attribute(element: Element, kind: String, name: String): String {
            val all = element.attributes
            for (i in 0 until all.length) all.item(i).let { if (it.localName == name && it.namespaceURI.orEmpty().endsWith(kind)) return it.nodeValue.trim() }
            return ""
        }
        private fun parameter(name: String) = attribute(tt, PARAMETER, name)

        private fun seconds(text: String): Double? {
            val value = text.trim()
            offset.matchEntire(value)?.let { match ->
                val count = match.groupValues[1].toDouble()
                return when (match.groupValues[2]) { "h" -> count * 3600; "m" -> count * 60; "s" -> count; "ms" -> count / 1000; "f" -> count / rate; else -> count / ticks }
            }
            val match = clock.matchEntire(value) ?: return null
            val (hours, minutes, whole) = match.destructured
            val base = hours.toInt() * 3600 + minutes.toInt() * 60 + whole.toInt()
            if (match.groupValues[4].isNotEmpty()) return base + "0.${match.groupValues[5]}".toDouble()
            val frames = (match.groupValues[6].toDoubleOrNull() ?: 0.0) + (match.groupValues[7].toDoubleOrNull() ?: 0.0) / subFrames
            if (!smpte) return base + frames / rate
            // SMPTE time counts frames, so an hour of it at 29.97 is longer than an hour.
            val dropped = if (drops) 2 * (hours.toInt() * 54 + minutes.toInt() - minutes.toInt() / 10) else 0
            return (base * nominal + frames - dropped) / rate
        }
    }
}
