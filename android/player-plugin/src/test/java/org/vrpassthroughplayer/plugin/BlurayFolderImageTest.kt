package org.vrpassthroughplayer.plugin

import org.junit.After
import org.junit.Assert.*
import org.junit.Assume.assumeTrue
import org.junit.Test
import java.io.File
import java.io.RandomAccessFile

class BlurayFolderImageTest {
    private val sector = BlurayFolderImage.SECTOR

    /** Content derived from the offset, so a clip can be larger than memory. */
    private class Pattern(override val size: Long, val seed: Int, val opened: MutableList<String>? = null, val name: String = "") : StreamSource {
        var closed = false
        init { opened?.add(name) }
        fun at(offset: Long) = ((offset / 7 + seed) and 255).toByte()
        override fun open() = object : StreamSource.Reader {
            override fun read(offset: Long, buffer: ByteArray, length: Int): Int {
                val n = minOf(length.toLong(), size - offset, 700).toInt() // Short reads, as a socket gives.
                for (i in 0 until n) buffer[i] = at(offset + i)
                return n
            }
            override fun close() {}
        }
        override fun close() { closed = true }
    }
    private class Bytes(val data: ByteArray) : StreamSource {
        override val size = data.size.toLong()
        override fun open() = object : StreamSource.Reader {
            override fun read(offset: Long, buffer: ByteArray, length: Int): Int {
                val n = minOf(length.toLong(), size - offset, 700).toInt()
                data.copyInto(buffer, 0, offset.toInt(), offset.toInt() + n); return n
            }
            override fun close() {}
        }
    }

    /** A folder of named files; directories are implied by paths. Clips are [Pattern]s. */
    private class Tree(val files: MutableMap<String, Any>) : BlurayFolderImage.Folder {
        val opened: MutableList<String> = java.util.Collections.synchronizedList(ArrayList())
        val listed = ArrayList<String>()
        val failOnce: MutableSet<String> = java.util.Collections.synchronizedSet(HashSet())
        override fun list(path: String): List<BlurayFolderImage.Item>? {
            listed.add(path)
            val prefix = if (path.isEmpty()) "" else "$path/"
            val below = files.keys.filter { it.startsWith(prefix) }.map { it.removePrefix(prefix) }
            if (below.isEmpty()) return null
            val folders = below.filter { '/' in it }.map { it.substringBefore('/') }.distinct()
            return folders.map { BlurayFolderImage.Item(it, 0, true) } +
                below.filter { '/' !in it }.map { BlurayFolderImage.Item(it, size(files.getValue(prefix + it)), false) }
        }
        fun size(value: Any) = if (value is ByteArray) value.size.toLong() else (value as Long)
        override fun open(path: String): StreamSource {
            opened.add(path)
            if (failOnce.remove(path)) throw java.io.IOException("Upstream HTTP 500")
            val value = files[path] ?: throw java.io.FileNotFoundException(path)
            return if (value is ByteArray) Bytes(value) else Pattern(value as Long, path.hashCode())
        }
    }

    private fun be32(data: ByteArray, at: Int, value: Long) { for (i in 0..3) data[at + i] = (value shr (24 - 8 * i)).toByte() }
    private fun header(id: String, bytes: Int) = ByteArray(bytes).also { id.toByteArray().copyInto(it) }
    private fun clipInfo(packets: Long) = header("HDMV0200", 300).also { be32(it, 56, packets) }

