package org.vrpassthroughplayer.plugin

/** After a failed disc preflight: follows the image's UDF directory to the small files a player
 * must have (index, movie objects, playlists, clip info; VIDEO_TS.IFO on a DVD) and says whether one
 * of them is blank or lies past the end of the image. Blu-ray images keep these files in their last
 * megabytes, so a copy whose end was never written still has a sound volume header and gigabytes of
 * video, and fails only here. Such a file starts with a signature on every real disc; all zeros is
 * never valid. Anything this walk cannot read or does not understand proves nothing.
 * Bounded and best-effort: never throws, and the line names no file or address. */
internal object DiscNavigationCheck {
    data class Result(val line: String, val incomplete: Boolean)

    private const val SECTOR = 2048
    private const val BLOCK = 64 * 1024
    private const val BLOCKS = 32
    private const val DIRECTORY = 1024 * 1024
    private const val PER_FOLDER = 6
    private const val CONTINUATIONS = 4096

    internal class Unreadable(message: String) : Exception(message)
    /** [at] is the absolute byte offset; [bytes] the recorded length. */
    internal class Extent(val at: Long, val bytes: Long)
    internal class Entry(val size: Long, val inline: ByteArray?, val extents: List<Extent>)
    internal class Child(val directory: Boolean, val block: Long, val partition: Int)

    /** The image's directory, read through [read]; shared with DiscStreamRecovery. */
    internal class Volume(val read: (Long, Int) -> DiscVolumeCheck.Read, val expired: () -> Boolean) {
        var total = -1L
        private val blocks = object : LinkedHashMap<Long, ByteArray>(16, .75f, true) {
            override fun removeEldestEntry(eldest: MutableMap.MutableEntry<Long, ByteArray>) = size > BLOCKS
        }
        /** Partition start in bytes by partition reference; null is the metadata partition. */
        private val partitions = ArrayList<Long?>()
        private var metadata: List<Extent> = emptyList()
        var backupAnchor = false
            private set

        /** Only use a reserve volume when its descriptor tag, recorded position,
         * checksum and ECMA-167 CRC all agree. Invalid bytes at the front by
         * themselves aren't evidence of a damaged Blu-ray. */
        private fun recorded(d: ByteArray, location: Long, minimum: Int): Boolean {
            val length = u16(d, 10)
            if (length !in minimum..SECTOR - 16 || u32(d, 12) != location || u16(d, 2) !in 2..3) return false
            var sum = 0
            for (i in 0 until 16) if (i != 4) sum += d[i].toInt()
            if (sum.toByte() != d[4]) return false
            var crc = 0
            for (i in 16 until 16 + length) {
                crc = crc xor ((d[i].toInt() and 255) shl 8)
                repeat(8) { crc = ((crc shl 1) xor (if (crc and 0x8000 != 0) 0x1021 else 0)) and 0xffff }
            }
            return crc == u16(d, 8)
        }

        private fun reserveAnchor(): ByteArray {
            if (total < 512L * SECTOR || total % SECTOR != 0L) throw Unreadable("anchor")
            val last = total / SECTOR - 1
            for (block in longArrayOf(last, last - 256)) {
                val d = bytes(block * SECTOR, SECTOR)
                if (u16(d, 0) != 2 || !recorded(d, block, 16)) continue
                val length = u32(d, 24)
                val start = u32(d, 28)
                if (length !in SECTOR.toLong()..64L * SECTOR || length % SECTOR != 0L ||
                    start < 256 || start * SECTOR + length > total) continue
                backupAnchor = true
                return d
            }
            throw Unreadable("anchor")
        }

        private fun block(index: Long): ByteArray = blocks[index] ?: run {
            if (expired()) throw Unreadable("timeout")
            val part = read(index * BLOCK, BLOCK)
            if (part.total > 0) total = part.total
            if (part.error.isNotEmpty() || part.status !in setOf(0, 200, 206)) throw Unreadable("read")
            part.bytes.also { blocks[index] = it }
        }

