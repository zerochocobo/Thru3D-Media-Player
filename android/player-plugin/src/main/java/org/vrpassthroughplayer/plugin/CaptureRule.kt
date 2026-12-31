package org.vrpassthroughplayer.plugin

import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.nio.file.Files
import java.nio.file.StandardCopyOption
import java.security.MessageDigest

/** What the viewer wants the names of saved files made of, in this order. None of it: the film and the time in it. */
internal class CaptureRule private constructor(val parts: List<String>, val gap: String, val text: String) {
    /** Two rules that name alike are one. */
    val key = parts.joinToString(",") + "|" + gap + "|" + (if (TEXT in parts) text else "")

    companion object {
        const val NAME = "name"; const val TITLE = "title"; const val TIME = "time"; const val DATE = "date"
        const val CLOCK = "clock"; const val KIND = "kind"; const val LAYOUT = "layout"; const val TEXT = "text"
        private val PARTS = setOf(NAME, TITLE, TIME, DATE, CLOCK, KIND, LAYOUT, TEXT)
        private val GAPS = setOf("_", "-", " ")
        private const val LETTERS = 40
        private const val BYTES = 120

        /** Null for the usual name, which a rule that says the same is as well. */
        fun parse(value: JSONObject?): CaptureRule? {
            val listed = value?.optJSONArray("parts") ?: return null
            var text = value.optString("text").trim()
            if (text.codePointCount(0, text.length) > LETTERS) text = text.substring(0, text.offsetByCodePoints(0, LETTERS))
            if (text.isNotBlank()) text = ClipExportName.portable(text, BYTES, "")
            val parts = (0 until listed.length()).map { listed.optString(it) }.distinct()
                .filter { it in PARTS && (it != TEXT || text.isNotBlank()) }
            val gap = value.optString("gap").takeIf { it in GAPS } ?: "_"
            if (parts.isEmpty() || parts == listOf(NAME, TIME) && gap == "_") return null
            return CaptureRule(parts, gap, text)
        }
    }
}

/** Which file a loop was saved to, where a name need not tell one range from another: a hash of what was asked for, and
 * the gallery's own address of the file. The names of films are not in it. */
internal class SavedClips(private val file: File) {
    fun find(key: String): String? = read().lastOrNull { it.first == key }?.second

    fun add(key: String, uri: String) {
        val kept = (read().filter { it.first != key } + (key to uri)).takeLast(MOST)
        val next = File(file.path + ".new")
        next.writeText(JSONArray(kept.map { JSONArray(listOf(it.first, it.second)) }).toString())
        Files.move(next.toPath(), file.toPath(), StandardCopyOption.REPLACE_EXISTING)
    }

    private fun read(): List<Pair<String, String>> = runCatching {
        val all = JSONArray(file.readText())
        (0 until all.length()).map { all.getJSONArray(it).let { entry -> entry.getString(0) to entry.getString(1) } }
    }.getOrDefault(emptyList())

    companion object {
        const val MOST = 500

        fun key(film: String, title: String, startUs: Long, endUs: Long, eye: String, rule: CaptureRule): String =
            MessageDigest.getInstance("SHA-256").digest(JSONArray(listOf(film, title, startUs, endUs, eye, rule.key)).toString().toByteArray())
                .take(16).joinToString("") { "%02x".format(it) }
    }
}
