package org.vrpassthroughplayer.plugin

import java.io.IOException
import java.util.concurrent.Callable
import java.util.concurrent.ExecutionException
import java.util.concurrent.Executors

/** A BDMV folder as one Blu-ray image. Opening a disc reads every playlist and clip info, a
 * hundred small files on many discs, so those are fetched together up front (a few at a time)
 * and remembered for the next open; clips and menu sounds are read on demand as for a DVD. */
internal object BlurayFolderSource {
    /** Diagnostics sink (logcat on the headset). The Windows player compiles this file without Android. */
    @Volatile var log: (String) -> Unit = {}
    private const val PARALLEL = 4
    private const val SMALL_LIMIT = 4L shl 20
    private const val MEMORY_LIMIT = 32L shl 20

    private val memory = object : LinkedHashMap<String, ByteArray>(64, .75f, true) {
        var bytes = 0L
        override fun removeEldestEntry(eldest: MutableMap.MutableEntry<String, ByteArray>): Boolean =
            (bytes > MEMORY_LIMIT).also { if (it) bytes -= eldest.value.size }
    }
    private fun recall(key: String) = synchronized(memory) { memory[key] }
    private fun keep(key: String, data: ByteArray) = synchronized(memory) {
        memory.put(key, data)?.let { memory.bytes -= it.size }
        memory.bytes += data.size
    }
    fun clear() = synchronized(memory) { memory.clear(); memory.bytes = 0 }

    /** [scope] separates origins and accounts in the small-file memory; it is never stored as text. */
    fun of(folder: BlurayFolderImage.Folder, scope: String): DvdFolderSource {
        val selection = BlurayFolderImage.select(folder)
        if (selection.copies.isNotEmpty()) log("Blu-ray folder: read from BACKUP ${selection.copies.joinToString(",")}")
        val entries = selection.entries
        val content = HashMap<String, ByteArray>()
        val wanted = entries.filter(::prefetched)
        wanted.firstOrNull { it.size > SMALL_LIMIT }?.let { throw BlurayFolderImage.Incomplete(it.path) }
        val missing = ArrayList<BlurayFolderImage.Entry>()
        for (entry in wanted) recall(key(scope, entry))?.let { content[entry.path] = it } ?: missing.add(entry)
        if (missing.isNotEmpty()) {
            val pool = Executors.newFixedThreadPool(minOf(PARALLEL, missing.size))
            try {
                val jobs = missing.map { entry -> entry to pool.submit(Callable { fetch(folder, entry) }) }
                for ((entry, job) in jobs) {
                    val data = try { job.get() } catch (error: ExecutionException) { throw error.cause ?: error }
                    content[entry.path] = data
                    keep(key(scope, entry), data)
                }
            } finally { pool.shutdownNow() }
        }
        val stereo = BlurayFolderImage.stereo(entries, content) { BlurayFolderImage.ssif(folder, selection) }
        val views = stereo.flatMap { it.views() }
        BlurayFolderImage.verify(entries.filter { entry -> views.none { it.path == entry.path } } + views, content)
        val origins = (entries + stereo.mapNotNull { it.ssif }).associate { it.path to it.origin }
        return DvdFolderSource(BlurayFolderImage.layout(entries, stereo)) { path ->
            content[path]?.let { Bytes(it) } ?: folder.open(origins.getValue(path))
        }
    }

    private fun prefetched(entry: BlurayFolderImage.Entry) = !entry.path.startsWith("STREAM/") && !entry.path.startsWith("AUXDATA/")
    private fun key(scope: String, entry: BlurayFolderImage.Entry) =
        IsoMetadataMemory.key("bd-folder", scope, entry.origin, entry.size)

    /** A disc has a hundred small files or more; one failed request is asked again once, not the whole disc. */
    private fun fetch(folder: BlurayFolderImage.Folder, entry: BlurayFolderImage.Entry): ByteArray =
        try { read(folder.open(entry.origin), entry.size) }
        catch (error: Exception) {
            if (error is InterruptedException || Thread.currentThread().isInterrupted) throw error
            read(folder.open(entry.origin), entry.size)
        }

    private fun read(source: StreamSource, size: Long): ByteArray = source.use {
        if (it.size != size) throw IOException("Blu-ray folder changed")
        val data = ByteArray(size.toInt())
        it.open().use { reader ->
            var at = 0
            while (at < data.size) {
                val chunk = ByteArray(data.size - at)
                val n = reader.read(at.toLong(), chunk, chunk.size)
                if (n !in 1..chunk.size) throw IOException("Invalid Blu-ray folder read")
                chunk.copyInto(data, at, 0, n); at += n
            }
        }
        data
    }

    private class Bytes(private val data: ByteArray) : StreamSource {
        override val size = data.size.toLong()
        override fun open(): StreamSource.Reader = object : StreamSource.Reader {
            override fun read(offset: Long, buffer: ByteArray, length: Int): Int {
                require(offset >= 0 && length in 1..buffer.size)
                if (offset >= data.size) return -1
                val count = minOf(length.toLong(), data.size - offset).toInt()
                data.copyInto(buffer, 0, offset.toInt(), offset.toInt() + count)
                return count
            }
            override fun close() {}
        }
    }
}
