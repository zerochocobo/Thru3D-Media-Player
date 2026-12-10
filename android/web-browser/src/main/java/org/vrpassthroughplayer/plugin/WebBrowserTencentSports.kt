package org.vrpassthroughplayer.plugin

import org.json.JSONObject
import java.net.URI
import java.net.URLDecoder

/** The match page opens its live player in a same-origin iframe for one match. */
object WebBrowserTencentSports {
    private fun parameter(uri: URI, name: String): String? = uri.rawQuery.orEmpty().split('&')
        .filter { it.substringBefore('=') == name }.singleOrNull()?.substringAfter('=', "")
        ?.let { runCatching { URLDecoder.decode(it, "UTF-8") }.getOrNull() }

    private fun official(url: String): URI? = WebBrowserNetworkMedia.address(url)?.takeIf {
        it.scheme == "https" && it.host == "sports.qq.com" && it.port in setOf(-1, 443)
    }

    fun match(page: String): String? = official(page)?.takeIf { it.path == "/kbsweb/game.htm" }
        ?.let { parameter(it, "mid") }?.takeIf { it.matches(Regex("[0-9]{1,10}:[0-9]{1,12}")) }

    fun vodId(frame: String): String? {
        val u = runCatching { URI(frame) }.getOrNull() ?: return null
        if (u.scheme != "https" || u.rawUserInfo != null || u.port !in setOf(-1, 443)) return null
        if (u.host == "v.sports.qq.com" && u.path == "/")
            return Regex("/page/([A-Za-z0-9]{11})").matchEntire(u.rawFragment.orEmpty())?.groupValues?.get(1)
        if (u.host != "sports.qq.com" || u.path != "/kbsweb/video-player.htm" || u.rawFragment != null) return null
        return parameter(u, "vid")?.takeIf { it.matches(Regex("[A-Za-z0-9]{11}")) }
    }

    fun ownsVodFrame(owner: String, frame: String, sender: String?, top: Boolean): Boolean {
        if (vodId(frame) == null || sender == null) return false
        return if (top) owner == frame && frame.startsWith("https://v.sports.qq.com/") &&
            sender.substringBefore('#') == frame.substringBefore('#')
        else match(owner) != null && sender == frame && official(frame)?.path == "/kbsweb/video-player.htm"
    }

    fun resource(item: JSONObject, page: String, now: Long = System.currentTimeMillis()): JSONObject? {
        val match = match(page) ?: return null
        val frame = official(item.optString("frame")) ?: return null
        if (!item.optBoolean("sports_player") || item.optBoolean("protected") || !item.optBoolean("network_enabled") ||
            item.optInt("width") <= 0 || item.optInt("height") <= 0 || item.optLong("network_epoch") <= 0) return null
        if (frame.path != "/kbsweb/live-player.htm" || parameter(frame, "mid") != match ||
            parameter(frame, "pid")?.matches(Regex("[0-9]{1,12}")) != true) return null
        val requests = WebBrowserNetworkMedia.candidates(item)
        val candidates = (0 until requests.length()).map(requests::getJSONObject).filter { request ->
            val uri = WebBrowserNetworkMedia.address(request.optString("url")) ?: return@filter false
            if (uri.scheme != "https" || uri.port !in setOf(-1, 443) || now - request.optLong("at") !in 0..90_000L) return@filter false
            request.optString("kind") == "hls" && uri.host.endsWith(".video.qq.com") &&
                uri.path.matches(Regex("/[0-9]{1,18}\\.m3u8")) && parameter(uri, "drmtype") == "0"
        }
        return candidates.distinctBy { it.getString("url") }.singleOrNull()
    }
}
