package org.vrpassthroughplayer.plugin

import java.net.URI
import org.json.JSONObject

internal object WebVideoMiguCapture {
    fun page(document: String, media: JSONObject?): WebVideoPage? {
        if (media == null || !media.optBoolean("migu_enabled") || !media.optBoolean("migu_ready") ||
            media.optString("capture_identity").isEmpty()) return null
        val route = WebBrowserMigu.page(document) ?: return null
        val data = WebBrowserMigu.metadata(media, document) ?: return null
        return WebVideoPage("migu", data.getString("id"), route.url)
    }

    fun resolve(page: WebVideoPage, media: JSONObject, network: WebVideoNetworkCapture): JSONObject? {
        if (page(media.optString("frame"), media) != page) return null
        val data = media.getJSONObject("migu")
        val info = network.resolveObservedClearHls(media, URI(data.getString("manifest")), data.getString("digest")) ?: return null
        if (data.has("h264_leaf") && info.getJSONArray("formats").getJSONObject(0).getString("vcodec").substringBefore('.') != "avc1") return null
        return info
    }

    fun keeps(page: WebVideoPage, initial: JSONObject, latest: JSONObject, track: WebVideoTrack): Boolean {
        if (page(latest.optString("frame"), latest) != page) return false
        val old = initial.getJSONObject("migu")
        val current = latest.getJSONObject("migu")
        return current.getString("source") == old.getString("source") &&
            current.getString("revision") == old.getString("revision") &&
            current.getString("manifest") == track.url.toString() &&
            latest.getInt("width") == track.width && latest.getInt("height") == track.height
    }
}
