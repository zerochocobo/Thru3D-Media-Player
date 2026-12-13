package org.vrpassthroughplayer.plugin

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import java.net.URI
import java.security.KeyStore
import java.util.concurrent.ConcurrentLinkedQueue
import javax.net.ssl.HttpsURLConnection
import javax.net.ssl.KeyManagerFactory
import javax.net.ssl.SSLContext
import javax.net.ssl.TrustManagerFactory
import org.vrpassthroughplayer.plugin.MediaServerClientTest.Fixture
import org.vrpassthroughplayer.plugin.MediaServerClientTest.Reply

class EmbyRemoteStreamTest {
    @Test fun embyServerVideoFollowsCrossOriginRedirectsWithoutAccountHeaders() {
        val bytes = ByteArray(4096) { (it % 251).toByte() }
        val serverRequests = ConcurrentLinkedQueue<Map<String, String>>()
        val mediaRequests = ConcurrentLinkedQueue<Pair<String, Map<String, String>>>()
        val source = JSONObject().put("Id", "original").put("Path", "/library/film.mp4")
        val playbackInfo = JSONObject().put("MediaSources", JSONArray().put(source)).toString().toByteArray()
        Fixture { request, headers, _ ->
            mediaRequests.add(request to headers)
            val range = LocalStreamServer.parseRange(headers["range"], bytes.size.toLong())!!
            Reply(206, "Content-Type: video/mp4\r\nContent-Range: bytes ${range.first}-${range.second}/${bytes.size}\r\n",
                bytes.copyOfRange(range.first.toInt(), range.second.toInt() + 1))
        }.use { media ->
            val redirect = Reply(302, "Location: ${media.url}/media.mp4?signature=signed%2Furl\r\n", byteArrayOf())
            Fixture { request, headers, _ ->
                when (URI(request.split(' ')[1]).path) {
                    "/Items/1/PlaybackInfo" -> Reply(body = playbackInfo)
                    "/Videos/1/stream" -> Reply(302, "Location: /original.mp4\r\n", byteArrayOf())
                    "/original.mp4" -> { serverRequests.add(headers); redirect }
                    else -> redirect
                }
            }.use { server -> LocalStreamServer().use { local ->
                val account = MediaServerAccount("fixture", "Test", server.url, "private-server-token", "emby", "user1")
                val library = MediaServerLibrary({ null }, { local }, { 1 }, emit = { _, _ -> }, getAccount = { account })
                try {
                    val url = library.playable(MediaLibraryUri.scene(account.id, "1"))
                    for (offset in listOf(0, 2048)) {
                        val connection = URI(url).toURL().openConnection() as java.net.HttpURLConnection
                        try {
                            connection.setRequestProperty("Range", "bytes=$offset-${offset + 511}")
                            assertEquals(206, connection.responseCode)
                            assertArrayEquals(bytes.copyOfRange(offset, offset + 512), connection.inputStream.use { it.readBytes() })
                        } finally { connection.disconnect() }
                    }
                    MediaServerHttp(account).use { http ->
                        val failure = assertThrows(MediaServerFailure::class.java) {
                            http.open(account.endpoint("Items/2/PlaybackInfo"))
                        }
                        assertEquals(302, failure.httpStatus)
                        assertEquals("Media address differs from server", failure.code)
                    }
                } finally { library.close() }
            } }
        }
        val expectedRanges = listOf("bytes=0-0", "bytes=0-", "bytes=2048-")
        assertEquals(expectedRanges, serverRequests.map { it["range"] })
        assertEquals(expectedRanges, mediaRequests.map { it.second["range"] })
        serverRequests.forEach { headers ->
            assertEquals("private-server-token", headers["x-emby-token"])
            assertTrue(headers["authorization"].orEmpty().startsWith("Emby "))
        }
        mediaRequests.forEach { (request, headers) ->
            assertEquals("GET /media.mp4?signature=signed%2Furl", request.substringBeforeLast(' '))
            for (name in listOf("authorization", "x-emby-token", "x-emby-authorization", "cookie", "referer")) {
                assertFalse(name, headers.containsKey(name))
            }
        }
    }

