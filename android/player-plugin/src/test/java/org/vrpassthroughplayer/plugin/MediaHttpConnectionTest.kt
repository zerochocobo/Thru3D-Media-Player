package org.vrpassthroughplayer.plugin

import java.io.IOException
import java.net.HttpURLConnection
import java.net.InetSocketAddress
import java.net.Proxy
import java.net.ProxySelector
import java.net.SocketAddress
import java.net.URI
import java.net.URL
import java.util.concurrent.atomic.AtomicInteger
import org.junit.Assert.*
import org.junit.Test

class MediaHttpConnectionTest {
    @Test fun wifiProxySeesRemoteMediaButNeverReceivesTheLocalMediaRequest() {
        val image = byteArrayOf(1, 2, 3, 4)
        val source = object : StreamSource {
            override val size = image.size.toLong()
            override fun open() = object : StreamSource.Reader {
                override fun read(offset: Long, buffer: ByteArray, length: Int): Int {
                    image.copyInto(buffer, 0, offset.toInt(), offset.toInt() + length)
                    return length
                }
                override fun close() {}
            }
        }
        LocalStreamServer().use { local ->
            val url = URL(local.publish(source, "picture.jpg"))
            val proxyServer = CloudStreamSourceTest.HttpServer.create(InetSocketAddress("127.0.0.1", 0), 0)
            val hits = AtomicInteger()
            for (path in listOf(url.path, "/remote.jpg")) {
                proxyServer.createContext(path) {
                    hits.incrementAndGet()
                    it.sendResponseHeaders(503, 0)
                }
            }
            proxyServer.start()
            val previous = ProxySelector.getDefault()
            try {
                ProxySelector.setDefault(object : ProxySelector() {
                    override fun select(uri: URI) = listOf(Proxy(Proxy.Type.HTTP, proxyServer.address))
                    override fun connectFailed(uri: URI, address: SocketAddress, error: IOException) {}
                })
                fun status(http: HttpURLConnection) = try { http.responseCode } finally { http.disconnect() }
                fun body(http: HttpURLConnection) = try { http.inputStream.use { it.readBytes() } } finally { http.disconnect() }
                assertEquals(503, status(url.openConnection() as HttpURLConnection))
                assertEquals(1, hits.get())
                assertArrayEquals(image, body(url.openMediaConnection()))
                assertEquals(1, hits.get())
                assertEquals(503, status(URL("http://media.invalid/remote.jpg").openMediaConnection()))
                assertEquals(2, hits.get())
            } finally {
                ProxySelector.setDefault(previous)
                proxyServer.stop(0)
            }
        }
    }
}
