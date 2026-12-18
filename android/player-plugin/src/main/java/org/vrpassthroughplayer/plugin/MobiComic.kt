package org.vrpassthroughplayer.plugin

import java.io.File
import org.json.JSONObject

internal class CachedMobiInput(private val blocks: PdfReadCache, private val released: () -> Unit) : MobiInput {
    override val size get() = blocks.size
    override fun validate() = blocks.validate()
    override fun read(offset: Long, length: Int): ByteArray {
        require(offset in 0..size && length <= size - offset) { "BOOK_UNAVAILABLE" }
        return ByteArray(length).also { check(blocks.read(offset, it, length) == length) { "BOOK_UNAVAILABLE" } }
    }
    override fun close() {
        try { blocks.close() } finally { released() }
    }
}

/** The markup is the reading order, including repeated panels. Never enumerate raw resource records:
 * they can include fonts, jacket art, thumbnails and unused copies of the same picture. */
internal class MobiComic private constructor(private val book: MobiBook, private val images: List<Page>,
    override val sourceIdentity: JSONObject, private val output: (ByteArray) -> File) : PdfDocuments.Renderer {
    private class Page(val at: String, val path: String)
    override val pages get() = images.size
    override fun position(page: Int) = images[page].at
    override fun cover() = ReadingCover.image(book.image(images.first().path))
    override fun validate() = book.validate()
    override fun render(page: Int, edge: Int) = renderReading(page, edge, null)
    override fun renderReading(page: Int, edge: Int, request: CloudCancellation?): File {
        validate()
        request?.checkActive()
        val bytes = book.image(images[page].path)
        request?.checkActive()
        validate()
        return output(bytes)
    }
    override fun close() = book.close()

    companion object {
        fun open(book: MobiBook, identity: JSONObject, output: (ByteArray) -> File): MobiComic {
            try {
                val images = ArrayList<Page>()
                for ((chapter, part) in book.chapters.withIndex()) {
                    for ((block, content) in part.flow.blocks.withIndex()) {
                        // Dropping even a short caption could change the story. Keep mixed books intact.
                        if (content !is BookBlock.Image) error("MOBI_TEXT")
                        check(images.size < 20000) { "PDF_PAGE_LIMIT" }
                        images += Page("$chapter/$block/0", content.path)
                    }
                }
                check(images.isNotEmpty()) { "MOBI_TEXT" }
                return MobiComic(book, images, identity, output)
            } catch (error: Throwable) { book.close(); throw error }
        }
    }
}
