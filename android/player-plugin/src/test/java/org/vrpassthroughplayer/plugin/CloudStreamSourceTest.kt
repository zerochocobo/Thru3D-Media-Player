package org.vrpassthroughplayer.plugin

import org.junit.Assert.*
import org.junit.Test
import java.net.HttpURLConnection
import java.net.InetSocketAddress
import java.net.URI
import java.net.URL
import java.net.ServerSocket
import java.net.Socket
import java.io.Closeable
import java.io.OutputStream
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicInteger

class CloudStreamSourceTest {
    private val bytes = ByteArray(700000) { (it % 251).toByte() }
    private fun localConnection(uri: URI) = uri.toURL().openConnection() as HttpURLConnection
    @Test fun coverUsesOneContinuousRangeAndNeverRetriesADenial() {
        for (status in listOf(206, 403, 429, 503)) {
            val requests = AtomicInteger()
            val server = HttpServer.create(InetSocketAddress("127.0.0.1", 0), 0)
            server.createContext("/cover") { exchange ->
                requests.incrementAndGet()
                assertEquals("1", exchange.requestHeaders.getFirst("X-Thru3D-Cover-Read"))
                assertEquals("bytes=0-${bytes.lastIndex}", exchange.requestHeaders.getFirst("Range"))
                if (status == 206) exchange.responseHeaders.add("Content-Range", "bytes 0-${bytes.lastIndex}/${bytes.size}")
                exchange.sendResponseHeaders(status, if (status == 206) bytes.size.toLong() else 0L)
                if (status == 206) exchange.responseBody.use { it.write(bytes) }
                exchange.close()
            }
            server.start()
            val link = CloudLink("http://127.0.0.1:${server.address.port}/cover") { emptyMap() }
            val job = LocalThumbnailPrefetch.Work(1, LocalThumbnailPrefetch.Request("cloud://album/cover.jpg", "image", 0, 1, emptyList()))
            try {
                CloudStreamSource(bytes.size.toLong(), { link }, linkConnection = { uri, _ -> localConnection(uri) }).forCoverReading().use { source ->
                    source.open().use { reader ->
                        val result = runCatching { LocalThumbnailPrefetch.readPhotoBytes(reader, source.size, job) }
                        if (status == 206) assertArrayEquals(bytes, result.getOrThrow()) else assertTrue(result.isFailure)
                    }
                }
                assertEquals(1, requests.get())
            } finally { server.stop(0) }
        }
    }
    @Test fun rangeConnectionsUseTheSelectedLinkWithoutRepeatingMetadataResolution() {
        val resolutions = AtomicInteger()
        val requests = AtomicInteger()
        val server = HttpServer.create(InetSocketAddress("127.0.0.1", 0), 0)
        server.createContext("/file") { exchange ->
            requests.incrementAndGet()
            val start = exchange.requestHeaders.getFirst("Range")!!.removePrefix("bytes=").removeSuffix("-").toInt()
            exchange.responseHeaders.add("Content-Range", "bytes $start-${bytes.lastIndex}/${bytes.size}")
            exchange.sendResponseHeaders(206, (bytes.size - start).toLong())
            runCatching { exchange.responseBody.use { it.write(bytes, start, bytes.size - start) } }
            exchange.close()
        }
        server.start()
        val link = CloudLink("http://127.0.0.1:${server.address.port}/file") { emptyMap() }
        try {
            CloudStreamSource(bytes.size.toLong(), { resolutions.incrementAndGet(); link },
                linkConnection = { uri, selected ->
                    assertSame(link, selected)
                    assertEquals(selected.url, uri.toASCIIString())
                    localConnection(uri)
                }).use { source ->
                source.prepare()
                for (offset in listOf(32768L, 524288L, 0L, 690000L)) source.open().use { reader ->
                    val buffer = ByteArray(2048)
                    val count = reader.read(offset, buffer, buffer.size)
                    assertTrue(count > 0)
                    assertArrayEquals(bytes.copyOfRange(offset.toInt(), offset.toInt() + count), buffer.copyOf(count))
                }
            }
            assertEquals(4, requests.get())
            assertEquals(1, resolutions.get())
        } finally { server.stop(0) }
    }
    // Android's compile classpath omits jdk.httpserver. Keep the fixture as real sockets.
    internal class HttpServer private constructor(bind: InetSocketAddress) {
        private val socket = ServerSocket().apply { bind(bind) }
        val address = InetSocketAddress("127.0.0.1", socket.localPort)
        private val routes = HashMap<String, (Exchange) -> Unit>()
        private val workers = Executors.newCachedThreadPool { Thread(it).apply { isDaemon = true } }
        @Volatile private var error: Throwable? = null
        fun createContext(path: String, handle: (Exchange) -> Unit) { routes[path] = handle }
        fun start() {
            workers.execute {
                while (!socket.isClosed) {
                    val client = try { socket.accept() } catch (_: Exception) { break }
                    workers.execute {
                        client.use {
                            try {
                                val reader = it.getInputStream().bufferedReader()
                                val request = reader.readLine().split(' ')
                                val exchange = Exchange(it)
                                while (true) {
                                    val line = reader.readLine() ?: break
                                    if (line.isEmpty()) break
                                    exchange.requestHeaders.add(line.substringBefore(':'), line.substringAfter(':').trim())
                                }
                                routes.getValue(URI(request[1]).path)(exchange)
                            } catch (failure: Throwable) { error = failure }
                        }
                    }
                }
            }
        }
        fun stop(@Suppress("UNUSED_PARAMETER") delay: Int) {
            socket.close(); workers.shutdownNow()
            error?.let { throw AssertionError("HTTP fixture failed", it) }
        }
        class Headers {
            private val values = HashMap<String, String>()
            fun add(key: String, value: String) { values[key.lowercase()] = value }
            fun getFirst(key: String): String? = values[key.lowercase()]
            override fun toString() = values.entries.joinToString("") { "${it.key}: ${it.value}\r\n" }
        }
        class Exchange(private val client: Socket) : Closeable {
            val requestHeaders = Headers()
            val responseHeaders = Headers()
            val responseBody: OutputStream get() = client.getOutputStream()
            fun sendResponseHeaders(status: Int, length: Long) {
                responseBody.write(("HTTP/1.1 $status Fixture\r\nContent-Length: ${maxOf(0, length)}\r\nConnection: close\r\n" + responseHeaders + "\r\n").toByteArray())
            }
            override fun close() { client.close() }
        }
        companion object { fun create(bind: InetSocketAddress, @Suppress("UNUSED_PARAMETER") backlog: Int) = HttpServer(bind) }
    }
    @Test fun sequentialReadsReuseOneConnectionAndSeeksUseCorrectOffsets() {
        val requests = AtomicInteger()
        val server = HttpServer.create(InetSocketAddress("127.0.0.1", 0), 0)
        server.createContext("/file") { exchange ->
            requests.incrementAndGet()
            assertEquals("fixture-agent", exchange.requestHeaders.getFirst("User-Agent"))
            assertNull(exchange.requestHeaders.getFirst("Cookie"))
            val start = exchange.requestHeaders.getFirst("Range")!!.removePrefix("bytes=").removeSuffix("-").toInt()
            exchange.responseHeaders.add("Content-Range", "bytes $start-${bytes.lastIndex}/${bytes.size}")
            exchange.sendResponseHeaders(206, (bytes.size - start).toLong())
            runCatching { exchange.responseBody.use { it.write(bytes, start, bytes.size - start) } }
            exchange.close()
        }
        server.start()
        try {
            val source = CloudStreamSource(bytes.size.toLong(), { CloudLink("http://127.0.0.1:${server.address.port}/file") { mapOf("User-Agent" to "fixture-agent") } }, ::localConnection)
            source.use {
                it.open().use { reader ->
                    val buffer = ByteArray(10000)
                    var offset = 100L
                    repeat(5) {
                        val count = reader.read(offset, buffer, buffer.size)
                        assertArrayEquals(bytes.copyOfRange(offset.toInt(), offset.toInt() + count), buffer.copyOf(count))
                        offset += count
                    }
                    assertEquals(1, requests.get())
                    val count = reader.read(600000, buffer, buffer.size)
                    assertArrayEquals(bytes.copyOfRange(600000, 600000 + count), buffer.copyOf(count))
                    assertEquals(2, requests.get())
                }
            }
        } finally { server.stop(0) }
    }
    @Test fun consecutiveBoundedClientsContinueOneUpstreamRangeAndSeeksReconnect() {
        val requests = AtomicInteger()
        val rangeIds = java.util.concurrent.ConcurrentLinkedQueue<String>()
        val server = HttpServer.create(InetSocketAddress("127.0.0.1", 0), 0)
        server.createContext("/file") { exchange ->
            requests.incrementAndGet()
            exchange.requestHeaders.getFirst(BaiduPlaybackReadTrace.ORIGIN_HEADER)?.let(rangeIds::add)
            val start = exchange.requestHeaders.getFirst("Range")!!.removePrefix("bytes=").substringBefore('-').toInt()
            exchange.responseHeaders.add("Content-Range", "bytes $start-${bytes.lastIndex}/${bytes.size}")
            exchange.sendResponseHeaders(206, (bytes.size - start).toLong())
            runCatching { exchange.responseBody.use { it.write(bytes, start, bytes.size - start) } }
            exchange.close()
        }
        server.start()
        // One transient loopback client per bounded MPV segment, as LocalStreamServer serves them.
        fun segment(source: StreamSource, start: Long, length: Int, served: Int = length) = source.open().use { reader ->
            (reader as? BoundedStreamReader)?.setRangeEnd(start + length - 1)
            val buffer = ByteArray(4096); var offset = start
            while (offset < start + served) {
                val count = reader.read(offset, buffer, minOf(buffer.size.toLong(), start + length - offset).toInt())
                assertArrayEquals(bytes.copyOfRange(offset.toInt(), offset.toInt() + count), buffer.copyOf(count))
                offset += count
            }
        }
        try {
            val link = CloudLink("http://127.0.0.1:${server.address.port}/file") { emptyMap() }
            val cloud = CloudStreamSource(bytes.size.toLong(), { link }, linkConnection = { uri, _ -> localConnection(uri) })
            cloud.baiduPlaybackTrace = BaiduPlaybackReadTrace()
            AdaptiveInterleaveSource(cloud).use { source ->
                for (i in 0 until 5) segment(source, 1000L + i * 50000L, 50000)
                assertEquals(1, requests.get()); assertEquals(4, source.continuedReads())
                val playbackId = rangeIds.single().substringBefore('.')
                assertTrue(playbackId.toLong() > 0L)
                assertEquals(listOf("$playbackId.1"), rangeIds.toList())
                segment(source, 500000, 20000) // seek: a fresh range; the idle body yields its slot
                assertEquals(2, requests.get())
                assertEquals(listOf("$playbackId.1", "$playbackId.2"), rangeIds.toList())
                segment(source, 520000, 10000)
                assertEquals(2, requests.get()); assertEquals(5, source.continuedReads())
                segment(source, 251000, 10000) // the earlier body was released at the seek
                assertEquals(3, requests.get())
                segment(source, 400000, 20000, served = 4096) // client left mid-body: never parked
                segment(source, 404096, 10000)
                assertEquals(5, requests.get()); assertEquals(5, source.continuedReads())
                // Activating the interleave windows retires parked readers.
                assertTrue(source.enable()); segment(source, 414096, 1000)
                assertEquals(6, requests.get())
            }
            val bounded = AdaptiveInterleaveSource(CloudStreamSource(bytes.size.toLong(), { link }, ::localConnection).boundedRanges(1L shl 20))
            bounded.use { repeat(2) { i -> segment(it, i * 1000L, 1000) }; assertEquals(0, it.continuedReads()) }
        } finally { server.stop(0) }
    }
    @Test fun seeksDoNotHoldIdleBodiesAgainstTheTwoConnectionLimit() {
        // 115 CDN: at most two concurrent long bodies per file, then 403 "pmt 3-2".
        val size = 1L shl 30
        val open = AtomicInteger(); val denied = AtomicInteger()
        val server = HttpServer.create(InetSocketAddress("127.0.0.1", 0), 0)
        server.createContext("/file") { exchange ->
            if (open.incrementAndGet() > 2) {
                open.decrementAndGet(); denied.incrementAndGet()
                exchange.responseHeaders.add("X-Thru3D-Upstream-Reason", "cdn_connections_limited")
                exchange.sendResponseHeaders(403, -1); exchange.close(); return@createContext
            }
            try {
                val start = exchange.requestHeaders.getFirst("Range")!!.removePrefix("bytes=").substringBefore('-').toLong()
                exchange.responseHeaders.add("Content-Range", "bytes $start-${size - 1}/$size")
                exchange.sendResponseHeaders(206, size - start)
                val chunk = ByteArray(64 * 1024)
                runCatching { exchange.responseBody.use { while (true) it.write(chunk) } }
                exchange.close()
            } finally { open.decrementAndGet() }
        }
        server.start()
        try {
            val link = CloudLink("http://127.0.0.1:${server.address.port}/file") { emptyMap() }
            AdaptiveInterleaveSource(CloudStreamSource(size, { link }, ::localConnection)).use { source ->
                val buffer = ByteArray(64 * 1024)
                // MPV seeks: each bounded 32-MiB client reads a little, then disconnects.
                for (i in 0 until 6) source.open().use { reader ->
                    val start = i * 100L * 1024 * 1024
                    (reader as BoundedStreamReader).setRangeEnd(start + (32L shl 20) - 1)
                    assertTrue(reader.read(start, buffer, buffer.size) > 0)
                }
                assertEquals(0, denied.get()); assertEquals(0, source.continuedReads())
            }
        } finally { server.stop(0) }
    }
    @Test fun parkedBodyExpiresWithoutAnotherRequest() {
        // After MPV switches to a playback view the parent receives no request
        // that would sweep its parked body; the CDN slot must still be freed.
        val size = 1L shl 30
        val open = AtomicInteger()
        val server = HttpServer.create(InetSocketAddress("127.0.0.1", 0), 0)
        server.createContext("/file") { exchange ->
            open.incrementAndGet()
            try {
                val start = exchange.requestHeaders.getFirst("Range")!!.removePrefix("bytes=").substringBefore('-').toLong()
                exchange.responseHeaders.add("Content-Range", "bytes $start-${size - 1}/$size")
                exchange.sendResponseHeaders(206, size - start)
                val chunk = ByteArray(64 * 1024) { ((start + it) % 251).toByte() }
                runCatching { exchange.responseBody.use { while (true) it.write(chunk) } }
                exchange.close()
            } finally { open.decrementAndGet() }
        }
        server.start()
        try {
            val link = CloudLink("http://127.0.0.1:${server.address.port}/file") { emptyMap() }
            AdaptiveInterleaveSource(CloudStreamSource(size, { link }, ::localConnection), parkedIdleNs = 200_000_000L).use { source ->
                source.open().use { reader ->
                    (reader as BoundedStreamReader).setRangeEnd(4095)
                    var at = 0L; val buffer = ByteArray(4096)
                    while (at < 4096) at += reader.read(at, buffer, (4096 - at).toInt())
                }
                assertEquals(1, open.get()) // parked at its next byte
                val deadline = System.nanoTime() + 3_000_000_000L
                while (open.get() > 0 && System.nanoTime() < deadline) Thread.sleep(20)
                assertEquals(0, open.get())
            }
        } finally { server.stop(0) }
    }
    @Test fun rejectedRangeBecomes502BeforeAnySuccessHeaders() {
        for (kind in listOf("ignored", "wrong-offset", "wrong-size")) {
            val upstream = HttpServer.create(InetSocketAddress("127.0.0.1", 0), 0)
            upstream.createContext("/file") { exchange ->
                if (kind != "ignored") exchange.responseHeaders.add("Content-Range", if (kind == "wrong-offset") "bytes 0-99/100" else "bytes 10-99/101")
                exchange.sendResponseHeaders(if (kind == "ignored") 200 else 206, 100)
                runCatching { exchange.responseBody.use { it.write(ByteArray(100)) } }; exchange.close()
            }
            upstream.start()
            try {
                LocalStreamServer().use { local ->
                    val source = CloudStreamSource(100, { CloudLink("http://127.0.0.1:${upstream.address.port}/file") { emptyMap() } }, ::localConnection)
                    val url = local.publish(source, "file.mp4")
                    val connection = URL(url).openConnection() as HttpURLConnection
                    connection.setRequestProperty("Range", "bytes=10-99")
                    assertEquals(kind, 502, connection.responseCode); connection.disconnect()
                    assertEquals(if (kind == "ignored") "range_unsupported" else "invalid_range", local.failure(url)?.reason)
                    assertEquals(if (kind == "ignored") 200 else 206, local.failure(url)?.httpStatus)
                }
            } finally { upstream.stop(0) }
        }
    }
    @Test fun expiredLinkIsRefreshedOnceAndRevocationStopsNewReads() {
        val resolutions = AtomicInteger()
        val upstream = HttpServer.create(InetSocketAddress("127.0.0.1", 0), 0)
        upstream.createContext("/expired") { it.sendResponseHeaders(403, -1); it.close() }
        upstream.createContext("/valid") { exchange ->
            exchange.responseHeaders.add("Content-Range", "bytes 0-9/10")
            exchange.sendResponseHeaders(206, 10); exchange.responseBody.use { it.write(ByteArray(10) { 42 }) }; exchange.close()
        }
        upstream.start()
        try {
            val source = CloudStreamSource(10, {
                CloudLink("http://127.0.0.1:${upstream.address.port}/" + if (resolutions.incrementAndGet() == 1) "expired" else "valid") { emptyMap() }
            }, ::localConnection)
            val reader = source.open()
            val data = ByteArray(10)
            assertEquals(10, reader.read(0, data, 10)); assertEquals(2, resolutions.get())
            assertArrayEquals(ByteArray(10) { 42 }, data)
            source.close()
            try { reader.read(0, data, 10); fail() } catch (error: PlaybackFailureException) { assertEquals("cancelled", error.failure.reason) }
            try { source.open(); fail() } catch (_: CloudFailure) {}
        } finally { upstream.stop(0) }
    }

