package org.vrpassthroughplayer.plugin

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.net.ServerSocket
import kotlin.concurrent.thread

class DiscVolumeCheckTest {
    private fun sector(id: String? = null) = ByteArray(2048).also { data ->
        if (id != null) { data[0] = 0; id.toByteArray(Charsets.ISO_8859_1).copyInto(data, 1); data[6] = 1 }
    }

    private fun image(vararg ids: String?): ByteArray {
        val data = ByteArray(16 * 2048 + ids.size * 2048)
        ids.forEachIndexed { index, id -> sector(id).copyInto(data, (16 + index) * 2048) }
        return data
    }

    @Test fun labelsUdfAndShortTail() {
        val data = sector("BEA01") + sector("NSR02") + sector("TEA01") + sector() + ByteArray(100)
        assertEquals(listOf("BEA01", "NSR02", "TEA01", "zero", "short"), DiscVolumeCheck.sectors(data))
        assertEquals(listOf("other"), DiscVolumeCheck.sectors(ByteArray(2048) { 7 }))
    }

    @Test fun recognisesArchivesRenamedAsImages() {
        assertEquals("zip", DiscVolumeCheck.head(byteArrayOf(0x50, 0x4b, 3, 4, 20)))
        assertEquals("rar", DiscVolumeCheck.head("Rar!\u001a".toByteArray(Charsets.ISO_8859_1)))
        assertEquals("7z", DiscVolumeCheck.head(byteArrayOf(0x37, 0x7a, 0xBC.toByte(), 0xAF.toByte(), 0x27)))
        assertEquals("zero", DiscVolumeCheck.head(ByteArray(2048)))
        assertEquals("empty", DiscVolumeCheck.head(ByteArray(0)))
    }

    @Test fun fileImageAndTruncatedCopy() {
        val dir = kotlin.io.path.createTempDirectory("disc-volume").toFile()
        try {
            val good = File(dir, "a.iso").apply { writeBytes(image("BEA01", "NSR03", "TEA01", null, null)) }
            val line = DiscVolumeCheck.inspect(good.path)
            assertTrue(line, line.contains("source=file size=${good.length()} head=zero/2048"))
            assertTrue(line, line.contains("vrs=16:BEA01,17:NSR03,18:TEA01,19:zero,20:zero vrs_bytes=10240/10240"))
            assertFalse(line, line.contains(good.name))
            val cut = File(dir, "b.iso").apply { writeBytes(good.readBytes().copyOf(32768)) }
            val truncated = DiscVolumeCheck.inspect(cut.path)
            assertTrue(truncated, truncated.contains("size=32768") && truncated.contains("vrs=none vrs_bytes=0/10240"))
            val missing = DiscVolumeCheck.inspect(File(dir, "gone.iso").path)
            assertTrue(missing, missing.contains("head_error=") && missing.contains("vrs_error="))
        } finally { dir.deleteRecursively() }
    }

    @Test fun namesWhatAnIsoWithoutADiscHolds() {
        val none = arrayOf<String?>(null, null, null, null, null)
        fun contents(head: ByteArray, volume: ByteArray = image(*none).copyOfRange(32768, 32768 + 10240), status: Int = 206) =
            DiscVolumeCheck.contents(DiscVolumeCheck.Read(head.copyOf(2048), status), DiscVolumeCheck.Read(volume, status))
        val other = ByteArray(2048) { (it * 7 + 3).toByte() }
        val mkv = byteArrayOf(0x1a, 0x45, 0xdf.toByte(), 0xa3.toByte())
        // Neither zeros nor an archive nor a film, and not one volume marker.
        assertEquals(DiscVolumeCheck.Contents.NOT_A_DISC, contents(other, ByteArray(10240) { 9 }))
        assertEquals(DiscVolumeCheck.Contents.NOT_A_DISC, contents("Rar!".toByteArray(), ByteArray(10240) { 9 }))
        assertEquals(DiscVolumeCheck.Contents.FILM, contents(mkv, ByteArray(10240) { 9 }))
        assertEquals(DiscVolumeCheck.Contents.FILM, contents(ByteArray(4) + "ftypisom".toByteArray(), ByteArray(10240) { 9 }))
        assertEquals(DiscVolumeCheck.Contents.BLANK, contents(ByteArray(0)))
        // A disc's own marker, a short file or a read that failed: the failure stays what it was.
        for (id in listOf("CD001", "BEA01", "NSR02", "NSR03"))
            assertEquals(id, DiscVolumeCheck.Contents.UNKNOWN, contents(mkv, image(null, id, null, null, null).copyOfRange(32768, 32768 + 10240)))
        assertEquals(DiscVolumeCheck.Contents.UNKNOWN, contents(other, ByteArray(4096) { 9 }))
        assertEquals(DiscVolumeCheck.Contents.UNKNOWN, contents(mkv, ByteArray(10240) { 9 }, 403))
        assertEquals(DiscVolumeCheck.Contents.UNKNOWN,
            DiscVolumeCheck.contents(DiscVolumeCheck.Read(ByteArray(0), error = "SocketTimeoutException"), DiscVolumeCheck.Read(ByteArray(10240) { 9 }, 206)))
        val dir = kotlin.io.path.createTempDirectory("disc-none").toFile()
        try {
            val film = File(dir, "film.iso").apply { writeBytes(mkv + ByteArray(50_000) { 5 }) }
            val (line, contents) = DiscVolumeCheck.examine(film.path)
            assertEquals(DiscVolumeCheck.Contents.FILM, contents); assertEquals(line, DiscVolumeCheck.inspect(film.path))
            assertEquals(DiscVolumeCheck.Contents.UNKNOWN, DiscVolumeCheck.examine(File(dir, "gone.iso").path).second)
        } finally { dir.deleteRecursively() }
    }

    @Test fun loopbackRangeReadsAndHidesTheAddress() {
        val body = image("BEA01", "NSR02", "TEA01", null, null)
        // Correct 206 ranges but the volume sectors zeroed: the cloud-reader case.
        val served = body.copyOf().also { ByteArray(10240).copyInto(it, 32768) }
        ServerSocket(0).use { server ->
            val worker = thread {
                repeat(2) {
                    server.accept().use { socket ->
                        val request = socket.getInputStream().bufferedReader().let { reader ->
                            generateSequence { reader.readLine()?.takeIf { it.isNotEmpty() } }.toList()
                        }
                        val range = request.first { it.startsWith("Range:", true) }.substringAfter("bytes=").split('-')
                        val start = range[0].toInt(); val end = minOf(range[1].toInt(), served.size - 1)
                        val out = socket.getOutputStream()
                        out.write(("HTTP/1.1 206 Partial Content\r\nContent-Length: ${end - start + 1}\r\n" +
                            "Content-Range: bytes $start-$end/${served.size}\r\nConnection: close\r\n\r\n").toByteArray())
                        out.write(served, start, end - start + 1); out.flush()
                    }
                }
            }
            val url = "http://127.0.0.1:${server.localPort}/secret/name.iso?token=x"
            val line = DiscVolumeCheck.inspect(url)
            worker.join(5000)
            assertTrue(line, line.contains("source=loopback size=${served.size}"))
            assertTrue(line, line.contains("vrs=16:zero,17:zero,18:zero,19:zero,20:zero vrs_bytes=10240/10240 vrs_status=206"))
            assertFalse(line, line.contains("secret") || line.contains("token") || line.contains("127.0.0.1"))
        }
    }
}
