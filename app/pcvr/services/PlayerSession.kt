package org.vrpassthroughplayer.plugin

import java.net.InetAddress
import java.nio.file.Files
import java.nio.file.LinkOption.NOFOLLOW_LINKS
import java.nio.file.Path
import java.util.UUID
import org.json.JSONArray
import org.json.JSONObject

internal object SubtitleTextSources {
    fun read(location: String): ByteArray {
        val path = Path.of(location)
        require(Files.isRegularFile(path, NOFOLLOW_LINKS) && Files.size(path) in 1..SubtitleEncoding.MAX_BYTES)
        return Files.newInputStream(path, NOFOLLOW_LINKS).use { it.readNBytes(SubtitleEncoding.MAX_BYTES+1) }
    }

    fun comments(bytes: ByteArray): JSONObject {
        val result = JSONObject()
        SidecarDanmaku.parse(bytes).forEach { (n, packet) -> result.put(n.toString(), packet) }
        return JSONObject().put("segments", result)
    }

    fun sidecar(video: Path): JSONObject {
        require(video.isAbsolute && Files.isRegularFile(video, NOFOLLOW_LINKS))
        val parent = video.parent
        val reader = SidecarDanmaku()
        val names = Files.list(parent).use { stream ->
            stream.map { it.fileName.toString() }.filter { it.endsWith(".xml", true) }.limit(10000).toList()
        }
        reader.discover(video.fileName.toString(), names) { name -> parent.resolve(name).toString() }
        val result = JSONObject()
        reader.load({}, {false}).forEach { (n, packet) -> result.put(n.toString(),packet) }
        return JSONObject().put("segments", result)
    }
}

internal class PlayerSession : AutoCloseable {
    private val voice = VoiceChanger()
    private var receiver: DlnaReceiver? = null
    // Like QuestPlayerPlugin, the renderer owns the cast. Only networking
    // and its thread pools are transient while the runtime has no focus.
    private var transport: DlnaRenderer? = null
    private var udn = ""
    private var loopback = false
    private var preferredPort = 0

    private fun foreground(visible: Boolean) {
        if (!visible) {
            receiver?.let {
                if (it.port > 0) preferredPort = it.port
                it.close()
            }
            receiver = null
            return
        }
        val session = transport ?: return
        if (receiver != null && receiver?.failure.isNullOrEmpty()) return
        receiver?.close()
        receiver = DlnaReceiver(udn, renderer = session).also {
            if (loopback) it.start(InetAddress.getByName("127.0.0.1"), false, preferredPort)
            else it.start(preferredPort = preferredPort)
        }
    }
    private val test = NetworkProxyTestConnection()
    private val books = WindowsBooks()
    private var pages: WebBrowserLibrary? = null
    private var pageData: String? = null

    private fun browser(q: JSONObject): JSONObject {
        if (q.optString("event") == "init") pages = WebBrowserLibrary(q.optString("saved")) { pageData = it }
        requireNotNull(pages)
        val store = pages!!
        pageData = null
        val reply = JSONObject()
        when(q.optString("event")) {
            "init" -> {
                val value = q.optString("policy")
                val routing = (if(value.isEmpty()) ProxySettings.DEFAULT else ProxySettings.parse(value)).browser
                reply.put("server", routing.url).put("bypass", routing.geckoBypass)
            }
            "address" -> reply.put("url", WebBrowserAddress.normalize(q.getString("url")) ?: "")
            "visit" -> {
                store.recordHistory = q.optBoolean("record",false)
                store.visit(q.getString("url"),q.optString("title"),System.currentTimeMillis())
            }
            // Asked as soon as the address is known: some pages keep loading for minutes.
            "page" -> reply.put("video_page", runCatching { WebVideoPage.parse(q.getString("url")) }.isSuccess)
            "edit" -> {
                val request = q.getJSONObject("request")
                val error = store.edit(request)
                reply.put("error", error)
                val token = q.optString("preview")
                if (error.isEmpty() && request.optString("action") == "toggle_bookmark" &&
                    token.matches(Regex("[a-f0-9]{32}"))) {
                    // Removal leaves no entry. Bind only a currently owned bookmark.
                    store.bookmarkEntry(request.optString("url"))?.let { store.attachPreview(it, token) }
                }
            }
        }
        pageData?.let { reply.put("save", it) }
        return reply.put("snapshot",store.snapshot())
    }