    @Test fun transientGatewayRetriesTheExactRangeWithoutResolvingMetadataAgain() {
        for (status in listOf(502, 503, 504)) {
            val requests = AtomicInteger()
            val resolutions = AtomicInteger()
            val upstream = HttpServer.create(InetSocketAddress("127.0.0.1", 0), 0)
            val offset = 32768
            upstream.createContext("/file") { exchange ->
                assertEquals("bytes=$offset-", exchange.requestHeaders.getFirst("Range"))
                assertEquals("reference-agent", exchange.requestHeaders.getFirst("User-Agent"))
                if (requests.incrementAndGet() == 1) exchange.sendResponseHeaders(status, 0)
                else {
                    exchange.responseHeaders.add("Content-Range", "bytes $offset-${bytes.lastIndex}/${bytes.size}")
                    exchange.sendResponseHeaders(206, (bytes.size-offset).toLong())
                    runCatching { exchange.responseBody.write(bytes, offset, bytes.size-offset) }
                }
                exchange.close()
            }
            upstream.start()
            try {
                CloudStreamSource(bytes.size.toLong(), {
                    resolutions.incrementAndGet()
                    CloudLink("http://127.0.0.1:${upstream.address.port}/file") { mapOf("User-Agent" to "reference-agent") }
                }, ::localConnection).use { source ->
                    source.open().use { reader ->
                        val data=ByteArray(4096)
                        val count=reader.read(offset.toLong(),data,data.size)
                        assertTrue(count>0)
                        assertArrayEquals(bytes.copyOfRange(offset,offset+count),data.copyOf(count))
                    }
                }
                assertEquals(2,requests.get());assertEquals(1,resolutions.get())
            } finally { upstream.stop(0) }
        }
    }

