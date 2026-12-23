package org.vrpassthroughplayer.plugin

import java.io.File
import java.nio.ByteBuffer
import java.nio.channels.FileChannel
import java.nio.file.StandardOpenOption
import org.json.JSONObject

/** A BDMV folder as the disc image it was taken from. The reader of a 3D disc's second eye follows an
 * image's sectors, as on the headset. */
internal class WindowsDisc : AutoCloseable {
    private val server = LocalStreamServer()
    private var url = ""

    @Synchronized fun dispatch(q: JSONObject): JSONObject {
        if (url.isNotEmpty()) server.revoke(url)
        url = ""
        val folder = BlurayFolderImage.Files(File(q.getString("path"), BlurayFolderImage.FOLDER), ::OnDisk)
        url = server.publish(BlurayFolderSource.of(folder, "windows"), "disc.iso")
        return JSONObject().put("url", url)
    }

    override fun close() = server.close()

    private class OnDisk(file: File) : StreamSource {
        private val channel = FileChannel.open(file.toPath(), StandardOpenOption.READ)
        override val size: Long = channel.size()
        override fun open(): StreamSource.Reader = object : StreamSource.Reader {
            override fun read(offset: Long, buffer: ByteArray, length: Int) = channel.read(ByteBuffer.wrap(buffer, 0, length), offset)
            override fun close() {}
        }
        override fun close() = channel.close()
    }
}
