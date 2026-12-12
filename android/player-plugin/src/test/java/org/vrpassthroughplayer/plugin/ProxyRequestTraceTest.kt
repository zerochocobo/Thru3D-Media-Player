package org.vrpassthroughplayer.plugin

import org.junit.Assert.*
import org.junit.Test
import java.net.HttpURLConnection
import java.net.URL

class ProxyRequestTraceTest {
    @Test fun countsJumpsAwayFromWhereTheSentBytesEnd() {
        val trace = ProxyRequestTrace()
        trace.begin(0); trace.sent(100, 100); trace.finish(100, 99)
        trace.begin(100); trace.sent(50, 150); trace.finish(150, 999)
        trace.begin(900); trace.sent(10, 910); trace.finish(910, 909)
        trace.begin(120); trace.finish(120, 999)
        val counts = trace.snapshot()
        assertEquals(4L, counts["proxy_requests"])
        assertEquals(1L, counts["proxy_forward_jumps"]); assertEquals(750L, counts["proxy_forward_bytes"])
        assertEquals(1L, counts["proxy_back_jumps"]); assertEquals(790L, counts["proxy_back_bytes"])
        assertEquals(2L, counts["proxy_cut"]); assertEquals(160L, counts["proxy_sent_bytes"])
    }

    @Test fun theProxyReportsHowItWasAskedForAFile() {
        val data = ByteArray(4 * 1024 * 1024) { it.toByte() }
        val source = object : StreamSource {
            override val size = data.size.toLong()
            override fun open() = object : StreamSource.Reader {
                override fun read(offset: Long, buffer: ByteArray, length: Int): Int {
                    val n = minOf(length.toLong(), size - offset).toInt()
                    System.arraycopy(data, offset.toInt(), buffer, 0, n); return n
                }
                override fun close() {}
            }
            override fun close() {}
        }
        LocalStreamServer().use { server ->
            val url = server.publish(source, "fixture.mp4")
            var expected = 0L
            // The proxy counts bytes after writing them; the client can finish reading first.
            fun fetch(range: String) = (URL(url).openConnection() as HttpURLConnection).run {
                setRequestProperty("Range", range)
                inputStream.use { it.readBytes().size }.also { count ->
                    disconnect(); expected += count
                    val deadline = System.currentTimeMillis() + 2000
                    while (server.readState(url)["proxy_sent_bytes"] != expected && System.currentTimeMillis() < deadline) Thread.sleep(5)
                }
            }
            assertEquals(1000, fetch("bytes=0-999"))
            assertEquals(1000, fetch("bytes=1000-1999"))
            assertEquals(1000, fetch("bytes=3000000-3000999"))
            assertEquals(500, fetch("bytes=1500-1999"))
            val state = server.readState(url)
            assertEquals(4L, state["proxy_requests"])
            assertEquals(1L, state["proxy_forward_jumps"]); assertEquals(2998000L, state["proxy_forward_bytes"])
            assertEquals(1L, state["proxy_back_jumps"]); assertEquals(3001000L - 1500L, state["proxy_back_bytes"])
            assertEquals(3500L, state["proxy_sent_bytes"])
            assertEquals(0L, state["proxy_cut"])
            assertTrue(state.keys.all { it.startsWith("proxy_") || it.startsWith("origin_") })
        }
    }
}
