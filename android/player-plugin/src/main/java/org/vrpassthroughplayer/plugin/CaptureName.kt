package org.vrpassthroughplayer.plugin

import android.content.ContentResolver
import android.net.Uri
import android.os.Environment
import android.provider.MediaStore
import org.json.JSONObject
import java.io.File
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

/** What a saved screenshot, recording or loop clip is called: the film, then the time in it, so that everything kept
 * of one film sorts together and in its order. A film that must not be named gives the date instead. */
internal object CaptureName {
    const val LONGEST = 228 // bytes: 240 with a number behind it and the extension
    private val extension = Regex("""(?i)\.(?:iso|ifo|vob|strm|m3u8|${DlnaClient.VIDEO_EXTENSIONS.joinToString("|")})$""")

    // The layouts media_naming.gd reads from a name. Left on one eye or a flat view, they make players split or bend it.
    private const val STEREO = "full[-_ ]?sbs|lrf?|sbsf?|hsbs|3dhf?|3d|half[-_ ]?sbs|left[-_ ]*(?:by[-_ ]*)?right|(?:half[-_ ]*)?side[-_ ]*by[-_ ]*side" +
        "|rlf?|full[-_ ]?(?:tb|ou)|tbf?|ouf?|3dvf?|hou|htb|top[-_ ]*(?:by[-_ ]*)?bottom|(?:half[-_ ]*)?over[-_ ]*under|half[-_ ]?(?:ou|tb)|btf?" +
        "|fs3d|frame[-_ ]*seq(?:uential)?(?:[-_ ]*3d)?"
    private const val SPHERE = "180|vr180|180x180|360|vr360|fisheye(?:\\d{3})?|f180|180f|rf52|mkx200|mkx220|mkx22|vrca220|eac"
    private val oneEye = marks(STEREO)
    private val flatView = marks("$STEREO|$SPHERE")
    private fun marks(words: String) = Regex("(?i)(^|[_\\-\\s.\\[\\]()])(?:$words)(?=$|[_\\-\\s.\\[\\]()])")

    /** [kind] only names a film without a [source]. [view] is what was taken of the picture, null for all of it;
     * [endUs] is null for a single picture. [longest], in bytes, is for a folder too deep for a whole name. */
    fun base(kind: String, source: String, view: CaptureView?, startUs: Long, endUs: Long?, now: Date, longest: Int = LONGEST): String {
        if (source.isBlank()) return kind + "_" + SimpleDateFormat("yyyyMMdd_HHmmss_SSS", Locale.ROOT).format(now)
        val rest = "_" + range(startUs, endUs) + eye(view)
        return ClipExportName.portable(film(source, view), (longest - bytes(rest)).coerceIn(SHORTEST, 160)) + rest
    }

    /** As [request] wants it: by its rule, or as above without one. A film that must not be named has no rule either. */
    fun base(kind: String, request: JSONObject, mode: JSONObject, view: CaptureView?, startUs: Long, endUs: Long?, now: Date,
             source: String = request.optString("source_name"), longest: Int = LONGEST): String {
        val rule = CaptureRule.parse(request.optJSONObject("name_rule"))
        if (rule == null || source.isBlank()) return base(kind, source, view, startUs, endUs, now, longest)
        val said = said(kind, request, mode, view, startUs, endUs, now, rule.text)
        val eye = eye(view).removePrefix("_")
        val all = rule.parts.filter { part ->
            said.getValue(part).isNotBlank() && !(part == CaptureRule.TITLE && CaptureRule.NAME in rule.parts && said[part] == said[CaptureRule.NAME])
        }.ifEmpty { listOf(CaptureRule.NAME) }
        val films = all.filter { it in FILMS }
        // Only the film gives way where a name grows too long: times and the viewer's own words stay whole.
        val room = longest - (all - films.toSet()).sumOf { bytes(said.getValue(it)) } - all.size - bytes(eye)
        return (all.map { if (it in FILMS) ClipExportName.portable(said.getValue(it), (room / films.size).coerceIn(SHORTEST, 160)) else said.getValue(it) } + eye)
            .filter { it.isNotEmpty() }.joinToString(rule.gap).trim(' ', '.')
    }

    /** What each part of a rule stands for here. */
    fun said(kind: String, request: JSONObject, mode: JSONObject, view: CaptureView?, startUs: Long, endUs: Long?, now: Date, text: String) = mapOf(
        CaptureRule.NAME to ClipExportName.portable(film(request.optString("source_name"), view)),
        CaptureRule.TITLE to ClipExportName.portable(film(request.optString("title").ifBlank { request.optString("source_name") }, view)),
        CaptureRule.TIME to range(startUs, endUs),
        CaptureRule.DATE to SimpleDateFormat("yyyyMMdd", Locale.ROOT).format(now),
        CaptureRule.CLOCK to SimpleDateFormat("HHmmss", Locale.ROOT).format(now),
        CaptureRule.KIND to kind,
        CaptureRule.LAYOUT to layout(view?.mode ?: mode, request.optString("packing"), endUs == null),
        CaptureRule.TEXT to text)

