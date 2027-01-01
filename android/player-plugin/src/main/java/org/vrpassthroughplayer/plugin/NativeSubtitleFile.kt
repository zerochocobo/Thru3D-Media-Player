package org.vrpassthroughplayer.plugin

import android.os.ParcelFileDescriptor
import android.system.Os
import android.system.OsConstants
import java.io.File
import java.io.RandomAccessFile

/** A proxied mpv instance applies its proxy to every HTTP track, including later sub-add
 * commands. Give it a seekable local file and keep a read-only descriptor for narration.
 * Both readers reopen /proc/self/fd independently. No named file contains subtitle data. */
internal object NativeSubtitleFile {
    /** As [open], for what is too large to hold in memory. */
    fun write(cacheDir: File, fill: (RandomAccessFile) -> Unit): SubtitleTextSources.Descriptor {
        val file = File.createTempFile("track-", ".tmp", cacheDir)
        val output = try { RandomAccessFile(file, "rw") } catch (e: Exception) { file.delete(); throw e }
        return output.use {
            check(file.delete()) { "Cannot unlink subtitle file" }
            fill(it)
            val reader = ParcelFileDescriptor.dup(it.fd).use { copy ->
                ParcelFileDescriptor.open(File("/proc/self/fd/${copy.fd}"), ParcelFileDescriptor.MODE_READ_ONLY)
            }
            SubtitleTextSources.Descriptor("/proc/self/fd/${reader.fd}", reader)
        }
    }
    fun pictures(cacheDir: File) = PictureSubtitles(File(cacheDir, "picture-subtitles")) { write(cacheDir, it) }

    fun open(cacheDir: File, bytes: ByteArray): SubtitleTextSources.Descriptor {
        // Not a memfd: SELinux lets an app create one but not open it again (EACCES on a Quest 3).
        val file = File.createTempFile("track-", ".tmp", cacheDir)
        val fd = try { Os.open(file.path, OsConstants.O_RDWR or OsConstants.O_CLOEXEC, 0) }
            catch (e: Exception) { file.delete(); throw e }
        if (!file.delete()) { Os.close(fd); error("Cannot unlink subtitle file") }
        try {
            var offset = 0
            while (offset < bytes.size) {
                val n = Os.write(fd, bytes, offset, bytes.size - offset)
                check(n > 0)
                offset += n
            }
            val reader = ParcelFileDescriptor.dup(fd).use {
                ParcelFileDescriptor.open(File("/proc/self/fd/${it.fd}"), ParcelFileDescriptor.MODE_READ_ONLY)
            }
            return SubtitleTextSources.Descriptor("/proc/self/fd/${reader.fd}", reader)
        } finally { Os.close(fd) }
    }
}
