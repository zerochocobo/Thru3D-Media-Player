package org.vrpassthroughplayer.plugin

import java.io.IOException

/** A loose BDMV folder laid out as a read-only Blu-ray image, so the existing ISO reader,
 * preflight, titles and HDMV menu serve it unchanged. Only what playback reads is included:
 * index and movie objects, playlists, clip info, streams and menu sounds/fonts. BD-J, metadata
 * and certificates stay out, which keeps a cloud folder to a handful of listings; so does BACKUP,
 * the disc's own copy of everything but the streams, unless one of those is missing.
 * The UDF header is the minimal subset libudfread follows; large clips carry several extents.
 * A 3D clip pair is laid out as on the disc: dependent and base view extents alternate, as the
 * clip info's extent start points split them, and an SSIF file spans both, which is what the
 * MVC reader follows. Extraction tools keep one side of that shared data: some leave out
 * STREAM/SSIF, 7-Zip 26 leaves the two view clips empty instead. The views are read from their
 * clips when they are whole, otherwise from the SSIF, which is listed only then. */
internal object BlurayFolderImage {
    const val SECTOR = 2048
    const val FOLDER = "BDMV"
    private const val PARTITION = 257
    private const val EXTENT = 0x3FFFF800L // Largest sector-aligned short allocation descriptor.
    private const val ENTRY_SLOTS = (SECTOR - 176) / 8 // Short descriptors in a file entry...
    private const val MORE_SLOTS = (SECTOR - 24) / 8 // ...and in each allocation extent that continues it.
    private const val PACKET = 192

    /** One listing row: [name] as the origin spells it. */
    class Item(val name: String, val size: Long, val folder: Boolean)
    private val EXPECTED = listOf("index.bdmv", "MovieObject.bdmv", "PLAYLIST", "CLIPINF", "STREAM", "BACKUP", "AUXDATA", "BDJO", "JAR", "META", "BDMV")
    /** What [root] holds, in fixed words: a refusal that names only the missing file leaves open whether the
     * folder was empty, cut short or something else altogether. Other names are only counted. */
    private fun found(root: List<Item>): String {
        val known = EXPECTED.mapNotNull { name -> root.firstOrNull { it.name.equals(name, true) }?.let { if (!it.folder && it.size <= 0) "$name(empty)" else name } }
        val other = root.filter { row -> EXPECTED.none { it.equals(row.name, true) } }
        return "found ${known.joinToString(",").ifEmpty { "none" }} other_files=${other.count { !it.folder }} other_folders=${other.count { it.folder }}"
    }
    /** The origin's view of a BDMV folder; paths are relative to it, using the origin's spelling. */
    interface Folder {
        /** Rows of [path] ("" is BDMV itself), or null when it does not exist. */
        fun list(path: String): List<Item>?
        fun open(path: String): StreamSource
    }
    /** A folder on a file system: local storage, or a host check. */
    class Files(private val root: java.io.File, private val source: (java.io.File) -> StreamSource) : Folder {
        override fun list(path: String): List<Item>? {
            val directory = if (path.isEmpty()) root else java.io.File(root, path)
            if (!directory.isDirectory) return null
            val children = directory.listFiles() ?: throw java.nio.file.AccessDeniedException("disc folder")
            return children.map { Item(it.name, if (it.isFile) it.length() else 0, it.isDirectory) }
        }
        override fun open(path: String) = source(java.io.File(root, path))
    }
    class Incomplete(reason: String) : IOException("Blu-ray folder incomplete: $reason")
    /** A disc file: [path] canonical inside the image, [origin] the folder's own spelling. */
    class Entry(val path: String, val origin: String, val size: Long)

    /** Whether [uri]'s last segment names a BDMV folder (decoded, any case). */
    fun named(name: String) = name.equals(FOLDER, true)