    @Test fun addressLookupTheNetworkFailedIsAskedAgainAfterAWait() {
        // name resolution failed while fetching the download address; both tries took 7 ms together.
        val waits=CloudStreamSource.LINK_RETRY_WAITS_MS
        CloudStreamSource.LINK_RETRY_WAITS_MS=longArrayOf(30,60)
        // the download server reset the connection twice within 433 ms on the first read.
        for((at,expected) in listOf("link:dns" to 4,"link:refused" to 4,"link:provider" to 2,"proxy:reset" to 4,"proxy:refused" to 4,"proxy:eof" to 4,"link:eof" to 2,"proxy:timeout" to 2,"link:reset" to 2)) {
            val step=at.substringBefore(':');val error=at.substringAfter(':')
            val requests=AtomicInteger();val times=java.util.concurrent.ConcurrentLinkedQueue<Long>()
            val upstream=HttpServer.create(InetSocketAddress("127.0.0.1",0),0)
            upstream.createContext("/file") { exchange ->
                requests.incrementAndGet();times.add(System.nanoTime())
                exchange.responseHeaders.add("X-Thru3D-Read-Step",step);exchange.responseHeaders.add("X-Thru3D-Read-Error",error)
                exchange.sendResponseHeaders(502,0);exchange.close()
            }
            upstream.start()
            try {
                CloudStreamSource(10,{CloudLink("http://127.0.0.1:${upstream.address.port}/file") {emptyMap()}},::localConnection).use { source ->
                    source.open().use { reader ->
                        try {reader.read(0,ByteArray(10),10);fail("Persistent lookup failure accepted")}
                        catch(failure: PlaybackFailureException){assertEquals(502,failure.failure.httpStatus)}
                    }
                }
                assertEquals(at,expected,requests.get())
                if(expected==4) { val at=times.toList();assertTrue(at[2]-at[1]>=25_000_000L && at[3]-at[2]>=55_000_000L) }
            } finally {upstream.stop(0)}
        }
        CloudStreamSource.LINK_RETRY_WAITS_MS=waits
    }

    @Test fun persistentGatewayFailureStopsAfterOneRetryAndKeepsItsStatus() {
        val requests=AtomicInteger()
        val upstream=HttpServer.create(InetSocketAddress("127.0.0.1",0),0)
        upstream.createContext("/file") { exchange ->
            requests.incrementAndGet();exchange.sendResponseHeaders(502,0);exchange.close()
        }
        upstream.start()
        try {
            CloudStreamSource(10,{CloudLink("http://127.0.0.1:${upstream.address.port}/file") {emptyMap()}},::localConnection).use { source ->
                source.open().use { reader ->
                    try {reader.read(0,ByteArray(10),10);fail("Persistent gateway failure accepted")}
                    catch(error: PlaybackFailureException){assertEquals(502,error.failure.httpStatus)}
                }
            }
            assertEquals(2,requests.get())
        } finally {upstream.stop(0)}
    }

