package org.vrpassthroughplayer.plugin

import org.json.JSONObject

/** What to look a film's subtitles up by. Kept apart from [LocalLibraryNames], which decides what the local library
 *  shows: a wrong guess here only fills a field the viewer reads before anything is sent. */
internal object SubtitleSearchNames {
    /** [cut]: something was recognised and taken off, so the title is no opaque file number. */
    class Guess(val title: String, val year: Int, val season: Int, val episode: Int, val cut: Boolean)

    private const val HAN = "[^\\x00-\\x7f]"
    private const val COUNT = "[0-9零一二三四五六七八九十百]{1,4}"
    private val extension = Regex("""(?i)\.(?:iso|ifo|vob|bup|strm|m3u8|insv|lrv|osv|${DlnaClient.VIDEO_EXTENSIONS.joinToString("|")})$""")
    private val site = Regex("""(?i)(?<![a-z0-9])(?:www\.[a-z0-9-]+(?:\.[a-z0-9-]+)+|[a-z0-9-]+\.(?:com|net|org|cc|tv|vip|xyz|top|club|info|site))(?![a-z0-9])""")
    private val siteLead = Regex("""(?i)^www\.[a-z0-9-]+(?:\.[a-z]{2,6}){1,2}(?=[\s_\-–]|$HAN)[\s_\-–]*""")
    private val groupLead = Regex("""^@[A-Za-z0-9_]+(?=[\s.\-]|$HAN)[\s.\-]*""")
    private val bracket = Regex("""\[([^\[\]]*)]""")
    private val quoted = Regex("""《([^《》]{1,100})》""")
    private val year = Regex("""(?<![A-Za-z0-9])((?:19|20)\d{2})(?![A-Za-z0-9])""")

    /** Picture, sound and packaging words. Nothing after the first of them belongs to the title. */
    private val noise = Regex("""(?i)(?<![a-z0-9])(?:\d{3,4}[pi]|\d{3,4}x\d{3,4}|[48]k|u?hd|fhd|(?:bd|hd|dvd)(?:\d{3,4}p?)?|hdr(?:10\+?)?|dovi|blu-?ray|bd-?rip|br-?rip|bdremux|remux|web-?dl|web-?rip|hdtv(?:rip)?|hd-?rip|dvd-?rip|dvdscr|x26[45]|h\.?26[45]|hevc|avc|av1|xvid|divx|aac\d?(?:\.\d)?|e?ac-?3|ddp?\d(?:\.\d)?|dts(?:-?hd)?|truehd|atmos|flac|(?:8|10)-?bit|hi10p|\d{2,3}fps|3d|(?:h|f|half|full)?-?sbs|(?:h|f|half|full)-?(?:ou|tab))(?![a-z0-9])""" +
        """|(?:左右|上下)(?:半宽|全宽|半寬|全寬|格式|分屏|3D|眼)|全\s*[0-9]+\s*[集话話]|[0-9]+\s*集全|全集|[国國][粤粵英日][双雙]?[语語]?|中英(?:[双雙]?字|[双雙][语語])|[双雙][语語]|[双雙]字|中字|[简簡繁][体體]|[简簡]繁|字幕|高清|超清|[蓝藍]光|原[盘盤]|[无無]水印|未[删刪][减減]|完整版|加[长長]版|(?:[国國]|[粤粵]|英|日)[语語](?=$|[\x00-\x7f]|中字|[双雙]|配)""")
    private val edition = Regex("""(?:[\s._-]+(?:(?i:extended|unrated|proper|repack|remastered|complete|imax|uncut|dv)|WEB|NF|AMZN|DSNP))+$""")
    private val disc = Regex("""(?i)(?<![a-z0-9])(?:cd|dis[ck])[ ._-]?\d{1,2}(?![a-z0-9])""")

    // Season and episode. The first group is the season where a pattern has both.
    private val both = listOf(
        Regex("""(?i)(?<![a-z0-9])s(\d{1,3})[ ._-]*(?:episode|ep|e)[ ._-]?(\d{1,4})(?!\d)"""),
        Regex("""(?i)(?<![a-z0-9])s(\d{1,2})\s*-\s*(\d{1,4})(?![a-z0-9])"""),
        Regex("""(?i)(?<![a-z0-9])season[ ._-]?(\d{1,3})[ ._,-]*(?:episode|ep|e)[ ._-]?(\d{1,4})(?!\d)"""),
        Regex("""(?i)(?<![a-z0-9])([1-9]|[0-3]\d)x(\d{2,3})(?!\d)"""))
    private val single = listOf(
        Regex("""第\s*($COUNT)\s*[集话話回]"""),
        Regex("""(?i)(?<![a-z0-9])ep[ ._-]?(\d{1,4})(?:v\d)?(?![a-z0-9])"""),
        Regex("""(?i)(?<![a-z0-9])e(\d{2,3})(?:v\d)?(?![a-z0-9])"""))
    private val word = Regex("""(?i)(?<![a-z0-9])episode[ ._-]?(\d{1,4})(?![a-z0-9])""") // also "Star Wars Episode 4"
    private val boxed = Regex("""(?i)\[\s*(\d{1,4})(?:v\d|end|fin|完)?\s*]""")
    private val dashed = Regex("""(?i)\s-\s(\d{2,4})(?:v\d)?(?=\s|$|[\[(])""")
    private val seasons = listOf(
        Regex("""第\s*($COUNT)\s*季"""),
        Regex("""(?i)(?<![a-z0-9])season[ ._-]?(\d{1,3})(?![a-z0-9])"""),
        Regex("""(?i)(?<![a-z0-9])s(\d{2})(?![a-z0-9])"""))
    private val heights = setOf(480, 540, 576, 720, 1080, 1440, 2160)

