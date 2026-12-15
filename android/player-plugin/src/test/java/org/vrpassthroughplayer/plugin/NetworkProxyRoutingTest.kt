package org.vrpassthroughplayer.plugin

import java.net.URI
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.atomic.AtomicInteger
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import org.vrpassthroughplayer.plugin.MediaServerClientTest.Fixture
import org.vrpassthroughplayer.plugin.MediaServerClientTest.Reply

class NetworkProxyRoutingTest {
    private fun Fixture.policy() = ProxyPolicy.create("127.0.0.1", URI(url).port)
    private fun Reply(body: String) = Reply(body = body.toByteArray())

    @Test fun testsAnHttpTunnelWithoutSendingCookiesOrFetchingContent() {
        val hits = CopyOnWriteArrayList<String>()
        for ((status, expected) in listOf(200 to "", 407 to "auth", 403 to "failed")) {
            Fixture { line, headers, _ ->
                hits.add(line)
                hits.add(headers.keys.sorted().joinToString(","))
                Reply(status, body = ByteArray(0))
            }.use { proxy ->
                NetworkProxyTestConnection().use { test ->
                    val id = test.begin(JSONObject().put("host","127.0.0.1").put("port",URI(proxy.url).port).toString())
                    val response = await(test, id)
                    assertEquals(if (status == 200) "ok" else "error", response.getString("state"))
                    assertEquals(expected, response.getString("error"))
                }
            }
        }
        assertEquals(List(3) { listOf("CONNECT example.com:443 HTTP/1.1", "host") }.flatten(), hits)
    }

    @Test fun aNewTestInvalidatesOldResultsAndRejectsInvalidAddresses() {
        NetworkProxyTestConnection().use { test ->
            val id = test.begin("""{"host":"bad/name","port":123}""")
            assertEquals("host",await(test,id).getString("error"))
            val next = test.begin("""{"host":"host.invalid","port":"0"}""")
            assertEquals("port",await(test,next).getString("error"))
            assertEquals("failed",await(test,id).getString("error"))
        }
    }

    private fun await(test: NetworkProxyTestConnection, id: Int): JSONObject {
        repeat(200) {
            val result = JSONObject(test.poll(id))
            if (result.optString("state") != "pending") return result
            Thread.sleep(20)
        }
        error("Proxy test did not complete")
    }

    @Test fun localLibraryStaysDirectAndAReferredCdnUsesTheProxyWithoutAccountHeaders() {
        val hits = CopyOnWriteArrayList<String>()
        Fixture { line, headers, _ ->
            hits.add(line)
            hits.add(headers["x-emby-token"] ?: "no-token")
            if (line.contains("cdn.invalid")) Reply(206, "Content-Range: bytes 0-0/19\r\n", byteArrayOf(42))
            else Reply("unexpected")
        }.use { proxy ->
            Fixture { _, headers, _ ->
                hits.add(headers["x-emby-token"] ?: "missing")
                Reply(302, "Location: http://cdn.invalid/media.mp4\r\n", ByteArray(0))
            }.use { local ->
                val account = MediaServerAccount("id","name",local.url,"test-token","emby")
                MediaServerHttp(account,policy = proxy.policy()).use { http ->
                    val response = http.openVideo(account.endpoint("video"),"bytes=0-0")
                    try { assertEquals(42,response.inputStream.read()) } finally { http.release(response) }
                }
            }
        }
        assertEquals(listOf("test-token","GET http://cdn.invalid/media.mp4 HTTP/1.1","no-token"),hits)
    }

    @Test fun redirectBackToLoopbackCannotExposeLocalLeaseToManualProxy() {
        val requests = CopyOnWriteArrayList<String>()
        Fixture { line, headers, _ ->
            requests.add(line)
            requests.add(headers["cookie"] ?: "no-cookie")
            Reply("local")
        }.use { local ->
            Fixture { line, _, _ ->
                requests.add(line)
                Reply(302, "Location: " + local.url + "/lease\r\n", ByteArray(0))
            }.use { proxy ->
                RemoteMediaHttp(proxy.policy()).use { http ->
                    val response = http.open(URI("http://media.invalid/item"),"",mapOf("cookie" to "test"))
                    assertEquals("local",response.inputStream.bufferedReader().use { it.readText() })
                    http.release(response)
                }
            }
        }
        assertEquals(listOf("GET http://media.invalid/item HTTP/1.1","GET /lease HTTP/1.1","no-cookie"),requests)
    }

    @Test fun dlnaCaptionProbeFollowsLanRedirectToTheProxiedHost() {
        val hits = CopyOnWriteArrayList<String>()
        Fixture { line, _, _ ->
            hits.add(line)
            Reply(200, "CaptionInfo.sec: subtitles.srt\r\n", ByteArray(0))
        }.use { proxy ->
            Fixture { line, _, _ ->
                hits.add(line)
                Reply(302, "Location: http://cdn.invalid/video/film.mp4\r\n", ByteArray(0))
            }.use { local ->
                val result = DlnaClient.captionHeader(local.url + "/film", proxy.policy())
                assertEquals("http://cdn.invalid/video/subtitles.srt", result.getJSONObject(0).getString("url"))
            }
        }
        assertEquals(listOf("HEAD /film HTTP/1.1", "HEAD http://cdn.invalid/video/film.mp4 HTTP/1.1"), hits)
    }

