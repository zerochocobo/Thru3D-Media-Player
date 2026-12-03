package org.vrpassthroughplayer.plugin

import org.json.JSONObject
import java.net.URI
import java.util.Locale

/** Filename only selects a bounded header inspection; it never proves MVC. */
internal object TsMvcPreflight {
    data class Result(val width: Int, val height: Int)
    fun candidate(vararg locations: String): Boolean = locations.any { location ->
        val path = runCatching { URI(location).path }.getOrNull() ?: location.substringBefore('?').substringBefore('#')
        path.lowercase(Locale.ROOT).let { it.endsWith(".mts") || it.endsWith(".m2ts") || it.endsWith(".ts") }
    }
    /** Any failure, and any stream the decoder was not proven on, keeps ordinary playback. */
    fun inspect(probe: () -> String, failed: (Throwable) -> Unit, unsupported: (String) -> Unit = {}): Result? =
        runCatching { parse(probe(), unsupported) }.onFailure(failed).getOrNull()
    fun parse(json: String, unsupported: (String) -> Unit = {}): Result? {
        val value = JSONObject(json)
        if (!value.getBoolean("mvc")) {
            if (value.optBoolean("present")) unsupported(value.optString("reason"))
            return null
        }
        return Result(value.getInt("width"), value.getInt("height")).also {
            require(it.width in 2..3840 && it.width % 2 == 0 && it.height in 1..1080)
        }
    }
}
