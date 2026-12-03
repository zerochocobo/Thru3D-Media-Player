package org.vrpassthroughplayer.plugin

import org.json.JSONObject
import java.util.Locale

/** Frame-sequential 3D: both eyes alternate in one ordinary video track. The native preflight measures
 * the file's frame grid; this turns it into the pairing filter's description. Nothing here decides that
 * a file is frame-sequential: the owner asks (the viewer's choice, the file's name or its own tag). */
internal object FrameSequentialPreflight {
    /** width, height: the paired picture, both eyes side by side. spec: the filter's frame grid. */
    data class Result(val width: Int, val height: Int, val spec: String, val tagged: Boolean, val rightFirst: Boolean)
    /** Any failure, and any file the pairing route does not cover, keeps ordinary playback. */
    fun inspect(probe: () -> String, failed: (Throwable) -> Unit, unsupported: (String) -> Unit = {}): Result? =
        runCatching { parse(probe(), unsupported) }.onFailure(failed).getOrNull()
    fun parse(json: String, unsupported: (String) -> Unit = {}): Result? {
        val value = JSONObject(json)
        if (!value.getBoolean("usable")) {
            unsupported(value.optString("reason"))
            return null
        }
        val width = value.getInt("width"); val height = value.getInt("height")
        val rate = value.getInt("fps_num"); val scale = value.getInt("fps_den")
        val startUs = value.getLong("start_us")
        val right = when (value.getString("first")) { "left" -> false; "right" -> true; else -> error("Unknown eye order") }
        require(width in 2..1920 && width % 2 == 0 && height in 2..1088)
        // Both eyes together: 24 to 240 pictures a second covers every frame-sequential delivery.
        require(rate > 0 && scale > 0 && rate.toLong() >= scale * 10L && rate.toLong() <= scale * 240L)
        require(startUs > -3_600_000_000L && startUs < 360_000_000_000L)
        val spec = String.format(Locale.ROOT, "start=%.6f:fps=%d/%d:first=%s", startUs / 1e6, rate, scale, if (right) "right" else "left")
        return Result(width * 2, height, spec, value.optBoolean("tagged"), right)
    }
}
