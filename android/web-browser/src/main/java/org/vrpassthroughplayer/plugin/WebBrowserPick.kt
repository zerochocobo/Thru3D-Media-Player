package org.vrpassthroughplayer.plugin

import org.json.JSONArray
import org.json.JSONObject
import java.util.Base64

/**
 * Pick mode: a drag selects text and a click opens a menu for what lies under it (a picture, a video,
 * a link). Gecko reports the element through onContextMenu after a right click; this turns it into the
 * actions Godot lists, and keeps only the addresses those actions may use.
 */
object WebBrowserPick {
    /** An element the user clicked in pick mode, with the actions that apply to it. */
    class Element(val id: Long, val tab: Int, val navigation: Long, val page: String, val type: String,
        val source: String, val link: String, val linkText: String, val title: String) {
        fun actions(): List<String> = buildList {
            val media = when (type) { "image" -> "image"; "video" -> "video"; "audio" -> "audio"; else -> "" }
            if (media.isNotEmpty() && savable(source)) add("save_$media")
            if (link.isNotEmpty()) { add("open_link"); add("save_link"); add("copy_link") }
            if (media.isNotEmpty() && copyable(source)) add("copy_source")
            if (link.isNotEmpty() && linkText.isNotBlank()) add("copy_link_text")
        }
        fun json(): JSONObject = JSONObject().put("id", id).put("type", type)
            .put("title", (title.ifBlank { linkText.ifBlank { name(source.ifEmpty { link }) } }).take(160))
            .put("address", (if (type != "none" && copyable(source)) source else link).take(300))
            .put("actions", JSONArray(actions()))
    }

    private var next = 0L

    /** Null when there is nothing to act on (plain text, or only a blob/script address). */
    fun element(tab: Int, navigation: Long, page: String, type: Int, source: String?, link: String?,
        linkText: String?, title: String?, alt: String?): Element? {
        val kind = when (type) { 1 -> "image"; 2 -> "video"; 3 -> "audio"; else -> "none" }
        val src = source.orEmpty().takeIf { savable(it) || copyable(it) }.orEmpty()
        val href = link.orEmpty().takeIf { web(it) }.orEmpty()
        val element = Element(++next, tab, navigation, page, if (src.isEmpty()) "none" else kind, src, href,
            linkText.orEmpty().trim().take(2000), (title ?: alt).orEmpty().trim())
        return element.takeIf { it.actions().isNotEmpty() }
    }

    /** The page script's element kind as Gecko's ContextElement type. */
    fun kind(name: String): Int = when (name) { "image" -> 1; "video" -> 2; "audio" -> 3; else -> 0 }

    fun web(address: String): Boolean = address.startsWith("http://", true) || address.startsWith("https://", true)
    /** A blob (most streamed videos) only exists inside the page; it cannot be fetched again. */
    fun savable(address: String): Boolean = web(address) || dataUri(address) != null
    fun copyable(address: String): Boolean = web(address)

    fun name(address: String): String = address.substringBefore('#').substringBefore('?').trimEnd('/').substringAfterLast('/')

    /** A small inline `data:` picture: its MIME type and bytes (base64 or percent-encoded). */
    fun dataUri(address: String, limit: Int = 20 * 1024 * 1024): Pair<String, ByteArray>? {
        if (!address.startsWith("data:", true) || address.length > limit * 2) return null
        val comma = address.indexOf(',').takeIf { it > 0 } ?: return null
        val meta = address.substring(5, comma)
        val mime = meta.substringBefore(';').ifBlank { "text/plain" }.lowercase()
        val payload = address.substring(comma + 1)
        val bytes = runCatching {
            if (meta.endsWith(";base64", true)) Base64.getDecoder().decode(payload.filterNot { it.isWhitespace() })
            else java.net.URLDecoder.decode(payload.replace("+", "%2B"), "UTF-8").toByteArray()
        }.getOrNull() ?: return null
        return (mime to bytes).takeIf { bytes.size <= limit }
    }

    /** The longest non-empty text the page's frames reported as selected (password fields never answer). */
    fun chooseSelection(texts: Collection<String>, limit: Int = 100_000): String =
        texts.map { it.take(limit) }.filter { it.isNotBlank() }.maxByOrNull { it.length }.orEmpty()
}