    /** Names every disc, camera or download folder has: they say nothing about the film. */
    private val nameless = Regex("""(?i)vts[ _]\d+(?:[ _]\d+)?|video[ _]ts|audio[ _]ts|bdmv|bdrom|certificate|stream|ssif|playlist|index|movieobject|movies?|films?|videos?|tv|tv shows?|shows?|series|anime|media|downloads?|dcim|camera|share|public|storage|emulated|sdcard|disk|disc|dvd|bd|iso|3d|vr|new folder|0|\d{5}|[a-z]:|[0-9a-f]{4}-[0-9a-f]{4}|电影|電影|影片|视频|視頻|影视|影視|电视剧|電視劇|剧集|劇集|连续剧|動漫|动漫|动画|動畫|下载|下載|来自.*|我的.*|新建文件夹|未命名""")
    private val opaque = Regex("[A-Za-z0-9_-]{30,}")
    /** An address or a path on a drive is never a title, typed or not. */
    private val address = Regex("""(?i)://|^(?:magnet:|[a-z]:[\\/]|\\\\|/.*/)""")

    fun clean(value: String) = value.replace(Regex("""[\p{Cntrl}\p{Cf}]"""), " ").trim().take(150)
    fun address(value: String) = address.containsMatchIn(value)

    private fun number(text: String): Int {
        text.toIntOrNull()?.let { return it }
        var total = 0; var digit = 0
        for (c in text) when (c) {
            '百' -> { total += digit.coerceAtLeast(1) * 100; digit = 0 }
            '十' -> { total += digit.coerceAtLeast(1) * 10; digit = 0 }
            else -> digit = "零一二三四五六七八九".indexOf(c).coerceAtLeast(0)
        }
        return total + digit
    }
    private fun counts(value: Int) = value > 0 && value !in 1900..2100 && value !in heights
    private fun years(text: String) = year.findAll(text).filter { it.groupValues[1].toInt() in 1900..2035 }.toList()
    private fun tag(text: String) = text.isBlank() || '@' in text || site.containsMatchIn(text) || noise.containsMatchIn(text) ||
        text.none { it.isLetter() } || text.trim().matches(Regex("(?i)[0-9a-f]{8}")) ||
        (both + single + seasons).any { it.containsMatchIn(text) }

    /** "site.com@Title", "@channel Title", "Title@channel" and "Title@2009". */
    private fun beside(text: String): String {
        val rest = text.replace(siteLead, "").replace(groupLead, "")
        val parts = rest.split('@').map { it.trim() }.filter { it.isNotEmpty() }
        val named = parts.filterNot { site.matches(it) }.ifEmpty { return "" }
        fun marked(part: String) = (years(part) + listOfNotNull(noise.find(part)) + (both + single).mapNotNull { it.find(part) })
            .any { it.range.first > 0 }
        val at = named.indexOfFirst(::marked).coerceAtLeast(0)
        val next = named.getOrNull(at + 1) ?: return named[at]
        val goesOn = listOfNotNull(years(next).firstOrNull(), noise.find(next)).any { it.range.first == 0 }
        return if (goesOn) named[at] + " " + next else named[at]
    }

