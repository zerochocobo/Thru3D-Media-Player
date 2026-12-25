"""Reuse the headset browser's site checks and stream selection in the Windows service."""
import re

from isolation import ROOT, safe

APP = "android/web-browser/src/main/java/org/vrpassthroughplayer/plugin/"
PLUGIN = "android/player-plugin/src/main/java/org/vrpassthroughplayer/plugin/"
SITES = """Archive BetaVisibility BilibiliLive BilibiliPage CaptureDiagnostics Cctv Dailymotion DirectFile Douyin Instagram Iqiyi
Mango MediaPolicy Migu Naver NetworkMedia NetworkPolicy Niconico Odysee PlaybackHold PlexMedia Reddit ServerMedia
Streamable Ted Tencent TikTok Twitch Weibo Youku""".split()
CAPTURE = """Archive Bilibili Browser Cctv Dailymotion Douyin Instagram Iqiyi Mango Migu Naver Network Niconico Odysee Plex RedBull
Reddit Streamable Ted Tencent TikTok Twitch Weibo Youku""".split()
VIDEO = """BilibiliHevcDiagnostics BilibiliLive BrowserResourceReader DirectFile
InternationalPages IqiyiResources LiveHls LivePlaylist Mp4Header PageProjection RequestHeaders Resolution""".split()
FILES = [APP+"WebVideoSessionScope.kt"] + [APP+"WebBrowser"+n+".kt" for n in SITES] + [PLUGIN+"WebVideo"+n+"Capture.kt" for n in CAPTURE] + \
        [PLUGIN+"WebVideo"+n+".kt" for n in VIDEO] + [PLUGIN+n+".kt" for n in ("SphericalVideoMetadata","OriginReadState","ArchiveRangePacer","Mp4AudioPacketCache")]
ADAPTED = [APP+"WebBrowser.kt", APP+"WebBrowserRedBull.kt", APP+"WebBrowserTencentSports.kt"] + \
          [PLUGIN+n+".kt" for n in ("WebVideoResolver","WebVideoStreams","WebVideoDescriptor","WebVideoHls","WebVideoCapabilities",
              "WebVideoContainer","WebVideoTsDimensions","Mp4InterleavePolicy","LocalStreamServer","HttpRangeStreamSource")]
SHARED = FILES+ADAPTED


def read(name):
    return safe(ROOT/name).read_text(encoding="utf8")


def cut(text, start, end, keep=False):
    if text.count(start) != 1:
        raise ValueError("Review shared browser boundary " + start.strip())
    i = text.index(start)
    j = text.index(end, i)
    return text[i:j] if not keep else text[:i]+text[j:]


def edit(text, old, new, count=1):
    if text.count(old) != count:
        raise ValueError("Review shared browser text " + old.strip())
    return text.replace(old, new)