    private fun disc(): LinkedHashMap<String, Any> = linkedMapOf(
        "BDMV/index.bdmv" to header("INDX0200", 120), "BDMV/MovieObject.bdmv" to header("MOBJ0200", 240),
        "BDMV/PLAYLIST/00000.mpls" to header("MPLS0200", 400), "BDMV/PLAYLIST/00001.mpls" to header("MPLS0200", 150),
        "BDMV/CLIPINF/00000.clpi" to clipInfo(5000), "BDMV/CLIPINF/00001.clpi" to clipInfo(100),
        "BDMV/STREAM/00000.m2ts" to 5000L * 192, "BDMV/STREAM/00001.m2ts" to 100L * 192,
        "BDMV/AUXDATA/sound.bdmv" to header("BCLK0200", 3000),
        "BDMV/BACKUP/index.bdmv" to header("INDX0200", 120), "BDMV/JAR/00000.jar" to header("PK", 90),
        "BDMV/STREAM/SSIF/00000.ssif" to 5000L * 192, "BDMV/readme.txt" to header("x", 5), "CERTIFICATE/id.bdmv" to header("BDID", 104))
    private fun bdmv(files: Map<String, Any>) = Tree(LinkedHashMap(files.filterKeys { it.startsWith("BDMV/") }.mapKeys { it.key.removePrefix("BDMV/") }))

    @After fun forget() = BlurayFolderSource.clear()

    private fun readAll(source: StreamSource, end: Long = source.size): ByteArray {
        val image = ByteArray(end.toInt())
        source.open().use { reader ->
            var at = 0
            val buffer = ByteArray(5000)
            while (at < image.size) {
                val n = reader.read(at.toLong(), buffer, minOf(buffer.size, image.size - at))
                assertTrue(n > 0); buffer.copyInto(image, at, 0, n); at += n
            }
        }
        return image
    }
    private fun le16(d: ByteArray, at: Int) = (d[at].toInt() and 255) or ((d[at + 1].toInt() and 255) shl 8)
    private fun le32(d: ByteArray, at: Int) = (le16(d, at) or (le16(d, at + 2) shl 16)).toLong() and 0xFFFFFFFFL

    /** Follows libudfread's walk; path to (byte extents, length). Directories may nest. */
    private fun udfFiles(image: ByteArray): Map<String, Pair<List<Pair<Long, Long>>, Long>> {
        assertEquals(2, le16(image, 256 * sector))
        var at = (le32(image, 256 * sector + 20) * sector).toInt()
        var start = -1L
        while (le16(image, at) != 8) {
            if (le16(image, at) == 5) start = le32(image, at + 188)
            if (le16(image, at) == 6) assertEquals(sector.toLong(), le32(image, at + 212))
            at += sector
        }
        assertTrue(start > 0)
        fun block(n: Long) = ((start + n) * sector).toInt()
        fun checksum(at: Int) = (0..15).filter { it != 4 }.sumOf { image[at + it].toInt() and 255 } and 255
        fun entry(icb: Long): Triple<Int, List<Pair<Long, Long>>, Long> {
            val e = block(icb)
            assertEquals(261, le16(image, e)); assertEquals(checksum(e), image[e + 4].toInt() and 255); assertEquals(icb, le32(image, e + 12))
            val length = le32(image, e + 56) or (le32(image, e + 60) shl 32)
            // Descriptors continue in allocation extents through a last descriptor of type 3.
            val extents = ArrayList<Pair<Long, Long>>()
            var table = e + 176
            var descriptors = le32(image, e + 172).toInt()
            while (true) {
                assertEquals(0, descriptors % 8)
                var next = -1L
                for (i in 0 until descriptors / 8) {
                    val d = table + 8 * i
                    val type = le32(image, d) ushr 30
                    if (type == 3L) { assertEquals(descriptors / 8 - 1, i); next = le32(image, d + 4); continue }
                    assertEquals(0L, type)
                    extents.add((start + le32(image, d + 4)) * sector to (le32(image, d) and 0x3FFFFFFF))
                }
                if (next < 0) break
                val more = block(next)
                assertEquals(258, le16(image, more)); assertEquals(checksum(more), image[more + 4].toInt() and 255); assertEquals(next, le32(image, more + 12))
                table = more + 24; descriptors = le32(image, more + 20).toInt()
            }
            assertEquals(length, extents.sumOf { it.second })
            extents.dropLast(1).forEach { assertEquals(0L, it.second % sector) }
            return Triple(image[e + 27].toInt(), extents, length)
        }
        val found = LinkedHashMap<String, Pair<List<Pair<Long, Long>>, Long>>()
        fun scan(path: String, icb: Long) {
            val directory = entry(icb)
            assertEquals(4, directory.first)
            var p = directory.second.single().first.toInt()
            val end = p + directory.third.toInt()
            while (p < end) {
                assertEquals(257, le16(image, p)); assertEquals(checksum(p), image[p + 4].toInt() and 255)
                val length = image[p + 19].toInt() and 255
                val child = le32(image, p + 24)
                if (length > 0) {
                    assertEquals(8, image[p + 38].toInt())
                    val name = path + String(image, p + 39, length - 1)
                    if (image[p + 18].toInt() and 2 != 0) scan("$name/", child)
                    else entry(child).also { assertEquals(5, it.first); found[name] = it.second to it.third }
                }
                p += 4 * ((38 + length + le16(image, p + 36) + 3) / 4)
            }
            assertEquals(end, p)
        }
        scan("", le32(image, block(0) + 404))
        return found
    }

