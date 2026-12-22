package org.vrpassthroughplayer.plugin

import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Assume.assumeTrue
import org.junit.Test
import java.io.Closeable
import java.net.ServerSocket
import java.net.URI
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicInteger

class MediaServerClientTest {
    internal data class Reply(val code: Int = 200, val headers: String = "", val body: ByteArray, val declaredLength: Int? = body.size)
    internal class Fixture(val handle: (String, Map<String, String>, String) -> Reply) : Closeable {
        private val socket = ServerSocket(0, 50, java.net.InetAddress.getByName("127.0.0.1"))
        val url = "http://127.0.0.1:${socket.localPort}"
        private val pool = Executors.newCachedThreadPool { Thread(it).apply { isDaemon = true } }
        init { pool.execute { while (!socket.isClosed) {
            val peer = try { socket.accept() } catch (_: Exception) { break }
            pool.execute { peer.use {
                val input = peer.getInputStream()
                fun line(): String { val out = StringBuilder(); while (true) { val b = input.read(); if (b < 0 || b == 10) return out.toString().trimEnd('\r'); out.append(b.toChar()) } }
                val request = line(); val headers = HashMap<String, String>()
                while (true) { val l = line(); if (l.isEmpty()) break; headers[l.substringBefore(':').lowercase()] = l.substringAfter(':').trim() }
                val body = ByteArray(headers["content-length"]?.toInt() ?: 0)
                var at = 0; while (at < body.size) { val n = input.read(body, at, body.size - at); if (n < 0) break; at += n }
                val response = handle(request, headers, String(body, Charsets.UTF_8))
                runCatching { peer.getOutputStream().apply {
                    val length = response.declaredLength?.let { "Content-Length: $it\r\n" }.orEmpty()
                    write(("HTTP/1.1 ${response.code} Test\r\n${length}Connection: close\r\n${response.headers}\r\n").toByteArray())
                    write(response.body); flush()
                } }
            } }
        } } }
        override fun close() { socket.close(); pool.shutdownNow() }
    }
    @Test fun isoTypeSurvivesOpaqueServerUrlsAndRepeatedProxyRanges() {
        val bytes = ByteArray(700000) { (it % 251).toByte() }
        for (provider in listOf("emby", "jellyfin", "xbvr")) {
            val paths = if (provider == "xbvr") listOf("Film.ISO") else listOf("G:\\discs\\Film.ISO", "")
            for (path in paths) {
                val metadataRequests = AtomicInteger()
                Fixture { request, headers, _ ->
                    val target = URI(request.split(' ')[1]).path
                    if (target.endsWith("/PlaybackInfo") || target.endsWith("/api/scene/7")) {
                        metadataRequests.incrementAndGet()
                        val file = JSONObject().put("Id", "source").put("Protocol", "File")
                            .put("Size", bytes.size).put("SupportsDirectPlay", true).put("Path", path).put("Container", "iso")
                        val data = if (provider == "xbvr") JSONObject().put("id", 7).put("file", org.json.JSONArray().put(
                            JSONObject().put("id", 11).put("type", "video").put("filename", path).put("size", bytes.size).put("video_width", 1920)))
                        else JSONObject().put("MediaSources", org.json.JSONArray().put(file))
                        Reply(body = data.toString().toByteArray())
                    } else {
                        val range = headers.getValue("range").removePrefix("bytes=").split('-', limit = 2)
                        val start = range[0].toInt(); val end = range[1].toIntOrNull() ?: bytes.lastIndex
                        Reply(206, "Content-Range: bytes $start-$end/${bytes.size}\r\nContent-Type: application/octet-stream\r\n",
                            bytes.copyOfRange(start, end + 1))
                    }
                }.use { fixture -> LocalStreamServer().use { local ->
                    val account = MediaServerAccount("iso-fixture", "Test", fixture.url, "", provider, "user1")
                    val library = MediaServerLibrary({ null }, { local }, { 1 }, emit = { _, _ -> }, getAccount = { account })
                    try {
                        val url = library.playable(MediaLibraryUri.scene(account.id, if (provider == "xbvr") "7" else "1"))
                        assertTrue(URI(url).path.endsWith("/video.iso"))
                        for (offset in listOf(32768, 524288, 0)) {
                            val c = URI(url).toURL().openConnection() as java.net.HttpURLConnection
                            try {
                                c.setRequestProperty("Range", "bytes=$offset-${offset + 2047}")
                                assertEquals(206, c.responseCode)
                                assertArrayEquals(bytes.copyOfRange(offset, offset + 2048), c.inputStream.use { it.readBytes() })
                            } finally { c.disconnect() }
                        }
                        assertEquals(1, metadataRequests.get())
                    } finally { library.close() }
                } }
            }
        }
    }
    @Test fun identityRejectsSecretsAndPreservesServerScope() {
        val uri = MediaLibraryUri.scene("abc-123", "89")
        assertEquals("abc-123" to "89", MediaLibraryUri.parse(uri))
        for (bad in listOf("medialib://user:key@abc/scene/89", "$uri?apikey=secret", "$uri/../2", "http://abc/scene/89"))
            assertThrows(MediaServerFailure::class.java) { MediaLibraryUri.parse(bad) }
        assertNotEquals(uri, MediaLibraryUri.scene("other", "89"))
    }
    @Test fun stashSpriteFallbackUsesFirstCueAndRejectsInvalidRectangles() {
        val base = URI("http://nas:9999/scene/hash_thumbs.vtt")
        val cue = StashClient.spriteCover(base, "WEBVTT\n\n00:00:00.000 --> 00:00:10.000\nhash_sprite.jpg#xywh=160,80,160,80\n")!!
        assertEquals("http://nas:9999/scene/hash_sprite.jpg", cue.uri.toString())
        assertEquals(160, cue.x); assertEquals(80, cue.y); assertEquals(160, cue.width); assertEquals(80, cue.height)
        for (rect in listOf("-1,0,160,80", "0,0,0,80", "0,0,999999,80", "0,0,x,80", "0,0,80"))
            assertNull(StashClient.spriteCover(base, "hash.jpg#xywh=$rect"))
        assertNull(StashClient.spriteCover(base, "WEBVTT\n"))
    }
    @Test fun filtersHaveExplicitAllAnyExclusionAndVariables() {
        val v = StashClient.variables(JSONObject("""{"q":"quote\"\\中","tags":["1","2","1"],"exclude_tags":["1","3"],"performers":["5"],"watched":false,"min_duration":600,"page":2}"""))
        assertEquals("quote\"\\中", v.getJSONObject("page").getString("q"))
        val c = v.getJSONObject("criteria")
        assertEquals("INCLUDES_ALL", c.getJSONObject("tags").getString("modifier"))
        assertEquals("[\"1\",\"2\"]", c.getJSONObject("tags").getJSONArray("value").toString())
        assertEquals("[\"3\"]", c.getJSONObject("tags").getJSONArray("excludes").toString())
        assertEquals("INCLUDES", c.getJSONObject("performers").getString("modifier"))
        assertEquals("EQUALS", c.getJSONObject("play_count").getString("modifier"))
        assertEquals(599, c.getJSONObject("duration").getInt("value"))
        val exclusion = StashClient.variables(JSONObject("""{"exclude_tags":["9"]}""")).getJSONObject("criteria").getJSONObject("tags")
        assertEquals("EXCLUDES", exclusion.getString("modifier")); assertFalse(exclusion.has("excludes"))
        assertThrows(MediaServerFailure::class.java) { StashClient.variables(JSONObject("""{"tags":["not-an-id"]}""")) }
    }
    @Test fun scopeAndAddressValidationPreserveProxyPath() {
        val a = MediaServerAccount("id", "test", MediaServerAccount.address("https://nas.test/stash/"), "secret")
        assertEquals("https://nas.test/stash/graphql", a.endpoint("graphql").toString())
        assertTrue(a.accepts(URI("https://nas.test:443/scene/1/stream?signature=x")))
        for (u in listOf("http://nas.test/a", "https://nas.test.evil/a", "https://nas.test:8443/a", "https://user@nas.test/a")) assertFalse(a.accepts(URI(u)))
        for (u in listOf("file:///tmp", "https://user:pass@nas/", "http://nas/?key=x")) assertThrows(MediaServerFailure::class.java) { MediaServerAccount.address(u) }
        assertFalse(a.json().has("key"))
    }
    @Test fun graphqlErrorsAndForeignRedirectDoNotExposeCredentials() {
        Fixture { _, _, _ -> Reply(body = """{"errors":[{"message":"private-secret-url"}]}""".toByteArray()) }.use { fixture ->
            val a = MediaServerAccount("id", "test", fixture.url, "secret")
            MediaServerHttp(a).use { http ->
                val error = assertThrows(MediaServerFailure::class.java) { StashClient(a, http).probe() }
                assertEquals("Server query unsupported", error.message)
            }
        }
        Fixture { _, _, _ -> Reply(302, "Location: https://foreign.invalid/\r\n", byteArrayOf()) }.use { fixture ->
            val a = MediaServerAccount("id", "test", fixture.url, "secret")
            MediaServerHttp(a).use { http -> assertEquals("Media address differs from server",
                assertThrows(MediaServerFailure::class.java) { http.bytes(URI(fixture.url), 100) }.code) }
        }
    }
    @Test fun httpFailuresKeepStatusWithoutPublishingServerBodies() {
        for (status in listOf(401, 403, 500)) {
            Fixture { _, _, _ -> Reply(status, body = "private-server-body".toByteArray()) }.use { fixture ->
                val account = MediaServerAccount("fixture", "Test", fixture.url, "private-key")
                MediaServerHttp(account).use { http ->
                    val error = assertThrows(MediaServerFailure::class.java) { http.bytes(URI(fixture.url), 100) }
                    assertEquals(status, error.httpStatus)
                    assertEquals(if (status in listOf(401, 403)) "Server authentication required" else "Server request failed", error.code)
                    assertFalse(error.message.orEmpty().contains("private"))
                }
            }
        }
    }
    @Test fun actualRangeSeekAndLocalProxyPreserveBytes() {
        val bytes = ByteArray(180000) { (it % 251).toByte() }
        val requests = AtomicInteger()
        Fixture { _, headers, _ ->
            requests.incrementAndGet()
            val r = headers.getValue("range").removePrefix("bytes=").split('-')
            val start = r[0].toInt(); val end = r[1].toIntOrNull() ?: bytes.lastIndex
            Reply(if (headers["apikey"] == "fixture-key") 206 else 403,
                "Content-Range: bytes $start-$end/${bytes.size}\r\nContent-Type: video/mp4\r\n", bytes.copyOfRange(start, end + 1))
        }.use { fixture ->
            val a = MediaServerAccount("id", "test", fixture.url, "fixture-key")
            val source = HttpRangeStreamSource(a) { MediaStreamLink(URI(fixture.url), "identity") }
            assertEquals(bytes.size.toLong(), source.size)
            source.open().use { reader ->
                val buffer = ByteArray(80)
                assertEquals(80, reader.read(10, buffer, 80)); assertArrayEquals(bytes.copyOfRange(10, 90), buffer)
                reader.read(90, buffer, 80); assertEquals(2, requests.get())
                reader.read(90000, buffer, 80); assertArrayEquals(bytes.copyOfRange(90000, 90080), buffer)
            }
            LocalStreamServer().use { local ->
                val url = local.publish(source, "fixture.mp4")
                val c = URI(url).toURL().openConnection() as java.net.HttpURLConnection
                c.setRequestProperty("Range", "bytes=150000-150039")
                assertEquals(206, c.responseCode)
                assertArrayEquals(bytes.copyOfRange(150000, 150040), c.inputStream.use { it.readBytes() }); c.disconnect()
                local.revoke(url)
                assertThrows(MediaServerFailure::class.java) { source.open() }
            }
        }
    }
    /** A server that answers 206, sends one byte and stops: no request is waiting, a reader is. */
    @Test fun bodyStoppedMidwayReadsAsWaitingOnTheServer() {
        val bytes = ByteArray(10) { it.toByte() }
        val go = java.util.concurrent.CountDownLatch(1)
        val server = ServerSocket(0, 50, java.net.InetAddress.getByName("127.0.0.1"))
        val pool = Executors.newCachedThreadPool { Thread(it).apply { isDaemon = true } }
        pool.execute { while (!server.isClosed) {
            val peer = try { server.accept() } catch (_: Exception) { break }
            pool.execute { runCatching { peer.use {
                val input = peer.getInputStream(); var range = ""
                while (true) {
                    val line = StringBuilder()
                    while (true) { val b = input.read(); if (b < 0 || b == 10) break; line.append(b.toChar()) }
                    val text = line.toString().trim(); if (text.isEmpty()) break
                    if (text.lowercase().startsWith("range:")) range = text.substringAfter('=')
                }
                val start = range.substringBefore('-').toInt(); val end = range.substringAfter('-').toIntOrNull() ?: bytes.lastIndex
                val out = peer.getOutputStream()
                out.write("HTTP/1.1 206 Partial Content\r\nContent-Range: bytes $start-$end/${bytes.size}\r\nContent-Length: ${end - start + 1}\r\nContent-Type: video/mp4\r\nConnection: close\r\n\r\n".toByteArray())
                out.write(bytes, start, 1); out.flush()
                if (end > start) { go.await(); out.write(bytes, start + 1, end - start); out.flush() }
            } } }
        } }
        try {
            val url = "http://127.0.0.1:${server.localPort}"
            HttpRangeStreamSource(MediaServerAccount("id", "test", url, "fixture-key")) { MediaStreamLink(URI(url), "identity") }.use { source ->
                source.open().use { reader ->
                    val buffer = ByteArray(10)
                    assertEquals(1, reader.read(2, buffer, 10)) // Skips two bytes of a wider range, or starts at 2: either way the body then stops.
                    val rest = pool.submit<Int> { reader.read(3, buffer, 7) }
                    var seen = emptyMap<String, Long>()
                    for (attempt in 0 until 200) { seen = source.readSnapshot(); if (seen["origin_reading"] == 1L) break; Thread.sleep(10) }
                    assertEquals(1L, seen["origin_reading"]); assertEquals(0L, seen["origin_waiting"])
                    go.countDown()
                    assertTrue(rest.get(5, java.util.concurrent.TimeUnit.SECONDS) > 0)
                    assertEquals(0L, source.readSnapshot()["origin_reading"])
                }
            }
        } finally { go.countDown(); server.close(); pool.shutdownNow() }
    }
    @Test fun ignoresRangeAndInvalidContentFailBeforePublication() {
        for ((status, headers) in listOf(200 to "", 206 to "Content-Range: bytes 1-1/10\r\n", 206 to "Content-Range: bytes 0-0/10\r\nContent-Type: text/html\r\n")) {
            Fixture { _, _, _ -> Reply(status, headers, byteArrayOf(1)) }.use { fixture ->
                val a = MediaServerAccount("id", "test", fixture.url, "")
                assertThrows(MediaServerFailure::class.java) { HttpRangeStreamSource(a) { MediaStreamLink(URI(fixture.url), "id") } }
            }
        }
    }