    private val SUBFOLDERS = linkedMapOf(
        "PLAYLIST" to Regex("(\\d{5})\\.MPLS"), "CLIPINF" to Regex("(\\d{5})\\.CLPI"),
        "STREAM" to Regex("(\\d{5})\\.M2TS"), "AUXDATA" to Regex("SOUND\\.BDMV|\\d{5}\\.OTF"))
    private fun canonical(folder: String, name: String): String? {
        val upper = name.uppercase()
        if (folder.isEmpty()) return when (upper) { "INDEX.BDMV" -> "index.bdmv"; "MOVIEOBJECT.BDMV" -> "MovieObject.bdmv"; else -> null }
        val match = SUBFOLDERS.getValue(folder).matchEntire(upper) ?: return null
        return if (folder == "AUXDATA") (if (upper == "SOUND.BDMV") "sound.bdmv" else upper.lowercase()) else
            match.groupValues[1] + "." + upper.substringAfter('.').lowercase()
    }

    /** [entries] in disc order; [ssif] is STREAM/SSIF in the folder's spelling, listed only when needed. */
    class Selection(val entries: List<Entry>, val ssif: String?, val copies: List<String> = emptyList())

    /** Disc files of [folder], canonical path to entry, in disc order. */
    fun select(folder: Folder): Selection {
        val root = folder.list("") ?: throw Incomplete(FOLDER)
        fun fail(reason: String): Nothing = throw Incomplete("$reason (${found(root)})")
        val result = ArrayList<Entry>()
        var ssif: String? = null
        fun take(directory: String, origin: String, rows: List<Item>) {
            val seen = HashSet<String>()
            for (row in rows.sortedBy { it.name }) {
                if (row.folder || row.size <= 0) continue
                val name = canonical(directory, row.name) ?: continue
                if (!seen.add(name)) fail("duplicate $directory/$name")
                result.add(Entry(if (directory.isEmpty()) name else "$directory/$name",
                    if (origin.isEmpty()) row.name else "$origin/${row.name}", row.size))
            }
        }
        take("", "", root)
        val copies = ArrayList<String>()
        val backup = root.singleOrNull { it.folder && it.name.equals("BACKUP", true) }?.name
        val spare by lazy { backup?.let { folder.list(it) }.orEmpty() }
        if (listOf("index.bdmv", "MovieObject.bdmv").any { name -> result.none { it.path == name } }) {
            val before = result.size
            // Movie objects alone are not worth failing for: without them the titles still play, only the menu does not.
            val rows = if (result.any { it.path == "index.bdmv" }) runCatching { spare }.getOrDefault(emptyList()) else spare
            take("", backup.orEmpty(), rows.filter { row -> val name = canonical("", row.name); name != null && result.none { it.path == name } })
            result.drop(before).mapTo(copies) { it.path }
        }
        if (result.none { it.path == "index.bdmv" }) fail("index.bdmv")
        for (name in SUBFOLDERS.keys) {
            val matches = root.filter { it.folder && it.name.equals(name, true) }
            if (matches.size > 1) fail("duplicate $name")
            val origin = matches.singleOrNull()?.name ?: spare.takeIf { name == "PLAYLIST" || name == "CLIPINF" }
                ?.singleOrNull { it.folder && it.name.equals(name, true) }?.let { copies.add(name); "$backup/${it.name}" }
            val rows = origin?.let { folder.list(it) }
            if (rows == null) { if (name == "AUXDATA") continue; fail(name) }
            take(name, origin, rows)
            if (name == "STREAM") ssif = rows.filter { it.folder && it.name.equals("SSIF", true) }.singleOrNull()?.let { "$origin/${it.name}" }
        }
        val order = listOf("", "PLAYLIST", "CLIPINF", "AUXDATA", "STREAM")
        return Selection(result.sortedWith(compareBy({ order.indexOf(it.path.substringBeforeLast('/', "")) }, { it.path })), ssif, copies)
    }

    /** Small files are read whole before playback; each clip is checked against its clip info. */
    fun small(entry: Entry) = !entry.path.startsWith("STREAM/")

    private fun u32(data: ByteArray, at: Int) = ((data[at].toLong() and 255) shl 24) or ((data[at + 1].toLong() and 255) shl 16) or
        ((data[at + 2].toLong() and 255) shl 8) or (data[at + 3].toLong() and 255)