    @Test fun embyVideoRedirectKeepsCredentialsOffWhenTheChainReturnsToTheServer() {
        val returned = ConcurrentLinkedQueue<Map<String, String>>()
        lateinit var redirect: Reply
        Fixture { request, headers, _ ->
            when (URI(request.split(' ')[1]).path) {
                "/start" -> redirect
                "/unsafe" -> Reply(302, "Location: file:///media.mp4\r\n", byteArrayOf())
                else -> {
                    returned.add(headers)
                    Reply(206, "Content-Range: bytes 0-0/1\r\n", byteArrayOf(7))
                }
            }
        }.use { server ->
            Fixture { _, _, _ -> Reply(307, "Location: ${server.url}/return\r\n", byteArrayOf()) }.use { media ->
                redirect = Reply(302, "Location: ${media.url}/media\r\n", byteArrayOf())
                val account = MediaServerAccount("fixture", "Test", server.url, "private-server-token", "emby", "user1")
                MediaServerHttp(account).use { http ->
                    val connection = http.openVideo(account.endpoint("start"), "bytes=0-0")
                    try { assertEquals(7, connection.inputStream.read()) } finally { http.release(connection) }
                    for (uri in listOf(account.endpoint("unsafe"), URI(media.url))) {
                        assertEquals("Media address differs from server", assertThrows(MediaServerFailure::class.java) {
                            http.openVideo(uri, "bytes=0-0")
                        }.code)
                    }
                }
                for (provider in listOf("jellyfin", "fnos")) MediaServerHttp(account.copy(provider = provider)).use { http ->
                    val connection = http.openVideo(account.endpoint("start"), "bytes=0-0")
                    try { assertEquals(7, connection.inputStream.read()) } finally { http.release(connection) }
                }
                for (provider in listOf("plex", "stash", "xbvr")) MediaServerHttp(account.copy(provider = provider)).use { http ->
                    assertEquals(302, assertThrows(MediaServerFailure::class.java) {
                        http.openVideo(account.endpoint("start"), "bytes=0-0")
                    }.httpStatus)
                }
            }
        }
        assertEquals(3, returned.size)
        returned.forEach { headers ->
            assertEquals("bytes=0-0", headers["range"])
            assertFalse(headers.values.any { it.contains("private-server-token") })
            for (name in listOf("authorization", "x-emby-token", "x-emby-authorization")) assertFalse(name, headers.containsKey(name))
        }
    }

    @Test fun redirectTargetsAcceptUnescapedNamesAndNeverRewriteTheHost() {
        val from = URI("https://emby.test/Videos/1/stream?x=1")
        for ((location, expected) in mapOf(
            "http://cdn.test/d/[Group] Film {1}.mkv?sign=a|b=:0" to "http://cdn.test/d/%5BGroup%5D%20Film%20%7B1%7D.mkv?sign=a%7Cb=:0",
            "/d/100% [x]%20y.mkv" to "https://emby.test/d/100%25%20%5Bx%5D%20y.mkv",
            "//cdn.test/a b#c d" to "https://cdn.test/a%20b#c%20d",
            "http://cdn.test/d/\u96fb\u5f71\u3000\u4e00\u00a0x\u0085.mkv?n=\u2009y" to "http://cdn.test/d/\u96fb\u5f71%E3%80%80\u4e00%C2%A0x%C2%85.mkv?n=%E2%80%89y",
            "\uFEFFHTTP://cdn.test/a b\r\n" to "http://cdn.test/a%20b",
            "http://[::1]:8096/a [b]" to "http://[::1]:8096/a%20%5Bb%5D",
            // An address that already parses is sent exactly as received.
            "http://cdn.test/a%2fb?sign=x%3D&list=[1]" to "http://cdn.test/a%2fb?sign=x%3D&list=[1]",
        )) assertEquals(expected, redirectTarget(from, location).toString())
        for (location in listOf("http://evil.test\\@emby.test/a", "http://bad host/a")) assertNull(location, redirectTarget(from, location))
    }

