package org.vrpassthroughplayer.plugin

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Color
import android.graphics.pdf.PdfRenderer
import android.net.Uri
import android.os.ParcelFileDescriptor
import java.io.Closeable
import java.io.File
import org.json.JSONObject
import kotlin.math.roundToInt

/** Android's platform renderer, with bounded pixels and disposable per-request output. */
internal class PdfBridge(private val context: () -> Context?,
    private val streamSource: (String, CloudCancellation, org.json.JSONObject) -> PdfNetworkSource,
    emit: (Int, String) -> Unit) : Closeable {
    private var prepared = false // Only accessed by the document render worker.
    private var networkPrepared = false
    private val outputs = mutableSetOf<File>() // Guarded by the shared cache lock until copied.
    private fun cache() = File(context()?.cacheDir ?: error("PDF_UNAVAILABLE"), "pdf-pages")
    private val documents = PdfDocuments(open@{ source, cancellation, hint ->
        val app = context() ?: error("PDF_UNAVAILABLE")
        val uri = Uri.parse(source)
        if (uri.scheme == "medialib") {
            val stream = KomgaReading.pages(app, source, cancellation)
            return@open object : PdfDocuments.Renderer {
                override val pages = stream.pages
                override val komga = stream.komga
                override val sourceIdentity = stream.progress
                override fun validate() = stream.validate()
                override fun render(page: Int, edge: Int) = renderReading(page, edge, null)
                override fun renderReading(page: Int, edge: Int, request: CloudCancellation?) = imageFile(stream.image(page, request))
                override fun close() = stream.close()
            }
        }
        val input = if (uri.scheme in setOf("cloud", "smb", "usb")) streamInput(app, source, cancellation, hint) else null
        val proxy = input?.first
        val descriptor = proxy?.descriptor ?: if (uri.scheme == "file")
                ParcelFileDescriptor.open(File(uri.path ?: error("PDF_UNAVAILABLE")), ParcelFileDescriptor.MODE_READ_ONLY)
            else app.contentResolver.openFileDescriptor(uri, "r") ?: error("PDF_UNAVAILABLE")
        val pdf = try { PdfRenderer(descriptor) }
            catch (error: Exception) {
                descriptor.close()
                proxy?.throwFailure() // Preserve IO errors without consulting an already released descriptor.
                when (error) {
                    is SecurityException -> throw IllegalArgumentException("PDF_PASSWORD_UNSUPPORTED")
                    is IllegalArgumentException -> throw IllegalArgumentException("PDF_NOT_SEEKABLE")
                    else -> throw error
                }
            }
        object : PdfDocuments.Renderer {
            override val pages = pdf.pageCount
            override fun cover() = ReadingCover.pdf(pdf)
            override val sourceIdentity = input?.second ?: org.json.JSONObject()
            override fun validate() { proxy?.check() }
            override fun render(page: Int, edge: Int): File {
                val started = System.nanoTime()
                proxy?.check()
                val directory = pageDirectory()
                return pdf.openPage(page).use { sheet ->
                    require(sheet.width > 0 && sheet.height > 0) { "PDF_UNAVAILABLE" }
                    val scale = edge.toDouble() / maxOf(sheet.width, sheet.height)
                    val width = maxOf(1, (sheet.width * scale).roundToInt())
                    val height = maxOf(1, (sheet.height * scale).roundToInt())
                    check(directory.usableSpace > PdfReadCache.RESERVE_BYTES + width.toLong() * height * 4) { "PDF_CACHE_FULL" }
                    val bitmap = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
                    var output: File? = null
                    try {
                        bitmap.eraseColor(Color.WHITE)
                        sheet.render(bitmap, null, null, PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY)
                        proxy?.check()
                        val rendered = System.nanoTime()
                        output = synchronized(PhotoCache.lock) {
                            File.createTempFile("page-", ".jpg", directory).also { outputs.add(it) }
                        }
                        // Pages have an opaque white canvas. Match the high-quality screenshot
                        // path instead of spending seconds compressing a temporary PNG per page.
                        output.outputStream().use { check(bitmap.compress(Bitmap.CompressFormat.JPEG, 98, it)) }
                        if (BuildConfig.DEBUG && PlaybackPrivacy.diagnostics) {
                            val finished = System.nanoTime()
                            android.util.Log.i("QuestPdfPage", "pixels=${width}x$height render_ms=${(rendered-started)/1_000_000} encode_ms=${(finished-rendered)/1_000_000} total_ms=${(finished-started)/1_000_000}")
                        }
                        output
                    } catch (error: Throwable) {
                        synchronized(PhotoCache.lock) { output?.let { outputs.remove(it); it.delete() } }
                        throw error
                    }
                    finally { bitmap.recycle() }
                }
            }
            override fun close() { try { pdf.close() } finally { proxy?.close() } }
        }
    }, emit)

    private fun pageDirectory(): File = synchronized(PhotoCache.lock) {
        val root = cache()
        check(root.isDirectory || root.mkdirs()) { "PDF_CACHE_FULL" }
        if (!prepared) {
            root.listFiles()?.filter { it.isFile && it.name.startsWith("page-") }?.forEach { it.delete() }
            prepared = true
        }
        root
    }

    private fun imageFile(bytes: ByteArray): File {
        val root = pageDirectory()
        check(root.usableSpace > PdfReadCache.RESERVE_BYTES + bytes.size) { "PDF_CACHE_FULL" }
        val file = synchronized(PhotoCache.lock) { File.createTempFile("page-", ".img", root).also { outputs.add(it) } }
        try { file.writeBytes(bytes); return file }
        catch (error: Throwable) {
            synchronized(PhotoCache.lock) { outputs.remove(file); file.delete() }
            throw error
        }
    }

    private fun cachedInput(app: Context, source: PdfNetworkSource): Pair<PdfReadCache, File> {
        var file: File? = null
        try {
            require(source.source.size > 0) { "PDF_UNAVAILABLE" }
            file = synchronized(PhotoCache.lock) {
                val root = File(app.cacheDir, "pdf-sources")
                check(root.isDirectory || root.mkdirs()) { "PDF_CACHE_FULL" }
                if (!networkPrepared) {
                    root.listFiles()?.filter { it.isFile && it.name.startsWith("source-") }?.forEach { it.delete() }
                    networkPrepared = true
                }
                File.createTempFile("source-", ".blocks", root).also { outputs.add(it) }
            }
            return PdfReadCache(source, file) to file
        } catch (error: Exception) {
            source.close()
            synchronized(PhotoCache.lock) { file?.let { outputs.remove(it); it.delete() } }
            throw error
        }
    }
    private fun streamInput(app: Context, uri: String, cancellation: CloudCancellation, hint: JSONObject): Pair<PdfProxyInput, JSONObject> {
        val source = streamSource(uri, cancellation, hint)
        val (cached, path) = cachedInput(app, source)
        fun release() {
            cancellation.cancel()
            synchronized(PhotoCache.lock) { outputs.remove(path) }
        }
        return try { PdfProxyInput(app, cached, ::release) to source.identity }
        catch (error: Exception) { cached.close(); release(); throw error }
    }

    fun openMobi(id: Int, uri: String, identity: String) = documents.open(id, uri, identity) { address, cancel, hint ->
        val app = context() ?: error("BOOK_UNAVAILABLE")
        val parsed = Uri.parse(address)
        if (parsed.scheme == "file") {
            MobiComic.open(MobiBook(File(parsed.path ?: error("BOOK_UNAVAILABLE")), address), JSONObject(), ::imageFile)
        } else {
            val source = if (parsed.scheme == "content") PdfNetworkSource(ArchiveFileSource(app,address)) { cancel.checkActive() }
                else streamSource(address, cancel, hint)
            val (cached, path) = cachedInput(app, source)
            val input = CachedMobiInput(cached) { synchronized(PhotoCache.lock) { outputs.remove(path) } }
            MobiComic.open(MobiBook(input, address), source.identity, ::imageFile)
        }
    }
    fun open(id: Int, uri: String) = documents.open(id, uri)
    fun openAt(id: Int, uri: String, identity: String) = documents.open(id, uri, identity)
    fun retain(session: String) = documents.retain(session)
    fun release(session: String) = documents.release(session)
    fun resolve(uri: String, edge: Int) = documents.resolve(uri, edge)
    fun resolveReading(uri: String, cancellation: CloudCancellation) = documents.resolve(uri, 3072, cancellation) { cancellation.cancelled }
    fun validate(uri: String) = documents.validate(uri)
    fun progress(key: String, page: Int) = documents.progress(key,page)
    fun releaseImage(uri: String) {
        runCatching {
            val value = Uri.parse(uri)
            if (value.scheme != "file") return
            val file = File(value.path ?: return)
            synchronized(PhotoCache.lock) {
                if (outputs.remove(file)) file.delete()
            }
        }
    }
    fun cacheDirectories(): Set<File> = synchronized(PhotoCache.lock) { outputs.toSet() }
    override fun close() = documents.close()
}
