package org.vrpassthroughplayer.plugin

import java.net.URI
import org.json.JSONArray
import org.json.JSONObject

internal object WebVideoCctvCapture {
    /** MediaCodec may stall on these AVC streams' damaged slices. FFmpeg can conceal them. */
    fun requiresSoftwareDecode(descriptor: WebVideoDescriptor): Boolean {
        val video = descriptor.video
        return descriptor.page.site == "cctv" && video.transport == "hls" &&
            video.videoCodec.lowercase().substringBefore('.') in setOf("avc1", "avc3", "h264") &&
            video.width in 1..1280 && video.height in 1..720
    }

    fun page(document: String, media: JSONObject?): WebVideoPage? {
        if (media == null || !media.optBoolean("cctv_enabled") || media.optString("capture_identity").isEmpty()) return null
        val data = WebBrowserCctv.metadata(media, document) ?: return null
        return WebVideoPage("cctv", data.getString("id"), document)
    }

    fun resolve(page: WebVideoPage, media: JSONObject, network: WebVideoNetworkCapture): JSONObject? {
        if (page(media.optString("frame"), media) != page) return null
        val data = media.getJSONObject("cctv")
        val leaf = data.getString("manifest")
        val observed = WebBrowserCctv.observedLeaf(media, leaf) ?: return null
        val selected = JSONObject(media.toString()).put("network", JSONArray().put(observed))
        return network.resolveObservedClearHls(selected, URI(leaf), data.getString("digest"))
    }

    fun keeps(page: WebVideoPage, initial: JSONObject, latest: JSONObject, track: WebVideoTrack): Boolean {
        if (page(latest.optString("frame"), latest) != page) return false
        val before = initial.getJSONObject("cctv")
        val current = latest.getJSONObject("cctv")
        return current.getString("source") == before.getString("source") && current.getString("root") == before.getString("root") &&
            current.getString("revision") == before.getString("revision") && current.getString("manifest") == track.url.toString() &&
            latest.getInt("width") == track.width && latest.getInt("height") == track.height
    }
}
