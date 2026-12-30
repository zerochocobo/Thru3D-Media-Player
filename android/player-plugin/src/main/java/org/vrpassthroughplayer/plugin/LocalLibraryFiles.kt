package org.vrpassthroughplayer.plugin

import java.util.Locale

/** Which files besides videos the library lists. Decided from names alone, so the scan and the
 *  change check agree: pictures beside a film that are its artwork are not listed as pictures. */
internal object LocalLibraryFiles {
    val KINDS = setOf("image", "audio", "book", "pdf", "scene")
    private val artwork = setOf("poster", "folder", "cover", "fanart", "backdrop", "background", "banner", "logo", "clearlogo",
        "clearart", "disc", "discart", "landscape", "thumb", "art", "keyart", "season-specials-poster")

    /** A comic volume by its own ending. A plain archive may hold anything. */
    fun comic(name: String) = name.endsWith(".cbz", true) || name.endsWith(".cbr", true)

    fun kind(name: String): String? {
        if (name.startsWith(".") || !MediaKinds.supportedFileName(name)) return null
        // Plain text opens as a book, but readme and licence files would crowd the list.
        if (name.endsWith(".txt", true)) return null
        val kind = MediaKinds.fileNameKind(name)
        // Keep the filename for the archive reader, but shelve dedicated comic volumes as books.
        if (kind == "archive" && comic(name)) return "book"
        return kind.takeIf { it in KINDS }
    }

    fun listed(names: List<String>): List<String> {
        val bases = names.filter { LocalLibraryRecognizer.isVideo(it) || DvdFolderImage.index(it) }.map(::base).toSet()
        // A folder described by an NFO (a film, a series, a season) keeps its pictures as artwork.
        val described = names.any { it.endsWith(".nfo", true) }
        return names.filter { name ->
            val kind = kind(name) ?: return@filter false
            kind != "image" || !(described || artwork(base(name), bases))
        }
    }

    private fun base(name: String) = name.substringBeforeLast('.').lowercase(Locale.ROOT)

    private fun artwork(base: String, videos: Set<String>): Boolean {
        if (base in artwork || base in videos) return true
        if (base.matches(Regex("season\\d+(-poster|-banner|-fanart|-landscape)?|fanart\\d+|backdrop\\d+"))) return true
        val suffix = base.substringAfterLast('-', "")
        return suffix in artwork && base.substringBeforeLast('-') in videos
    }
}
