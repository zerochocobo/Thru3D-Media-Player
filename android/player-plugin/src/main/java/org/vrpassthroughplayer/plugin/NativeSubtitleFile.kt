package org.vrpassthroughplayer.plugin

import android.os.ParcelFileDescriptor
import android.system.Os
import android.system.OsConstants
import java.io.File

/** A proxied mpv instance applies its proxy to every HTTP track, including later sub-add
 * commands. Give it a seekable local file and keep a read-only descriptor for narration.
 * Both readers reopen /proc/self/fd independently. No named file contains subtitle data. */
internal object NativeSubtitleFile {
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
