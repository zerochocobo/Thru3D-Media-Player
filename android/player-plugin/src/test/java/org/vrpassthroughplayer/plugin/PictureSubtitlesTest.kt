package org.vrpassthroughplayer.plugin

import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.RandomAccessFile

class PictureSubtitlesTest {
    @get:Rule val folder = TemporaryFolder()

    private fun segment(seconds: Double, kind: Int, body: ByteArray): ByteArray {
        val time = Math.round(seconds * 90_000)
        fun word(value: Long, bytes: Int) = ByteArray(bytes) { (value shr (8 * (bytes - 1 - it))).toByte() }
        return "PG".toByteArray() + word(time, 4) + word(0, 4) + byteArrayOf(kind.toByte()) + word(body.size.toLong(), 2) + body
    }
    /** [state] 0x80 starts an epoch, 0x40 is a point to start from, 0 changes what is there. */
    private fun set(seconds: Double, state: Int, vararg parts: Pair<Int, ByteArray>): ByteArray {
        val screen = ByteArray(11).also { it[7] = state.toByte() }
        return segment(seconds, 0x16, screen) + parts.fold(ByteArray(0)) { all, part -> all + segment(seconds, part.first, part.second) } +
            segment(seconds, 0x80, ByteArray(0))
    }

    private class Node(val id: Long, val at: Int, val data: Int, val end: Int)
    private fun nodes(bytes: ByteArray, from: Int, to: Int): List<Node> {
        val list = ArrayList<Node>()
        var at = from
        while (at < to) {
            fun number(keep: Boolean): Long {
                val length = Integer.numberOfLeadingZeros(bytes[at].toInt() and 0xFF) - 23
                var value = (bytes[at].toInt() and if (keep) 0xFF else (1 shl (8 - length)) - 1).toLong()
                repeat(length - 1) { value = value shl 8 or (bytes[at + 1 + it].toLong() and 0xFF) }
                at += length
                return value
            }
            val start = at
            val id = number(true); val size = number(false)
            list.add(Node(id, start, at, at + size.toInt())); at += size.toInt()
        }
        assertEquals("Elements fill their parent", to, at)
        return list
    }
    private fun value(bytes: ByteArray, node: Node) = bytes.copyOfRange(node.data, node.end).fold(0L) { all, next -> all shl 8 or (next.toLong() and 0xFF) }

    private class Repacked(val blocks: List<Triple<Long, Boolean, ByteArray>>, val cues: List<Pair<Long, Long>>)
    private fun repack(source: ByteArray): Repacked {
        val file = folder.newFile()
        RandomAccessFile(file, "rw").use { PictureSubtitles.repack(source.inputStream(), it) }
        val bytes = file.readBytes()
        val (head, segment) = nodes(bytes, 0, bytes.size)
        assertEquals(0x1A45DFA3L, head.id); assertEquals(0x18538067L, segment.id)
        val parts = nodes(bytes, segment.data, segment.end)
        val index = parts.last()
        assertEquals(0x1C53BB6BL, index.id)
        val seek = nodes(bytes, nodes(bytes, parts[0].data, parts[0].end).single().let { it.data }, nodes(bytes, parts[0].data, parts[0].end).single().end)
        assertEquals("The head names the place of the index", (index.at - segment.data).toLong(), value(bytes, seek[1]))
        val clusters = parts.filter { it.id == 0x1F43B675L }
        val blocks = clusters.map { cluster ->
            val (time, block) = nodes(bytes, cluster.data, cluster.end)
            Triple(value(bytes, time), bytes[block.data + 3] == 0x80.toByte(), bytes.copyOfRange(block.data + 4, block.end))
        }
        val cues = nodes(bytes, index.data, index.end).map { point ->
            val (time, where) = nodes(bytes, point.data, point.end)
            val place = value(bytes, nodes(bytes, where.data, where.end)[1])
            val cluster = clusters.single { (it.at - segment.data).toLong() == place }
            assertEquals(value(bytes, time), blocks[clusters.indexOf(cluster)].first)
            value(bytes, time) to place
        }
        return Repacked(blocks, cues)
    }