    @Test fun playbackFilesAreFoundThroughNestedDirectories() {
        val files = disc()
        val source = BlurayFolderSource.of(bdmv(files), "test")
        val image = readAll(source)
        val found = udfFiles(image)
        assertEquals(listOf("BDMV/index.bdmv", "BDMV/MovieObject.bdmv", "BDMV/PLAYLIST/00000.mpls", "BDMV/PLAYLIST/00001.mpls",
            "BDMV/CLIPINF/00000.clpi", "BDMV/CLIPINF/00001.clpi", "BDMV/AUXDATA/sound.bdmv", "BDMV/STREAM/00000.m2ts",
            "BDMV/STREAM/00001.m2ts").sorted(), found.keys.sorted())
        for ((path, value) in found) {
            val (extents, length) = value
            val expected = files.getValue(path)
            val bytes = extents.flatMap { (at, n) -> image.copyOfRange(at.toInt(), (at + n).toInt()).toList() }.toByteArray()
            assertEquals(path, Tree(HashMap()).size(expected), length)
            if (expected is ByteArray) assertArrayEquals(path, expected, bytes)
            else { val pattern = Pattern(length, path.removePrefix("BDMV/").hashCode()); bytes.forEachIndexed { i, b -> assertEquals(pattern.at(i.toLong()), b) } }
        }
    }

    @Test fun aClipLargerThanOneExtentIsSplitAcrossSeveral() {
        val files = disc()
        val big = 3L * (1L shl 30) + 5 * 192 * 1000 // About 3 GiB, not sector aligned.
        files["BDMV/STREAM/00000.m2ts"] = big
        files["BDMV/CLIPINF/00000.clpi"] = clipInfo(big / 192)
        val source = BlurayFolderSource.of(bdmv(files), "test")
        val layout = source.size
        val headerEnd = 257L * sector + 64 * sector
        val head = readAll(source, headerEnd)
        // The descriptors only point inside the image; read the file through them.
        val image = ByteArray(headerEnd.toInt()).also { head.copyInto(it) }
        val found = udfFiles(image)
        val (extents, length) = found.getValue("BDMV/STREAM/00000.m2ts")
        assertEquals(big, length)
        assertEquals(4, extents.size)
        val pattern = Pattern(big, "STREAM/00000.m2ts".hashCode())
        source.open().use { reader ->
            var logical = 0L
            for ((at, n) in extents) {
                assertTrue(at + n <= layout)
                for (probe in listOf(0L, n - 1, n / 2)) {
                    val one = ByteArray(1)
                    assertEquals(1, reader.read(at + probe, one, 1))
                    assertEquals(pattern.at(logical + probe), one[0])
                }
                logical += n
            }
        }
    }