    @Test fun videoRedirectsPlayUnescapedAddressesAndReportTheStorageHostsOwnRefusal() {
        val requests = ConcurrentLinkedQueue<String>()
        Fixture { request, _, _ ->
            requests.add(request)
            if (request.contains("/denied")) Reply(403, body = byteArrayOf()) else Reply(206, "Content-Range: bytes 0-0/1\r\n", byteArrayOf(7))
        }.use { media ->
            Fixture { request, _, _ ->
                val name = URI(request.split(' ')[1]).path.trim('/')
                if (name == "account") Reply(403, body = byteArrayOf())
                else Reply(302, "Location: ${media.url}/$name/[Group] Film.mkv?sign=a#part\r\n", byteArrayOf())
            }.use { server ->
                val account = MediaServerAccount("fixture", "Test", server.url, "private-server-token", "emby", "user1")
                MediaServerHttp(account).use { http ->
                    val connection = http.openVideo(account.endpoint("film"), "bytes=0-0")
                    try { assertEquals(7, connection.inputStream.read()) } finally { http.release(connection) }
                    for ((path, code) in mapOf("denied" to "Remote media access denied", "account" to "Server authentication required")) {
                        val failure = assertThrows(MediaServerFailure::class.java) { http.openVideo(account.endpoint(path), "bytes=0-0") }
                        assertEquals(code, failure.code); assertEquals(403, failure.httpStatus)
                    }
                }
                RemoteMediaHttp().use { http ->
                    val connection = http.open(URI(server.url + "/remote"), "bytes=0-0", emptyMap())
                    try { assertEquals(7, connection.inputStream.read()) } finally { http.release(connection) }
                }
            }
        }
        assertEquals(listOf("film", "denied", "remote").map { "/$it/%5BGroup%5D%20Film.mkv?sign=a" }, requests.map { it.split(' ')[1] })
    }

    @Test fun storageHostTheServerRedirectsToThatNeverAnswersIsNamedByKindAndCause() {
        // ZEZVZYXJ: the server answers, its redirect points at a host nothing answers on.
        val closedPort = java.net.ServerSocket(0).use { it.localPort }
        Fixture { request, _, _ ->
            val target = URI(request.split(' ')[1])
            if (target.path.endsWith("/PlaybackInfo")) Reply(body = JSONObject().put("MediaSources", JSONArray().put(
                JSONObject().put("Id", "local-source").put("Protocol", "File").put("SupportsDirectPlay", true))).toString().toByteArray())
            else if (target.path.startsWith("/Videos/")) Reply(302, "Location: http://127.0.0.1:$closedPort/private-film.mkv?sign=private\r\n", byteArrayOf())
            else Reply(404, body = byteArrayOf())
        }.use { server -> LocalStreamServer().use { local ->
            val account = MediaServerAccount("fixture", "Test", server.url, "private-server-token", "emby", "user1")
            MediaServerHttp(account).use { http ->
                val failure = assertThrows(MediaServerFailure::class.java) { http.openVideo(account.endpoint("Videos/1/stream"), "bytes=0-0") }
                assertEquals("other_host", failure.redirect); assertEquals("loopback", failure.redirectHost)
                assertEquals("ConnectException", failure.transportError); assertEquals(0, failure.httpStatus)
            }
            val library = MediaServerLibrary({ null }, { local }, { 1 }, emit = { _, _ -> }, getAccount = { account })
            try {
                val report = PlaybackFailure.from(assertThrows(Exception::class.java) { library.playable(MediaLibraryUri.scene(account.id, "1")) }).json()
                val context = report.getJSONObject("media_server")
                assertEquals("other_host", context.getString("redirect"))
                assertEquals("loopback", context.getString("redirect_host"))
                assertEquals("REFUSED", context.getString("redirect_transport"))
                assertEquals("ConnectException", context.getString("redirect_exception"))
                assertFalse(context.has("remote_host"))
                assertFalse(report.toString().contains("private") || report.toString().contains("$closedPort"))
            } finally { library.close() }
        } }
    }