    /** an address that answers every byte range with the whole file (200). */
    @Test fun videoWithoutByteRangesPlaysWholeAndDiscsAndOtherFilesStillRefuse() {
        val film = ByteArray(50_000) { (it % 251).toByte() }
        Fixture { _, _, _ -> Reply(200, "Accept-Ranges: none\r\n", film) }.use { fixture ->
            val a = MediaServerAccount("id", "test", fixture.url, "")
            fun link(name: String) = MediaStreamLink(URI(fixture.url), "id", basename = name)
            HttpRangeStreamSource(a, serverVideo = true, fallbackLog = {}) { link("film.mp4") }.use { source ->
                assertEquals(film.size.toLong(), source.size); assertTrue(source.wholeFileResponse)
                source.open().use { reader ->
                    val sample = ByteArray(16)
                    for (offset in listOf(0, 40_000, 100)) { // From the start, then past the part before a seek.
                        val count = reader.read(offset.toLong(), sample, sample.size)
                        assertTrue(count > 0)
                        assertArrayEquals(film.copyOfRange(offset, offset + count), sample.copyOf(count))
                    }
                }
            }
            // A disc image and everything that is not a video are read all over the file: refused, and why is recorded.
            for (open in listOf<() -> HttpRangeStreamSource>(
                { HttpRangeStreamSource(a, serverVideo = true, fallbackLog = {}) { link("film.iso") } },
                { HttpRangeStreamSource(a, fallbackLog = {}) { link("comic.cbz") } })) {
                val error = assertThrows(MediaServerFailure::class.java) { open().close() }
                assertEquals("Server does not support seeking", error.code)
                assertEquals("status=200 accept_ranges=none length=known", error.serverDetail)
            }
        }
    }
    @Test fun remoteAddressWithoutByteRangesIsReadThroughTheServerWhenThatHasThem() {
        val film = ByteArray(50_000) { (it % 251).toByte() }
        for (serverAnswer in listOf("ranges", "placeholder", "whole", "missing")) {
            val failed = AtomicInteger()
            Fixture { request, headers, _ ->
                val range = headers["range"].orEmpty().removePrefix("bytes=").split('-')
                val start = range[0].toIntOrNull() ?: 0; val end = range.getOrNull(1)?.toIntOrNull() ?: film.lastIndex
                when {
                    request.contains("/remote") || serverAnswer == "whole" -> Reply(200, "", film)
                    serverAnswer == "ranges" -> Reply(206, "Content-Range: bytes $start-$end/${film.size}\r\n", film.copyOfRange(start, end + 1))
                    serverAnswer == "placeholder" -> Reply(206, "Content-Range: bytes 0-0/1\r\n", byteArrayOf(1))
                    else -> Reply(404, "", ByteArray(0))
                }
            }.use { fixture ->
                val a = MediaServerAccount("id", "test", fixture.url, "")
                HttpRangeStreamSource(a, serverVideo = true, remoteFailed = { failed.incrementAndGet() }, fallbackLog = {}) {
                    MediaStreamLink(URI(fixture.url + "/remote"), "id", remote = true, basename = "film.mkv",
                        server = MediaStreamLink(URI(fixture.url + "/server"), "id", basename = "film.mkv"))
                }.use { source ->
                    assertEquals(serverAnswer, film.size.toLong(), source.size)
                    assertEquals(serverAnswer, serverAnswer != "ranges", source.wholeFileResponse)
                    assertEquals(serverAnswer, serverAnswer == "ranges", !source.original().remote)
                    assertEquals(1, failed.get())
                    source.open().use { reader ->
                        val sample = ByteArray(16)
                        val count = reader.read(30_000, sample, sample.size)
                        assertArrayEquals(serverAnswer, film.copyOfRange(30_000, 30_000 + count), sample.copyOf(count))
                    }
                }
            }
        }
    }

