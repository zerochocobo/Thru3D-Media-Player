package org.vrpassthroughplayer.plugin

import java.io.File
import java.io.InputStream
import java.net.URI
import java.nio.file.Files
import java.nio.file.LinkOption.NOFOLLOW_LINKS
import java.nio.file.Path
import java.time.Instant
import java.util.concurrent.Executors
import java.util.concurrent.ScheduledFuture
import java.util.concurrent.TimeUnit
import org.json.JSONArray
import org.json.JSONObject

/**
 * The reading mode's book (BookBridge.kt): a file of this computer, or one brought from a share, a cloud drive or
 * a Komga server. The parsers need a seekable file, so a book from elsewhere is copied once and the copy goes with it.
 */
internal class WindowsBooks : AutoCloseable {
    var book: Book? = null
        private set
    private var copy: File? = null
    private var folder: File? = null
    private var mark = ""
    private var account: MediaServerAccount? = null
    private var place: KomgaPlace? = null
    private val turns = lazy { Turns() }

    fun open(q: JSONObject): JSONObject {
        clear()
        folder = q.optString("folder").takeIf { it.isNotEmpty() }?.let(::File)
        mark = q.optString("mark")
        return try {
            when {
                q.has("path") -> {
                    val path = Path.of(q.getString("path"))
                    require(path.isAbsolute && Files.isRegularFile(path, NOFOLLOW_LINKS) && Books.named(path.fileName.toString()))
                    describe(Books.open(path.toFile(), path.fileName.toString()))
                }
                q.has("account") -> server(q)
                else -> {
                    val name = q.getString("name")
                    require(Books.named(name))
                    describe(Books.open(fetch(q, name), name))
                }
            }
        } catch (e: Throwable) {
            val server = q.has("account")
            clear()
            JSONObject().put("error", if (server && e is MediaServerFailure) e.code
                else e.message?.takeIf { it in setOf("BOOK_PROTECTED", "BOOK_CACHE_FULL") } ?: "BOOK_UNAVAILABLE")
        }
    }

    private fun describe(opened: Book): JSONObject {
        book = opened
        return JSONObject().put("title", opened.title).put("language", opened.language)
            .put("chapters", JSONArray(opened.chapters.map { it.title }))
            .put("contents", JSONArray(opened.contents.map { JSONObject().put("title", it.title)
                .put("chapter", it.chapter).put("anchor", it.anchor).put("depth", it.depth) }))
    }

    private fun fetch(q: JSONObject, name: String): File {
        if (q.has("file")) {
            val path = Path.of(q.getString("file"))
            require(path.isAbsolute && Files.isRegularFile(path))
            return Files.newInputStream(path).use { keep(it, Files.size(path), name) }
        }
        val headers = q.optString("headers").split("\r\n").filter { ':' in it }
            .associate { it.substringBefore(':').trim() to it.substringAfter(':').trim() }
        return RemoteMediaHttp().use { http ->
            val c = http.open(URI(q.getString("url")), "", headers)
            c.inputStream.use { keep(it, c.contentLengthLong, name) }
        }
    }

    /** All of [size] bytes, or as many as come when the source did not say. */
    private fun keep(input: InputStream, size: Long, name: String): File {
        require(size <= SOURCE_BYTES && size != 0L) { "BOOK_UNAVAILABLE" }
        // The player removes it by its mark when this helper is ended before it could.
        val folder = requireNotNull(folder)
        require(folder.isAbsolute && mark.matches(Regex("[0-9a-f]{8,32}")))
        folder.mkdirs()
        forgetOld()
        if (folder.usableSpace < maxOf(size, 0) + RESERVE) error("BOOK_CACHE_FULL")
        val target = File.createTempFile("$mark-", "." + name.substringAfterLast('.').take(8).filter { it.isLetterOrDigit() }, folder)
        copy = target
        target.outputStream().use { output ->
            val buffer = ByteArray(1 shl 16)
            var total = 0L
            while (true) {
                val read = input.read(buffer)
                if (read < 0) break
                total += read
                require(total <= SOURCE_BYTES) { "BOOK_UNAVAILABLE" }
                if (total and 0xFFFFFL < read && folder.usableSpace < RESERVE) error("BOOK_CACHE_FULL")
                output.write(buffer, 0, read)
            }
            require(total > 0 && (size < 0 || total == size)) { "BOOK_UNAVAILABLE" }
        }
        return target
    }

