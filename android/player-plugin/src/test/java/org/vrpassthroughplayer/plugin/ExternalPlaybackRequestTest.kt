package org.vrpassthroughplayer.plugin

import org.junit.Assert.*
import org.junit.Test
import java.io.File
import java.nio.file.Files
import java.util.concurrent.CountDownLatch
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicReference
import org.json.JSONObject
import java.net.URI
import org.vrpassthroughplayer.plugin.MediaServerClientTest.Fixture
import org.vrpassthroughplayer.plugin.MediaServerClientTest.Reply

class ExternalPlaybackRequestTest {
    @Test fun startPositionsUseKnownIntegerMillisecondsOnly() {
        assertEquals(1234, ExternalPlaybackContract.startMs(listOf(null, "wrong", 1234L)))
        assertEquals(0, ExternalPlaybackContract.startMs(listOf(-1, 4000)))
        assertEquals(Int.MAX_VALUE, ExternalPlaybackContract.startMs(listOf(Long.MAX_VALUE)))
        assertEquals(0, ExternalPlaybackContract.startMs(listOf(Double.NaN, 12.5f)))
    }

    @Test fun latestForegroundClaimConsumesExactlyOnceAndExpires() {
        var time = 0L
        val inbox = ExternalPlaybackInbox({ time }, 100)
        inbox.offer(request("content://fixture/first"))
        inbox.offer(request("content://fixture/second"))
        assertTrue(inbox.claimLatest()!!.request.uri.endsWith("second"))
        assertNull(inbox.claimLatest())
        inbox.offer(request()); time = 101
        assertNull(inbox.claimLatest()); assertNull(inbox.claimLatest())
    }
    private val view = "android.intent.action.VIEW"
    private fun request(uri: String = "https://media.example/video?id=3&api_key=secret") = ExternalPlaybackRequest.parse(view, uri)

    @Test fun dynamicUrlsAndLoopbackDoNotRequireAnExtensionOrMime() {
        val r = request("http://127.0.0.1:9978/proxy?episode=3&api_key=secret")
        assertTrue(r.loopback); assertEquals("", r.mime)
        assertTrue(request("http://[::1]:9978/proxy").loopback)
        assertTrue(request("http://localhost:9978/proxy").loopback)
        assertFalse(request("https://localhost.evil.example/proxy").loopback)
        assertTrue(r.uri.contains("api_key=secret")) // Request bytes are not identity normalization.
        assertFalse(r.toString().contains("secret")); assertFalse(r.toString().contains("proxy"))
    }

    @Test fun embyTokensAreAcceptedButTransferControlAndHeaderInjectionAreRejected() {
        val r = ExternalPlaybackRequest.parse(view, "https://media.example/stream", headers =
            mapOf("X-Emby-Token" to "secret", "X-MediaBrowser-Token" to "other", "Referer" to "https://media.example/"))
        assertEquals("secret", r.headers["x-emby-token"])
        for ((name, value) in listOf("Host" to "other.example", "Range" to "bytes=0-", "Cookie" to "a\r\nb", "Authorization" to "a\u0000b")) {
            assertThrows(IllegalArgumentException::class.java) { ExternalPlaybackRequest.parse(view, r.uri, headers = mapOf(name to value)) }
        }
        assertThrows(IllegalArgumentException::class.java) { ExternalPlaybackRequest.parse(view, r.uri, headers = linkedMapOf("Cookie" to "a", "cookie" to "b")) }
    }

    @Test fun badInputsCannotBecomePlaybackOrRevealTheirValueInErrors() {
        for (uri in listOf("intent://video", "content://user:secret@media.example/stream", "http://nas_secret:8080/stream", "file://host/etc/file", "content:///missing", "https://media.example/\nsecret")) {
            val failure = assertThrows(IllegalArgumentException::class.java) { request(uri) }
            assertFalse(failure.message.orEmpty().contains("secret"))
        }
        assertThrows(IllegalArgumentException::class.java) { ExternalPlaybackRequest.parse("android.intent.action.MAIN", "https://media.example/video") }
    }

