package org.vrpassthroughplayer.plugin

import java.io.IOException
import java.io.RandomAccessFile

/** A disc image from the system file picker: whether disc readers may open it under a handle of their own. */
internal object DiscDescriptor {
    /** The kernel checks the file's permissions again on /proc/self/fd, where the picker's grant does not count. */
    fun reopens(fd: Int, path: (Int) -> String = { "/proc/self/fd/$it" }): Boolean =
        try { RandomAccessFile(path(fd), "r").close(); true } catch (_: IOException) { false } catch (_: SecurityException) { false }

    /** The disc preflight's EACCES. A drive's or server's refusal has a code of its own. */
    fun refused(message: String): Boolean = message.startsWith("Disc preflight -13") && message.getOrNull(18)?.isDigit() != true
}
