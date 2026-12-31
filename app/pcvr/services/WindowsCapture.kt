package org.vrpassthroughplayer.plugin

import org.json.JSONArray
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.io.File
import java.util.Base64
import java.util.Date

/** What a saved picture or clip is called and marked with. The names are the headset's own (CaptureName); here they are
 * looked for in a folder instead of Android's gallery. */
internal object WindowsCapture {
    private val CLIPS = listOf("mp4", "mkv")
    private const val PATH = 259 // Characters. Explorer and most players open nothing longer.
    private const val NUMBERED = 9 // "_9999" and the extension.

    /** {mode, chunk, base, record} for a [q] as the player asks for it, or {exists}: the file this very loop is in already.
     * With one eye or the view ahead also what the film program is to do: {cut} as [CaptureView.cut], {look, size}. {both_eyes}
     * and {other_eye} say what is kept instead where a film's eyes are not halves of its picture.
     * New files go to folder. Older ones lie in home, among the player's own data: {older} says the clip was found there. */
    fun plan(q: JSONObject): JSONObject {
        val request = q.getJSONObject("request")
        val folder = File(q.getString("folder"))
        val home = File(q.getString("home"))
        val asked = request.getString("kind")
        val picture = asked == "screenshot"
        val layout = CaptureFormat.clean(request.getJSONObject("mode"), true)
        val wanted = CaptureView.parse(request, layout)
        val view = wanted?.takeIf { it.cut != null || it.look != null }
        // One eye of a film with a second stream for the other: what is saved is flat, whatever is on show.
        if (q.optBoolean("one_eye")) layout.put("stereo_sbs", false).put("top_bottom", false).put("stereo_half", false).put("swap_eyes", false)
        val mode = view?.mode ?: layout
        val out = JSONObject().put("mode", mode.toString())
        view?.cut?.let { out.put("cut", JSONArray(it.toList())) }
        view?.look?.let { look ->
            val eye = q.getJSONArray("size").let { view.region(it.getInt(0), it.getInt(1)) }
            out.put("look", JSONArray(look.toList())).put("size", JSONArray(view.lookSize(eye[2], eye[3]).toList()))
                .put("lens", JSONArray(listOf(layout.getInt("geometry"), layout.getInt("fisheye_fov"))))
        }
        if (wanted?.otherEye == true && q.optBoolean("one_eye")) out.put("other_eye", true)
        else if (wanted != null && view == null && !q.optBoolean("one_eye")) out.put("both_eyes", true)
        if (picture) {
            // The shared encoder emits the same chunk for any PNG IHDR.
            // Supply just the prefix, then splice the chunk after the real IHDR.
            val prefix = Base64.getDecoder().decode("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwC")
            val bytes = ByteArrayOutputStream()
            CaptureFormat.png(prefix.inputStream(), bytes, mode)
            out.put("chunk", Base64.getEncoder().encodeToString(bytes.toByteArray().copyOfRange(33, bytes.size())))
        }
        val from = request.optLong(if (picture) "position_us" else "start_us")
        val until = if (picture) null else request.getLong("end_us")
        val kind = if (asked == "live_clip") "recording" else asked
        val now = Date()
        val base = fitting(PATH - NUMBERED - folder.absolutePath.length - 1, kind, now) { longest ->
            CaptureName.base(kind, request, layout, view, from, until, now, longest = longest)
        }
        val film = request.optString("source_name")
        if (until != null && request.has("loop_id") && film.isNotBlank()) {
            // The same range again is the same clip: known by the usual name, before this with a mark of the program,
            // and by a record where the viewer's own rule makes the names.
            val rule = CaptureRule.parse(request.optJSONObject("name_rule"))
            val known = if (rule == null) listOfNotNull(base, if (view == null) "pcvr-clip-" + ClipExportName.base(film, from, until) else null).flatMap { name -> CLIPS.map { "$name.$it" } }
                else SavedClips.key(film, request.optString("title"), from, until, view?.suffix.orEmpty(), rule).let { out.put("record", it); listOfNotNull(records(home).find(it)) }
            for (place in listOf(folder, home)) known.firstOrNull { File(place, it).length() > 0 }
                ?.let { name -> return JSONObject().put("exists", name).put("older", place == home).also { found ->
                    for (told in listOf("both_eyes", "other_eye")) if (out.has(told)) found.put(told, true)
                } }
        }
        val extensions = if (picture) listOf("png") else CLIPS
        return out.put("base", CaptureName.free(base) { name -> extensions.any { File(folder, "$name.$it").exists() } })
    }

    fun saved(q: JSONObject): JSONObject {
        records(File(q.getString("home"))).add(q.getString("record"), q.getString("name"))
        return JSONObject().put("noted", true)
    }

    private fun records(home: File) = SavedClips(File(home, "saved_clips.json"))

    /** In a deep folder the film's name gives way first; where that is not enough the date has to do, as nothing may be lost over its name. */
    private fun fitting(room: Int, kind: String, now: Date, name: (Int) -> String): String {
        var longest = CaptureName.LONGEST
        while (true) {
            val made = name(longest)
            if (made.length <= room) return made
            if (longest <= 1) return CaptureName.base(kind, "", null, 0, null, now)
            longest = (longest - (made.length - room)).coerceAtLeast(1)
        }
    }
}