    @Test fun httpsServerVideoFollowsAPlainHttpStorageLinkWithoutAccountHeaders() {
        val store = java.io.File.createTempFile("emby-tls", ".p12").apply { delete() }
        val password = "fixture".toCharArray()
        val defaults = HttpsURLConnection.getDefaultSSLSocketFactory()
        val seen = ConcurrentLinkedQueue<Map<String, String>>()
        try {
            assertEquals(0, ProcessBuilder(java.io.File(System.getProperty("java.home"), "bin/keytool").path, "-genkeypair", "-alias", "fixture",
                "-keyalg", "EC", "-dname", "CN=127.0.0.1", "-ext", "san=ip:127.0.0.1", "-storetype", "PKCS12",
                "-keystore", store.path, "-storepass", String(password)).redirectErrorStream(true).start()
                .also { it.inputStream.readBytes() }.waitFor())
            val keys = KeyStore.getInstance("PKCS12").apply { store.inputStream().use { load(it, password) } }
            val trusted = KeyStore.getInstance("PKCS12").apply { load(null); setCertificateEntry("fixture", keys.getCertificate("fixture")) }
            val context = SSLContext.getInstance("TLS").apply {
                init(KeyManagerFactory.getInstance(KeyManagerFactory.getDefaultAlgorithm()).apply { init(keys, password) }.keyManagers,
                    TrustManagerFactory.getInstance(TrustManagerFactory.getDefaultAlgorithm()).apply { init(trusted) }.trustManagers, null)
            }
            HttpsURLConnection.setDefaultSSLSocketFactory(context.socketFactory)
            Fixture { _, headers, _ -> seen.add(headers); Reply(206, "Content-Range: bytes 0-0/1\r\n", byteArrayOf(7)) }.use { media ->
                context.serverSocketFactory.createServerSocket(0, 5, java.net.InetAddress.getByName("127.0.0.1")).use { socket ->
                    val gateway = Thread {
                        runCatching { while (true) socket.accept().use { peer ->
                            val input = peer.getInputStream().bufferedReader()
                            while (!input.readLine().isNullOrEmpty()) { }
                            peer.getOutputStream().apply {
                                write("HTTP/1.1 302 Found\r\nLocation: ${media.url}/film.mkv\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".toByteArray()); flush()
                            }
                        } }
                    }.apply { isDaemon = true; start() }
                    val account = MediaServerAccount("fixture", "Test", "https://127.0.0.1:${socket.localPort}", "private-server-token", "emby", "user1")
                    MediaServerHttp(account).use { http ->
                        val connection = http.openVideo(account.endpoint("start"), "bytes=0-0")
                        try { assertEquals(7, connection.inputStream.read()) } finally { http.release(connection) }
                        assertEquals("Media address differs from server", assertThrows(MediaServerFailure::class.java) {
                            http.open(account.endpoint("start"))
                        }.code)
                    }
                    socket.close(); gateway.join(1000)
                }
            }
        } finally { HttpsURLConnection.setDefaultSSLSocketFactory(defaults); store.delete() }
        val headers = seen.single()
        assertEquals("bytes=0-0", headers["range"])
        assertFalse(headers.containsKey("authorization")); assertFalse(headers.containsKey("x-emby-token"))
    }

