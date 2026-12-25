package org.vrpassthroughplayer.plugin

import android.content.ContentValues
import android.content.Context
import android.net.Uri
import android.os.Environment
import android.provider.MediaStore
import android.webkit.MimeTypeMap
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.io.InputStream
import java.io.OutputStream
import java.net.URLDecoder
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean

/**
 * Files a page hands over instead of showing (Gecko's onExternalResponse): a download link,
 * an attachment response or a blob the page saves. Without this they were silently dropped.
 * Saved straight to Download/Thru3D through MediaStore, so no storage permission is needed and
 * the media library finds them; like a desktop browser, a download starts without asking.
 */
class WebBrowserDownloads(private val sink: Sink, private val changed: () -> Unit) : AutoCloseable {
    /** Where a file goes; [MediaStoreSink] on the headset, a folder in tests. */
    interface Sink {
        fun create(name: String, mime: String): Target
    }
    interface Target {
        /** The name actually given (the store renames clashes) and the absolute path the library opens. */
        val name: String
        val path: String
        val output: OutputStream
        fun commit()
        fun discard()
    }

    class Item(val id: Int, var name: String, val mime: String, val total: Long, val source: String, val incognito: Boolean = false) {
        @Volatile var received = 0L
        @Volatile var state = "running" // running, done, failed, cancelled
        @Volatile var path = ""
        @Volatile var error = ""
        val cancelled = AtomicBoolean(false)
        @Volatile var forgotten = false
        fun json(): JSONObject = JSONObject().put("id", id).put("name", name).put("mime", mime).put("total", total)
            .put("received", received).put("state", state).put("path", path).put("error", error).put("host", source).put("private", incognito)
    }

    private val worker = Executors.newFixedThreadPool(MAX_RUNNING) { Thread(it, "BrowserDownload").apply { isDaemon = true } }
    private val items = mutableListOf<Item>()
    private var next = 0
    @Volatile private var closed = false

    /** Takes ownership of [body] (always closed). False when it was refused (too many at once). */
    @Synchronized fun start(uri: String, headers: Map<String, String>, body: InputStream?, now: () -> Long = System::currentTimeMillis, incognito: Boolean = false): Boolean {
        if (closed || body == null || items.count { it.state == "running" } >= MAX_RUNNING) { runCatching { body?.close() }; return false }
        val mime = mimeType(header(headers, "content-type"))
        val name = fileName(uri, header(headers, "content-disposition"), mime)
        val total = header(headers, "content-length")?.trim()?.toLongOrNull()?.takeIf { it >= 0 } ?: -1L
        val item = Item(++next, name, mime, total, host(uri), incognito)
        items.add(0, item)
        while (items.size > MAX_LISTED) items.indexOfLast { it.state != "running" }.takeIf { it >= 0 }?.let { items.removeAt(it) } ?: break
        changed()
        worker.execute { save(item, body, now) }
        return true
    }

    private fun save(item: Item, body: InputStream, now: () -> Long) {
        var target: Target? = null
        try {
            body.use { input ->
                target = sink.create(item.name, item.mime)
                val out = target!!
                item.name = out.name; item.path = out.path
                changed()
                val buffer = ByteArray(64 * 1024)
                var reported = now()
                out.output.use { output ->
                    while (true) {
                        if (item.cancelled.get() || closed) throw CancelledDownload()
                        val count = input.read(buffer)
                        if (count < 0) break
                        output.write(buffer, 0, count)
                        item.received += count
                        if (now() - reported >= PROGRESS_MS) { reported = now(); changed() }
                    }
                }
                out.commit()
            }
            item.state = "done"
        } catch (_: CancelledDownload) {
            target?.let { runCatching { it.discard() } }
            item.state = "cancelled"
        } catch (error: Throwable) {
            target?.let { runCatching { it.discard() } }
            item.state = if (item.cancelled.get()) "cancelled" else "failed"
            item.error = if (target == null) "storage" else "network"
        }
        changed()
    }
    private class CancelledDownload : Exception()

    @Synchronized fun cancel(id: Int) { items.firstOrNull { it.id == id && it.state == "running" }?.cancelled?.set(true) }
    /** Forgets finished entries; the saved files stay. */
    @Synchronized fun clear() { items.removeAll { it.state != "running" }; changed() }
    /** The private windows are gone: what they saved leaves the list, the files stay. One still running finishes unlisted. */
    @Synchronized fun forgetPrivate() { items.filter { it.incognito }.forEach { it.forgotten = true }; items.removeAll { it.forgotten && it.state != "running" } }
    @Synchronized fun snapshot(): JSONArray = JSONArray().apply { items.filterNot { it.forgotten }.forEach { put(it.json()) } }
    @Synchronized fun running(): Int = items.count { it.state == "running" }