        fun bytes(at: Long, count: Int): ByteArray {
            val out = ByteArray(count)
            var done = 0
            while (done < count) {
                val from = block((at + done) / BLOCK)
                val offset = ((at + done) % BLOCK).toInt()
                val n = minOf(count - done, from.size - offset)
                if (n <= 0) throw Unreadable("short")
                from.copyInto(out, done, offset, offset + n); done += n
            }
            return out
        }

        private fun locate(block: Long, partition: Int): Long {
            if (partition !in partitions.indices) throw Unreadable("partition")
            partitions[partition]?.let { return it + block * SECTOR }
            var left = block * SECTOR
            for (extent in metadata) {
                if (left < extent.bytes) return extent.at + left
                left -= extent.bytes
            }
            throw Unreadable("metadata")
        }

        /** [whole] also follows a long allocation table into the blocks that continue it, as stream files need. */
        fun entry(block: Long, partition: Int, whole: Boolean = false): Entry =
            entryAt(locate(block, partition), whole) { at, ref -> locate(at, ref ?: partition) }

        private fun entryAt(at: Long, whole: Boolean = false, locate: (Long, Int?) -> Long): Entry {
            val e = bytes(at, SECTOR)
            val base = when (u16(e, 0)) { 261 -> 176; 266 -> 216; else -> throw Unreadable("entry") }
            val start = base + u32(e, base - 8)
            val length = u32(e, base - 4)
            if (start + length > SECTOR) throw Unreadable("entry")
            val size = u64(e, 56)
            val kind = u16(e, 34) and 7
            if (kind == 3) return Entry(size, e.copyOfRange(start.toInt(), (start + length).toInt()), emptyList())
            val width = when (kind) { 0 -> 8; 1 -> 16; else -> throw Unreadable("allocation") }
            val extents = ArrayList<Extent>()
            var table = e
            var from = start.toInt(); var to = (start + length).toInt()
            var more = 0
            while (true) {
                var next = -1L
                for (d in from..to - width step width) {
                    val bytes = u32(table, d) and 0x3FFFFFFF
                    if (bytes == 0L) break
                    val type = (u32(table, d) ushr 30).toInt()
                    val place = locate(u32(table, d + 4), if (kind == 1) u16(table, d + 8) else null)
                    if (type == 3) { next = place; break }
                    // Recorded extents only.
                    if (type != 0) { if (whole) throw Unreadable("allocation"); break }
                    extents.add(Extent(place, bytes))
                }
                if (next < 0 || !whole) break
                if (++more > CONTINUATIONS) throw Unreadable("allocation")
                table = bytes(next, SECTOR)
                if (u16(table, 0) != 258 || u32(table, 20) > SECTOR - 24) throw Unreadable("allocation")
                from = 24; to = 24 + u32(table, 20).toInt()
            }
            return Entry(size, null, extents)
        }

        private fun metadataBlock(physical: Long, volume: ByteArray, at: Int): Long {
            var index = u32(volume, at + 40)
            if (!backupAnchor) return index
            fun descriptor(): ByteArray {
                if (index == 0xffffffffL || physical + (index + 1) * SECTOR > total) throw Unreadable("metadata")
                return bytes(physical + index * SECTOR, SECTOR)
            }
            var data = descriptor()
            val mirror = data.all { it == 0.toByte() }
            if (mirror) {
                index = u32(volume, at + 44)
                data = descriptor()
            }
            val base = when (u16(data, 0)) { 261 -> 176; 266 -> 216; else -> throw Unreadable("metadata") }
            val end = base + u32(data, base - 8) + u32(data, base - 4)
            val expected = if (mirror) 251 else 250
            if ((data[27].toInt() and 255) != expected || end > SECTOR || !recorded(data, index, end.toInt() - 16))
                throw Unreadable("metadata")
            return index
        }

