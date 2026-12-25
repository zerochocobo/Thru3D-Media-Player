package org.vrpassthroughplayer.plugin

import java.io.File
import java.io.IOException
import java.nio.ByteBuffer
import java.nio.channels.FileChannel
import java.nio.file.StandardOpenOption

/** The film of a damaged Blu-ray image, for when no disc reader opened it. The headset's rules: only an image
 * whose volume record or navigation files are blank, and then its largest clip, with the second eye's clip of a
 * 3D disc. An encrypted disc, or one that fails for another reason, stays closed. */
internal object WindowsDiscRecovery {
    /** A drive that wakes up or a cloud takes seconds for each of about twenty places. */
    private const val PATIENCE_MS = 50000L

    /** Null leaves [image] open. The film closes it. */
    fun of(image: StreamSource): Film? = image.open().use { reader ->
        val read = { offset: Long, length: Int -> piece(image.size, reader, offset, length) }
        val end = System.nanoTime() + PATIENCE_MS * 1_000_000
        val late = { System.nanoTime() > end }
        if (!DiscNavigationCheck.walk(read, late).incomplete) return null
        val plan = DiscStreamRecovery.plan(read, late) ?: return null
        Film(RecoveredDiscSource(image, plan, image::close), plan.views != null)
    }
    class Film(val source: StreamSource, val stereo: Boolean)

    private fun piece(size: Long, reader: StreamSource.Reader, offset: Long, length: Int): DiscVolumeCheck.Read {
        val data = ByteArray(minOf(length.toLong(), size - offset).coerceAtLeast(0).toInt())
        val part = ByteArray(data.size)
        var done = 0
        try {
            while (done < data.size) {
                val n = reader.read(offset + done, part, data.size - done)
                if (n <= 0) throw IOException("Disc image ended early")
                part.copyInto(data, done, 0, n); done += n
            }
        } catch (error: IOException) { return DiscVolumeCheck.Read(ByteArray(0), total = size, error = error.javaClass.simpleName) }
        return DiscVolumeCheck.Read(data, total = size)
    }
}

/** An image on a drive or a share. Every reader opens it anew: a share that dropped ends only the reader it had. */
internal class DiskImage(private val file: File) : StreamSource {
    override val size: Long = file.length()
    override fun open(): StreamSource.Reader = object : StreamSource.Reader {
        private val channel = FileChannel.open(file.toPath(), StandardOpenOption.READ)
        override fun read(offset: Long, buffer: ByteArray, length: Int) = channel.read(ByteBuffer.wrap(buffer, 0, length), offset)
        override fun close() = channel.close()
    }
}
