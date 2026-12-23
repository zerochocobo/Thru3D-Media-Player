package org.vrpassthroughplayer.plugin

import java.nio.ByteBuffer

/**
 * A finished fMP4 playlist as one fragmented MP4 with an index. FFmpeg 6.1 keeps the old fragment's
 * sample list when it seeks inside such a playlist and never finds a picture again; its MP4 reader
 * seeks correctly. Every segment gets a fixed slot, the rest of which is a `free` box nobody reads,
 * so the index can be written before any size is known. Segments are still fetched one at a time.
 */
internal object WindowsFragments {
    private const val SLOT = 256L * 1024 * 1024
    private class Part(val source: StreamSource, val offset: Long, val length: Long) {
        fun bytes(): ByteArray = source.open().use { reader ->
            val size = if (length >= 0) length else source.size - offset
            require(offset >= 0 && size in 1..SLOT - 8)
            val data = ByteArray(size.toInt())
            val buffer = ByteArray(minOf(data.size, 1 shl 20))
            var at = 0
            while (at < data.size) {
                val n = reader.read(offset + at, buffer, minOf(buffer.size, data.size - at))
                require(n > 0) { "Incomplete media resource" }
                buffer.copyInto(data, at, 0, n); at += n
            }
            data
        }
    }
    private class Box(val type: String, val at: Int, val body: Int, val end: Int)

    private fun boxes(data: ByteArray, from: Int, to: Int): List<Box> {
        val list = ArrayList<Box>()
        val view = ByteBuffer.wrap(data)
        var at = from
        while (at + 8 <= to) {
            var size = view.getInt(at).toLong() and 0xffffffffL
            var body = at + 8
            if (size == 1L && at + 16 <= to) { size = view.getLong(at + 8); body = at + 16 }
            if (size == 0L) size = (to - at).toLong()
            require(size >= body - at && at + size <= to) { "Broken media box" }
            list.add(Box(String(data, at + 4, 4, Charsets.ISO_8859_1), at, body, (at + size).toInt()))
            at += size.toInt()
        }
        return list
    }
    private fun find(data: ByteArray, parent: Box, type: String) = boxes(data, parent.body, parent.end).firstOrNull { it.type == type }

    /** Track number and clock of the picture, or of the only track. */
    private fun clock(init: ByteArray): Pair<Int, Int> {
        val view = ByteBuffer.wrap(init)
        val moov = boxes(init, 0, init.size).single { it.type == "moov" }
        require(find(init, moov, "mvex") != null)
        val tracks = boxes(init, moov.body, moov.end).filter { it.type == "trak" }.map { track ->
            val head = find(init, track, "tkhd")!!
            val media = find(init, track, "mdia")!!
            val time = find(init, media, "mdhd")!!
            Triple(String(init, find(init, media, "hdlr")!!.body + 8, 4, Charsets.ISO_8859_1),
                view.getInt(head.body + if (init[head.body].toInt() == 1) 20 else 12),
                view.getInt(time.body + if (init[time.body].toInt() == 1) 20 else 12))
        }
        val chosen = tracks.firstOrNull { it.first == "vide" } ?: tracks.single()
        require(chosen.third > 0)
        return chosen.second to chosen.third
    }

    private fun begins(segment: ByteArray, track: Int): Long {
        val view = ByteBuffer.wrap(segment)
        val moof = boxes(segment, 0, segment.size).first { it.type == "moof" }
        for (part in boxes(segment, moof.body, moof.end).filter { it.type == "traf" }) {
            if (view.getInt(find(segment, part, "tfhd")!!.body + 4) != track) continue
            val time = find(segment, part, "tfdt")!!
            return if (segment[time.body].toInt() == 1) view.getLong(time.body + 4) else view.getInt(time.body + 4).toLong() and 0xffffffffL
        }
        error("Missing fragment time")
    }

    private fun index(track: Int, clock: Int, first: Long, seconds: List<Double>): ByteArray {
        val size = 40 + 12 * seconds.size
        val out = ByteBuffer.allocate(size)
        out.putInt(size).put("sidx".toByteArray()).putInt(1 shl 24).putInt(track).putInt(clock).putLong(first).putLong(0)
            .putShort(0).putShort(seconds.size.toShort())
        var sum = 0.0
        var before = 0L
        for (length in seconds) {
            sum += length
            val now = Math.round(sum * clock)
            out.putInt(SLOT.toInt()).putInt(Math.toIntExact(now - before)).putInt(1 shl 31 or (1 shl 28))
            before = now
        }
        return out.array()
    }

