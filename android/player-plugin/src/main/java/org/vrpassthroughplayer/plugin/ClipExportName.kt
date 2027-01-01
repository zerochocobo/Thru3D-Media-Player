package org.vrpassthroughplayer.plugin

import java.io.File
import java.util.Locale

/** Stable source/range names; the lossless containers share one duplicate identity. */
internal object ClipExportName {
    /** What a clip can be saved as, in the order an existing one is looked for. */
    val CONTAINERS = linkedMapOf("mp4" to "video/mp4", "mov" to "video/quicktime", "mkv" to "video/x-matroska")
    data class Existing(val name: String, val uri: String, val directory: String = "")

    fun base(sourceName: String, startUs: Long, endUs: Long): String {
        require(startUs >= 0 && endUs > startUs) { "Invalid loop range" }
        return "${portable(sourceName.substringAfterLast('/').substringAfterLast('\\').substringBeforeLast('.'))}_${time(startUs)}--${time(endUs)}"
    }

    /** A film's name any file system takes, short enough for the times and marks put behind it. */
    fun portable(name: String, bytes: Int = 160, nothing: String = "video"): String {
        var stem = name.replace(Regex("[\\\\/:*?\"<>|\\p{Cntrl}]"), "_").trim(' ', '.')
        if (stem.isBlank()) stem = nothing
        if (Regex("(?i)^(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])$").matches(stem)) stem = "_$stem"
        while (stem.toByteArray(Charsets.UTF_8).size > bytes)
            stem = stem.dropLast(Character.charCount(stem.codePointBefore(stem.length)))
        return stem
    }

    fun time(us: Long): String {
        val ms = us / 1000
        return String.format(Locale.ROOT, "%02d-%02d-%02d.%03d", ms / 3600000, ms / 60000 % 60, ms / 1000 % 60, ms % 1000)
    }

    fun existing(directory: File, base: String, indexed: (String) -> Existing?): Existing? {
        for (extension in CONTAINERS.keys) {
            val name = "$base.$extension"
            indexed(name)?.let { return it }
            val file = File(directory, name)
            if (file.isFile && file.length() > 0) return Existing(name, file.toURI().toString())
        }
        return null
    }
}
