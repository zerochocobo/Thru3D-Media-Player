package org.vrpassthroughplayer.plugin

import java.io.File

/** Diagnostics: how full the app's data partition is and which of this app's own folders take the space
 * (PC3S99N2: a full disk refused every open and nothing in the log said how full or by what). Numbers and
 * this app's own folder names only; never a file name. Walks at most [maxEntries] entries in all, so a huge
 * cache cannot stall the export: a folder cut short is marked with "+". */
internal object StorageUsage {
    private const val MB = 1024L * 1024L

    fun line(partition: File, roots: List<Pair<String, File>>, maxEntries: Int = 60000, largest: Int = 6): String {
        val budget = intArrayOf(maxEntries)
        val sizes = ArrayList<Triple<String, Long, Boolean>>()
        val totals = roots.map { (label, root) ->
            var sum = 0L; var cut = false
            (root.listFiles() ?: emptyArray()).sortedBy { it.name }.forEach { child ->
                val (bytes, partial) = size(child, budget)
                sum += bytes; cut = cut || partial
                if (child.isDirectory) sizes.add(Triple("$label/${child.name}", bytes, partial))
            }
            "${label}_mb=${sum / MB}${if (cut) "+" else ""}"
        }
        val top = sizes.filter { it.second >= MB }.sortedByDescending { it.second }.take(largest)
            .joinToString(" ") { "${it.first}=${it.second / MB}${if (it.third) "+" else ""}" }
        return "Storage: data_free_mb=${partition.usableSpace / MB} data_total_mb=${partition.totalSpace / MB} " +
            totals.joinToString(" ") + (if (top.isEmpty()) "" else " largest_mb: $top")
    }

    private fun size(file: File, budget: IntArray): Pair<Long, Boolean> {
        if (budget[0] <= 0) return 0L to true
        budget[0]--
        if (!file.isDirectory) return file.length() to false
        var sum = 0L; var cut = false
        for (child in file.listFiles() ?: emptyArray()) {
            // A link to elsewhere (shared storage, another app) is not this app's space.
            if (java.nio.file.Files.isSymbolicLink(child.toPath())) continue
            val (bytes, partial) = size(child, budget)
            sum += bytes; cut = cut || partial
            if (budget[0] <= 0) { cut = true; break }
        }
        return sum to cut
    }
}