    @Test fun fileLabelledAsTextPlaysAndRefusedPageNamesItsType() {
        // fnOS log a valid ranged answer was refused for its type alone.
        for (type in listOf("text/vnd.trolltech.linguist", "text/plain; charset=utf-8")) {
            Fixture { _, _, _ -> Reply(206, "Content-Range: bytes 0-0/10\r\nContent-Type: $type\r\n", byteArrayOf(1)) }.use { fixture ->
                val a = MediaServerAccount("id", "test", fixture.url, "")
                HttpRangeStreamSource(a) { MediaStreamLink(URI(fixture.url), "id") }.use { assertEquals(10L, it.size) }
            }
        }
        Fixture { _, _, _ -> Reply(206, "Content-Range: bytes 0-0/10\r\nContent-Type: Text/HTML; charset=utf-8\r\n", byteArrayOf(1)) }.use { fixture ->
            val a = MediaServerAccount("id", "test", fixture.url, "")
            val error = assertThrows(MediaServerFailure::class.java) { HttpRangeStreamSource(a) { MediaStreamLink(URI(fixture.url), "id") } }
            assertEquals("text/html", error.mediaType)
            val failure = PlaybackFailure.from(error, "resolving")
            assertEquals("not_media", failure.reason)
            assertEquals("Invalid media response, Content-Type text/html", failure.detail)
        }
    }

