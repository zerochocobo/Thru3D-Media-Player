package org.vrpassthroughplayer.plugin

import android.content.Context
import com.yausername.youtubedl_android.YoutubeDL
import org.json.JSONObject
import java.io.Closeable
import java.io.File
import java.io.InputStream
import java.util.concurrent.Executors
import java.util.concurrent.Future
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean

/** Local extraction only; no remote parsing service or user credential files. */
internal class WebVideoResolver(private val context: () -> Context?, private val ready: (WebVideoDescriptor) -> Unit,
    private val cookies: (String) -> org.json.JSONArray = { org.json.JSONArray() },
    private val browserMedia: (String) -> JSONObject? = { null },
    private val selectedMedia: (String, String) -> JSONObject? = { _, _ -> null },
    private val browserPage: () -> Pair<Int, String>? = { null },
    /** For a page shown in a private window: that window's own cookies, in place of [cookies]. */
    private val privateCookies: (String) -> ((String) -> org.json.JSONArray)? = { null }) : Closeable {
    private val executor = Executors.newSingleThreadExecutor { Thread(it, "WebVideoResolver") }
    private var job: Future<*>? = null
    private var active: Attempt? = null
    private var sequence = 0
    private var closed = false
    private var state = JSONObject().put("state", "idle")

    private class Attempt(val id: Int) {
        val cancelled = AtomicBoolean()
        var stage = "runtime"
        @Volatile var process: Process? = null
        @Volatile var probe: RemoteMediaHttp? = null
        var cookies: ((String) -> org.json.JSONArray)? = null
        fun cancel() { cancelled.set(true); process?.destroyForcibly(); probe?.close() }
        fun check() { check(!cancelled.get() && !Thread.currentThread().isInterrupted) { "Extraction cancelled" } }
    }
    private class ExtractionFailure(val code: String, val capture: JSONObject? = null) : Exception()

    private fun unavailableCapture(step: String, media: JSONObject, selected: WebVideoTrack? = null, refusal: String = ""): ExtractionFailure =
        ExtractionFailure("browser_playback_required", captureSummary(step, media, selected).also {
            if (refusal.isNotEmpty()) it.put("refusal", refusal)
        })

    companion object {
        /** Only the short-lived Python child sees the browser's HTTP proxy. Remove
         * inherited lowercase variables too, as urllib gives them precedence. */
        internal fun extractorProxy(env: MutableMap<String, String>, policy: ProxyPolicy) {
            if (!policy.enabled) return
            env.keys.removeAll { it.lowercase() in setOf("http_proxy", "https_proxy", "all_proxy", "no_proxy") }
            env["HTTP_PROXY"] = policy.url
            env["HTTPS_PROXY"] = policy.url
            env["NO_PROXY"] = policy.pythonBypass
            env["THRU3D_PROXY_BYPASS"] = policy.geckoBypass
        }

        /** Report counts and sizes without including candidate URLs or request headers. */
        internal fun captureSummary(step: String, media: JSONObject, selected: WebVideoTrack? = null): JSONObject {
            val source = media.optString("source")
            val kind = when {
                media.optBoolean("blob") -> "blob"
                WebBrowserNetworkMedia.address(source) != null -> "http"
                else -> "none"
            }
            val summary = JSONObject().put("step", step).put("source_kind", kind)
                .put("file", 0).put("hls", 0).put("dash", 0)
            var sourceMatches = 0
            val requests = WebBrowserNetworkMedia.candidates(media)
            for (i in 0 until requests.length()) {
                val request = requests.getJSONObject(i)
                val type = request.getString("kind")
                if (type in setOf("file", "hls", "dash")) summary.put(type, summary.getInt(type) + 1)
                if (source == request.getString("url") || source == request.getString("original_url")) sourceMatches++
            }
            if (selected != null) summary.put("quality", JSONObject()
                .put("rendered_width", media.optInt("width")).put("rendered_height", media.optInt("height"))
                .put("selected_width", selected.width).put("selected_height", selected.height)
                .put("transport", selected.transport))
            return summary.put("source_matches", sourceMatches)
        }

        /** A page resolved from its address never plays the page's own stream, so the site
         * restarting its video element (an ad ending, a quality switch) is not a change.
         * Another tab, another video or newly protected playback still is. Returns the failure. */
        internal fun addressChange(page: WebVideoPage, tab: Int, current: Pair<Int, String>?, latest: JSONObject?): String? = when {
            current == null || current.first != tab || runCatching { WebVideoPage.parse(current.second) }.getOrNull() != page -> "browser_page_changed"
            latest?.optBoolean("protected") == true -> "protected_content"
            else -> null
        }

        /** A signed-in YouTube catalogue can offer only a one-eye mesh for a
         * stereo VR180 upload. Only replace a playable pair with a complete,
         * independently verified pair from the same public video. */
        internal fun preferStereo180(original: WebVideoDescriptor, publicInfo: () -> JSONObject,
            accepts: (WebVideoTrack) -> Boolean, inspect: (WebVideoTrack) -> JSONObject?,
            checkActive: () -> Unit): WebVideoDescriptor {
            val mono = original.projection ?: return original
            if (original.page.site != "youtube" || mono.optInt("geometry") != 1 ||
                mono.optInt("stereo_mode", -1) != 0 || mono.optJSONArray("meshes")?.length() != 1) return original
            return try {
                checkActive()
                val info = publicInfo()
                checkActive()
                if (info.optString("id") != original.page.id) return original
                val candidate = WebVideoFormats.select(original.page, info, accepts)
                if (candidate.durationSeconds <= 0 || original.durationSeconds <= 0 ||
                    kotlin.math.abs(candidate.durationSeconds - original.durationSeconds) > 2) return original
                val projection = inspect(candidate.video) ?: return original
                if (projection.optInt("geometry") != 1 || (projection.optInt("stereo_mode") !in 1..4 &&
                    projection.optJSONArray("meshes")?.length() != 2)) return original
                WebVideoDescriptor(original.page, original.title, candidate.video, candidate.audio,
                    candidate.durationSeconds, projection = projection)
            } catch (_: Exception) {
                checkActive() // Cancellation must still terminate the handoff.
                original
            }
        }
        /** Upgrade within the catalogue that supplied both eyes and audio. A higher resolution
         * can have a completely different projection, even for the same watch URL. */
        internal fun preferHigherQuality(base: WebVideoDescriptor, info: JSONObject,
            accepts: (WebVideoTrack) -> Boolean, inspect: (WebVideoTrack) -> JSONObject?,
            checkActive: () -> Unit): WebVideoDescriptor {
            if (base.page.site != "youtube" || info.optString("id") != base.page.id) return base
            return try {
                checkActive()
                val high = WebVideoFormats.select(base.page, info) { track ->
                    val long = maxOf(track.width, track.height)
                    val short = minOf(track.width, track.height)
                    (short > 2160 || long > 4320) && long <= 8192 && short in 1..4320 &&
                        long * short > base.video.width * base.video.height && track.videoCodec != "unknown" &&
                        track.transport == "file" && accepts(track)
                }
                val actual = inspect(high.video)
                checkActive()
                val prior = base.projection
                if (actual == null && (prior != null || high.video.projectionHint.isNotEmpty())) return base
                if (actual != null && (prior == null || actual.optInt("geometry") != prior.optInt("geometry") ||
                    actual.optInt("stereo_mode") != prior.optInt("stereo_mode") ||
                    actual.optJSONArray("meshes")?.length() != prior.optJSONArray("meshes")?.length())) return base
                WebVideoDescriptor(base.page, base.title, high.video, high.audio, high.durationSeconds,
                    projection = actual, fallback = base)
            } catch (_: Exception) {
                checkActive()
                base
            }
        }

        internal fun failureCode(error: Exception, stage: String): String {
            if (error is ExtractionFailure) return error.code
            if (error is MediaServerFailure) {
                if (error.httpStatus in setOf(401, 403)) return "site_rejected"
                if (error.httpStatus in setOf(404, 410)) return "video_unavailable"
                if (error.transportError.isNotEmpty()) return "network_failed"
            }
            return when (stage) {
                "runtime" -> "runtime_initialization_failed"
                "selection" -> "no_supported_stream"
                "projection" -> "projection_unavailable"
                "session" -> "browser_session_unavailable"
                else -> "extractor_failed"
            }
        }
    }

    @Synchronized fun begin(url: String, bilibiliBeta: Boolean = false, selection: String = "", directFile: Boolean = false): Int {
        if (closed) return 0
        cancel()
        val id = ++sequence
        val publicPage = (if (bilibiliBeta) WebVideoDouyinCapture.page(url) else null) ?: runCatching { WebVideoPage.parse(url) }.getOrNull()
        val bilibiliVod = bilibiliBeta && publicPage?.site == "bilibili"
        val attempt = Attempt(id); active = attempt
        if (bilibiliVod) CrashTrail.mark("web_beta.resolve", "id=$id selected=${selection.isNotEmpty()}")
        fun currentMedia() = if (selection.isEmpty()) browserMedia(url) else selectedMedia(url, selection)
        state = JSONObject().put("id", id).put("state", "resolving")
        job = executor.submit {
            try {
                attempt.check()
                attempt.cookies = privateCookies(url)
                val media = if (bilibiliBeta && publicPage?.site == "bilibili") {
                    attempt.stage = "browser_capture"
                    var reason = "browser_session_unavailable"
                    var observed: JSONObject? = null
                    WebVideoBilibiliCapture.awaitReady(publicPage, { currentMedia().also { observed = it } }, attempt::check, unavailable = { reason = it })
                        ?: run {
                            observed?.let {
                                val counts = WebVideoBilibiliCapture.diagnostics(it)
                                val video = counts.optJSONObject("video")?.optInt("exact_matches") ?: 0
                                val audio = counts.optJSONObject("audio")?.optInt("exact_matches") ?: 0
                                val width = it.optInt("width"); val height = it.optInt("height")
                                CrashTrail.mark("web_beta.capture", "id=$id display=${width}x$height video_matches=$video audio_matches=$audio")
                            }
                            throw ExtractionFailure(reason)
                        }
                } else currentMedia()
                if (media?.optBoolean("protected") == true) throw ExtractionFailure("protected_content")
                val startTab = if (media != null && selection.isEmpty()) browserPage()?.first else null
                val sports = if (bilibiliBeta && selection.isNotEmpty() && media?.optString("capture_identity") == selection)
                    WebBrowserTencentSports.resource(media, url) else null
                if (sports != null) {
                    attempt.stage = "browser_capture"
                    val room = requireNotNull(WebBrowserTencentSports.match(url))
                    val resource = java.net.URI(sports.getString("url"))
                    val input = sports.getJSONObject("headers")
                    val headers = input.keys().asSequence().associateWith(input::getString)
                    val video = requireNotNull(media)
                    val track = WebVideoTrack("sports-live", resource, headers, "mp4", "unknown", "unknown",
                        video.getInt("width"), video.getInt("height"), 0.0, transport = "live_hls")
                    val descriptor = WebVideoDescriptor(WebVideoPage("tencent_sports_live", room, "https://sports.qq.com/kbsweb/game.htm?mid=$room"),
                        video.optString("title").take(1024), track, null, 0.0)
                    val latest = currentMedia()
                    if (latest?.optString("capture_identity") != selection || WebBrowserTencentSports.resource(latest, url)?.optString("url") != resource.toString())
                        throw ExtractionFailure("browser_stream_changed")
                    synchronized(this) {
                        if (closed || active !== attempt || attempt.cancelled.get()) return@submit
                        ready(descriptor)
                        state = descriptor.publicJson().put("id", id).put("state", "ready").put("resolution_route", "browser_tencent_sports_live")
                    }
                    return@submit
                }
                if (publicPage?.site == "bilibili_live") {
                    if (!bilibiliBeta || directFile || selection.isEmpty()) throw ExtractionFailure("browser_playback_required")
                    attempt.stage = "browser_capture"
                    val descriptor = media?.let { WebVideoBilibiliLive.descriptor(url, it, selection) }
                        ?: throw ExtractionFailure("browser_stream_changed")
                    val latest = currentMedia()?.let { WebVideoBilibiliLive.descriptor(url, it, selection) }
                    if (latest?.video?.url != descriptor.video.url) throw ExtractionFailure("browser_stream_changed")
                    synchronized(this) {
                        if (closed || active !== attempt || attempt.cancelled.get()) return@submit
                        ready(descriptor)
                        state = descriptor.publicJson().put("id", id).put("state", "ready").put("resolution_route", "browser_bilibili_live")
                    }
                    return@submit
                }
                if (directFile) {
                    attempt.stage = "browser_capture"
                    if (selection.isEmpty() || media == null || media.optString("capture_identity") != selection)
                        throw ExtractionFailure("browser_page_changed")
                    val descriptor = WebVideoDirectFile.descriptor(url, media) ?: throw unavailableCapture("file_descriptor", media)
                    val latest = currentMedia() ?: throw ExtractionFailure("browser_page_changed")
                    if (latest.optString("capture_identity") != selection ||
                        WebBrowserDirectFile.resource(latest)?.optString("url") != descriptor.video.url.toString())
                        throw ExtractionFailure("browser_stream_changed")
                    synchronized(this) {
                        if (closed || active !== attempt || attempt.cancelled.get()) return@submit
                        ready(descriptor)
                        state = descriptor.publicJson().put("id", id).put("state", "ready").put("resolution_route", "captured_file")
                    }
                    return@submit
                }
                val app = context() ?: error("Activity unavailable")
                val sourcePage = (if (selection.isNotEmpty()) publicPage?.takeIf { it.site == "bilibili" } ?: WebVideoDouyinCapture.page(url,media) ?: WebVideoIqiyiCapture.page(url,media) ?: WebVideoDailymotionCapture.page(url,media) ?: WebVideoOdyseeCapture.page(url,media) ?: WebVideoArchiveCapture.page(url,media) ?: WebVideoNaverCapture.page(url,media) ?: WebVideoRedditCapture.page(url,media) ?: WebVideoStreamableCapture.page(url,media) ?: WebVideoRedBullCapture.page(url,media) ?: WebVideoTedCapture.page(url,media) ?: WebVideoInstagramCapture.page(url,media) ?: WebVideoTikTokCapture.page(url,media) ?: WebVideoTwitchCapture.page(url,media) ?: WebVideoNiconicoCapture.page(url,media) ?: WebVideoYoukuCapture.page(url,media) ?: WebVideoCctvCapture.page(url,media) ?: WebVideoMiguCapture.page(url,media) ?: WebVideoMangoCapture.page(url,media) ?: WebVideoTencentCapture.page(url,media) ?: WebVideoWeiboCapture.page(url, media) else publicPage ?: media?.let { WebVideoBrowserCapture.serverPage(url, it) ?: WebVideoNetworkCapture.page(url, it) })
                    ?: run {
                        if (selection.isEmpty() && (media != null || browserPage()?.second == url)) {
                            attempt.stage = "browser_capture"
                            throw unavailableCapture("current_video", media ?: JSONObject())
                        }
                        throw ExtractionFailure("unsupported_page")
                    }
                val pgc = sourcePage.site == "bilibili" && sourcePage.id.matches(Regex("(?:ep|ss)[1-9][0-9]{0,19}:1"))
                val page = if (pgc) WebVideoBilibiliCapture.episodePage(sourcePage, media)
                    ?: throw ExtractionFailure("browser_playback_required") else sourcePage
                val networkEnabled = media?.optBoolean("network_enabled") == true
                val bilibiliEnabled = bilibiliBeta && page.site == "bilibili" && media?.optBoolean("bilibili_enabled") == true
                val douyinEnabled = bilibiliBeta && selection.isNotEmpty() && page.site == "douyin" && media != null &&
                    media.optString("capture_identity")==selection && WebVideoDouyinCapture.page(url,media)==page &&
                    WebBrowserDouyin.enabled(url, media.optBoolean("douyin_enabled"))
                val weiboEnabled = bilibiliBeta && selection.isNotEmpty() && page.site == "weibo" && media != null &&
                    media.optString("capture_identity") == selection && WebVideoWeiboCapture.page(url,media) == page
                val tencentEnabled = bilibiliBeta && selection.isNotEmpty() && page.site == "tencent" && media != null &&
                    media.optString("capture_identity") == selection && WebVideoTencentCapture.page(url,media) == page
                val cctvEnabled = bilibiliBeta && selection.isNotEmpty() && page.site == "cctv" && media != null &&
                    media.optString("capture_identity") == selection && WebVideoCctvCapture.page(url,media) == page
                val miguEnabled = bilibiliBeta && selection.isNotEmpty() && page.site == "migu" && media != null &&
                    media.optString("capture_identity") == selection && WebVideoMiguCapture.page(url,media) == page
                val mangoEnabled = bilibiliBeta && selection.isNotEmpty() && page.site == "mgtv" && media != null &&
                    media.optString("capture_identity") == selection && WebVideoMangoCapture.page(url,media) == page
                val youkuEnabled = bilibiliBeta && selection.isNotEmpty() && page.site == "youku" && media != null &&
                    media.optString("capture_identity") == selection && WebVideoYoukuCapture.page(url,media) == page
                val niconicoEnabled=bilibiliBeta && selection.isNotEmpty() && page.site=="niconico" && media!=null &&
                    media.optString("capture_identity")==selection && WebVideoNiconicoCapture.page(url,media)==page
                val twitchEnabled=bilibiliBeta && selection.isNotEmpty() && page.site=="twitch" && media!=null &&
                    media.optString("capture_identity")==selection && WebVideoTwitchCapture.page(url,media)==page
                val tiktokEnabled=bilibiliBeta && selection.isNotEmpty() && page.site=="tiktok" && media!=null &&
                    media.optString("capture_identity")==selection && WebVideoTikTokCapture.page(url,media)==page
                val instagramEnabled=bilibiliBeta && selection.isNotEmpty() && page.site=="instagram" && media!=null &&
                    media.optString("capture_identity")==selection && WebVideoInstagramCapture.page(url,media)==page
                val tedEnabled=bilibiliBeta && selection.isNotEmpty() && page.site=="ted" && media!=null &&
                    media.optString("capture_identity")==selection && WebVideoTedCapture.page(url,media)==page
                val redbullEnabled=bilibiliBeta && selection.isNotEmpty() && page.site=="redbull" && media!=null &&
                    media.optString("capture_identity")==selection && WebVideoRedBullCapture.page(url,media)==page
                val streamableEnabled=bilibiliBeta && selection.isNotEmpty() && page.site=="streamable" && media!=null &&
                    media.optString("capture_identity")==selection && WebVideoStreamableCapture.page(url,media)==page
                val redditEnabled=bilibiliBeta && selection.isNotEmpty() && page.site=="reddit" && media!=null &&
                    media.optString("capture_identity")==selection && WebVideoRedditCapture.page(url,media)==page
                val naverEnabled=bilibiliBeta && selection.isNotEmpty() && page.site=="naver" && media!=null &&
                    media.optString("capture_identity")==selection && WebVideoNaverCapture.page(url,media)==page
                val archiveEnabled=bilibiliBeta && selection.isNotEmpty() && page.site=="archive" && media!=null &&
                    media.optString("capture_identity")==selection && WebVideoArchiveCapture.page(url,media)==page
                val odyseeEnabled=bilibiliBeta && selection.isNotEmpty() && page.site=="odysee" && media!=null &&
                    media.optString("capture_identity")==selection && WebVideoOdyseeCapture.page(url,media)==page
                val dailymotionEnabled=bilibiliBeta && selection.isNotEmpty() && page.site=="dailymotion" && media!=null &&
                    media.optString("capture_identity")==selection && WebVideoDailymotionCapture.page(url,media)==page
                val iqiyiEnabled = bilibiliBeta && selection.isNotEmpty() && page.site == "iqiyi" && media != null &&
                    media.optString("capture_identity") == selection && WebVideoIqiyiCapture.page(url,media) == page
                if (bilibiliBeta && !bilibiliEnabled && !douyinEnabled && !weiboEnabled && !tencentEnabled && !mangoEnabled && !miguEnabled && !cctvEnabled && !youkuEnabled && !iqiyiEnabled && !niconicoEnabled && !twitchEnabled && !tiktokEnabled && !instagramEnabled && !tedEnabled && !redbullEnabled && !naverEnabled && !redditEnabled && !streamableEnabled && !archiveEnabled && !odyseeEnabled && !dailymotionEnabled)
                    throw ExtractionFailure("browser_playback_required")
                val browserQuality = networkEnabled || bilibiliEnabled || douyinEnabled || weiboEnabled || tencentEnabled || mangoEnabled || miguEnabled || cctvEnabled || youkuEnabled || iqiyiEnabled || niconicoEnabled || twitchEnabled || tiktokEnabled || instagramEnabled || tedEnabled || redbullEnabled || naverEnabled || redditEnabled || streamableEnabled || archiveEnabled || odyseeEnabled || dailymotionEnabled
                // CCTV validates the programme and complete timeline itself; its ordinary HLS can be smaller.
                val requireBrowserQuality = browserQuality && !cctvEnabled
                // The browser already selected this quality using the user's site session.
                // Do not force its member/4K stream through the extractor's default 1080p cap.
                // Establish the playable baseline before trying higher YouTube qualities.
                val youtube = page.site == "youtube"
                val maxHeight = WebVideoBrowserCapture.maximumHeight(media, browserQuality, BuildConfig.DEBUG)
                    .let { if (youtube && !browserQuality) maxOf(it, 2160) else it }
                val capabilityReports = mutableSetOf<WebVideoCapabilities.Report>()
                val capabilities = WebVideoCapabilities(maxHeight, hdr = youtube, rejected = { report ->
                    // Bounded per explicit Bilibili attempt; repeated final binding checks do not spam.
                    if (bilibiliVod && capabilityReports.size < 4 && capabilityReports.add(report))
                        report.details(id).forEach { CrashTrail.mark("web_beta.capability", it) }
                })::accepts
                val deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(30)
                val network = WebVideoNetworkCapture({ uri, headers, prefix ->
                    readBrowserResource(uri, headers, prefix, attempt, deadline)
                }, capabilities)
                attempt.stage = "browser_capture"
                var route = if(dailymotionEnabled) "browser_dailymotion" else if(instagramEnabled) "browser_instagram" else if(odyseeEnabled) "browser_odysee" else if(archiveEnabled) "browser_archive" else if(naverEnabled) "browser_naver" else if(redditEnabled) "browser_reddit" else if(streamableEnabled) "browser_streamable" else if(redbullEnabled) "browser_redbull" else if(tedEnabled) "browser_ted" else if(tiktokEnabled) "browser_tiktok" else if(twitchEnabled) "browser_twitch" else if(niconicoEnabled) "browser_niconico" else if (iqiyiEnabled) "browser_iqiyi" else if (youkuEnabled) "browser_youku" else if (cctvEnabled) "browser_cctv" else if (miguEnabled) "browser_migu" else if (mangoEnabled) "browser_mgtv" else if (tencentEnabled) "browser_tencent" else if (weiboEnabled) "browser_weibo" else if (douyinEnabled) "browser_douyin" else if (bilibiliEnabled) "browser_bilibili" else if (networkEnabled) "browser_network" else "browser_direct"
                val session by lazy { attempt.stage = "session"; (attempt.cookies ?: cookies)(page.url) }
                val legacy = if (!browserQuality || media.optBoolean("server")) media?.let {
                    WebVideoBrowserCapture.formats(it, if (it.optBoolean("server")) org.json.JSONArray() else session) { uri, headers ->
                        readBrowserResource(uri, headers, false, attempt, deadline)
                    }
                } else null
                var networkFormatsFound = false
                val (info, initial) = if (bilibiliEnabled) {
                    val captured = WebVideoBilibiliCapture.formats(page, media)
                        ?: throw ExtractionFailure(WebVideoBilibiliCapture.unavailableReason(media))
                    attempt.stage = "selection"
                    val selected = try { selectBilibiliFormat(page, captured, capabilities, id) }
                    catch (error: ExtractionFailure) {
                        if (error.code == "browser_format_unsupported") {
                            // Inspect same-quality HEVC declarations without fetching them or replacing
                            // the observed pair. Diagnostics must never mask the original failure.
                            runCatching { WebVideoBilibiliHevcDiagnostics.log(page, media, maxHeight, id) }
                                .onFailure { CrashTrail.mark("web_beta.hevc", "id=$id diagnostic_query_error=true") }
                        }
                        throw error
                    }
                    attempt.check()
                    captured to selected
                } else WebVideoResolution.select(page, {
                    if (media?.optBoolean("server") == true) legacy
                    else if (douyinEnabled) WebVideoDouyinCapture.resolve(page, media, network)
                    else if (weiboEnabled) WebVideoWeiboCapture.resolve(page, media, network)
                    else if (tencentEnabled) WebVideoTencentCapture.resolve(page,media,network)
                    else if (cctvEnabled) WebVideoCctvCapture.resolve(page,media,network)
                    else if (miguEnabled) WebVideoMiguCapture.resolve(page,media,network)
                    else if (mangoEnabled) WebVideoMangoCapture.resolve(page,media,network)
                    else if(twitchEnabled) WebVideoTwitchCapture.resolve(page,media,network)
                    else if(tiktokEnabled) WebVideoTikTokCapture.resolve(page,media,network)
                    else if(instagramEnabled) WebVideoInstagramCapture.resolve(page,media,network)
                    else if(tedEnabled) WebVideoTedCapture.resolve(page,media,network)
                    else if(redbullEnabled) WebVideoRedBullCapture.resolve(page,media,network)
                    else if(streamableEnabled) WebVideoStreamableCapture.resolve(page,media,network)
                    else if(redditEnabled) WebVideoRedditCapture.resolve(page,media,network)
                    else if(naverEnabled) WebVideoNaverCapture.resolve(page,media,network)
                    else if(archiveEnabled) WebVideoArchiveCapture.resolve(page,media,network)
                    else if(odyseeEnabled) WebVideoOdyseeCapture.resolve(page,media,network)
                    else if(dailymotionEnabled) WebVideoDailymotionCapture.resolve(page,media,network)
                    else if(niconicoEnabled) WebVideoNiconicoCapture.resolve(page,media,network)
                    else if (youkuEnabled) WebVideoYoukuCapture.resolve(page,media,network)
                    else if (iqiyiEnabled) WebVideoIqiyiCapture.resolve(page,media,network)
                    else if (networkEnabled) network.resolve(page, media).also { networkFormatsFound = it != null }
                    else legacy?.takeIf { page.site in setOf("weibo", "tiktok", "instagram", "facebook", "twitter", "reddit") || !media?.optString("layout").isNullOrEmpty() }
                }, {
                    attempt.check()
                    // Opt-in means keep the website's stream/quality. If that stream cannot be
                    // transferred, do not silently replace a member stream with a public preview.
                    if (browserQuality || publicPage == null) {
                        if (douyinEnabled && network.inspectedFiles > 0 && network.videoFiles > 0 && network.audioFiles == 0)
                            throw ExtractionFailure("browser_audio_missing")
                        if (page.site == "browser" && media != null)
                            throw unavailableCapture(if (networkFormatsFound) "format_selection" else "network_capture", media,
                                refusal = if (networkFormatsFound) "" else network.refusal)
                        throw ExtractionFailure("browser_playback_required")
                    }
                    route = "extractor"
                    attempt.stage = "session"
                    val savedCookies = session
                    attempt.check()
                    try { extract(app, page, attempt, savedCookies) } catch (error: Exception) {
                        if (pgc) throw error
                        val fallback = media?.let { WebVideoBrowserCapture.formats(it, savedCookies) } ?: throw error
                        route = "browser_direct"; fallback
                    }
                }, capabilities, attempt::check, preserveTransportFailure = streamableEnabled, legacyFallback = {
                    if (browserQuality) null else legacy?.also { route = "browser_direct" }
                })
                if (requireBrowserQuality && !WebVideoNetworkCapture.keepsQuality(initial.video, media)) {
                    if (page.site == "browser") throw unavailableCapture("quality", media, initial.video)
                    throw ExtractionFailure("browser_playback_required")
                }
                if (pgc && kotlin.math.abs(initial.durationSeconds - media!!.getDouble("duration")) > maxOf(2.0, initial.durationSeconds * .01))
                    throw ExtractionFailure("browser_playback_required")
                var selected = initial
                attempt.stage = "projection"
                fun projectionFor(track: WebVideoTrack): JSONObject? =
                    (if (network.projections.containsKey(track.url)) network.projections[track.url] else inspectProjection(track, attempt))
                        ?: WebVideoPageProjection.parse(track.pageLayout)
                var projection = projectionFor(selected.video)
                if (projection != null && !browserQuality) {
                    val immersive = WebVideoFormats.select(selected.page, info, WebVideoCapabilities(maxOf(2160, maxHeight), hdr = youtube)::accepts)
                    if (immersive.video.formatId != selected.video.formatId) {
                        val actual = projectionFor(immersive.video)
                        // A flat preview is not a replacement for a verified immersive representation.
                        if (actual != null) { selected = immersive; projection = actual }
                    }
                }
                require(selected.video.projectionHint.isEmpty() || projection != null) { "Missing immersive metadata" }
                require(selected.video.pageLayout.isEmpty() || projection != null) { "Unsupported page layout" }
                val bilibiliCid = if (bilibiliEnabled) info.getString("bilibili_cid") else null
                val resolved = WebVideoDescriptor(selected.page, selected.title, selected.video, selected.audio,
                    selected.durationSeconds, projection = projection, silent = selected.silent, bilibiliCid = bilibiliCid)
                val descriptor = if (youtube && route == "extractor" && !browserQuality) {
                    val publicInfo by lazy {
                        extract(app, page, attempt, org.json.JSONArray(), stereoRetry = true)
                    }
                    val base = if (session.length() == 0) resolved else preferStereo180(resolved, { publicInfo },
                        capabilities, { track -> inspectProjection(track, attempt) }, attempt::check)
                    preferHigherQuality(base, if (base === resolved) info else publicInfo,
                        WebVideoCapabilities(4320, hdr = true)::accepts, { track -> inspectProjection(track, attempt) }, attempt::check)
                } else resolved
                // EME or SPA replacement can arrive while network probes run. Never publish an
                // old representation after the page switched content or acquired MediaKeys.
                if (media != null && route == "extractor" && !pgc && startTab != null) {
                    val current = browserPage()
                    addressChange(page, startTab, current, current?.let { browserMedia(it.second) })?.let { throw ExtractionFailure(it) }
                } else if (media != null) {
                    val latest = currentMedia() ?: throw ExtractionFailure("browser_page_changed")
                    if (latest.optBoolean("protected")) throw ExtractionFailure("protected_content")
                    if (latest.optString("capture_identity") != media.optString("capture_identity") || latest.optBoolean("network_enabled") != networkEnabled)
                        throw ExtractionFailure("browser_page_changed")
                    if (page.site == "browser" && selected.silent) {
                        val format = info.getJSONArray("formats").getJSONObject(0)
                        val width = format.optInt("display_width", selected.video.width)
                        if (latest.optString("source") != media.optString("source") ||
                            !WebVideoNetworkCapture.matchesRenderedFile(latest, width, selected.video.height, selected.durationSeconds))
                            throw ExtractionFailure("browser_stream_changed")
                    }
                    if (media.optBoolean("server") && WebVideoBrowserCapture.serverPage(url, latest)?.url != page.url)
                        throw ExtractionFailure("browser_stream_changed")
                    if (pgc && WebVideoBilibiliCapture.episodePage(sourcePage, latest) != page)
                        throw ExtractionFailure("browser_page_changed")
                    if (weiboEnabled) {
                        val current = WebVideoWeiboCapture.candidate(page,latest) ?: throw ExtractionFailure("browser_stream_changed")
                        if (current.optString("source") != media.optString("source") ||
                            current.getJSONArray("network").getJSONObject(0).getString("url") != selected.video.url.toString() ||
                            current.optInt("width") != selected.video.width || current.optInt("height") != selected.video.height)
                            throw ExtractionFailure("browser_stream_changed")
                    }
                    if (iqiyiEnabled && !WebVideoIqiyiCapture.keeps(page,media,latest,selected.video))
                        throw ExtractionFailure("browser_stream_changed")
                    if(twitchEnabled && !WebVideoTwitchCapture.keeps(page,media,latest,selected.video))
                        throw ExtractionFailure("browser_playback_required")
                    if(tiktokEnabled && !WebVideoTikTokCapture.keeps(page,media,latest,selected.video))
                        throw ExtractionFailure("browser_playback_required")
                    if(instagramEnabled && !WebVideoInstagramCapture.keeps(page,media,latest,selected.video))
                        throw ExtractionFailure("browser_playback_required")
                    if(tedEnabled && !WebVideoTedCapture.keeps(page,media,latest,selected.video))
                        throw ExtractionFailure("browser_playback_required")
                    if(redbullEnabled && !WebVideoRedBullCapture.keeps(page,media,latest,selected.video))
                        throw ExtractionFailure("browser_playback_required")
                    if(streamableEnabled && !WebVideoStreamableCapture.keeps(page,media,latest,selected.video))
                        throw ExtractionFailure("browser_playback_required")
                    if(redditEnabled && !WebVideoRedditCapture.keeps(page,media,latest,selected.video))
                        throw ExtractionFailure("browser_playback_required")
                    if(naverEnabled && !WebVideoNaverCapture.keeps(page,media,latest,selected.video))
                        throw ExtractionFailure("browser_playback_required")
                    if(archiveEnabled && !WebVideoArchiveCapture.keeps(page,media,latest,selected.video))
                        throw ExtractionFailure("browser_playback_required")
                    if(odyseeEnabled && !WebVideoOdyseeCapture.keeps(page,media,latest,selected.video))
                        throw ExtractionFailure("browser_playback_required")
                    if(dailymotionEnabled && !WebVideoDailymotionCapture.keeps(page,media,latest,selected.video))
                        throw ExtractionFailure("browser_playback_required")
                    if(niconicoEnabled && !WebVideoNiconicoCapture.keeps(page,media,latest,selected.video))
                        throw ExtractionFailure("browser_stream_changed")
                    if (youkuEnabled && !WebVideoYoukuCapture.keeps(page,media,latest,selected.video))
                        throw ExtractionFailure("browser_stream_changed")
                    if (cctvEnabled && !WebVideoCctvCapture.keeps(page,media,latest,selected.video))
                        throw ExtractionFailure("browser_stream_changed")
                    if (miguEnabled && !WebVideoMiguCapture.keeps(page,media,latest,selected.video))
                        throw ExtractionFailure("browser_stream_changed")
                    if (mangoEnabled && !WebVideoMangoCapture.keeps(page,media,latest,selected.video))
                        throw ExtractionFailure("browser_stream_changed")
                    if (tencentEnabled) {
                        val current = WebVideoTencentCapture.candidate(page,latest) ?: throw ExtractionFailure("browser_stream_changed")
                        val data = current.getJSONObject("tencent")
                        if (current.optString("source") != media.optString("source") || data.optString("playlist") != media.getJSONObject("tencent").optString("playlist") ||
                            (if(data.optString("playlist").isEmpty()) current.getJSONArray("network").getJSONObject(0).getString("url") else data.getString("manifest_url")) != selected.video.url.toString() ||
                            current.optInt("width") != selected.video.width || current.optInt("height") != selected.video.height)
                            throw ExtractionFailure("browser_stream_changed")
                    }
                    if (douyinEnabled) {
                        if(!WebVideoDouyinCapture.keeps(page,media,latest))throw ExtractionFailure("browser_stream_changed")
                        val current = WebVideoDouyinCapture.candidate(page, latest) ?: throw ExtractionFailure("browser_stream_changed")
                        if (current.optString("source") != selected.video.url.toString()) throw ExtractionFailure("browser_stream_changed")
                        if (current.getJSONObject("douyin").optString("observed_audio") != selected.audio?.url?.toString().orEmpty())
                            throw ExtractionFailure("browser_stream_changed")
                    }
                    if (bilibiliEnabled) {
                        val current = WebVideoBilibiliCapture.formats(page, latest) ?: throw ExtractionFailure(WebVideoBilibiliCapture.unavailableReason(latest))
                        val pair = selectBilibiliFormat(page, current, capabilities, id)
                        if (current.optString("bilibili_cid") != bilibiliCid ||
                            pair.video.url != selected.video.url || pair.audio?.url != selected.audio?.url)
                            throw ExtractionFailure("browser_stream_changed")
                    }
                    if (requireBrowserQuality && !WebVideoNetworkCapture.keepsQuality(selected.video, latest))
                        throw ExtractionFailure("browser_quality_changing")
                }
                synchronized(this) {
                    if (closed || active !== attempt || attempt.cancelled.get()) return@submit
                    ready(descriptor)
                    state = descriptor.publicJson().put("id", id).put("state", "ready").put("resolution_route", route)
                    if (bilibiliVod) CrashTrail.mark("web_beta.resolved", "id=$id")
                }
            } catch (error: Exception) {
                synchronized(this) {
                    if (!closed && active === attempt && !attempt.cancelled.get()) {
                        val code = failureCode(error, attempt.stage)
                        if (bilibiliVod) CrashTrail.mark("web_beta.resolve_failed", "id=$id stage=${attempt.stage} code=$code")
                        state = JSONObject().put("id", id).put("state", "error")
                            .put("error", "Video extraction failed. Try the web page or another video.")
                            .put("error_code", code).put("stage", attempt.stage)
                        (error as? ExtractionFailure)?.capture?.let { state.put("capture", it) }
                    }
                }
            } finally { attempt.process?.destroyForcibly(); attempt.process = null }
        }
        return id
    }
    @Synchronized fun snapshot(): String = state.toString()
    @Synchronized fun fallback(uri: String, take: (String) -> WebVideoDescriptor?): Boolean {
        val lower = take(uri) ?: return false
        if (state.optString("uri") == uri && state.optString("state") == "ready")
            state = lower.publicJson().put("id", state.optInt("id")).put("state", "ready")
                .put("resolution_route", "extractor").put("quality_fallback", true)
        return true
    }
    @Synchronized fun cancel() {
        active?.cancel(); active = null; job?.cancel(true); job = null
        state = JSONObject().put("state", "idle")
    }
    override fun close() { synchronized(this) { closed = true; cancel() }; executor.shutdownNow() }

    private fun selectBilibiliFormat(page: WebVideoPage, info: JSONObject, accepts: (WebVideoTrack) -> Boolean, id: Int): WebVideoDescriptor =
        try {
            WebVideoFormats.select(page, info, accepts).also { logBilibiliFormat(id, it.video, true) }
        } catch (error: WebVideoFormats.DecoderRejected) {
            logBilibiliFormat(id, error.track, false)
            throw ExtractionFailure("browser_format_unsupported")
        }

    private fun logBilibiliFormat(id: Int, track: WebVideoTrack, supported: Boolean) {
        val codec = track.videoCodec.substringBefore('.').takeIf { it in setOf("avc1", "hev1", "hvc1", "av01") } ?: "other"
        val av1Profile = if (codec == "av01") WebVideoCapabilities.av1SdrProfile(track.videoCodec) else null
        CrashTrail.mark("web_beta.format", "id=$id codec=$codec av1_profile=$av1Profile ${track.width}x${track.height} fps=${track.fps} supported=$supported")
    }

    private fun readBrowserResource(uri: java.net.URI, headers: Map<String, String>, prefix: Boolean,
        attempt: Attempt, deadline: Long): Pair<java.net.URI, ByteArray> {
        attempt.check(); check(System.nanoTime() < deadline)
        val http = RemoteMediaHttp(policy = NetworkProxy.browser); attempt.probe = http
        try {
            return WebVideoBrowserResourceReader.read(uri, headers, prefix, http) {
                attempt.check(); check(System.nanoTime() < deadline)
            }
        } finally { attempt.probe = null; http.close() }
    }

    /** Some headset network paths intermittently cut connections. Retry once; a stream that
     * declares no projection is then treated as flat rather than failing the whole handoff,
     * while hinted immersive streams still require readable metadata (checked by the caller). */
    private fun inspectProjection(track: WebVideoTrack, attempt: Attempt): JSONObject? {
        repeat(2) { tries ->
            try { return readProjection(track, attempt) }
            catch (error: Exception) {
                attempt.check()
                if (error is IllegalArgumentException) throw error // Malformed metadata, not transport.
                if (tries == 1) { if (track.projectionHint.isEmpty() && track.pageLayout.isEmpty()) return null; throw error }
            }
        }
        return null
    }
    private fun readProjection(track: WebVideoTrack, attempt: Attempt): JSONObject? {
        attempt.check()
        if (track.transport != "file") return null
        val http = RemoteMediaHttp(policy = NetworkProxy.browser)
        attempt.probe = http
        val deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(25)
        try {
            attempt.check()
            // Small bounded header read; signed URLs/headers stay on the resolver worker.
            val c = http.open(track.url, "bytes=0-${SphericalVideoMetadata.PREFIX_LIMIT-1}", track.headers)
            try {
                val data = c.inputStream.use { input ->
                    val buffer = ByteArray(SphericalVideoMetadata.PREFIX_LIMIT)
                    var size = 0
                    // DASH init segments are a few KiB; stop at the media data instead of
                    // pulling the full 2 MiB prefix (twice for immersive candidates).
                    while (size < buffer.size && !SphericalVideoMetadata.headerComplete(buffer, size)) {
                        attempt.check()
                        check(System.nanoTime() < deadline) { "Projection read timed out" }
                        val n = input.read(buffer, size, minOf(16384, buffer.size - size))
                        if (n < 0) break
                        size += n
                    }
                    buffer.copyOf(size)
                }
                return SphericalVideoMetadata.parse(data)
            } finally { http.release(c) }
        } finally { attempt.probe = null; http.close() }
    }

    private fun extract(app: Context, page: WebVideoPage, attempt: Attempt, cookies: org.json.JSONArray,
        stereoRetry: Boolean = false): JSONObject {
        // Bootstrap the pinned Android Python/QuickJS distribution; no downloader/update API is used.
        YoutubeDL.init(app)
        attempt.check()
        val bin = File(app.applicationInfo.nativeLibraryDir)
        val python = File(app.noBackupFilesDir, "youtubedl-android/packages/python/usr")
        val script = prepareScript(app)
        val bootstrap = app.assets.open("web-video/extract.py").bufferedReader().use { it.readText() }
        attempt.stage = "session"
        val session = cookies.toString().toByteArray(Charsets.UTF_8)
        require(session.size <= 256 * 1024)
        attempt.check()
        attempt.stage = "extraction"
        val command = listOf(File(bin, "libpython.so").absolutePath, "-c", bootstrap,
            script.absolutePath, if (stereoRetry) "" else File(bin, "libqjs.so").absolutePath, page.url)
        val process = ProcessBuilder(command).apply {
            environment().apply {
                put("LD_LIBRARY_PATH", File(python, "lib").absolutePath)
                put("SSL_CERT_FILE", File(python, "etc/tls/cert.pem").absolutePath)
                put("PYTHONHOME", python.absolutePath)
                put("PYTHONDONTWRITEBYTECODE", "1")
                put("HOME", python.absolutePath); put("TMPDIR", app.cacheDir.absolutePath)
                // Keep the existing debug Wi-Fi proxy fixture in default mode.
                val route = NetworkProxy.browser
                if (route.enabled) extractorProxy(this, route)
                else if (BuildConfig.DEBUG) System.getProperty("https.proxyHost")?.takeIf { it.isNotBlank() }?.let { host ->
                    val proxy = "http://$host:${System.getProperty("https.proxyPort") ?: "80"}"
                    put("HTTPS_PROXY", proxy); put("HTTP_PROXY", proxy)
                }
            }
        }.start()
        attempt.process = process
        val readers = Executors.newFixedThreadPool(2) { Thread(it, "WebVideoOutput") }
        try {
            attempt.check() // Cancellation between ProcessBuilder.start and publication also kills it.
            val out = readers.submit<String> { readBounded(process.inputStream, 8 * 1024 * 1024, process) }
            val err = readers.submit<String> { readBounded(process.errorStream, 64 * 1024, process) }
            try { process.outputStream.use { it.write(session) } } finally { session.fill(0) }
            if (!process.waitFor(if (stereoRetry) 25L else 75L, TimeUnit.SECONDS)) throw ExtractionFailure("timeout")
            attempt.check()
            if (process.exitValue() != 0) {
                // Only a fixed category crosses into diagnostics; raw errors can contain credentials
                // or signed CDN query strings and must never be copied into the UI/logs.
                val diagnostic = runCatching { err.get(5, TimeUnit.SECONDS).lowercase() }.getOrDefault("")
                if (BuildConfig.DEBUG) {
                    // Debug builds name the failure type only: fixed tokens, never URLs or cookies.
                    val kinds = Regex("\\[ssl: [a-z_]+]|timed out|http error [0-9]{3}|[a-z]+error\\b").findAll(diagnostic).map { it.value }.distinct().take(6)
                    android.util.Log.w("WebVideoResolver", "extractor exit ${process.exitValue()}: ${kinds.joinToString()}")
                }
                throw ExtractionFailure(when {
                    "drm" in diagnostic -> "protected_content"
                    "bilibili preview" in diagnostic -> "browser_playback_required"
                    "impersonat" in diagnostic -> "browser_playback_required"
                    "fresh cookies" in diagnostic || "cookies are needed" in diagnostic -> "browser_session_required"
                    "sign in" in diagnostic || "login" in diagnostic || "logged-in" in diagnostic || "authentication is required" in diagnostic -> "login_required"
                    "geo" in diagnostic || "your country" in diagnostic -> "region_restricted"
                    "po token" in diagnostic -> "proof_token_required"
                    "http error 403" in diagnostic || "http error 412" in diagnostic -> "site_rejected"
                    "timed out" in diagnostic || "name resolution" in diagnostic || "unable to download" in diagnostic ||
                        "[ssl: unexpected_eof" in diagnostic || "eof occurred" in diagnostic || "connection reset" in diagnostic ||
                        "remote end closed" in diagnostic -> "network_failed"
                    "unavailable" in diagnostic || "no longer available" in diagnostic || "private video" in diagnostic || "not found" in diagnostic -> "video_unavailable"
                    "javascript" in diagnostic || "quickjs" in diagnostic -> "javascript_failed"
                    else -> "extractor_failed"
                })
            }
            val json = out.get(5, TimeUnit.SECONDS)
            err.get(5, TimeUnit.SECONDS) // Drain, but never log diagnostics containing signed URLs/cookies.
            return JSONObject(json)
        } finally {
            session.fill(0)
            process.destroyForcibly(); process.inputStream.close(); process.errorStream.close(); process.outputStream.close()
            readers.shutdownNow()
        }
    }
    private fun readBounded(input: InputStream, limit: Int, process: Process): String {
        val output = java.io.ByteArrayOutputStream()
        val buffer = ByteArray(8192)
        input.use { while (true) {
            val n = it.read(buffer); if (n < 0) break
            if (output.size() + n > limit) { process.destroyForcibly(); error("Extractor output too large") }
            output.write(buffer, 0, n)
        } }
        return output.toString("UTF-8")
    }
    private fun prepareScript(app: Context): File {
        val manifest = JSONObject(app.assets.open("web-video/runtime.json").bufferedReader().use { it.readText() })
        val hash = manifest.getString("sha256")
        require(hash.matches(Regex("[0-9a-f]{64}")))
        val directory = File(app.noBackupFilesDir, "web-video").apply { mkdirs() }
        val target = File(directory, "yt-dlp-$hash.zip")
        fun digest(file: File): String {
            val d = java.security.MessageDigest.getInstance("SHA-256")
            file.inputStream().use { input -> val buffer = ByteArray(65536); while (true) {
                val n = input.read(buffer); if (n < 0) break; d.update(buffer, 0, n)
            } }
            return d.digest().joinToString("") { "%02x".format(it) }
        }
        if (!target.isFile || digest(target) != hash) {
            val temporary = File(directory, "runtime.tmp")
            try {
                app.assets.open("web-video/yt-dlp.zip").use { input -> temporary.outputStream().use { input.copyTo(it) } }
                check(digest(temporary) == hash) { "Extractor runtime integrity check failed" }
                check(temporary.renameTo(target)) { "Extractor runtime installation failed" }
            } finally { temporary.delete() }
        }
        return target
    }
}
