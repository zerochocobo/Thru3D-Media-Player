package org.vrpassthroughplayer.plugin

import java.io.File
import java.nio.ByteBuffer
import java.nio.channels.FileChannel
import java.nio.file.StandardOpenOption
import org.json.JSONObject

/** A BDMV folder as the disc image it was taken from. The reader of a 3D disc's second eye follows an
 * image's sectors, as on the headset. Over the network a DVD's folder is read the same way.
 * With "recover", what can still be played of an image that does not open as a disc; nothing when that is nothing. */
internal class WindowsDisc : AutoCloseable {
    private val server = LocalStreamServer()
    private var url = ""

    @Synchronized fun dispatch(q: JSONObject): JSONObject {
        if (url.isNotEmpty()) server.revoke(url)
        url = ""
        if (q.optBoolean("recover")) return recover(q)
        val folder = when {
            q.has("door") -> DriveDisc(q.getString("door"))
            q.has("tree") -> ServedDisc(q.getJSONObject("tree"), q.getString("base"), headers(q.optString("headers")))
            else -> files(q)
        }
        val image = try {
            if (q.optBoolean("dvd")) DvdFolderSource.of(folder.list("").orEmpty().filter { !it.folder }.map { it.name to it.size }, file = folder::open)
            else BlurayFolderSource.of(folder, "windows")
        } catch (_: DvdFolderImage.Incomplete) { return JSONObject().put("reason", "disc_incomplete") }
        catch (_: BlurayFolderImage.Incomplete) { return JSONObject().put("reason", "bluray_incomplete") }
        url = server.publish(image, "disc.iso")
        return JSONObject().put("url", url)
    }

    private fun files(q: JSONObject) = BlurayFolderImage.Files(File(q.getString("path"), BlurayFolderImage.FOLDER), ::OnDisk)

    private fun recover(q: JSONObject): JSONObject {
        val link = DiscLink(q.optString("url"), headers(q.optString("headers")), q.optString("route"))
        val image = when {
            q.has("url") -> DiscPart(q.getLong("size")) { link }
            File(q.getString("path")).isDirectory ->
                try { BlurayFolderSource.of(files(q), "windows") } catch (_: BlurayFolderImage.Incomplete) { return JSONObject() }
            else -> DiskImage(File(q.getString("path")))
        }
        val film = try { WindowsDiscRecovery.of(image) } catch (error: Exception) { image.close(); throw error }
        if (film == null) { image.close(); return JSONObject() }
        url = server.publish(film.source, "disc.m2ts")
        return JSONObject().put("url", url).put("size", film.source.size).put("stereo", film.stereo)
    }

    private fun headers(text: String) = text.split("\r\n").filter { ':' in it }.associate { it.substringBefore(':').trim() to it.substringAfter(':').trim() }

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