    @Test fun archiveRangesAreBoundedAndContinueAcrossWindows() {
        val bytes = ByteArray(4096) { (it % 251).toByte() }
        val ranges = java.util.concurrent.CopyOnWriteArrayList<String>()
        Fixture { _, headers, _ ->
            val range = headers.getValue("range"); ranges.add(range)
            val parts = range.removePrefix("bytes=").split('-')
            val start = parts[0].toInt(); val end = parts[1].toInt()
            Reply(206, "Content-Range: bytes $start-$end/${bytes.size}\r\n", bytes.copyOfRange(start,end+1))
        }.use { fixture ->
            val account = MediaServerAccount("comic", "Comic", fixture.url, "")
            HttpRangeStreamSource(account) { MediaStreamLink(URI(fixture.url), "comic") }.boundedRanges(64).use { source ->
                source.open().use { reader ->
                    val buffer = ByteArray(80)
                    assertEquals(64,reader.read(100,buffer,80))
                    assertArrayEquals(bytes.copyOfRange(100,164),buffer.copyOf(64))
                    assertEquals(64,reader.read(164,buffer,80))
                }
            }
            assertEquals(listOf("bytes=0-0","bytes=100-163","bytes=164-227"),ranges.toList())
        }
    }
    @Test fun capturedFileRetriesAnInconsistentSingleByteProbeAndValidatesTheRetry() {
        val bytes = ByteArray(2048) { (it % 251).toByte() }
        for (validRetry in listOf(true, false)) {
            val requests = java.util.concurrent.CopyOnWriteArrayList<String>()
            Fixture { _, headers, _ ->
                val range = headers.getValue("range")
                requests.add(range)
                val (start, end) = range.removePrefix("bytes=").split('-').map(String::toInt)
                val bad = end == 0 || !validRetry
                val body = if (bad) bytes else bytes.copyOfRange(start, end + 1)
                Reply(206, "Content-Range: bytes $start-$end/${bytes.size}\r\n", body)
            }.use { fixture ->
                fun source() = HttpRangeStreamSource(MediaServerAccount("web-video", "Video", fixture.url, ""), retryInvalidProbe = true) {
                    MediaStreamLink(URI(fixture.url), "file", remote = true)
                }
                if (validRetry) {
                    source().boundedRanges(8).use { current ->
                        assertEquals(bytes.size.toLong(), current.size)
                        current.open().use { reader ->
                            val buffer = ByteArray(8)
                            assertEquals(buffer.size, reader.read(1200L, buffer, buffer.size))
                            assertArrayEquals(bytes.copyOfRange(1200, 1208), buffer)
                        }
                    }
                    assertEquals(listOf("bytes=0-0", "bytes=0-1023", "bytes=1200-1207"), requests.toList())
                } else {
                    assertEquals("Invalid byte range", assertThrows(MediaServerFailure::class.java) { source() }.code)
                    assertEquals(listOf("bytes=0-0", "bytes=0-1023"), requests.toList())
                }
            }
        }
    }

    @Test fun archiveHttpLocalRangesDoNotOverfetchTheBoundedEnd() {
        val ranges=java.util.concurrent.CopyOnWriteArrayList<String>()
        Fixture {_,headers,_->
            val range=headers.getValue("range");ranges.add(range)
            val parts=range.removePrefix("bytes=").split('-');val start=parts[0].toInt();val end=parts[1].toInt()
            Reply(206,"Content-Range: bytes $start-$end/10000000\r\n",ByteArray(end-start+1))
        }.use {fixture ->
            val account=MediaServerAccount("comic","Comic",fixture.url,"")
            val source=HttpRangeStreamSource(account){MediaStreamLink(URI(fixture.url),"book")}.boundedRanges(1024*1024).forArchiveReading()
            LocalStreamServer().use {local ->
                val location=local.publish(source,"book.cbz")
                val request=URI(location).toURL().openConnection() as java.net.HttpURLConnection
                request.setRequestProperty("Range","bytes=1000-1999")
                try {assertEquals(206,request.responseCode);assertEquals(1000,request.inputStream.use {it.readBytes()}.size)}
                finally {request.disconnect()}
            }
            assertEquals(listOf("bytes=0-0","bytes=1000-1999"),ranges.toList())
        }
    }

    @Test fun aNewArchiveHttpReaderCancelsTheOldOneBeforeAnotherRequest() {
        val requests=AtomicInteger()
        Fixture {_,headers,_->
            requests.incrementAndGet();val parts=headers.getValue("range").removePrefix("bytes=").split('-')
            val start=parts[0].toInt();val end=parts[1].toInt()
            Reply(206,"Content-Range: bytes $start-$end/10\r\n",ByteArray(end-start+1))
        }.use {fixture ->
            val source=HttpRangeStreamSource(MediaServerAccount("comic","Comic",fixture.url,"")){
                MediaStreamLink(URI(fixture.url),"book")}.boundedRanges(64).forArchiveReading()
            source.use {
                val obsolete=source.open()
                source.open().use {latest ->
                    assertThrows(MediaServerFailure::class.java){obsolete.read(0,ByteArray(10),10)}
                    assertEquals(10,latest.read(0,ByteArray(10),10))
                }
                obsolete.close()
            }
            assertEquals(2,requests.get()) // One capability probe, one selected range.
        }
    }

