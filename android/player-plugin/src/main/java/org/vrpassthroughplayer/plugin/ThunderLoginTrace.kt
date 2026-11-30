package org.vrpassthroughplayer.plugin

import java.net.URI

/** Thunder verification steps for exported diagnostics. Addresses keep scheme,
 * host, path and parameter names only: values (tokens, keys, accounts) never appear. */
internal object ThunderLoginTrace {
    private val name = Regex("[A-Za-z0-9_.-]{1,32}")
    private val pathCharacters = Regex("[^A-Za-z0-9_./-]")
    @Volatile private var last = ""

    fun record(event: String, url: String? = null) {
        val line = "thunder_login $event" + if (url == null) "" else " ${describe(url)}"
        // onLoadRequest, onLocationChange and onPageStart repeat the same address.
        if (line == last) return
        last = line
        CloudRequestTrail.record(line)
    }

    fun describe(raw: String?): String {
        if (raw.isNullOrEmpty()) return "url=none"
        val uri = runCatching { URI(raw) }.getOrNull() ?: return "url=unparsable scheme=" + scheme(raw)
        if (uri.isOpaque) return "url=${scheme(raw)}:opaque"
        val path = pathCharacters.replace(uri.rawPath.orEmpty(), "_").take(96)
        return "url=${uri.scheme ?: "-"}://${uri.host ?: "-"}$path q=${keys(uri.rawQuery)} f=${keys(uri.rawFragment)}"
    }

    private fun scheme(raw: String) = raw.substringBefore(':', "").lowercase().takeIf { it.matches(Regex("[a-z][a-z0-9+.-]{0,23}")) } ?: "-"
    private fun keys(raw: String?): String = raw.orEmpty().split('&').mapNotNull { part ->
        part.substringBefore('=').takeIf { it.matches(name) }
    }.take(12).joinToString(",").ifEmpty { "-" }
}
