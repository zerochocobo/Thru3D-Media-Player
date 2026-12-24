"""The headset's local-library recogniser, NFO reader and page builder, for the PC's media-server view."""
import re

NAMES = ["LocalLibraryModel", "LocalLibraryNfo", "LocalLibraryRecognizer", "LocalLibraryFiles", "LocalLibraryScanner",
    "LocalLibraryIndex", "LocalLibraryFacts", "LocalLibraryPreview", "LocalLibraryArt", "DvdFolderImage", "InsvPreflight"]


def edit(text, old, new, count=1):
    if text.count(old) != count:
        raise ValueError("Review shared library text " + old.strip())
    return text.replace(old, new)


def assemble(part, prefix):
    out = {name: part(name, prefix, None) for name in NAMES if name not in ("LocalLibraryArt", "InsvPreflight")}
    # What the PC's own lists call each extension (files.gd media_kind) decides here too.
    out["LocalLibraryFiles"] = edit(out["LocalLibraryFiles"], "MediaKinds.", "LibraryKinds.", 2)
    out["LocalLibraryRecognizer"] = edit(edit(out["LocalLibraryRecognizer"], "MediaKinds.", "LibraryKinds."),
        "DlnaClient.isVideoName(name)", "LibraryKinds.supportedFileName(name)")
    # "D:" alone names that drive's current directory. The player's own folders are never media.
    scanner = re.sub(r"\bFile\((?!\))", "libraryFile(", out["LocalLibraryScanner"])
    out["LocalLibraryScanner"] = edit(scanner, "        if (skipped(name)) return true\n",
        "        if (skipped(name) || LibraryKinds.excluded(path)) return true\n")
    # The same address files.gd gives a file, so progress and settings are the same from either view.
    index = out["LocalLibraryIndex"]
    start, end = index.index("        fun fileUri(path: String): String {"), index.index("    private val entryById")
    out["LocalLibraryIndex"] = index[:start] + '''        fun fileUri(path: String): String {
            val out = StringBuilder("file://")
            for (byte in path.toByteArray(Charsets.UTF_8)) {
                val c = byte.toInt() and 0xff
                val ch = c.toChar()
                if (c < 0x80 && (ch.isLetterOrDigit() || ch in "_-.~")) out.append(ch)
                else out.append('%').append("0123456789ABCDEF"[c shr 4]).append("0123456789ABCDEF"[c and 15])
            }
            return out.toString()
        }
    }

''' + index[end:]
    # The name rules only: opening such a film is the player's.
    names = part("InsvPreflight", "    private val original = Regex(", "    /** The preview of [name] among the files")
    out["InsvPreflight"] = prefix + "internal object InsvPreflight {\n" + \
        edit(names, "keepPreviews: Boolean = firstGeneration", "keepPreviews: Boolean = false") + "}\n"
    art = part("LocalLibraryArt", "    /** The cover an EPUB names", "    private fun pdf(")
    out["LocalLibraryArt"] = prefix + "import java.io.File\nimport java.util.Locale\nimport java.util.zip.ZipFile\n\ninternal object LocalLibraryArt {\n" + \
        part("LocalLibraryArt", "    private const val LIMIT", "    fun song(") + \
        edit(part("LocalLibraryArt", "    private fun folderCover(", "    private fun fromFile("), "private fun", "fun") + \
        edit(edit(art, "private fun", "fun"), "encode(decode(bytes))", "bytes") + "}\n"
    return out
