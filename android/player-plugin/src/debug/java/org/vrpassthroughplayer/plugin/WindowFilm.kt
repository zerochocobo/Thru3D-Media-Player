package org.vrpassthroughplayer.plugin

import org.json.JSONObject
import java.io.File

/** The film that moves with a switch between the immersive app and the window, either way.
 *  [open] is false when it was no longer on screen: only its position is worth keeping. */
internal data class WindowFilm(
    val uri: String, val name: String, val positionMs: Long, val durationMs: Long = 0, val playing: Boolean = false,
    val layout: WindowLayout? = null, val half: Boolean? = null, val audio: Int = 0, val remember: Boolean = true,
    val open: Boolean = true, val subtitle: WindowSubtitleChoice? = null, // null: whoever opens it decides
    val depth: Boolean? = null, // 2D to 3D, the same
) {
    fun json(): String = JSONObject().put("uri", uri).put("name", name).put("position_ms", positionMs).put("duration_ms", durationMs)
        .put("playing", playing).put("remember", remember).put("open", open)
        .apply { subtitle?.let { put("subtitle", it.json()) }; depth?.let { put("depth", it) } }.toString()

    /** One film, read once. The immersive app may still have to start before it can read this. */
    fun leave(directory: File, now: Long) {
        val part = File(directory, "$FILE.tmp")
        part.writeText(JSONObject(json()).put("at", now).toString())
        part.renameTo(File(directory, FILE))
    }

    companion object {
        private const val FILE = "window_film.json"
        private const val FRESH_MS = 120_000L

        /** What quest_hybrid.gd sends along; null without a film. */
        fun parse(text: String?): WindowFilm? = runCatching {
            val film = JSONObject(text.orEmpty())
            WindowFilm(film.getString("uri").also { require(it.startsWith("file://")) }, film.getString("name"),
                film.optLong("position_ms").coerceAtLeast(0), film.optLong("duration_ms").coerceAtLeast(0), film.optBoolean("playing"),
                WindowLayout.entries.getOrNull(film.optInt("layout", -1)), if (film.has("half")) film.getBoolean("half") else null,
                film.optInt("audio").coerceAtLeast(0), film.optBoolean("remember", true), film.optBoolean("open", true),
                WindowSubtitleChoice.parse(film.optJSONObject("subtitle")), if (film.has("depth")) film.getBoolean("depth") else null)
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