    fun read(name: String): Guess {
        val raw = name.replace(extension, "").trim()
        val full = raw.replace(Regex("[【［]"), "[").replace(Regex("[】］]"), "]").replace('（', '(').replace('）', ')')
            .replace('＠', '@').replace(Regex("""[\p{Cntrl}\p{Cf}]"""), " ")
        // Release groups, sites and picture details come in brackets. Only a name written wholly in them is read from them.
        val outside = beside(bracket.replace(full, " ").trim())
        val dated = years(outside).lastOrNull()?.let { outside.removeRange(it.range) } ?: outside
        val inside = bracket.findAll(full).map { it.groupValues[1].trim() }.filterNot(::tag).toList()
        var text = when {
            quoted.containsMatchIn(outside) -> quoted.find(outside)!!.groupValues[1]
            dated.any { it.isLetterOrDigit() } && !(noise.find(dated.trim())?.range?.first == 0 && inside.isNotEmpty()) -> outside
            else -> inside.getOrNull(1) ?: inside.firstOrNull() ?: outside
        }
        var cut = text != raw

        var season = -1; var episode = -1
        val pair = both.firstNotNullOfOrNull { it.find(full) }
        if (pair != null) { season = pair.groupValues[1].toInt(); episode = pair.groupValues[2].toInt() }
        else {
            seasons.firstNotNullOfOrNull { it.find(full) }?.let { season = number(it.groupValues[1]) }
            val spelled = if (years(full).isEmpty()) single + word else single
            val found = spelled.firstNotNullOfOrNull { it.find(full) } ?:
                (boxed.findAll(full) + dashed.findAll(full)).firstOrNull { counts(it.groupValues[1].toInt()) }
            if (found != null) episode = number(found.groupValues[1])
        }

        while (true) { // "4K.Title"
            val lead = noise.find(text)?.takeIf { it.range.first == 0 && text.substring(it.range.last + 1).any(Char::isLetter) } ?: break
            text = text.substring(lead.range.last + 1).trimStart(' ', '.', '_', '-'); cut = true
        }
        val marks = both + single + seasons + (if (years(full).isEmpty()) listOf(word) else emptyList())
        val ends = marks.mapNotNull { it.find(text)?.range?.first } +
            dashed.findAll(text).filter { counts(it.groupValues[1].toInt()) }.map { it.range.first } +
            listOfNotNull(noise.find(text), disc.find(text)).map { it.range.first }.filter { it > 0 }
        ends.minOrNull()?.let { text = text.substring(0, it); cut = true }
        years(text).lastOrNull { it.range.first > 0 }?.let { text = text.substring(0, it.range.first); cut = true }
            ?: run { if (ends.isNotEmpty()) text = text.replace(edition, "") }
        if (' ' !in text.trim() || text.count { it == '.' || it == '_' } >= 2) text = text.replace('.', ' ').replace('_', ' ')
        text = text.replace(Regex("""^[\s\-–—_.,)\]]+|[\s\-–—_:,(\[]+$"""), "").replace(Regex("""\s{2,}"""), " ").trim()
        if (nameless.matches(text) || (!cut && opaque.matches(raw) && Regex("\\d+").findAll(raw).count() >= 3)) text = ""
        // "1917" names the film, not the year it was made in.
        val made = years(full).lastOrNull()?.groupValues?.get(1)?.takeIf { it != text }?.toInt() ?: 0
        return Guess(clean(text), made, season, episode, cut)
    }

    /** A server's own name for a film or a show. One it could not match is still a file or folder name. */
    private fun served(value: String): String {
        val name = clean(value)
        if (name.isEmpty() || address(name)) return ""
        val plain = noise.find(name)?.takeIf { it.range.first > 0 } == null && bracket.find(name) == null && years(name).none { it.range.first > 0 }
        return if (plain) name else read(name).title.ifEmpty { name }
    }

    /** [input]: the film's `name`, its `folders` nearest first, and what a media server says about it. */
    fun hint(input: JSONObject): JSONObject {
        val given = input.optString("name")
        val name = when {
            "://" in given -> ""
            address(given) || '\\' in given -> given.substringAfterLast('/').substringAfterLast('\\')
            else -> given
        }
        val file = read(name)
        val folders = input.optJSONArray("folders").let { list -> (0 until minOf(4, list?.length() ?: 0)).map { list!!.optString(it).trim() } }
            .filterNot { it.isEmpty() || address(it) }
        val series = served(input.optString("series"))
        val movie = served(input.optString("title"))
        var title = file.title; var year = file.year; var season = file.season; var episode = file.episode
        // Only the folders up to the first that names something: beyond it are the viewer's own collections.
        var above: Guess? = null; var shelf = -1
        for (folder in folders) {
            val guess = read(folder); val own = LocalLibraryNames.season(folder)
            if (shelf < 0) shelf = own ?: guess.season
            if (guess.title.isNotEmpty() && own == null) { above = guess; break }
        }
        val digits = title.takeIf { it.matches(Regex("\\d{1,4}")) }
        val leading = if (shelf >= 0 && episode < 0) Regex("""^(\d{1,3})(?=[\s._-]|$)""").find(name.replace(extension, "")) else null
        if (leading != null) { episode = leading.groupValues[1].toInt(); title = "" }
        else if (digits != null && !file.cut && digits != above?.title && (digits.length < 3 && above != null || digits.startsWith("0"))) {
            episode = digits.toInt(); title = ""
        }
        if (title.isEmpty() && above != null) {
            title = above.title
            if (year == 0) year = above.year
        }
        if (episode > 0 && season < 0) season = shelf

        if (series.isNotEmpty()) {
            title = series
            season = input.optInt("season", -1).takeIf { it >= 0 } ?: season
            episode = input.optInt("episode", -1).takeIf { it > 0 } ?: episode
            // An episode carries the year it was made in, a show is listed under its first.
            year = if (season == 1) input.optInt("year").coerceAtLeast(0) else 0
        } else if (movie.isNotEmpty()) {
            title = movie; season = -1; episode = -1
            // An unmatched item is titled after its file, with the year still in it.
            val named = input.optString("title").takeIf { it.trim() != movie }?.let { read(it).year } ?: 0
            year = input.optInt("year").takeIf { it > 0 } ?: named.takeIf { it > 0 } ?: year
        }
        if (episode <= 0) episode = -1
        return JSONObject().put("query", if (address(title)) "" else title).put("year", year).put("season", season).put("episode", episode)
    }
}
