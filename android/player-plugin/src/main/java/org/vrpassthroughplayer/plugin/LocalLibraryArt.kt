package org.vrpassthroughplayer.plugin

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.pdf.PdfRenderer
import android.media.MediaMetadataRetriever
import android.os.ParcelFileDescriptor
import java.io.ByteArrayOutputStream
import java.io.File
import java.util.Locale
import java.util.zip.ZipFile

/** Pictures for songs and books in the local library: a record's cover beside its songs or inside
 *  the file, an EPUB's cover, a PDF's first page. Each returns a JPEG no wider or taller than
 *  [SIZE], or null when the file has none. */
internal object LocalLibraryArt {
    const val SIZE = 512
    private const val LIMIT = 24L * 1024 * 1024
    /** Names a record's cover goes by beside its songs, in the order players look for them. */
    private val COVERS = listOf("cover", "folder", "front", "album", "albumart", "albumartsmall")

    fun song(file: File): ByteArray? = folderCover(file.parentFile)?.let(::fromFile) ?: embedded(file)

    fun book(file: File): ByteArray? = when (file.name.substringAfterLast('.', "").lowercase(Locale.ROOT)) {
        "epub" -> runCatching { epub(file) }.getOrNull()
        "pdf" -> runCatching { pdf(file) }.getOrNull()
        else -> null
    }

    /** Whether a book of this name can have a picture at all, so the others are not tried again and again. */
    fun bookHasArt(name: String) = name.substringAfterLast('.', "").lowercase(Locale.ROOT) in setOf("epub", "pdf")

    private fun folderCover(folder: File?): File? {
        val files = folder?.listFiles()?.filter { it.isFile } ?: return null
        for (name in COVERS) {
            files.firstOrNull { file ->
                file.name.substringBeforeLast('.').equals(name, true) &&
                    file.name.substringAfterLast('.', "").lowercase(Locale.ROOT) in setOf("jpg", "jpeg", "png", "webp")
            }?.let { return it }
        }
        return null
    }

    private fun fromFile(file: File): ByteArray? =
        if (file.length() in 1..LIMIT) runCatching { encode(decode(file.readBytes())) }.getOrNull() else null

    private fun embedded(file: File): ByteArray? {
        val retriever = MediaMetadataRetriever()
        return try {
            retriever.setDataSource(file.path)
            retriever.embeddedPicture?.let { encode(decode(it)) }
        } catch (_: Exception) { null } finally { runCatching { retriever.release() } }
    }

    /** The cover an EPUB names in its package file, or else its first picture called cover. */
    private fun epub(file: File): ByteArray? = ZipFile(file).use { zip ->
        val container = zip.getEntry("META-INF/container.xml")?.let { zip.getInputStream(it).use { input -> Books.bounded(input, 1L shl 20) } }
            ?.toString(Charsets.UTF_8) ?: return null
        val opfPath = Regex("full-path\\s*=\\s*\"([^\"]+)\"").find(container)?.groupValues?.get(1) ?: return null
        val opf = zip.getEntry(opfPath)?.let { zip.getInputStream(it).use { input -> Books.bounded(input, 4L shl 20) } }
            ?.toString(Charsets.UTF_8) ?: return null
        val items = Regex("<(?:\\w+:)?item\\b[^>]*>", RegexOption.IGNORE_CASE).findAll(opf).map { tag ->
            fun attribute(name: String) = Regex("\\b$name\\s*=\\s*[\"']([^\"']*)[\"']", RegexOption.IGNORE_CASE).find(tag.value)?.groupValues?.get(1).orEmpty()
            mapOf("id" to attribute("id"), "href" to attribute("href"), "type" to attribute("media-type"), "properties" to attribute("properties"))
        }.toList()
        val named = Regex("<(?:\\w+:)?meta\\b[^>]*name\\s*=\\s*[\"']cover[\"'][^>]*>", RegexOption.IGNORE_CASE).find(opf)?.value
            ?.let { Regex("content\\s*=\\s*[\"']([^\"']*)[\"']", RegexOption.IGNORE_CASE).find(it)?.groupValues?.get(1) }
        val pictures = items.filter { it.getValue("type").startsWith("image/") }
        val cover = pictures.firstOrNull { "cover-image" in it.getValue("properties").split(' ') }
            ?: pictures.firstOrNull { it.getValue("id") == named }
            ?: pictures.firstOrNull { "cover" in it.getValue("id").lowercase(Locale.ROOT) || "cover" in it.getValue("href").lowercase(Locale.ROOT) }
            ?: return null
        val path = Books.join(opfPath, cover.getValue("href"))
        val entry = zip.getEntry(path) ?: return null
        if (entry.size > LIMIT) return null
        val bytes = zip.getInputStream(entry).use { Books.bounded(it, LIMIT) } ?: return null
        encode(decode(bytes))
    }

    private fun pdf(file: File): ByteArray? = ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY).use { descriptor ->
        PdfRenderer(descriptor).use { renderer ->
            if (renderer.pageCount < 1) return null
            renderer.openPage(0).use { page ->
                val scale = SIZE.toFloat() / maxOf(page.width, page.height)
                val bitmap = Bitmap.createBitmap(maxOf(1, (page.width * scale).toInt()), maxOf(1, (page.height * scale).toInt()), Bitmap.Config.ARGB_8888)
                try {
                    Canvas(bitmap).drawColor(Color.WHITE)
                    page.render(bitmap, null, null, PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY)
                    encode(bitmap, recycle = false)
                } finally { bitmap.recycle() }
            }
        }
    }

    /** A page of a comic, or null when this headset cannot show its format. */
    fun picture(bytes: ByteArray): ByteArray? = runCatching { encode(decode(bytes)) }.getOrNull()

    private fun decode(bytes: ByteArray): Bitmap {
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
        require(bounds.outWidth in 1..32768 && bounds.outHeight in 1..32768 && bounds.outWidth.toLong() * bounds.outHeight <= 100_000_000)
        var sample = 1
        while (maxOf(bounds.outWidth, bounds.outHeight) / sample > SIZE * 2) sample *= 2
        val bitmap = BitmapFactory.decodeByteArray(bytes, 0, bytes.size, BitmapFactory.Options().apply { inSampleSize = sample })
            ?: throw IllegalArgumentException()
        val scale = SIZE.toFloat() / maxOf(bitmap.width, bitmap.height)
        if (scale >= 1f) return bitmap
        val scaled = Bitmap.createScaledBitmap(bitmap, maxOf(1, (bitmap.width * scale).toInt()), maxOf(1, (bitmap.height * scale).toInt()), true)
        if (scaled !== bitmap) bitmap.recycle()
        return scaled
    }

    private fun encode(bitmap: Bitmap, recycle: Boolean = true): ByteArray = try {
        ByteArrayOutputStream().also { bitmap.compress(Bitmap.CompressFormat.JPEG, 85, it) }.toByteArray()
    } finally { if (recycle) bitmap.recycle() }
}
