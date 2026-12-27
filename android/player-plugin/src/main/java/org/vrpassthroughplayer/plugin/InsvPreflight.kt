package org.vrpassthroughplayer.plugin

import org.json.JSONObject

/** Insta360 originals (.insv, and the camera's low-resolution .lrv) and DJI's (.osv): both lenses stitched while playing. */
internal object InsvPreflight {
    /** [preview]: the .lrv plays in place of its original. [twoFiles]: each lens came from its own file. */
    data class Film(val handle: Long, val panoramaWidth: Int, val camera: String, val tenBit: Boolean,
                    val twoTracks: Boolean, val canSteady: Boolean, val preview: Boolean = false, val twoFiles: Boolean = false,
                    /** [preview] plays because the other lens's file is not there. */
                    val lensMissing: Boolean = false)
    class Refused(val reason: String, val detail: String) : Exception("$reason: $detail")

    fun candidate(vararg names: String): Boolean = names.any { name ->
        name.substringBefore('?').substringBefore('#').lowercase().let { it.endsWith(".insv") || it.endsWith(".lrv") || it.endsWith(".osv") }
    }
    /** What the viewer is told names the camera's maker. */
    fun dji(name: String): Boolean = name.substringBefore('?').endsWith(".osv", true)

    private val renamedName = Regex("""(?i)^(VID_\d{8}_\d{6}_\d\d_\d+|CAM_\d{14}_\d{4}_D(_\d+)?)\.(mp4|mov)$""")
    /** A media server or drive that ignores .insv or .osv may hold an original renamed to .mp4. The camera names its flat
     * clips the same way, so such a file is only looked into, and plays as any other when it is not a recording. */
    fun renamed(name: String) = renamedName.matches(name)

    fun parse(json: String): Film {
        val value = JSONObject(json)
        val handle = value.optLong("handle")
        if (handle <= 0) throw Refused(value.optString("reason", "unreadable"), value.optString("detail"))
        val width = value.getInt("panorama_width")
        require(width in 512..16384) { "Panorama size $width" }
        return Film(handle, width, value.optString("camera"), value.optBoolean("ten_bit"), value.optBoolean("two_tracks"), value.optBoolean("can_steady"),
            twoFiles = value.optBoolean("two_files"))
    }

    /** What the player reports for a refusal. A film that cannot be stitched is never shown as raw lens pictures. */
    fun failure(refused: Refused, remote: Boolean, dji: Boolean = false) = PlaybackFailure(when (refused.reason) {
        "unreadable" -> if (remote) "stream_interrupted" else "unknown_format"
        "second_decoder" -> if (dji) "osv_decoder" else "insv_decoder"
        else -> if (dji) "osv_unsupported" else when (refused.reason) {
            "one_lens" -> "insv_one_lens"
            "other_unreadable" -> if (remote) "stream_interrupted" else "insv_one_lens"
            else -> "insv_unsupported"
        }
    }, "parsing", refused.message.orEmpty())

