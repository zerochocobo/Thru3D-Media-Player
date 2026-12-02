package org.vrpassthroughplayer.plugin

import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import java.net.URI
import org.vrpassthroughplayer.plugin.MediaServerClientTest.Fixture
import org.vrpassthroughplayer.plugin.MediaServerClientTest.Reply

class MediaServerConnectTraceTest {
    @Test fun embyAddressesAcceptWhatTheOfficialAppsAccept() {
        fun emby(raw: String) = MediaServerAccount.normalize(raw, "emby")
        // A bare host is http on 8096, as in the Emby and Jellyfin apps.
        assertEquals(MediaServerAddress("http://192.168.1.20:8096", listOf("scheme_added", "port_defaulted")), emby(" 192.168.1.20 "))
        assertEquals(MediaServerAddress("http://192.168.1.20:8096", listOf("scheme_added")), emby("192.168.1.20:8096"))
        assertEquals("http://nas.local:8920", emby("nas.local:8920").base)
        assertEquals("http://192.168.1.20/emby", emby("192.168.1.20/emby").base)
        // An explicit scheme is kept as typed: port 80/443 reverse proxies keep working.
        assertEquals(MediaServerAddress("http://192.168.1.20", emptyList()), emby("http://192.168.1.20"))
        assertEquals("https://emby.example.org", emby("https://emby.example.org/").base)
        // The address bar of the web app.
        assertEquals(MediaServerAddress("http://192.168.1.20:8096", listOf("fragment_removed", "web_path_removed")),
            emby("http://192.168.1.20:8096/web/index.html#!/home"))
        assertEquals("https://nas.example.org/emby", emby("https://nas.example.org/emby/web/index.html#!/item?id=12&serverId=ab").base)
        assertEquals("http://192.168.1.20:8096", MediaServerAccount.normalize("http://192.168.1.20:8096/web/#/home.html", "jellyfin").base)
        assertEquals("http://192.168.1.20:8096", emby("http://192.168.1.20:8096/web/").base)
        // Only the web app's own path is removed.
        assertEquals("http://192.168.1.20:8096/webdav", emby("http://192.168.1.20:8096/webdav").base)
        for (bad in listOf("ftp://nas", "http://user:pass@nas:8096", "http://nas:8096/?api_key=x", "http://", "nas:99999"))
            assertThrows(bad, MediaServerFailure::class.java) { emby(bad) }
        // Other providers are unchanged.
        assertThrows(MediaServerFailure::class.java) { MediaServerAccount.address("192.168.1.20:9999", "stash") }
        assertThrows(MediaServerFailure::class.java) { MediaServerAccount.address("http://nas/web/#/x", "stash") }
        assertEquals("http://192.168.1.20:8005", MediaServerAccount.address("http://192.168.1.20", "fnos"))
        assertEquals("http://192.168.1.20/web", MediaServerAccount.address("http://192.168.1.20/web/", "plex"))
    }

    @Test fun hostKindsNeverCarryTheHost() {
        val kinds = mapOf("192.168.3.7" to "ipv4_private", "10.0.0.2" to "ipv4_private", "172.20.1.1" to "ipv4_private",
            "100.80.1.1" to "ipv4_cgnat", "8.8.4.4" to "ipv4_public", "127.0.0.1" to "loopback", "[fd00::12]" to "ipv6",
            "remote-access-8096.zconnect.cn" to "zspace_remote", "www.zspace.cn" to "zspace_site", "nas" to "local_name",
            "nas.local" to "local_name", "my-emby.example.org" to "domain", "" to "")
        for ((host, kind) in kinds) assertEquals(host, kind, MediaServerConnectTrace.hostKind(host))
        val shape = MediaServerConnectTrace.describe(URI("https://remote-access-8096.zconnect.cn/emby"))
        assertEquals(setOf("https", "port_explicit", "port", "path_prefix", "host"), shape.keys().asSequence().toSet())
        assertTrue(shape.getBoolean("https") && !shape.getBoolean("port_explicit") && shape.getBoolean("path_prefix"))
        assertEquals(443, shape.getInt("port"))
        assertEquals("zspace_remote", shape.getString("host"))
    }

    private fun trace(provider: String = "emby"): MediaServerConnectTrace {
        var now = 1000L
        return MediaServerConnectTrace(7, provider) { now.also { now += 5 } }
    }

    @Test fun traceKeepsStepsStatusesAndShapeButNoSecrets() {
        val t = trace()
        val raw = "http://alice:secret@private-nas.example.org:8096/emby"
        t.address(raw, null)
        assertThrows(MediaServerFailure::class.java) { MediaServerAccount.normalize(raw, "emby") }
        t.failed(MediaServerFailure("Invalid server address"), false)
        val failed = t.snapshot()
        assertEquals("address", failed.getString("step"))
        assertEquals("failed", failed.getString("outcome"))
        assertEquals("http", failed.getJSONObject("address").getString("input_scheme"))
        assertFalse(failed.toString(), failed.toString().contains("private-nas") || failed.toString().contains("alice") || failed.toString().contains("secret"))

        val ok = trace()
        val address = MediaServerAccount.normalize("192.168.1.20", "emby")
        ok.address("192.168.1.20", address)
        assertEquals("running", ok.snapshot().getString("outcome"))
        ok.step("info"); ok.step("auth"); ok.step("probe"); ok.succeeded()
        val done = ok.snapshot()
        assertEquals("ok", done.getString("outcome"))
        assertEquals("probe", done.getString("step"))
        assertEquals("ipv4_private", done.getJSONObject("address").getString("host"))
        assertEquals(8096, done.getJSONObject("address").getInt("port"))
        assertEquals("""["scheme_added","port_defaulted"]""", done.getJSONObject("address").getJSONArray("fixups").toString())
        assertFalse(done.toString().contains("192.168"))
    }