    /** a refused part now carries the drive's own status: one retry as with the old 502, then its cause. */
    @Test fun refusedPartIsRetriedOnceAndALimitIsNamed() {
        for ((status, reason) in listOf(509 to "download_limited", 429 to "download_limited", 500 to "http_error", 502 to "http_error")) {
            val requests=AtomicInteger()
            val upstream=HttpServer.create(InetSocketAddress("127.0.0.1",0),0)
            upstream.createContext("/file") { exchange ->
                requests.incrementAndGet()
                exchange.responseHeaders.add("X-Thru3D-Read-Step","first_part")
                exchange.responseHeaders.add("X-Thru3D-Read-Error",if(status==502)"range" else "http")
                exchange.sendResponseHeaders(status,-1);exchange.close()
            }
            upstream.start()
            try {
                CloudStreamSource(10,{CloudLink("http://127.0.0.1:${upstream.address.port}/file") {emptyMap()}},::localConnection).use { source ->
                    source.open().use { reader ->
                        val error=assertThrows(PlaybackFailureException::class.java){reader.read(0,ByteArray(10),10)}
                        assertEquals(reason,error.failure.reason);assertEquals(status,error.failure.httpStatus)
                        assertEquals(if(status==502)"range" else "http",error.failure.cloud!!.getString("error"))
                    }
                }
                assertEquals(2,requests.get())
            } finally {upstream.stop(0)}
        }
    }

    @Test fun aFailedReadReportsItsStepKindTimingAndEarlierSuccess() {
        val upstream=HttpServer.create(InetSocketAddress("127.0.0.1",0),0)
        upstream.createContext("/good") { exchange ->
            exchange.responseHeaders.add("Content-Range","bytes 0-9/10")
            exchange.sendResponseHeaders(206,10);runCatching { exchange.responseBody.write(ByteArray(10)) };exchange.close()
        }
        upstream.createContext("/bad") { exchange ->
            exchange.responseHeaders.add("X-Thru3D-Read-Step","link")
            exchange.responseHeaders.add("X-Thru3D-Read-Error","dns")
            exchange.responseHeaders.add("X-Thru3D-Provider-Code","43010")
            exchange.sendResponseHeaders(502,0);exchange.close()
        }
        for ((path, code) in listOf("/declined" to "990043", "/signedout" to "990001")) upstream.createContext(path) { exchange ->
            exchange.responseHeaders.add("X-Thru3D-Read-Step","link")
            exchange.responseHeaders.add("X-Thru3D-Read-Error","provider")
            exchange.responseHeaders.add("X-Thru3D-Provider-Code",code)
            exchange.responseHeaders.add("X-Thru3D-Provider-Message",java.net.URLEncoder.encode("获取下载地址失败，请稍后再试","UTF-8"))
            exchange.sendResponseHeaders(502,0);exchange.close()
        }
        for ((path, shape) in listOf("/noaddress" to "entries=1 own=yes url=empty size=same name=yes code=yes", "/oddshape" to "entries=1 own=/Movies/private.mkv")) upstream.createContext(path) { exchange ->
            exchange.responseHeaders.add("X-Thru3D-Read-Step","link")
            exchange.responseHeaders.add("X-Thru3D-Read-Error","no_url")
            exchange.responseHeaders.add("X-Thru3D-Link-Shape",shape)
            exchange.sendResponseHeaders(502,0);exchange.close()
        }
        upstream.createContext("/refused") { exchange ->
            exchange.responseHeaders.add("X-Thru3D-Read-Step","proxy")
            exchange.responseHeaders.add("X-Thru3D-Upstream-Reason","upstream_error")
            exchange.responseHeaders.add("X-Thru3D-Refusal","AccessDenied/0003-00000903")
            exchange.sendResponseHeaders(403,0);exchange.close()
        }
        upstream.createContext("/odd") { exchange ->
            exchange.responseHeaders.add("X-Thru3D-Read-Step","https://private.invalid/token")
            exchange.responseHeaders.add("X-Thru3D-Read-Error","no such host cdn.private.invalid")
            exchange.responseHeaders.add("X-Thru3D-Provider-Code","43010 /Movies/private.mkv")
            exchange.responseHeaders.add("X-Thru3D-Refusal","AccessDenied /Movies/private.mkv")
            exchange.sendResponseHeaders(500,0);exchange.close()
        }
        upstream.start()
        fun source(path: String) = CloudStreamSource(10,{CloudLink("http://127.0.0.1:${upstream.address.port}$path") {emptyMap()}},::localConnection)
            .also { it.provider = "quark" }
        fun failure(path: String) = source(path).use { source -> source.open().use { reader ->
            try { reader.read(0,ByteArray(10),10); fail("failure accepted"); throw AssertionError() }
            catch (error: PlaybackFailureException) { error.failure }
        } }
        try {
            source("/good").use { it.open().use { reader -> assertEquals(10,reader.read(0,ByteArray(10),10)) } }
            val failed=failure("/bad")
            assertEquals(502,failed.httpStatus)
            val cloud=failed.json().getJSONObject("cloud")
            assertEquals("quark",cloud.getString("provider"))
            assertEquals("link",cloud.getString("step")); assertEquals("dns",cloud.getString("error"))
            assertEquals("43010",cloud.getString("provider_code"))
            // The first try, the gateway retry, and two waited retries for a lookup the network failed.
            assertEquals(4,cloud.getInt("attempts")); assertTrue(cloud.getBoolean("from_start"))
            assertTrue(cloud.getLong("elapsed_ms") in 0..5000)
            assertTrue(cloud.getInt("sources_ok")>=1); assertTrue(cloud.getLong("since_ok_s") in 0..60)
            val odd=failure("/odd").cloud!!
            assertEquals("",odd.getString("step")); assertEquals("",odd.getString("error")); assertEquals("",odd.getString("provider_code"))
            assertEquals("",odd.getString("refusal"))
            assertEquals(1,odd.getInt("attempts"))
            // the drive itself refused the address, twice like any 502.
            val declined=failure("/declined")
            assertEquals("cloud_refused",declined.reason);assertEquals("990043",declined.cloud!!.getString("provider_code"))
            assertEquals(2,declined.cloud!!.getInt("attempts"))
            // With the drive's own sentence, which the core has already checked.
            assertEquals("获取下载地址失败，请稍后再试",declined.cloud!!.getString("provider_message"))
            assertEquals("",cloud.getString("provider_message"))
            for (bad in listOf("%zz","a%2Fb","https%3A%2F%2Fcdn.invalid","a%0Ab","%E5%AD%97".repeat(81),"",null))
                assertEquals("$bad","",CloudStreamSource.providerMessage(bad))
            assertEquals("字".repeat(80),CloudStreamSource.providerMessage("%E5%AD%97".repeat(80)))
            assertEquals("login_required",failure("/signedout").reason)
            assertEquals("http_error",failed.reason);assertEquals("http_error",failure("/odd").reason)
            // the drive answered without an address; what the answer held is kept as counts and yes or no.
            val empty=failure("/noaddress")
            assertEquals("cloud_no_address",empty.reason);assertEquals(2,empty.cloud!!.getInt("attempts"))
            assertEquals("entries=1 own=yes url=empty size=same name=yes code=yes",empty.cloud!!.getString("link_shape"))
            assertEquals("",failure("/oddshape").cloud!!.getString("link_shape"));assertEquals("",declined.cloud!!.getString("link_shape"))
            // the storage's own code word for a 403.
            assertEquals("AccessDenied/0003-00000903",failure("/refused").cloud!!.getString("refusal"))
        } finally {upstream.stop(0)}
    }

    @Test fun revokedSourceDoesNotSendTheGatewayRetry() {
        val requests=AtomicInteger()
        val upstream=HttpServer.create(InetSocketAddress("127.0.0.1",0),0)
        lateinit var source: CloudStreamSource
        upstream.createContext("/file") { exchange ->
            requests.incrementAndGet();source.close();exchange.sendResponseHeaders(502,0);exchange.close()
        }
        upstream.start()
        try {
            source=CloudStreamSource(10,{CloudLink("http://127.0.0.1:${upstream.address.port}/file") {emptyMap()}},::localConnection)
            source.open().use { reader ->
                try {reader.read(0,ByteArray(10),10);fail("Revoked source accepted")}
                catch(error: PlaybackFailureException){assertEquals("cancelled",error.failure.reason)}
            }
            assertEquals(1,requests.get())
        } finally {source.close();upstream.stop(0)}
    }