    /** Earlier versions kept them in the temporary folder, where one could stay. */
    private fun forgetOld() {
        val before = System.currentTimeMillis() - 24 * 3_600_000L
        runCatching {
            Files.newDirectoryStream(Path.of(System.getProperty("java.io.tmpdir")), "thru3d-book-*").use { found ->
                for (file in found) runCatching {
                    if (Files.isRegularFile(file, java.nio.file.LinkOption.NOFOLLOW_LINKS) &&
                        Files.getLastModifiedTime(file).toMillis() < before) Files.delete(file)
                }
            }
        }
    }

    private fun server(q: JSONObject): JSONObject {
        val uri = q.getString("uri")
        val settings = q.getJSONObject("settings")
        val (server, id) = KomgaUri.parse(uri, false)
        val owner = MediaSession.account(q.getJSONObject("account"))
        mediaRequire(owner.provider == "komga" && owner.id == server, "Invalid media identity")
        PlaybackPrivacy.mode = if (q.optBoolean("history")) "all" else "none"
        account = owner
        var resume: JSONObject? = null
        val file = if (settings.optBoolean("komga_web")) null else try {
            MediaServerHttp(owner).use { http ->
                val raw = KomgaClient(owner, http).rawBook(id)
                KomgaReading.requireReady(raw)
                mediaRequire(raw.getJSONObject("media").optString("mediaProfile") == "EPUB", "Unsupported file type")
                resume = KomgaPlace.resume(owner, http, raw)
                val c = http.open(owner.endpoint("api/v1/books/$id/file"))
                val expected = raw.getLong("sizeBytes")
                mediaRequire(expected > 0 && (c.contentLengthLong < 0 || c.contentLengthLong == expected), "Book unavailable")
                c.inputStream.use { keep(it, expected, "book.epub") }
            }
        } catch (e: MediaServerFailure) {
            // Reading without permission to download: the server gives one chapter at a time.
            if (e.httpStatus != 403) throw e
            null
        }
        if (file != null) {
            val opened = Books.open(file, "book.epub")
            val chapters = KomgaChapters(opened.chapters)
            place = KomgaPlace(uri, "EPUB", chapters)
            return describe(opened).put("komga_at", KomgaWebPub.remotePosition(resume, settings)?.let(chapters::restore))
        }
        val web = KomgaWebPub.open(owner, id, CloudCancellation(), settings) {}
        val chapters = KomgaChapters(web.chapters)
        place = KomgaPlace(uri, "EPUB", chapters)
        return describe(web).put("komga_at", web.remote?.let(chapters::restore))
            .put("komga_chapter", web.index).put("komga_count", web.chapters.size).apply {
                val rows = getJSONArray("contents")
                for (i in 0 until rows.length()) rows.getJSONObject(i).put("komga_at", "$i/0/0")
            }
    }

    /** The reader left a page. Quick turns become one, sent a moment after the last. */
    fun turn(at: String, end: Boolean) {
        val owner = account ?: return
        val book = place ?: return
        val modified = Instant.now()
        turns.value.put {
            MediaServerHttp(owner, 5000, 10000).use { book.send(owner, it, at, end, modified) { true } }
        }
    }

    /** Sends a turn that still waits, for a book being closed. */
    fun finish() { if (turns.isInitialized()) turns.value.finish() }

    private fun clear() {
        runCatching { book?.close() }
        book = null
        copy?.delete()
        copy = null
        account = null
        place = null
    }

    override fun close() {
        clear()
        if (turns.isInitialized()) turns.value.close()
    }

    /** A turn the server refuses is not sent again: the place here stays, and a later turn brings the newer one. */
    private class Turns : AutoCloseable {
        private val worker = Executors.newSingleThreadScheduledExecutor { Thread(it, "KomgaProgress").apply { isDaemon = true } }
        private var waiting: (() -> Unit)? = null
        private var next: ScheduledFuture<*>? = null
        @Synchronized fun put(job: () -> Unit) {
            next?.cancel(false)
            waiting = job
            next = worker.schedule(::send, 1200, TimeUnit.MILLISECONDS)
        }
        private fun send() {
            val job = synchronized(this) { waiting.also { waiting = null } }
            runCatching { job?.invoke() }
        }
        fun finish() { runCatching { worker.submit(::send).get(15, TimeUnit.SECONDS) } }
        override fun close() { worker.shutdownNow() }
    }

    private companion object {
        const val SOURCE_BYTES = 512L * 1024 * 1024
        const val RESERVE = 64L shl 20
    }
}
