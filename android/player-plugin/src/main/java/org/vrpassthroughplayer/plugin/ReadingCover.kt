package org.vrpassthroughplayer.plugin

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Color
import android.graphics.pdf.PdfRenderer
import android.util.Base64
import java.io.ByteArrayOutputStream

/** Runs on the open worker while the original document is available. No extra source files. */
internal object ReadingCover {
    private const val EDGE = 384

    fun pdf(renderer: PdfRenderer): String = renderer.openPage(0).use { page ->
        val scale = EDGE.toDouble() / maxOf(page.width, page.height)
        val bitmap = Bitmap.createBitmap(maxOf(1, (page.width * scale).toInt()),
            maxOf(1, (page.height * scale).toInt()), Bitmap.Config.ARGB_8888)
        encode(bitmap) {
            it.eraseColor(Color.WHITE)
            page.render(it, null, null, PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY)
        }
    }

    fun book(book: Book): String? {
        val declared = (book as? EpubBook)?.coverPath
        val path = declared ?: book.chapters.asSequence().flatMap { it.flow.blocks.asSequence() }
            .filterIsInstance<BookBlock.Image>().firstOrNull()?.path ?: return null
        return book.resource(path)?.let(::image)
    }

    fun image(bytes: ByteArray): String? {
        val options = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(bytes, 0, bytes.size, options)
        if (options.outWidth <= 0 || options.outHeight <= 0) return null
        options.inJustDecodeBounds = false
        options.inSampleSize = 1
        while (maxOf(options.outWidth, options.outHeight) / options.inSampleSize > EDGE * 2)
            options.inSampleSize *= 2
        return BitmapFactory.decodeByteArray(bytes, 0, bytes.size, options)?.let { encode(it) {} }
    }

    private fun encode(bitmap: Bitmap, draw: (Bitmap) -> Unit): String = try {
        draw(bitmap)
        val stream = ByteArrayOutputStream()
        check(bitmap.compress(Bitmap.CompressFormat.JPEG, 86, stream))
        Base64.encodeToString(stream.toByteArray(), Base64.NO_WRAP)
    } finally { bitmap.recycle() }
}