    @Test fun embyAndJellyfinRemotePlaybackInfoStreamsOriginalRangesWithoutServerToken() {
        val bytes = ByteArray(4096) { (it % 251).toByte() }
        val seen = ConcurrentLinkedQueue<Map<String, String>>()
        val paths = ConcurrentLinkedQueue<String>()
        Fixture { request, headers, _ ->
            seen.add(headers); paths.add(request.split(' ', limit = 2)[1].substringBeforeLast(' '))
            val range = LocalStreamServer.parseRange(headers["range"], bytes.size.toLong())!!
            Reply(206, "Content-Type: video/mp4\r\nContent-Range: bytes ${range.first}-${range.second}/${bytes.size}\r\n", bytes.copyOfRange(range.first.toInt(), range.second.toInt() + 1))
        }.use { media ->
            for (provider in listOf("emby", "jellyfin")) for ((name, sent) in mapOf("film_SBS.mp4" to "film_SBS.mp4",
                "[Group] film {1}_SBS.mp4" to "%5BGroup%5D%20film%20%7B1%7D_SBS.mp4")) {
                val remote = JSONObject().put("Id", "remote-source").put("Protocol", "Http").put("IsRemote", true)
                    .put("Size", 0).put("SupportsDirectPlay", true).put("Path", media.url + "/$name?signature=private")
                    .put("RequiredHttpHeaders", JSONObject().put("X-Media-Key", "upstream-key"))
                Fixture { request, _, _ ->
                    val data = if (request.contains("PlaybackInfo")) JSONObject().put("MediaSources", JSONArray().put(remote))
                    else JSONObject().put("Id", "1").put("Name", "Film").put("MediaSources", JSONArray().put(remote))
                    Reply(body = data.toString().toByteArray())
                }.use { metadata -> LocalStreamServer().use { local ->
                    val account = MediaServerAccount("fixture", "Test", metadata.url, "private-server-token", provider, "user1")
                    val library = MediaServerLibrary({ null }, { local }, { 1 }, emit = { _, _ -> }, getAccount = { account })
                    try {
                        val url = library.playable(MediaLibraryUri.scene(account.id, "1"))
                        assertTrue(url.endsWith("/video")); assertFalse(url.contains("private"))
                        val c = URI(url).toURL().openConnection() as java.net.HttpURLConnection
                        try {
                            c.setRequestProperty("Range", "bytes=1024-1535")
                            assertArrayEquals(bytes.copyOfRange(1024, 1536), c.inputStream.use { it.readBytes() })
                        } finally { c.disconnect() }
                        MediaServerHttp(account).use { http ->
                            val detail = EmbyClient(account, http).detail("1")
                            assertEquals(name, detail.getString("basename"))
                            assertEquals(name, EmbyClient(account, http).stream("1").basename)
                        }
                        assertEquals(setOf("/$sent?signature=private"), paths.toSet())
                        paths.clear()
                    } finally { library.close() }
                } }
            }
        }
        assertTrue(seen.size >= 4)
        seen.forEach { headers ->
            assertEquals("upstream-key", headers["x-media-key"])
            assertFalse(headers.values.any { it.contains("private-server-token") })
        }
    }
    @Test fun remoteAddressThatNeverAnswersPlaysThroughItsServer() {
        val bytes = ByteArray(4096) { (it % 251).toByte() }
        // A port nothing listens on: the remote address refuses, as a host only the server can reach does.
        val closedPort = java.net.ServerSocket(0).use { it.localPort }
        for ((provider, status) in listOf("emby" to 206, "jellyfin" to 206, "emby" to 500)) {
            val streams = ConcurrentLinkedQueue<Pair<URI, Map<String, String>>>()
            val remote = JSONObject().put("Id", "remote-source").put("Protocol", "Http").put("IsRemote", true)
                .put("SupportsDirectPlay", true).put("Path", "http://127.0.0.1:$closedPort/private-film.mkv?sign=private")
                .put("RequiredHttpHeaders", JSONObject().put("X-Media-Key", "upstream-key"))
            Fixture { request, headers, _ ->
                val target = URI(request.split(' ')[1])
                if (target.path.endsWith("/PlaybackInfo")) Reply(body = JSONObject().put("MediaSources", JSONArray().put(remote)).toString().toByteArray())
                else if (!target.path.startsWith("/Videos/")) Reply(404, body = byteArrayOf())
                else {
                    streams.add(target to headers)
                    val range = LocalStreamServer.parseRange(headers["range"], bytes.size.toLong())!!
                    if (status != 206) Reply(status, body = byteArrayOf())
                    else Reply(206, "Content-Range: bytes ${range.first}-${range.second}/${bytes.size}\r\n", bytes.copyOfRange(range.first.toInt(), range.second.toInt() + 1))
                }
            }.use { server -> LocalStreamServer().use { local ->
                val account = MediaServerAccount("fixture", "Test", server.url, "private-server-token", provider, "user1")
                val library = MediaServerLibrary({ null }, { local }, { 1 }, emit = { _, _ -> }, getAccount = { account })
                try {
                    if (status == 206) {
                        val c = URI(library.playable(MediaLibraryUri.scene(account.id, "1"))).toURL().openConnection() as java.net.HttpURLConnection
                        try {
                            c.setRequestProperty("Range", "bytes=1024-1535")
                            assertArrayEquals(bytes.copyOfRange(1024, 1536), c.inputStream.use { it.readBytes() })
                        } finally { c.disconnect() }
                    } else {
                        val report = PlaybackFailure.from(assertThrows(Exception::class.java) { library.playable(MediaLibraryUri.scene(account.id, "1")) }).json()
                        assertEquals(500, report.getInt("http_status"))
                        val context = report.getJSONObject("media_server")
                        assertEquals("server_original_range", context.getString("request"))
                        assertEquals("loopback", context.getString("remote_host"))
                        assertEquals("REFUSED", context.getString("remote_transport"))
                        assertEquals("ConnectException", context.getString("remote_exception"))
                        assertTrue(context.getBoolean("via_server"))
                        assertFalse(report.toString().contains("private") || report.toString().contains("$closedPort"))
                    }
                } finally { library.close() }
            } }
            assertTrue(streams.isNotEmpty())
            for ((target, headers) in streams) {
                assertEquals("/Videos/1/stream", target.path)
                assertTrue(target.query.contains("Static=true") && target.query.contains("MediaSourceId=remote-source"))
                assertFalse(headers.containsKey("x-media-key"))
            }
        }
    }

