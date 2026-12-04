package org.vrpassthroughplayer.plugin

import org.json.JSONObject
import java.io.File
import java.io.RandomAccessFile
import java.util.Locale

/** Seek-bar stills that Emby or Jellyfin saved next to a video ("save thumbnails with media"):
 *  Emby's `<name>-320-10.bif` and Jellyfin's `<name>.trickplay/<width> - <cols>x<rows>/<n>.jpg`.
 *  Any local file can use them, whether or not it is in the library. Nothing is generated here. */
internal object LocalLibraryPreview {
    private const val TRICKPLAY_INTERVAL = 10000L
    private val bifName = Regex("""-(\d{2,4})-(\d{1,3})\.bif$""", RegexOption.IGNORE_CASE)
    private val tileFolder = Regex("""^(\d{2,4}) - (\d{1,2})x(\d{1,2})$""")

    fun preview(video: File, positionMs: Long): JSONObject {
        val position = positionMs.coerceAtLeast(0)
        bif(video)?.let { file -> return bifFrame(file, position) }
        trickplay(video)?.let { (folder, tiles) -> return tileFrame(folder, tiles, position) }
        return MediaServerPreview.unavailable()
    }

    /** The BIF beside the video closest to the preview width. */
    fun bif(video: File): File? {
        val base = LocalLibraryNames.base(video.name)
        val names = video.parentFile?.list().orEmpty()
        return names.filter { it.length > base.length && it.startsWith(base) && it.lowercase(Locale.ROOT).endsWith(".bif") &&
            (it.length == base.length + 4 || bifName.matchEntire(it.substring(base.length)) != null) }
            .minByOrNull { name -> bifName.find(name)?.groupValues?.get(1)?.toIntOrNull()?.let { kotlin.math.abs(it - MediaServerPreview.WIDTH) } ?: 1000 }
            ?.let { File(video.parentFile, it) }?.takeIf { it.isFile }
    }

    fun trickplay(video: File): Pair<File, MediaServerPreview.Tiles>? {
        val root = File(video.parentFile ?: return null, LocalLibraryNames.base(video.name) + ".trickplay")
        if (!root.isDirectory) return null
        val folder = root.listFiles().orEmpty().filter { it.isDirectory && tileFolder.matches(it.name) }
            .minByOrNull { kotlin.math.abs(tileFolder.matchEntire(it.name)!!.groupValues[1].toInt() - MediaServerPreview.WIDTH) } ?: return null
        val key = "local/tiles/${folder.path}/${folder.lastModified()}"
        val known = MediaServerPreview.known(key)
        if (known != null) return (known as? MediaServerPreview.Tiles)?.let { folder to it }
        val tiles = runCatching { tiles(folder) }.getOrNull()
        MediaServerPreview.remember(key, tiles ?: MediaServerPreview.None)
        return tiles?.let { folder to it }
    }

    private fun tiles(folder: File): MediaServerPreview.Tiles? {
        val match = tileFolder.matchEntire(folder.name) ?: return null
        val width = match.groupValues[1].toInt(); val columns = match.groupValues[2].toInt(); val rows = match.groupValues[3].toInt()
        var sheets = 0
        while (sheets < 10000 && File(folder, "$sheets.jpg").isFile) sheets++
        if (sheets == 0) return null
        val first = jpegSize(File(folder, "0.jpg")) ?: return null
        val tileHeight = if (sheets > 1) first.second / rows else {
            // One sheet may hold fewer rows than the layout allows: assume 16:9 stills to count them.
            val guess = width * 9.0 / 16
            first.second / (first.second / guess).let { Math.round(it).toInt() }.coerceIn(1, rows)
        }
        if (tileHeight < 16) return null
        val last = if (sheets > 1) jpegSize(File(folder, "${sheets - 1}.jpg")) ?: return null else first
        val lastRows = ((last.second + tileHeight - 1) / tileHeight).coerceIn(1, rows)
        val count = (sheets - 1) * columns * rows + lastRows * columns
        return MediaServerPreview.tiles("", JSONObject().put("Width", width).put("Height", tileHeight).put("TileWidth", columns)
            .put("TileHeight", rows).put("ThumbnailCount", count).put("Interval", TRICKPLAY_INTERVAL))
    }