    @Test fun fileNamesAsAppsKeepThemAreEscapedAndRightAddressesKeepEveryCharacter() {
        val host = "http://192.168.1.5:8080"
        for ((given, sent) in listOf(
            "/[site]ABC-123.mp4" to "/%5Bsite%5DABC-123.mp4",
            "/My Movie {1}|2.mp4" to "/My%20Movie%20%7B1%7D%7C2.mp4",
            "/100%.mp4" to "/100%25.mp4",
            "/50%25 off%2.mp4" to "/50%25%20off%252.mp4",
            "/\u7535\u5f71 \uD83C\uDFAC.mp4?path=/a b.mp4" to "/%E7%94%B5%E5%BD%B1%20%F0%9F%8E%AC.mp4?path=/a%20b.mp4",
        )) assertEquals(host + sent, request(host + given).uri)
        for (right in listOf("/a%2fb%20c.mp4?sign=a%2Bb/c=&x=[1]&e=u@h#t=1", "/plain.mp4", "?id=3&api_key=secret", ""))
            assertEquals(host + right, request(host + right).uri)
        assertEquals("http://[::1]:9978/a%5B1%5D.mp4", request("http://[::1]:9978/a[1].mp4").uri)
        assertEquals("file:///sdcard/Movies/My%20Movie.mp4", request("file:///sdcard/Movies/My Movie.mp4").uri)
        // The permission to read was given for this very address.
        assertEquals("content://files/a b[1].mp4", request("content://files/a b[1].mp4").uri)
    }

    @Test fun accountBeforeTheHostBecomesASignInHeaderAndLeavesTheAddress() {
        fun decoded(r: ExternalPlaybackRequest) = String(java.util.Base64.getDecoder().decode(r.headers.getValue("authorization").removePrefix("Basic ")))
        val r = request("http://admin:p%40ss%20\u5bc6@192.168.1.5:8080/a b.mp4")
        assertEquals("http://192.168.1.5:8080/a%20b.mp4", r.uri)
        assertEquals("admin:p@ss \u5bc6", decoded(r))
        assertEquals("me@home:a@b", decoded(request("https://me@home:a@b@nas.example/v.mp4")))
        assertEquals("guest:", decoded(request("http://guest@nas.example/v.mp4")))
        assertTrue(request("http://@nas.example/v.mp4").headers.isEmpty())
        assertTrue(request("http://nas.example/a@b.mp4").headers.isEmpty())
        val own = ExternalPlaybackRequest.parse(view, "http://admin:one@nas.example/v.mp4", headers = mapOf("Authorization" to "Bearer two"))
        assertEquals("Bearer two", own.headers["authorization"])
    }

    @Test fun bracketedNameAndAccountReachTheServerAndItsBytesComeBack() {
        val bytes = ByteArray(4096) { (it % 251).toByte() }
        val asked = AtomicReference<String>()
        Fixture { line, headers, _ ->
            asked.set(line.split(' ')[1])
            val range = LocalStreamServer.parseRange(headers["range"], bytes.size.toLong())!!
            if (headers["authorization"] != "Basic dTpw") Reply(401, body = byteArrayOf())
            else Reply(206, "Content-Range: bytes ${range.first}-${range.second}/${bytes.size}\r\n",
                bytes.copyOfRange(range.first.toInt(), range.second.toInt() + 1))
        }.use { origin -> LocalStreamServer().use { local -> ExternalPlaybackStreams { local }.use { streams ->
            val request = ExternalPlaybackRequest.parse(view, origin.url.replace("://", "://u:p@") + "/[site] A 100%.mp4", mime = "video/*")
            val url = streams.playable(JSONObject(streams.receive(request, 0)).getString("uri"))!!
            assertArrayEquals(bytes, java.net.URL(url).openStream().use { it.readBytes() })
            assertEquals("/%5Bsite%5D%20A%20100%25.mp4", asked.get())
        } } }
    }

