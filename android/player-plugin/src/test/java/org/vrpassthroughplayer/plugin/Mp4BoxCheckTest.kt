package org.vrpassthroughplayer.plugin

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.net.ServerSocket
import kotlin.concurrent.thread

class Mp4BoxCheckTest {
    private fun box(name: String, size: Int, declared: Long = size.toLong()) = ByteArray(size).also {
        for (i in 0 until 4) it[i] = (declared shr (24 - 8 * i)).toByte()
        name.toByteArray(Charsets.ISO_8859_1).copyInto(it, 4)
        for (i in 8 until size) it[i] = 7
    }

    private fun memory(data: ByteArray): (Long, Int) -> DiscVolumeCheck.Read = { offset, length ->
        if (offset >= data.size) DiscVolumeCheck.Read(ByteArray(0), total = data.size.toLong())
        else DiscVolumeCheck.Read(data.copyOfRange(offset.toInt(), minOf(data.size, offset.toInt() + length)), total = data.size.toLong())
    }

    @Test fun onlyAFileThatIsNoDiscImageEitherCountsAsBlank() {
        val blank = Mp4BoxCheck.head("loopback", memory(ByteArray(100_000)))
        assertTrue(blank.line, blank.blank && blank.line.contains("kind=zero at_32768=zero zero_percent=100"))
        val disc = Mp4BoxCheck.head("file", memory(ByteArray(100_000).also { "\u0001CD001".toByteArray().copyInto(it, 32768) }))
        assertTrue(disc.line, !disc.blank && disc.line.contains("at_32768=data"))
        for (short in listOf(100, 4096, 10_000)) assertFalse(Mp4BoxCheck.head("file", memory(ByteArray(short))).blank)
        assertFalse(Mp4BoxCheck.head("http") { offset, length -> if (offset == 0L) DiscVolumeCheck.Read(ByteArray(length)) else DiscVolumeCheck.Read(ByteArray(0), error = "timeout") }.blank)
        assertFalse(Mp4BoxCheck.head("file", memory(ByteArray(100_000).also { it[4000] = 1 })).blank)
        // Space that was never written reads as FF there.
        fun ff(size: Int) = ByteArray(size) { 0xff.toByte() }
        val unwritten = Mp4BoxCheck.head("file", memory(ff(100_000)))
        assertTrue(unwritten.line, unwritten.blank && !unwritten.archive && unwritten.line.contains("kind=ff at_32768=ff zero_percent=0") && !unwritten.line.contains("hex="))
        assertFalse(Mp4BoxCheck.head("file", memory(ff(100_000).also { it.fill(0, 32768) })).blank)
        assertFalse(Mp4BoxCheck.head("file", memory(ff(100_000).also { it[40_000 - 4000] = 1 })).blank)
        for (short in listOf(100, 4096, 10_000)) assertFalse(Mp4BoxCheck.head("file", memory(ff(short))).blank)
        // An MP3 frame begins with FF too.
        assertFalse(Mp4BoxCheck.head("file", memory(ByteArray(100_000) { if (it % 418 == 0) 0xff.toByte() else 0x55 })).blank)
    }

    @Test fun anArchiveUnderAFilmsNameIsToldApart() {
        fun head(vararg start: Int) = Mp4BoxCheck.head("loopback", memory(ByteArray(100_000) { i -> if (i < start.size) start[i].toByte() else 7 }))
        for (archive in listOf(head(0x37, 0x7a, 0xbc, 0xaf, 0x27, 0x1c), head(0x50, 0x4b, 3, 4), head(0x52, 0x61, 0x72, 0x21), head(0x1f, 0x8b, 8)))
            assertTrue(archive.line, archive.archive && !archive.blank)
        for (other in listOf(head(0x1a, 0x45, 0xdf, 0xa3), head(0, 0, 1, 0xba), head(1, 2, 3, 4))) assertFalse(other.line, other.archive)
        assertFalse(Mp4BoxCheck.head("http") { _, _ -> DiscVolumeCheck.Read(ByteArray(0), 502, -1) }.archive)
    }

    @Test fun headNamesWhatAnUnrecognisedFileStartsWith() {
        val zero = Mp4BoxCheck.head("loopback", memory(ByteArray(10000))).line
        assertTrue(zero, zero.contains("source=loopback size=10000 read=4096 kind=zero at_32768=unread zero_percent=100") && !zero.contains("hex="))
        val rar = byteArrayOf(0x52, 0x61, 0x72, 0x21, 0x1a, 0x07, 0x01, 0x00) + ByteArray(100) { 5 }
        val line = Mp4BoxCheck.head("file", memory(rar)).line
        assertTrue(line, line.contains("kind=rar") && line.contains("hex=526172211a0701000505050505050505"))
        assertTrue(Mp4BoxCheck.head("file", memory(byteArrayOf(0x1a, 0x45, 0xdf.toByte(), 0xa3.toByte(), 1))).line.contains("kind=ebml"))
        val text = Mp4BoxCheck.head("http", memory("<html><body>secret page</body></html>".toByteArray())).line
        assertTrue(text, text.contains("kind=text") && !text.contains("hex=") && !text.contains("secret"))
        val failed = Mp4BoxCheck.head("http") { _, _ -> DiscVolumeCheck.Read(ByteArray(0), 502, -1) }.line
        assertTrue(failed, failed.contains("read=failed status=502"))
        assertTrue(Mp4BoxCheck.inspectHead("webvideo://x/y").line.startsWith("File head check unavailable"))
    }

