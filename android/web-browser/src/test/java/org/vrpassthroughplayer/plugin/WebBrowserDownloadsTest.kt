package org.vrpassthroughplayer.plugin

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.ByteArrayInputStream
import java.io.File
import java.io.FileOutputStream
import java.io.InputStream
import java.io.OutputStream
import java.nio.file.Files
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

class WebBrowserDownloadsTest {
    private class FolderSink(val folder: File) : WebBrowserDownloads.Sink {
        val discarded = mutableListOf<String>()
        override fun create(name: String, mime: String): WebBrowserDownloads.Target {
            val file = File(folder, "$name.part")
            return object : WebBrowserDownloads.Target {
                override val name = name
                override val path = File(folder, name).path
                override val output: OutputStream = FileOutputStream(file)
                override fun commit() { file.renameTo(File(folder, name)) }
                override fun discard() { file.delete(); discarded.add(name) }
            }
        }
    }

    @Test fun namesComeFromHeadersThenUrl() {
        assertEquals("报告.pdf", WebBrowserDownloads.fileName("https://a.test/x", "attachment; filename*=UTF-8''%E6%8A%A5%E5%91%8A.pdf", "application/pdf"))
        assertEquals("movie clip.mp4", WebBrowserDownloads.fileName("https://a.test/x", "attachment; filename=\"movie clip.mp4\"", "video/mp4"))
        assertEquals("archive.zip", WebBrowserDownloads.fileName("https://a.test/dl/archive.zip?token=1#x", null, "application/zip"))
        assertEquals("bad_name_.txt", WebBrowserDownloads.fileName("https://a.test/", "attachment; filename=\"../bad:name?.txt\"", "text/plain"))
        assertEquals("download", WebBrowserDownloads.fileName("blob:https://a.test/1234", null, "application/octet-stream"))
        assertTrue(WebBrowserDownloads.fileName("https://a.test/" + "n".repeat(300) + ".mkv", null, "video/x-matroska").let { it.length <= 120 && it.endsWith(".mkv") })
        assertEquals("video/mp4", WebBrowserDownloads.mimeType("Video/MP4; codecs=avc1"))
        assertEquals("application/octet-stream", WebBrowserDownloads.mimeType("not a type"))
        assertEquals("100", WebBrowserDownloads.header(mapOf("Content-Length" to "100"), "content-length"))
    }

    @Test fun savesThenReportsDone() {
        val folder = Files.createTempDirectory("downloads").toFile()
        val done = CountDownLatch(1)
        lateinit var downloads: WebBrowserDownloads
        downloads = WebBrowserDownloads(FolderSink(folder)) { if (downloads.running() == 0 && downloads.snapshot().length() > 0) done.countDown() }
        val bytes = ByteArray(200_000) { it.toByte() }
        assertTrue(downloads.start("https://a.test/file.bin", mapOf("content-length" to bytes.size.toString()), ByteArrayInputStream(bytes)))
        assertTrue(done.await(5, TimeUnit.SECONDS))
        val item = downloads.snapshot().getJSONObject(0)
        assertEquals("done", item.getString("state"))
        assertEquals(bytes.size.toLong(), item.getLong("received"))
        assertEquals(bytes.size.toLong(), File(folder, "file.bin").length())
        downloads.clear()
        assertEquals(0, downloads.snapshot().length())
        downloads.close()
    }

    @Test fun cancelRemovesThePartialFile() {
        val folder = Files.createTempDirectory("downloads").toFile()
        val sink = FolderSink(folder)
        val reading = CountDownLatch(1)
        val release = CountDownLatch(1)
        val slow = object : InputStream() {
            var sent = 0
            override fun read(): Int = throw UnsupportedOperationException()
            override fun read(b: ByteArray, off: Int, len: Int): Int {
                if (sent++ == 1) { reading.countDown(); release.await(5, TimeUnit.SECONDS) }
                return if (sent > 1000) -1 else 10
            }
        }
        val finished = CountDownLatch(1)
        lateinit var downloads: WebBrowserDownloads
        downloads = WebBrowserDownloads(sink) {
            val state = downloads.snapshot().optJSONObject(0)?.optString("state")
            if (state == "cancelled" || state == "done") finished.countDown()
        }
        downloads.start("https://a.test/big.iso", emptyMap(), slow)
        assertTrue(reading.await(5, TimeUnit.SECONDS))
        downloads.cancel(downloads.snapshot().getJSONObject(0).getInt("id"))
        release.countDown()
        assertTrue(finished.await(5, TimeUnit.SECONDS))
        assertEquals("cancelled", downloads.snapshot().getJSONObject(0).getString("state"))
        assertEquals(listOf("big.iso"), sink.discarded)
        assertFalse(File(folder, "big.iso").exists())
        downloads.close()
    }

    @Test fun refusesBeyondTheRunningLimit() {
        val folder = Files.createTempDirectory("downloads").toFile()
        val gate = CountDownLatch(1)
        val downloads = WebBrowserDownloads(FolderSink(folder)) {}
        fun blocked() = object : InputStream() {
            override fun read(): Int { gate.await(5, TimeUnit.SECONDS); return -1 }
            override fun read(b: ByteArray, off: Int, len: Int): Int { gate.await(5, TimeUnit.SECONDS); return -1 }
        }
        repeat(WebBrowserDownloads.MAX_RUNNING) { assertTrue(downloads.start("https://a.test/$it.bin", emptyMap(), blocked())) }
        assertFalse(downloads.start("https://a.test/extra.bin", emptyMap(), blocked()))
        gate.countDown(); downloads.close()
    }

    @Test fun privateDownloadsLeaveTheListWithTheirWindowAndTheFilesStay() {
        val folder = Files.createTempDirectory("downloads").toFile()
        val gate = CountDownLatch(1)
        val done = CountDownLatch(3)
        lateinit var downloads: WebBrowserDownloads
        downloads = WebBrowserDownloads(FolderSink(folder)) {}
        fun save(name: String, incognito: Boolean, wait: Boolean = false) = downloads.start("https://site.test/$name", emptyMap(), object : InputStream() {
            private var sent = 0
            override fun read(): Int { if (wait) gate.await(5, TimeUnit.SECONDS); return if (sent++ == 0) 65 else -1 }
            override fun close() = done.countDown()
        }, incognito = incognito)
        fun until(check: () -> Boolean) { val end = System.nanoTime() + 5_000_000_000L; while (!check() && System.nanoTime() < end) Thread.sleep(5); assertTrue(check()) }
        fun listed() = downloads.snapshot().let { list -> (0 until list.length()).map { list.getJSONObject(it) } }
        assertTrue(save("open.bin", false)); assertTrue(save("secret.bin", true))
        until { downloads.running() == 0 }
        assertTrue(save("slow.bin", true, wait = true))
        assertEquals(listOf(true, true, false), listed().map { it.getBoolean("private") })
        downloads.forgetPrivate()
        assertEquals(listOf("open.bin"), listed().map { it.getString("name") })
        gate.countDown(); until { downloads.running() == 0 }
        assertEquals(listOf("open.bin"), listed().map { it.getString("name") })
        assertEquals(setOf("open.bin", "secret.bin", "slow.bin"), folder.list()!!.toSet())
        downloads.close()
    }
}
