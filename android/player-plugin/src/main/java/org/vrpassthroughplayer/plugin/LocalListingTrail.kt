package org.vrpassthroughplayer.plugin

import org.json.JSONArray

/**
 * One crash-trail line per local directory listing: how many entries of each kind the user sees, and
 * how many files the list left out with their extensions. Counts and extensions only, never names or
 * paths, so a "my videos are not recognised" report shows which formats were skipped.
 */
internal object LocalListingTrail {
    private val EXTENSION = Regex("[a-z0-9]{1,8}")

    /** Files the listing will not show, counted by lower-case extension ("none" for no extension). */
    fun countHidden(names: List<String>, into: MutableMap<String, Int>) {
        for (name in names) {
            if (name.startsWith(".") || MediaKinds.listedFileName(name)) continue
            val extension = name.substringAfterLast('.', "").lowercase()
            val key = when {
                extension.isEmpty() -> "none"
                EXTENSION.matches(extension) -> extension
                else -> "other"
            }
            into[key] = (into[key] ?: 0) + 1
        }
    }

    fun summary(entries: JSONArray, hidden: Map<String, Int>, allFiles: Boolean, mounted: Boolean, elapsedMs: Long): String {
        val kinds = sortedMapOf<String, Int>()
        for (index in 0 until entries.length()) {
            val entry = entries.optJSONObject(index) ?: continue
            val kind = if (entry.optBoolean("container")) "dir" else entry.optString("kind").ifEmpty { "file" }
            kinds[kind] = (kinds[kind] ?: 0) + 1
        }
        val shown = kinds.entries.joinToString(",") { "${it.key}:${it.value}" }.ifEmpty { "-" }
        val skipped = hidden.entries.sortedWith(compareByDescending<Map.Entry<String, Int>> { it.value }.thenBy { it.key })
        val skippedText = skipped.take(5).joinToString(",") { "${it.key}:${it.value}" } +
            (if (skipped.size > 5) ",+${skipped.size - 5}" else "")
        return "shown=$shown hidden=${hidden.values.sum()}" + (if (skipped.isEmpty()) "" else " hidden_ext=$skippedText") +
            " all_files=${if (allFiles) 1 else 0} mounted=${if (mounted) 1 else 0} ms=$elapsedMs"
    }
}