    @Test fun interruptedBodyResumesAtFirstUnreadByteWithoutRepeatingMetadata() {
        val requests=AtomicInteger();val resolutions=AtomicInteger()
        val upstream=HttpServer.create(InetSocketAddress("127.0.0.1",0),0)
        val payload=ByteArray(10) {it.toByte()}
        upstream.createContext("/file") { exchange ->
            val first=requests.incrementAndGet()==1
            val offset=if(first)0 else 3
            assertEquals("bytes=$offset-",exchange.requestHeaders.getFirst("Range"))
            exchange.responseHeaders.add("Content-Range","bytes $offset-9/10")
            exchange.sendResponseHeaders(206,(10-offset).toLong())
            exchange.responseBody.write(payload,offset,if(first)3 else 7)
            exchange.close()
        }
        upstream.start()
        try {
            CloudStreamSource(10,{
                resolutions.incrementAndGet();CloudLink("http://127.0.0.1:${upstream.address.port}/file") {emptyMap()}
            },::localConnection).use { source ->
                source.open().use { reader ->
                    val result=java.io.ByteArrayOutputStream();val buffer=ByteArray(10)
                    while(result.size()<10) {
                        val count=reader.read(result.size().toLong(),buffer,buffer.size)
                        result.write(buffer,0,count)
                    }
                    assertArrayEquals(payload,result.toByteArray())
                }
                // Timeout diagnostics: two requests, one body resume, none still waiting.
                val read=source.readSnapshot()
                assertEquals(2L,read["origin_requests"]);assertEquals(1L,read["origin_body_retries"])
                assertEquals(0L,read["origin_waiting"]);assertEquals(3L,read["origin_offset"])
                assertEquals(206L,read["origin_status"]);assertTrue(read.getValue("origin_idle_ms")>=0)
                // What the drive sent is asked of the proxy behind the link, once for readers a moment apart.
                assertFalse("origin_received_bytes" in read)
                val asked=ArrayList<String>();source.received={asked.add(it);4096L}
                assertEquals(4096L,source.readSnapshot()["origin_received_bytes"]);source.readSnapshot()
                assertEquals(listOf("http://127.0.0.1:${upstream.address.port}/file"),asked)
                source.fork().use { assertEquals(4096L,it.readSnapshot()["origin_received_bytes"]) }
                // The render thread asks while a link refresh holds the source: it gets the last answer at once.
                val held=java.util.concurrent.CountDownLatch(1);val release=java.util.concurrent.CountDownLatch(1)
                val holder=Thread { synchronized(source) { held.countDown();release.await() } }.apply { start() }
                val asker=java.util.concurrent.Executors.newSingleThreadExecutor()
                try {
                    held.await()
                    // A query that waits on the lock fails here by timeout instead of hanging the test.
                    assertEquals(4096L,asker.submit<Long?> { source.readSnapshot()["origin_received_bytes"] }.get(500,java.util.concurrent.TimeUnit.MILLISECONDS))
                } finally { release.countDown();holder.join();asker.shutdownNow() }
            }
            assertEquals(2,requests.get());assertEquals(1,resolutions.get())
        } finally {upstream.stop(0)}
    }

    @Test fun permanentlyInterruptedBodyStopsAfterOneResume() {
        val requests=AtomicInteger()
        val upstream=HttpServer.create(InetSocketAddress("127.0.0.1",0),0)
        upstream.createContext("/file") { exchange ->
            requests.incrementAndGet();exchange.responseHeaders.add("Content-Range","bytes 0-9/10")
            exchange.sendResponseHeaders(206,10);exchange.close()
        }
        upstream.start()
        try {
            CloudStreamSource(10,{CloudLink("http://127.0.0.1:${upstream.address.port}/file") {emptyMap()}},::localConnection).use { source ->
                source.open().use { reader ->
                    try {reader.read(0,ByteArray(10),10);fail("Truncated body accepted")}
                    catch(error: PlaybackFailureException){assertEquals("stream_interrupted",error.failure.reason)}
                }
            }
            assertEquals(2,requests.get())
        } finally {upstream.stop(0)}
    }

    @Test fun onlyKnownUpstreamDenialCodesReachStreamDiagnostics() {
        for (code in listOf("cdn_cookie_missing","https://private.invalid/token","arbitrary_message")) {
            val upstream=HttpServer.create(InetSocketAddress("127.0.0.1",0),0)
            upstream.createContext("/file") { exchange ->
                exchange.responseHeaders.add("X-Thru3D-Upstream-Reason",code)
                exchange.sendResponseHeaders(403,0);exchange.close()
            }
            upstream.start()
            try {
                LocalStreamServer().use { local ->
                    val url=local.publish(CloudStreamSource(10,{CloudLink("http://127.0.0.1:${upstream.address.port}/file") {emptyMap()}},::localConnection),"video.mp4")
                    val connection=URL(url).openConnection() as HttpURLConnection
                    assertEquals(502,connection.responseCode);connection.disconnect()
                    assertEquals(if(code=="cdn_cookie_missing")code else "",local.failure(url)?.sourceCode)
                }
            } finally {upstream.stop(0)}
        }
    }

    @Test fun boundedReferenceRangesKeepSequentialBytesWithoutHoldingAFullFileBody() {
        val requests=AtomicInteger();val resolutions=AtomicInteger()
        val upstream=HttpServer.create(InetSocketAddress("127.0.0.1",0),0)
        upstream.createContext("/file") { exchange ->
            requests.incrementAndGet()
            val range=exchange.requestHeaders.getFirst("Range")!!.removePrefix("bytes=").split('-')
            val start=range[0].toInt();val end=range[1].toInt()
            assertEquals(minOf(bytes.lastIndex,start+65535),end)
            exchange.responseHeaders.add("Content-Range","bytes $start-$end/${bytes.size}")
            exchange.sendResponseHeaders(206,(end-start+1).toLong())
            runCatching {exchange.responseBody.write(bytes,start,end-start+1)};exchange.close()
        }
        upstream.start()
        try {
            CloudStreamSource(bytes.size.toLong(),{
                resolutions.incrementAndGet();CloudLink("http://127.0.0.1:${upstream.address.port}/file") {emptyMap()}
            },::localConnection).boundedRanges(65536).use { source ->
                source.open().use { reader ->
                    val output=java.io.ByteArrayOutputStream();val buffer=ByteArray(10000)
                    while(output.size()<bytes.size) {
                        val count=reader.read(output.size().toLong(),buffer,buffer.size);output.write(buffer,0,count)
                    }
                    assertArrayEquals(bytes,output.toByteArray())
                }
            }
            assertEquals((bytes.size+65535)/65536,requests.get());assertEquals(1,resolutions.get())
        } finally {upstream.stop(0)}
    }

    @Test fun aServerIgnoringTheBoundedEndCannotHoldAWholeReferenceFile() {
        val upstream=HttpServer.create(InetSocketAddress("127.0.0.1",0),0)
        upstream.createContext("/file") { exchange ->
            exchange.responseHeaders.add("Content-Range","bytes 0-999/1000");exchange.sendResponseHeaders(206,1000)
            runCatching {exchange.responseBody.write(ByteArray(1000))};exchange.close()
        }
        upstream.start()
        try {
            CloudStreamSource(1000,{CloudLink("http://127.0.0.1:${upstream.address.port}/file") {emptyMap()}},::localConnection).boundedRanges(64).use { source ->
                source.open().use { reader ->
                    try {reader.read(0,ByteArray(10),10);fail("Ignored range end accepted")}
                    catch(error: PlaybackFailureException){assertEquals("invalid_range",error.failure.reason)}
                }
            }
        } finally {upstream.stop(0)}
    }