    @Test fun refusalsAreFixedWordsKeptInABoundedList() {
        val secret = "http://nas_private:80/secret name.mp4"
        val failure = assertThrows(IllegalArgumentException::class.java) { request(secret) }
        val entry = ExternalPlaybackRefusals.entry(failure, "HTTP", "video/*", "VIEW", 5)
        assertEquals("INVALID_HOST", entry.getString("code"))
        assertEquals("http", entry.getString("source_scheme"))
        assertFalse(entry.toString().contains("secret")); assertFalse(entry.toString().contains("private"))
        assertEquals("OTHER", ExternalPlaybackRefusals.code(IllegalStateException(secret)))
        assertEquals("OTHER", ExternalPlaybackRefusals.code(java.net.URISyntaxException(secret, "secret")))
        assertEquals("PERMISSION_DENIED", ExternalPlaybackRefusals.code(SecurityException(secret)))
        assertEquals("other", ExternalPlaybackRefusals.entry(failure, "secret-scheme", "none", "VIEW", 5).getString("source_scheme"))
        assertEquals("none", ExternalPlaybackRefusals.entry(failure, null, "none", "VIEW", 5).getString("source_scheme"))
        var saved: String? = "damaged"
        for (i in 1..12) saved = ExternalPlaybackRefusals.append(saved, ExternalPlaybackRefusals.entry(failure, "http", "none", "VIEW", i.toLong()))
        val rows = org.json.JSONArray(saved)
        assertEquals((5L..12L).toList(), (0 until rows.length()).map { rows.getJSONObject(it).getLong("at") })
    }

    @Test fun parsedEmbyCredentialsReachOnlyTheOriginalOrigin() {
        val original = AtomicReference<Map<String, String>>()
        val redirected = AtomicReference<Map<String, String>>()
        val redirectedPath = AtomicReference<String>()
        Fixture { path, headers, _ ->
            redirected.set(headers); redirectedPath.set(path)
            Reply(206, "Content-Range: bytes 0-0/1\r\n", byteArrayOf(7))
        }.use { target ->
            Fixture { _, headers, _ ->
                original.set(headers)
                Reply(302, "Location: ${target.url}/media\r\n", byteArrayOf())
            }.use { origin ->
                val request = ExternalPlaybackRequest.parse(view, origin.url + "/video?api_key=synthetic", headers = mapOf(
                    "X-Emby-Token" to "synthetic", "X-MediaBrowser-Token" to "synthetic", "Referer" to origin.url,
                    "Cookie" to "synthetic", "Authorization" to "Bearer synthetic", "User-Agent" to "TestPlayer"))
                RemoteMediaHttp().use { http ->
                    val connection = http.open(URI(request.uri), "bytes=0-0", request.headers)
                    try { assertEquals(7, connection.inputStream.read()) } finally { http.release(connection) }
                }
            }
        }
        for (name in listOf("x-emby-token", "x-mediabrowser-token", "referer", "cookie", "authorization")) {
            assertNotNull(original.get()[name]); assertNull(redirected.get()[name])
        }
        assertEquals("TestPlayer", redirected.get()["user-agent"])
        assertFalse(redirectedPath.get().contains("api_key"))
    }

    @Test fun externalNasOpensAndSeeksWithCallerHeadersAndTheOriginalSignedTarget() {
        val bytes = ByteArray(4096) { (it % 251).toByte() }
        val target = "/play/%E7%89%87%20%E5%90%8D?sign=a%2Bb%2Fc%3D&part=1&part=2"
        Fixture { line, headers, _ ->
            val allowed = line.split(' ')[1] == target && headers["cookie"] == "session=fixture-secret"
            val range = LocalStreamServer.parseRange(headers["range"], bytes.size.toLong())
            if (!allowed) Reply(403, body = byteArrayOf())
            else if (range == null) Reply(416, body = byteArrayOf())
            else Reply(206, "Content-Range: bytes ${range.first}-${range.second}/${bytes.size}\r\n",
                bytes.copyOfRange(range.first.toInt(), range.second.toInt() + 1))
        }.use { origin -> LocalStreamServer().use { local -> ExternalPlaybackStreams { local }.use { streams ->
            fun deliver(pairs: List<Pair<String, String>>): JSONObject {
                val headers = ExternalPlaybackContract.headers(pairs)
                val request = ExternalPlaybackRequest.parse(view, origin.url + target, mime = "video/mp4", headers = headers.accepted)
                return JSONObject(streams.receive(request, 0))
            }
            val denied = deliver(emptyList())
            val failure = assertThrows(MediaServerFailure::class.java) { streams.playable(denied.getString("uri")) }
            assertEquals(403, failure.httpStatus)
            val delivery = deliver(listOf("Cookie" to "session=fixture-secret"))
            assertEquals("http", delivery.getString("source_scheme"))
            assertEquals("VIEW", delivery.getString("action"))
            assertFalse(delivery.toString().contains("fixture-secret"))
            assertFalse(delivery.toString().contains("sign="))
            val url = java.net.URL(streams.playable(delivery.getString("uri"))!!)
            for (start in listOf(0, 3072, 128)) {
                val connection = url.openConnection() as java.net.HttpURLConnection
                connection.setRequestProperty("Range", "bytes=$start-${start + 31}")
                try {
                    assertEquals(206, connection.responseCode)
                    assertArrayEquals(bytes.copyOfRange(start, start + 32), connection.inputStream.use { it.readBytes() })
                } finally { connection.disconnect() }
            }
        } } }
    }