    /** Checks headers and clip lengths; [content] holds every [small] file. */
    fun verify(entries: List<Entry>, content: Map<String, ByteArray>) {
        fun fail(reason: String): Nothing = throw Incomplete(reason)
        fun magic(path: String, id: String) {
            val data = content[path] ?: fail(path)
            if (data.size < 8 || String(data, 0, 4, Charsets.ISO_8859_1) != id) fail(path)
        }
        magic("index.bdmv", "INDX")
        if (entries.any { it.path == "MovieObject.bdmv" }) magic("MovieObject.bdmv", "MOBJ")
        val playlists = entries.filter { it.path.startsWith("PLAYLIST/") }
        if (playlists.isEmpty()) fail("PLAYLIST")
        playlists.forEach { magic(it.path, "MPLS") }
        val streams = entries.filter { it.path.startsWith("STREAM/") }.associate { it.path.substring(7, 12) to it.size }
        var largest: Pair<String, Long>? = null
        for (clip in entries.filter { it.path.startsWith("CLIPINF/") }) {
            magic(clip.path, "HDMV")
            val data = content.getValue(clip.path)
            val number = clip.path.substring(8, 13)
            // ClipInfo() follows the fixed 40-byte header; its source packet count sits 16 bytes in.
            val packets = if (data.size >= 60) u32(data, 56) else 0L
            if (largest == null || packets > largest.second) largest = number to packets
            val size = streams[number] ?: continue
            if (size % PACKET != 0L || size < packets * PACKET) fail("STREAM/$number.m2ts")
        }
        val main = largest ?: fail("CLIPINF")
        if (main.first !in streams) fail("STREAM/${main.first}.m2ts")
    }

    /** A 3D clip pair: [base] and [dependent] are clip numbers; [baseStarts] and [dependentStarts]
     * are each view's extent starts in bytes, one per interleaved run, the dependent's first.
     * The views are read from their own clips, or from [ssif] when only that was extracted. */
    class Stereo(val base: String, val dependent: String, val baseStarts: LongArray, val dependentStarts: LongArray,
                 val baseSize: Long, val dependentSize: Long, val ssif: Entry?) {
        val basePath get() = "STREAM/$base.m2ts"
        val dependentPath get() = "STREAM/$dependent.m2ts"
        val ssifPath get() = "STREAM/SSIF/$base.ssif"
        /** View clip entries for [verify] when they come from the SSIF. */
        fun views() = ssif?.let { listOf(Entry(basePath, it.origin, baseSize), Entry(dependentPath, it.origin, dependentSize)) } ?: emptyList()
    }

    private fun u16(data: ByteArray, at: Int) = ((data[at].toInt() and 255) shl 8) or (data[at + 1].toInt() and 255)
    private fun clip(data: ByteArray, at: Int) = String(data, at, 5, Charsets.ISO_8859_1).takeIf { it.all(Char::isDigit) }

    /** Base clip to dependent clip, from every playlist's stereoscopic sub-paths (extension 2/2,
     * sub-path type 8, each sub-item synchronised to the main play item it pairs). */
    private fun playlistPairs(playlist: ByteArray): List<Pair<String, String>> {
        val result = ArrayList<Pair<String, String>>()
        val list = u32(playlist, 8).toInt(); val extension = u32(playlist, 16).toInt()
        if (extension == 0) return result
        val main = ArrayList<List<String?>>()
        var at = list + 10
        repeat(u16(playlist, list + 6)) {
            val clips = arrayListOf(clip(playlist, at + 2))
            if (playlist[at + 12].toInt() and 0x10 != 0) {
                var angle = at + 36
                repeat((playlist[at + 34].toInt() and 255) - 1) { clips.add(clip(playlist, angle)); angle += 10 }
            }
            main.add(clips); at += 2 + u16(playlist, at)
        }
        repeat(playlist[extension + 11].toInt() and 255) { i ->
            val entry = extension + 12 + 12 * i
            if (u16(playlist, entry) != 2 || u16(playlist, entry + 2) != 2) return@repeat
            var path = extension + u32(playlist, entry + 4).toInt() + 6
            repeat(u16(playlist, path - 2)) {
                val stereo = playlist[path + 5].toInt() == 8
                var item = path + 10
                repeat(playlist[path + 9].toInt() and 255) {
                    val clips = arrayListOf(clip(playlist, item + 2))
                    if (playlist[item + 14].toInt() and 0x10 != 0) {
                        var more = item + 34
                        repeat((playlist[item + 32].toInt() and 255) - 1) { clips.add(clip(playlist, more)); more += 10 }
                    }
                    val bases = main.getOrNull(u16(playlist, item + 24))
                    if (stereo && bases != null) clips.forEachIndexed { k, dependent ->
                        val base = bases.getOrNull(k)
                        if (base != null && dependent != null) result.add(base to dependent)
                    }
                    item += 2 + u16(playlist, item)
                }
                path += 4 + u32(playlist, path).toInt()
            }
        }
        return result
    }