    @Test fun everyDisplaySetBecomesOneBlockAndOnlyFullOnesAreIndexed() {
        val palette = 0x14 to ByteArray(7) { it.toByte() }
        val picture = 0x15 to ByteArray(40_000) { (it * 7).toByte() }
        val source = set(1.0, 0x80, palette, picture) + set(2.5, 0, palette) + set(4.0, 0x40, palette, picture) + set(6.0, 0)
        val result = repack(source)
        assertEquals(listOf(1000L, 2500L, 4000L, 6000L), result.blocks.map { it.first })
        assertEquals("A change of what is there cannot be started from", listOf(true, false, true, false), result.blocks.map { it.second })
        assertEquals(listOf(1000L, 4000L), result.cues.map { it.first })
        // Without the 10 bytes in front of each segment the block is what Matroska calls S_HDMV/PGS.
        val expected = ByteArrayOutputStream().apply {
            write(byteArrayOf(0x16, 0, 11)); write(ByteArray(11).also { it[7] = 0x80.toByte() })
            write(byteArrayOf(0x14, 0, 7)); write(palette.second)
            write(byteArrayOf(0x15, (40_000 shr 8).toByte(), 40_000.toByte())); write(picture.second)
            write(byteArrayOf(0x80.toByte(), 0, 0))
        }.toByteArray()
        assertArrayEquals(expected, result.blocks[0].third)
    }

    @Test fun theFirstSetIsAPlaceToStartWhateverItSaysAndLateTimesKeepTheirValue() {
        val hours = 7.5 * 3600 // past 2^31 ticks of the 90 kHz clock
        val result = repack(set(0.0, 0) + set(hours, 0x80))
        assertEquals(listOf(0L to true, 27_000_000L to true), result.blocks.map { it.first to it.second })
        assertEquals(listOf(0L, 27_000_000L), result.cues.map { it.first })
    }

    @Test fun aCutOffFileKeepsWhatCameBeforeAndOtherFilesAreRefused() {
        val whole = set(1.0, 0x80, 0x15 to ByteArray(500)) + set(3.0, 0x80, 0x15 to ByteArray(500))
        assertEquals(listOf(1000L), repack(whole.copyOf(whole.size - 20)).blocks.map { it.first })
        assertEquals(listOf(1000L, 3000L), repack(whole + "trailing rubbish after it".toByteArray()).blocks.map { it.first })
        for (wrong in listOf(ByteArray(0), "1\n00:00:01,000 --> 00:00:02,000\nText\n".toByteArray(), segment(1.0, 0x80, ByteArray(0))))
            assertThrows(IllegalArgumentException::class.java) { repack(wrong) }
        assertThrows(IllegalStateException::class.java) {
            RandomAccessFile(folder.newFile(), "rw").use { PictureSubtitles.repack(whole.inputStream(), it) { true } }
        }
    }

    private val released = ArrayList<String>()
    private fun sources(): SubtitleTextSources {
        val pairs = File(folder.root, "pairs")
        return SubtitleTextSources { listOf() }.apply {
            usePictures(PictureSubtitles(pairs) { fill ->
                val file = folder.newFile()
                RandomAccessFile(file, "rw").use(fill)
                SubtitleTextSources.Descriptor(file.path) { released.add(file.path) }
            })
        }
    }

    @Test fun supIsServedFromItsOwnFileAndHasNoTextToReencode() {
        val film = File(folder.root, "film.SUP").apply { writeBytes(set(1.0, 0x80)) }
        val sources = sources()
        val track = sources.prepare(SidecarSubtitles.Track(film.path, "film.SUP", "en"))
        assertNotEquals(film.path, track.location)
        assertEquals("film.SUP" to "en", track.title to track.language)
        assertNull(sources.get(track.location))
        sources.release(track.location)
        assertEquals(listOf(track.location), released)
        val again = sources.prepare(SidecarSubtitles.Track(film.path, "film.SUP"))
        sources.close()
        assertEquals("Closing the film frees what it still holds", again.location, released.last())
    }

