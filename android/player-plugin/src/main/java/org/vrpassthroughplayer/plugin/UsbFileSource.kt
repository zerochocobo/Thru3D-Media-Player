package org.vrpassthroughplayer.plugin

import java.io.IOException
import java.util.concurrent.atomic.AtomicBoolean

/** One mounted volume as a file reader sees it, and how to get it again after the disk dropped off this app. */
internal interface UsbMounts {
    interface Mount {
        fun open(): Long
        fun size(file: Long): Long
        fun read(file: Long, offset: Long, buffer: ByteArray, length: Int): Int
        fun close(file: Long)
        /** Safe to call more than once. */
        fun release()
    }
    fun mount(): Mount
    /** True when [stale] failed because a transfer was lost and the disk answers again, over a new connection
     *  if need be; false when the failure was something else. Throws the reason when it stays away. */
    fun reconnect(stale: Mount): Boolean
}

/** A file on a USB disk. The connection can end while the disk stays plugged in, and every read after that
 *  failed until it was plugged in again: a read that fails so is repeated once on a new one. */
internal class UsbFileSource(private val disk: UsbMounts) : StreamSource {
    private val closed = AtomicBoolean()
    private val lock = Any()
    @Volatile private var mounted: UsbMounts.Mount
    override val size: Long

    init {
        var mount = disk.mount()
        try {
            size = try { length(mount) } catch (error: Exception) {
                if (!disk.reconnect(mount)) throw error
                mount.release(); mount = disk.mount(); length(mount)
            }
        } catch (error: Exception) { mount.release(); throw error }
        mounted = mount
    }

    private fun length(mount: UsbMounts.Mount): Long {
        val file = mount.open()
        try { return mount.size(file) } finally { mount.close(file) }
    }

    private fun renewed(stale: UsbMounts.Mount): UsbMounts.Mount = synchronized(lock) {
        if (mounted !== stale) return mounted
        val next = disk.mount()
        try {
            // The volume's serial already matched; a file of another length is not the one being read.
            if (length(next) != size) throw IOException("USB storage unavailable")
            stale.release(); mounted = next
            if (closed.get()) throw IOException("USB access stopped")
        } catch (error: Exception) { next.release(); throw error }
        next
    }

    private fun <T> attempt(mount: UsbMounts.Mount, work: (UsbMounts.Mount) -> T): T {
        check(!closed.get()) { "USB access stopped" }
        return try { work(mount) } catch (error: Exception) {
            if (closed.get() || !disk.reconnect(mount)) throw error
            work(renewed(mount))
        }
    }

    override fun open(): StreamSource.Reader = FileReader()

    private inner class FileReader : StreamSource.Reader {
        @Volatile private var mount = mounted
        @Volatile private var file = 0L
        @Volatile private var done = false
        init { attempt(mount, ::use) }
        private fun use(next: UsbMounts.Mount) {
            file = next.open(); mount = next
            if (done) { next.close(file); throw IOException("USB access stopped") }
        }
        override fun read(offset: Long, buffer: ByteArray, length: Int): Int = attempt(mount) { current ->
            if (current !== mount) use(current)
            current.read(file, offset, buffer, length)
        }
        override fun close() { done = true; mount.close(file) }
    }

    override fun close() { if (closed.compareAndSet(false, true)) mounted.release() }
}