    /** Extent starts in bytes (clip info extension 2/4) and the clip's length, or null when unusable. */
    private fun extentStarts(info: ByteArray): Pair<LongArray, Long>? {
        val extension = u32(info, 24).toInt()
        val size = u32(info, 56) * PACKET
        if (extension == 0 || size == 0L) return null
        repeat(info[extension + 11].toInt() and 255) { i ->
            val entry = extension + 12 + 12 * i
            if (u16(info, entry) != 2 || u16(info, entry + 2) != 4) return@repeat
            val block = extension + u32(info, entry + 4).toInt()
            val count = u16(info, block + 6)
            val starts = LongArray(count) { u32(info, block + 8 + 4 * it) * PACKET }
            if (count == 0 || starts[0] != 0L || (1 until count).any { starts[it] <= starts[it - 1] } || starts.last() >= size) return null
            return starts to size
        }
        return null
    }

    /** The 3D pairs a folder can be laid out with. A pair whose playlists disagree, whose clip
     * info has no matching extent points, whose runs do not fall on sectors, or whose views are
     * missing stays as it is, and the reader plays it in 2D. [ssif] lists STREAM/SSIF; it is only
     * asked when a view clip is absent or of the wrong length, as 7-Zip leaves some discs' clips empty. */
    fun stereo(entries: List<Entry>, content: Map<String, ByteArray>, ssif: () -> List<Entry>): List<Stereo> {
        val sizes = entries.filter { it.path.startsWith("STREAM/") }.associate { it.path to it.size }
        val dependentsOf = HashMap<String, MutableSet<String>>()
        val basesOf = HashMap<String, MutableSet<String>>()
        for (entry in entries) if (entry.path.startsWith("PLAYLIST/")) {
            val pairs = try { playlistPairs(content[entry.path] ?: continue) } catch (_: IndexOutOfBoundsException) { continue }
            for ((base, dependent) in pairs) {
                dependentsOf.getOrPut(base) { HashSet() }.add(dependent)
                basesOf.getOrPut(dependent) { HashSet() }.add(base)
            }
        }
        val listed by lazy { ssif().associateBy { it.path } }
        val result = ArrayList<Stereo>()
        for ((base, dependents) in dependentsOf.toSortedMap()) {
            val dependent = dependents.singleOrNull() ?: continue
            // Each clip in exactly one pair and one role; anything else is left for the reader to refuse.
            if (basesOf[dependent]?.singleOrNull() != base || base in basesOf || dependent in dependentsOf) continue
            fun points(clip: String) = try { content["CLIPINF/$clip.clpi"]?.let(::extentStarts) } catch (_: IndexOutOfBoundsException) { null }
            val (baseStarts, baseSize) = points(base) ?: continue
            val (dependentStarts, dependentSize) = points(dependent) ?: continue
            if (baseStarts.size != dependentStarts.size) continue
            // Every run but the very last (the base's final one) must end on a sector.
            if (baseStarts.any { it % SECTOR != 0L } || dependentStarts.any { it % SECTOR != 0L } || dependentSize % SECTOR != 0L) continue
            val whole = sizes["STREAM/$base.m2ts"] == baseSize && sizes["STREAM/$dependent.m2ts"] == dependentSize
            val source = if (whole) null else listed["STREAM/SSIF/$base.ssif"]?.takeIf { it.size == baseSize + dependentSize } ?: continue
            result.add(Stereo(base, dependent, baseStarts, dependentStarts, baseSize, dependentSize, source))
        }
        return result
    }

    /** The SSIF files of [selection], when the folder has STREAM/SSIF. */
    fun ssif(folder: Folder, selection: Selection): List<Entry> {
        val origin = selection.ssif ?: return emptyList()
        return (folder.list(origin) ?: return emptyList()).mapNotNull { row ->
            val number = Regex("(\\d{5})\\.SSIF").matchEntire(row.name.uppercase())?.groupValues?.get(1)
            if (row.folder || row.size <= 0 || number == null) null else Entry("STREAM/SSIF/$number.ssif", "$origin/${row.name}", row.size)
        }.groupBy { it.path }.mapNotNull { it.value.singleOrNull() }
    }

