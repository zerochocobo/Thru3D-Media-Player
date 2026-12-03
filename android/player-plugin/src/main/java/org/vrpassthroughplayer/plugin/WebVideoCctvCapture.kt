package org.vrpassthroughplayer.plugin

import org.json.JSONObject

internal object WebVideoCctvCapture {
    fun page(document: String, media: JSONObject?): WebVideoPage? {
        if (media == null || !media.optBoolean("cctv_enabled") || media.optString("capture_identity").isEmpty()) return null
        val data = WebBrowserCctv.metadata(media, document) ?: return null
        return WebVideoPage("cctv", data.getString("id"), document)
    }

    fun resolve(page: WebVideoPage, media: JSONObject, network: WebVideoNetworkCapture): JSONObject? {
        if (page(media.optString("frame"), media) != page) return null
        val data = media.getJSONObject("cctv")
        val observed = WebBrowserCctv.observedLeaf(media, data.getString("manifest")) ?: return null
        return network.resolvePublishedCctv(media, data, observed.getJSONObject("headers"))
    }

    fun keeps(page: WebVideoPage, initial: JSONObject, latest: JSONObject, track: WebVideoTrack): Boolean {
        if (page(latest.optString("frame"), latest) != page) return false
        val before = initial.getJSONObject("cctv")
        val current = latest.getJSONObject("cctv")
        if (listOf("source", "root", "revision", "manifest", "clear_hls").any { current.getString(it) != before.getString(it) } ||
            current.getJSONArray("clear_files").toString() != before.getJSONArray("clear_files").toString() ||
            latest.getInt("width") != initial.getInt("width") || latest.getInt("height") != initial.getInt("height")) return false
        val files = current.getJSONArray("clear_files")
        return when (track.transport) {
            "file" -> (0 until files.length()).any { files.getString(it) == track.url.toString() } &&
                track.width == latest.getInt("width") && track.height == latest.getInt("height")
            "hls" -> current.getString("clear_hls").isNotEmpty() &&
                WebBrowserCctv.clearResource(track.url.toString(), page.id, ".m3u8") != null &&
                track.width in 1..latest.getInt("width") && track.height in 1..latest.getInt("height")
            else -> false
        }
    }
}