    @Test fun namesAreMatchedInAnyCaseAndCanonicalInTheImage() {
        val files = disc().mapKeys { (key, _) ->
            key.replace("index.bdmv", "INDEX.BDMV").replace("PLAYLIST", "playlist").replace("00001.mpls", "00001.MPLS").replace("STREAM/00001.m2ts", "STREAM/00001.M2TS")
        }
        val tree = bdmv(files)
        val found = udfFiles(readAll(BlurayFolderSource.of(tree, "test")))
        assertTrue(found.keys.containsAll(listOf("BDMV/index.bdmv", "BDMV/PLAYLIST/00001.mpls", "BDMV/STREAM/00001.m2ts")))
    }

    @Test fun onlyPlaybackFoldersAreListedAndSmallFilesAreReadOnce() {
        val files = disc()
        val tree = bdmv(files)
        val source = BlurayFolderSource.of(tree, "test")
        assertEquals(setOf("", "PLAYLIST", "CLIPINF", "STREAM", "AUXDATA"), tree.listed.toSet())
        assertTrue(tree.opened.none { it.startsWith("STREAM/") || it.startsWith("AUXDATA/") })
        val small = tree.opened.toList()
        assertEquals(6, small.size)
        readAll(source)
        assertEquals(small.size, tree.opened.count { !it.startsWith("STREAM/") && !it.startsWith("AUXDATA/") })
        val again = bdmv(files)
        BlurayFolderSource.of(again, "test")
        assertTrue("remembered", again.opened.isEmpty())
        val elsewhere = bdmv(files)
        BlurayFolderSource.of(elsewhere, "another")
        assertEquals(6, elsewhere.opened.size)
    }

    @Test fun aSmallFileThatFailsOnceIsAskedAgain() {
        val tree = bdmv(disc())
        tree.failOnce += "CLIPINF/00000.clpi"
        BlurayFolderSource.of(tree, "retry")
        assertEquals(2, tree.opened.count { it == "CLIPINF/00000.clpi" })
        val failing = bdmv(disc())
        failing.failOnce += "CLIPINF/00000.clpi"
        val broken = object : BlurayFolderImage.Folder by failing {
            override fun open(path: String): StreamSource { if (path == "CLIPINF/00000.clpi") throw java.io.IOException("down"); return failing.open(path) }
        }
        assertThrows(java.io.IOException::class.java) { BlurayFolderSource.of(broken, "retry-down") }
    }

    private fun rejected(change: (LinkedHashMap<String, Any>) -> Unit): Boolean {
        val files = disc().also(change)
        return try { BlurayFolderSource.of(bdmv(files), "test"); false } catch (_: BlurayFolderImage.Incomplete) { true }
    }

    @Test fun aMissingIndexPlaylistOrClipInfoComesFromTheDiscsOwnBackup() {
        fun backedUp() = disc().also { files ->
            for (name in files.keys.filter { "/PLAYLIST/" in it || "/CLIPINF/" in it || it.endsWith("MovieObject.bdmv") })
                files[name.replaceFirst("BDMV/", "BDMV/BACKUP/")] = files.getValue(name)
        }
        val whole = readAll(BlurayFolderSource.of(bdmv(disc()), "whole"))
        for (gone in listOf("BDMV/index.bdmv", "BDMV/MovieObject.bdmv", "BDMV/PLAYLIST/", "BDMV/CLIPINF/")) {
            val files = backedUp().also { it.keys.filter { key -> key.startsWith(gone) }.forEach(it::remove) }
            val tree = bdmv(files)
            assertArrayEquals(gone, whole, readAll(BlurayFolderSource.of(tree, "backup $gone")))
            assertTrue(gone, tree.opened.any { it.startsWith("BACKUP/") } && tree.opened.none { "BDMV/$it".startsWith(gone) })
        }
        // What the folder itself has is never replaced.
        val mixed = bdmv(backedUp().also { it.remove("BDMV/index.bdmv"); it["BDMV/BACKUP/MovieObject.bdmv"] = header("XXXX", 90) })
        assertArrayEquals(whole, readAll(BlurayFolderSource.of(mixed, "mixed")))
    }