    @Test fun sharedVideoKeepsItsContentGrantTargetBehindATemporaryHandle() {
        val send = android.content.Intent.ACTION_SEND
        val locator = "content://com.ugreen.pro.fileprovider_ydc/cache/test%20video.mp4"
        for (mime in listOf("video/*", "video/mp4")) {
            val request = ExternalPlaybackRequest.parse(send, locator, mime = mime)
            ExternalPlaybackStreams { error("A shared document must use its provider") }.use { streams ->
                val delivery = JSONObject(streams.receive(request, 0))
                assertEquals("SEND", delivery.getString("action"))
                assertEquals("content", delivery.getString("source_scheme"))
                assertTrue(delivery.getBoolean("temporary"))
                assertFalse(delivery.toString().contains("fileprovider"))
                assertEquals(locator, streams.playable(delivery.getString("uri")))
            }
        }
        for ((uri, mime) in listOf(locator to "text/plain", locator to null, "https://example.org/" to "video/mp4",
                "file:///private/video.mp4" to "video/mp4", null to "video/*")) {
            assertThrows(IllegalArgumentException::class.java) { ExternalPlaybackRequest.parse(send, uri, mime = mime) }
        }
        assertThrows(IllegalArgumentException::class.java) { ExternalPlaybackRequest.parse(android.content.Intent.ACTION_SEND_MULTIPLE, locator, mime = "video/*") }
    }

    @Test fun privateFilesAreRejectedAfterDecodingAndCanonicalizationButNeighborsAreNot() {
        val base = Files.createTempDirectory("external-file-test").toFile()
        try {
            val privateDir = File(base, "private").apply { mkdirs() }
            val roots = listOf(privateDir)
            for (path in listOf("private/token", "public/../private/token", "private/%74oken")) {
                val uri = base.toURI().toString() + path
                assertEquals("PRIVATE_FILE_DENIED", assertThrows(IllegalArgumentException::class.java) {
                    ExternalPlaybackRequest.parse(view, uri, privateRoots = roots)
                }.message)
            }
            val neighbor = File(base, "private-other/video.mp4").toURI().toString()
            assertEquals(neighbor, ExternalPlaybackRequest.parse(view, neighbor, privateRoots = roots).uri)
        } finally { base.deleteRecursively() }
    }

    @Test fun onlyTheLatestDeliveryCanBeClaimedAndTheSameVideoCanBeChosenAgain() {
        val inbox = ExternalPlaybackInbox()
        val first = inbox.offer(request()); val second = inbox.offer(request())
        assertNull(inbox.claim(first)); assertEquals(second, inbox.claim(second)?.id); assertNull(inbox.claim(second))
        val again = inbox.offer(request()); assertNotNull(inbox.claim(again))
        assertFalse(inbox.current(second)); assertTrue(inbox.current(again))
        inbox.cancel(); assertFalse(inbox.current(again))
    }