    @Test fun embyAndJellyfinLoginBrowseChaptersAndDirectStream() {
        for (provider in listOf("emby", "jellyfin")) {
            val failures = java.util.concurrent.ConcurrentLinkedQueue<String>()
            val media = """{"Id":"ab12-cd34","Name":"Film","RunTimeTicks":600000000,"MediaSources":[{"Id":"source","Protocol":"File","Size":100,"Path":"/private/Film_180_SBS.mkv"}],"Chapters":[{"Name":"Part 2","StartPositionTicks":300000000}]}"""
            Fixture { request, headers, body ->
                fun verify(value: Boolean, message: String) { if (!value) failures.add(message) }
                verify(headers["apikey"] == null, "Stash key sent to $provider")
                val path = request.split(' ')[1]
                val authorization = headers["authorization"].orEmpty()
                verify(authorization.startsWith(if (provider == "jellyfin") "MediaBrowser " else "Emby "), "provider authorization scheme")
                verify(authorization.contains("DeviceId=\"device\""), "stable device identity")
                if (path.endsWith("/Users/AuthenticateByName")) {
                    verify(!authorization.contains("Token="), "token sent on login")
                } else if (path.endsWith("/System/Info/Public")) {
                    // Public on both servers; sign-in reads it before it has a token.
                } else if (provider == "jellyfin") {
                    verify(headers["x-emby-token"] == null, "legacy Jellyfin token header")
                    // Jellyfin 12 disables legacy authentication: metadata alone is not authentication.
                    if (!authorization.contains("Token=\"private-token\""))
                        return@Fixture Reply(401, body = byteArrayOf())
                } else {
                    verify(headers["x-emby-token"] == "private-token", "missing Emby user token")
                }
                val response = when {
                    path.endsWith("/Users/AuthenticateByName") -> {
                        verify(JSONObject(body).getString("Pw") == "password", "login body")
                        verify(headers["x-emby-token"] == null, "stale token sent on login")
                        """{"AccessToken":"private-token","User":{"Id":"user1"}}"""
                    }
                    path.contains("System/Info/Public") -> """{"Version":"test","ProductName":"$provider"}"""
                    path.contains("PlaybackInfo") -> """{"PlaySessionId":"session1","MediaSources":[{"Id":"source","Protocol":"File","Size":100,"SupportsDirectPlay":true}]}"""
                    path.contains("/Items/ab12-cd34") -> media
                    else -> {
                        if (path.contains("StartIndex")) verify(path.contains("StartIndex=48") && path.contains("SearchTerm=A%26B"), "paging/escaped search")
                        """{"Items":[$media],"TotalRecordCount":100}"""
                    }
                }
                Reply(body = response.toByteArray())
            }.use { fixture ->
                val anonymous = MediaServerAccount("device", "Test", fixture.url + "/proxy", "", provider)
                val account = MediaServerHttp(anonymous).use { EmbyClient(anonymous, it).login("user", "password") }
                assertFalse(account.json().toString().contains("private-token"))
                assertFalse(account.json(true).toString().contains("password"))
                MediaServerHttp(account).use { http ->
                    val client = mediaClient(account, http)
                    assertEquals("test", client.probe())
                    val result = client.browse(JSONObject("""{"page":2,"q":"A&B"}"""))
                    assertEquals(100, result.getInt("total"))
                    val detail = client.detail("ab12-cd34")
                    assertEquals(30000, detail.getJSONArray("markers").getJSONObject(0).getInt("position_ms"))
                    assertEquals("Film_180_SBS.mkv", detail.getString("basename"))
                    assertFalse(detail.toString().contains("/private/"))
                    val stream = client.stream("ab12-cd34")
                    assertTrue(stream.url.toString().contains("Static=true"))
                    assertFalse(stream.url.toString().contains("private-token"))
                    assertTrue(client.cover("ab12-cd34").path.startsWith("/proxy/Items/"))
                    assertTrue(http.bytes(client.cover("ab12-cd34"), 1024 * 1024).isNotEmpty())
                    val ranged = http.open(stream.url, range = "bytes=0-0")
                    http.release(ranged)
                }
                assertTrue(failures.toString(), failures.isEmpty())
            }
        }
    }
    @Test fun xbvrNativeFiltersNumericIdsAndFileSelection() {
        val failures = java.util.concurrent.ConcurrentLinkedQueue<String>()
        val scene = """{"id":7,"title":"Scene","cover_url":"https://images.invalid/cover.jpg","file":[{"id":12,"type":"video","filename":"film_180_SBS.mp4","video_width":4096,"duration":60,"size":100}],"tags":[{"name":"Tag A"}],"cast":[],"cuepoints":[{"name":"Part","time_start":12}]}"""
        Fixture { request, _, body ->
            val response = when {
                request.contains("/list") -> {
                    val data = JSONObject(body)
                    if (data.getInt("offset") == 48 && data.getJSONArray("tags").toString() != "[\"&Tag A\",\"!Tag B\"]") failures.add("filter semantics")
                    """{"results":49,"scenes":[$scene]}"""
                }
                request.contains("/filters") -> """{"tags":["Tag A","Tag B"],"cast":[],"sites":[]}"""
                else -> scene
            }
            Reply(body = response.toByteArray())
        }.use { fixture ->
            val a = MediaServerAccount("xbvr-test", "XBVR", fixture.url, "", "xbvr")
            MediaServerHttp(a).use { http ->
                val client = mediaClient(a, http)
                client.probe()
                val result = client.browse(JSONObject("""{"page":2,"tags":["Tag A"],"exclude_tags":["Tag B"]}"""))
                assertEquals("7", result.getJSONArray("entries").getJSONObject(0).getString("id"))
                assertEquals("Tag A", client.candidates(JSONObject("""{"kind":"tags","q":"Tag A"}""")).getJSONArray("entries").getJSONObject(0).getString("id"))
                assertEquals(12000, client.detail("7").getJSONArray("markers").getJSONObject(0).getInt("position_ms"))
                assertEquals("/api/dms/file/12", client.stream("7").url.path)
                assertEquals("dnt=1", client.stream("7").url.query)
                assertTrue(a.accepts(client.cover("7")))
                assertThrows(MediaServerFailure::class.java) { client.browse(JSONObject("""{"q":"unsupported"}""")) }
                assertTrue(failures.toString(), failures.isEmpty())
            }
        }
    }
    @Test fun xbvrSceneWhoseWidestFileIsGoneOpensItsNextCopy() {
        val asked = java.util.concurrent.ConcurrentLinkedQueue<String>()
        fun scene(vararg files: Pair<Int, Int>) = JSONObject().put("id", 7).put("file", org.json.JSONArray(files.map { (id, width) ->
            JSONObject().put("id", id).put("type", "video").put("filename", "film$id.mp4").put("video_width", width).put("size", 100) })).toString()
        var body = scene(12 to 8192, 13 to 4096, 14 to 1920)
        var gone = setOf("/api/dms/file/12")
        Fixture { request, _, _ ->
            val path = request.substringAfter(' ').substringBefore(' ').substringBefore('?')
            if (path.startsWith("/api/dms/file/")) { asked.add(path); if (path in gone) Reply(404, body = byteArrayOf()) else Reply(206, body = byteArrayOf(0)) }
            else Reply(body = body.toByteArray())
        }.use { fixture ->
            val a = MediaServerAccount("xbvr-test", "XBVR", fixture.url, "", "xbvr")
            MediaServerHttp(a).use { http ->
                val client = mediaClient(a, http)
                // the listed 8K file answers 404; the 4K copy is opened instead.
                assertEquals("/api/dms/file/13", client.stream("7").url.path)
                assertEquals(listOf("/api/dms/file/12", "/api/dms/file/13"), asked.toList())
                // Every copy gone: the widest is kept so the report names the 404.
                asked.clear(); gone = setOf("/api/dms/file/12", "/api/dms/file/13", "/api/dms/file/14")
                assertEquals("/api/dms/file/12", client.stream("7").url.path)
                // A scene with one file is not asked ahead of playback.
                asked.clear(); body = scene(12 to 8192)
                assertEquals("/api/dms/file/12", client.stream("7").url.path); assertTrue(asked.isEmpty())
            }
        }
    }
    @Test fun liveEmbyPublicPasswordlessUser() {
        val url = System.getenv("VRPP_EMBY_TEST_URL").orEmpty()
        assumeTrue("Optional local Emby integration", url.isNotEmpty())
        val anonymous = MediaServerAccount(java.util.UUID.randomUUID().toString(), "Emby test", MediaServerAccount.address(url), "", "emby")
        val account = MediaServerHttp(anonymous).use { http ->
            val users = org.json.JSONArray(String(http.bytes(anonymous.endpoint("Users/Public"), 1024 * 1024), Charsets.UTF_8)).objects()
            assumeTrue("Only an unambiguous public passwordless account is used", users.size == 1 && !users[0].optBoolean("HasPassword", true))
            EmbyClient(anonymous, http).login(users[0].getString("Name"), "")
        }
        MediaServerHttp(account).use { http ->
            try {
                val client = EmbyClient(account, http)
                assertTrue(client.probe().isNotBlank())
                val result = client.browse(JSONObject())
                val count = result.getInt("total")
                assertTrue(count >= 0)
                val items = result.getJSONArray("entries")
                if (items.length() > 0) {
                    val id = items.getJSONObject(0).getString("id")
                    assertEquals(id, client.detail(id).getString("id"))
                    HttpRangeStreamSource(account) { EmbyClient(account, it).stream(id) }.use { source ->
                        source.open().use { reader ->
                            val sample = ByteArray(64)
                            assertTrue(reader.read(0, sample, sample.size) > 0)
                            assertTrue(reader.read(source.size / 2, sample, sample.size) > 0)
                        }
                    }
                }
                println("Live Emby: library count=$count; original stream tested=${items.length() > 0}")
            } finally {
                http.bytes(account.endpoint("Sessions/Logout"), 1024, JSONObject())
            }
        }
    }
    @Test fun liveJellyfinLoginBrowseAndDirectStream() {
        val url = System.getenv("VRPP_JELLYFIN_TEST_URL").orEmpty()
        val username = System.getenv("VRPP_JELLYFIN_TEST_USERNAME").orEmpty()
        val password = System.getenv("VRPP_JELLYFIN_TEST_PASSWORD")
        assumeTrue("Optional local Jellyfin integration", url.isNotEmpty() && username.isNotEmpty() && password != null)
        val anonymous = MediaServerAccount(java.util.UUID.randomUUID().toString(), "Jellyfin test",
            MediaServerAccount.address(url), "", "jellyfin")
        val account = MediaServerHttp(anonymous).use { EmbyClient(anonymous, it).login(username, password!!) }
        MediaServerHttp(account).use { http ->
            try {
                val client = EmbyClient(account, http)
                assertTrue(client.probe().isNotBlank())
                val result = client.browse(JSONObject())
                val count = result.getInt("total")
                assertTrue(count >= 0)
                val items = result.getJSONArray("entries")
                if (items.length() > 0) {
                    val id = items.getJSONObject(0).getString("id")
                    assertEquals(id, client.detail(id).getString("id"))
                    HttpRangeStreamSource(account) { EmbyClient(account, it).stream(id) }.use { source ->
                        source.open().use { reader ->
                            val sample = ByteArray(64)
                            assertTrue(reader.read(0, sample, sample.size) > 0)
                            assertTrue(reader.read(source.size / 2, sample, sample.size) > 0)
                        }
                    }
                }
                println("Live Jellyfin: library count=$count; original stream tested=${items.length() > 0}")
            } finally {
                http.bytes(account.endpoint("Sessions/Logout"), 1024, JSONObject())
            }
        }
    }
    @Test fun readOnlyLiveStash() {
        val url = System.getenv("VRPP_STASH_TEST_URL").orEmpty()
        assumeTrue("Optional local Stash integration", url.isNotEmpty())
        val a = MediaServerAccount("live-test", "Stash", MediaServerAccount.address(url), System.getenv("VRPP_STASH_TEST_KEY").orEmpty())
        MediaServerHttp(a).use { http ->
            val client = StashClient(a, http)
            assertTrue(client.probe().isNotEmpty())
            val spriteId = System.getenv("VRPP_STASH_SPRITE_TEST_ID").orEmpty()
            if (spriteId.isNotBlank()) {
                val fallback = client.coverFallback(spriteId)!!
                assertTrue(a.accepts(fallback.uri)); assertTrue(fallback.width > 0 && fallback.height > 0)
                assertTrue(http.bytes(fallback.uri, 16 * 1024 * 1024).size > 1024)
            }
            val result = client.browse(JSONObject().put("page", 1))
            assertTrue(result.getInt("total") > 0)
            val item = result.getJSONArray("entries").getJSONObject(0)
            val detail = client.detail(item.getString("id"))
            assertEquals(item.getString("uri"), detail.getString("uri"))
            assertFalse(detail.toString().contains("apikey=")); assertFalse(detail.has("paths"))
            for (kind in listOf("tags", "performers", "studios")) assertTrue(client.candidates(JSONObject().put("kind", kind)).getInt("total") >= 0)
            HttpRangeStreamSource(a) { transport ->
                val scene = StashClient(a, transport).rawScene(item.getString("id"))
                MediaStreamLink(URI(scene.getJSONObject("paths").getString("stream")), scene.getJSONArray("files").toString())
            }.use { source -> source.open().use { reader ->
                val sample = ByteArray(256)
                assertTrue(reader.read(0, sample, sample.size) > 0)
                assertTrue(reader.read(source.size / 2, sample, sample.size) > 0)
            } }
        }
    }
    @Test fun allSupportedServersLoadAuthenticatedSidecarsWithoutReplacingVideo() {
        val video = ByteArray(64) { it.toByte() }
        val mix = ByteArray(32) { (it + 80).toByte() }
        val srt = "1\n00:00:01,000 --> 00:00:02,000\n服务器字幕\n".toByteArray(Charsets.UTF_8)
        val vtt = "WEBVTT\n\n00:00:01.000 --> 00:00:02.000\n服务器字幕\n".toByteArray(Charsets.UTF_8)
        for (provider in listOf("emby", "jellyfin", "stash", "xbvr")) {
            val failures = java.util.concurrent.ConcurrentLinkedQueue<String>()
            val subtitleRequests = AtomicInteger()
            Fixture { request, headers, body ->
                fun verify(value: Boolean, message: String) { if (!value) failures.add(message) }
                val uri = URI(request.split(' ')[1])
                val path = uri.path
                when (provider) {
                    "emby" -> verify(headers["x-emby-token"] == "fixture-key", "Emby auth")
                    "jellyfin" -> verify(headers["authorization"].orEmpty().contains("Token=\"fixture-key\""), "Jellyfin auth")
                    "stash" -> verify(headers["apikey"] == "fixture-key", "Stash auth")
                    "xbvr" -> verify(headers["authorization"] == "Basic " + java.util.Base64.getEncoder().encodeToString("user:fixture-key".toByteArray()), "XBVR auth")
                }
                when {
                    path.endsWith("/graphql") -> {
                        val query = JSONObject(body).getString("query")
                        val data = if (query.contains("CompanionAudio")) {
                            """{"sceneStreams":[{"url":"/proxy/Audio/mix.m4a","label":"film.si.mix.m4a","mime_type":"audio/mp4"},{"url":"/proxy/Audio/wrong.m4a","label":"film0.si.mix.m4a","mime_type":"audio/mp4"}]}"""
                        } else if (query.contains("Captions")) {
                            verify(JSONObject(body).getJSONObject("variables").getString("id") == "1", "Stash scene binding")
                            """{"captions":[{"language_code":"zh","caption_type":"srt"}],"paths":{"caption":"/proxy/scene/1/caption?cid=test&expires=7&signature=signed"}}"""
                        } else """{"id":"1","updated_at":"stamp","files":[{"id":"11","basename":"film.mp4","size":"64"}],"paths":{"stream":"/proxy/scene/1/stream"}}"""
                        Reply(body = "{\"data\":{\"findScene\":$data}}".toByteArray())
                    }
                    path.endsWith("/PlaybackInfo") -> Reply(body = """{"MediaSources":[
                        {"Id":"wrong-source","SupportsDirectPlay":false,"MediaStreams":[{"Type":"Subtitle","Index":8,"IsExternal":true,"IsTextSubtitleStream":true}]},
                        {"Id":"selected-source","Protocol":"File","Size":64,"Path":"/private/film.mp4","MediaStreams":[
                            {"Type":"Subtitle","Index":2,"IsExternal":true,"Codec":"subrip","DisplayTitle":"字幕播放（SRT).srt","Language":"chi"},
                            {"Type":"Subtitle","Index":2,"IsExternal":true,"Codec":"subrip"},
                            {"Type":"Subtitle","Index":3,"IsExternal":false,"Codec":"subrip"},
                            {"Type":"Subtitle","Index":4,"IsExternal":true,"Codec":"pgs"},
                            {"Type":"Audio","Index":5,"IsExternal":true,"Path":"/private/film.si.mix.m4a","DeliveryUrl":"/proxy/Audio/mix.m4a"},
                            {"Type":"Audio","Index":6,"IsExternal":true,"Path":"/private/film0.si.mix.m4a","DeliveryUrl":"/proxy/Audio/wrong.m4a"}]}]}""".toByteArray())
                    path.endsWith("/api/scene/7") -> Reply(body = """{"id":7,"file":[
                        {"id":11,"type":"video","filename":"film.mp4","size":64,"video_width":4096},
                        {"id":12,"type":"video","filename":"low.mp4","size":64,"video_width":1024},
                        {"id":22,"type":"subtitles","filename":"film.zh.srt","size":80},
                        {"id":23,"type":"subtitles","filename":"film.sup","size":80},
                        {"id":24,"type":"audio","filename":"film.si.mix.m4a","size":32},
                        {"id":25,"type":"audio","filename":"film0.si.mix.m4a","size":32}]}""".toByteArray())
                    path.endsWith("/Stream.srt") || path.endsWith("/caption") || path.endsWith("/api/dms/file/22") -> {
                        subtitleRequests.incrementAndGet()
                        verify(headers["range"] == null, "Subtitle endpoint must not require Range support")
                        if (provider in listOf("emby", "jellyfin")) verify(path == "/proxy/Videos/1/selected-source/Subtitles/2/Stream.srt", "Wrong video version")
                        if (provider == "stash") {
                            val args = uri.rawQuery.split('&').associate { it.substringBefore('=') to it.substringAfter('=') }
                            verify(args == mapOf("cid" to "test", "expires" to "7", "signature" to "signed", "lang" to "zh", "type" to "srt"), "Signed caption query changed")
                        }
                        Reply(headers = "Content-Type: text/plain; charset=utf-8\r\n", body = if (provider == "stash") vtt else srt)
                    }
                    path.endsWith("/Audio/mix.m4a") || path.endsWith("/api/dms/file/24") -> {
                        val range = headers.getValue("range").removePrefix("bytes=").split('-')
                        val start = range[0].toInt(); val end = range[1].toIntOrNull() ?: mix.lastIndex
                        Reply(206, "Content-Type: audio/mp4\r\nContent-Range: bytes $start-$end/${mix.size}\r\n", mix.copyOfRange(start, end + 1))
                    }
                    path.endsWith("/stream") || path.endsWith("/api/dms/file/11") -> {
                        val range = headers.getValue("range").removePrefix("bytes=").split('-')
                        val start = range[0].toInt(); val end = range[1].toIntOrNull() ?: video.lastIndex
                        Reply(206, "Content-Type: video/mp4\r\nContent-Range: bytes $start-$end/${video.size}\r\n", video.copyOfRange(start, end + 1))
                    }
                    else -> Reply(404, body = byteArrayOf())
                }
            }.use { fixture -> LocalStreamServer().use { local ->
                var account = MediaServerAccount("fixture", "Test", fixture.url + "/proxy", "fixture-key", provider, "user1", "user")
                val library = MediaServerLibrary({ null }, { local }, { 1 }, emit = { _, _ -> }, getAccount = { account })
                try {
                    val uri = MediaLibraryUri.scene(account.id, if (provider == "xbvr") "7" else "1")
                    val movie = library.playable(uri)
                    assertArrayEquals(video, URI(movie).toURL().readBytes())
                    val audio = library.sidecarAudio(uri)
                    assertEquals(provider, 1, audio.size)
                    if (audio.isNotEmpty()) {
                        assertEquals("film.si.mix.m4a", audio.single().title)
                        assertArrayEquals(mix, URI(audio.single().location).toURL().readBytes())
                    }
                    // Screenshot/export readers must not replace playback's subtitle/audio context.
                    val captureA = library.playable(uri, true)
                    val captureB = library.playable(uri, true)
                    assertNotEquals(movie, captureA); assertNotEquals(captureA, captureB)
                    val captureAudio = library.captureAudio(captureB)!!
                    assertEquals(1, captureAudio.size)
                    assertArrayEquals(mix, URI(captureAudio.single().location).toURL().readBytes())
                    library.release(captureA)
                    assertNull(library.captureAudio(captureA))
                    assertArrayEquals(video, URI(captureB).toURL().readBytes())
                    library.release(captureB)
                    assertArrayEquals(video, URI(movie).toURL().readBytes())
                    val tracks = library.sidecarSubtitles(uri)
                    assertEquals(provider, 1, tracks.size)
                    if (provider in listOf("emby", "jellyfin")) {
                        assertEquals("字幕播放（SRT).srt", tracks.single().title)
                        assertEquals("chi", tracks.single().language)
                    }
                    assertEquals(1, subtitleRequests.get())
                    assertArrayEquals(if (provider == "stash") vtt else srt, URI(tracks.single().location).toURL().readBytes())
                    assertTrue(tracks.single().location.startsWith("http://127.0.0.1:"))
                    assertFalse(tracks.single().location.contains("fixture-key"))
                    assertArrayEquals(video, URI(movie).toURL().readBytes())
                    // Account replacement must reject stale caption metadata before issuing new reads.
                    account = account.copy(key = "replacement")
                    assertThrows(MediaServerFailure::class.java) { library.sidecarSubtitles(uri) }
                    assertEquals(1, subtitleRequests.get())
                    MediaServerLibrary.invalidate(account.id)
                    for (location in listOf(movie, tracks.single().location) + audio.map { it.location }) {
                        val c = URI(location).toURL().openConnection() as java.net.HttpURLConnection
                        try { assertEquals(404, c.responseCode) } finally { c.disconnect() }
                    }
                    assertTrue(library.sidecarSubtitles(uri).isEmpty())
                    assertTrue(failures.toString(), failures.isEmpty())
                } finally { library.close() }
            } }
        }
    }

