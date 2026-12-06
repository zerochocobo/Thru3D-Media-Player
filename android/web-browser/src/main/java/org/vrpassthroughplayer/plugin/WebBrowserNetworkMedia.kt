package org.vrpassthroughplayer.plugin

import org.json.JSONArray
import org.json.JSONObject
import java.net.URI
import java.util.Locale

/** Bounded private bridge data. Only availability/epoch, never URLs or headers, is public. */
object WebBrowserNetworkMedia {
    fun address(value: String): URI? = runCatching {
        require(value.length in 1..16384)
        URI(value).also { require(it.scheme in setOf("http", "https") && !it.host.isNullOrEmpty() && it.rawUserInfo == null && it.fragment == null) }
    }.getOrNull()

    fun canTransfer(page: String, item: JSONObject): Boolean =
        item.optBoolean("network_enabled") && !item.optBoolean("protected") &&
            address(page.substringBefore('#')) != null &&
            (address(item.optString("source")) != null || candidates(item).length() > 0)

    fun candidates(item: JSONObject, includeSegments: Boolean = false): JSONArray {
        val result = JSONArray()
        if (item.optBoolean("protected")) return result
        val list = item.optJSONArray("network") ?: return result
        if (list.length() > 24 || list.toString().length > 192 * 1024) return result
        for (i in 0 until list.length()) {
            val source = list.optJSONObject(i) ?: continue
            val uri = address(source.optString("url")) ?: continue
            val kind = source.optString("kind")
            if (kind !in setOf("file", "hls", "dash") && !(includeSegments && kind == "segment")) continue
            val input = source.optJSONObject("headers") ?: JSONObject()
            if (input.length() > 24 || input.toString().length > 32768) continue
            val headers = JSONObject()
            for (key in input.keys()) {
                val name = key.lowercase(Locale.ROOT); val value = input.optString(key)
                if (!Regex("(?:user-agent|referer|origin|cookie|authorization|accept|accept-language|x-[a-z0-9-]{1,100})").matches(name) ||
                    value.length > 8192 || value.any { it < ' ' || it == '\u007f' }) continue
                headers.put(name, value)
            }
            result.put(JSONObject().put("url", uri.toString()).put("kind", kind).put("headers", headers)
                .put("at", source.optLong("at").coerceAtLeast(0))
                .put("original_url", address(source.optString("original_url"))?.toString() ?: uri.toString())
                .put("cookies", source.optJSONArray("cookies")?.takeIf { it.length() <= 128 && it.toString().length <= 24576 } ?: JSONArray())
                .put("mime", source.optString("mime").take(128)).also { target ->
                    if (kind == "file" && item.optJSONObject("bilibili") != null) {
                        val status = source.optInt("bilibili_http_status")
                        val range = source.optString("bilibili_range_shape")
                        if (status in setOf(200, 206) && range in setOf("absent", "first_byte", "bounded", "open_ended", "other"))
                            target.put("bilibili_http_status", status).put("bilibili_range_shape", range)
                    }
                    source.optString("request_id").takeIf{it.matches(Regex("[A-Za-z0-9_.:-]{1,200}"))}?.let{target.put("request_id",it)}
                    source.optString("request_url").takeIf { value -> value.length<=16384 && runCatching {
                        URI(value);address(value.substringBefore('#'))==uri
                    }.getOrDefault(false) }?.let{target.put("request_url",it)}
                    if (kind == "hls" && WebBrowserBilibiliLive.room(item.optString("frame")) != null) {
                        address(source.optString("live_child"))?.let { target.put("live_child", it.toString()) }
                        if (source.optBoolean("live_leaf")) target.put("live_leaf", true)
                    }
                })
        }
        return result
    }
}
