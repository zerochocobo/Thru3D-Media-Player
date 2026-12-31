package org.vrpassthroughplayer.plugin

import java.util.Locale

/** What a file or folder name says, for the local media library: a display title, year,
 *  season/episode numbers and part markers. The raw file name is always kept as well. */
internal object LocalLibraryNames {
    private val episodePattern = Regex("""(?i)(?:^|[^a-z0-9])s(\d{1,3})[ ._-]?e(\d{1,4})(?:(?:[ ._-]?e|-)(\d{1,4}))?(?![0-9])""")
    private val crossPattern = Regex("""(?i)(?:^|[^a-z0-9])(\d{1,2})x(\d{2,3})(?![0-9])""")
    private val chineseEpisode = Regex("""第\s*([0-9]{1,4})\s*[集话話]""")
    private val leadingEpisode = Regex("""^(?:ep?|episode)?[ ._-]?(\d{1,4})(?:[ ._-]|$)""", RegexOption.IGNORE_CASE)
    private val seasonFolder = Regex("""(?i)^(?:season|series|staffel|saison|temporada|s)[ ._-]*0*(\d{1,3})$|^第\s*([0-9]{1,3})\s*季$""")
    private val specials = setOf("specials", "special", "sp", "特别篇", "特別篇")
    private val yearPattern = Regex("""(?:^|[\s._(\[-])((?:19|20)\d{2})(?=$|[\s._)\]-])""")
    private val noise = Regex("""(?i)(?:^|[\s._-])(?:\d{3,4}p|[48]k|uhd|hdr10\+?|hdr|dv|dovi|bluray|blu-ray|bdrip|brrip|remux|web-?dl|webrip|web|hdtv|dvdrip|x26[45]|h\.?26[45]|hevc|avc|aac\d?(?:\.\d)?|ac3|eac3|dts(?:-?hd)?|truehd|atmos|10bit|8bit|proper|repack|extended|unrated|imax|complete)(?=$|[\s._-])""")
    val partPattern = Regex("""(?i)(?:^|[ ._-])((?:cd|part|pt|disc|disk)[ ._-]?([0-9]{1,3}))(?=[ ._-]|$)""")
    private val immersive = Regex("""(?i)(?:^|[_\-\s.\[\]()])(?:180|vr180|180x180|360|vr360|fisheye(?:\d{3})?|f180|180f|rf52|mkx200|mkx220|mkx22|vrca220)(?=$|[_\-\s.\[\]()])""")
    private val extraSuffix = Regex("""(?i)[ ._-](?:trailer|sample|featurette|behindthescenes|deleted|interview|scene|short|extra|teaser|clip)\d*$""")
    val extraFolders = setOf("extras", "extra", "featurettes", "behind the scenes", "deleted scenes", "interviews", "scenes", "shorts",
        "trailers", "trailer", "samples", "sample", "other", "others", "clips", "花絮", "预告", "預告")

    private val excerptRange = Regex("""(?:^|[_\- ])\d{2,}-\d{2}-\d{2}\.\d{3}--\d{2,}-\d{2}-\d{2}\.\d{3}(?=$|[_\- ])""")

    data class Episode(val season: Int, val episode: Int, val end: Int, val prefix: String)

    fun base(name: String): String {
        val dot = name.lastIndexOf('.')
        return if (dot > 0 && name.length - dot in 2..6) name.substring(0, dot) else name
    }

    fun episode(name: String, folderSeason: Int = -1): Episode? {
        val stem = base(name)
        episodePattern.find(stem)?.let { match ->
            val season = match.groupValues[1].toInt(); val episode = match.groupValues[2].toInt()
            val end = match.groupValues[3].toIntOrNull()?.takeIf { it > episode && it - episode <= 50 } ?: -1
            return Episode(season, episode, end, stem.substring(0, match.range.first))
        }
        crossPattern.find(stem)?.let { match ->
            val season = match.groupValues[1].toInt(); val episode = match.groupValues[2].toInt()
            if (season in 1..40) return Episode(season, episode, -1, stem.substring(0, match.range.first))
        }
        if (folderSeason >= 0) {
            chineseEpisode.find(stem)?.let { return Episode(folderSeason, it.groupValues[1].toInt(), -1, stem.substring(0, it.range.first)) }
            leadingEpisode.find(stem)?.let { return Episode(folderSeason, it.groupValues[1].toInt(), -1, "") }
        }
        return null
    }

    fun season(folder: String): Int? {
        val name = folder.trim()
        if (name.lowercase(Locale.ROOT) in specials) return 0
        val match = seasonFolder.find(name) ?: return null
        return (match.groupValues[1].ifEmpty { match.groupValues[2] }).toIntOrNull()
    }

    fun year(name: String): Int = yearPattern.findAll(base(name)).map { it.groupValues[1].toInt() }
        .lastOrNull { it in 1900..2100 } ?: 0

    /** A readable title: release-group brackets, years, resolutions and codecs removed. */
    fun title(name: String, cutEpisode: Boolean = true): String {
        val original = base(name).trim()
        var value = original.replace(Regex("""^\s*\[[^\]]{1,48}]\s*"""), "")
        if (cutEpisode) {
            episodePattern.find(value)?.let { value = value.substring(0, it.range.first) }
            crossPattern.find(value)?.let { if (it.range.first > 0) value = value.substring(0, it.range.first) }
        }
        partPattern.find(value)?.let { if (it.range.first > 0) value = value.substring(0, it.range.first) }
        yearPattern.find(value)?.let { if (it.range.first > 0) value = value.substring(0, it.range.first) }
        noise.find(value)?.let { if (it.range.first > 0) value = value.substring(0, it.range.first) }
        if (!value.contains(' ') || value.count { it == '.' || it == '_' } >= 2) value = value.replace('.', ' ').replace('_', ' ')
        value = value.replace(Regex("""[\s\-–—:(\[]+$"""), "").replace(Regex("""\s{2,}"""), " ").trim()
        return value.ifEmpty { original }.take(256)
    }

    fun immersive(name: String): Boolean = immersive.containsMatchIn(base(name))

    /** A recording or loop clip with the range kept of its film in its name, wherever the viewer's rule puts it (CaptureName). */
    fun excerpt(name: String): Boolean = excerptRange.containsMatchIn(base(name))

    fun extra(name: String): Boolean = extraSuffix.containsMatchIn(base(name))

    /** Same work in several files (cd1/cd2): the name with its part marker removed, and the part number. */
    fun part(name: String): Pair<String, Int>? {
        val stem = base(name)
        val match = partPattern.findAll(stem).lastOrNull() ?: return null
        val key = (stem.substring(0, match.range.first) + stem.substring(match.range.last + 1)).trim(' ', '.', '_', '-').lowercase(Locale.ROOT)
        return if (key.isEmpty()) null else key to (match.groupValues[2].toIntOrNull() ?: return null)
    }

    /** Lower-cased key with digit runs padded, so "第2集" sorts before "第10集". */
    fun sortKey(value: String): String {
        val text = value.lowercase(Locale.ROOT).replace(Regex("""^(?:the|a|an)\s+"""), "")
        return Regex("""\d+""").replace(text) { it.value.trimStart('0').padStart(10, '0') }
    }

    fun normalized(value: String): String = value.lowercase(Locale.ROOT).replace(Regex("""[\s._\-:'’!?,()\[\]]+"""), "")
}