    @Test fun aRefusalSaysWhatTheFolderHeldAndNoOtherName() {
        fun said(change: (LinkedHashMap<String, Any>) -> Unit) =
            assertThrows(BlurayFolderImage.Incomplete::class.java) { BlurayFolderSource.of(bdmv(disc().also(change)), "said") }.message!!
        val cut = said { it.remove("BDMV/index.bdmv"); it.remove("BDMV/BACKUP/index.bdmv"); it["BDMV/private name.mkv"] = 9L; it["BDMV/Extras/a.mkv"] = 9L }
        assertTrue(cut, cut.startsWith("Blu-ray folder incomplete: index.bdmv (found ") && "MovieObject.bdmv,PLAYLIST,CLIPINF,STREAM,AUXDATA,JAR" in cut)
        assertTrue(cut, cut.endsWith("other_files=2 other_folders=1)") && "private" !in cut && "Extras" !in cut)
        val empty = said { it["BDMV/index.bdmv"] = 0L; it.remove("BDMV/BACKUP/index.bdmv") }
        assertTrue(empty, "index.bdmv(empty)" in empty)
    }

    @Test fun incompleteFoldersAreNotDiscs() {
        assertFalse(rejected { })
        assertTrue(rejected { it.remove("BDMV/index.bdmv"); it.remove("BDMV/BACKUP/index.bdmv") })
        assertTrue(rejected { it["BDMV/index.bdmv"] = header("XXXX", 100) })
        assertTrue(rejected { it.keys.filter { k -> "PLAYLIST" in k }.forEach(it::remove) })
        assertTrue(rejected { it.keys.filter { k -> "CLIPINF" in k }.forEach(it::remove) })
        assertTrue(rejected { it["BDMV/PLAYLIST/00001.mpls"] = header("HDMV", 100) })
        assertTrue(rejected { it["BDMV/STREAM/00000.m2ts"] = 4999L * 192 }) // Download stopped short.
        assertTrue(rejected { it["BDMV/STREAM/00001.m2ts"] = 100L * 192 - 1 })
        assertTrue(rejected { it.remove("BDMV/STREAM/00000.m2ts") }) // The main clip.
        assertFalse(rejected { it.remove("BDMV/STREAM/00001.m2ts") }) // An extra.
        assertFalse(rejected { it.remove("BDMV/MovieObject.bdmv") })
        assertFalse(rejected { it.remove("BDMV/AUXDATA/sound.bdmv") })
        assertTrue(rejected { it["BDMV/playlist/00000.MPLS"] = header("MPLS", 100) }) // Same name twice.
    }

    @Test fun aClipThatChangedSizeFailsTheRead() {
        val tree = bdmv(disc())
        val clip = udfFiles(readAll(BlurayFolderSource.of(bdmv(disc()), "test"))).getValue("BDMV/STREAM/00000.m2ts").first.first().first
        val source = BlurayFolderSource.of(tree, "test")
        tree.files["STREAM/00000.m2ts"] = 5000L * 192 + 192
        try { readAll(source, clip + 10); fail() } catch (error: java.io.IOException) { assertTrue(error.message!!.contains("changed")) }
        source.close()
    }

    @Test fun publishedAsAnIsoItServesTheSameImageThroughTheDiscReadCache() {
        val files = disc()
        val image = readAll(BlurayFolderSource.of(bdmv(files), "test"))
        val server = LocalStreamServer()
        try {
            val url = server.publish(BlurayFolderSource.of(bdmv(files), "test"), "video.iso", IsoMetadataMemory.key("test", image.size))
            val random = java.util.Random(7)
            for (start in listOf(0, 256 * sector, image.size - 10) + List(40) { random.nextInt(image.size) }) {
                val end = minOf(image.size, start + 1 + random.nextInt(3 * sector)) - 1
                val connection = java.net.URL(url).openConnection() as java.net.HttpURLConnection
                connection.setRequestProperty("Range", "bytes=$start-$end")
                assertEquals(206, connection.responseCode)
                assertArrayEquals("range $start-$end", image.copyOfRange(start, end + 1), connection.inputStream.use { it.readBytes() })
            }
        } finally { server.close(); IsoMetadataMemory.clear() }
    }

