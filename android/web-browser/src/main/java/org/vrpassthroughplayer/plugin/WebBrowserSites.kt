package org.vrpassthroughplayer.plugin

import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.net.URLDecoder

/**
 * The websites that keep cookies or files in the ordinary browser profile, for the website data list.
 * GeckoView clears by site but cannot list them: the cookies come from the built-in extension, the
 * stored files (localStorage, IndexedDB, caches of a site) from the folders of Gecko's quota manager.
 */
internal object WebBrowserSites {
    const val MAX_LISTED = 300
    private const val MAX_FILES = 60_000

    /** Cookies, caches, stored files, permissions and sign-ins. Saved passwords, bookmarks and the
     * extensions' own storage are not website data and stay. */
    const val CLEAR = org.mozilla.geckoview.StorageController.ClearFlags.SITE_DATA or
        org.mozilla.geckoview.StorageController.ClearFlags.AUTH_SESSIONS

    private val ORIGIN = Regex("https?\\+\\+\\+(\\[[0-9a-fA-F+.]+]|[^+^\\[\\]]+)(?:\\+\\d{1,5})?(\\^.*)?")
    private val PARTITION = Regex("\\(https?,([^,()]+)(?:,[^()]*)?\\)")

    /** The host a stored folder belongs to: for a third party's folder, the site it was visited under.
     * Null for anything that is not an ordinary website's (extensions, private pages). */
    fun host(folder: String): String? {
        val match = ORIGIN.matchEntire(folder) ?: return null
        val attributes = match.groupValues[2].removePrefix("^").split('&').filter { it.isNotEmpty() }.associate {
            it.substringBefore('=') to runCatching { URLDecoder.decode(it.substringAfter('=', ""), "UTF-8") }.getOrDefault("") }
        if (attributes["privateBrowsingId"] != null) return null
        attributes["partitionKey"]?.let { key -> PARTITION.matchEntire(key)?.let { return it.groupValues[1] } }
        return match.groupValues[1].let { if (it.startsWith("[")) it.replace('+', ':') else it }
    }

    /** Worker only: bytes on disk by host, below every profile of [mozilla] (files/mozilla). */
    fun stored(mozilla: File): JSONArray {
        val bytes = LinkedHashMap<String, Long>()
        var files = 0
        mozilla.listFiles().orEmpty().filter { it.isDirectory }.forEach { profile ->
            for (area in listOf("default", "temporary")) File(profile, "storage/$area").listFiles().orEmpty().forEach { folder ->
                val host = host(folder.name) ?: return@forEach
                var size = 0L
                folder.walkTopDown().onFail { _, _ -> }.forEach { if (files < MAX_FILES && it.isFile) { files++; size += it.length() } }
                bytes[host] = (bytes[host] ?: 0L) + size
            }
        }
        return JSONArray().apply { bytes.forEach { (host, size) -> put(JSONObject().put("host", host).put("bytes", size)) } }
    }

    /** Sites of the browsing history first, latest first (those the user knows by name), the rest by name. */
    fun ordered(sites: JSONArray, history: List<String>): JSONArray {
        val hosts = history.mapNotNull { runCatching { java.net.URI(it).host }.getOrNull()?.lowercase() }
        val list = (0 until sites.length()).mapNotNull { sites.optJSONObject(it) }.filter { it.optString("site").isNotEmpty() }
        val rank = list.associateWith { item ->
            val site = item.optString("site")
            hosts.indexOfFirst { it == site || it.endsWith(".$site") }.let { if (it < 0) Int.MAX_VALUE else it } }
        return JSONArray().apply {
            list.sortedWith(compareBy({ rank[it] }, { it.optString("site") })).take(MAX_LISTED).forEach { item ->
                put(JSONObject().put("site", item.optString("site")).put("cookies", item.optInt("cookies"))
                    .put("bytes", item.optLong("bytes"))) }
        }
    }

    /** Whether [url] belongs to [site], a registrable domain or a bare host. */
    fun covers(site: String, url: String): Boolean {
        val host = runCatching { java.net.URI(url).host }.getOrNull()?.lowercase()?.removeSurrounding("[", "]") ?: return false
        val wanted = site.removeSurrounding("[", "]")
        return wanted.isNotEmpty() && (host == wanted || host.endsWith(".$wanted"))
    }
    /** A site name as the list gave it, never an address or a pattern. */
    fun valid(site: String): Boolean = site.length in 1..253 && site.matches(Regex("[\\p{L}\\p{N}.:_\\[\\]-]+"))
}
