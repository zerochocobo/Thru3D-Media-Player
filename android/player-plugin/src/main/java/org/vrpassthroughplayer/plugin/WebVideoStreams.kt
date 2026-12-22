package org.vrpassthroughplayer.plugin

import java.io.Closeable
import java.net.HttpURLConnection
import java.net.URI
import org.json.JSONObject

/** Each track has an independent authenticated Range reader and unguessable local lease.
 * No signed upstream URL reaches mpv logs, Godot preferences, or the media history. */
internal class WebVideoStreams(private val server: () -> LocalStreamServer,
    private val acceptsLive: (WebVideoTrack) -> Boolean) : Closeable {
    constructor(server: () -> LocalStreamServer) : this(server, WebVideoCapabilities(maxHeight = 2160)::accepts)
    private class Lease(val page: String, val video: String, val audio: String?, val manifests: List<Closeable>,
        val serverSource: WebBrowserServerMedia.Source?)
    private val descriptors = LinkedHashMap<String, WebVideoDescriptor>()
    private val leases = LinkedHashMap<String, Lease>()
    private val current = HashMap<String, Lease>()
    private val preparing = java.util.concurrent.ConcurrentHashMap.newKeySet<Closeable>()
    private var closed = false

    @Synchronized fun remember(descriptor: WebVideoDescriptor) {
        check(!closed) { "Video session closed" }
        descriptors.remove(descriptor.page.url)
        descriptors[descriptor.page.url] = descriptor
        while (descriptors.size > 16) descriptors.remove(descriptors.keys.first())
    }
    @Synchronized fun descriptor(page: String): WebVideoDescriptor? = descriptors[page]
    @Synchronized fun fallback(page: String): WebVideoDescriptor? {
        val lower = descriptors[page]?.fallback ?: return null
        descriptors[page] = lower
        return lower
    }
    fun liveSyncStart(video: String): Boolean {
        val live = synchronized(this) { leases[video]?.manifests?.filterIsInstance<WebVideoLiveHls>()?.singleOrNull() }
        return live?.startsAtSync() == true
    }
    @Synchronized fun audio(page: String): List<SidecarAudio.Track> {
        val lease = current[page] ?: error("Video handoff is not ready")
        return lease.audio?.let { listOf(SidecarAudio.Track(it, "Original audio", requiredPrimary = true)) } ?: emptyList()
    }

    /** Use the actual video lease, so another open of the same page cannot change its credentials. */
    fun serverSubtitles(video: String): List<SidecarSubtitles.Track>? {
        val lease = synchronized(this) { leases[video] } ?: return null
        val source = lease.serverSource ?: return null
        val base = URI(source.base)
        if (base.normalize() != base || base.path.split('/').any { it == "." || it == ".." } ||
            !source.token.matches(Regex("[!-~]{1,4096}")) || source.token.any { it == '"' || it == '\\' }) return emptyList()
        val account = MediaServerAccount("web-video", "Web video", source.base, "", "emby")
        val info = MediaServerHttp(account, connectTimeoutMs = 3000, readTimeoutMs = 3000, policy = NetworkProxy.browser).use { http ->
            JSONObject(String(http.bytes(account.endpoint("System/Info/Public"), 64 * 1024), Charsets.UTF_8))
        }
        val provider = if (info.optString("ProductName").contains("jellyfin", ignoreCase = true)) "jellyfin" else "emby"
        val session = account.copy(key = source.token, provider = provider)
        return MediaServerHttp(session, connectTimeoutMs = 3000, readTimeoutMs = 3000, policy = NetworkProxy.browser).use { http ->
            val captions = EmbyClient(session, http).subtitlesForVersion(source.itemId, source.version)
            SidecarSubtitles.forServer(http, captions) { stream, name ->
                synchronized(this) {
                    check(leases[video] === lease)
                    server().publish(stream, name)
                }
            }
        }
    }

    /** Network worker only. Publish neither half until both Range probes have succeeded. */
    fun prepare(descriptor: WebVideoDescriptor, policy: ProxyPolicy = NetworkProxy.browser): String {
        synchronized(this) { check(!closed) { "Video session closed" } }
        val local = server()
        val published = ArrayList<String>()
        val manifests = ArrayList<Closeable>()
        fun <T : Closeable> register(manifest: T): T = synchronized(this) {
            check(!closed)
            manifests.add(manifest)
            preparing.add(manifest)
            manifest
        }
        fun publish(track: WebVideoTrack, label: String): String {
            if (track.transport == "hls") {
                return register(WebVideoHls(local, policy = policy)).prepare(track)
            }
            if (track.transport == "live_hls") {
                val contextHeaders = track.headers.filterKeys {
                    it in setOf("user-agent", "referer", "origin", "accept", "accept-language")
                }
                return register(WebVideoLiveHls(local, track.url, track.headers,
                    { uri -> if (uri == track.url) track.headers else contextHeaders },
                    tencentTs = descriptor.page.site == "tencent_sports_live", policy = policy,
                    validateInitialization = { WebVideoBilibiliLive.checkInitialization(track, it, acceptsLive) })).prepare()
            }
            // Deliberately fail an expired lease. Refresh must first prove byte identity; silently
            // reusing old cached bytes for a different representation can corrupt playback.
            val source = try {
                HttpRangeStreamSource(MediaServerAccount("web-video", "Web video", "http://127.0.0.1", ""),
                    retryInvalidProbe = track.formatId == "captured-file", policy = policy) {
                    MediaStreamLink(track.url, "${descriptor.page.id}:${track.formatId}", remote = true, headers = track.headers)
                }
            } catch (error: MediaServerFailure) {
                if (descriptor.bilibiliCid != null) logBilibiliAudioProbe(track, error.httpStatus, error.redirect)
                throw error
            }
            // The Bilibili file probe accepts only a validated 206 for bytes 0–0.
            if (descriptor.bilibiliCid != null) logBilibiliAudioProbe(track, HttpURLConnection.HTTP_PARTIAL, "")
            // Some Bilibili CDN edges accept finite ranges but ignore an open-ended range.
            // Never reinterpret HTTP 200 as a successful nonzero seek.
            source.boundedRanges(track.chunkBytes.takeIf { it > 0 } ?: (1024L * 1024))
            return try { local.publish(source, "$label.${track.extension}").also { published.add(it) } }
            catch (e: Exception) { source.close(); throw e }
        }
        try {
            val audio = descriptor.audio?.let { publish(it, "audio") }
            val video = publish(descriptor.video, "video")
            val serverSource = descriptor.takeIf { it.page.site == "media_server" }?.let {
                WebBrowserServerMedia.source(it.video.url.toString(), it.page.url)
            }
            synchronized(this) {
                check(!closed) { "Video session closed" }
                val lease = Lease(descriptor.page.url, video, audio, manifests, serverSource)
                leases[video] = lease; current[lease.page] = lease
            }
            return video
        } catch (e: Exception) { published.forEach(local::revoke); manifests.forEach(Closeable::close); throw e }
        finally { manifests.forEach(preparing::remove) }
    }

    private fun logBilibiliAudioProbe(track: WebVideoTrack, status: Int, redirect: String) {
        val browser = track.bilibiliAudioObservation ?: return
        val now = System.currentTimeMillis()
        val age = if (browser.atMs in 1..now) now - browser.atMs else -1
        // Presence in the captured headers offered to the native origin. Never record values.
        val supplied = listOf("referer", "origin", "user-agent", "cookie", "authorization")
            .filter { !track.headers[it].isNullOrEmpty() }.joinToString(",").ifEmpty { "none" }
        CrashTrail.mark("web_beta.audio_probe", "native=$status/0-0 redirect=${redirect.ifEmpty { "unknown" }} " +
            "web=${browser.httpStatus}/${browser.rangeShape} web_redirect=${browser.redirected} age_ms=$age headers=$supplied")
    }

    fun release(video: String) {
        val lease = synchronized(this) {
            leases.remove(video)?.also { if (current[it.page] === it) current.remove(it.page) }
        } ?: return
        val local = server()
        local.revoke(lease.video); lease.audio?.let(local::revoke)
        lease.manifests.forEach(Closeable::close)
    }

    override fun close() {
        val active = synchronized(this) {
            closed = true; descriptors.clear(); current.clear()
            leases.values.toList().also { leases.clear() }
        }
        preparing.toList().forEach(Closeable::close); preparing.clear()
        if (active.isNotEmpty()) server().let { local -> active.forEach { local.revoke(it.video); it.audio?.let(local::revoke); it.manifests.forEach(Closeable::close) } }
    }
}
