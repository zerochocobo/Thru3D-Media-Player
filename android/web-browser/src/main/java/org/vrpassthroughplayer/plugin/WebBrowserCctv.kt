package org.vrpassthroughplayer.plugin

import org.json.JSONObject
import kotlin.math.abs

/** Validate the selected CCTV browser rendition before granting a native handoff. */
object WebBrowserCctv {
    private val route = Regex("/20\\d{2}/(?:0[1-9]|1[0-2])/(?:0[1-9]|[12]\\d|3[01])/VIDE[A-Za-z0-9]{16,30}\\.shtml")
    private val cdn = Regex("[a-z0-9-]+\\.v\\.cntv\\.cn")
    private const val externalCdn = "dh5wx.cntv.kfcbest.com"
    private val guid = Regex("[0-9a-f]{32}")
    private val digest = Regex("[0-9a-f]{64}")
    private val revision = Regex("[1-9][0-9]{0,12}")

    fun page(document: String): Boolean {
        val uri = WebBrowserNetworkMedia.address(document) ?: return false
        return document.length <= 4096 && uri.scheme == "https" && uri.host == "tv.cctv.com" && uri.port in listOf(-1, 443) &&
            route.matches(uri.rawPath.orEmpty())
    }

    private fun manifest(address: String, id: String): Boolean {
        val uri = WebBrowserNetworkMedia.address(address) ?: return false
        return address.length <= 4096 && uri.scheme == "https" && uri.port in listOf(-1, 443) &&
            (cdn.matches(uri.host) || uri.host == externalCdn) && uri.rawPath.endsWith(".m3u8") &&
            uri.rawPath.split('/').filter(guid::matches) == listOf(id)
    }

    fun metadata(item: JSONObject, document: String): JSONObject? = runCatching {
        require(page(document) && item.optString("frame") == document && item.optBoolean("cctv_ready") &&
            item.optBoolean("blob") && !item.optBoolean("protected"))
        val data = item.getJSONObject("cctv")
        require(data.toString().length <= 16 * 1024 && data.getString("page") == document)
        val id = data.getString("id")
        require(guid.matches(id))
        val root = data.getString("root")
        val leaf = data.getString("manifest")
        require(root != leaf && manifest(root, id) && manifest(leaf, id))
        val source = data.getString("source")
        require(source.startsWith("blob:https://tv.cctv.com/") && source.length <= 256 && item.optString("cctv_source") == source)
        val width = item.getInt("width")
        val height = item.getInt("height")
        val duration = item.getDouble("duration")
        require(width in 1..16384 && height in 1..16384 && data.getInt("width") == width && data.getInt("height") == height &&
            duration.isFinite() && duration > 0 && duration <= 172800 && abs(duration - data.getDouble("duration")) <= .001)
        val expected = data.getString("digest")
        val epoch = data.getString("revision")
        require(digest.matches(expected) && revision.matches(epoch.substringBefore(':')) && epoch.substringAfter(':') == expected)
        require(observedLeaf(item, leaf) != null)
        data
    }.getOrNull()

    fun observedLeaf(item: JSONObject, leaf: String): JSONObject? {
        val requests = WebBrowserNetworkMedia.candidates(item)
        return (0 until requests.length()).map(requests::getJSONObject).singleOrNull {
            it.optString("kind") == "hls" && it.optString("url") == leaf && it.optString("original_url") == leaf &&
                (it.optJSONObject("headers")?.length() ?: 0) > 0
        }
    }
}