    @Test fun competingReadyAndResumeCallbacksCannotReplayADelivery() {
        val inbox = ExternalPlaybackInbox(); val id = inbox.offer(request())
        val start = CountDownLatch(1); val count = AtomicInteger()
        val callers = (0..7).map { Thread { start.await(); if (inbox.claim(id) != null) count.incrementAndGet() }.apply { start() } }
        start.countDown(); callers.forEach { it.join(2000); assertFalse(it.isAlive) }
        assertEquals(1, count.get())
    }

    @Test fun bundleAndArrayHeadersDropUnknownNamesTheSameWayAndRecordThem() {
        val array = ExternalPlaybackContract.stringArrayPairs(arrayOf("User-Agent", "TV", "Origin", "https://a", "Accept-Encoding", "gzip"))
        val bundle = listOf<Pair<String?, String?>>("User-Agent" to "TV", "Origin" to "", "Accept-Encoding" to "")
        for (pairs in listOf(array, bundle)) {
            val headers = ExternalPlaybackContract.headers(pairs)
            assertEquals(mapOf("User-Agent" to "TV"), headers.accepted)
            assertEquals(listOf("user-agent", "origin", "accept-encoding"), headers.received)
            assertEquals(listOf("origin", "accept-encoding"), headers.dropped)
            // Accepted headers still pass the strict parser instead of rejecting the whole request.
            assertEquals("TV", ExternalPlaybackRequest.parse(view, "https://media.example/v", headers = headers.accepted).headers["user-agent"])
        }
    }

    @Test fun malformedHeaderContainersAreFormatErrorsNotCrashes() {
        for (values in listOf(arrayOf<String?>("User-Agent"), arrayOf<String?>(null, "x"), arrayOfNulls<String>(130))) {
            assertEquals("INVALID_HEADER", assertThrows(IllegalArgumentException::class.java) {
                ExternalPlaybackContract.headers(ExternalPlaybackContract.stringArrayPairs(values))
            }.message)
        }
        assertEquals("INVALID_HEADER", assertThrows(IllegalArgumentException::class.java) {
            ExternalPlaybackContract.headers(listOf("Cookie" to null))
        }.message)
        // A null value under an ignored name is not read and does not reject the request.
        assertTrue(ExternalPlaybackContract.headers(listOf("X-Unknown" to null)).accepted.isEmpty())
    }

    @Test fun contractEvidenceRecordsKindsAndSafeNamesWithoutValues() {
        assertEquals("int", ExternalPlaybackContract.kind(5)); assertEquals("long", ExternalPlaybackContract.kind(5L))
        assertEquals("float", ExternalPlaybackContract.kind(1.5f)); assertEquals("string", ExternalPlaybackContract.kind("secret"))
        assertEquals("string_array", ExternalPlaybackContract.kind(arrayOf("a"))); assertEquals("null", ExternalPlaybackContract.kind(null))
        assertEquals("non_finite", ExternalPlaybackContract.kind(Double.NaN))
        assertEquals("non_finite", ExternalPlaybackContract.kind(Float.POSITIVE_INFINITY))
        for (name in listOf("subs.enable", "android.media.intent.extra.HTTP_HEADERS", "x-mediabrowser-token", "return_result")) {
            assertEquals(name, ExternalPlaybackContract.safeName(name))
        }
        for (bad in listOf(null, "", "with space", "line\nbreak", "名称", "x".repeat(49),
                "https://media.example.invalid/video?api_key=synthetic", "api_key=synthetic", "Bearer synthetic",
                "a3f9c2e17b4d8e6f0a1b2c3d4e5f6a7b", "token.a3f9c2e17b4d8e6f0a1b2c3d4e5f")) {
            assertEquals(ExternalPlaybackContract.REDACTED, ExternalPlaybackContract.safeName(bad))
        }
    }

    @Test fun uriOrTokenShapedHeaderNamesAreDroppedWithoutBeingRecorded() {
        val headers = ExternalPlaybackContract.headers(listOf("https://media.example.invalid/v?api_key=synthetic" to "",
            "a3f9c2e17b4d8e6f0a1b2c3d4e5f6a7b" to "", "User-Agent" to "TV"))
        assertEquals(mapOf("User-Agent" to "TV"), headers.accepted)
        val recorded = (headers.received + headers.dropped).joinToString()
        for (secret in listOf("synthetic", "media.example", "a3f9c2e1")) assertFalse(recorded.contains(secret))
        assertEquals(listOf(ExternalPlaybackContract.REDACTED, ExternalPlaybackContract.REDACTED), headers.dropped)
    }