    @Test fun remoteAddressThatAnswersWithAStatusIsNotReadThroughItsServer() {
        Fixture { _, _, _ -> Reply(403, body = byteArrayOf()) }.use { media ->
            var serverStreams = 0
            val remote = JSONObject().put("Id", "remote-source").put("Protocol", "Http").put("IsRemote", true)
                .put("SupportsDirectPlay", true).put("Path", media.url + "/private-film.mkv")
            Fixture { request, _, _ ->
                if (request.contains("PlaybackInfo")) Reply(body = JSONObject().put("MediaSources", JSONArray().put(remote)).toString().toByteArray())
                else { serverStreams++; Reply(500, body = byteArrayOf()) }
            }.use { server ->
                val account = MediaServerAccount("fixture", "Test", server.url, "private-server-token", "emby", "user1")
                val library = MediaServerLibrary({ null }, { error("unexpected") }, { 1 }, emit = { _, _ -> }, getAccount = { account })
                try {
                    val report = PlaybackFailure.from(assertThrows(Exception::class.java) { library.playable(MediaLibraryUri.scene(account.id, "1")) }).json()
                    assertEquals(403, report.getInt("http_status"))
                    val context = report.getJSONObject("media_server")
                    assertEquals("remote_original_range", context.getString("request"))
                    assertEquals("loopback", context.getString("remote_host"))
                    assertEquals(403, context.getInt("remote_http_status"))
                    assertFalse(context.getBoolean("via_server"))
                    assertEquals(0, serverStreams)
                } finally { library.close() }
            }
        }
    }

    /** UN9QYBG2: the remote address itself answered 502 twice and the server was never asked. */
    @Test fun remoteAddressBehindAFailingGatewayPlaysThroughItsServer() {
        val bytes = ByteArray(4096) { (it % 251).toByte() }
        for (gateway in listOf(502, 503, 504)) for (status in listOf(206, 500)) {
            Fixture { _, _, _ -> Reply(gateway, body = byteArrayOf()) }.use { media ->
                var serverStreams = 0
                val remote = JSONObject().put("Id", "remote-source").put("Protocol", "Http").put("IsRemote", true)
                    .put("SupportsDirectPlay", true).put("Path", media.url + "/private-film.mkv?sign=private")
                Fixture { request, headers, _ ->
                    val target = URI(request.split(' ')[1])
                    if (target.path.endsWith("/PlaybackInfo")) Reply(body = JSONObject().put("MediaSources", JSONArray().put(remote)).toString().toByteArray())
                    else if (!target.path.startsWith("/Videos/")) Reply(404, body = byteArrayOf())
                    else {
                        serverStreams++
                        val range = LocalStreamServer.parseRange(headers["range"], bytes.size.toLong())!!
                        if (status != 206) Reply(status, body = byteArrayOf())
                        else Reply(206, "Content-Range: bytes ${range.first}-${range.second}/${bytes.size}\r\n", bytes.copyOfRange(range.first.toInt(), range.second.toInt() + 1))
                    }
                }.use { server -> LocalStreamServer().use { local ->
                    val account = MediaServerAccount("fixture", "Test", server.url, "private-server-token", "emby", "user1")
                    val library = MediaServerLibrary({ null }, { local }, { 1 }, emit = { _, _ -> }, getAccount = { account })
                    try {
                        if (status == 206) {
                            val c = URI(library.playable(MediaLibraryUri.scene(account.id, "1"))).toURL().openConnection() as java.net.HttpURLConnection
                            try {
                                c.setRequestProperty("Range", "bytes=1024-1535")
                                assertArrayEquals(bytes.copyOfRange(1024, 1536), c.inputStream.use { it.readBytes() })
                            } finally { c.disconnect() }
                        } else {
                            val report = PlaybackFailure.from(assertThrows(Exception::class.java) { library.playable(MediaLibraryUri.scene(account.id, "1")) }).json()
                            assertEquals(500, report.getInt("http_status"))
                            val context = report.getJSONObject("media_server")
                            assertEquals("server_original_range", context.getString("request"))
                            assertEquals(gateway, context.getInt("remote_http_status"))
                            assertFalse(context.has("remote_transport"))
                            assertTrue(context.getBoolean("via_server"))
                            assertFalse(report.toString().contains("private"))
                        }
                        assertTrue(serverStreams > 0)
                    } finally { library.close() }
                } }
            }
        }
    }

