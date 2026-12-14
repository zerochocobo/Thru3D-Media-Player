package org.vrpassthroughplayer.plugin

import org.json.JSONArray
import org.json.JSONObject
import java.net.URLDecoder
import java.net.URLEncoder

/**
 * The server may grant PAGE_STREAMING without FILE_DOWNLOAD. Read only the selected spine item
 * and its declared images. Never fetch a URL supplied by a publication, save a copy, or execute HTML.
 */
internal class KomgaWebPub private constructor(
    private val account: MediaServerAccount, private val http: MediaServerHttp, private val id: String,
    private val cancel: CloudCancellation, private val checkAccount: () -> Unit,
    manifest: JSONObject, settings: JSONObject, val remote: JSONObject?
) : Book {
    override val title = manifest.optJSONObject("metadata")?.optString("title").orEmpty().take(256)
    override val language = manifest.optJSONObject("metadata")?.optJSONArray("language")?.optString(0).orEmpty()
    private val marker = "/books/$id/resource/"
    private val images = mutableSetOf<String>()
    override val contents: List<BookContents>
    override val chapters: List<BookChapter>
    val index: Int
    private var lastImage: Pair<String,ByteArray>? = null

    private fun path(link: String): String? {
        val part = link.substringBefore('#').substringBefore('?').substringAfter(marker,"")
        if (part.isBlank() || part.length > 2048) return null
        val name = runCatching { URLDecoder.decode(part.replace("+","%2B"),"UTF-8") }.getOrNull() ?: return null
        return name.takeIf { it.none { c -> c.isISOControl() || c == '\\' } &&
            it.split('/').none { segment -> segment in setOf("",".","..") } }
    }
    private fun get(name: String, limit: Int): ByteArray {
        cancel.checkActive()
        checkAccount()
        val encoded = name.split('/').joinToString("/") { URLEncoder.encode(it,"UTF-8").replace("+","%20") }
        val bytes = http.bytes(account.endpoint("api/v1/books/$id/resource/$encoded"),limit)
        cancel.checkActive()
        return bytes
    }
    init {
        val order = manifest.getJSONArray("readingOrder")
        mediaRequire(order.length() in 1..10000,"Book unavailable")
        val paths = List(order.length()) { i ->
            path(order.getJSONObject(i).getString("href")) ?: throw MediaServerFailure("Book unavailable")
        }
        val resources = manifest.optJSONArray("resources") ?: JSONArray()
        for (i in 0 until resources.length()) {
            val item = resources.getJSONObject(i)
            if (item.optString("type").startsWith("image/")) path(item.optString("href"))?.let(images::add)
        }
        val titles = HashMap<String,String>()
        fun visit(rows: JSONArray?, depth: Int) {
            if (rows == null || depth > 8) return
            for (i in 0 until rows.length()) {
                val row = rows.getJSONObject(i)
                val name = row.optString("title").trim()
                if (name.isNotEmpty()) path(row.optString("href"))?.let { titles.putIfAbsent(it,name.take(256)) }
                visit(row.optJSONArray("children"),depth+1)
            }
        }
        visit(manifest.optJSONArray("toc"),0)
        val saved = settings.optString("at").substringBefore('/').toIntOrNull() ?: 0
        val locator = remote?.optString("href")?.substringBefore('#').orEmpty()
        val decoded = runCatching { URLDecoder.decode(locator.replace("+","%2B"),"UTF-8") }.getOrNull()
        val remoteIndex = paths.indexOf(locator).takeIf { it >= 0 } ?: paths.indexOf(decoded)
        val start = (remoteIndex.takeIf { it >= 0 } ?: saved).coerceIn(paths.indices)
        // A few books have empty wrappers in their spine. Follow only a short run of them.
        val direction = if (settings.optBoolean("komga_back")) -1 else 1
        var at = start
        var flow: BookFlow
        while (true) {
            val current = paths[at]
            val html = Books.decode(get(current,16 * 1024 * 1024),true)
            flow = BookMarkup.flow(html) { link ->
                path(link) ?: Books.join(current,link)
            }
            if (flow.blocks.isNotEmpty()) break
            at += direction
            mediaRequire(at in paths.indices && kotlin.math.abs(at-start) <= 4,"Book unavailable")
        }
        index = at
        val empty = BookFlow(emptyList(),emptyMap())
        chapters = paths.mapIndexed { i, href ->
            val heading = if (i == index) (flow.blocks.firstOrNull { it is BookBlock.Text && it.heading > 0 } as? BookBlock.Text)?.text else null
            BookChapter(titles[href] ?: heading?.take(256) ?: (i+1).toString(),if (i == index) flow else empty,href)
        }
        contents = chapters.mapIndexed { i, chapter -> BookContents(chapter.title,0,i,"") }
    }

    override fun resource(path: String): ByteArray? {
        if (path !in images) return null
        lastImage?.let { if (it.first == path) return it.second }
        lastImage = null
        return try {
            get(path,32 * 1024 * 1024).also { lastImage = path to it }
        } catch (e: MediaServerFailure) {
            if (e.httpStatus == 404) null else throw e
        }
    }
    override fun close() {
        lastImage = null
        cancel.detachAction()
        http.close()
    }
    companion object {
        fun remotePosition(progress: JSONObject?, settings: JSONObject): JSONObject? {
            val saved = settings.optDouble("komga_saved",-1.0)
            if (saved < 0 || progress == null || progress.optBoolean("completed")) return null
            if (settings.optString("at").isNotBlank() && (progress.optBoolean("own_device") ||
                    progress.optDouble("modified",0.0) <= saved)) return null
            return progress.optJSONObject("locator")
        }
        fun open(account: MediaServerAccount, id: String, cancel: CloudCancellation, settings: JSONObject,
                 checkAccount: () -> Unit): KomgaWebPub {
            val http = MediaServerHttp(account)
            try {
                cancel.attachAction(http::close)
                val raw = KomgaClient(account,http).rawBook(id)
                KomgaReading.requireReady(raw)
                mediaRequire(raw.getJSONObject("media").optString("mediaProfile") == "EPUB","Unsupported file type")
                val progress = if (settings.optDouble("komga_saved",-1.0) >= 0) KomgaPlace.resume(account,http,raw) else null
                val bytes = http.bytes(account.endpoint("api/v1/books/$id/manifest"),4 * 1024 * 1024)
                return KomgaWebPub(account,http,id,cancel,checkAccount,JSONObject(String(bytes)),
                    settings,remotePosition(progress,settings))
            } catch (e: Throwable) {
                cancel.detachAction()
                http.close()
                throw e
            }
        }
    }
}