def sites(prefix):
    web = read(APP+"WebBrowser.kt")
    clicks = cut(web, "        val sources = mutableMapOf<WebExtension.Port, JSONArray>()", "        var fullScreen = false")
    report = cut(web, '                        if (tab.pauseToken > 0 && data.optLong("pause_token")', "                        pendingRetention?.takeIf") + \
        cut(web, "                        val safe = JSONArray()\n", "                        updateFullscreen(tab)\n                        tab.sources") + \
        "                        tab.sources[port] = privateSources\n"
    policy = cut(web, "    private fun bilibiliEligible(tab: Tab)", "    /** Debug-only A/B/C/P0b") + \
        cut(web, "    private fun networkPolicy(tab: Tab) = JSONObject()", "    private fun sendNetworkPolicy(tab: Tab) {")
    chosen = cut(web, "            val candidates = if (!closed.get() && active && tab != null", "            result.complete(chosen")
    state = cut(web, "        val videos = JSONArray()\n        tab?.media", '            .put("fullscreen_request"')
    actions = cut(web, '            "release_retained_page" -> {', '            "focus" -> focusWindow(id)')
    owner = cut(web, "    private fun handoffPage(url: String)", "    /** Keep docshell/DOM/ports.")
    drop = re.findall(r"tab\.(\w+)\.remove\(port\)", cut(web,
        "                        tab.ports.remove(port); tab.media.remove(port);", "                        updateFullscreen(tab); publish()"))
    return prefix + """
import org.json.JSONArray
import org.json.JSONObject

/** Generated from WebBrowser.kt: page reports, site policy and return actions, without Gecko. */
internal class WebSites {
    class Playback { fun pause() {}; fun play() {} }
    class Tab(val id: Int) {
        val window = 1
        val awake = true
        var incognito = false // of a private window
        var url = "about:blank"
        var title = ""
        var navigation = 0L
        var playback: Playback? = null
        var playing = false
        var pauseToken = 0L
        var pauseWasPlaying = false
        var pauseHasDom = false
        val pauseReports = mutableMapOf<WebExtension.Port, Pair<Long, Boolean>>()
        val ports = mutableMapOf<WebExtension.Port, Long>()
        val media = mutableMapOf<WebExtension.Port, JSONArray>()
        var bilibiliProbe = "off"
        var douyinCaptureEnabled = true
        val pageBetaVisibility = WebBrowserBetaVisibility()
        var policy = ""
        var visibility = ""
""" + clicks + """    }
    private class Slot(val tab: Int)
    private val closed = java.util.concurrent.atomic.AtomicBoolean(false)
    private val tabs = mutableListOf<Tab>()
    private val playbackHold = WebBrowserPlaybackHold()
    private val choices = WebBrowserNetworkPolicy("{}") {}
    private var nextBetaRequest = 0L
    private var active = false
    private var shown = 0
    private fun networkPolicy() = choices
    private fun mediaDiagnosticsEnabled() = false
    private fun syncPlaybackPriority() {}
    private fun window(id: Int) = Slot(shown)
    private fun current() = tabs.firstOrNull { it.id == shown }
    private fun tab(id: Int) = tabs.firstOrNull { it.id == id } ?: Tab(id).also(tabs::add)
""" + policy + owner + """
    private fun extractionSources(tab: Tab): List<JSONObject> =
        tab.sources.values.flatMap { list -> (0 until list.length()).map { list.getJSONObject(it) } }
    @Synchronized fun media(url: String, selection: String): JSONObject? {
            val tab = current()
""" + chosen + """            return chosen?.let { JSONObject(it.toString()).put("title", tab?.title.orEmpty()) }
    }
    @Synchronized fun page(): Pair<Int, String>? = current()?.takeIf { active }?.let { it.id to it.url }
    @Synchronized fun focus(id: Int, url: String, title: String, navigation: Long, visible: Boolean): Tab {
        shown = id; active = visible
        val tab = tab(id)
        if (tab.navigation == navigation && !sameHandoffPage(tab.url, url)) {
            // In-page navigation: the last video's evidence and pause end with its address.
            tab.pauseToken = 0; tab.pauseReports.clear(); tab.sources.clear()
            for (media in tab.media.values) for (i in 0 until media.length())
                for (site in listOf("bilibili_ready", "douyin_ready", "weibo_ready")) media.optJSONObject(i)?.put(site, false)
        }
        tab.url = url; tab.title = title
        if (tab.navigation != navigation) {
            // Showing another tab also counts here. Ports end with their own document.
            tab.navigation = navigation
            tab.ports.keys.toList().forEach {
                tab.ports[it] = navigation
                if (tab.pauseToken > 0) it.postMessage(JSONObject().put("action", "release_pause_media").put("token", tab.pauseToken).put("play", false))
            }
            tab.pauseToken = 0; tab.pauseReports.clear()
            playbackHold.invalidate(id)
        }
        return tab
    }
    @Synchronized fun keep(open: Set<Int>) {
        tabs.filter { it.id !in open }.forEach { playbackHold.invalidate(it.id) }
        tabs.removeAll { it.id !in open }
    }
    private fun visibility(tab: Tab) = JSONObject().put("action", "page_beta_visibility")
        .put("visible", tab.id == shown && tab.pageBetaVisibility.visible(tab.window, tab.navigation, false))
    @Synchronized fun connect(id: Int, port: WebExtension.Port, incognito: Boolean = false) {
        val tab = tab(id)
        tab.incognito = incognito
        tab.ports[port] = tab.navigation
        port.postMessage(JSONObject().put("action", "resume"))
        port.postMessage(visibility(tab))
        port.postMessage(networkPolicy(tab))
        if (tab.pauseToken > 0) port.postMessage(JSONObject().put("action", "pause_media").put("token", tab.pauseToken))
    }
    @Synchronized fun disconnect(id: Int, port: WebExtension.Port) {
        val tab = tab(id)
""" + "".join("        tab."+n+".remove(port)\n" for n in dict.fromkeys(drop) if n != "mediaTrace") + """    }
    /** In-page navigation changes which site rules apply without a new document. */
    @Synchronized fun sync() {
        val tab = current() ?: return
        val message = networkPolicy(tab)
        val fresh = message.toString() != tab.policy
        tab.policy = message.toString()
        val button = visibility(tab)
        val changed = button.toString() != tab.visibility
        tab.visibility = button.toString()
        tab.ports.keys.forEach { if (fresh) it.postMessage(message); if (changed) it.postMessage(button) }
    }
    @Synchronized fun message(id: Int, port: WebExtension.Port, data: JSONObject) {
        val tab = tab(id)
        if (tab.ports[port] != tab.navigation || data.optString("type") != "media" || data.toString().length > 256 * 1024) return
        val items = data.optJSONArray("videos") ?: return
""" + report + """    }
    private inline fun dispatch(run: () -> Unit) = run()
    @Synchronized fun action(request: JSONObject) = dispatch {
        val id = 1
        when (request.optString("action")) {
            "page_beta_visibility" -> tabs.firstOrNull { it.id == request.optInt("tab") }?.let {
                it.pageBetaVisibility.update(request, it.window, it.id, it.navigation)
            }
            "retain_page" -> tabs.firstOrNull { it.id == request.optInt("tab") }?.let {
                playbackHold.retain(holdOwner(request), holdOwner(it), pauseConfirmed(it))
            }
""" + actions + """        }
    }
    @Synchronized fun state(tab: Tab?): JSONObject {
""" + state + """            .put("pause_token", tab?.pauseToken ?: 0).put("pause_confirmed", tab != null && pauseConfirmed(tab))
            .put("handoff_url", handoffPage(tab?.url ?: "about:blank")).put("videos", videos)
    }
}
"""