    fun handle(op: String, q: JSONObject): JSONObject {
        val token = q.optLong("token")
        val renderer = transport
        return when (op) {
            "web" -> browser(q)
            "voice_effect" -> {
                val style = q.getInt("style")
                val bytes = java.util.Base64.getDecoder().decode(q.getString("pcm"))
                require(style in 1..4 && bytes.size in 640..6400 && bytes.size % 640 == 0)
                val pcm = java.nio.ByteBuffer.wrap(bytes).order(java.nio.ByteOrder.LITTLE_ENDIAN).asShortBuffer()
                val frame = ShortArray(320)
                while (pcm.hasRemaining()) {
                    val at = pcm.position()
                    pcm.get(frame)
                    voice.apply(frame, style)
                    pcm.position(at)
                    pcm.put(frame)
                }
                JSONObject().put("pcm", java.util.Base64.getEncoder().encodeToString(bytes))
            }
            "listen" -> {
                foreground(false)
                transport?.detach()
                transport = null
                if (q.getBoolean("enabled")) {
                    udn = "uuid:" + (runCatching { UUID.fromString(q.optString("uuid")) }.getOrNull() ?: UUID.randomUUID())
                    preferredPort = q.optInt("port",0).takeIf { it in 1024..65535 } ?: 0
                    loopback = q.optBoolean("loopback")
                    transport = DlnaRenderer()
                    foreground(q.optBoolean("focused", true))
                }
                JSONObject().put("enabled", transport != null).put("port",receiver?.port ?: 0)
            }
            "foreground" -> {
                foreground(q.getBoolean("focused"))
                JSONObject().put("enabled", transport != null)
            }
            "status" -> receiver?.let { it.status().put("port", it.port) }
                ?: renderer?.poll()?.put("running", false)?.put("name", "Thru3D")?.put("port", 0)
                    ?.put("address","")?.put("error","") ?: JSONObject()
            "accept" -> renderer!!.accept(token)
            "navigate" -> JSONObject().put("result", renderer!!.navigate(token, q.getInt("direction")))
            "reject" -> JSONObject().also { renderer!!.reject(token) }
            "finish" -> JSONObject().also { renderer!!.finish(token) }
            "detach" -> JSONObject().also { renderer?.detach() }
            "publish" -> JSONObject().also { renderer!!.publish(q.getJSONObject("state")) }
            "sidecar" -> if (q.has("bytes")) SubtitleTextSources.comments(java.util.Base64.getDecoder().decode(q.getString("bytes")))
                else SubtitleTextSources.sidecar(Path.of(q.getString("path")))
            "proxy" -> {
                val settings = try {
                    if (q.has("json")) ProxySettings.parse(q.getString("json")) else ProxySettings.DEFAULT
                } catch (e: Exception) {
                    return JSONObject().put("error",e.message?.takeIf { it in setOf("host","port","bypass") } ?: "invalid")
                }
                val active = if (q.has("proxy")) ProxySettings.parse(q.getString("proxy")) else ProxySettings.DEFAULT
                JSONObject().put("settings", settings.json()).put("restart_required",settings.changedFrom(active))
            }
            "proxy_test" -> JSONObject().put("id", test.begin(q.getString("json")))
            "proxy_result" -> JSONObject().put("value", test.poll(q.getInt("id")))
            "proxy_for" -> {
                val policy = if (q.optString("scope") == "browser") NetworkProxy.browser else NetworkProxy.playback
                JSONObject().put("url", policy.proxyUrlFor(q.getString("url")))
            }
            "book" -> books.open(q)
            "book_turn" -> JSONObject().also { books.turn(q.getString("at"), q.optBoolean("end")) }
            "book_finish" -> JSONObject().also { books.finish() }
            "chapter" -> {
                val flow = books.book!!.chapters[q.getInt("index")].flow
                JSONObject().put("blocks", JSONArray(flow.blocks.map {
                    when (it) {
                        is BookBlock.Text -> JSONObject().put("text", it.text).put("heading", it.heading).put("centered", it.centered)
                        is BookBlock.Image -> JSONObject().put("image", it.path)
                    }
                })).put("anchors", JSONObject(flow.anchors))
            }
            "book_image" -> {
                // Only return resources referenced by the selected, parsed chapter.
                val flow = books.book!!.chapters[q.getInt("chapter")].flow
                val block = flow.blocks[q.getInt("block")] as BookBlock.Image
                val image = books.book!!.resource(block.path)
                JSONObject().also { if (image != null && image.size in 1..8*1024*1024)
                    it.put("bytes",java.util.Base64.getEncoder().encodeToString(image)) }
            }
            "book_cover" -> {
                // Same choice as ReadingCover.kt: the declared cover, or the first picture.
                val book = books.book!!
                val path = (book as? EpubBook)?.coverPath ?: book.chapters.asSequence().flatMap { it.flow.blocks.asSequence() }
                    .filterIsInstance<BookBlock.Image>().firstOrNull()?.path
                val image = path?.let(book::resource)
                JSONObject().also { if (image != null && image.size in 1..8*1024*1024)
                    it.put("bytes",java.util.Base64.getEncoder().encodeToString(image)) }
            }
            "book_search" -> BookSearch.find(books.book!!, q.getString("query"), 100) { false }
            "book_excerpt" -> JSONObject().put("text", BookSearch.excerpt(books.book!!, q.getString("at")))
            "speech" -> {
                val language = NarrationPolicy.language(q.getString("language"))
                val voice = q.getString("voice")
                val codes = WindowsVoices.codes(q)
                val events = q.getJSONArray("events")
                require(events.length() <= 128)
                val prepared = JSONArray()
                val line = q.optInt("line")
                val selected = NarrationPolicy.cues(events, language, line)
                val missing = line > 0 && selected.isEmpty() && NarrationPolicy.cues(events, language).isNotEmpty()
                for (cue in selected) {
                    val text = SubtitleNarrationText.prepare(cue.text, language)
                    if (text.isEmpty()) continue
                    val tries = JSONArray()
                    for (attempt in NarrationPolicy.attempts(false)) {
                        tries.put(JSONObject().put("skip", attempt.randomSkip).put("precision", attempt.precision)
                            .put("frames", NarrationPolicy.generationFrameBudget(text, language, cue.end-cue.start, attempt.minimumFrames)))
                    }
                    prepared.put(JSONObject().put("voice", voice).put("text", text)
                        .put("start", cue.start).put("end", cue.end)
                        .put("attempts", tries))
                }
                JSONObject().put("cues", prepared).put("line_missing", missing).also { if (codes != null) it.put("codes", codes) }
            }
            "comic_speech" -> WindowsSpeech.comic(q)
            else -> error("Unknown player request")
        }
    }

    override fun close() {
        receiver?.close()
        test.close()
        books.close()
    }
}
