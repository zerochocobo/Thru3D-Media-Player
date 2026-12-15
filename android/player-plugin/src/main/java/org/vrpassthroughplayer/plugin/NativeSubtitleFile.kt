package org.vrpassthroughplayer.plugin

import android.os.Build
import android.os.ParcelFileDescriptor
import android.system.Os
import android.system.OsConstants
import java.io.File

/** A proxied mpv instance applies its proxy to every HTTP track, including later sub-add
 * commands. Give it a seekable local file and keep a read-only descriptor for narration.
 * Both readers reopen /proc/self/fd independently. No named file contains subtitle data. */
internal object NativeSubtitleFile {
    fun open(cacheDir: File, bytes: ByteArray): SubtitleTextSources.Descriptor {
        val write = if (Build.VERSION.SDK_INT >= 30) {
            runCatching { Os.memfd_create("subtitles", OsConstants.MFD_CLOEXEC) }.getOrNull()
        } else null
        val fd = write ?: run {
            val file = File.createTempFile("track-", ".tmp", cacheDir)
            val opened = try { Os.open(file.path, OsConstants.O_RDWR or OsConstants.O_CLOEXEC, 0) }
                catch (e: Exception) { file.delete(); throw e }
            if (!file.delete()) { Os.close(opened); error("Cannot unlink subtitle file") }
            opened
        }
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