    private fun be16(data: ByteArray, at: Int, value: Int) { data[at] = (value shr 8).toByte(); data[at + 1] = value.toByte() }
    /** A playlist playing [base], with a stereoscopic sub-path (extension 2/2, type 8) of [dependent]. */
    private fun stereoPlaylist(base: String, dependent: String) = header("MPLS0200", 200).also { d ->
        be32(d, 8, 40); be32(d, 16, 100)
        be16(d, 46, 1); be16(d, 50, 28); base.toByteArray().copyInto(d, 52); "M2TS".toByteArray().copyInto(d, 57)
        d[111] = 1; be16(d, 112, 2); be16(d, 114, 2); be32(d, 116, 24)
        be16(d, 128, 1); be32(d, 130, 40); d[135] = 8; d[139] = 1
        be16(d, 140, 28); dependent.toByteArray().copyInto(d, 142); "M2TS".toByteArray().copyInto(d, 147); be16(d, 164, 0)
    }
    /** Clip info of [packets] with extent start points (extension 2/4) at [starts] packets. */
    private fun stereoClipInfo(packets: Long, starts: List<Long>) = ByteArray(240 + 4 * starts.size).also { d ->
        "HDMV0200".toByteArray().copyInto(d); be32(d, 56, packets); be32(d, 24, 200)
        d[211] = 1; be16(d, 212, 2); be16(d, 214, 4); be32(d, 216, 24); be32(d, 220, 8L + 4 * starts.size)
        be16(d, 230, starts.size); starts.forEachIndexed { i, p -> be32(d, 232 + 4 * i, p) }
    }
    /** [runs] interleaved runs of [baseUnits] and [dependentUnits] aligned units (32 packets each). */
    private fun stereoDisc(runs: Int, aligned: Boolean = true, baseUnits: Int = 10, dependentUnits: Int = 4): LinkedHashMap<String, Any> = disc().also {
        val basePoints = (0 until runs).map { i -> 32L * baseUnits * i + if (aligned || i == 0) 0 else 1 }
        val dependentPoints = (0 until runs).map { 32L * dependentUnits * it }
        it["BDMV/PLAYLIST/00002.mpls"] = stereoPlaylist("00010", "00011")
        it["BDMV/CLIPINF/00010.clpi"] = stereoClipInfo(32L * baseUnits * runs, basePoints)
        it["BDMV/CLIPINF/00011.clpi"] = stereoClipInfo(32L * dependentUnits * runs, dependentPoints)
        it["BDMV/STREAM/00010.m2ts"] = 32L * baseUnits * runs * 192
        it["BDMV/STREAM/00011.m2ts"] = 32L * dependentUnits * runs * 192
    }

