package org.vrpassthroughplayer.plugin

import java.io.IOException
import java.util.concurrent.Executors
import java.util.concurrent.locks.ReentrantLock
import kotlin.concurrent.withLock

/** For a source that answers one request at a time (SMB): each read waits out a round trip, 13 to 27 ms on a headset's
 * Wi-Fi, so 64 KiB at a time come to 2 to 4 MB/s of a recording that needs 25. A reader that moves on through the file
 * is kept [lanes] blocks ahead, each asked for on a handle of its own. One that jumps about asks for little.
 * The SMB client splits every read into requests of at most 64,866 bytes, one after the other: what counts is how many
 * blocks are on their way at once, not how large they are, and 64 KiB take two round trips where 60 KiB take one.
 * Three blocks of 1 MiB still came to 10 MB/s at 13 ms and 5 at 30 ms. */
internal class ReadAheadSource(private val source: StreamSource, private val blockBytes: Int = 4 * REQUEST_BYTES,
                               private val lanes: Int = 12, private val firstBytes: Int = blockBytes) : StreamSource by source {
    init { require(lanes in 1..16 && firstBytes in 1..blockBytes) }
    override val requestPerRead get() = false
    override fun fork(): StreamSource? = source.fork()?.let { ReadAheadSource(it, blockBytes, lanes, firstBytes) }
    override fun openAudio(): StreamSource.Reader = open()
    override fun open(): StreamSource.Reader = Reader()

    private class Block(val start: Long, val wanted: Int, val bytes: ByteArray) {
        var filled = 0
        var done = false
        var dropped = false
        var error: Exception? = null
        val end get() = start + wanted
    }

    private inner class Reader : BoundedStreamReader {
        private val lock = ReentrantLock()
        private val arrived = lock.newCondition()
        private val blocks = ArrayDeque<Block>()
        private val idle = ArrayList<StreamSource.Reader>()
        private val spare = ArrayList<ByteArray>()
        private var from = -1L // where this run through the file began
        private var next = 0L
        private var last = size // what lies past the end of a request is another reader's
        private var closed = false
        override fun setRangeEnd(endInclusive: Long) = lock.withLock { last = minOf(size, endInclusive + 1) }

        override fun read(offset: Long, buffer: ByteArray, length: Int): Int {
            require(offset in 0 until size && length in 1..buffer.size)
            try { lock.lockInterruptibly() } catch (_: InterruptedException) { throw cancelled() }
            try {
                if (closed) throw cancelled()
                while (blocks.firstOrNull()?.let { it.end <= offset } == true) drop(blocks.removeFirst())
                val held = blocks.firstOrNull()
                // With nothing held, a read where the last block ended goes on with the same run.
                if (if (held != null) offset < held.start else from < 0 || offset != next) {
                    clear(); from = offset; next = offset
                }
                fill(offset)
                val block = blocks.first()
                while (!closed && !block.done && block.start + block.filled <= offset) {
                    try { arrived.await() } catch (_: InterruptedException) { throw cancelled() }
                }
                if (closed) throw cancelled()
                val at = (offset - block.start).toInt()
                val count = minOf(length, block.filled - at)
                if (count <= 0) { // the block failed, or its file ended early
                    val error = block.error ?: IOException("Upstream stream ended before the requested range")
                    clear()
                    throw error
                }
                block.bytes.copyInto(buffer, 0, at, at + count)
                return count
            } finally { lock.unlock() }
        }
        private fun cancelled(): IOException {
            if (Thread.interrupted()) Thread.currentThread().interrupt()
            return IOException("Request cancelled")
        }
        /** Caller holds the lock. Ahead only once a whole first block was used, and further the longer the run is: a
         * jump may be for a few bytes. */
        private fun fill(offset: Long) {
            val used = offset - from
            val running = used >= firstBytes
            val most = if (running) minOf(lanes.toLong(), 2 * used / firstBytes).toInt() else 1
            while (!closed && next < maxOf(last, offset + 1) && blocks.size < most) {
                val bytes = spare.removeLastOrNull() ?: ByteArray(blockBytes)
                val block = Block(next, minOf(size - next, (if (running) blockBytes else firstBytes).toLong()).toInt(), bytes)
                blocks.addLast(block); next = block.end
                workers.execute { load(block) }
            }
        }
        private fun load(block: Block) {
            var lane: StreamSource.Reader? = null
            try {
                lane = lock.withLock { if (closed || block.dropped) return else idle.removeLastOrNull() } ?: source.open()
                var part: ByteArray? = null
                while (block.filled < block.wanted) {
                    val left = minOf(block.wanted - block.filled, REQUEST_BYTES) // hand on each request's bytes as they come
                    val into = if (block.filled == 0) block.bytes else part ?: ByteArray(left).also { part = it }
                    val count = lane.read(block.start + block.filled, into, left)
                    if (count <= 0) break
                    lock.withLock {
                        if (into !== block.bytes) into.copyInto(block.bytes, block.filled, 0, count)
                        block.filled += count
                        arrived.signalAll()
                        if (closed || block.dropped) return
                    }
                }
            } catch (error: Exception) {
                block.error = error
                lane?.let { runCatching { it.close() } }; lane = null
            } finally {
                val unwanted = lock.withLock {
                    block.done = true
                    if (block.dropped) keep(block.bytes)
                    arrived.signalAll()
                    lane?.takeUnless { !closed && idle.size < lanes && idle.add(it) }
                }
                unwanted?.let { runCatching { it.close() } }
            }
        }
        private fun keep(bytes: ByteArray) { if (!closed && spare.size < lanes) spare.add(bytes) }
        private fun drop(block: Block) { block.dropped = true; if (block.done) keep(block.bytes) }
        private fun clear() { while (blocks.isNotEmpty()) drop(blocks.removeFirst()) }
        override fun close() {
            val open = lock.withLock {
                closed = true; clear(); spare.clear(); arrived.signalAll()
                idle.toList().also { idle.clear() }
            }
            open.forEach { runCatching { it.close() } }
        }
    }
    private companion object {
        const val REQUEST_BYTES = 60 * 1024
        val workers = Executors.newCachedThreadPool { Thread(it, "QuestReadAhead").apply { isDaemon = true } }
    }
}
