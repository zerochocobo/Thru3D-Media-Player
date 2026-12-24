"""Reuse the headset's online subtitle search, private store and save-beside-video code on Windows."""
from isolation import ROOT, safe

PLUGIN = "android/player-plugin/src/main/java/org/vrpassthroughplayer/plugin/"
DIRECT = ["SubtitleSearchClient", "DownloadedSubtitleStore", "LocalLibraryNames"]
SHARED = [PLUGIN + n + ".kt" for n in ("LocalFileCopy", "CloudPaths", "DlnaClient")]


def edit(text, old, new):
    if text.count(old) != 1:
        raise ValueError("Review shared subtitle text " + old.strip())
    return text.replace(old, new)


def assemble(part, prefix):
    """SubtitleExport without its Android destinations. LocalFileCopy keeps only the name rules."""
    export = prefix + """import org.json.JSONObject
import java.io.File
import java.io.IOException
import java.nio.file.AccessDeniedException
import java.nio.file.FileAlreadyExistsException
import java.nio.file.Files
import java.nio.file.LinkOption
import java.nio.file.StandardOpenOption
import java.nio.file.attribute.BasicFileAttributes

internal object SubtitleExport {
""" + part("SubtitleExport", "    class Target(", "    /** What the queue left") + \
        part("SubtitleExport", "    class Failure(", "    fun matches(") + \
        part("SubtitleExport", "    /** A [stamp] goes before", "    /** Whole-film subtitles made") + \
        part("SubtitleExport", "    fun srt(cues:", "    /** Gives way only to a regular file") + "}\n"
    # NTFS has no fileKey. Without one a half-written file could not be told from somebody else's.
    export = edit(export, "LinkOption.NOFOLLOW_LINKS).fileKey()", "LinkOption.NOFOLLOW_LINKS).creationTime()")
    export = edit(export, "        e is SmbFileCopy.Unconfirmed -> \"export_check\"\n", "")
    export = edit(export, " || SmbClientPolicy.needsCredentials(e)", "")
    export = edit(export, '                CloudRequestTrail.record("subtitle_export stage=staging_changed")\n', "")
    copy = prefix + "internal object LocalFileCopy {\n" + \
        part("LocalFileCopy", "        fun validFolderName(", "        fun message(") + "}\n"
    paths = prefix + "internal object CloudPaths {\n" + part("CloudPaths", "    fun validName(", "\n}") + "\n}\n"
    names = part("DlnaClient", "    val VIDEO_EXTENSIONS =", "    /** Cover picture")
    return {"SubtitleExport": export, "LocalFileCopy": copy, "CloudPaths": paths,
            "DlnaClient": prefix + "internal object DlnaClient {\n" + names + "}\n"}