    private fun tileFrame(folder: File, tiles: MediaServerPreview.Tiles, position: Long): JSONObject {
        val index = (position / tiles.interval).coerceIn(0, tiles.count - 1L).toInt()
        val perSheet = tiles.columns * tiles.rows; val sheet = index / perSheet; val cell = index % perSheet
        val file = File(folder, "$sheet.jpg")
        val key = "local/${file.path}/${file.lastModified()}"
        val bytes = MediaServerPreview.tile(key) ?: run {
            mediaRequire(file.length() in 1..8L * 1024 * 1024, "Cover unavailable")
            file.readBytes().also { MediaServerPreview.rememberTile(key, it) }
        }
        val size = jpegSize(bytes) ?: return MediaServerPreview.unavailable()
        val x = cell % tiles.columns * tiles.width; val y = cell / tiles.columns * tiles.height
        // The last sheet can end before the layout does.
        if (x + tiles.width > size.first || y + tiles.height > size.second) return MediaServerPreview.unavailable()
        val jpeg = MediaServerPreview.crop(bytes, x, y, tiles.width, tiles.height)
        return MediaServerPreview.frame(index, tiles.count, index * tiles.interval, (index + 1) * tiles.interval, jpeg)
    }

    private fun bifFrame(file: File, position: Long): JSONObject {
        val key = "local/bif/${file.path}/${file.lastModified()}/${file.length()}"
        RandomAccessFile(file, "r").use { input ->
            val bif = (MediaServerPreview.known(key) ?: run {
                val loaded: Any = runCatching {
                    val header = read(input, 0, MediaServerPreview.BIF_HEADER)
                    val (count, interval) = MediaServerPreview.bifHeader(header) ?: return@runCatching null
                    if (count == 0) null else MediaServerPreview.bifIndex(read(input, MediaServerPreview.BIF_HEADER.toLong(), (count + 1) * 8), count, interval)
                }.getOrNull()?.takeIf { it.offsets.last() <= input.length() } ?: MediaServerPreview.None
                MediaServerPreview.remember(key, loaded)
                loaded
            }) as? MediaServerPreview.Bif ?: return MediaServerPreview.unavailable()
            val index = MediaServerPreview.bifFrame(bif, position)
            val size = bif.offsets[index + 1] - bif.offsets[index]
            if (size !in 1..1024 * 1024) return MediaServerPreview.unavailable()
            val jpeg = read(input, bif.offsets[index], size.toInt())
            return MediaServerPreview.frame(index, bif.times.size, bif.times[index], bif.times.getOrElse(index + 1) { bif.times[index] + 86400000L }, jpeg)
        }
    }

    private fun read(input: RandomAccessFile, offset: Long, length: Int): ByteArray {
        mediaRequire(offset >= 0 && offset + length <= input.length(), "Cover unavailable")
        val bytes = ByteArray(length)
        input.seek(offset); input.readFully(bytes)
        return bytes
    }

    private fun jpegSize(file: File): Pair<Int, Int>? = runCatching {
        RandomAccessFile(file, "r").use { input ->
            val bytes = ByteArray(minOf(input.length(), 65536L).toInt())
            input.readFully(bytes)
            jpegSize(bytes)
        }
    }.getOrNull()

    /** Width and height from a JPEG's frame header. */
    fun jpegSize(bytes: ByteArray): Pair<Int, Int>? {
        if (bytes.size < 4 || bytes[0] != 0xFF.toByte() || bytes[1] != 0xD8.toByte()) return null
        var i = 2
        while (i + 9 < bytes.size) {
            if (bytes[i] != 0xFF.toByte()) return null
            val marker = bytes[i + 1].toInt() and 0xff
            if (marker == 0xFF) { i++; continue }
            if (marker == 0xD8 || marker in 0xD0..0xD7 || marker == 0x01) { i += 2; continue }
            val length = ((bytes[i + 2].toInt() and 0xff) shl 8) or (bytes[i + 3].toInt() and 0xff)
            if (marker in 0xC0..0xCF && marker != 0xC4 && marker != 0xC8 && marker != 0xCC) {
                val height = ((bytes[i + 5].toInt() and 0xff) shl 8) or (bytes[i + 6].toInt() and 0xff)
                val width = ((bytes[i + 7].toInt() and 0xff) shl 8) or (bytes[i + 8].toInt() and 0xff)
                return if (width > 0 && height > 0) width to height else null
            }
            if (length < 2) return null
            i += 2 + length
        }
        return null
    }
}
