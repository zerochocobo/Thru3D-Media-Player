package org.vrpassthroughplayer.plugin

import java.io.ByteArrayOutputStream
import java.nio.ByteBuffer
import java.nio.ByteOrder
import org.json.JSONObject

/** Seek-bar stills a server prepared in advance: Emby's BIF file and Jellyfin's Trickplay tiles. */
internal object MediaServerPreview {
    const val WIDTH = 320
    const val MAX_FRAMES = 20000
    const val BIF_HEADER = 64
    /** offsets holds one more entry than times: the end of the last frame. */
    class Bif(val times: LongArray, val offsets: LongArray)
    class Tiles(val source: String, val width: Int, val height: Int, val columns: Int, val rows: Int, val count: Int, val interval: Long)
    object None

    private val sets = object : LinkedHashMap<String, Any>(8, 0.75f, true) {
        override fun removeEldestEntry(eldest: MutableMap.MutableEntry<String, Any>?) = size > 4
    }
    private var tileKey = ""
    private var tileBytes: ByteArray? = null
    /** Cuts one still out of a tile sheet; replaced in JVM tests, where Android's decoder is absent. */
    @Volatile var crop: (ByteArray, Int, Int, Int, Int) -> ByteArray = ::cropJpeg

    @Synchronized fun known(key: String): Any? = sets[key]
    @Synchronized fun remember(key: String, value: Any) { sets[key] = value }
    @Synchronized fun tile(key: String): ByteArray? = if (key == tileKey) tileBytes else null
    @Synchronized fun rememberTile(key: String, bytes: ByteArray) { tileKey = key; tileBytes = bytes }
    @Synchronized fun clear() { sets.clear(); tileKey = ""; tileBytes = null }

    fun unavailable(): JSONObject = JSONObject().put("available", false)
    fun frame(index: Int, count: Int, startMs: Long, endMs: Long, jpeg: ByteArray): JSONObject = JSONObject().put("available", true)
        .put("index", index).put("count", count).put("start_ms", startMs).put("end_ms", endMs)
        .put("image", java.util.Base64.getEncoder().encodeToString(jpeg))

    /** Frame count and the milliseconds one timestamp unit stands for; null when this is not a BIF file. */
    fun bifHeader(bytes: ByteArray): Pair<Int, Long>? {
        val magic = byteArrayOf(0x89.toByte(), 0x42, 0x49, 0x46, 0x0d, 0x0a, 0x1a, 0x0a)
        if (bytes.size < BIF_HEADER || !bytes.copyOf(8).contentEquals(magic)) return null
        val buffer = ByteBuffer.wrap(bytes).order(ByteOrder.LITTLE_ENDIAN)
        val count = buffer.getInt(12); val interval = buffer.getInt(16).toLong() and 0xffffffffL
        if (count !in 0..MAX_FRAMES) return null
        return count to (if (interval == 0L) 1000L else interval)
    }

    /** The index that follows the header: count + 1 pairs of timestamp and file offset. */
    fun bifIndex(bytes: ByteArray, count: Int, interval: Long): Bif? {
        if (count <= 0 || bytes.size < (count + 1) * 8) return null
        val buffer = ByteBuffer.wrap(bytes).order(ByteOrder.LITTLE_ENDIAN)
        val times = LongArray(count); val offsets = LongArray(count + 1)
        for (i in 0..count) {
            val time = buffer.getInt(i * 8).toLong() and 0xffffffffL
            offsets[i] = buffer.getInt(i * 8 + 4).toLong() and 0xffffffffL
            if (i < count) times[i] = time * interval
            if (i > 0 && (offsets[i] <= offsets[i - 1] || (i < count && times[i] < times[i - 1]))) return null
        }
        return if (offsets[0] >= BIF_HEADER + (count + 1) * 8L) Bif(times, offsets) else null
    }

    /** The last frame that starts at or before the position. */
    fun bifFrame(bif: Bif, positionMs: Long): Int {
        var low = 0; var high = bif.times.size - 1
        while (low < high) {
            val middle = (low + high + 1) / 2
            if (bif.times[middle] <= positionMs) low = middle else high = middle - 1
        }
        return low
    }

    fun tiles(source: String, info: JSONObject): Tiles? {
        val tiles = Tiles(source, info.optInt("Width"), info.optInt("Height"), info.optInt("TileWidth"), info.optInt("TileHeight"),
            info.optInt("ThumbnailCount"), info.optLong("Interval"))
        return if (tiles.width in 16..1024 && tiles.height in 16..1024 && tiles.columns in 1..32 && tiles.rows in 1..32 &&
            tiles.count in 1..MAX_FRAMES * 10 && tiles.interval in 100..3600000) tiles else null
    }

    private fun cropJpeg(sheet: ByteArray, x: Int, y: Int, width: Int, height: Int): ByteArray {
        @Suppress("DEPRECATION")
        val decoder = android.graphics.BitmapRegionDecoder.newInstance(sheet, 0, sheet.size, false) ?: throw MediaServerFailure("Cover unavailable")
        try {
            mediaRequire(x >= 0 && y >= 0 && x + width <= decoder.width && y + height <= decoder.height, "Cover unavailable")
            val bitmap = decoder.decodeRegion(android.graphics.Rect(x, y, x + width, y + height), null) ?: throw MediaServerFailure("Cover unavailable")
            try { return ByteArrayOutputStream().also { bitmap.compress(android.graphics.Bitmap.CompressFormat.JPEG, 85, it) }.toByteArray() }
            finally { bitmap.recycle() }
        } finally { decoder.recycle() }
    }
}
