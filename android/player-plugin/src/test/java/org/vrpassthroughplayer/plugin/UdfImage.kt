package org.vrpassthroughplayer.plugin

/** Builds the small disc images the navigation and recovery tests read. */
internal object UdfImage {
    const val SECTOR = 2048
    const val START = 288 // partition start
    const val TAIL = 400  // first partition block of the file data, as on a Blu-ray: after everything else
    const val CLIPS = 600

    private fun put16(d: ByteArray, at: Int, v: Int) { d[at] = v.toByte(); d[at + 1] = (v shr 8).toByte() }
    private fun put32(d: ByteArray, at: Int, v: Int) { put16(d, at, v); put16(d, at + 2, v ushr 16) }

    /** A blank beginning with valid reserve descriptors and a metadata mirror.
     * The primary metadata file is unavailable but its directory data survives. */
    fun reserve(image: ByteArray, wrongLocation: Boolean = false, shortMap: Boolean = false): ByteArray {
        val d = image.copyOf(image.size + 300 * SECTOR)
        val last = d.size / SECTOR - 1
        val sequence = last - 255
        val mirror = (START + 200) * SECTOR
        fun tag(at: Int, location: Int, length: Int = 496) {
            put16(d, at + 2, 3); put16(d, at + 10, length); put32(d, at + 12, location)
            var crc = 0
            for (i in at + 16 until at + 16 + length) {
                for (bit in 7 downTo 0) {
                    val feedback = ((crc ushr 15) xor (d[i].toInt() ushr bit)) and 1
                    crc = (crc shl 1) and 0xffff
                    if (feedback != 0) crc = crc xor 0x1021
                }
            }
            put16(d, at + 8, crc)
            d[at + 4] = 0
            d[at + 4] = (at until at + 16).sumOf { d[it].toInt() }.toByte()
        }
        for (block in listOf(last, last - 256)) {
            val at = block * SECTOR
            put16(d, at, 2); put32(d, at + 24, 16 * SECTOR); put32(d, at + 28, sequence)
            tag(at, block + if (wrongLocation) 1 else 0)
        }
        image.copyInto(d, sequence * SECTOR, 32 * SECTOR, 35 * SECTOR)
        tag(sequence * SECTOR, sequence)
        val volume = (sequence + 1) * SECTOR
        put32(d, volume + 446 + 44, 200)
        tag(volume, sequence + 1, if (shortMap) 424 else 494)
        tag((sequence + 2) * SECTOR, sequence + 2)
        image.copyInto(d, mirror, START * SECTOR, (START + 1) * SECTOR)
        d[mirror + 27] = 251.toByte()
        tag(mirror, 200, 208)
        tag((START + 32) * SECTOR, 0)
        d.fill(0, 0, (START + 1) * SECTOR)
        return d
    }

    /** UDF 2.50 with a metadata partition: extended file entries, long descriptors, file data at the end.
     * [clips] are placed files: runs of whole sectors at their partition blocks (from CLIPS on), listed by
     * descriptors of which an entry holds two and continues the rest in a further block. */
    fun of(files: Map<String, ByteArray>, clips: Map<String, List<Pair<Int, ByteArray>>> = emptyMap()): ByteArray {
        val last = clips.values.flatten().maxOfOrNull { (block, data) -> block + data.size / SECTOR } ?: 0
        val d = ByteArray((START + maxOf(TAIL + files.size + 4, last)) * SECTOR)
        fun at(block: Int) = (START + block) * SECTOR
        fun meta(block: Int) = at(32 + block)
        fun entry(at: Int, size: Int, block: Int, partition: Int?) {
            put16(d, at, 266); put16(d, at + 34, if (partition == null) 0 else 1); put32(d, at + 56, size)
            put32(d, at + 212, if (partition == null) 8 else 16)
            put32(d, at + 216, size); put32(d, at + 220, block)
            if (partition != null) put16(d, at + 224, partition)
        }
        put16(d, 256 * SECTOR, 2); put32(d, 256 * SECTOR + 16, 16 * SECTOR); put32(d, 256 * SECTOR + 20, 32)
        put16(d, 32 * SECTOR, 5); put16(d, 32 * SECTOR + 22, 0); put32(d, 32 * SECTOR + 188, START)
        val volume = 33 * SECTOR
        put16(d, volume, 6); put32(d, volume + 212, SECTOR); put32(d, volume + 248, SECTOR); put16(d, volume + 256, 1)
        put32(d, volume + 264, 70); put32(d, volume + 268, 2)
        d[volume + 440] = 1; d[volume + 441] = 6; put16(d, volume + 442, 1)
        d[volume + 446] = 2; d[volume + 447] = 64; "*UDF Metadata Partition".toByteArray().copyInto(d, volume + 451)
        put16(d, 34 * SECTOR, 8)
        entry(at(0), 160 * SECTOR, 32, null)
        put16(d, meta(0), 256); put32(d, meta(0) + 404, 1); put16(d, meta(0) + 408, 1)
        var next = 1; var data = TAIL
        fun folder(prefix: String): Int {
            val own = next; next += 2
            var p = meta(own + 1)
            fun name(text: String, flags: Int, child: Int) {
                put16(d, p, 257); d[p + 18] = flags.toByte(); d[p + 19] = if (text.isEmpty()) 0 else (text.length + 1).toByte()
                put32(d, p + 24, child); put16(d, p + 28, 1)
                if (text.isNotEmpty()) { d[p + 38] = 8; text.toByteArray().copyInto(d, p + 39) }
                p += (38 + (if (text.isEmpty()) 0 else text.length + 1) + 3) / 4 * 4
            }
            name("", 10, own)
            val inside = (files.keys + clips.keys).filter { it.startsWith(prefix) }.map { it.removePrefix(prefix) }
            for (folder in inside.filter { '/' in it }.map { it.substringBefore('/') }.distinct()) name(folder, 2, folder("$prefix$folder/"))
            for (file in inside.filter { '/' !in it }) {
                val runs = clips[prefix + file]
                name(file, 0, next)
                if (runs == null) {
                    val content = files.getValue(prefix + file)
                    entry(meta(next++), content.size, data, 0); content.copyInto(d, at(data++))
                    continue
                }
                var from = meta(next++)
                put16(d, from, 266); put16(d, from + 34, 1); put32(d, from + 56, runs.sumOf { it.second.size })
                var length = from + 212; from += 216
                runs.forEachIndexed { i, (block, content) ->
                    if (i % 2 == 0 && i > 0) {
                        // Continued in the next metadata block by a type 3 descriptor.
                        put32(d, from, (3 shl 30) or SECTOR); put32(d, from + 4, next); put16(d, from + 8, 1); put32(d, length, 48)
                        from = meta(next++); put16(d, from, 258); length = from + 20; from += 24
                    }
                    put32(d, from, content.size); put32(d, from + 4, block); from += 16
                    put32(d, length, 16 * (i % 2 + 1)); content.copyInto(d, at(block))
                }
            }
            entry(meta(own), p - meta(own + 1), own + 1, null)
            return own
        }
        folder("")
        return d
    }
}