    @Test fun subtitleErrorsAndForeignUrlsAreNotPublishedAsTracks() {
        val caption = "1\n00:00:01,000 --> 00:00:02,000\nCaption\n".toByteArray()
        Fixture { request, _, _ ->
            when (URI(request.split(' ')[1]).path) {
                "/html" -> Reply(headers = "Content-Type: text/html\r\n", body = "<html>Login</html>".toByteArray())
                "/json" -> Reply(headers = "Content-Type: application/json\r\n", body = "{}".toByteArray())
                "/empty" -> Reply(body = byteArrayOf())
                "/large" -> Reply(body = ByteArray(4 * 1024 * 1024 + 1))
                "/denied" -> Reply(403, body = byteArrayOf())
                else -> Reply(headers = "Content-Type: text/plain\r\n", body = caption)
            }
        }.use { fixture -> LocalStreamServer().use { local ->
            val account = MediaServerAccount("fixture", "Test", fixture.url, "key")
            val links = listOf("html", "json", "empty", "large", "denied").map {
                MediaSubtitleLink(account.endpoint(it), it)
            } + MediaSubtitleLink(URI("http://foreign.invalid/subtitle.srt"), "foreign") + MediaSubtitleLink(account.endpoint("valid"), "valid")
            MediaServerHttp(account).use { http ->
                val tracks = SidecarSubtitles.forServer(http, links) { source, name -> local.publish(source, name) }
                assertEquals(listOf("valid"), tracks.map { it.title })
                assertArrayEquals(caption, URI(tracks.single().location).toURL().readBytes())
                local.revoke(tracks.single().location)
                val c = URI(tracks.single().location).toURL().openConnection() as java.net.HttpURLConnection
                try { assertEquals(404, c.responseCode) } finally { c.disconnect() }
            }
        } }
    }