    @Test fun completeFileHasItsIndexAtEitherEnd() {
        val tail = Mp4BoxCheck.walk("file", memory(box("ftyp", 32) + box("free", 8) + box("mdat", 4000) + box("moov", 600)))
        assertTrue(tail.line, tail.index && !tail.incomplete)
        assertTrue(tail.line, tail.line.contains("boxes=ftyp@0:32,free@32:8,mdat@40:4000,moov@4040:600 index=yes end=eof"))
        val front = Mp4BoxCheck.walk("file", memory(box("ftyp", 32) + box("moov", 600) + box("mdat", 4000)))
        assertTrue(front.line, front.index && !front.incomplete)
    }

    @Test fun zeroFilledTailIsAnIncompleteFile() {
        // the data ends, then zeros to the end of the file where the index should be.
        val result = Mp4BoxCheck.walk("loopback", memory(box("ftyp", 32) + box("mdat", 4000) + ByteArray(5000)))
        assertTrue(result.line, result.incomplete && !result.index)
        assertTrue(result.line, result.line.contains("zero@4032:to_end index=no end=zero_fill tail_zero_percent=100"))
        assertEquals("MP4 box check: source=loopback size=9032 boxes=ftyp@0:32,mdat@32:4000,zero@4032:to_end index=no end=zero_fill tail_zero_percent=100",
            result.line)
    }

    @Test fun truncatedAndIndexlessFilesAreIncomplete() {
        val cut = Mp4BoxCheck.walk("file", memory((box("ftyp", 32) + box("mdat", 4000, 90000)).copyOf(4032)))
        assertTrue(cut.line, cut.incomplete && cut.line.contains("end=past_end"))
        val bare = Mp4BoxCheck.walk("file", memory(box("ftyp", 32) + box("mdat", 4000)))
        assertTrue(bare.line, bare.incomplete && bare.line.contains("end=eof"))
        val large = box("mdat", 4000, 1).also { for (i in 8 until 16) it[i] = 0; it[14] = 0x0f; it[15] = 0xa0.toByte() }
        val wide = Mp4BoxCheck.walk("file", memory(box("ftyp", 32) + large + box("moov", 100)))
        assertTrue(wide.line, wide.index && wide.line.contains("mdat@32:4000,moov@4032:100"))
    }

    @Test fun unreadableInputNeverClaimsAnIncompleteFile() {
        val failed = Mp4BoxCheck.walk("http") { _, _ -> DiscVolumeCheck.Read(ByteArray(0), 503, -1) }
        assertFalse(failed.line, failed.incomplete)
        assertTrue(failed.line, failed.line.contains("end=read_failed status=503"))
        val missing = Mp4BoxCheck.inspect(File(System.getProperty("java.io.tmpdir"), "mp4-box-check-gone.mp4").path)
        assertFalse(missing.line, missing.incomplete)
        assertFalse(Mp4BoxCheck.inspect("webvideo://x/y").incomplete)
        // Private box names and content never reach the line.
        val odd = Mp4BoxCheck.walk("file", memory(box("ftyp", 32) + box("Scrt", 64) + box("moov", 100)))
        assertTrue(odd.line, odd.line.contains("other@32:64") && !odd.line.contains("Scrt"))
    }

    @Test fun loopbackWalkHidesTheAddress() {
        val served = box("ftyp", 32) + box("mdat", 4000) + ByteArray(6000)
        ServerSocket(0).use { server ->
            val worker = thread {
                repeat(4) {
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
            val result = Mp4BoxCheck.inspect("http://127.0.0.1:${server.localPort}/secret/name.mp4?token=x")
            worker.join(5000)
            assertTrue(result.line, result.incomplete && result.line.contains("source=loopback size=${served.size}"))
            assertTrue(result.line, result.line.contains("end=zero_fill tail_zero_percent=100"))
            assertFalse(result.line, result.line.contains("secret") || result.line.contains("token") || result.line.contains("127.0.0.1"))
        }
    }
    @Test fun aFileTheSystemRefusesSaysWhy() {
        fun refused(source: String, message: String) = Mp4BoxCheck.head(source) { _, _ ->
            DiscVolumeCheck.Read(ByteArray(0), error = "FileNotFoundException " + DiscVolumeCheck.errno(java.io.FileNotFoundException(message))) }
        val denied = refused("file", "/storage/emulated/0/Movies/a film.mp4: open failed: EACCES (Permission denied)")
        assertEquals("EACCES", denied.errno)
        assertTrue(denied.line, denied.line.endsWith("read=failed error=FileNotFoundException EACCES") && !denied.line.contains("film"))
        assertEquals("The player's own handle may still be good", "", refused("descriptor", "open failed: EACCES (Permission denied)").errno)
        assertEquals("", refused("file", "ENGLISH film (2019).mkv").errno)
        assertEquals("EIO", DiscVolumeCheck.errno(java.io.IOException("read", java.io.IOException("read failed: EIO (I/O error)"))))
        val gone = DiscVolumeCheck.file(File("no such folder", "film.mp4"), 0, 16)
        assertTrue(gone.error, gone.error.startsWith("FileNotFoundException") && gone.bytes.isEmpty())
    }
}