    @Test fun rejectedDeliveriesInvalidateWaitingWorkAndCannotBeClaimed() {
        val inbox = ExternalPlaybackInbox(); val waiting = inbox.offer(request())
        val rejected = inbox.cancel()
        assertFalse(inbox.current(waiting)); assertTrue(inbox.current(rejected))
        assertNull(inbox.claim(waiting)); assertNull(inbox.claim(rejected))
    }

    @Test fun untitledContentUsesTheProviderDisplayNameOnly() {
        assertEquals("trip_180_LR.mp4", ExternalPlaybackContract.title(null, "content") { "trip_180_LR.mp4" })
        assertEquals("trip_TB.mkv", ExternalPlaybackContract.title(" ", "content") { "trip_TB.mkv" })
        assertEquals("Given", ExternalPlaybackContract.title("Given", "content") { error("not queried") })
        assertNull(ExternalPlaybackContract.title(null, "https") { error("not queried") })
        assertNull(ExternalPlaybackContract.title(null, "content") { throw SecurityException("revoked") })
        assertNull(ExternalPlaybackContract.title(null, "content") { "" })
        // The provider name passes through the same control-character and length cleanup.
        val parsed = ExternalPlaybackRequest.parse(view, "content://provider/video/1",
            ExternalPlaybackContract.title(null, "content") { "a\nb_360_TB.mp4" })
        assertEquals("ab_360_TB.mp4", parsed.title)
    }

    @Test fun anExpiredDeliveryRequiresReselection() {
        var now = 0L; val inbox = ExternalPlaybackInbox({ now }, 100)
        val id = inbox.offer(request()); now = 101
        assertNull(inbox.claim(id)); assertNull(inbox.claim(id))
    }

    @Test fun discardedOrRejectedWorkCannotRetainCredentialsOrDropANewerDelivery() {
        val inbox = ExternalPlaybackInbox()
        val old = inbox.offer(request()); val next = inbox.offer(request())
        inbox.discard(old); assertNotNull(inbox.claim(next))
        val pending = inbox.offer(request()); inbox.discard(pending); assertNull(inbox.claim(pending))
        val title = ExternalPlaybackRequest.parse(view, "https://media.example/stream", title = "\n" + "😀".repeat(300)).title
        assertEquals(256, title.codePointCount(0, title.length)); assertFalse(title.contains('\n'))
    }

    /** XFSTEWBB: 1 MiB per request, one after another, each paying for a new connection and the server's wait. */
    @Test fun aLinkFromAnotherAppIsReadOnWithoutAskingForEveryMegabyte() {
        val bytes = ByteArray(6 * 1024 * 1024) { (it % 251).toByte() }
        val requests = AtomicInteger()
        Fixture { _, headers, _ ->
            requests.incrementAndGet()
            val range = headers.getValue("range").removePrefix("bytes=").split('-', limit = 2)
            val start = range[0].toInt(); val end = range[1].toIntOrNull() ?: bytes.lastIndex
            Reply(206, "Content-Range: bytes $start-$end/${bytes.size}\r\nContent-Type: video/mp4\r\n", bytes.copyOfRange(start, end + 1))
        }.use { fixture -> LocalStreamServer().use { local -> ExternalPlaybackStreams { local }.use { streams ->
            val uri = JSONObject(streams.receive(request(fixture.url + "/film.mp4"), 0)).getString("uri")
            val url = URI(streams.playable(uri)!!)
            java.net.Socket(url.host, url.port).use { socket ->
                socket.soTimeout = 15000
                socket.getOutputStream().write("GET ${url.path} HTTP/1.1\r\nRange: bytes=0-${bytes.lastIndex}\r\n\r\n".toByteArray())
                val answer = socket.getInputStream().readBytes()
                assertArrayEquals(bytes, answer.copyOfRange(answer.size - bytes.size, answer.size))
            }
            assertEquals("The size and one read", 2, requests.get())
        } } }
    }
}