    /** the probe is answered; the first read gets headers and then nothing. */
    private fun stallingServer(stalls: Int, requests: java.util.concurrent.atomic.AtomicInteger, body: (java.net.ServerSocket) -> Unit) {
        val bytes = ByteArray(10) { it.toByte() }
        val server = java.net.ServerSocket(0, 8, java.net.InetAddress.getByName("127.0.0.1"))
        val pool = java.util.concurrent.Executors.newCachedThreadPool()
        val release = java.util.concurrent.CountDownLatch(1)
        pool.execute { runCatching { while (true) { val peer = server.accept(); pool.execute { runCatching { peer.use {
            val reader = peer.getInputStream().bufferedReader(); var start = 0; var end = bytes.size - 1
            while (true) { val line = reader.readLine() ?: break; if (line.isEmpty()) break
                Regex("(?i)range: bytes=(\\d+)-(\\d*)").find(line)?.let { start = it.groupValues[1].toInt(); it.groupValues[2].toIntOrNull()?.let { e -> end = e } } }
            val probe = start == 0 && end == 0
            val number = if (probe) 0 else requests.incrementAndGet()
            val out = peer.getOutputStream()
            out.write("HTTP/1.1 206 Partial Content\r\nContent-Range: bytes $start-$end/${bytes.size}\r\nContent-Length: ${end - start + 1}\r\nContent-Type: video/mp4\r\nConnection: close\r\n\r\n".toByteArray()); out.flush()
            if (!probe && number <= stalls) release.await()
            out.write(bytes, start, end - start + 1); out.flush()
        } } } } } }
        try { body(server) } finally { release.countDown(); server.close(); pool.shutdownNow() }
    }
    @Test fun firstReadThatTimesOutBeforeAnyByteIsAskedOnceMore() {
        val requests = java.util.concurrent.atomic.AtomicInteger()
        stallingServer(1, requests) { server ->
            val url = "http://127.0.0.1:${server.localPort}"
            HttpRangeStreamSource(MediaServerAccount("id", "test", url, "fixture-key"), readTimeoutMs = 300) { MediaStreamLink(URI(url), "identity") }.use { source ->
                source.open().use { reader ->
                    val buffer = ByteArray(10)
                    assertTrue(reader.read(0, buffer, 10) > 0)
                    assertEquals(2, requests.get()); assertEquals(1L, source.readSnapshot()["origin_timeout_retries"])
                }
            }
        }
    }
    @Test fun serverSilentTwiceOnTheFirstReadIsNamedAsTheServerNotAnswering() {
        val requests = java.util.concurrent.atomic.AtomicInteger()
        stallingServer(9, requests) { server ->
            val url = "http://127.0.0.1:${server.localPort}"
            HttpRangeStreamSource(MediaServerAccount("id", "test", url, "fixture-key"), readTimeoutMs = 300) { MediaStreamLink(URI(url), "identity") }.use { source ->
                source.open().use { reader ->
                    val started = System.nanoTime()
                    val error = assertThrows(MediaServerFailure::class.java) { reader.read(0, ByteArray(10), 10) }
                    val waited = (System.nanoTime() - started) / 1_000_000
                    assertTrue("300 ms, then 200 ms: $waited", waited in 450..850)
                    assertEquals("server_timeout", PlaybackFailure.from(error, "reading").reason)
                    assertAsked(2, requests)
                    // The one retry is spent: a later reader does not double every wait.
                    assertThrows(Exception::class.java) { source.open().use { it.read(0, ByteArray(10), 10) } }
                    assertAsked(3, requests)
                }
            }
        }
    }