    private fun stereoImageMatchesTheDisc(runs: Int, baseUnits: Int, dependentUnits: Int) {
        val files = stereoDisc(runs, baseUnits = baseUnits, dependentUnits = dependentUnits)
        val image = readAll(BlurayFolderSource.of(bdmv(files), "stereo-$runs"))
        val found = udfFiles(image)
        fun content(path: String): ByteArray {
            val out = java.io.ByteArrayOutputStream()
            found.getValue(path).first.forEach { (at, n) -> out.write(image, at.toInt(), n.toInt()) }
            return out.toByteArray()
        }
        val baseRun = 32 * baseUnits * 192; val dependentRun = 32 * dependentUnits * 192
        val base = baseRun.toLong() * runs; val dependent = dependentRun.toLong() * runs
        for ((path, size) in listOf("STREAM/00010.m2ts" to base, "STREAM/00011.m2ts" to dependent)) {
            val bytes = content("BDMV/$path")
            assertEquals(size, bytes.size.toLong())
            val pattern = Pattern(size, path.hashCode())
            for (i in bytes.indices step 997) assertEquals(path, pattern.at(i.toLong()), bytes[i])
            assertEquals(runs, found.getValue("BDMV/$path").first.size)
        }
        val ssif = found.getValue("BDMV/STREAM/SSIF/00010.ssif")
        assertEquals(base + dependent, ssif.second)
        assertEquals(2 * runs, ssif.first.size)
        // The SSIF is the two views' own sectors, in disc order: dependent run k, then base run k.
        assertEquals(ssif.first, ssif.first.sortedBy { it.first })
        val views = found.getValue("BDMV/STREAM/00011.m2ts").first.zip(found.getValue("BDMV/STREAM/00010.m2ts").first).flatMap { listOf(it.first, it.second) }
        assertEquals(views, ssif.first)
        val expected = (0 until runs).flatMap { k ->
            (0 until dependentRun step 499).map { Pattern(dependent, "STREAM/00011.m2ts".hashCode()).at(k.toLong() * dependentRun + it) } +
                (0 until baseRun step 499).map { Pattern(base, "STREAM/00010.m2ts".hashCode()).at(k.toLong() * baseRun + it) }
        }
        val bytes = content("BDMV/STREAM/SSIF/00010.ssif")
        val sampled = (0 until runs).flatMap { k ->
            val at = k * (dependentRun + baseRun)
            (0 until dependentRun step 499).map { bytes[at + it] } + (0 until baseRun step 499).map { bytes[at + dependentRun + it] }
        }
        assertEquals(expected, sampled)
    }

    @Test fun aThreeDimensionalPairIsInterleavedWithAnSsif() = stereoImageMatchesTheDisc(3, 10, 4)

    @Test fun thousandsOfRunsContinueInAllocationExtents() = stereoImageMatchesTheDisc(700, 1, 1)

    @Test fun emptyViewClipsAreReadFromTheSsif() {
        val runs = 3; val baseRun = 32 * 10 * 192; val dependentRun = 32 * 4 * 192
        val total = (baseRun + dependentRun).toLong() * runs
        val files = stereoDisc(runs).also {
            it["BDMV/STREAM/00010.m2ts"] = 0L; it["BDMV/STREAM/00011.m2ts"] = 0L // As 7-Zip 26 leaves them.
            it["BDMV/STREAM/SSIF/00010.ssif"] = total
        }
        val tree = bdmv(files)
        val source = BlurayFolderSource.of(tree, "ssif")
        assertTrue("STREAM/SSIF" in tree.listed)
        val image = readAll(source)
        val found = udfFiles(image)
        fun content(path: String): ByteArray {
            val out = java.io.ByteArrayOutputStream()
            found.getValue(path).first.forEach { (at, n) -> out.write(image, at.toInt(), n.toInt()) }
            return out.toByteArray()
        }
        val ssif = content("BDMV/STREAM/SSIF/00010.ssif")
        val pattern = Pattern(total, "STREAM/SSIF/00010.ssif".hashCode())
        assertEquals(total, ssif.size.toLong())
        for (i in ssif.indices step 991) assertEquals(pattern.at(i.toLong()), ssif[i])
        val base = content("BDMV/STREAM/00010.m2ts"); val dependent = content("BDMV/STREAM/00011.m2ts")
        assertEquals(baseRun.toLong() * runs, base.size.toLong()); assertEquals(dependentRun.toLong() * runs, dependent.size.toLong())
        for (k in 0 until runs) for (i in 0 until baseRun step 487) {
            assertEquals(ssif[k * (baseRun + dependentRun) + dependentRun + i], base[k * baseRun + i])
            if (i < dependentRun) assertEquals(ssif[k * (baseRun + dependentRun) + i], dependent[k * dependentRun + i])
        }
        assertTrue("STREAM/SSIF/00010.ssif" in tree.opened && tree.opened.none { it == "STREAM/00010.m2ts" || it == "STREAM/00011.m2ts" })
        // Whole view clips are used as they are; the SSIF is not even listed.
        val whole = bdmv(stereoDisc(runs).also { it["BDMV/STREAM/SSIF/00010.ssif"] = total })
        BlurayFolderSource.of(whole, "whole")
        assertFalse("STREAM/SSIF" in whole.listed)
        // An SSIF of the wrong length does not stand in for missing clips.
        val short = bdmv(LinkedHashMap(files).also { it["BDMV/STREAM/SSIF/00010.ssif"] = total - 6144 })
        assertFalse(udfFiles(readAll(BlurayFolderSource.of(short, "short"))).keys.any { "SSIF" in it || it == "BDMV/STREAM/00010.m2ts" })
    }

