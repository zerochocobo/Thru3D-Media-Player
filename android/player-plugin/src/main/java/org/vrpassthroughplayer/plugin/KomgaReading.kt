package org.vrpassthroughplayer.plugin

import android.content.Context
import java.io.InputStream
import org.json.JSONObject

/** Keep authenticated requests on the native side. A page capability dies with its document. */
internal object KomgaReading {
    fun account(app: Context, id: String) = MediaServerStore.get(app, id).also {
        mediaRequire(it.provider == "komga", "Invalid media identity")
    }
    fun requireReady(raw: JSONObject) {
        val media = raw.getJSONObject("media")
        if (raw.optBoolean("deleted")) throw MediaServerFailure("Book unavailable")
        when (media.optString("status")) {
            "READY" -> return
            "UNKNOWN", "OUTDATED" -> throw MediaServerFailure("Book analysis pending")
            "UNSUPPORTED" -> throw MediaServerFailure("Unsupported file type")
            else -> throw MediaServerFailure("Book analysis failed")
        }
    }

    /** BookBridge consumes exactly one sequential stream, copying it to its own bounded local file. */
    fun epub(app: Context, uri: String, cancel: CloudCancellation): PdfNetworkSource {
        val (server,id) = KomgaUri.parse(uri,false)
        val account = account(app,server)
        val http = MediaServerHttp(account)
        try {
            cancel.attachAction(http::close)
            val raw = KomgaClient(account,http).rawBook(id)
            requireReady(raw)
            mediaRequire(raw.getJSONObject("media").optString("mediaProfile") == "EPUB", "Unsupported file type")
            val resume = KomgaPlace.resume(account,http,raw)
            cancel.checkActive()
            val file = http.open(account.endpoint("api/v1/books/$id/file"))
            val source = sequential(file.inputStream,file.contentLengthLong,raw.getLong("sizeBytes")) {
                cancel.detachAction()
                http.close()
            }
            return PdfNetworkSource(source) {
                cancel.checkActive()
                mediaRequire(account(app,server) == account, "Server removed")
            }.also { it.identity = resume }
        } catch (e: Exception) {
            cancel.detachAction()
            http.close()
            throw e
        }
    }

    fun sequential(input: InputStream, length: Long, expected: Long, release: () -> Unit): StreamSource =
        object : StreamSource {
            override val size = if (length < 0) expected else length
            private var opened = false
            init { mediaRequire(size > 0 && size == expected, "Book unavailable") }
            override fun open(): StreamSource.Reader {
                check(!opened)
                opened = true
                return object : StreamSource.Reader {
                    var at = 0L
                    override fun read(offset: Long, buffer: ByteArray, length: Int): Int {
                        check(offset == at)
                        val n = input.read(buffer,0,length)
                        if (n > 0) at += n
                        return n
                    }
                    override fun close() = input.close()
                }
            }
            override fun close() = release()
        }

    fun restorePage(progress: JSONObject, settings: JSONObject, pages: Int): String? {
        val saved = settings.optDouble("komga_saved", -1.0)
        val page = progress.optInt("read_page")
        if (saved < 0 || page <= 0 || pages <= 0) return null
        if (settings.optString("at").isNotEmpty() && (progress.optBoolean("own_device") ||
                progress.optDouble("modified", 0.0) <= saved)) return null
        val index = if (progress.optBoolean("completed")) 0 else page.coerceAtMost(pages) - 1
        return "0/$index/0"
    }

    /** Both viewers use the same authenticated page stream and the same persisted book URI. */
    interface Pages : java.io.Closeable {
        val pages: Int
        val komga: KomgaPlace
        val progress: JSONObject
        fun validate()
        fun image(page: Int, request: CloudCancellation? = null): ByteArray
    }

    /** How the series is meant to be read. Only a series carries it, and a book can be opened without one having
     * been browsed: from the book list, the favourites or the history. A strip then still opens as one. */
    fun direction(client: KomgaClient, raw: JSONObject): String? = runCatching {
        client.readingDirection(raw.getString("seriesId")).takeIf { it in setOf("LEFT_TO_RIGHT","RIGHT_TO_LEFT","VERTICAL","WEBTOON") }
    }.getOrNull()

    fun pages(app: Context, uri: String, session: CloudCancellation): Pages {
        val (server,id) = KomgaUri.parse(uri,true)
        val account = account(app,server)
        val (media,progress) = MediaServerHttp(account).use { http ->
            session.attachAction(http::close)
            try {
                val raw = KomgaClient(account,http).rawBook(id)
                requireReady(raw)
                raw.getJSONObject("media") to KomgaPlace.resume(account,http,raw).also { progress ->
                    direction(KomgaClient(account,http),raw)?.let { progress.put("reading_direction",it) }
                }
            } finally { session.detachAction() }
        }
        mediaRequire(media.optString("mediaProfile") in setOf("PDF","DIVINA") || media.optBoolean("epubDivinaCompatible"),"Unsupported file type")
        return object : Pages {
            override val pages = media.getInt("pagesCount").also { require(it in 1..20000) { "PDF_PAGE_LIMIT" } }
            override val komga = KomgaPlace(uri,media.getString("mediaProfile"))
            override val progress = progress.also { it.remove("locator") }
            override fun validate() {
                session.checkActive()
                mediaRequire(account(app,server) == account, "Server removed")
            }
            override fun image(page: Int, request: CloudCancellation?): ByteArray {
                require(page in 0 until pages)
                validate()
                val http = MediaServerHttp(account,readTimeoutMs = 30000)
                try {
                    session.attachAction(http::close)
                    request?.attachAction(http::close)
                    val bytes = pageBytes(account,http,id,page)
                    validate()
                    request?.checkActive()
                    return bytes
                } finally {
                    request?.detachAction()
                    session.detachAction()
                    http.close()
                }
            }
            override fun close() = session.cancel()
        }
    }

    fun pageBytes(account: MediaServerAccount, http: MediaServerHttp, id: String, index: Int): ByteArray {
        mediaRequire(index in 0 until 20000)
        val path = "api/v1/books/${KomgaUri.id(id)}/pages/${index+1}?contentNegotiation=false"
        for (suffix in listOf("", "&convert=jpeg")) {
            val c = http.open(account.endpoint(path+suffix),accept="image/*")
            try {
                val type = c.contentType.orEmpty().substringBefore(';').lowercase()
                if (!type.startsWith("image/")) throw MediaServerFailure("Book unavailable")
                if (type !in setOf("image/jpeg","image/png","image/webp")) continue
                val limit = 32 * 1024 * 1024
                mediaRequire(c.contentLengthLong <= limit, "Server response too large")
                val bytes = java.io.ByteArrayOutputStream()
                c.inputStream.use { input ->
                    val buffer = ByteArray(65536)
                    while (true) {
                        val count = input.read(buffer)
                        if (count < 0) break
                        mediaRequire(bytes.size() + count <= limit, "Server response too large")
                        bytes.write(buffer,0,count)
                    }
                }
                mediaRequire(bytes.size() > 0 && (c.contentLengthLong < 0 || bytes.size().toLong() == c.contentLengthLong),"Book unavailable")
                return bytes.toByteArray()
            } finally { http.release(c) }
        }
        throw MediaServerFailure("Unsupported file type")
    }
}
