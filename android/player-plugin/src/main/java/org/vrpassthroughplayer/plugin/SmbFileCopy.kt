package org.vrpassthroughplayer.plugin

import org.codelibs.jcifs.smb.CIFSContext
import java.io.DataInputStream
import java.io.OutputStream
import java.util.UUID

/** Only publish a complete file. SMB2 rename must reject a name taken mid-copy. */
internal object SmbFileCopy {
    class Unconfirmed(cause: Exception) : java.io.IOException(cause)
    fun createFolder(context: CIFSContext, host: String, path: String, name: String, checkActive: () -> Unit): String {
        require(LocalFileCopy.validPath(path, true) && ('/' in host || path != "/"))
        require(LocalFileCopy.validFolderName(name, true))
        val location = "smb://$host" + path.trimEnd('/') + "/" + name + "/"
        checkActive()
        SmbClientPolicy.file(location, context).use {
            if (it.exists()) return "exists"
            checkActive()
            it.mkdir()
        }
        checkActive()
        return SmbClientPolicy.file(location, context).use {
            if (it.isDirectory && it.attributes and 0x400 == 0) "created" else "check"
        }
    }

    /** [replace] is the size of a file the caller left under this name: that file alone gives way (SMB2 and later). */
    fun run(context: CIFSContext, host: String, path: String, input: CopyInput,
            checkActive: () -> Unit, progress: (Int) -> Unit, replace: Long = -1): String {
        require(LocalFileCopy.validPath(path, true) && ('/' in host || path != "/"))
        require(LocalFileCopy.validPath("/" + input.file.name, true))
        val directory = "smb://$host" + path.trimEnd('/') + "/"
        val temporary = "thru3d-" + UUID.randomUUID() + ".part"
        fun child(name: String) = SmbClientPolicy.file(directory + name, context)
        fun ours(file: org.codelibs.jcifs.smb.impl.SmbFile) =
            replace > 0 && file.isFile && file.attributes and 0x400 == 0 && file.length() == replace
        checkActive()
        if (child(input.file.name).use { it.exists() && !ours(it) }) return "exists"
        if (!input.unchanged()) return "changed"
        child(temporary).use { it.createNewFile() }
        var committed = false
        try {
            child(temporary).use { temp ->
                temp.openOutputStream().use { output -> write(input, output, checkActive, progress) }
            }
            checkActive()
            if (!input.unchanged()) return "changed"
            child(temporary).use { temp ->
                check(temp.isFile && temp.length() == input.size)
                child(input.file.name).use { target ->
                    val taken = target.exists()
                    if (taken && !ours(target)) return "exists"
                    checkActive()
                    try {
                        temp.renameTo(target, taken)
                    } catch (error: Exception) {
                        if (taken && error.javaClass.simpleName == "SmbUnsupportedOperationException") return "exists"
                        // Some servers fail the final CLOSE on the old path after a successful
                        // rename. Never replay it. Only recover when the temp name is gone and
                        // every byte under the new name matches the still-unchanged source.
                        val verified = runCatching {
                            checkActive()
                            !child(temporary).use { it.exists() } && child(input.file.name).use { published ->
                                published.isFile && published.length() == input.size &&
                                    published.inputStream.use { matches(input, DataInputStream(it), checkActive) } &&
                                    child(input.file.name).use { it.length() == input.size }
                            }
                        }.getOrDefault(false)
                        if (!verified) throw Unconfirmed(error)
                        committed = true
                        return "copied"
                    }
                    committed = true
                }
            }
            try {
                return if (child(input.file.name).use { it.isFile && it.length() == input.size }) "copied" else "check"
            } catch (e: Exception) { throw Unconfirmed(e) }
        } finally {
            if (!committed) runCatching {
                child(temporary).use { if (it.isFile && it.attributes and 0x400 == 0) it.delete() }
            }
        }
    }

    private fun matches(input: CopyInput, remote: DataInputStream, checkActive: () -> Unit): Boolean {
        val original = ByteArray(256 * 1024)
        val copy = ByteArray(original.size)
        input.file.inputStream().use { stream ->
            while (true) {
                checkActive()
                val n = stream.read(original)
                if (n < 0) break
                remote.readFully(copy, 0, n)
                for (i in 0 until n) if (original[i] != copy[i]) return false
            }
        }
        return input.unchanged()
    }

    fun write(input: CopyInput, output: OutputStream, checkActive: () -> Unit, progress: (Int) -> Unit) {
        val buffer = ByteArray(256 * 1024)
        var sent = 0L
        input.file.inputStream().use { stream ->
            while (sent < input.size) {
                checkActive()
                val n = stream.read(buffer, 0, minOf(buffer.size.toLong(), input.size - sent).toInt())
                check(n > 0)
                output.write(buffer, 0, n)
                sent += n
                progress(minOf(99, (sent.toDouble() * 100 / input.size).toInt()))
            }
            check(stream.read() == -1)
        }
    }
}