    /** the server's own copy was a one-byte placeholder and the report said "unrecognized format". */
    @Test fun aPlaceholderOnTheServerLeavesTheRemoteAddressAsTheFailure() {
        Fixture { _, _, _ -> Reply(502, body = byteArrayOf()) }.use { media ->
            var serverStreams = 0
            val remote = JSONObject().put("Id", "remote-source").put("Protocol", "Http").put("IsRemote", true)
                .put("SupportsDirectPlay", true).put("Path", media.url + "/private-film.mkv?sign=private")
            Fixture { request, _, _ ->
                val target = URI(request.split(' ')[1])
                if (target.path.endsWith("/PlaybackInfo")) Reply(body = JSONObject().put("MediaSources", JSONArray().put(remote)).toString().toByteArray())
                else if (!target.path.startsWith("/Videos/")) Reply(404, body = byteArrayOf())
                else { serverStreams++; Reply(206, "Content-Range: bytes 0-0/1\r\n", byteArrayOf(0)) }
            }.use { server -> LocalStreamServer().use { local ->
                val account = MediaServerAccount("fixture", "Test", server.url, "private-server-token", "emby", "user1")
                val library = MediaServerLibrary({ null }, { local }, { 1 }, emit = { _, _ -> }, getAccount = { account })
                try {
                    val report = PlaybackFailure.from(assertThrows(Exception::class.java) { library.playable(MediaLibraryUri.scene(account.id, "1")) }).json()
                    assertEquals(502, report.getInt("http_status"))
                    val context = report.getJSONObject("media_server")
                    assertEquals(502, context.getInt("remote_http_status"))
                    assertTrue(context.getBoolean("via_server"))
                    assertEquals(1, serverStreams)
                    assertFalse(report.toString().contains("private"))
                } finally { library.close() }
            } }
        }
    }

    /** WGSAJFBQ: PlaybackInfo outlived the read timeout twice while browsing answered; the report named no cause. */
    @Test fun playbackInfoTheServerWasSlowToAnswerIsAskedOnceMore() {
        val source = JSONObject().put("Id", "source").put("Protocol", "File").put("Path", "/films/film.mkv").put("Container", "mkv")
        for (slow in listOf(1, 9)) {
            var asked = 0
            Fixture { request, _, _ ->
                if (URI(request.split(' ')[1]).path.endsWith("/PlaybackInfo") && asked++ < slow) Thread.sleep(700)
                Reply(body = JSONObject().put("MediaSources", JSONArray().put(source)).toString().toByteArray())
            }.use { server ->
                val account = MediaServerAccount("fixture", "Test", server.url, "private-server-token", "emby", "user1")
                MediaServerHttp(account, 2000, 250).use { http ->
                    if (slow == 1) { EmbyClient(account, http).stream("1"); assertEquals(2, asked) }
                    else {
                        val failure = assertThrows(MediaServerFailure::class.java) { EmbyClient(account, http).stream("1") }
                        assertEquals(2, asked)
                        val report = PlaybackFailure.from(failure, "resolving").json()
                        assertEquals("server_timeout", report.getString("reason"))
                        assertFalse(report.toString().contains("private"))
                    }
                }
            }
        }
        assertEquals("connection_failed", PlaybackFailure.from(MediaServerFailure("Server unavailable", transportError = "ConnectException"), "resolving").json().getString("reason"))
        assertEquals("unknown", PlaybackFailure.from(MediaServerFailure("Server unavailable"), "resolving").json().getString("reason"))
    }