    @Test fun aPairThatCannotBeInterleavedStaysTwoDimensional() {
        fun ssif(files: Map<String, Any>) = udfFiles(readAll(BlurayFolderSource.of(bdmv(files), "flat-${files.hashCode()}"))).keys.any { "SSIF" in it }
        assertTrue(ssif(stereoDisc(3)))
        assertFalse(ssif(stereoDisc(3, aligned = false))) // A run not on a sector.
        assertFalse(ssif(stereoDisc(3).also { it["BDMV/CLIPINF/00011.clpi"] = stereoClipInfo(32L * 4 * 3, listOf(0L, 128L)) }))
        assertFalse(ssif(stereoDisc(3).also { it["BDMV/STREAM/00011.m2ts"] = 32L * 4 * 3 * 192 + 6144 }))
        assertFalse(ssif(stereoDisc(3).also { it.remove("BDMV/STREAM/00011.m2ts") }))
        assertFalse(ssif(stereoDisc(3).also { it["BDMV/PLAYLIST/00003.mpls"] = stereoPlaylist("00010", "00000") })) // Two partners.
        assertFalse(ssif(stereoDisc(3).also { it["BDMV/PLAYLIST/00002.mpls"] = header("MPLS0200", 30) })) // Truncated.
    }

    @Test fun theFolderIsRecognisedByName() {
        assertTrue(BlurayFolderImage.named("BDMV") && BlurayFolderImage.named("bdmv"))
        assertFalse(BlurayFolderImage.named("BDMV2") || BlurayFolderImage.named("STREAM"))
    }

    /** Host check against a real folder: THRU3D_BD_FOLDER=<BDMV> THRU3D_BD_IMAGE=<output .iso>. */
    @Test fun writesARealFolderAsAnImage() {
        val folder = System.getenv("THRU3D_BD_FOLDER").orEmpty()
        val output = System.getenv("THRU3D_BD_IMAGE").orEmpty()
        assumeTrue(folder.isNotEmpty() && output.isNotEmpty())
        val source = BlurayFolderSource.of(BlurayFolderImage.Files(File(folder)) { file ->
            val handle = RandomAccessFile(file, "r")
            object : StreamSource {
                override val size = handle.length()
                override fun open() = object : StreamSource.Reader {
                    override fun read(offset: Long, buffer: ByteArray, length: Int): Int = synchronized(handle) { handle.seek(offset); handle.read(buffer, 0, length) }
                    override fun close() {}
                }
                override fun close() = handle.close()
            }
        }, "host")
        File(output).outputStream().buffered(1 shl 20).use { out ->
            source.open().use { reader ->
                val buffer = ByteArray(1 shl 20)
                var at = 0L
                while (at < source.size) {
                    val n = reader.read(at, buffer, minOf(buffer.size.toLong(), source.size - at).toInt())
                    out.write(buffer, 0, n); at += n
                }
            }
        }
        source.close()
    }
}