    private fun sectors(bytes: Long) = (bytes + SECTOR - 1) / SECTOR
    private fun put16(data: ByteArray, at: Int, value: Int) { data[at] = value.toByte(); data[at + 1] = (value shr 8).toByte() }
    private fun put32(data: ByteArray, at: Int, value: Long) { for (i in 0..3) data[at + i] = (value shr (8 * i)).toByte() }
    private fun text(data: ByteArray, at: Int, value: String) = value.toByteArray(Charsets.ISO_8859_1).copyInto(data, at)
    private fun tag(data: ByteArray, at: Int, id: Int, length: Int, location: Long) {
        put16(data, at, id); put16(data, at + 2, 2); put16(data, at + 6, 1)
        var crc = 0
        for (i in at + 16 until at + length) {
            crc = crc xor ((data[i].toInt() and 255) shl 8)
            repeat(8) { crc = if (crc and 0x8000 != 0) (crc shl 1) xor 0x1021 else crc shl 1 }
        }
        put16(data, at + 8, crc and 0xFFFF); put16(data, at + 10, length - 16); put32(data, at + 12, location)
        data[at + 4] = (0..15).filter { it != 4 }.sumOf { data[at + it].toInt() and 255 }.toByte()
    }
    private fun identifierLength(name: String) = 4 * ((38 + (if (name.isEmpty()) 0 else 1 + name.length) + 3) / 4)

    private class Directory(val name: String, val parent: Directory?) {
        val folders = ArrayList<Directory>()
        val files = ArrayList<Int>() // Indexes into the image's files.
        var entry = 0L; var data = 0L; var bytes = 0L
    }
    /** A file of the image: [origin] is the entry it reads whole; a 3D pair's files are laid out by [pair]. */
    private class File(val path: String, val size: Long, val origin: Entry?, val pair: Stereo? = null) {
        var entry = 0L
        var more = LongArray(0) // Allocation extent blocks continuing the descriptors.
        val runs = ArrayList<LongArray>() // [block, bytes], in file order.
    }

    /** Allocation extents needed beyond the file entry for [count] descriptors. */
    private fun continuations(count: Int): Int {
        if (count <= ENTRY_SLOTS) return 0
        var left = count - (ENTRY_SLOTS - 1)
        var blocks = 1
        while (left > MORE_SLOTS) { left -= MORE_SLOTS - 1; blocks++ }
        return blocks
    }