        /** The root directory. */
        fun mount(): Entry {
            val primary = bytes(256L * SECTOR, SECTOR)
            val anchor = if (primary.all { it == 0.toByte() }) reserveAnchor() else primary
            if (u16(anchor, 0) != 2) throw Unreadable("anchor")
            val descriptor = if (backupAnchor) 24 else 16
            val length = minOf(u32(anchor, descriptor), 64L * SECTOR)
            val sequence = u32(anchor, descriptor + 4) * SECTOR
            val starts = HashMap<Int, Long>()
            var logical: ByteArray? = null
            for (i in 0 until length / SECTOR) {
                val d = bytes(sequence + i * SECTOR, SECTOR)
                when (u16(d, 0)) {
                    5 -> {
                        if (backupAnchor && !recorded(d, sequence / SECTOR + i, 180)) throw Unreadable("partition")
                        starts[u16(d, 22)] = u32(d, 188) * SECTOR
                    }
                    6 -> {
                        if (backupAnchor && !recorded(d, sequence / SECTOR + i, 424)) throw Unreadable("volume")
                        logical = d
                    }
                    8 -> break
                }
            }
            val volume = logical ?: throw Unreadable("volume")
            if (u32(volume, 212) != SECTOR.toLong()) throw Unreadable("block_size")
            val mapsEnd = 440 + u32(volume, 264)
            if (backupAnchor && (mapsEnd > 16 + u16(volume, 10) || u32(volume, 268) !in 1L..4L))
                throw Unreadable("map")
            var at = 440
            repeat(minOf(u32(volume, 268), 4L).toInt()) {
                if (at + 2 > SECTOR) throw Unreadable("map")
                val size = volume[at + 1].toInt() and 255
                if (size < 6 || at + size > SECTOR || backupAnchor && at + size > mapsEnd) throw Unreadable("map")
                if (volume[at].toInt() == 1) partitions.add(starts[u16(volume, at + 4)] ?: throw Unreadable("map"))
                else {
                    if (size < 64 || String(volume, at + 5, 23, Charsets.ISO_8859_1) != "*UDF Metadata Partition") throw Unreadable("map")
                    val physical = starts[u16(volume, at + 38)] ?: throw Unreadable("map")
                    val index = metadataBlock(physical, volume, at)
                    metadata = entryAt(physical + index * SECTOR) { block, _ -> physical + block * SECTOR }.extents
                    partitions.add(null)
                }
                at += size
            }
            val set = bytes(locate(u32(volume, 252), u16(volume, 256)), SECTOR)
            if (u16(set, 0) != 256 || backupAnchor && !recorded(set, u32(volume, 252), 394))
                throw Unreadable("file_set")
            return entry(u32(set, 404), u16(set, 408))
        }

        fun children(directory: Entry): Map<String, Child> {
            if (directory.size !in 0L..DIRECTORY.toLong()) throw Unreadable("directory")
            val d = directory.inline ?: ByteArray(directory.size.toInt()).also { out ->
                var done = 0
                for (extent in directory.extents) {
                    val n = minOf(extent.bytes, (out.size - done).toLong()).toInt()
                    bytes(extent.at, n).copyInto(out, done); done += n
                }
                if (done < out.size) throw Unreadable("directory")
            }
            val found = LinkedHashMap<String, Child>()
            var p = 0
            while (p + 38 <= d.size) {
                if (u16(d, p) != 257) throw Unreadable("directory")
                val flags = d[p + 18].toInt()
                val length = d[p + 19].toInt() and 255
                val name = p + 38 + u16(d, p + 36)
                if (name + length > d.size) throw Unreadable("directory")
                // Not deleted (4), not the parent (8). 8-bit or 16-bit names; disc names are ASCII.
                if (flags and 12 == 0 && length > 1) {
                    val text = String(d, name + 1, length - 1, if (d[name].toInt() == 16) Charsets.UTF_16BE else Charsets.ISO_8859_1)
                    found[text.uppercase()] = Child(flags and 2 != 0, u32(d, p + 24), u16(d, p + 28))
                }
                p = (name + length + 3) and 3.inv()
            }
            return found
        }