    @Test fun aBusyCdnWaitsAndRetriesWithoutRefreshingTheAccountOrTicket() {
        val requests=AtomicInteger();val resolutions=AtomicInteger()
        val upstream=HttpServer.create(InetSocketAddress("127.0.0.1",0),0)
        upstream.createContext("/file") { exchange ->
            if(requests.incrementAndGet()<=2) {
                exchange.responseHeaders.add("X-Thru3D-Upstream-Reason","cdn_connections_limited");exchange.sendResponseHeaders(403,0)
            } else {
                exchange.responseHeaders.add("Content-Range","bytes 0-9/10");exchange.sendResponseHeaders(206,10)
                exchange.responseBody.write(ByteArray(10){42})
            }
            exchange.close()
        }
        upstream.start()
        try {
            CloudStreamSource(10,{
                resolutions.incrementAndGet();CloudLink("http://127.0.0.1:${upstream.address.port}/file") {emptyMap()}
            },::localConnection).boundedRanges(65536).use { source ->
                source.open().use { reader ->
                    val data=ByteArray(10);assertEquals(10,reader.read(0,data,10));assertArrayEquals(ByteArray(10){42},data)
                }
            }
            assertEquals(3,requests.get());assertEquals(1,resolutions.get())
        } finally {upstream.stop(0)}
    }

    @Test fun comicReadsRejectWholeResponsesAndDoNotRetryBusySources() {
        for (status in listOf(200,429,503)) {
            val requests=AtomicInteger(); val resolutions=AtomicInteger()
            val upstream=HttpServer.create(InetSocketAddress("127.0.0.1",0),0)
            upstream.createContext("/file") { exchange ->
                requests.incrementAndGet()
                if(status!=200)exchange.responseHeaders.add("X-Thru3D-Upstream-Reason","cdn_connections_limited")
                exchange.sendResponseHeaders(status,10)
                runCatching {exchange.responseBody.write(ByteArray(10))}; exchange.close()
            }
            upstream.start()
            try {
                CloudStreamSource(10,{
                    resolutions.incrementAndGet();CloudLink("http://127.0.0.1:${upstream.address.port}/file"){emptyMap()}
                },::localConnection).boundedRanges(1024).forArchiveReading().use { source ->
                    source.open().use { reader ->
                        assertThrows(PlaybackFailureException::class.java){reader.read(0,ByteArray(10),10)}
                    }
                }
                assertEquals(1,requests.get());assertEquals(1,resolutions.get())
            } finally {upstream.stop(0)}
        }
    }

    /** 115 let go of the films just left after ten-odd seconds; six waits gave up at five. */
    @Test fun aFilmsFirstReadOutwaitsABusyDriveButALaterOneDoesNot() {
        val requests=AtomicInteger();val busy=AtomicInteger(9)
        val upstream=HttpServer.create(InetSocketAddress("127.0.0.1",0),0)
        upstream.createContext("/file") { exchange ->
            requests.incrementAndGet()
            if(busy.getAndDecrement()>0) {
                exchange.responseHeaders.add("X-Thru3D-Upstream-Reason","cdn_connections_limited");exchange.sendResponseHeaders(403,-1)
            } else {
                val start=exchange.requestHeaders.getFirst("Range")!!.removePrefix("bytes=").substringBefore('-').toInt()
                exchange.responseHeaders.add("Content-Range","bytes $start-9/10");exchange.sendResponseHeaders(206,10L-start)
                exchange.responseBody.write(ByteArray(10-start){42})
            }
            exchange.close()
        }
        upstream.start()
        try {
            CloudStreamSource(10,{CloudLink("http://127.0.0.1:${upstream.address.port}/file") {emptyMap()}},::localConnection).use { source ->
                source.busyWaits=2L to 10_000L
                source.open().use { assertEquals(10,it.read(0,ByteArray(10),10)) }
                assertEquals(10,requests.get());assertEquals(9L,source.readSnapshot()["origin_busy_waits"])
                busy.set(9)
                source.open().use { reader -> assertThrows(PlaybackFailureException::class.java){reader.read(5,ByteArray(5),5)} }
                assertEquals("Once the film has started a read gives up after six waits",17,requests.get())
            }
        } finally {upstream.stop(0)}
    }
    @Test fun aBusyDriveIsAskedAtASteadyPaceWithinTheOpeningLimit() {
        val waits=CloudStreamSource.BUSY_STEP_MS to CloudStreamSource.OPENING_BUSY_MS
        assertEquals(listOf(250L,500L,750L,1000L,1250L,1500L),(0..5).map {CloudStreamSource.busyPauseMs(it,0,false,waits)})
        assertEquals(0L,CloudStreamSource.busyPauseMs(6,5250,false,waits))
        assertEquals(2000L,CloudStreamSource.busyPauseMs(6,5250,true,waits))
        assertEquals(2000L,CloudStreamSource.busyPauseMs(13,18_000,true,waits))
        assertEquals(0L,CloudStreamSource.busyPauseMs(13,18_001,true,waits))
    }
    @Test fun leavingAFilmEndsItsWaitForABusyDrive() {
        val asked=java.util.concurrent.CountDownLatch(1)
        val upstream=HttpServer.create(InetSocketAddress("127.0.0.1",0),0)
        upstream.createContext("/file") { exchange ->
            exchange.responseHeaders.add("X-Thru3D-Upstream-Reason","cdn_connections_limited");exchange.sendResponseHeaders(403,-1)
            exchange.close();asked.countDown()
        }
        upstream.start()
        try {
            val source=CloudStreamSource(10,{CloudLink("http://127.0.0.1:${upstream.address.port}/file") {emptyMap()}},::localConnection)
            source.busyWaits=60_000L to 600_000L
            val outcome=java.util.concurrent.CompletableFuture<String>()
            Thread {
                outcome.complete(try {source.open().read(0,ByteArray(10),10);"read"} catch(error: PlaybackFailureException){error.failure.reason})
            }.start()
            assertTrue(asked.await(20,java.util.concurrent.TimeUnit.SECONDS))
            source.close()
            assertEquals("cancelled",outcome.get(20,java.util.concurrent.TimeUnit.SECONDS))
        } finally {upstream.stop(0)}
    }

    @Test fun aPersistentlyBusyCdnStopsAfterSixWaitsWithoutAnAuthenticationRefresh() {
        val requests=AtomicInteger();val resolutions=AtomicInteger()
        val upstream=HttpServer.create(InetSocketAddress("127.0.0.1",0),0)
        upstream.createContext("/file") { exchange ->
            requests.incrementAndGet();exchange.responseHeaders.add("X-Thru3D-Upstream-Reason","cdn_connections_limited")
            exchange.responseHeaders.add("X-Thru3D-Upstream-Detail","pmt=2-2 active=1 idle_ms=4200")
            exchange.sendResponseHeaders(403,0);exchange.close()
        }
        upstream.start()
        try {
            CloudStreamSource(10,{
                resolutions.incrementAndGet();CloudLink("http://127.0.0.1:${upstream.address.port}/file") {emptyMap()}
            },::localConnection).use { source ->
                source.busyWaits=5L to 0L
                source.open().use { reader ->
                    try {reader.read(0,ByteArray(10),10);fail("Persistent busy response accepted")}
                    catch(error: PlaybackFailureException){
                        assertEquals("cdn_connections_limited",error.failure.sourceCode)
                        // named as the provider's connection limit, with its numbers, not as access denied.
                        assertEquals("connections_limited",error.failure.reason)
                        val cloud=error.failure.cloud!!
                        assertEquals("2-2",cloud.getString("provider_connections"))
                        assertEquals(1,cloud.getInt("other_reads"));assertEquals(4200L,cloud.getLong("since_read_ms"))
                    }
                }
            }
            assertEquals(7,requests.get());assertEquals(1,resolutions.get())
        } finally {upstream.stop(0)}
    }

