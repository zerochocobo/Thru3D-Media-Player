package org.vrpassthroughplayer.plugin

import android.content.Context
import android.net.Uri
import android.util.Log
import org.json.JSONObject
import java.io.File
import java.util.Locale

/** The subtitle a film moves with. [source] names a file as the immersive app knows it: a file beside the
 *  video, or one it downloaded. Without it, [id] is a track of the video itself, 0 for none. */
internal data class WindowSubtitleChoice(val id: Int = 0, val source: String = "", val title: String = "",
                                         val encoding: String = "auto", val delay: Double = 0.0) {
    fun json(): JSONObject = JSONObject().put("id", id).put("source", source)

    companion object {
        fun parse(value: JSONObject?): WindowSubtitleChoice? = value?.let {
            WindowSubtitleChoice(it.optInt("id").coerceAtLeast(0), it.optString("source"), it.optString("title"),
                SubtitleEncoding.canonical(it.optString("encoding")) ?: "auto", it.optDouble("delay", 0.0).takeIf(Double::isFinite) ?: 0.0)
        }
    }
}

/** The immersive app's settings for a film without a choice of its own. [order]: languages to look for first, in
 *  the video and beside it. [reading]: the language of the app, with the script for Chinese. */
internal data class WindowSubtitleRule(val auto: Boolean = true, val order: List<String> = emptyList(), val reading: String = "en") {
    companion object {
        /** Comes with every switch, also without a film. */
        fun parse(text: String?): WindowSubtitleRule? = runCatching {
            val rule = JSONObject(text.orEmpty()).getJSONObject("subtitle_rule")
            val order = rule.getJSONArray("order")
            WindowSubtitleRule(rule.getBoolean("auto"), (0 until order.length()).map(order::getString), rule.getString("reading"))
        }.getOrNull()
    }
}

internal data class WindowSubtitle(val id: Int, val title: String, val language: String, val codec: String, val external: Boolean, val source: String = "") {
    val picture get() = codec in WindowSubtitles.PICTURES
}

/** Which subtitles the window offers and which one a film starts with; the rules of mpv_video_display.gd. */
internal object WindowSubtitles {
    val PICTURES = setOf("hdmv_pgs_subtitle", "dvd_subtitle")
    private val texts = setOf("subrip", "ass", "ssa", "webvtt", "mov_text", "text", "sami", "microdvd", "subviewer", "ttml")
    private val extensions = listOf("srt", "ass", "ssa", "vtt", "smi", "sami", "sub", "ttml", "sbv")
    private val simplified = setOf("chs", "hans", "sc", "cn", "sg", "zh-hans", "zh-cn", "zh-sg", "简体", "简中", "简体中文", "simplified chinese", "chinese (simplified)", "simplified")
    private val traditional = setOf("cht", "hant", "tc", "tw", "hk", "mo", "zh-hant", "zh-tw", "zh-hk", "zh-mo", "繁体", "繁體", "繁中", "繁體中文", "繁体中文", "traditional chinese", "chinese (traditional)", "traditional")
    private val tags = mapOf("zh" to "zh", "chi" to "zh", "zho" to "zh", "chinese" to "zh", "中文" to "zh", "en" to "en", "eng" to "en", "english" to "en",
        "ja" to "ja", "jp" to "ja", "jpn" to "ja", "japanese" to "ja", "日本語" to "ja", "日语" to "ja")
    // The bibliographic codes of MKV and MP4 files that Java does not know.
    private val codes = mapOf("chi" to "zh", "ger" to "de", "fre" to "fr", "dut" to "nl", "cze" to "cs", "gre" to "el", "rum" to "ro", "slo" to "sk",
        "per" to "fa", "may" to "ms", "ice" to "is", "chs" to "zh-Hans", "cht" to "zh-Hant")
    private val short by lazy { Locale.getISOLanguages().associateBy { runCatching { Locale.forLanguageTag(it).isO3Language }.getOrDefault("") } }

    /** [sources] names the files that were added, by the location mpv has for them. */
    fun read(status: JSONObject, sources: Map<String, String>): List<WindowSubtitle> {
        val rows = status.optJSONArray("subtitles") ?: return emptyList()
        return (0 until rows.length()).map(rows::getJSONObject).map {
            WindowSubtitle(it.getInt("id"), it.optString("title"), it.optString("language"), it.optString("codec"), it.optBoolean("external"),
                sources[it.optString("file")].orEmpty())
        }.filter { it.codec in texts || it.codec in PICTURES }
    }

    /** The track the immersive app was showing; null when it is not here. */
    fun find(choice: WindowSubtitleChoice, tracks: List<WindowSubtitle>): Int? =
        if (choice.source.isEmpty()) choice.id.takeIf { id -> id == 0 || tracks.any { it.id == id && !it.external } }
        else tracks.firstOrNull { it.source == choice.source }?.id

    /** The languages of the settings first; then a file named like the video, the only file, or one in the language of the app. */
    fun automatic(video: String, tracks: List<WindowSubtitle>, rule: WindowSubtitleRule): Int {
        if (!rule.auto) return 0
        tracks.map { it.id to preference(language(it), rule) }.filter { it.second < Int.MAX_VALUE }.minByOrNull { it.second }?.let { return it.first }
        val files = tracks.filter { it.external }
        val stem = video.substringBeforeLast('.').lowercase()
        for (extension in extensions) files.firstOrNull { it.title.lowercase() == "$stem.$extension" }?.let { return it.id }
        if (files.size == 1) return files[0].id
        return files.map { it to rank(language(it), rule.reading) }.filter { it.second > 0 }
            .minWithOrNull(compareBy({ -it.second }, { format(it.first) }))?.first?.id ?: 0
    }
    /** Chinese in the script of the app, then without a script, then in the other one. */
    private fun preference(found: String, rule: WindowSubtitleRule): Int {
        val place = rule.order.indexOf(found.substringBefore('_'))
        if (place < 0) return Int.MAX_VALUE
        return place * 3 + if (!found.startsWith("zh") || !rule.reading.startsWith("zh") || found == rule.reading) 0 else if (found == "zh") 1 else 2
    }
    private fun rank(found: String, wanted: String) = if (found == wanted) 2 else if (found == "zh" && wanted.startsWith("zh")) 1 else 0
    private fun format(track: WindowSubtitle) = extensions.indexOf(track.title.substringAfterLast('.', "").lowercase()).let { if (it < 0) extensions.size else it }

