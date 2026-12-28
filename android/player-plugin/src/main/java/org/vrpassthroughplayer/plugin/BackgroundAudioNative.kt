package org.vrpassthroughplayer.plugin

import android.content.Context
import org.json.JSONObject
import java.io.File

internal enum class AudioValidation {
    PLAYABLE, INVALID, UNSUPPORTED_LAYOUT;

    companion object {
        const val LAYOUT_ERROR = "This audio track can't be played."

        // A missing clock or an unrecognized container is not a layout rejection.
        // Null means the native probe is still waiting for its first output frame.
        fun fromStatus(status: JSONObject): AudioValidation? = when (status.optString("state")) {
            "ready" -> if (status.optDouble("duration", 0.0) > 0) PLAYABLE else INVALID
            "failed" -> if (status.optJSONObject("audio_failure")?.optString("reason").isNullOrEmpty())
                INVALID else UNSUPPORTED_LAYOUT
            "ended" -> INVALID
            else -> null
        }
    }
}

internal object BackgroundAudioNative {
    private val available = try { System.loadLibrary("quest_mpv"); true } catch (_: UnsatisfiedLinkError) { false }
    fun supported() = available
    @JvmStatic external fun open(context: Context, path: String, probe: Boolean, tlsCaFile: String = "",
                                 proxyUrl: String = NetworkProxy.playback.proxyUrlFor(path)): Long
    @JvmStatic external fun status(handle: Long): String
    @JvmStatic external fun control(handle: Long, playing: Boolean, volume: Double, seek: Double): Boolean
    @JvmStatic external fun surround(handle: Long, place: String, folder: String)
    @JvmStatic external fun close(handle: Long)
    /** Where the native player writes the ear responses it reads while playing. */
    fun earsFolder(context: Context): String =
        runCatching { File(context.filesDir, "surround").apply { mkdirs() }.canonicalPath }.getOrDefault("")
    fun validate(context: Context, file: File, cancelled: () -> Boolean) =
        probe(context, file, cancelled) == AudioValidation.PLAYABLE

    fun probe(context: Context, file: File, cancelled: () -> Boolean): AudioValidation {
        if (!available) return AudioValidation.INVALID
        val handle = open(context, file.path, true)
        if (handle == 0L) return AudioValidation.INVALID
        try {
            val deadline = System.nanoTime() + 10_000_000_000L
            while (!cancelled() && System.nanoTime() < deadline) {
                AudioValidation.fromStatus(JSONObject(status(handle)))?.let { return it }
                Thread.sleep(20)
            }
            return AudioValidation.INVALID
        } finally { close(handle) }
    }
}