    @Test fun connectionDetailKeepsNumbersOnly() {
        assertEquals(mapOf<String,Any>("other_reads" to 0,"since_read_ms" to -1L),CloudStreamSource.upstreamDetail("active=0 idle_ms=-1"))
        for(junk in listOf(null,"","pmt=2-2","active=1 idle_ms=5 host=cdn.example","pmt=1234-2 active=0 idle_ms=0","active=-1 idle_ms=0"))
            assertEquals(emptyMap<String,Any>(),CloudStreamSource.upstreamDetail(junk))
    }

    @Test fun upstreamHttpStatusSurvivesTheLocal502AndIsScopedToItsStream() {
        for (status in listOf(401, 403, 404, 410, 500)) {
            val upstream = HttpServer.create(InetSocketAddress("127.0.0.1", 0), 0)
            val requests = AtomicInteger()
            upstream.createContext("/file") { requests.incrementAndGet(); it.sendResponseHeaders(status, 0); it.close() }
            upstream.start()
            try {
                LocalStreamServer().use { local ->
                    val source = CloudStreamSource(10, { CloudLink("http://127.0.0.1:${upstream.address.port}/file") { emptyMap() } }, ::localConnection)
                    val url = local.publish(source, "video.mkv")
                    val unrelated = local.publish(object : StreamSource {
                        override val size = 10L
                        override fun open() = object : StreamSource.Reader {
                            override fun read(offset: Long, buffer: ByteArray, length: Int) = length
                            override fun close() {}
                        }
                    }, "other.mkv")
                    val c = URL(url).openConnection() as HttpURLConnection
                    assertEquals(502, c.responseCode); c.disconnect()
                    assertEquals(status, local.failure(url)?.httpStatus)
                    assertEquals(PlaybackFailure.http(status).reason, local.failure(url)?.reason)
                    assertNull(local.failure(unrelated))
                    assertEquals(if (status in listOf(401, 403, 410)) 2 else 1, requests.get())
                    local.revoke(url)
                    assertNull(local.failure(url))
                }
            } finally { upstream.stop(0) }
        }
    }

    @Test fun recoveredRefreshAndNonMediaResponsesHaveDifferentDiagnostics() {
        val upstream = HttpServer.create(InetSocketAddress("127.0.0.1", 0), 0)
        upstream.createContext("/expired") { it.sendResponseHeaders(403, 0); it.close() }
        upstream.createContext("/valid") { exchange ->
            exchange.responseHeaders.add("Content-Range", "bytes 0-9/10")
            exchange.sendResponseHeaders(206, 10); exchange.responseBody.write(ByteArray(10)); exchange.close()
        }
        upstream.createContext("/html") { exchange ->
            exchange.responseHeaders.add("Content-Type", "text/html")
            exchange.responseHeaders.add("Content-Range", "bytes 0-9/10")
            exchange.sendResponseHeaders(206, 10); exchange.responseBody.write(ByteArray(10)); exchange.close()
        }
        upstream.start()
        try {
            LocalStreamServer().use { local ->
                val resolutions = AtomicInteger()
                val recovered = local.publish(CloudStreamSource(10, {
                    CloudLink("http://127.0.0.1:${upstream.address.port}/" + if (resolutions.incrementAndGet() == 1) "expired" else "valid") { emptyMap() }
                }, ::localConnection), "recovered.mkv")
                URL(recovered).openStream().use { assertEquals(10, it.readBytes().size) }
                assertNull(local.failure(recovered))
                val html = local.publish(CloudStreamSource(10, { CloudLink("http://127.0.0.1:${upstream.address.port}/html") { emptyMap() } }, ::localConnection), "html.mkv")
                val c = URL(html).openConnection() as HttpURLConnection
                assertEquals(502, c.responseCode); c.disconnect()
                assertEquals("not_media", local.failure(html)?.reason)
                assertEquals(206, local.failure(html)?.httpStatus)
                assertNull(local.failure(recovered))
            }
        } finally { upstream.stop(0) }
    }

    @Test fun successfulReadClearsPreviousFailureAndCancellationIsNotAFailure() {
        val mode = AtomicInteger()
        LocalStreamServer().use { local ->
            val url = local.publish(object : StreamSource {
                override val size = 10L
                override fun open() = object : StreamSource.Reader {
                    override fun read(offset: Long, buffer: ByteArray, length: Int): Int {
                        when (mode.get()) {
                            0 -> throw java.net.SocketTimeoutException("Read timed out")
                            2 -> throw PlaybackFailureException(PlaybackFailure("cancelled", "reading", "Cancelled"))
                        }
                        return length
                    }
                    override fun close() {}
                }
            }, "retry.mkv")
            val failed = URL(url).openConnection() as HttpURLConnection
            assertEquals(502, failed.responseCode); failed.disconnect()
            assertEquals("network_timeout", local.failure(url)?.reason)
            mode.set(1)
            URL(url).openStream().use { assertEquals(10, it.readBytes().size) }
            assertNull(local.failure(url))
            mode.set(2)
            val cancelled = URL(url).openConnection() as HttpURLConnection
            assertEquals(502, cancelled.responseCode); cancelled.disconnect()
            assertNull(local.failure(url))
        }
    }

    @Test fun delayedFailureOfAnOldSeekCannotOverwriteANewerSuccessfulRead() {
        val entered = java.util.concurrent.CountDownLatch(1)
        val resume = java.util.concurrent.CountDownLatch(1)
        val readers = AtomicInteger()
        val executor = Executors.newSingleThreadExecutor()
        try {
            LocalStreamServer().use { local ->
                val url = local.publish(object : StreamSource {
                    override val size = 10L
                    override fun open(): StreamSource.Reader {
                        val index = readers.incrementAndGet()
                        return object : StreamSource.Reader {
                            override fun read(offset: Long, buffer: ByteArray, length: Int): Int {
                                if (index == 1) {
                                    entered.countDown()
                                    check(resume.await(5, java.util.concurrent.TimeUnit.SECONDS))
                                    throw java.net.SocketTimeoutException("Old seek timed out")
                                }
                                return length
                            }
                            override fun close() {}
                        }
                    }
                }, "seek.mkv")
                val old = executor.submit<Int> {
                    val c = URL(url).openConnection() as HttpURLConnection
                    try { c.responseCode } finally { c.disconnect() }
                }
                assertTrue(entered.await(5, java.util.concurrent.TimeUnit.SECONDS))
                URL(url).openStream().use { assertEquals(10, it.readBytes().size) }
                resume.countDown()
                assertEquals(502, old.get(5, java.util.concurrent.TimeUnit.SECONDS).toInt())
                assertNull(local.failure(url))
            }
        } finally { resume.countDown(); executor.shutdownNow() }
    }
    @Test fun archiveLocalRangesAreExactAndShareOneAddressForALargeSource() {
        val size=3_000_000_000L
        val ranges=java.util.concurrent.CopyOnWriteArrayList<Pair<Long,Long>>()
        val resolutions=AtomicInteger()
        val upstream=HttpServer.create(InetSocketAddress("127.0.0.1",0),0)
        upstream.createContext("/file") { exchange ->
            val parts=exchange.requestHeaders.getFirst("Range")!!.removePrefix("bytes=").split('-')
            val start=parts[0].toLong();val end=parts[1].toLong()
            ranges.add(start to end)
            val body=ByteArray((end-start+1).toInt()){((start+it)%251).toByte()}
            exchange.responseHeaders.add("Content-Range","bytes $start-$end/$size")
            exchange.sendResponseHeaders(206,body.size.toLong())
            runCatching {exchange.responseBody.write(body)};exchange.close()
        }
        upstream.start()
        try {
            val source=CloudStreamSource(size,{
                resolutions.incrementAndGet();CloudLink("http://127.0.0.1:${upstream.address.port}/file"){emptyMap()}
            },::localConnection).boundedRanges(1024*1024).forArchiveReading()
            source.prepare()
            // Simulate a long reading session without sleeping five minutes.
            source.javaClass.getDeclaredField("resolvedAt").apply {isAccessible=true}
                .setLong(source,System.nanoTime()-360_000_000_000L)
            LocalStreamServer().use { local ->
                val location=local.publish(source,"book.zip")
                fun read(start:Long,end:Long) {
                    val request=URL(location).openConnection() as HttpURLConnection
                    request.setRequestProperty("Range","bytes=$start-$end")
                    try {
                        assertEquals(206,request.responseCode)
                        val body=request.inputStream.use {it.readBytes()}
                        assertEquals((end-start+1).toInt(),body.size)
                        assertEquals((start%251).toByte(),body.first());assertEquals((end%251).toByte(),body.last())
                    } finally {request.disconnect()}
                }
                read(0,0)
                read(size-131072,size-1)
                read(100,131171)
                read(10_000_000,12_499_999)
            }
            assertEquals(1,resolutions.get())
            assertEquals(listOf(0L to 0L,(size-131072) to (size-1),100L to 131171L,
                10_000_000L to 11_048_575L,11_048_576L to 12_097_151L,12_097_152L to 12_499_999L),ranges.toList())
            println("Archive 3GB source: address_resolutions=${resolutions.get()} upstream_ranges=${ranges.size}")
        } finally {upstream.stop(0)}
    }