    /** The image: extents are named by the entry's canonical path. [stereo] pairs are interleaved. */
    fun layout(entries: List<Entry>, stereo: List<Stereo> = emptyList()): DvdFolderImage.Layout {
        require(entries.isNotEmpty() && entries.all { it.size > 0 && it.path.all { c -> c.code in 33..126 } })
        // A pair's views come from the folder's clips, or from its SSIF instead of empty clips.
        val replaced = stereo.filter { it.ssif != null }.flatMap { listOf(it.basePath, it.dependentPath) }.toSet()
        val paired = stereo.filter { it.ssif == null }.flatMap { pair -> listOf(pair.basePath to pair, pair.dependentPath to pair) }.toMap()
        val files = entries.filter { it.path !in replaced }.map { File(it.path, it.size, it, paired[it.path]) } + stereo.flatMap { pair ->
            val ssif = File(pair.ssifPath, pair.baseSize + pair.dependentSize, pair.ssif, pair)
            if (pair.ssif == null) listOf(ssif)
            else listOf(File(pair.basePath, pair.baseSize, null, pair), File(pair.dependentPath, pair.dependentSize, null, pair), ssif)
        }
        val root = Directory("", null)
        val bdmv = Directory(FOLDER, root).also { root.folders.add(it) }
        val folders = LinkedHashMap<String, Directory>()
        fun folder(path: String): Directory = if (path.isEmpty()) bdmv else folders.getOrPut(path) {
            val parent = folder(path.substringBeforeLast('/', ""))
            Directory(path.substringAfterLast('/'), parent).also { parent.folders.add(it) }
        }
        files.forEachIndexed { i, file -> folder(file.path.substringBeforeLast('/', "")).files.add(i) }
        val all = listOf(root, bdmv) + folders.values
        all.forEach { directory ->
            directory.bytes = identifierLength("").toLong() + directory.folders.sumOf { identifierLength(it.name) } +
                directory.files.sumOf { identifierLength(files[it].path.substringAfterLast('/')) }
        }
        // Run lengths per file; an interleaved pair alternates dependent and base runs, its SSIF spans both.
        fun lengths(starts: LongArray, size: Long) = starts.indices.map { (starts.getOrNull(it + 1) ?: size) - starts[it] }
        fun runs(file: File): List<Long> {
            val pair = file.pair ?: return listOf(file.size)
            val base = lengths(pair.baseStarts, pair.baseSize)
            val dependent = lengths(pair.dependentStarts, pair.dependentSize)
            return when (file.path) { pair.basePath -> base; pair.dependentPath -> dependent; else -> dependent.zip(base).flatMap { listOf(it.first, it.second) } }
        }
        // Partition blocks: 0 file set, 1 terminator, each directory's entry and data, each file's entry
        // and its allocation extents, then file data.
        var block = 2L
        all.forEach { it.entry = block; it.data = block + 1; block += 1 + sectors(it.bytes) }
        files.forEach { it.entry = block++ }
        files.forEach { file -> file.more = LongArray(continuations(runs(file).sumOf { (it + EXTENT - 1) / EXTENT }.toInt())) { block++ } }
        val metadata = block
        val extents = ArrayList<DvdFolderImage.Extent>()
        fun place(file: File, origin: Entry, from: Long, bytes: Long) {
            file.runs.add(longArrayOf(block, bytes))
            extents.add(DvdFolderImage.Extent(origin.path, (PARTITION + block) * SECTOR, bytes, from, origin.size))
            block += sectors(bytes)
        }
        val byFile = files.associateBy { it.path }
        for (file in files) {
            if (file.runs.isNotEmpty()) continue
            val pair = file.pair
            if (pair == null) { place(file, file.origin!!, 0, file.size); continue }
            val base = byFile.getValue(pair.basePath)
            val dependent = byFile.getValue(pair.dependentPath)
            val ssif = byFile.getValue(pair.ssifPath)
            var offset = 0L
            for (k in pair.baseStarts.indices) for ((view, points) in listOf(dependent to pair.dependentStarts, base to pair.baseStarts)) {
                val bytes = (points.getOrNull(k + 1) ?: view.size) - points[k]
                if (pair.ssif == null) place(view, view.origin!!, points[k], bytes) else place(view, pair.ssif, offset, bytes)
                offset += bytes
                ssif.runs.add(view.runs.last())
            }
        }
        val header = ByteArray(((PARTITION + metadata) * SECTOR).toInt())
        fun volume(sector: Int) = sector * SECTOR
        fun inside(at: Long) = ((PARTITION + at) * SECTOR).toInt()

        listOf("BEA01", "NSR02", "TEA01").forEachIndexed { i, id -> text(header, volume(16 + i) + 1, id); header[volume(16 + i) + 6] = 1 }
        var at = volume(32) // Primary volume descriptor
        put32(header, at + 16, 1); header[at + 24] = 8; text(header, at + 25, "BDROM"); header[at + 55] = 6
        put16(header, at + 56, 1); put16(header, at + 58, 1); put16(header, at + 60, 2); put16(header, at + 62, 1)
        tag(header, at, 1, 512, 32)
        at = volume(33) // Partition descriptor
        put32(header, at + 16, 2); put16(header, at + 20, 1); text(header, at + 25, "+NSR02")
        put32(header, at + 184, 1); put32(header, at + 188, PARTITION.toLong()); put32(header, at + 192, block)
        tag(header, at, 5, 512, 33)
        at = volume(34) // Logical volume descriptor
        put32(header, at + 16, 3); header[at + 84] = 8; text(header, at + 85, "BDROM"); header[at + 211] = 6
        put32(header, at + 212, SECTOR.toLong()); text(header, at + 217, "*OSTA UDF Compliant"); put16(header, at + 240, 0x102)
        put32(header, at + 248, SECTOR.toLong()); put32(header, at + 264, 6); put32(header, at + 268, 1)
        header[at + 440] = 1; header[at + 441] = 6; put16(header, at + 442, 1)
        tag(header, at, 6, 446, 34)
        tag(header, volume(35), 8, 512, 35)
        at = volume(256) // Anchor
        put32(header, at + 16, 4L * SECTOR); put32(header, at + 20, 32); put32(header, at + 24, 4L * SECTOR); put32(header, at + 28, 32)
        tag(header, at, 2, 512, 256)

        at = inside(0) // File set descriptor: the root directory entry follows the terminator.
        put32(header, at + 400, SECTOR.toLong()); put32(header, at + 404, root.entry)
        tag(header, at, 256, 512, 0)
        tag(header, inside(1), 8, 512, 1)
        var unique = 16L
        /** A file entry; descriptors that do not fit continue in allocation extents [more], chained
         * by a last descriptor of type 3 (ECMA-167 4/14.5), which libudfread follows. */
        fun fileEntry(block: Long, type: Int, bytes: Long, runs: List<LongArray>, more: LongArray) {
            val start = inside(block)
            val pieces = ArrayList<LongArray>()
            for ((data, length) in runs.map { it[0] to it[1] }) {
                var done = 0L
                while (done < length) { val n = minOf(EXTENT, length - done); pieces.add(longArrayOf(n, data + done / SECTOR)); done += n }
            }
            put16(header, start + 20, 4); put16(header, start + 24, 1); header[start + 27] = type.toByte()
            put16(header, start + 48, 1)
            put32(header, start + 56, bytes); put32(header, start + 60, bytes ushr 32)
            val recorded = runs.sumOf { sectors(it[1]) }
            put32(header, start + 64, recorded); put32(header, start + 68, recorded ushr 32)
            put32(header, start + 160, unique++)
            var next = 0
            fun write(at: Int, slots: Int, chain: Int): Int {
                val last = chain == more.size
                val count = if (last) pieces.size - next else slots - 1
                for (i in 0 until count) { put32(header, at + 8 * i, pieces[next + i][0]); put32(header, at + 4 + 8 * i, pieces[next + i][1]) }
                next += count
                if (last) return 8 * count
                val following = pieces.size - next
                val continued = if (chain + 1 == more.size) following else MORE_SLOTS
                put32(header, at + 8 * count, (24L + 8 * continued) or (3L shl 30)); put32(header, at + 4 + 8 * count, more[chain])
                return 8 * (count + 1)
            }
            val descriptors = write(start + 176, ENTRY_SLOTS, 0)
            put32(header, start + 172, descriptors.toLong())
            tag(header, start, 261, 176 + descriptors, block)
            more.forEachIndexed { i, extent ->
                val aed = inside(extent)
                val length = write(aed + 24, MORE_SLOTS, i + 1)
                put32(header, aed + 16, if (i == 0) block else more[i - 1]); put32(header, aed + 20, length.toLong())
                tag(header, aed, 258, 24 + length, extent)
            }
            check(next == pieces.size)
        }
        /** File identifier: characteristics 2 directory, 8 parent. */
        fun identifier(directory: Directory, offset: Int, name: String, characteristics: Int, entry: Long): Int {
            val start = inside(directory.data) + offset
            val length = identifierLength(name)
            put16(header, start + 16, 1); header[start + 18] = characteristics.toByte()
            put32(header, start + 20, SECTOR.toLong()); put32(header, start + 24, entry)
            if (name.isNotEmpty()) { header[start + 19] = (1 + name.length).toByte(); header[start + 38] = 8; text(header, start + 39, name) }
            tag(header, start, 257, length, directory.data + offset / SECTOR)
            return offset + length
        }
        all.forEach { directory ->
            fileEntry(directory.entry, 4, directory.bytes, listOf(longArrayOf(directory.data, directory.bytes)), LongArray(0))
            var offset = identifier(directory, 0, "", 10, (directory.parent ?: directory).entry)
            directory.folders.forEach { offset = identifier(directory, offset, it.name, 2, it.entry) }
            directory.files.forEach { i -> offset = identifier(directory, offset, files[i].path.substringAfterLast('/'), 0, files[i].entry) }
        }
        files.forEach { fileEntry(it.entry, 5, it.size, it.runs, it.more) }
        return DvdFolderImage.Layout(header, extents, (PARTITION + block) * SECTOR)
    }
}
