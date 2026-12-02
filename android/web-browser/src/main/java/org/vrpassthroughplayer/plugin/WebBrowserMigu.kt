package org.vrpassthroughplayer.plugin

import java.net.URI
import java.net.URLDecoder
import java.util.Locale
import kotlin.math.abs
import org.json.JSONObject

/** Revalidate the private binding before a selected browser request reaches the native player. */
object WebBrowserMigu {
    data class Page(val kind: String, val id: String) {
        val url: String get() = "https://www.miguvideo.com/p/$kind/$id"
    }

    private val programme = Regex("[1-9][0-9]{5,14}")
    private val route = Regex("/p/(vertical|detail|live)/([1-9][0-9]{5,14})")
    private val owners = Regex("www-player-wrap[123]")
    private val digest = Regex("[0-9a-f]{64}")
    private val revision = Regex("[1-9][0-9]{0,12}")

    fun page(address: String): Page? {
        val uri = WebBrowserNetworkMedia.address(address) ?: return null
        if (uri.scheme != "https" || uri.host != "www.miguvideo.com" || uri.port !in listOf(-1, 443)) return null
        val match = route.matchEntire(uri.rawPath.orEmpty()) ?: return null
        return Page(match.groupValues[1], match.groupValues[2])
    }

    private fun manifest(address: String, id: String, secure: Boolean): URI {
        val uri = WebBrowserNetworkMedia.address(address) ?: error("Invalid playlist")
        val host = uri.host.lowercase(Locale.ROOT)
        require(!secure || uri.scheme == "https")
        require(uri.port in listOf(-1, if (uri.scheme == "https") 443 else 80) &&
            (host == "miguvideo.com" || host.endsWith(".miguvideo.com")) && uri.rawPath.endsWith(".m3u8", true))
        require(query(uri, "ProgramID") == listOf(id))
        return uri
    }

    private fun query(uri: URI, name: String): List<String> = uri.rawQuery.orEmpty().split('&')
        .filter { URLDecoder.decode(it.substringBefore('='), "UTF-8") == name }
        .map { URLDecoder.decode(it.substringAfter('=', ""), "UTF-8") }

    private fun selectors(uri: URI): List<String> = uri.rawQuery.orEmpty().split('&').filterNot { it.startsWith("crossdomain=") }

    private fun sameRoot(declared: URI, observed: URI): Boolean =
        observed.host == declared.host && observed.rawPath == declared.rawPath &&
            query(observed, "crossdomain").size <= 1 && query(declared, "crossdomain").size <= 1 && selectors(observed) == selectors(declared)

    fun metadata(item: JSONObject, document: String): JSONObject? = runCatching {
        val page = page(document) ?: return null
        require(item.optString("frame") == document && item.optBoolean("blob") && !item.optBoolean("protected"))
        val data = item.getJSONObject("migu")
        require(data.toString().length <= 56 * 1024 && data.getString("page") == document)
        val id = data.getString("id")
        val owner = data.getString("owner")
        require(programme.matches(id))
        require(when (page.kind) {
            "vertical" -> id == page.id && owners.matches(owner)
            "detail" -> owner == "wPlayer"
            "live" -> owner == "sport-live" && id != page.id && data.opt("play_type") == "vod" && data.opt("whole") == true
            else -> false
        })
        val source = data.getString("source")
        require(source.startsWith("blob:https://www.miguvideo.com/") && source.length <= 256 && source == item.getString("migu_source"))
        val width = item.getInt("width")
        val height = item.getInt("height")
        val duration = item.getDouble("duration")
        require(width in 1..16384 && height in 1..16384 && data.getInt("width") == width && data.getInt("height") == height &&
            duration.isFinite() && duration > 0 && duration <= 172800 && abs(duration - data.getDouble("duration")) <= .001)
        val expectedDigest = data.getString("digest")
        val epoch = data.getString("revision")
        require(digest.matches(expectedDigest) && revision.matches(epoch.substringBefore(':')) && epoch.substringAfter(':') == expectedDigest)

        val declared = manifest(data.getString("declared"), id, false)
        val root = manifest(data.getString("root"), id, true)
        val leaf = manifest(data.getString("manifest"), id, true)
        require(root != leaf)
        if (data.has("h264_leaf")) {
            val active = manifest(data.getString("h264_leaf"), id, true)
            require(page.kind == "live" && root.host == declared.host &&
                query(declared, "videocodec") == listOf("h265") && query(root, "videocodec") == listOf("h264") &&
                query(leaf, "videocodec") == listOf("h264") && sameRoot(active, leaf))
        } else {
            require(sameRoot(declared, root))
        }
        val requests = WebBrowserNetworkMedia.candidates(item)
        require(requests.length() == 1)
        val request = requests.getJSONObject(0)
        require(request.getString("kind") == "hls" && request.getString("url") == leaf.toString() &&
            request.getString("original_url") == leaf.toString() && request.getJSONObject("headers").length() > 0)
        data
    }.getOrNull()
}
