package org.vrpassthroughplayer.plugin

import org.xml.sax.Attributes
import org.xml.sax.InputSource
import org.xml.sax.helpers.DefaultHandler
import java.io.StringReader
import javax.xml.parsers.SAXParserFactory
import kotlin.math.roundToInt

/** Collect names during subtitle discovery. Open only matching files, on the companion worker.
 *  Every source shows it the names beside the film, so it also notes the picture subtitles among them. */
internal class SidecarDanmaku {
    private val candidates = mutableListOf<() -> String?>()
    val pending get() = candidates.isNotEmpty()
    var pictures: List<String> = emptyList()
        private set

    fun discover(video: String, names: Collection<String>, open: (String) -> String?) {
        val stem = video.substringBeforeLast('.')
        if (stem.isBlank() || stem.any { it == '/' || it == '\\' || it.code < 32 }) return
        pictures = SidecarSubtitles.pictures(video, names)
        val xml = names.filter { it.endsWith(".xml", ignoreCase = true) && it.startsWith(stem, ignoreCase = true) }
        if (xml.isEmpty()) return
        for (suffix in listOf(".xml", ".danmaku.xml", ".danmu.xml", ".弹幕.xml", ".彈幕.xml")) {
            val expected = stem + suffix
            val name = xml.singleOrNull { it.equals(expected, ignoreCase = true) } ?: continue
            candidates.add { open(name) }
        }
    }

    fun load(release: (String) -> Unit, stopped: () -> Boolean): Map<Int, String> {
        for (open in candidates) {
            if (stopped()) break
            val packets = try {
                val location = open() ?: continue
                val raw = try { SubtitleTextSources.read(location) } finally { release(location) }
                parse(raw, stopped)
            } catch (_: Exception) { continue }
            if (packets.isNotEmpty()) return packets
        }
        return emptyMap()
    }

    companion object {
        /** Ordinary Bilibili XML. Never resolve a DTD or interpret advanced/script comments. */
        fun parse(bytes: ByteArray, stopped: () -> Boolean = { false }): Map<Int, String> {
            require(bytes.size in 1..SubtitleEncoding.MAX_BYTES)
            val text = bytes.decodeToString(throwOnInvalidSequence = true).removePrefix("\uFEFF")
            require('\u0000' !in text && "<!DOCTYPE" !in text && "<!ENTITY" !in text)
            val segments = mutableMapOf<Int, MutableList<BilibiliDanmaku.Comment>>()
            val handler = object : DefaultHandler() {
                var depth = 0
                var params: String? = null
                val body = StringBuilder()

                override fun startElement(uri: String, localName: String, name: String, attrs: Attributes) {
                    depth++
                    check(!stopped() && depth <= 16)
                    if (depth == 1) require(name == "i")
                    if (depth == 2 && name == "d") {
                        params = attrs.getValue("p")?.takeIf { it.length <= 512 }
                        body.setLength(0)
                    } else params = null
                }

                override fun characters(chars: CharArray, start: Int, length: Int) {
                    if (params != null && body.length + length <= 1024) body.append(chars, start, length)
                    else params = null
                }

                override fun endElement(uri: String, localName: String, name: String) {
                    depth--
                    val fields = params ?: return
                    params = null
                    val comment = comment(fields, body.toString()) ?: return
                    val part = comment.time / BilibiliDanmaku.SEGMENT_MS + 1
                    segments.getOrPut(part) { ArrayList() }.add(comment)
                }
            }
            SAXParserFactory.newInstance().newSAXParser().parse(InputSource(StringReader(text)), handler)
            return segments.mapValues { (_, items) ->
                check(!stopped())
                BilibiliDanmaku.packet(BilibiliDanmaku.ordered(items))
            }
        }

        private fun comment(params: String, body: String): BilibiliDanmaku.Comment? {
            // p = seconds, mode, font size, RGB, post time, pool, user, id, ...
            val fields = params.split(',', limit = 7)
            if (fields.size < 4 || fields[1].trim().toIntOrNull() !in 1..6) return null
            if (fields.size >= 6 && fields[5].trim().toIntOrNull() != 0) return null
            val seconds = fields[0].trim().toDoubleOrNull() ?: return null
            if (!seconds.isFinite() || seconds < 0 || seconds >= 86400) return null
            val color = fields[3].trim().toIntOrNull() ?: return null
            if (color !in 0..0xffffff) return null
            val text = BilibiliDanmaku.cleanText(body) ?: return null
            return BilibiliDanmaku.Comment((seconds * 1000).roundToInt(), text, color, 0)
        }
    }
}
