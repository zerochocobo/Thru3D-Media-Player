package org.vrpassthroughplayer.plugin

import org.json.JSONArray
import org.json.JSONObject
import java.net.URI
import java.net.URLDecoder
import java.util.Locale
import javax.crypto.Cipher
import javax.crypto.spec.IvParameterSpec
import javax.crypto.spec.SecretKeySpec
import org.w3c.dom.Element

/** Resolve only the resources already associated with the selected browser video. No site
 * API scraping, POST replay, DRM extraction or Python startup on the successful path. */
internal class WebVideoNetworkCapture(
    private val fetch: (URI, Map<String, String>, Boolean) -> Pair<URI, ByteArray>,
    private val accepts: (WebVideoTrack) -> Boolean,
) {
    private class Resource(val uri: URI, val kind: String, val headers: Map<String, String>,
                           val original: String = uri.toString())
    private class ProbeFailure(val reason: String) : Exception()
    private class Probed(val resource: Resource, val info: WebVideoContainer.Info, val format: JSONObject)
    private val resources = LinkedHashMap<URI, Resource>()
    private val bodies = HashMap<URI, Pair<URI, ByteArray>>()
    private val inlineManifests = HashMap<URI, String>()
    private val cookieJar = JSONArray()
    val projections = HashMap<URI, JSONObject?>()
    private var reads = 0
    private var formatSequence = 0
    private var declaredReader: ((URI, Map<String,String>, Boolean)->Pair<URI,ByteArray>)? = null
    var inspectedFiles = 0; private set
    var videoFiles = 0; private set
    var audioFiles = 0; private set
    /** Why the last generic [resolve] found nothing: a fixed step name, and for a rejected
     * manifest or file the failing check as exception type and this package's source line.
     * Never a URL, header or exception message. Empty after a success. */
    var refusal = ""; private set
    private fun refused(tag: String): JSONObject? { refusal = tag.take(80); return null }
    internal fun cause(error: Throwable): String = when (error) {
        is ProbeFailure -> error.reason
        is MediaServerFailure -> if (error.httpStatus > 0) "http_${error.httpStatus}" else "transport_${error.code.take(24)}"
        is InterruptedException -> "interrupted"
        else -> {
            val site = error.stackTrace.firstOrNull { it.className.startsWith("org.vrpassthroughplayer.plugin.") }
            error.javaClass.simpleName.take(40) + (site?.let { "@${it.fileName?.substringBefore('.')}:${it.lineNumber}" } ?: "")
        }
    }

    companion object {
        fun matchesRenderedFile(media: JSONObject, width: Int, height: Int, duration: Double): Boolean {
            val renderedDuration = media.optDouble("duration")
            return media.opt("rendered_http_file") == true && !media.optBoolean("protected") &&
                !media.optBoolean("blob") && !media.optBoolean("server") &&
                WebBrowserNetworkMedia.address(media.optString("source")) != null &&
                width > 0 && height > 0 && width == media.optInt("width") && height == media.optInt("height") &&
                duration.isFinite() && duration > 0 && renderedDuration.isFinite() && renderedDuration > 0 &&
                kotlin.math.abs(duration - renderedDuration) <= maxOf(.1, renderedDuration * .0001)
        }

        fun keepsQuality(track: WebVideoTrack, media: JSONObject): Boolean {
            if (media.optBoolean("bilibili_enabled") && media.optJSONObject("bilibili") != null) {
                // Gecko's display pixels can differ from coded pixels (pixel aspect).
                // Keep the same exact size used by the validated observed Bilibili pair.
                val size = runCatching { WebVideoBilibiliCapture.trackSize(media) }.getOrNull() ?: return false
                return track.width == size.first && track.height == size.second
            }
            val width = media.optInt("width"); val height = media.optInt("height")
            return width <= 0 || height <= 0 || track.width >= width && track.height >= height
        }
        fun page(url: String, media: JSONObject): WebVideoPage? = runCatching {
            require(WebBrowserNetworkMedia.canTransfer(url, media))
            // Generic pages may put an access token in any part of the URL. Keep their identity
            // opaque; the existing handoff context retains the actual originating browser tab.
            val key = "$url\n${media.optString("frame")}\n${media.optString("id")}\n${media.optLong("network_epoch")}"
            val id = java.security.MessageDigest.getInstance("SHA-256").digest(key.toByteArray()).joinToString("") { "%02x".format(it) }
            WebVideoPage("browser", id, "webvideo://capture/$id")
        }.getOrNull()

        private fun query(uri: URI): Map<String, String> = uri.rawQuery.orEmpty().split('&').filter(String::isNotEmpty).associate {
            URLDecoder.decode(it.substringBefore('='), "UTF-8") to URLDecoder.decode(it.substringAfter('=', ""), "UTF-8")
        }
        /** Only known byte-range-in-query endpoints can drop that range, and only when the
         * signature explicitly does not cover it. Never remove an arbitrary signed parameter. */
        internal fun wholeFile(uri: URI): URI? = runCatching {
            if (!uri.host.lowercase(Locale.ROOT).endsWith(".googlevideo.com") || uri.path != "/videoplayback") return uri
            val args = query(uri)
            require(args["sq"] == null && args["sabr"] == null && args["live"] != "1" && args["source"] != "yt_live_broadcast")
            if (!args.containsKey("range")) return uri
            require(args.containsKey("sparams") && listOf("sparams", "lsparams").none { args[it].orEmpty().split(',').contains("range") })
            URI("${uri.scheme}://${uri.rawAuthority}${uri.rawPath}?" + uri.rawQuery.split('&').filterNot {
                URLDecoder.decode(it.substringBefore('='), "UTF-8") == "range"
            }.joinToString("&"))
        }.getOrNull()

        internal fun group(uri: URI): String? = runCatching {
            val host = uri.host.lowercase(Locale.ROOT)
            if (host.endsWith(".googlevideo.com") && uri.path == "/videoplayback") {
                val args = query(uri)
                val id = args["id"]?.takeIf { it.matches(Regex("[A-Za-z0-9._-]{8,128}")) } ?: return null
                require(args["source"] == "youtube" && args["sq"] == null && args["live"] != "1")
                // Audio/video IDs can differ in their trailing representation suffix.
                return "youtube:${id.substringBefore('.')}"
            }
            if (Regex("(?:^|.*\\.)bilivideo\\.(com|cn)").matches(host)) {
                val directory = Regex("^/(?:v1/resource/)?upgcxcode/\\d{1,3}/\\d{1,3}/([1-9][0-9]{0,19})/[A-Za-z0-9_-]{1,160}\\.m4s$")
                    .find(uri.rawPath)?.groupValues?.get(1)
                val filename = Regex("/([1-9][0-9]{0,19})-[^/]+\\.m4s$").find(uri.rawPath)?.groupValues?.get(1)
                if (directory != null && filename != null && directory != filename) return null
                return (directory ?: filename)?.let { "bilibili:$it" }
            }
            null
        }.getOrNull()
    }

    private fun headers(json: JSONObject): Map<String, String> = json.keys().asSequence().associateWith { json.getString(it) }
    private fun scoped(from: Resource, target: URI): Resource {
        resources[target]?.let { return it }
        // Captured credentials describe one request, not every resource on that host. Do not
        // expand a path-scoped Cookie or per-request authorization to an unobserved child.
        return Resource(target, "file", WebVideoRequestHeaders(emptyMap(), cookieJar).forUrl(target, from.headers))
    }
    private fun read(resource: Resource, prefix: Boolean): Pair<URI, ByteArray> = bodies.getOrPut(resource.uri) {
        require(++reads <= 12) { "Browser probe budget" }
        declaredReader?.invoke(resource.uri,resource.headers,prefix) ?: fetch(resource.uri, resource.headers, prefix)
    }
    private fun format(resource: Resource, video: String, audio: String, width: Int = 0, height: Int = 0): JSONObject = JSONObject()
        .put("format_id", "network-${++formatSequence}")
        .put("url", resource.uri.toString()).put("http_headers", JSONObject(resource.headers))
        .put("protocol", if (resource.kind == "hls") "m3u8_native" else resource.uri.scheme)
        .put("ext", if (resource.uri.path.endsWith(".webm", true)) "webm" else if (video == "none") "m4a" else "mp4")
        .put("vcodec", video).put("acodec", audio).put("width", width).put("height", height)
        .also { if (resource.kind == "hls") it.put("browser_headers", JSONObject(resources.values.associate { entry -> entry.uri.toString() to JSONObject(entry.headers) }))
            .put("browser_cookies", cookieJar)
            .also { format -> inlineManifests[resource.uri]?.let { body -> format.put("browser_manifest", body) } } }
    private fun info(media: JSONObject, list: List<JSONObject>): JSONObject = JSONObject()
        .put("title", media.optString("title").take(1024)).put("duration", media.optDouble("duration", 0.0).takeIf { it.isFinite() && it >= 0 } ?: 0.0)
        .put("formats", JSONArray(list))

    fun resolve(page: WebVideoPage, media: JSONObject): JSONObject? = resolve(page, media, null)

    /** The caller has bound one exact observed file. A failed fetch is not an
     * absent/unsupported candidate; preserve its HTTP/transport error and cancel.
     * Generic multi-candidate inspection keeps its existing best-effort behavior. */
    internal fun resolveExactFile(page: WebVideoPage, media: JSONObject): JSONObject? =
        resolve(page, media, null, exactFile = true)

    /** Explicit site Beta must preserve the decoded representation, including parallel HLS leaves. */
    fun resolveCurrent(page: WebVideoPage, media: JSONObject): JSONObject? = resolve(page, media, null, true, segments = page.site == "mgtv")

    /** A GIF renderer explicitly names its current whole file. Inspect that exact
     * received resource; a GIF marker or a muted element never proves no audio. */
    internal fun resolveObservedRedditGifFile(page: WebVideoPage,media: JSONObject): JSONObject?=runCatching {
        require(page.site=="reddit" && !media.optBoolean("protected"))
        val data=WebBrowserReddit.metadata(media,media.optString("frame")) ?: error("Invalid current GIF")
        require(data.getString("id")==page.id && data.getString("binding")=="rendered_gif" && data.opt("declared_gif")==true)
        val observed=loadObserved(media,false) ?: error("Invalid scoped file")
        val source=URI(data.getString("source"))
        require(observed.length()==1 && observed.getJSONObject(0).getString("kind")=="file" &&
            observed.getJSONObject(0).getString("url")==source.toString())
        val file=resources[source] ?: error("Unobserved GIF file")
        val checked=probe(file,media)
        require(checked.info.video !in setOf("none","unknown","") && checked.info.audio !in setOf("unknown","") &&
            checked.info.width==media.optInt("width") && checked.info.height==media.optInt("height") &&
            kotlin.math.abs(checked.info.duration-media.getDouble("duration"))<=maxOf(.05,media.getDouble("duration")*.0001))
        info(media,listOf(checked.format)).put("browser_reddit_gif",true).put("browser_explicit_silent",checked.info.audio=="none")
    }.getOrNull()

    /** A validated rendered Instagram MPD explicitly declares these complete
     * files. They are new derived GETs, never relabelled as observed requests.
     * Only scoped sent cookies/public browser context apply; a range request's
     * Authorization is not transferred to a different query/URI. */
    internal fun resolveDeclaredInstagramFiles(page: WebVideoPage,media: JSONObject,video: URI,audio: URI?,explicitSilent: Boolean): JSONObject? = runCatching {
        require(page.site=="instagram" && !media.optBoolean("protected"))
        val declaration=WebBrowserInstagram.metadata(media,media.optString("frame")) ?: error("Invalid current post")
        require(declaration.getString("id")==page.id && URI(declaration.getJSONObject("video").getString("url"))==video &&
            declaration.optJSONObject("audio")?.getString("url")?.let(::URI)==audio && explicitSilent==!declaration.getBoolean("has_audio"))
        require(loadObserved(media,false)!=null)
        val graph=WebBrowserInstagram.manifest(declaration.getString("manifest")) ?: error("Invalid declaration")
        require(explicitSilent==(audio==null))
        val frame=WebBrowserNetworkMedia.address(media.getString("frame")) ?: error("Missing frame")
        val common=mapOf("referer" to frame.toString(),"origin" to "https://${frame.host}")+
            media.optString("agent").takeIf{it.length in 1..2048 && it.none{c->c<' '||c=='\u007f'}}.let{if(it==null)emptyMap()else mapOf("user-agent" to it)}
        fun declared(uri: URI): Probed {
            require(uri.scheme=="https" && wholeFile(uri)==uri)
            val track=graph.tracks.single{it.url==uri.toString()}
            val observed=resources.values.firstOrNull{it.kind=="file" && WebBrowserInstagram.payloadRequest(track,it.uri.toString())} ?: error("Unobserved payload")
            val publicContext=common+observed.headers.filterKeys{it in setOf("user-agent","referer","origin","accept","accept-language")}
            val headers=resources[uri]?.headers ?: WebVideoRequestHeaders(emptyMap(),cookieJar).forUrl(uri,publicContext)
            val resource=Resource(uri,"file",headers);resources[uri]=resource
            return probe(resource,media).also{
                // The exact current-post MPD and observed track already bind
                // this audio file. Use probe's existing bounded whole-file
                // duration check; real posts can end audio before video (679 ms).
                // Keep the tighter decoded-video identity check unchanged.
                if(track.kind!="audio")require(kotlin.math.abs(it.info.duration-media.getDouble("duration"))<=maxOf(.1,media.getDouble("duration")*.0001))
            }
        }
        val v=declared(video)
        require(v.info.video !in setOf("none","unknown","") && v.info.audio=="none" && v.info.width==media.optInt("width") && v.info.height==media.optInt("height"))
        val a=audio?.let(::declared)
        if(a!=null)require(a.info.video=="none" && a.info.audio !in setOf("none","unknown",""))
        info(media,listOfNotNull(v.format,a?.format)).put("browser_explicit_silent",explicitSilent)
    }.getOrNull()

    /** An explicitly rendered player's observed master owns this graph. Keep every
     * child's original observed headers; unrelated page/ad masters are not fetched. */
    internal fun resolveRootedCurrentHls(page: WebVideoPage, media: JSONObject, root: URI, observedBodies: Map<URI,String> = emptyMap()): JSONObject? = runCatching {
        require(!media.optBoolean("protected") && media.optString("source").isEmpty() && loadObserved(media, true) != null)
        require(observedBodies.size<=6 && observedBodies.values.sumOf{it.toByteArray(Charsets.UTF_8).size}<=64*1024)
        for((uri,body)in observedBodies){
            require(resources[uri]?.kind=="hls" && body.startsWith("#EXTM3U") && body.toByteArray(Charsets.UTF_8).size<=48*1024)
            inlineManifests[uri]=body;bodies[uri]=uri to body.toByteArray(Charsets.UTF_8)
        }
        val master = resources[root] ?: error("Unobserved master")
        require(master.kind == "hls")
        val (base, body) = text(master)
        require(body.toByteArray(Charsets.UTF_8).size <= 48 * 1024)
        val lines = body.lineSequence().map(String::trim).toList()
        require(lines.size <= 4096 && lines.firstOrNull() == "#EXTM3U" && lines.any { it.startsWith("#EXT-X-STREAM-INF:") })
        val linked = lines.flatMap { line ->
            if (line.isNotEmpty() && !line.startsWith('#')) listOf(base.uri.resolve(line))
            else attrs(line)["URI"]?.let { listOf(base.uri.resolve(it)) }.orEmpty()
        }.toSet()
        require(linked.size in 1..128)
        val audioUris = lines.filter { it.startsWith("#EXT-X-MEDIA:") }.map(::attrs).filter { it["TYPE"] == "AUDIO" }
            .mapNotNull { it["URI"]?.let(base.uri::resolve) }.toSet()
        val observedAudio = audioUris.filter { resources[it]?.kind == "hls" }.toSet()
        if (audioUris.isNotEmpty()) require(observedAudio.size == 1)
        // ABR playback can have already requested several old qualities. Only
        // the observed representation matching this decoded video belongs in
        // the current graph; keep the existing bounded parser and audio checks.
        val width=media.optInt("width");val height=media.optInt("height")
        require(width>0 && height>0)
        val currentVideos=lines.indices.mapNotNull { i ->
            if(!lines[i].startsWith("#EXT-X-STREAM-INF:"))return@mapNotNull null
            val size=attrs(lines[i])["RESOLUTION"].orEmpty().split('x')
            if(size.getOrNull(0)?.toIntOrNull()!=width || size.getOrNull(1)?.toIntOrNull()!=height)return@mapNotNull null
            val next=lines.getOrNull(i+1)?.takeUnless { it.isEmpty() || it.startsWith('#') } ?: return@mapNotNull null
            target(base,next).uri.takeIf { resources[it]?.kind=="hls" }
        }.toSet()
        require(currentVideos.isNotEmpty())
        val graph=resources.values.filter { it.kind=="hls" && (it.uri==root || it.uri in currentVideos || it.uri in observedAudio) }
        val info = manifestInfo(page, media, graph, true)
        val formats = info.getJSONArray("formats")
        require((0 until formats.length()).all { resources[URI(formats.getJSONObject(it).getString("url"))]?.kind == "hls" })
        if (audioUris.isNotEmpty()) require((0 until formats.length()).any {
            val f = formats.getJSONObject(it)
            f.optString("vcodec") == "none" && URI(f.getString("url")) in observedAudio
        })
        info
    }.getOrNull()

    /** A site-bound HLS graph also retains each observed key/init request's own headers. */
    internal fun resolveCurrentHls(page: WebVideoPage,media: JSONObject,master: Pair<URI,String>): JSONObject? = runCatching { inspectCurrentHls(page,media,master) }.getOrNull()
    internal fun inspectCurrentHls(page: WebVideoPage,media: JSONObject,master: Pair<URI,String>): JSONObject {
        require(!media.optBoolean("protected") && media.optString("source").isEmpty())
        require(loadObserved(media,true)!=null)
        val manifests=resources.values.filter { it.kind=="hls" }
        require(manifests.size in 1..6 && resources.values.none { it.kind=="dash" })
        require(resources[master.first]?.kind=="hls" && master.second.startsWith("#EXTM3U") && master.second.toByteArray(Charsets.UTF_8).size<=48*1024)
        inlineManifests[master.first]=master.second;bodies[master.first]=master.first to master.second.toByteArray(Charsets.UTF_8)
        return manifestInfo(page,media,manifests,true)
    }

    internal fun readRaw(uri: URI,headers: Map<String,String>,prefix: Boolean): Pair<URI,ByteArray> {
        require(++reads<=12) { "Browser probe budget" };return fetch(uri,headers,prefix)
    }
    internal fun requestHeaders(uri: URI,fallback: Map<String,String>): Map<String,String> =
        resources[uri]?.headers ?: WebVideoRequestHeaders(emptyMap(),cookieJar).forUrl(uri,fallback)

    /** A selected SDK can supply a complete inline timeline without making an HLS GET.
     * These derived resources are not relabelled as browser observations. */
    internal fun resolveDeclaredHls(page: WebVideoPage,media: JSONObject,base: URI,body: String,timelineDuration: Double,
        reader: (URI,Map<String,String>,Boolean)->Pair<URI,ByteArray>): JSONObject? = runCatching {
        require(page.site=="iqiyi" && !media.optBoolean("protected"))
        require(body.startsWith("#EXTM3U") && body.toByteArray(Charsets.UTF_8).size<=1024*1024)
        require(timelineDuration.isFinite() && timelineDuration>0 &&
            kotlin.math.abs(timelineDuration-media.getDouble("duration"))<=1)
        require(loadObserved(media,true)!=null)
        val common=mapOf("user-agent" to media.optString("agent"),"referer" to media.getString("frame"),"origin" to "https://www.iqiyi.com")
        val root=Resource(base,"hls",common)
        resources[base]=root;inlineManifests[base]=body;bodies[base]=base to body.toByteArray(Charsets.UTF_8)
        declaredReader=reader
        try {
            currentHlsLeaves(media,mapOf(root to text(root)),timelineDuration).also { info ->
                // The synthetic inline root is not an observed media request. Its
                // ordinary headers already live on the format itself.
                info.getJSONArray("formats").getJSONObject(0).getJSONObject("browser_headers").remove(base.toString())
            }
        } finally { declaredReader=null }
    }.getOrNull()

    /** The site already returned this VOD body in its observed metadata response.
     * Its adapter must bind actual segment requests first. Never refetch the root:
     * a fresh server-side ad decision could change the selected video's timeline. */
    fun resolveObservedHls(page: WebVideoPage, media: JSONObject, base: URI, body: String): JSONObject? = runCatching {
        require(body.startsWith("#EXTM3U") && body.toByteArray(Charsets.UTF_8).size <= 160 * 1024)
        require(WebBrowserNetworkMedia.address(base.toString()) != null)
        val observed = WebBrowserNetworkMedia.candidates(media, includeSegments = true)
        require((0 until observed.length()).any { observed.getJSONObject(it).optString("kind") == "segment" })
        val requests = JSONArray((0 until minOf(23,observed.length())).map { observed.getJSONObject(it) })
        val first = observed.getJSONObject(0).getJSONObject("headers")
        val common = JSONObject()
        for (name in listOf("user-agent", "referer", "origin", "accept", "accept-language"))
            if (first.has(name)) common.put(name, first.getString(name))
        requests.put(JSONObject().put("url",base.toString()).put("kind","hls").put("headers",common))
        inlineManifests[base] = body; bodies[base] = base to body.toByteArray(Charsets.UTF_8)
        resolve(page, JSONObject(media.toString()).put("source", "").put("network",requests), null, true, true)
    }.getOrNull()

    /** Accept the selected, complete leaf only if its bytes still match Gecko's response. */
    internal fun resolveObservedClearHls(media: JSONObject, leaf: URI, digest: String): JSONObject? = runCatching {
        require(!media.optBoolean("protected") && loadObserved(media, false)?.length() == 1)
        val selected = resources.getValue(leaf)
        require(selected.kind == "hls")
        val (finalUri, bytes) = read(selected, false)
        require(finalUri.toString() == leaf.toString() && bytes.size in 1..(768 * 1024))
        val actual = java.security.MessageDigest.getInstance("SHA-256").digest(bytes).joinToString("") { "%02x".format(it) }
        require(actual == digest)
        val body = Charsets.UTF_8.newDecoder().decode(java.nio.ByteBuffer.wrap(bytes)).toString().removePrefix("\uFEFF")
        require(body.lineSequence().map(String::trimStart).none {
            it.startsWith("#EXT-X-KEY") || it.startsWith("#EXT-X-SESSION-KEY")
        })
        currentHlsLeaves(media, mapOf(selected to (selected to body)), retainManifest = true).also { info ->
            val track = info.getJSONArray("formats").getJSONObject(0)
            require(track.getString("vcodec").substringBefore('.') in setOf("avc1", "hevc", "hvc1", "hev1") &&
                track.getString("acodec") == "mp4a.40.2")
        }
    }.getOrNull()

    /** CCTV publishes separate plain media in the same metadata response as the
     * browser's H5E stream. Only the plain media is suitable for the native decoder. */
    internal fun resolvePublishedCctv(media: JSONObject, data: JSONObject, observedHeaders: JSONObject): JSONObject? {
        val id = data.getString("id")
        val duration = media.getDouble("duration")
        val width = media.getInt("width")
        val height = media.getInt("height")
        val document = URI(data.getString("page"))
        val headers = headers(observedHeaders).filterKeys { it in setOf("user-agent", "accept-language") } +
            ("referer" to "${document.scheme}://${document.rawAuthority}${document.rawPath}")
        val files = data.getJSONArray("clear_files")
        for (i in 0 until files.length()) {
            val uri = WebBrowserCctv.clearResource(files.getString(i), id, ".mp4") ?: continue
            val selected = runCatching {
                val resource = Resource(uri, "file", headers)
                require(read(resource, true).first == uri)
                probe(resource, media).takeIf {
                    it.info.width == width && it.info.height == height && cctvCodecs(it.info.video, it.info.audio) &&
                        kotlin.math.abs(it.info.duration - duration) <= .5
                }
            }.getOrNull()
            if (selected != null) return info(media, listOf(selected.format))
        }
        val uri = WebBrowserCctv.clearResource(data.getString("clear_hls"), id, ".m3u8") ?: return null
        return runCatching {
            val (master, masterBody) = cctvPlaylist(Resource(uri, "hls", headers), id)
            val lines = masterBody.lineSequence().map(String::trim).filter(String::isNotEmpty).toList()
            val variants = lines.withIndex().filter { it.value.startsWith("#EXT-X-STREAM-INF:") }.map { (i, line) ->
                val resolution = attrs(line).getValue("RESOLUTION").split('x')
                val w = resolution[0].toInt()
                val h = resolution[1].toInt()
                val target = lines.getOrNull(i + 1)?.let(master.uri::resolve) ?: error("Missing CCTV rendition")
                require(WebBrowserCctv.clearResource(target.toString(), id, ".m3u8") != null)
                Triple(target, w, h)
            }
            val (leaf, body) = if (variants.isEmpty()) master to masterBody else {
                require(variants.size <= 16 && lines.none { it.startsWith("#EXT-X-MEDIA:") })
                val selected = variants.filter { it.second in 1..width && it.third in 1..height }
                    .maxByOrNull { it.second * it.third } ?: error("No CCTV rendition")
                cctvPlaylist(Resource(selected.first, "hls", headers), id)
            }
            val timeline = body.lineSequence().map(String::trim).filter(String::isNotEmpty).toList()
            validateHls(timeline, duration)
            require(timeline.none { it.substringBefore(':') in setOf("#EXT-X-MAP", "#EXT-X-BYTERANGE", "#EXT-X-GAP", "#EXT-X-DISCONTINUITY") })
            val segments = timeline.filterNot { it.startsWith('#') }.map { line ->
                WebBrowserCctv.clearResource(leaf.uri.resolve(line).toString(), id, ".ts") ?: error("Invalid CCTV segment")
            }
            require(segments.size in 1..2048 && segments.size == timeline.count { it.startsWith("#EXTINF:") })
            val (sampleUrl, bytes) = read(Resource(segments.first(), "file", headers), true)
            require(WebBrowserCctv.clearResource(sampleUrl.toString(), id, ".ts") != null)
            val format = WebVideoContainer.transportStream(bytes) ?: error("Unknown CCTV tracks")
            require(format.width in 1..width && format.height in 1..height && cctvCodecs(format.video, format.audio))
            resources[leaf.uri] = leaf
            val sized = JSONObject(media.toString()).put("width", format.width).put("height", format.height)
            currentHlsLeaves(sized, mapOf(leaf to (leaf to body)), retainManifest = true)
        }.getOrNull()
    }

    private fun cctvPlaylist(resource: Resource, id: String): Pair<Resource, String> {
        val (final, body) = text(resource)
        require(WebBrowserCctv.clearResource(final.uri.toString(), id, ".m3u8") != null && body.startsWith("#EXTM3U"))
        require(body.lineSequence().map { it.trimStart().substringBefore(':') }.none {
            it in setOf("#EXT-X-KEY", "#EXT-X-SESSION-KEY", "#EXT-X-DEFINE")
        })
        return final to body
    }

    private fun cctvCodecs(video: String, audio: String): Boolean =
        video.substringBefore('.') in setOf("avc1", "hevc", "hvc1", "hev1") && audio == "mp4a.40.2"

    /** A validated received Naver JSON-MPD timeline translated to HLS for our existing
     * TS proxy. The export URL is a declaration, never a browser-observed HLS GET. */
    internal fun resolveDeclaredNaverTimeline(page: WebVideoPage,media: JSONObject,plan: WebBrowserNaver.Timeline): JSONObject? = runCatching {
        require(page.site=="naver" && !media.optBoolean("protected") && media.optString("source").isEmpty())
        val observed=loadObserved(media,true) ?: error("Invalid scoped requests")
        require(observed.length()>0 && (0 until observed.length()).all{val r=observed.getJSONObject(it);r.optString("kind")=="segment" && r.optString("url") in plan.refs})
        val first=resources[URI(observed.getJSONObject(0).getString("url"))] ?: error("Missing segment")
        val common=first.headers.filterKeys{it in setOf("user-agent","referer","origin","accept","accept-language")}
        val root=Resource(plan.base,"hls",common)
        resources[plan.base]=root;inlineManifests[plan.base]=plan.playlist;bodies[plan.base]=plan.base to plan.playlist.toByteArray(Charsets.UTF_8)
        manifestInfo(page,media,listOf(root),true).also { info ->
            info.put("browser_declared_timeline",true)
            info.getJSONArray("formats").getJSONObject(0).getJSONObject("browser_headers").remove(plan.base.toString())
        }
    }.getOrNull()

    /** Site adapters must first bind both exact observed URLs to one content identity.
     * This does not add a hostname/time-based pairing rule to generic capture. */
    fun resolveBoundPair(page: WebVideoPage, media: JSONObject, video: URI, audio: URI): JSONObject? {
        if (video == audio) return null
        return resolve(page, JSONObject(media.toString()).put("source", ""), video to audio)
    }

    private fun loadObserved(media: JSONObject,segments: Boolean): JSONArray? {
        val candidates = WebBrowserNetworkMedia.candidates(media, includeSegments = segments)
        val scopedCookies = LinkedHashMap<String, JSONObject>()
        for (i in 0 until candidates.length()) {
            val c = candidates.getJSONObject(i); val uri = URI(c.getString("url"))
            resources[uri] = Resource(uri, c.getString("kind"), headers(c.getJSONObject("headers")), c.getString("original_url"))
            val cookies = c.optJSONArray("cookies") ?: continue
            for (j in 0 until cookies.length()) {
                val cookie = cookies.optJSONObject(j) ?: continue
                // Verify the declared scope matches the request that supplied this cookie.
                if (runCatching { WebVideoBrowserCapture.cookieHeader(JSONArray().put(cookie), uri) }.getOrNull() == null) continue
                val key = "${cookie.optString("domain")}\n${cookie.optString("path")}\n${cookie.optString("name")}"
                scopedCookies[key] = cookie
                while (scopedCookies.size > 256) scopedCookies.remove(scopedCookies.keys.first())
            }
        }
        scopedCookies.values.forEach(cookieJar::put)
        if (cookieJar.toString().length > 65536) return null
        return candidates
    }
    private fun resolve(page: WebVideoPage, media: JSONObject, boundPair: Pair<URI, URI>?, current: Boolean = false, segments: Boolean = false, exactFile: Boolean = false): JSONObject? {
        refusal = ""
        if (media.optBoolean("protected")) return refused("protected")
        val candidates=loadObserved(media,segments) ?: return refused("cookies_too_large")
        var direct = WebBrowserNetworkMedia.address(media.optString("source"))
        if (direct != null) for (i in 0 until candidates.length()) {
            val c = candidates.getJSONObject(i)
            if (c.optString("original_url") == direct.toString()) { direct = URI(c.getString("url")); break }
        }
        if (exactFile && (direct == null || candidates.length() != 1 || resources.size != 1 || resources[direct]?.kind != "file")) return refused("exact_file_unbound")
        if (direct != null && !resources.containsKey(direct)) {
            val frame = WebBrowserNetworkMedia.address(media.optString("frame").substringBefore('#')) ?: return refused("no_frame")
            val kind = when { direct.path.endsWith(".m3u8", true) -> "hls"; direct.path.endsWith(".mpd", true) -> "dash"; else -> "file" }
            val agent = media.optString("agent").takeIf { it.length in 1..2048 && it.none { c -> c < ' ' || c == '\u007f' } }
            val fallback = mapOf("referer" to frame.toString()) + (agent?.let { mapOf("user-agent" to it) } ?: emptyMap())
            resources[direct] = Resource(direct, kind, WebVideoRequestHeaders(emptyMap(), cookieJar).forUrl(direct, fallback))
        }
        // Master+variant requests form one graph. Do not pick a leaf playlist which would
        // lose its external audio, or guess between unrelated players/ads in the same frame.
        val manifests = resources.values.filter { it.kind in setOf("hls", "dash") && (direct == null || direct == it.uri) }
        if (manifests.isNotEmpty()) return runCatching { manifestInfo(page, media, manifests, current) }
            .getOrElse { refused("manifest/${manifests.size}:" + cause(it)) }
        val files = resources.values.filter { it.kind == "file" && (direct == null || direct == it.uri) }
        if (files.isEmpty()) return refused(if (direct == null) "no_candidate" else "no_file")
        if (files.size > 8) return refused("files/${files.size}")
        val compareFiles = page.site == "browser" && boundPair == null && direct == null && files.size == 2 &&
            media.optBoolean("blob") && media.optBoolean("rendered_blob_files") && !media.optBoolean("server")
        val outcomes = MutableList(files.size) { "ok" }
        val probes = files.mapIndexedNotNull { index, resource ->
            runCatching {
                probe(resource, media, allowAv1 = page.site == "twitch",
                    allowMultipleMp4aTracks = page.site == "archive" || compareFiles, compareFiles = compareFiles)
            }.getOrElse { error ->
                if (error is InterruptedException || exactFile && error is MediaServerFailure) throw error
                outcomes[index] = cause(error)
                null
            }
        }
        if (boundPair != null) {
            if (files.size != 2 || files.map { it.uri }.toSet() != setOf(boundPair.first, boundPair.second) || probes.size != 2) return refused("bound_pair")
            val expected = media.optDouble("duration", 0.0)
            if (expected <= 0 || probes.any { it.info.duration <= 0 || kotlin.math.abs(it.info.duration - expected) > maxOf(.5, expected * .01) }) return refused("bound_pair_duration")
            val video = probes.singleOrNull { it.resource.uri == boundPair.first && it.info.video != "none" && it.info.audio == "none" } ?: return refused("bound_pair_video")
            val audio = probes.singleOrNull { it.resource.uri == boundPair.second && it.info.video == "none" && it.info.audio != "none" } ?: return refused("bound_pair_audio")
            return info(media, listOf(video.format, audio.format))
        }
        val muxed = probes.filter { it.info.video != "none" && it.info.audio != "none" }
        // Two complete movies, e.g. a short preview alongside the feature. Both
        // must parse. Never infer a pair, or pick the survivor of a failed probe.
        if (compareFiles && muxed.size == 2) {
            val duration = media.optDouble("duration")
            val width = media.optInt("width")
            val height = media.optInt("height")
            val match = muxed.singleOrNull {
                duration.isFinite() && duration > 0 && width > 0 && height > 0 &&
                    it.info.displayWidth == width && it.info.height == height &&
                    kotlin.math.abs(it.info.duration - duration) <= maxOf(.1, duration * .0001)
            }
            if (match != null && muxed.none { it !== match && durationMatches(it.info.duration, duration) })
                return info(media, listOf(match.format))
            return refused("files_unbound/2")
        }
        if (muxed.size == 1 && (direct != null || files.size == 1)) return info(media, listOf(muxed.single().format))
        // An exact progressive file can be genuinely video-only. Never extend
        // this exception to an unbound MSE or separate audio/video representation.
        if (page.site == "browser" && direct != null) probes.singleOrNull()?.let { checked ->
            val tracks = checked.info
            if (checked.resource.uri == direct && tracks.video != "none" && tracks.audio == "none" &&
                matchesRenderedFile(media, tracks.displayWidth, tracks.height, tracks.duration)) {
                return info(media, listOf(checked.format)).put("browser_verified_silent_file", true)
            }
        }
        // Only pair whole representations with a site-supplied common content identity.
        // Same host/time proximity alone is insufficient (ads and preload commonly overlap).
        if (probes.isEmpty() || compareFiles && probes.size < files.size) {
            val summary = if (files.size == 2) outcomes.joinToString("+") { it.take(34) } else outcomes.first()
            return refused("probe/${files.size}:$summary")
        }
        val groups = probes.groupBy { group(it.resource.uri) }
        if (groups.size != 1 || groups.keys.single() == null)
            return refused(if (muxed.isNotEmpty()) "files_unbound/${files.size}" else "no_muxed_file/${probes.size}")
        val videos = probes.filter { it.info.video != "none" && it.info.audio == "none" }
        val audios = probes.filter { it.info.video == "none" && it.info.audio != "none" }
        if (videos.isEmpty() || audios.isEmpty()) return refused("unpaired")
        val expected = media.optDouble("duration", 0.0)
        if (expected <= 0 || probes.any { !durationMatches(it.info.duration, expected) }) return refused("pair_duration")
        return info(media, probes.map { it.format })
    }

    private fun durationMatches(actual: Double, expected: Double) = actual > 0 && kotlin.math.abs(actual - expected) <= maxOf(2.0, expected * .01)
    private fun probe(source: Resource, media: JSONObject, manifestDuration: Double = 0.0, allowAv1: Boolean = false,
        allowMultipleMp4aTracks: Boolean = false, compareFiles: Boolean = false): Probed {
        val uri = wholeFile(source.uri) ?: error("Segmented request")
        val resource = Resource(uri, "file", source.headers)
        val (_, raw) = read(resource, true)
        val padding = WebVideoMp4Header.padding(raw)
        val bytes = if (padding == 0) raw else raw.copyOfRange(padding, raw.size)
        val container = WebVideoContainer.parse(bytes, allowAv1, allowMultipleMp4aTracks)
            ?: throw ProbeFailure("header_${WebVideoMp4Header.shape(bytes)}_${bytes.size}")
        val duration = container.duration.takeIf { it > 0 } ?: manifestDuration.takeIf { it > 0 }
            ?: query(uri)["dur"]?.toDoubleOrNull()?.takeIf { group(uri)?.startsWith("youtube:") == true && it.isFinite() && it > 0 }
            ?: 0.0
        // A standalone init segment typically has zero duration. An MPD/known file endpoint
        // may provide it, but arbitrary chunks must never inherit the DOM duration.
        require(duration > 0)
        val expected = media.optDouble("duration", 0.0)
        if (!(compareFiles && container.video != "none" && container.audio != "none"))
            require(expected <= 0 || durationMatches(duration, expected))
        val checked = WebVideoContainer.Info(container.video, container.audio, container.width, container.height, duration,container.pixelAspect)
        projections[uri] = if(bytes.size>SphericalVideoMetadata.PREFIX_LIMIT) SphericalVideoMetadata.parseSparseMp4Header(bytes)
            else SphericalVideoMetadata.parse(bytes)
        val f = format(resource, checked.video, checked.audio, checked.width, checked.height)
            .put("web_layout", media.optString("layout").take(64))
            .put("display_width",checked.displayWidth).put("display_height",checked.height)
            .put("pixel_aspect",checked.pixelAspect)
        projections[uri]?.let { f.put("format_note", it.optString("kind")) }
        inspectedFiles++
        if (checked.video != "none") videoFiles++
        if (checked.audio != "none") audioFiles++
        return Probed(resource, checked, f)
    }

    private fun text(resource: Resource): Pair<Resource, String> {
        val (uri, bytes) = read(resource, false)
        require(bytes.size <= 2 * 1024 * 1024)
        return scoped(resource, uri).let { Resource(it.uri, resource.kind, it.headers) } to bytes.toString(Charsets.UTF_8).removePrefix("\uFEFF")
    }
    private fun attrs(value: String): Map<String, String> = Regex("([A-Z0-9-]+)=(\"[^\"]*\"|[^,]*)").findAll(value.substringAfter(':')).associate {
        it.groupValues[1] to it.groupValues[2].removeSurrounding("\"")
    }
    private fun target(base: Resource, value: String, kind: String = "hls"): Resource {
        val uri = WebBrowserNetworkMedia.address(base.uri.resolve(value).toString()) ?: error("Invalid manifest address")
        val scoped = scoped(base, uri)
        return Resource(uri, kind, scoped.headers)
    }
    private fun validateHls(lines: List<String>, expectedDuration: Double = 0.0) {
        require(lines.firstOrNull() == "#EXTM3U" && lines.contains("#EXT-X-ENDLIST"))
        require(lines.any { it.startsWith("#EXTINF:") })
        require(lines.none { it.startsWith("#EXT-X-DEFINE:") || it.startsWith("#EXT-X-STREAM-INF:") })
        for (line in lines.filter { it.startsWith("#EXT-X-KEY:") || it.startsWith("#EXT-X-SESSION-KEY:") }) {
            val a = attrs(line)
            require(a["METHOD"] in setOf("NONE", "AES-128") && a["KEYFORMAT"] in setOf(null, "identity"))
        }
        if (expectedDuration > 0) {
            val durations = lines.filter { it.startsWith("#EXTINF:") }.map { it.substringAfter(':').substringBefore(',').toDouble() }
            require(durations.all { it.isFinite() && it > 0 })
            require(kotlin.math.abs(durations.sum() - expectedDuration) <= maxOf(.5, expectedDuration * .0001))
        }
    }

    // Only inspect the map/first segment of a validated generic VOD. A later key
    // rotation (or a later map) says nothing about the bytes being sampled.
    private fun leafSample(base: Resource, lines: List<String>, generic: Boolean): Pair<String, ByteArray> {
        var key: Map<String, String>? = null
        var sequence = 0L
        var range: String? = null
        for (line in lines) {
            when {
                line.startsWith("#EXT-X-KEY:") -> key = attrs(line).takeIf { it["METHOD"] == "AES-128" }
                line.startsWith("#EXT-X-MEDIA-SEQUENCE:") -> sequence = line.substringAfter(':').toLong().also { require(it >= 0) }
                line.startsWith("#EXT-X-BYTERANGE:") -> range = line.substringAfter(':')
                line.isEmpty() || line.startsWith('#') && !line.startsWith("#EXT-X-MAP:") -> continue
                else -> {
                    val map = if (line.startsWith('#')) attrs(line) else null
                    val stage = if (map == null) "segment" else "init"
                    val resource = target(base, map?.getValue("URI") ?: line, "file")
                    val bytes = hlsRequest(stage, resource) { read(resource, true).second }
                    val active = key
                    if (active == null || !generic) return stage to bytes
                    val slice = if (map != null) map["BYTERANGE"] else range
                    val sample = if (slice == null) bytes else {
                        // No guessing implicit offsets or fetching an unbounded range.
                        val size = slice.substringBefore('@').toLong()
                        val start = slice.substringAfter('@').toInt()
                        require(start in bytes.indices && size > 0 && size % 16 == 0L)
                        bytes.copyOfRange(start, start + minOf(size, (bytes.size - start).toLong()).toInt())
                    }
                    return "${stage}_aes128" to identitySample(base, active, if (map == null) sequence else null, sample)
                }
            }
        }
        throw ProbeFailure("empty_playlist")
    }

    // Standard HLS identity keys only, using the same request scope as WebVideoHls.
    // Only a prefix is available, so inspect complete CBC blocks without unpadding.
    private fun identitySample(base: Resource, key: Map<String,String>, sequence: Long?, sample: ByteArray): ByteArray {
        if (sample.size < 16) throw ProbeFailure("aes128_short")
        val iv = key["IV"]?.let { value ->
            require(Regex("0[xX][0-9a-fA-F]{1,32}").matches(value))
            val hex = value.drop(2).padStart(32, '0')
            ByteArray(16) { hex.substring(it * 2, it * 2 + 2).toInt(16).toByte() }
        } ?: java.nio.ByteBuffer.allocate(16).putLong(8, sequence ?: throw ProbeFailure("init_missing_iv")).array()
        val request = target(base, key.getValue("URI").also { require(it.isNotBlank()) }, "file")
        require(++reads <= 12)
        // Don't retain the key in bodies, the returned format, or diagnostics.
        val secret = hlsRequest("key", request) { fetch(request.uri, request.headers, false).second }
        try {
            if (secret.size != 16) throw ProbeFailure("aes128_key_size")
            val cipher = Cipher.getInstance("AES/CBC/NoPadding")
            cipher.init(Cipher.DECRYPT_MODE, SecretKeySpec(secret, "AES"), IvParameterSpec(iv))
            return cipher.doFinal(sample, 0, sample.size / 16 * 16)
        } finally { secret.fill(0) }
    }
    private fun currentHlsLeaves(media: JSONObject, loaded: Map<Resource, Pair<Resource, String>>,
        duration: Double = media.optDouble("duration"), retainManifest: Boolean = false): JSONObject {
        val width = media.optInt("width"); val height = media.optInt("height")
        require(width > 0 && height > 0 && duration.isFinite() && duration > 0)
        val matched = loaded.mapNotNull { (observed, response) -> runCatching {
            val (base, body) = response
            val lines = body.lineSequence().map(String::trim).toList()
            validateHls(lines, duration)
            val first = lines.first { it.isNotEmpty() && !it.startsWith('#') }
            val init = lines.firstOrNull { it.startsWith("#EXT-X-MAP:") }?.let { attrs(it)["URI"] }
            val sample = read(target(base, init ?: first, "file"), true).second
            val container = WebVideoContainer.parse(sample) ?: WebVideoContainer.transportStream(sample) ?: error("Unknown HLS tracks")
            require(container.video != "none" && container.audio != "none" && container.width == width && container.height == height)
            // The observed address still identifies the selected browser request.
            // Keep the final response address for relative URIs in the validated body.
            format(observed, container.video, container.audio, container.width, container.height).also {
                if (retainManifest) it.put("browser_manifest", body).put("browser_manifest_base", base.uri.toString())
            }
        }.getOrNull() }
        // An equal-size unrelated player or two unbound aliases remain ambiguous.
        require(matched.size == 1)
        return info(media, matched)
    }

    private data class MangoSegmentIdentity(val url: String, val hasTimingCounter: Boolean = false)

    private fun mangoSegmentIdentity(uri: URI): MangoSegmentIdentity {
        val exact = MangoSegmentIdentity(uri.toString())
        val parameters = uri.rawQuery?.split('&') ?: return exact
        val timing = parameters.singleOrNull { it.substringBefore('=') == "ftc" } ?: return exact
        if (!timing.substringAfter('=', "").matches(Regex("[A-Za-z0-9._~-]{1,32}"))) return exact
        // Mango's SDK updates this counter when it fetches each segment. Compare
        // identity only. All reads retain the original full URLs and credentials.
        val query = parameters.joinToString("&") { if (it == timing) "ftc=" else it }
        return MangoSegmentIdentity(uri.toString().substringBefore('?') + "?" + query, hasTimingCounter = true)
    }

    private fun mangoPlaybackLeaf(media: JSONObject, loaded: Map<Resource, Pair<Resource, String>>): Resource? {
        val owners = HashMap<MangoSegmentIdentity, MutableSet<Resource>>()
        for ((manifest, response) in loaded) {
            val (base, body) = response
            body.lineSequence().map(String::trim).filter { it.isNotEmpty() && !it.startsWith('#') }.forEach { ref ->
                val uri = runCatching { WebBrowserNetworkMedia.address(base.uri.resolve(ref).toString()) }.getOrNull()
                if (uri != null) owners.getOrPut(mangoSegmentIdentity(uri)) { mutableSetOf() }.add(manifest)
            }
        }
        val network = WebBrowserNetworkMedia.candidates(media, includeSegments = true)
        val receipts = (0 until network.length()).mapNotNull { index ->
            val request = network.getJSONObject(index)
            if (request.optString("kind") != "segment") return@mapNotNull null
            val matches = listOf("url", "original_url").mapNotNull { name ->
                WebBrowserNetworkMedia.address(request.optString(name))?.let(::mangoSegmentIdentity)?.takeIf { it in owners }
            }.distinct()
            val segment = matches.singleOrNull() ?: return@mapNotNull null
            val owner = owners[segment]?.singleOrNull() ?: return@mapNotNull null
            Triple(owner, segment, request.optLong("at"))
        }
        val latestTime = receipts.maxOfOrNull { it.third } ?: return null
        val latest = receipts.filter { it.third == latestTime }.map { it.first }.distinct().singleOrNull() ?: return null
        val lastAlternate = receipts.filter { it.first != latest }.maxOfOrNull { it.third } ?: return latest
        // Prefetch or a single probe of another codec can finish later. Only
        // consecutive distinct segments after the last competing receipt resolve it.
        return latest.takeIf {
            receipts.asSequence().filter { it.first == latest && it.third > lastAlternate }.map { it.second }.distinct().take(2).count() == 2
        }
    }

    private inline fun <T> hlsRequest(stage: String, request: Resource, fetch: () -> T): T = try {
        fetch()
    } catch (error: MediaServerFailure) {
        val redirect = error.redirect.takeIf { it in setOf("none", "same_host", "other_host") } ?: "unknown"
        val headers = if (request.headers.isEmpty()) "no_headers" else "headers"
        throw ProbeFailure("${cause(error)}:$stage:$headers:$redirect")
    }

    // A receipt only identifies a segment. It never supplies credentials or an address to fetch.
    // Require two distinct media segments, a matching complete timeline and one possible owner.
    private fun playingLeaf(media: JSONObject, loaded: Map<Resource, Pair<Resource, String>>): Resource? {
        if (!media.optBoolean("blob") || media.optString("source").isNotEmpty()) return null
        val duration = media.optDouble("duration")
        if (!duration.isFinite() || duration <= 0 || media.optInt("width") <= 0 || media.optInt("height") <= 0) return null
        val records = media.optJSONArray("hls_segments") ?: return null
        if (records.length() !in 2..8) return null
        val receipts = (0 until records.length()).mapNotNull { i ->
            val entry = records.optJSONObject(i) ?: return@mapNotNull null
            listOf("url", "original_url").mapNotNull { key ->
                val address = entry.optString(key)
                address.takeIf { it.length <= 2048 && WebBrowserNetworkMedia.address(it) != null }
            }.toSet()
        }
        val wanted = receipts.flatten().toSet()
        val owners = mutableMapOf<String, MutableSet<Resource>>()
        val matching = mutableSetOf<Resource>()
        for ((leaf, response) in loaded) {
            val (base, body) = response
            val lines = body.lineSequence().map(String::trim).toList()
            if (lines.any { it.startsWith("#EXT-X-STREAM-INF:") }) continue
            var afterDuration = false
            for (line in lines) {
                if (line.startsWith("#EXTINF:")) afterDuration = true
                if (line.isEmpty() || line.startsWith('#')) continue
                if (afterDuration) {
                    val uri = base.uri.resolve(line).toString()
                    if (uri in wanted) owners.getOrPut(uri) { mutableSetOf() }.add(leaf)
                }
                afterDuration = false
            }
            if (runCatching { validateHls(lines, duration) }.isSuccess) matching.add(leaf)
        }
        val segments = mutableMapOf<Resource, MutableSet<String>>()
        for (receipt in receipts) {
            val address = receipt.filter { it in owners }.singleOrNull() ?: continue
            val leaf = owners.getValue(address).singleOrNull() ?: continue
            if (leaf in matching) segments.getOrPut(leaf) { mutableSetOf() }.add(address)
        }
        return segments.entries.singleOrNull()?.takeIf { it.value.size >= 2 }?.key
    }

    private fun manifestInfo(page: WebVideoPage, media: JSONObject, manifests: List<Resource>, current: Boolean): JSONObject {
        require(manifests.size <= 6)
        if (manifests.any { it.kind == "dash" }) { require(manifests.size == 1); return dash(media, manifests.single()) }
        val loaded = manifests.withIndex().associate { (i, request) ->
            request to hlsRequest("playlist${i + 1}", request) { text(request) }
        }
        if (current && loaded.values.all { (_, body) -> body.lineSequence().none { it.startsWith("#EXT-X-STREAM-INF:") } }) {
            // Mango can fetch both AVC and HEVC playlists at the same dimensions.
            // Only their actual media segments, excluding init, can disambiguate.
            val playing = if (page.site == "mgtv" && loaded.size > 1) mangoPlaybackLeaf(media, loaded) else null
            val pool = if (playing != null) mapOf(playing to loaded.getValue(playing)) else loaded
            return currentHlsLeaves(media, pool, retainManifest = page.site in setOf("youku", "mgtv"))
        }
        // Only join a browser-observed redirect by its complete original URL. Never transfer
        // the parent's request headers to the redirected address or guess by host/path.
        val generic = page.site == "browser" && !current
        val byAddress = mutableMapOf<String, Resource>()
        for (item in manifests) {
            byAddress[item.uri.toString()] = item
        }
        if (generic) for (item in manifests) {
            val previous = byAddress.put(item.original, item)
            if (previous != null && previous !== item) throw ProbeFailure("redirect_conflict")
        }
        fun playlist(base: Resource, value: String): Resource =
            byAddress[base.uri.resolve(value).toString()] ?: target(base, value)
        val parents = mutableMapOf<Resource, MutableSet<Resource>>()
        for ((parent, response) in loaded) {
            val (base, body) = response
            if (generic && body.lineSequence().none { it.trimStart().startsWith("#EXT-X-STREAM-INF:") }) continue
            for (line in body.lineSequence().map(String::trim)) {
                val ref = when {
                    line.isEmpty() -> null
                    !line.startsWith('#') -> line
                    !generic || line.startsWith("#EXT-X-MEDIA:") || line.startsWith("#EXT-X-I-FRAME-STREAM-INF:") -> attrs(line)["URI"]
                    else -> null
                } ?: continue
                val child = byAddress[base.uri.resolve(ref).toString()] ?: continue
                parents.getOrPut(child) { mutableSetOf() }.add(parent)
            }
        }
        val roots = manifests.filter { it !in parents }
        val playing = if (generic && roots.size > 1) playingLeaf(media, loaded) else null
        val root = when {
            roots.size == 1 -> roots.single()
            playing == null -> null
            playing in roots -> playing
            else -> parents[playing]?.singleOrNull()?.takeIf { it in roots }
        } ?: run {
            val receipts = (media.optJSONArray("hls_segments")?.length() ?: 0).coerceAtMost(8)
            throw ProbeFailure("roots_${roots.size}_unbound:segments_$receipts")
        }
        val (base, body) = loaded.getValue(root)
        val lines = body.lineSequence().map(String::trim).toList()
        require(lines.firstOrNull() == "#EXTM3U")
        if (lines.none { it.startsWith("#EXT-X-STREAM-INF:") }) {
            validateHls(lines)
            val (stage, sample) = leafSample(base, lines, generic)
            val container = WebVideoContainer.parse(sample) ?: WebVideoContainer.transportStream(sample) ?: run {
                val kind = when {
                    sample.size < 8 -> "short"
                    sample[0] == 0x47.toByte() -> "ts_sync"
                    String(sample, 0, 3, Charsets.US_ASCII) == "ID3" -> "id3"
                    String(sample, 4, 4, Charsets.US_ASCII) == "ftyp" -> "mp4"
                    String(sample, 0, minOf(64, sample.size), Charsets.US_ASCII).trimStart().startsWith("<") -> "markup"
                    else -> "unknown"
                }
                throw ProbeFailure("${stage}_tracks_$kind")
            }
            require(container.video != "none" && container.audio != "none") // A leaf may be just one half of a master.
            if (playing != null && (container.width != media.optInt("width") || container.height != media.optInt("height")))
                throw ProbeFailure("leaf_size")
            return info(media, listOf(format(base, container.video, container.audio, media.optInt("width"), media.optInt("height"))
                .put("web_layout", media.optString("layout").take(64))))
        }
        require(lines.none { it.startsWith("#EXT-X-SESSION-KEY:") || it.startsWith("#EXT-X-DEFINE:") })
        val audios = lines.filter { it.startsWith("#EXT-X-MEDIA:") }.map(::attrs).filter { it["TYPE"] == "AUDIO" }
        val choices = ArrayList<Pair<JSONObject, List<Resource>>>()
        for (i in lines.indices) if (lines[i].startsWith("#EXT-X-STREAM-INF:")) {
            val a = attrs(lines[i]); val next = lines.getOrNull(i + 1) ?: continue
            if (next.isEmpty() || next.startsWith('#')) continue
            val video = playlist(base, next)
            if (playing != null && video !== playing) continue
            val resolution = a["RESOLUTION"].orEmpty().split('x')
            val codecs = a["CODECS"].orEmpty().split(',')
            val vc = codecs.firstOrNull { Regex("^(avc[13]|hvc1|hev1|vp09|av01).*", RegexOption.IGNORE_CASE).matches(it) } ?: "unknown"
            val ac = codecs.firstOrNull { it.startsWith("mp4a") || it == "opus" || it.startsWith("ac-3") || it.startsWith("ec-3") } ?: "unknown"
            val audioGroup = a["AUDIO"]?.let { group -> audios.filter { it["GROUP-ID"] == group }.sortedByDescending { it["DEFAULT"] == "YES" }.firstOrNull() }
            if (a.containsKey("AUDIO") && audioGroup == null) continue
            val audio = audioGroup?.get("URI")?.let { playlist(base, it) }
            val vf = format(video, vc, if (audio != null) "none" else ac, resolution.getOrNull(0)?.toIntOrNull() ?: 0,
                resolution.getOrNull(1)?.toIntOrNull() ?: 0).put("fps", a["FRAME-RATE"]?.toDoubleOrNull() ?: 0.0)
                .put("tbr", (a["BANDWIDTH"]?.toDoubleOrNull() ?: 0.0) / 1000).put("web_layout", media.optString("layout").take(64))
            if (a["VIDEO-RANGE"] !in setOf(null, "SDR")) continue
            val candidate = info(media, listOfNotNull(vf, audio?.let { format(it, "none", ac) }))
            if (runCatching { WebVideoFormats.select(page, candidate, accepts) }.isSuccess) choices.add(candidate to listOfNotNull(video, audio))
        }
        val observed = choices.filter { it.second.first().uri in resources }
        val currentSize = choices.filter {
            val v = it.first.getJSONArray("formats").getJSONObject(0)
            v.optInt("width") == media.optInt("width") && v.optInt("height") == media.optInt("height")
        }
        val pool = if (current || playing != null) observed.filter { it in currentSize } else observed.ifEmpty { currentSize.ifEmpty { choices } }
        val chosen = pool.maxWithOrNull(compareBy<Pair<JSONObject, List<Resource>>> {
            val v = it.first.getJSONArray("formats").getJSONObject(0); v.optLong("width") * v.optLong("height")
        }.thenBy { it.first.getJSONArray("formats").getJSONObject(0).optDouble("tbr") }) ?: error("No compatible HLS variant")
        chosen.second.forEachIndexed { i, request ->
            val child = hlsRequest(if (i == 0) "variant" else "audio", request) { text(request) }
            validateHls(child.second.lineSequence().map(String::trim).toList(),
                if (current || playing != null) media.optDouble("duration") else 0.0)
        }
        return chosen.first
    }

    /** Static single-period DASH with complete BaseURL/SegmentBase representations. Segment
     * templates/lists remain discovered but require the existing extractor/website path. */
    private fun dash(media: JSONObject, resource: Resource): JSONObject {
        val (base, xml) = text(resource)
        require(!Regex("<!DOCTYPE|<!ENTITY", RegexOption.IGNORE_CASE).containsMatchIn(xml))
        val factory = javax.xml.parsers.DocumentBuilderFactory.newInstance().apply {
            isNamespaceAware = true; isExpandEntityReferences = false
        }
        val document = factory.newDocumentBuilder().apply { setEntityResolver { _, _ -> org.xml.sax.InputSource(java.io.StringReader("")) } }
            .parse(org.xml.sax.InputSource(java.io.StringReader(xml)))
        val root = document.documentElement
        require(root.localName == "MPD" && root.getAttribute("type") != "dynamic")
        val elements = root.getElementsByTagName("*")
        for (i in 0 until elements.length) {
            val e = elements.item(i) as Element
            require(e.localName !in setOf("ContentProtection", "SegmentTemplate", "SegmentList", "Location", "UTCTiming"))
            require(!e.hasAttributeNS("http://www.w3.org/1999/xlink", "href"))
        }
        fun children(e: Element, name: String) = (0 until e.childNodes.length).map { e.childNodes.item(it) }.filterIsInstance<Element>().filter { it.localName == name }
        fun baseAt(e: Element, from: Resource): Resource {
            val urls = children(e, "BaseURL"); require(urls.size <= 1)
            return urls.singleOrNull()?.textContent?.trim()?.let { target(from, it, "file") } ?: from
        }
        val period = children(root, "Period").single()
        require(period.getAttribute("start") in setOf("", "PT0S", "PT0.0S"))
        val durationText = root.getAttribute("mediaPresentationDuration").ifEmpty { period.getAttribute("duration") }
        val duration = java.time.Duration.parse(durationText).toMillis() / 1000.0
        require(duration > 0)
        val pbase = baseAt(period, baseAt(root, base))
        val formats = ArrayList<JSONObject>()
        for (adapt in children(period, "AdaptationSet")) {
            val abase = baseAt(adapt, pbase)
            for (representation in children(adapt, "Representation")) {
                val target = baseAt(representation, abase)
                require(target.uri != base.uri && !target.uri.path.endsWith('/'))
                require(formats.size < 16)
                val probe = probe(target, media, duration)
                formats.add(probe.format)
            }
        }
        require(formats.isNotEmpty())
        return info(media, formats)
    }
}