        /** "blank", "outside" (past the end of the image), or "" for a file whose start holds something. */
        fun fault(child: Child): String {
            val entry = entry(child.block, child.partition)
            if (entry.size == 0L || entry.inline != null) return ""
            val first = entry.extents.firstOrNull() ?: throw Unreadable("allocation")
            if (total in 1..first.at) return "outside"
            val head = bytes(first.at, minOf(entry.size, first.bytes, SECTOR.toLong()).toInt())
            return if (head.all { it == 0.toByte() }) "blank" else ""
        }
    }

    private fun u16(d: ByteArray, at: Int) = (d[at].toInt() and 255) or ((d[at + 1].toInt() and 255) shl 8)
    private fun u32(d: ByteArray, at: Int) = (u16(d, at).toLong() or (u16(d, at + 2).toLong() shl 16))
    private fun u64(d: ByteArray, at: Int) = u32(d, at) or (u32(d, at + 4) shl 32)

    fun walk(read: (Long, Int) -> DiscVolumeCheck.Read, expired: () -> Boolean = { false }): Result {
        var checked = 0
        return try {
            val volume = Volume(read, expired)
            val root = volume.children(volume.mount())
            fun folder(of: Map<String, Child>, name: String) =
                of[name]?.takeIf { it.directory }?.let { volume.children(volume.entry(it.block, it.partition)) }
            fun look(kind: String, files: List<Child>): Result? {
                for (file in files) {
                    val fault = volume.fault(file); checked++
                    if (fault.isNotEmpty()) return Result("Disc navigation check: $kind=$fault", true)
                }
                return null
            }
            val bluray = folder(root, "BDMV")
            if (volume.backupAnchor && bluray?.get("STREAM")?.directory == true)
                return Result("Disc navigation check: primary_anchor=blank backup=valid", true)
            val dvd = folder(root, "VIDEO_TS")
            fun files(of: Map<String, Child>?, suffix: String) =
                of.orEmpty().filter { !it.value.directory && it.key.endsWith(suffix) }.values.take(PER_FOLDER)
            (bluray?.let {
                look("index", listOfNotNull(it["INDEX.BDMV"])) ?: look("objects", listOfNotNull(it["MOVIEOBJECT.BDMV"]))
                    ?: look("playlist", files(folder(it, "PLAYLIST"), ".MPLS"))
                    ?: look("clipinfo", files(folder(it, "CLIPINF"), ".CLPI"))
            } ?: dvd?.let { look("dvd_index", listOfNotNull(it["VIDEO_TS.IFO"])) })
                ?: Result("Disc navigation check: " + (if (bluray == null && dvd == null) "no disc folder" else "present/$checked"), false)
        } catch (error: Unreadable) {
            Result("Disc navigation check: unknown/${error.message}", false)
        }
    }

    /** [path] is what the preflight read: a file path, fd://N, or a loopback/HTTP URL. */
    fun inspect(path: String, timeoutMs: Int = 4000, budgetMs: Long = 8000): Result = runCatching {
        val end = System.nanoTime() + budgetMs * 1_000_000
        Mp4BoxCheck.reader(path, timeoutMs)?.let { (_, read) -> walk(read) { System.nanoTime() > end } }
            ?: Result("Disc navigation check: unknown/source", false)
    }.getOrElse { Result("Disc navigation check: unknown/${it.javaClass.simpleName}", false) }

    /** The failure to report for a refused preflight. An encrypted disc and an unsupported layout (-38)
     * were read well enough to say so; they keep their own cause and cost no further reads. */
    fun applies(message: String): Boolean = "check=encrypted" !in message && DiscPreflightRetry.code(message) != -38
}