    /** zh_Hans, zh_Hant, zh or a two-letter code, from the track's own tag, its title or the tags at the end of a file name. */
    private fun language(track: WindowSubtitle): String {
        val declared = track.language.trim().lowercase().replace('_', '-')
        val own = if (declared == "und") "" else code(declared).ifEmpty { declared }
        if (own.isNotEmpty() && own != "zh") return own
        val title = track.title.trim().lowercase()
        val parts = title.substringBeforeLast('.').replace(Regex("zh_(?=hans|hant|cn|sg|tw|hk|mo)"), "zh-")
            .split('.', '_', ' ', '[', ']', '(', ')').filter(String::isNotEmpty).takeLast(3).reversed()
        var found = own
        for (part in listOf(title) + parts) {
            val hint = code(part)
            if (hint.isEmpty() || (found == "zh" && !hint.startsWith("zh"))) continue
            if (hint != "zh") return hint
            found = hint
        }
        return found
    }
    private fun code(tag: String): String = when {
        tag in simplified -> "zh_Hans"
        tag in traditional -> "zh_Hant"
        tag in tags -> tags.getValue(tag)
        tag.length !in 2..3 && '-' !in tag -> ""
        else -> tag.substringBefore('-').let { base -> codes[base] ?: short[base] ?: base.takeIf { it in short.values }.orEmpty() }
    }

    fun label(track: WindowSubtitle, number: Int, name: String, locale: Locale): String {
        val title = track.title.trim()
        if (track.external && title.isNotEmpty()) return title
        val code = track.language.trim().lowercase()
        val known = if (code.isEmpty() || code == "und") "" else Locale.forLanguageTag(codes[code] ?: code).let { found ->
            found.getDisplayName(locale).takeUnless { it.isEmpty() || it.equals(found.toLanguageTag(), true) } ?: code
        }
        return when {
            title.isEmpty() -> known.ifEmpty { "$name $number" }
            known.isEmpty() || title.startsWith(known, true) -> title
            else -> "$known · $title"
        }
    }
}

/** The subtitle files of one video, as UTF-8 for mpv. */
internal class WindowSubtitleFiles(private val context: Context, private val video: File?, private val carried: WindowSubtitleChoice?,
                                   private val beside: () -> List<SidecarSubtitles.Track> = { video?.let { film -> SidecarSubtitles.forLocal(film).ifEmpty { SidecarSubtitles.localPictures(film) } }.orEmpty() }, private val used: (String) -> Unit = {}) {
    class Added(val location: String, val title: String)
    private val texts = SubtitleTextSources(SubtitleCharsetDetector::detect).apply { useDescriptors { NativeSubtitleFile.open(context.cacheDir, it) }; usePictures(NativeSubtitleFile.pictures(context.cacheDir)) }
    private val known = HashMap<String, String>() // location -> source
    val sources: Map<String, String> get() = synchronized(known) { HashMap(known) }

    /** The files not handed out yet. Reads storage. */
    fun load(): List<Added> {
        val found = runCatching(beside).getOrDefault(emptyList()).associateByTo(LinkedHashMap()) { it.title }
        val source = carried?.source.orEmpty()
        val encoding = carried?.encoding ?: "auto"
        if (source.isNotEmpty() && source !in found) chosen(source)?.let { found[source] = it }
        return found.mapNotNull { (name, track) ->
            if (name in sources.values) return@mapNotNull null
            runCatching {
                var ready = texts.prepare(track) { extension ->
                    val path = track.location.takeIf { "://" !in it }?.substringBeforeLast('.') ?: return@prepare null
                    listOf(extension, extension.uppercase()).map { File("$path.$it") }.firstOrNull { it.isFile && it.canRead() }?.let { SidecarSubtitles.Track(it.path, it.name) }
                }
                if (name == source && encoding != "auto") runCatching { texts.recode(ready.location, encoding) }.getOrNull()?.let {
                    texts.release(ready.location)
                    ready = it
                }
                synchronized(known) { known[ready.location] = name }
                Added(ready.location, track.title)
            }.onFailure { Log.w("Thru3DWindow", "subtitle file not read: ${it.javaClass.simpleName}") }.getOrNull().also { used(track.location) }
        }
    }

    private fun chosen(source: String): SidecarSubtitles.Track? {
        val stored = DownloadedSubtitleStore.filename(source)
        val file = when {
            stored != null -> File(File(context.noBackupFilesDir, "subtitles"), stored)
            source.startsWith("file://") -> runCatching { SidecarSubtitles.sourceName(source); File(Uri.parse(source).path!!) }.getOrNull()
            video != null && SidecarSubtitles.supportedFile(source) -> File(video.parentFile, source)
            else -> null
        }
        val title = carried?.title.orEmpty()
        return file?.takeIf { it.isFile && it.canRead() }?.let { SidecarSubtitles.Track(it.path, title.ifEmpty { it.name }) }
    }

    fun close() = texts.close()
}