    @Test fun anIndexIsGivenWithItsPicturesAndCopiesGoWithTheFilm() {
        val home = folder.newFolder("films"); val away = folder.newFolder("away")
        fun file(at: File, name: String, text: ByteArray) = File(at, name).apply { writeBytes(text) }
        val pack = byteArrayOf(0, 0, 1, 0xBA.toByte(), 1, 2, 3)
        val index = file(home, "film.idx", "# VobSub index file".toByteArray())
        val pictures = file(home, "film.sub", pack)
        fun track(file: File) = SidecarSubtitles.Track(file.path, file.name)
        sources().use { sources ->
            assertEquals("Side by side on this headset they are used where they are", index.path, sources.prepare(track(index)) { track(pictures) }.location)
            assertEquals("A search can find the SUB instead", index.path, sources.prepare(track(pictures)) { track(index) }.location)
            val apart = sources.prepare(track(index)) { track(file(away, "film.sub", pack)) }.location
            assertNotEquals(index.path, apart)
            assertArrayEquals(index.readBytes(), File(apart).readBytes())
            assertArrayEquals(pack, File(apart.dropLast(3) + "sub").readBytes())
            sources.release(apart)
            assertFalse(File(apart).exists() || File(apart.dropLast(3) + "sub").exists())
            assertThrows("Half of a pair", IllegalStateException::class.java) { sources.prepare(track(index)) }
            assertTrue("The user's own files stay", index.exists() && pictures.exists())
            // A SUB with text in it is text as before.
            val text = sources.prepare(track(file(home, "text.sub", "{25}{50}Hello".toByteArray()))) { error("Not asked for") }
            assertNotNull(sources.get(text.location))
        }
    }

    @Test fun filesFromTheNetworkComeThroughTheAppsOwnServer() {
        fun published(bytes: ByteArray) = object : StreamSource {
            override val size = bytes.size.toLong()
            override fun open() = object : StreamSource.Reader {
                override fun read(offset: Long, buffer: ByteArray, length: Int): Int {
                    val count = minOf(length, bytes.size - offset.toInt())
                    if (count <= 0) return -1
                    bytes.copyInto(buffer, 0, offset.toInt(), offset.toInt() + count)
                    return count
                }
                override fun close() {}
            }
        }
        val film = set(1.0, 0x80, 0x15 to ByteArray(60_000)) + set(3.0, 0x80, 0x15 to ByteArray(60_000))
        val index = "# VobSub index file".toByteArray()
        val pictures = byteArrayOf(0, 0, 1, 0xBA.toByte()) + ByteArray(200_000) { it.toByte() }
        LocalStreamServer().use { server -> sources().use { sources ->
            fun track(name: String, bytes: ByteArray) = SidecarSubtitles.Track(server.publish(published(bytes), name), name)
            val here = folder.newFile("here.sup").apply { writeBytes(film) }
            assertArrayEquals(File(sources.prepare(SidecarSubtitles.Track(here.path, here.name)).location).readBytes(),
                File(sources.prepare(track("影片 #1.SUP", film)).location).readBytes())
            val pair = sources.prepare(track("film.idx", index)) { track("film.sub", pictures) }.location
            assertArrayEquals(index, File(pair).readBytes())
            assertArrayEquals(pictures, File(pair.dropLast(3) + "sub").readBytes())
        } }
    }

    @Test fun aCopyThatFailsHalfWayLeavesNothingBehind() {
        val index = folder.newFile("film.idx").apply { writeText("# VobSub index file") }
        sources().use { sources ->
            assertThrows(Exception::class.java) {
                sources.prepare(SidecarSubtitles.Track(index.path, "film.idx")) { SidecarSubtitles.Track(File(folder.root, "gone.sub").path, "film.sub") }
            }
        }
        assertEquals(0, File(folder.root, "pairs").list()?.size ?: 0)
    }
}