def assemble(prefix):
    resolver = read(PLUGIN+"WebVideoResolver.kt")
    for line in ("import android.content.Context\n", "import com.yausername.youtubedl_android.YoutubeDL\n", "import java.io.File\n"):
        resolver = edit(resolver, line, "")
    resolver = edit(resolver, "WebVideoResolver(private val context: () -> Context?, private val ready", "WebVideoResolver(private val ready")
    resolver = edit(resolver, '                val app = context() ?: error("Activity unavailable")\n', "")
    resolver = edit(resolver, "extract(app, ", "extract(", resolver.count("extract(app, "))
    # The same extraction, deadlines and error names, with the bundled Windows runtime.
    resolver = edit(resolver, "extract(app: Context, ", "extract(")
    resolver = edit(resolver, cut(resolver, "        // Bootstrap the pinned Android Python/QuickJS distribution", '        attempt.stage = "session"\n        val session = cookies'), """        if (!WindowsExtractor.available) throw ExtractionFailure("browser_playback_required")
        attempt.check()
""")
    resolver = edit(resolver, cut(resolver, "        val command = listOf(File(bin,", "        attempt.process = process\n"), "        val process = WindowsExtractor.start()\n")
    resolver = edit(resolver, "try { process.outputStream.use { it.write(session) } } finally", "try { WindowsExtractor.send(process, page, stereoRetry, session) } finally")
    resolver = edit(resolver, cut(resolver, "                if (BuildConfig.DEBUG) {\n                    // Debug builds name the failure type only", "                throw ExtractionFailure(when {"), "")
    resolver = edit(resolver, "            return JSONObject(json)\n", "            return WindowsExtractor.result(page, stereoRetry, json)\n")
    resolver = edit(resolver, cut(resolver, "    private fun prepareScript(app: Context)", "        return target\n    }\n") + "        return target\n    }\n", "")
    # A desktop GPU takes 4K and 8K pages; YouTube steps up to 8K on its own.
    resolver = edit(resolver, "if (youtube && !browserQuality) maxOf(it, 2160) else it", "if (!browserQuality) maxOf(it, if (youtube) 2160 else 4320) else it")
    # The same picture as a plain file seeks at once; a playlist sends whole segments first.
    formats = edit(read(PLUGIN+"WebVideoDescriptor.kt"), '.thenBy { it.dynamicRange == "sdr" }.thenBy { it.bitrate }',
                   '.thenBy { it.dynamicRange == "sdr" }.thenBy { it.transport == "file" }.thenBy { it.bitrate }')
    hls = edit(read(PLUGIN+"WebVideoHls.kt"), 'return publish(ByteSource(rewritten), "playlist.m3u8").also {', """val joined = if (depth == 0) WindowsFragments.join(server, rewritten.toString(Charsets.UTF_8)) else null
            return publish(joined ?: ByteSource(rewritten), if (joined != null) "video.mp4" else "playlist.m3u8").also {""")
    streams = read(PLUGIN+"WebVideoStreams.kt")
    streams = cut(streams, "    /** Use the actual video lease, so another open", "    /** Network worker only.", keep=True)
    streams = edit(streams, cut(streams, "    @Synchronized fun audio(page: String)", "\n    }\n")+"\n    }\n",
                   "    @Synchronized fun audio(page: String): String? = current[page]?.audio\n")
    source = read(PLUGIN+"HttpRangeStreamSource.kt")
    source = edit(source, '{ android.util.Log.i("QuestPlayer", it) }', "{}")
    local = read(PLUGIN+"LocalStreamServer.kt")
    redbull = re.sub(r"(?m)^import android\..*\n", "", read(APP+"WebBrowserRedBull.kt"))
    redbull = edit(redbull, cut(redbull, "    private val supportsAvcFallback by lazy", "    // Gecko can answer"),
                   "    private const val supportsAvcFallback = false\n\n")
    # A clip opened as part of a set has the same player and the same number at the end of its address.
    sports = edit(read(APP+"WebBrowserTencentSports.kt"), 'Regex("/page/([A-Za-z0-9]{11})")', 'Regex("/(?:page|cover/[A-Za-z0-9]{5,32})/([A-Za-z0-9]{11})")')
    # FFmpeg decodes every listed codec in software; the shared size and colour rules stay.
    codecs = re.sub(r"(?m)^import android\..*\n", "", read(PLUGIN+"WebVideoCapabilities.kt"))
    codecs = edit(codecs, cut(codecs, "            MediaCodecList(MediaCodecList", "        // AV1 ISOBMFF"), """            listOf(object : Decoder {
                override val hardware = true
                override val types = setOf("video/avc", "video/hevc", "video/av01", "video/x-vnd.on2.vp9")
                override fun check(track: WebVideoTrack, mime: String, profile: Int?, level: Int?) =
                    if (WindowsDecoders.fits(track)) Check.SUPPORTED else Check.SIZE
            })

""")
    codecs = re.sub(r"MediaCodecInfo\.CodecProfileLevel\.\w+", "1", codecs)
    parsers = {}
    for name in ("WebVideoContainer", "WebVideoTsDimensions"):
        text = edit(read(PLUGIN+name+".kt"), "import androidx.media3.container.NalUnitUtil\n", "")
        parsers[name] = edit(text, "    @androidx.annotation.OptIn(androidx.media3.common.util.UnstableApi::class)\n", "")
    return {**parsers, "WebVideoCapabilities": codecs, "WebSites": sites(prefix), "WebVideoResolver": resolver, "WebVideoStreams": streams,
            "WebVideoDescriptor": formats, "WebVideoHls": hls,
            "HttpRangeStreamSource": source, "WebBrowserRedBull": redbull, "WebBrowserTencentSports": sports,
            "StreamSource": prefix+"import java.io.Closeable\n"+cut(local, "/** Random-access byte source", "/** Loopback-only HTTP/1.1"),
            "Mp4InterleavePolicy": prefix+"internal object Mp4InterleavePolicy {\n"+cut(read(PLUGIN+"Mp4InterleavePolicy.kt"), "    interface Reader {", "    fun inspect(")+"}\n",
            "WebPlatform": prefix+"""
internal object BuildConfig { const val DEBUG = false }
internal object CrashTrail { fun mark(event: String, detail: String = "", force: Boolean = false) {} }
"""}