    /** Null keeps the playlist: transport streams, encrypted parts, splices and anything unusual. */
    fun join(server: LocalStreamServer, playlist: String): StreamSource? = try { read(server, playlist) } catch (_: Exception) { null }

    private fun read(server: LocalStreamServer, playlist: String): StreamSource? {
        val lines = playlist.lines()
        if (lines.none { it.startsWith("#EXT-X-MAP:") } || lines.none { it == "#EXT-X-ENDLIST" } ||
            lines.any { it.startsWith("#EXT-X-DISCONTINUITY") && !it.startsWith("#EXT-X-DISCONTINUITY-SEQUENCE") ||
                it.startsWith("#EXT-X-STREAM-INF") || it.startsWith("#EXT-MGTV-X-MAP") ||
                it.startsWith("#EXT-X-KEY:") && !it.contains("METHOD=NONE") }) return null
        val used = HashMap<String, Long>()
        fun part(url: String, range: String?): Part {
            val source = server.source(url) ?: error("Unknown resource")
            if (range == null) return Part(source, 0, -1)
            val length = range.substringBefore('@').toLong()
            val offset = if ('@' in range) range.substringAfter('@').toLong() else used[url] ?: error("Missing range")
            used[url] = offset + length
            return Part(source, offset, length)
        }
        var map: String? = null
        var seconds = -1.0
        var range: String? = null
        val lengths = ArrayList<Double>()
        val parts = ArrayList<Part>()
        for (line in lines) when {
            line.startsWith("#EXT-X-MAP:") -> { if (map != null && map != line) return null; map = line }
            line.startsWith("#EXTINF:") -> seconds = line.substringAfter(':').substringBefore(',').trim().toDouble()
            line.startsWith("#EXT-X-BYTERANGE:") -> range = line.substringAfter(':').trim()
            line.isEmpty() || line.startsWith('#') -> {}
            else -> {
                require(map != null && seconds.isFinite() && seconds >= 0 && seconds < 3600 && parts.size < 65535)
                parts.add(part(line, range)); lengths.add(seconds)
                seconds = -1.0; range = null
            }
        }
        if (parts.isEmpty()) return null
        val from = map!!
        val init = part(Regex("URI=\"([^\"]+)\"").find(from)!!.groupValues[1],
            Regex("BYTERANGE=\"([^\"]+)\"").find(from)?.groupValues?.get(1)).bytes()
        val (track, clock) = clock(init)
        // The player asks for this one next; it stays in the shared cache.
        val head = init + index(track, clock, begins(parts[0].bytes(), track), lengths)
        return object : StreamSource {
            override val size = head.size + parts.size * SLOT
            override fun open() = object : StreamSource.Reader {
                private var number = -1
                private var data = ByteArray(0)
                override fun read(offset: Long, buffer: ByteArray, length: Int): Int {
                    if (offset >= size) return -1
                    require(offset >= 0)
                    if (offset < head.size) {
                        val n = minOf(length, head.size - offset.toInt())
                        head.copyInto(buffer, 0, offset.toInt(), offset.toInt() + n)
                        return n
                    }
                    val slot = ((offset - head.size) / SLOT).toInt()
                    val at = offset - head.size - slot * SLOT
                    if (slot != number) { data = slot(parts[slot].bytes()); number = slot }
                    if (at < data.size) {
                        val n = minOf(length.toLong(), data.size - at).toInt()
                        data.copyInto(buffer, 0, at.toInt(), at.toInt() + n)
                        return n
                    }
                    val n = minOf(length.toLong(), SLOT - at).toInt()
                    buffer.fill(0, 0, n)
                    return n
                }
                override fun close() {}
            }
        }
    }

    /** The segment and the header of the box that fills its slot. A segment's own index has other offsets. */
    private fun slot(segment: ByteArray): ByteArray {
        for (box in boxes(segment, 0, segment.size)) if (box.type == "sidx" || box.type == "mfra")
            "free".toByteArray().copyInto(segment, box.at + 4)
        return segment + ByteBuffer.allocate(8).putInt((SLOT - segment.size).toInt()).put("free".toByteArray()).array()
    }
}