    @Test fun remoteAddressThePlayerCannotOpenPlaysThroughItsServer() {
        val bytes = ByteArray(4096) { (it % 251).toByte() }
        for (provider in listOf("emby", "jellyfin", "fnos")) for ((path, label) in mapOf("" to "empty", "http://bad host/private.mkv" to "unparsed",
            "smb://nas/private.mkv" to "scheme", "/vol1/private film.mkv" to "scheme", "http://media_nas/private.mkv" to "host",
            "http://private:secret@127.0.0.1:1/private.mkv" to "credentials")) for (status in listOf(206, 500)) {
            val streams = ConcurrentLinkedQueue<Pair<URI, Map<String, String>>>()
            val remote = JSONObject().put("Id", "remote-source").put("Protocol", "Http").put("IsRemote", true)
                .put("SupportsDirectPlay", true).put("Path", path).put("RequiredHttpHeaders", JSONObject().put("X-Media-Key", "upstream-key"))
            Fixture { request, headers, _ ->
                val target = URI(request.split(' ')[1])
                if (target.path.endsWith("/PlaybackInfo")) Reply(body = JSONObject().put("MediaSources", JSONArray().put(remote)).toString().toByteArray())
                else if (!target.path.startsWith("/Videos/")) Reply(404, body = byteArrayOf())
                else {
                    streams.add(target to headers)
                    val range = LocalStreamServer.parseRange(headers["range"], bytes.size.toLong())!!
                    if (status != 206) Reply(status, body = byteArrayOf())
                    else Reply(206, "Content-Range: bytes ${range.first}-${range.second}/${bytes.size}\r\n", bytes.copyOfRange(range.first.toInt(), range.second.toInt() + 1))
                }
            }.use { server -> LocalStreamServer().use { local ->
                val account = MediaServerAccount("fixture", "Test", server.url, "private-server-token", provider, "user1")
                val library = MediaServerLibrary({ null }, { local }, { 1 }, emit = { _, _ -> }, getAccount = { account })
                try {
                    if (status == 206) {
                        val c = URI(library.playable(MediaLibraryUri.scene(account.id, "1"))).toURL().openConnection() as java.net.HttpURLConnection
                        try {
                            c.setRequestProperty("Range", "bytes=1024-1535")
                            assertArrayEquals(bytes.copyOfRange(1024, 1536), c.inputStream.use { it.readBytes() })
                        } finally { c.disconnect() }
                    } else {
                        val report = PlaybackFailure.from(assertThrows(Exception::class.java) { library.playable(MediaLibraryUri.scene(account.id, "1")) }).json()
                        assertEquals(500, report.getInt("http_status"))
                        assertEquals(label, report.getJSONObject("media_server").getString("remote_address"))
                        assertEquals(provider, report.getJSONObject("media_server").getString("provider"))
                        for (secret in listOf("private", "secret", "nas")) assertFalse(report.toString().contains(secret))
                    }
                } finally { library.close() }
            } }
            assertTrue(streams.isNotEmpty())
            for ((target, headers) in streams) {
                assertEquals("/Videos/1/stream", target.path)
                assertTrue(target.query.contains("Static=true") && target.query.contains("MediaSourceId=remote-source"))
                assertFalse(headers.containsKey("x-media-key"))
            }
        }
    }

    @Test fun crossOriginRedirectStripsRequiredCredentials() {
        val seen = ConcurrentLinkedQueue<Map<String, String>>()
        Fixture { _, headers, _ -> seen.add(headers); Reply(206, "Content-Range: bytes 0-0/1\r\n", byteArrayOf(7)) }.use { target ->
            Fixture { _, _, _ -> Reply(302, "Location: ${target.url}/media\r\n", byteArrayOf()) }.use { origin ->
                RemoteMediaHttp().use { http ->
                    val c = http.open(URI(origin.url), "bytes=0-0", mapOf("Authorization" to "Bearer upstream", "Cookie" to "private", "User-Agent" to "Media Player", "X-Custom-Key" to "private"))
                    try { assertEquals(7, c.inputStream.read()) } finally { http.release(c) }
                }
            }
        }
        assertEquals(1, seen.size)
        assertFalse(seen.first().containsKey("authorization")); assertFalse(seen.first().containsKey("cookie"))
        assertFalse(seen.first().containsKey("x-custom-key")); assertEquals("Media Player", seen.first()["user-agent"])
        assertEquals("bytes=0-0", seen.first()["range"])
    }
    @Test fun rejectsInvalidHeadersAndShowsRemoteHttpFailureWithoutResponseBody() {
        Fixture { _, _, _ -> Reply(403, body = "private-server-message".toByteArray()) }.use { fixture ->
            RemoteMediaHttp().use { http ->
                val denied = assertThrows(MediaServerFailure::class.java) { http.open(URI(fixture.url), "bytes=0-0", emptyMap()) }
                assertEquals("Remote media access denied", denied.code); assertEquals(403, denied.httpStatus)
                assertFalse(denied.message.orEmpty().contains("private"))
                assertEquals("Invalid remote media headers", assertThrows(MediaServerFailure::class.java) {
                    http.open(URI(fixture.url), "bytes=0-0", mapOf("X-Test" to "bad\r\ninjected"))
                }.code)
            }
        }
    }
}