    @Test fun archiveProxyRefreshDoesNotRepeatObjectLookup() {
        val requests=AtomicInteger();val resolutions=AtomicInteger()
        val upstream=HttpServer.create(InetSocketAddress("127.0.0.1",0),0)
        upstream.createContext("/file") { exchange ->
            assertEquals("1",exchange.requestHeaders.getFirst("X-Thru3D-Archive-Read"))
            if(requests.incrementAndGet()==1) {exchange.sendResponseHeaders(403,0)}
            else {exchange.responseHeaders.add("Content-Range","bytes 0-9/10");exchange.sendResponseHeaders(206,10);exchange.responseBody.write(ByteArray(10))}
            exchange.close()
        }
        upstream.start()
        try {
            CloudStreamSource(10,{
                resolutions.incrementAndGet();CloudLink("http://127.0.0.1:${upstream.address.port}/file"){emptyMap()}
            },linkConnection={uri,_->localConnection(uri)}).boundedRanges(64).forArchiveReading().use {source ->
                source.open().use {assertEquals(10,it.read(0,ByteArray(10),10))}
            }
            assertEquals(2,requests.get());assertEquals(1,resolutions.get())
        } finally {upstream.stop(0)}
    }

    @Test fun archiveRateLimitNeverRefreshesAnAddressOrRetries() {
        for(code in listOf("cdn_connections_limited","cdn_rate_limited")) {
            val requests=AtomicInteger();val resolutions=AtomicInteger()
            val upstream=HttpServer.create(InetSocketAddress("127.0.0.1",0),0)
            upstream.createContext("/file") {exchange ->
                requests.incrementAndGet();exchange.responseHeaders.add("X-Thru3D-Upstream-Reason",code)
                exchange.sendResponseHeaders(403,0);exchange.close()
            }
            upstream.start()
            try {
                CloudStreamSource(10,{
                    resolutions.incrementAndGet();CloudLink("http://127.0.0.1:${upstream.address.port}/file"){emptyMap()}
                },::localConnection).boundedRanges(64).forArchiveReading().use {source ->
                    source.open().use {reader ->
                        assertThrows(PlaybackFailureException::class.java){reader.read(0,ByteArray(10),10)}
                    }
                }
                assertEquals(1,requests.get());assertEquals(1,resolutions.get())
            } finally {upstream.stop(0)}
        }
    }

    @Test fun aNewArchiveReaderRetiresAnObsoletePacedRangeBeforeItCanConnect() {
        val requests=AtomicInteger();val resolutions=AtomicInteger()
        val upstream=HttpServer.create(InetSocketAddress("127.0.0.1",0),0)
        upstream.createContext("/file") {exchange ->
            requests.incrementAndGet();exchange.responseHeaders.add("Content-Range","bytes 0-9/10")
            exchange.sendResponseHeaders(206,10);exchange.responseBody.write(ByteArray(10));exchange.close()
        }
        upstream.start()
        try {
            CloudStreamSource(10,{
                resolutions.incrementAndGet();CloudLink("http://127.0.0.1:${upstream.address.port}/file"){emptyMap()}
            },::localConnection).boundedRanges(64).forArchiveReading().use {source ->
                val obsolete=source.open()
                source.open().use {latest ->
                    assertThrows(PlaybackFailureException::class.java){obsolete.read(0,ByteArray(10),10)}
                    assertEquals(10,latest.read(0,ByteArray(10),10))
                }
                obsolete.close()
            }
            assertEquals(1,resolutions.get());assertEquals(1,requests.get())
        } finally {upstream.stop(0)}
    }

    /** one 115 range got no response for 20 s and the whole disc preflight failed. */
    @Test fun stalledResponseIsRetriedOnceOnAFreshConnection() {
        val requests=AtomicInteger()
        val upstream=HttpServer.create(InetSocketAddress("127.0.0.1",0),0)
        val payload=ByteArray(10) {it.toByte()}
        upstream.createContext("/file") { exchange ->
            // The stalled first answer is abandoned by the client; it must not fail the fixture.
            if(requests.incrementAndGet()==1) { runCatching { Thread.sleep(1500) }; exchange.close(); return@createContext }
            exchange.responseHeaders.add("Content-Range","bytes 0-9/10")
            exchange.sendResponseHeaders(206,10)
            runCatching { exchange.responseBody.use { it.write(payload) } }
            exchange.close()
        }
        upstream.start()
        try {
            CloudStreamSource(10,{CloudLink("http://127.0.0.1:${upstream.address.port}/file") {emptyMap()}},::localConnection).use { source ->
                source.readTimeouts=300 to 1000
                source.open().use { reader ->
                    val buffer=ByteArray(10)
                    assertEquals(10,reader.read(0,buffer,10));assertArrayEquals(payload,buffer)
                }
                assertEquals(1L,source.readSnapshot()["origin_timeout_retries"])
                assertEquals(0L,source.readSnapshot()["origin_waiting"])
            }
            assertEquals(2,requests.get())
        } finally {upstream.stop(0)}
    }

    @Test fun secondStalledResponseStillFails() {
        val requests=AtomicInteger()
        val upstream=HttpServer.create(InetSocketAddress("127.0.0.1",0),0)
        upstream.createContext("/file") { exchange ->
            requests.incrementAndGet();runCatching { Thread.sleep(1500) };exchange.close()
        }
        upstream.start()
        try {
            CloudStreamSource(10,{CloudLink("http://127.0.0.1:${upstream.address.port}/file") {emptyMap()}},::localConnection).use { source ->
                source.readTimeouts=200 to 200
                source.open().use { reader ->
                    try {reader.read(0,ByteArray(10),10);fail("A second stall was accepted")}
                    catch(error: PlaybackFailureException){assertEquals("network_timeout",error.failure.reason)}
                }
            }
            // The client gives up after 200 ms; on a busy computer the fixture may only now get to the second request.
            val deadline=System.nanoTime()+10_000_000_000L
            while(requests.get()<2&&System.nanoTime()<deadline)Thread.sleep(10)
            assertEquals(2,requests.get())
        } finally {upstream.stop(0)}
    }
}