    private fun librarySource(base: String, policy: ProxyPolicy, trace: MutableList<String>,
                              remoteFailed: (MediaServerFailure) -> Unit = {}): HttpRangeStreamSource {
        val account = MediaServerAccount("id", "name", base, "library-key", "emby")
        return HttpRangeStreamSource(account, serverVideo = true, remoteFailed = remoteFailed,
            policy = policy, fallbackLog = { trace.add(it) }) {
            MediaStreamLink(URI("http://media.invalid/movie?sign=private"), "id", remote = true,
                headers = mapOf("X-Media-Key" to "remote-key"), server = MediaStreamLink(account.endpoint("video"), "id"))
        }
    }

    @Test fun proxiedGatewayFailureUsesLocalLibraryAndStaysThereAfterAnAuthRefresh() {
        for (gateway in listOf(502, 503, 504)) {
            val hits = CopyOnWriteArrayList<String>()
            val trace = mutableListOf<String>()
            val reads = AtomicInteger()
            Fixture { line, headers, _ ->
                hits.add("$line ${headers["x-media-key"]} ${headers["x-emby-token"]}")
                Reply(gateway, body = byteArrayOf())
            }.use { proxy ->
                Fixture { line, headers, _ ->
                    hits.add("$line ${headers["x-media-key"]} ${headers["x-emby-token"]}")
                    when (reads.incrementAndGet()) {
                        1 -> Reply(206, "Content-Range: bytes 0-0/4096\r\n", byteArrayOf(1))
                        2 -> Reply(401, body = byteArrayOf())
                        else -> Reply(206, "Content-Range: bytes 4095-4095/4096\r\n", byteArrayOf(42))
                    }
                }.use { local ->
                    librarySource(local.url, proxy.policy(), trace).use { source ->
                        assertFalse(source.original().remote)
                        source.open().use { reader ->
                            val data = ByteArray(1)
                            assertEquals(1, reader.read(4095L, data, 1))
                            assertEquals(42, data.single().toInt())
                        }
                    }
                }
            }
            assertEquals(listOf("GET http://media.invalid/movie?sign=private HTTP/1.1 remote-key null") +
                List(3) { "GET /video HTTP/1.1 null library-key" }, hits)
            val prefix = "media_server_fallback remote_host=domain remote_route=proxy remote_error=http_$gateway server_route=direct"
            assertEquals(listOf("$prefix result=attempt", "$prefix result=ok"), trace)
        }
    }

    @Test fun publicLibraryAlsoUsesProxyAndBothFailuresAreRecordedSeparately() {
        val hits = CopyOnWriteArrayList<String>()
        val trace = mutableListOf<String>()
        var remoteStatus = 0
        Fixture { line, headers, _ ->
            hits.add("$line ${headers["x-media-key"]} ${headers["x-emby-token"]}")
            Reply(if ("media.invalid" in line) 502 else 500, body = byteArrayOf())
        }.use { proxy ->
            val error = assertThrows(MediaServerFailure::class.java) {
                librarySource("http://library.invalid", proxy.policy(), trace) { remoteStatus = it.httpStatus }.close()
            }
            assertEquals(500, error.httpStatus)
        }
        assertEquals(502, remoteStatus)
        assertEquals(listOf("GET http://media.invalid/movie?sign=private HTTP/1.1 remote-key null",
            "GET http://library.invalid/video HTTP/1.1 null library-key"), hits)
        val prefix = "media_server_fallback remote_host=domain remote_route=proxy remote_error=http_502 server_route=proxy"
        assertEquals(listOf("$prefix result=attempt", "$prefix result=http_500"), trace)
    }

    @Test fun unreachableProxyStillAllowsTheLocalLibraryToReadItsOwnSource() {
        val trace = mutableListOf<String>()
        Fixture { _, _, _ -> Reply(206, "Content-Range: bytes 0-0/4096\r\n", byteArrayOf(1)) }.use { local ->
            val port = java.net.ServerSocket(0).use { it.localPort }
            librarySource(local.url, ProxyPolicy.create("127.0.0.1", port), trace).use {
                assertEquals(4096L, it.size)
                assertFalse(it.original().remote)
            }
        }
        assertTrue(trace.last().endsWith("remote_route=proxy remote_error=REFUSED server_route=direct result=ok"))
    }

    @Test fun explicitProxyAuthenticationFailureDoesNotTryTheLibrary() {
        val trace = mutableListOf<String>()
        val calls = AtomicInteger()
        Fixture { _, _, _ ->
            calls.incrementAndGet()
            Reply(407, body = byteArrayOf())
        }.use { proxy ->
            val error = assertThrows(MediaServerFailure::class.java) {
                librarySource("http://library.invalid", proxy.policy(), trace).close()
            }
            assertEquals(407, error.httpStatus)
        }
        assertEquals(1, calls.get())
        assertTrue(trace.isEmpty())
    }
}
