package org.vrpassthroughplayer.plugin

import org.json.JSONArray
import org.json.JSONObject
import java.io.File

/** The window supplies decoder samples; MediaServerPlaybackReporter owns the network interval.
 * Stop uses the last sample already delivered, even if a seek or a stream restart is in flight. */
internal class WindowProgress(private val uri: String, private val token: String) {
    private var seek = 0L
    var confirmedMs: Long? = null
        private set
    private var previousPaused = false
    private var previousSeek = 0L

    fun resume(listed: Long, recent: WindowFilm.Passed?): Long {
        // The list stays open while a film plays. A second click should use the newer position.
        if (recent == null) return listed
        return if (recent.positionMs >= recent.durationMs - 1000L) 0L else recent.positionMs
    }

    fun seeking() { seek++ }

    fun sample(status: JSONObject, pending: Boolean): JSONObject? {
        val state = status.optString("state")
        if (pending || status.optBoolean("buffering") || state != "playing" && state != "paused" && state != "ended") return null
        val seconds = status.optDouble("position", -1.0)
        if (!seconds.isFinite() || seconds < 0) return null
        val position = (seconds * 1000).toLong()
        val paused = state != "playing"
        if (confirmedMs == position && previousPaused == paused && previousSeek == seek) return null
        confirmedMs = position
        previousPaused = paused
        previousSeek = seek
        return JSONObject().put("action", "state").put("token", token).put("uri", uri)
            .put("position_ms", position).put("paused", paused).put("can_seek", true).put("seek", seek)
    }

    fun stop(): JSONObject = JSONObject().put("action", "stop").put("token", token)
}

/** The film that moves with a switch between the immersive app and the window, either way.
 *  [open] is false when it was no longer on screen: only its position is worth keeping. */
internal data class WindowFilm(
    val uri: String, val name: String, val positionMs: Long, val durationMs: Long = 0, val playing: Boolean = false,
    val layout: WindowLayout? = null, val half: Boolean? = null, val audio: Int = 0, val remember: Boolean = true,
    val open: Boolean = true, val subtitle: WindowSubtitleChoice? = null, // null: whoever opens it decides
    val depth: Boolean? = null, // 2D to 3D, the same
    val strength: Float? = null, // of 2D to 3D, chosen in the window
    val passed: List<Passed> = emptyList(), // the films shown before it in the window
    val packed: WindowLayout? = null, // [layout], also where the right eye comes first
    val paired: Boolean = false, // [layout] is how the decoder there joined two views; the file itself holds no such picture
    val sequential: Boolean? = null, // its frames alternate between the eyes; null: nobody looked
    val swapped: Boolean = false, // with the right eye first, of those only
) {
    data class Passed(val uri: String, val positionMs: Long, val durationMs: Long)

    fun json(): String = JSONObject().put("uri", uri).put("name", name).put("position_ms", positionMs).put("duration_ms", durationMs)
        .put("playing", playing).put("remember", remember).put("open", open)
        .apply { subtitle?.let { put("subtitle", it.json()) }; depth?.let { put("depth", it) }; strength?.let { put("depth_strength", it.toDouble()) }
            if (passed.isNotEmpty()) put("passed", JSONArray(passed.map { JSONObject().put("uri", it.uri).put("position_ms", it.positionMs).put("duration_ms", it.durationMs) })) }.toString()

    /** One film, read once. The immersive app may still have to start before it can read this. */
    fun leave(directory: File, now: Long) {
        val part = File(directory, "$FILE.tmp")
        part.writeText(JSONObject(json()).put("at", now).toString())
        part.renameTo(File(directory, FILE))
    }

    companion object {
        private const val FILE = "window_film.json"
        private const val FRESH_MS = 120_000L
        private val schemes = setOf("file", "smb", "cloud", "medialib", "http") // http: a DLNA server's film
        /** Both sides can open it by this address. */
        fun carries(uri: String) = uri.substringBefore("://", "") in schemes && !uri.startsWith("cloud://hidden115-")

        /** What quest_hybrid.gd sends along; null without a film. */
        fun parse(text: String?): WindowFilm? = runCatching {
            val film = JSONObject(text.orEmpty())
            WindowFilm(film.getString("uri").also { require(carries(it)) }, film.getString("name"),
                film.optLong("position_ms").coerceAtLeast(0), film.optLong("duration_ms").coerceAtLeast(0), film.optBoolean("playing"),
                WindowLayout.entries.getOrNull(film.optInt("layout", -1)), if (film.has("half")) film.getBoolean("half") else null,
                film.optInt("audio").coerceAtLeast(0), film.optBoolean("remember", true), film.optBoolean("open", true),
                WindowSubtitleChoice.parse(film.optJSONObject("subtitle")), if (film.has("depth")) film.getBoolean("depth") else null,
                film.optDouble("depth_strength").takeIf(Double::isFinite)?.toFloat(),
                film.optJSONArray("passed")?.let { rows -> (0 until rows.length()).map(rows::getJSONObject).map { Passed(it.getString("uri"), it.optLong("position_ms"), it.optLong("duration_ms")) } }.orEmpty(),
                WindowLayout.entries.getOrNull(film.optInt("packed", -1)), film.optBoolean("paired"),
                if (film.has("sequential")) film.getBoolean("sequential") else null, film.optBoolean("swapped"))
        }.getOrNull()

        /** Empty without one. A switch that never arrived must not start a film much later. */
        fun take(directory: File, now: Long): String {
            val file = File(directory, FILE)
            if (!file.isFile) return ""
            val text = runCatching { file.readText() }.getOrDefault("")
            file.delete()
            val film = parse(text) ?: return ""
            val age = now - JSONObject(text).optLong("at")
            return film.copy(open = film.open && age in 0..FRESH_MS).json()
        }
    }
}