    private const val SHORTEST = 8 // bytes left of a film's name, whatever else is asked for
    private val FILMS = setOf(CaptureRule.NAME, CaptureRule.TITLE)
    private fun bytes(text: String) = text.toByteArray(Charsets.UTF_8).size
    private fun range(startUs: Long, endUs: Long?): String {
        val start = startUs.coerceAtLeast(0)
        return ClipExportName.time(start) + (if (endUs == null) "" else "--" + ClipExportName.time(endUs.coerceAtLeast(start)))
    }
    private fun eye(view: CaptureView?) = if (view == null || view.look != null) "" else view.suffix
    private fun film(source: String, view: CaptureView?): String {
        val film = source.substringAfterLast('/').substringAfterLast('\\').replace(extension, "")
        return if (view == null) film else unmarked(film, if (view.look == null) oneEye else flatView)
    }

    /** How the saved picture is laid out, in words media_naming.gd and other players read. [packing] is how a file keeps
     * its eyes apart, in alternate frames or layers; a still of such a film shows one of them. */
    private fun layout(mode: JSONObject, packing: String, still: Boolean): String {
        val across = when (mode.optInt("geometry")) { 1 -> "180"; 2 -> "FISHEYE" + mode.optInt("fisheye_fov", 180); 3 -> "360"; else -> "" }
        val stacked = mode.optBoolean("top_bottom")
        val swapped = if (!mode.optBoolean("swap_eyes")) "" else if (stacked) "BT" else "RL"
        val eyes = when {
            !mode.optBoolean("stereo_sbs") || packing.isNotEmpty() && still -> ""
            packing.isNotEmpty() -> packing
            across.isNotEmpty() -> swapped.ifEmpty { if (stacked) "TB" else "LR" }
            else -> (if (mode.optBoolean("stereo_half")) "Half" else "Full") + (if (stacked) "-TB" else "-SBS") + (if (swapped.isEmpty()) "" else "_$swapped")
        }
        return listOf(across, eyes).filter { it.isNotEmpty() }.joinToString("_").ifEmpty { "2D" }
    }

    /** What a rule would call a screenshot and a recording, and what each part of it stands for: for the settings page.
     * [json] holds the two requests as they would be sent. */
    fun examples(json: String, now: Date = Date()): String = runCatching {
        val asked = JSONObject(json)
        val result = JSONObject()
        for ((kind, extension) in listOf("screenshot" to "jpg", "recording" to "mkv")) {
            val request = asked.getJSONObject(kind)
            val mode = CaptureFormat.clean(request.getJSONObject("mode"), allowFlat = true)
            val view = CaptureView.parse(request, mode)
            // Eyes a file keeps apart are not cut out of a recording.
            val kept = if (kind == "recording" && view?.cut == null) null else view
            val until = if (kind == "recording") request.getLong("end_us") else null
            result.put(kind, base(kind, request, mode, kept, request.getLong("start_us"), until, now) + ".$extension")
            if (until == null) result.put("parts", JSONObject(said(kind, request, mode, kept, request.getLong("start_us"), null, now,
                CaptureRule.parse(request.optJSONObject("name_rule"))?.text.orEmpty()).toMap()))
        }
        result.toString()
    }.getOrDefault("{}")

    private fun unmarked(film: String, marks: Regex): String {
        // An opening bracket stays for the words behind the mark, and goes with its pair when there are none.
        val rest = film.replace(marks) { it.groupValues[1].takeIf { edge -> edge == "[" || edge == "(" }.orEmpty() }
        if (rest == film) return film
        return rest.replace(Regex("""\[[_\-\s.]*]|\([_\-\s.]*\)"""), "").replace(Regex("""([\[(])[_\-\s.]+"""), "$1")
            .replace(Regex("""\s{2,}"""), " ").trim(' ', '.', '_', '-')
    }

    /** [base] or the first number behind it that nothing is called by: _2, _3. Rules without a time give many files one
     * name, so this does not ask for each of them; where some in between are gone, any free number will do. */
    fun free(base: String, taken: (String) -> Boolean): String {
        fun name(number: Int) = if (number == 1) base else "${base}_$number"
        if (!taken(base)) return base
        var last = 1
        var next = 2
        while (taken(name(next))) { last = next; next *= 2 }
        while (next - last > 1) {
            val middle = (last + next) / 2
            if (taken(name(middle))) last = middle else next = middle
        }
        return name(next)
    }

    fun taken(resolver: ContentResolver, collection: Uri, directory: String, name: String): Boolean =
        File(File(Environment.getExternalStorageDirectory(), directory), name).exists() ||
            resolver.query(collection, arrayOf(MediaStore.MediaColumns._ID),
                "${MediaStore.MediaColumns.DISPLAY_NAME}=? AND ${MediaStore.MediaColumns.RELATIVE_PATH} IN (?,?)",
                arrayOf(name, directory, "$directory/"), null)?.use { it.count > 0 } == true

    /** The name the file really got: the system numbers one of its own accord when it knows of another by that name. */
    fun published(resolver: ContentResolver, uri: Uri): String? = runCatching {
        resolver.query(uri, arrayOf(MediaStore.MediaColumns.DISPLAY_NAME), null, null, null)?.use { if (it.moveToFirst()) it.getString(0) else null }
    }.getOrNull()
}