    private val original = Regex("""(?i)^VID_(\d{8}_\d{6})_(\d\d)_(\d+)\.(insv|mp4|mov)$""")
    private val previewName = Regex("""(?i)^LRV_(\d{8}_\d{6})_\d\d_(\d+)\.(lrv|insv)$""")
    /** Whether [name] is the preview the camera wrote beside the original [of]. */
    fun previewOf(of: String, name: String): Boolean {
        val film = original.matchEntire(of)?.groupValues ?: return false
        val preview = previewName.matchEntire(name)?.groupValues ?: return false
        return film[1] == preview[1] && film[3] == preview[2]
    }
    /** ONE X2, X3 and ONE RS write each lens to its own file, alike but for 00 and 10 in the name: the other
     * file's name, or null when [name] is not one of the two. A camera with both lenses in one file names it 00. */
    fun otherLens(name: String): String? {
        val part = original.matchEntire(name)?.groups?.get(2) ?: return null
        val other = when (part.value) { "00" -> "10"; "10" -> "00"; else -> return null }
        return name.replaceRange(part.range, other)
    }
    /** 8UCFP6QF, VDJC72EW: what was looked for when the other lens stayed missing. Counts and yes or no, never a name. */
    fun lensSearch(name: String, names: Collection<String>): String {
        val other = otherLens(name)
        fun said(yes: Boolean) = if (yes) "yes" else "no"
        return "camera's name ${said(other != null)}, other listed ${said(other != null && names.any { it.equals(other, true) })}, " +
            "insv beside ${names.count { it.endsWith(".insv", true) && !it.equals(name, true) }} of ${names.size}"
    }
    /** The file of the second lens. It has no calibration: the film is the other file, with this one beside it. */
    fun secondLens(name: String): Boolean = original.matchEntire(name)?.groupValues?.get(2) == "10"
    /** Names a folder leaves out: the second lens's file and the camera's preview, beside the original they belong to.
     * The first-generation headsets keep the preview: on them it is the lighter choice when the original stutters. */
    fun hidden(names: Collection<String>, keepPreviews: Boolean = firstGeneration): Set<String> {
        fun insv(name: String) = name.endsWith(".insv", true)
        val films = names.filter { it.startsWith("VID_", true) && insv(it) }
        if (films.isEmpty()) return emptySet()
        val listed = films.mapTo(HashSet()) { it.lowercase() }
        val second = films.filter { secondLens(it) && otherLens(it)!!.lowercase() in listed }
        if (keepPreviews) return second.toSet()
        val parts = films.mapNotNull { original.matchEntire(it)?.groupValues }
        val recorded = parts.mapTo(HashSet()) { it[1] to it[3] }
        // A preview named .insv belongs to a camera with a file per lens: without both files it is what plays.
        val whole = second.mapNotNullTo(HashSet()) { original.matchEntire(it)?.groupValues?.let { part -> part[1] to part[3] } }
        return names.filterTo(second.toHashSet()) { name -> name.startsWith("LRV_", true) &&
            previewName.matchEntire(name)?.groupValues?.let { (it[1] to it[2]) in if (insv(name)) whole else recorded } == true }
    }
    /** The preview of [name] among the files beside it. */
    fun preview(name: String, names: Collection<String>): String? = names.firstOrNull { previewOf(name, it) }

    /** The XR2 Gen 1 headsets (Quest 2, Quest Pro, PICO Neo3, PICO 4), as mpv_source.cpp tells them. */
    val firstGeneration: Boolean by lazy {
        runCatching { Class.forName("android.os.SystemProperties").getMethod("get", String::class.java)
            .invoke(null, "ro.board.platform") as? String }.getOrNull() == "kona"
    }

    /** The width the panorama is drawn at: the lenses' own detail, within the output setting. The same on every
     * headset (user, 2026-12-23: limit one only once it is reported); a Quest 2 draws an X6 at 7680 at its full
     * rate. [layer]: on the compositor's surface; the eye buffers keep several frames and show less detail. */
    fun outputWidth(panorama: Int, cap: Int, layer: Boolean): Int {
        val room = if (layer) 7680 else 5120
        return minOf(panorama, room, if (cap > 0) maxOf(cap, 1024) else room) / 8 * 8
    }
}

/** The files beside an Insta360 recording, as the source it is played from keeps them. [names] and [open] block. */
internal class InsvFolder(val name: String, private val list: () -> Collection<String>, private val opener: (String) -> SidecarAudio.Track?) {
    /** May leave files out: a drive's folder is known a page at a time, a media server's not at all. */
    val names: Collection<String> by lazy {
        runCatching(list).onFailure { note("Folder not listed", it) }.getOrDefault(emptyList())
    }
    /** Where [file] can be read, for as long as the film is open; null when it is not there. */
    fun open(file: String): SidecarAudio.Track? =
        runCatching { opener(file) }.onFailure { note("File beside it not opened", it) }.getOrNull()
    private fun note(what: String, error: Throwable) { runCatching { android.util.Log.w("QuestInsv", "$what: ${error.javaClass.simpleName}") } }
}