    @Test fun errorCodesNameTheStepTransportRedirectAndStatus() {
        val t = trace(); t.step("auth")
        assertEquals("SERVER-AUTH HTTP 401", t.errorCode(MediaServerFailure("Server authentication required", 401)))
        t.step("info")
        assertEquals("SERVER-INFO TLS", t.errorCode(MediaServerFailure("Server unavailable", transportError = "SSLHandshakeException")))
        assertEquals("SERVER-INFO TIMEOUT", t.errorCode(MediaServerFailure("Server unavailable", transportError = "SocketTimeoutException")))
        assertEquals("SERVER-INFO REDIRECT HTTP 302", t.errorCode(MediaServerFailure("Media address differs from server", 302,
            redirect = "other_host", redirectHost = "zspace_site")))
        assertEquals("SERVER-INFO", t.errorCode(IllegalStateException()))
        t.failed(org.json.JSONException("private body"), false)
        assertEquals("exception", t.snapshot().getString("error"))
        assertEquals("JSONException", t.snapshot().getString("exception"))
        assertFalse(t.snapshot().toString().contains("private"))
    }

    private fun login(provider: String, handle: (String, Map<String, String>, String) -> Reply): Pair<MediaServerFailure?, List<String>> {
        val steps = ArrayList<String>()
        Fixture(handle).use { fixture ->
            val account = MediaServerAccount("device", "Test", fixture.url, "", provider)
            val error = runCatching { MediaServerHttp(account).use { EmbyClient(account, it).login("user", "pw", steps::add) } }
                .exceptionOrNull()
            return (error as MediaServerFailure?) to steps
        }
    }

    @Test fun signInReadsPublicInfoFirstAndNamesWhatIsWrong() {
        // A ZSpace remote-access gateway without its own session sends API calls to its home page.
        val gateway = login("emby") { _, _, _ -> Reply(302, "Location: https://www.zspace.cn/\r\n", byteArrayOf()) }
        assertEquals("Media address differs from server", gateway.first?.code)
        assertEquals(302, gateway.first?.httpStatus)
        assertEquals("other_host", gateway.first?.redirect)
        assertEquals("zspace_site", gateway.first?.redirectHost)
        assertEquals(listOf("info"), gateway.second)

        // A web page on the address (the NAS's own UI, a sign-in page): not the server's API.
        val page = login("emby") { _, _, _ -> Reply(body = "<html>private</html>".toByteArray()) }
        assertEquals("Check server address", page.first?.code)
        assertEquals(listOf("info"), page.second)
        val empty = login("emby") { _, _, _ -> Reply(body = "{}".toByteArray()) }
        assertEquals("Check server address", empty.first?.code)

        val jellyfin = login("emby") { _, _, _ -> Reply(body = """{"Id":"1","Version":"10.9","ProductName":"Jellyfin Server"}""".toByteArray()) }
        assertEquals("Wrong server type", jellyfin.first?.code)

        // The credential POST is never replayed through a redirect; its status is kept.
        val moved = login("emby") { request, _, _ ->
            if (request.contains("System/Info/Public")) Reply(body = """{"Id":"1","Version":"4.8","ServerName":"NAS"}""".toByteArray())
            else Reply(307, "Location: /emby/Users/AuthenticateByName\r\n", byteArrayOf())
        }
        assertEquals("Check server address", moved.first?.code)
        assertEquals(307, moved.first?.httpStatus)
        assertEquals("same_host", moved.first?.redirect)
        assertEquals(listOf("info", "auth"), moved.second)

        val denied = login("emby") { request, _, _ ->
            if (request.contains("System/Info/Public")) Reply(body = """{"Id":"1","Version":"4.8"}""".toByteArray())
            else Reply(401, body = "private".toByteArray())
        }
        assertEquals("Server authentication required", denied.first?.code)
        assertEquals(401, denied.first?.httpStatus)

        val ok = login("emby") { request, _, body ->
            if (request.contains("System/Info/Public")) Reply(body = """{"Id":"1","Version":"4.8","ServerName":"NAS"}""".toByteArray())
            else {
                assertEquals("pw", JSONObject(body).getString("Pw"))
                Reply(body = """{"AccessToken":"t","User":{"Id":"u1"}}""".toByteArray())
            }
        }
        assertNull(ok.first)
        assertEquals(listOf("info", "auth"), ok.second)
    }
}