    override fun close() {
        closed = true
        synchronized(this) { items.forEach { it.cancelled.set(true) } }
        worker.shutdown()
    }

    /** Download/Thru3D through MediaStore: pending (hidden) until complete, removed if it fails. */
    class MediaStoreSink(private val context: () -> Context?) : Sink {
        override fun create(name: String, mime: String): Target {
            val resolver = (context() ?: error("context")).contentResolver
            val values = ContentValues().apply {
                put(MediaStore.MediaColumns.DISPLAY_NAME, name)
                put(MediaStore.MediaColumns.MIME_TYPE, mime)
                put(MediaStore.MediaColumns.RELATIVE_PATH, RELATIVE)
                put(MediaStore.MediaColumns.IS_PENDING, 1)
            }
            val uri: Uri = resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values) ?: error("insert")
            val stream = try { resolver.openOutputStream(uri) ?: error("open") } catch (error: Throwable) {
                runCatching { resolver.delete(uri, null, null) }; throw error
            }
            val given = resolver.query(uri, arrayOf(MediaStore.MediaColumns.DISPLAY_NAME), null, null, null)?.use {
                if (it.moveToFirst()) it.getString(0) else null } ?: name
            return object : Target {
                override val name = given
                override val path = File(Environment.getExternalStorageDirectory(), "$RELATIVE/$given").absolutePath
                override val output = stream
                override fun commit() {
                    resolver.update(uri, ContentValues().apply { put(MediaStore.MediaColumns.IS_PENDING, 0) }, null, null)
                }
                override fun discard() { runCatching { stream.close() }; resolver.delete(uri, null, null) }
            }
        }
    }

    companion object {
        const val MAX_RUNNING = 3
        const val MAX_LISTED = 30
        const val PROGRESS_MS = 250L
        val RELATIVE = Environment.DIRECTORY_DOWNLOADS + "/Thru3D"
        private const val MAX_NAME = 120

        fun header(headers: Map<String, String>, key: String): String? =
            headers.entries.firstOrNull { it.key.equals(key, ignoreCase = true) }?.value

        fun mimeType(contentType: String?): String {
            val value = contentType.orEmpty().substringBefore(';').trim().lowercase()
            return if (Regex("[a-z0-9.+-]+/[a-z0-9.+-]+").matches(value)) value else "application/octet-stream"
        }

        fun host(uri: String): String = runCatching { java.net.URI(uri).host }.getOrNull().orEmpty()

        /** Content-Disposition (filename*, then filename), else the URL's last segment, else "download";
         * made safe for the store and given the MIME type's extension when it has none. */
        fun fileName(uri: String, disposition: String?, mime: String): String {
            val fromHeader = disposition?.let { value ->
                Regex("filename\\*\\s*=\\s*([^']*)'[^']*'([^;]+)", RegexOption.IGNORE_CASE).find(value)?.let { match ->
                    runCatching { URLDecoder.decode(match.groupValues[2].trim().trim('"'), match.groupValues[1].ifBlank { "UTF-8" }) }.getOrNull()
                } ?: Regex("filename\\s*=\\s*(\"([^\"]*)\"|[^;]+)", RegexOption.IGNORE_CASE).find(value)?.let { match ->
                    match.groupValues[2].ifEmpty { match.groupValues[1] }.trim()
                }
            }
            val fromUrl = if (uri.startsWith("http", ignoreCase = true)) uri.substringBefore('#').substringBefore('?')
                .trimEnd('/').substringAfterLast('/').let { runCatching { URLDecoder.decode(it, "UTF-8") }.getOrDefault(it) } else ""
            var name = clean(fromHeader?.takeIf { clean(it).isNotEmpty() } ?: fromUrl)
            if (name.isEmpty()) name = "download"
            if (!name.contains('.') || name.substringAfterLast('.').length > 8) {
                extension(mime)?.let { name = "$name.$it" }
            }
            return name
        }

        private fun extension(mime: String): String? = when (mime) {
            "application/octet-stream" -> null
            else -> runCatching { MimeTypeMap.getSingleton().getExtensionFromMimeType(mime) }.getOrNull()
                ?: mime.substringAfter('/').takeIf { Regex("[a-z0-9]{2,5}").matches(it) }
        }

        private fun clean(value: String): String {
            val stripped = value.substringAfterLast('/').substringAfterLast('\\')
                .replace(Regex("[\\u0000-\\u001f\\u007f:*?\"<>|]"), "_").trim().trim('.', ' ')
            if (stripped.length <= MAX_NAME) return stripped
            val dot = stripped.lastIndexOf('.')
            val ext = if (dot > 0 && stripped.length - dot <= 9) stripped.substring(dot) else ""
            return stripped.take(MAX_NAME - ext.length) + ext
        }
    }
}