    /** On a busy computer the client can give up before the test server's thread has counted the request. */
    private fun assertAsked(expected: Int, counted: java.util.concurrent.atomic.AtomicInteger) {
        val until = System.nanoTime() + 3_000_000_000L
        while (counted.get() < expected && System.nanoTime() < until) Thread.sleep(10)
        assertEquals(expected, counted.get())
    }
    /** the first request for the video, the size probe, gets no response headers in time. */
    private fun silentProbeServer(stalls: Int, probes: java.util.concurrent.atomic.AtomicInteger, body: (String) -> Unit) {
        val bytes = ByteArray(10) { it.toByte() }
        val server = java.net.ServerSocket(0, 8, java.net.InetAddress.getByName("127.0.0.1"))
        val pool = java.util.concurrent.Executors.newCachedThreadPool()
        val release = java.util.concurrent.CountDownLatch(1)
        pool.execute { runCatching { while (true) { val peer = server.accept(); pool.execute { runCatching { peer.use {
            val reader = peer.getInputStream().bufferedReader(); var start = 0; var end = bytes.size - 1
            while (true) { val line = reader.readLine() ?: break; if (line.isEmpty()) break
                Regex("(?i)range: bytes=(\\d+)-(\\d*)").find(line)?.let { start = it.groupValues[1].toInt(); it.groupValues[2].toIntOrNull()?.let { e -> end = e } } }
            if (start == 0 && end == 0 && probes.incrementAndGet() <= stalls) release.await()
            val out = peer.getOutputStream()
            out.write("HTTP/1.1 206 Partial Content\r\nContent-Range: bytes $start-$end/${bytes.size}\r\nContent-Length: ${end - start + 1}\r\nContent-Type: video/mp4\r\nConnection: close\r\n\r\n".toByteArray())
            out.write(bytes, start, end - start + 1); out.flush()
        } } } } } }
        try { body("http://127.0.0.1:${server.localPort}") } finally { release.countDown(); server.close(); pool.shutdownNow() }
    }
    @Test fun probeWithoutResponseHeadersIsAskedOnceMore() {
        val probes = java.util.concurrent.atomic.AtomicInteger()
        silentProbeServer(1, probes) { url ->
            HttpRangeStreamSource(MediaServerAccount("id", "test", url, "fixture-key"), readTimeoutMs = 300) { MediaStreamLink(URI(url), "identity") }.use { source ->
                assertEquals(10L, source.size)
                assertEquals(2, probes.get()); assertEquals(1L, source.readSnapshot()["origin_timeout_retries"])
                source.open().use { reader -> assertTrue(reader.read(0, ByteArray(10), 10) > 0) }
            }
        }
    }
    @Test fun probeSilentTwiceStaysTheServerNotAnswering() {
        val probes = java.util.concurrent.atomic.AtomicInteger()
        silentProbeServer(9, probes) { url ->
            val started = System.nanoTime()
            val error = assertThrows(MediaServerFailure::class.java) {
                HttpRangeStreamSource(MediaServerAccount("id", "test", url, "fixture-key"), readTimeoutMs = 300) { MediaStreamLink(URI(url), "identity") }
            }
            val waited = (System.nanoTime() - started) / 1_000_000
            assertTrue("300 ms, then 200 ms: $waited", waited in 450..850)
            assertEquals("server_timeout", PlaybackFailure.from(error, "resolving").reason)
            assertAsked(2, probes)
        }
    }
}
