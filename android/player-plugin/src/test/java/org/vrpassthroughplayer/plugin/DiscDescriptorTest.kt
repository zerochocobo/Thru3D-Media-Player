package org.vrpassthroughplayer.plugin

import java.io.File
import java.io.FileInputStream
import java.net.HttpURLConnection
import java.net.URL
import java.util.concurrent.atomic.AtomicInteger
import org.junit.Assert.*
import org.junit.Test

/** A picked disc image the system reads for us but does not let anyone open again (4CD8C979). */
class DiscDescriptorTest {
    private fun image(bytes: ByteArray): File = File.createTempFile("disc", ".iso").apply { writeBytes(bytes); deleteOnExit() }
    private fun range(url: String, start: Int, end: Int): ByteArray {
        val request = URL(url).openConnection() as HttpURLConnection
        request.setRequestProperty("Range", "bytes=$start-$end")
        try { assertEquals(206, request.responseCode); return request.inputStream.use { it.readBytes() } } finally { request.disconnect() }
    }

    @Test fun anImageIsServedFromItsOpenHandleWithoutMovingIt() {
        val bytes = ByteArray(3 * 1024 * 1024) { (it * 31 + it / 2048).toByte() }
        val file = image(bytes); val released = AtomicInteger()
        LocalStreamServer().use { server ->
            FileInputStream(file).use { handle ->
                handle.channel.position(77)
                val url = server.publishDisc(handle.channel) { released.incrementAndGet() }!!
                assertTrue("Disc readers know an image by its name", url.endsWith("/video.iso"))
                assertArrayEquals(bytes.copyOfRange(32768, 34816), range(url, 32768, 34815))
                assertArrayEquals(bytes.copyOfRange(bytes.size - 2048, bytes.size), range(url, bytes.size - 2048, bytes.size - 1))
                assertArrayEquals("A jump back reads the same bytes", bytes.copyOfRange(0, 1 shl 20), range(url, 0, (1 shl 20) - 1))
                assertEquals("The handle is shared: its position stays", 77L, handle.channel.position())
                assertEquals(0, released.get())
                server.revoke(url)
                assertEquals(1, released.get()); assertFalse(server.hasSource(url))
            }
        }
    }
    @Test fun aHandleThatOpensAgainIsLeftAlone() {
        val file = image(ByteArray(16))
        assertTrue(DiscDescriptor.reopens(5) { file.path })
        assertFalse(DiscDescriptor.reopens(5) { file.path + ".gone" })
    }
    @Test fun aRefusedImageIsNamedAndOtherPreflightFailuresAreNot() {
        assertTrue(DiscDescriptor.refused("Disc preflight -13: Permission denied"))
        assertFalse(DiscDescriptor.refused("Disc preflight -138: x")); assertFalse(DiscDescriptor.refused("Disc preflight -38: x"))
        val denied = PlaybackFailure.from(IllegalStateException("Disc preflight -13: Permission denied; Disc volume unreadable"), "parsing")
        assertEquals("file_access_denied", denied.reason); assertEquals("parsing", denied.stage)
        assertEquals("unknown", PlaybackFailure.from(IllegalStateException("Disc preflight -38: check=title"), "parsing").reason)
    }
}
