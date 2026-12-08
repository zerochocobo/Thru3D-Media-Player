package org.vrpassthroughplayer.plugin

import java.net.URI
import java.net.URLDecoder

/** Navigation policy for the user-facing browser, separate from supported video extractors. */
internal object WebBrowserAddress {
    fun normalize(input: String): String? {
        val text = halfWidth(input.trim())
        if (text.isEmpty() || text.length > 4096 || text.any { it.isISOControl() }) return null
        val value = if (text.contains("://")) text else if (LOCAL.containsMatchIn(text)) "http://$text" else "https://$text"
        return runCatching {
            val uri = URI(value)
            if (uri.scheme.lowercase() !in setOf("http", "https") || uri.host.isNullOrBlank() ||
                uri.rawUserInfo != null || uri.port < -1 || uri.port > 65535) return null
            uri.toASCIIString().takeIf { it.length <= 4096 }
        }.getOrNull()
    }

    /** Scheme, host and port, with the mark that ends them. */
    private val ORIGIN = Regex("^(?:[A-Za-z][A-Za-z0-9+.-]*[:：][/／]{2})?[^/／?？#＃]*[/／?？#＃]?")
    /** Home servers (Emby, a NAS) answer plain HTTP: a bare private address typed without a scheme uses it. */
    private val LOCAL = Regex("""^(?:localhost|(?:10|127)(?:\.\d{1,3}){3}|(?:192\.168|169\.254|172\.(?:1[6-9]|2\d|3[01]))(?:\.\d{1,3}){2})(?=[:/?#]|$)""", RegexOption.IGNORE_CASE)

    /**
     * System keyboards commit full-width punctuation (PICO's iFlytek, 2026-12-08: 192.168.31.185：8096,
     * which no server name can contain). Only the origin is folded; a path keeps its own characters.
     */
    fun halfWidth(text: String): String {
        val origin = ORIGIN.find(text) ?: return text
        return text.replaceRange(origin.range, origin.value.map {
            when (it) { in '！'..'～' -> it - 0xFEE0; '。', '｡' -> '.'; else -> it }
        }.joinToString(""))
    }

    fun navigable(value: String): Boolean = value == "about:blank" || normalize(value) == value

    /** OAuth return values and URL credentials are never written into bookmarks/history. */
    fun recordable(value: String): String? {
        val clean = normalize(value) ?: return null
        val uri = URI(clean)
        val sensitive = setOf("code", "state", "token", "access_token", "id_token", "refresh_token", "password",
            "passwd", "session", "sessionid", "authorization", "credential", "ticket", "nonce", "auth")
        val keys = uri.rawQuery.orEmpty().split('&').map {
            runCatching { URLDecoder.decode(it.substringBefore('='), "UTF-8").lowercase() }.getOrDefault("")
        }
        if (keys.any { it in sensitive }) return null
        return clean.substringBefore('#')
    }
}
