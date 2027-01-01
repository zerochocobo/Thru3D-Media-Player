package org.vrpassthroughplayer.plugin

import java.io.BufferedInputStream
import java.io.BufferedOutputStream
import java.io.ByteArrayOutputStream
import java.io.DataInputStream
import java.io.EOFException
import java.io.File
import java.io.FileOutputStream
import java.io.InputStream
import java.io.RandomAccessFile
import java.util.UUID

/** Picture subtitles beside a film, SUP and IDX with its SUB, in a form mpv can jump in. They run to tens of
 *  megabytes, so nothing here holds a whole file, and nobody reads one before it is wanted.
 *  [pairs] keeps copies of IDX and SUB files that are not on this headset; [hidden] makes a file without a name. */
internal class PictureSubtitles(private val pairs: File,
                                private val hidden: ((RandomAccessFile) -> Unit) -> SubtitleTextSources.Descriptor) {

    fun sup(location: String, stopped: () -> Boolean): SubtitleTextSources.Descriptor =
        hidden { output -> SubtitleTextSources.stream(location, MAX_BYTES).use { repack(it, output, stopped) } }

    /** mpv looks for the pictures beside the index, under the same name. */
    fun pair(index: String, pictures: String, stopped: () -> Boolean): SubtitleTextSources.Descriptor {
        if ("://" !in index && pictures == index.dropLast(3) + if (index.endsWith("IDX")) "SUB" else "sub")
            return SubtitleTextSources.Descriptor(index) {}
        check(pairs.isDirectory || pairs.mkdirs())
        // Left by a run that ended early. A film still playing has its files open and keeps them.
        val old = System.currentTimeMillis() - 12 * 3600_000L
        pairs.listFiles()?.filter { it.lastModified() < old }?.forEach { it.delete() }
        val name = UUID.randomUUID().toString()
        val files = listOf(File(pairs, "$name.idx"), File(pairs, "$name.sub"))
        try {
            copy(index, files[0], 4L * 1024 * 1024, stopped)
            copy(pictures, files[1], MAX_BYTES, stopped)
        } catch (error: Exception) { files.forEach { it.delete() }; throw error }
        return SubtitleTextSources.Descriptor(files[0].path) { files.forEach { it.delete() } }
    }

    private fun copy(location: String, file: File, limit: Long, stopped: () -> Boolean) =
        SubtitleTextSources.stream(location, limit).use { input ->
            file.outputStream().use { output ->
                val buffer = ByteArray(1 shl 16)
                var total = 0L
                while (true) {
                    check(!stopped())
                    val count = input.read(buffer)
                    if (count < 0) break
                    total += count
                    require(total <= limit)
                    output.write(buffer, 0, count)
                }
                require(total > 0)
            }
        }

    companion object {
        /** What a list shows. A SUB of pictures is known by its IDX, or by what is in it. */
        val extensions = setOf("sup", "idx")
        const val MAX_BYTES = 256L * 1024 * 1024
        private const val INDEX_ROOM = 96
        private const val MAX_SET = 16 * 1024 * 1024

        /** The SUB of a DVD begins with an MPEG pack; a text SUB never does. */
        fun binarySub(location: String): Boolean = SubtitleTextSources.stream(location, MAX_BYTES).use { input ->
            val head = ByteArray(4)
            runCatching { DataInputStream(input).readFully(head) }.isSuccess && head.contentEquals(byteArrayOf(0, 0, 1, 0xBA.toByte()))
        }

        /** SUP as Matroska, its segments unchanged. FFmpeg hands out every segment of a SUP as a packet of its own,
         *  each a key frame at the same time, so a jump lands behind the picture and nothing shows before the next
         *  line. Here a display set is one block, and the index points at the sets a decoder can start from. */
        fun repack(input: InputStream, output: RandomAccessFile, stopped: () -> Boolean = { false }) {
            val source = DataInputStream(BufferedInputStream(input, 1 shl 16))
            val sink = BufferedOutputStream(FileOutputStream(output.fd), 1 shl 16) // not closed: the file stays open
            val head = element(0x1A45DFA3, number(0x4286, 1) + number(0x42F7, 1) + number(0x42F2, 4) + number(0x42F3, 8) +
                element(0x4282, "matroska".toByteArray()) + number(0x4287, 4) + number(0x4285, 2))
            val about = element(0x1549A966, number(0x2AD7B1, 1_000_000) + element(0x4D80, "Thru3D".toByteArray()) + element(0x5741, "Thru3D".toByteArray())) +
                element(0x1654AE6B, element(0xAE, number(0xD7, 1) + number(0x73C5, 1) + number(0x83, 17) + number(0x9C, 0) + element(0x86, "S_HDMV/PGS".toByteArray())))
            sink.write(head); sink.write(id(0x18538067)); sink.write(size(0))
            sink.write(ByteArray(INDEX_ROOM)); sink.write(about)
            val start = head.size + 12L
            var at = (INDEX_ROOM + about.size).toLong() // from the start of the segment, as the index counts
            val cues = ByteArrayOutputStream()
            val set = ByteArrayOutputStream()
            val header = ByteArray(13)
            var open = false
            var epoch = false
            var time = 0L
            var total = 0L
            var found = false
            while (true) {
                check(!stopped())
                val body = try {
                    source.readFully(header)
                    if (header[0] != 'P'.code.toByte() || header[1] != 'G'.code.toByte()) break
                    ByteArray(short(header, 11)).also(source::readFully)
                } catch (_: EOFException) { break } // A cut-off file keeps what came before.
                total += header.size + body.size
                require(total <= MAX_BYTES)
                val kind = header[10].toInt() and 0xFF
                if (kind == 0x16) { // what is on screen from now on
                    set.reset(); open = true
                    time = ((short(header, 2).toLong() shl 16 or short(header, 4).toLong()) + 45) / 90
                    epoch = !found || (body.size > 7 && body[7].toInt() != 0)
                }
                if (!open) continue
                require(set.size() + body.size <= MAX_SET)
                set.write(header, 10, 3); set.write(body)
                if (kind != 0x80) continue
                open = false; found = true
                if (epoch) cues.write(element(0xBB, number(0xB3, time) + element(0xB7, number(0xF7, 1) + number(0xF1, at))))
                val cluster = element(0x1F43B675, number(0xE7, time) +
                    element(0xA3, byteArrayOf(0x81.toByte(), 0, 0, if (epoch) 0x80.toByte() else 0) + set.toByteArray()))
                sink.write(cluster)
                at += cluster.size
            }
            require(found) { "No picture subtitles in this file" }
            val index = element(0x1C53BB6B, cues.toByteArray())
            sink.write(index); sink.flush()
            output.seek(head.size + 4L); output.write(size(at + index.size))
            val seek = element(0x114D9B74, element(0x4DBB, element(0x53AB, id(0x1C53BB6B)) + element(0x53AC, long(at))))
            val room = INDEX_ROOM - seek.size - 9
            output.seek(start); output.write(seek + id(0xEC) + size(room.toLong()) + ByteArray(room))
        }

        private fun short(bytes: ByteArray, at: Int) = (bytes[at].toInt() and 0xFF shl 8) or (bytes[at + 1].toInt() and 0xFF)
        private fun long(value: Long) = ByteArray(8) { (value shr (56 - 8 * it)).toByte() }
        private fun size(value: Long) = long(value or (1L shl 56))
        private fun id(value: Long) = long(value).dropWhile { it == 0.toByte() }.toByteArray()
        private fun element(name: Long, data: ByteArray) = id(name) + size(data.size.toLong()) + data
        private fun number(name: Long, value: Long) = element(name, if (value == 0L) byteArrayOf(0) else id(value))
    }
}
