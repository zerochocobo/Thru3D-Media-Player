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

    @Test fun aClientNameTheUserTypedIsWhatTheServerSees() {
        // A shared server that admits only listed client names: the user may type one; blank stays Thru3D.
        assertEquals("", MediaServerAccount.clientName("  "))
        assertEquals("", MediaServerAccount.clientName(" Thru3D "))
        assertEquals("My Player", MediaServerAccount.clientName(" My Player "))
        for (bad in listOf("a\"b", "a\\b", "播放器", "a\nb", "x".repeat(41)))
            assertEquals(bad, "Invalid client name", runCatching { MediaServerAccount.clientName(bad) }.exceptionOrNull()?.message)
        val stored = MediaServerAccount("device", "Test", "http://nas", "k", "emby", client = "My Player")
        assertEquals("My Player", stored.json(true).getString("client"))
        assertFalse(stored.copy(client = "").json(true).has("client"))

        val token = Reply(body = """{"AccessToken":"t","User":{"Id":"u1"}}""".toByteArray())
        for (provider in listOf("emby", "jellyfin", "fnos")) {
            val info = Reply(body = (if (provider == "fnos") """{"Id":"1","ProductName":"Jellyfin Server","OperatingSystem":"fnOS"}"""
                else """{"Id":"1","Version":"4.8","ServerName":"NAS"}""").toByteArray())
            val seen = java.util.concurrent.CopyOnWriteArrayList<String>()
            Fixture { request, headers, _ ->
                headers.filterKeys { it == "authorization" || it == "x-emby-authorization" }.values
                    .forEach { seen.add(it.substringAfter("Client=\"").substringBefore('"')) }
                if (request.contains("System/Info/Public")) info else token
            }.use { fixture ->
                val account = MediaServerAccount("device", "Test", fixture.url, "", provider, client = "My Player")
                val signed = MediaServerHttp(account).use { EmbyClient(account, it).login("user", "pw") }
                assertEquals(provider, "My Player", signed.client)
                MediaServerHttp(signed).use { it.bytes(signed.endpoint("after"), 1024) }
            }
            assertTrue(provider, seen.isNotEmpty() && seen.all { it == "My Player" })
        }
    }

    @Test fun signInSuitsEmbyCompatibleServersAndKeepsWhatTheyRefuse() {
        val info = Reply(body = """{"Id":"1","Version":"4.8","ServerName":"NAS"}""".toByteArray())
        val token = Reply(body = """{"AccessToken":"t","User":{"Id":"u1"}}""".toByteArray())
        fun signIn(provider: String, handle: (String, Map<String, String>, String) -> Reply): MediaServerAccount = Fixture(handle).use { fixture ->
            val account = MediaServerAccount("device", "Test", fixture.url, "", provider)
            MediaServerHttp(account).use { EmbyClient(account, it).login("user", "pw") }.also { signed ->
                MediaServerHttp(signed).use { it.bytes(signed.endpoint("after"), 1024) }
            }
        }
        // Every Emby request carries both headers; a server that takes the JSON sign-in is asked once.
        val seen = java.util.concurrent.CopyOnWriteArrayList<String>()
        signIn("emby") { request, headers, _ ->
            seen.add(request.split(' ')[1].substringAfterLast('/') + ":" + headers["authorization"].orEmpty().substringBefore(',') + ":" +
                headers["x-emby-authorization"].orEmpty().substringBefore(',') + ":" + headers["content-type"].orEmpty())
            if (!headers["x-emby-authorization"].orEmpty().contains("DeviceId=\"device\"")) Reply(500, body = byteArrayOf())
            else if (request.contains("System/Info/Public")) info else token
        }
        val both = "Emby Client=\"Thru3D\":MediaBrowser Client=\"Thru3D\""
        assertEquals(listOf("Public:$both:", "AuthenticateByName:$both:application/json", "after:$both:"), seen.toList())

        // A NAS's own Emby-compatible server that answers the JSON sign-in with 400 gets a form.
        seen.clear()
        signIn("emby") { request, headers, body ->
            if (request.contains("System/Info/Public")) return@signIn info
            if (!request.contains("AuthenticateByName")) return@signIn token
            seen.add(headers.containsKey("x-emby-authorization").toString() + ":" + headers["content-type"])
            if (headers["content-type"] == "application/json") Reply(400, body = byteArrayOf())
            else if (body == "Username=user&Pw=pw&Password=pw") token else Reply(500, body = byteArrayOf())
        }
        assertEquals(listOf("true:application/json", "true:application/x-www-form-urlencoded"), seen.toList())

        // Jellyfin keeps its one header and its one sign-in.
        var plain = 0
        val other = login("jellyfin") { request, headers, _ ->
            if (headers.containsKey("x-emby-authorization")) Reply(500, body = byteArrayOf())
            else if (request.contains("System/Info/Public")) info else { plain++; Reply(400, body = byteArrayOf()) }
        }
        assertEquals(400, other.first?.httpStatus)
        assertEquals(1, plain)

        // Refused both ways: the first refusal is reported, with what the server said each time.
        val refused = login("emby") { request, headers, _ ->
            if (request.contains("System/Info/Public")) info
            else if (headers["content-type"] == "application/json") Reply(400, "Content-Type: application/json\r\n",
                "{\"msg\":\"name USER at 192.168.1.20:8021\nmissing X-Emby-Client\"}".toByteArray())
            else Reply(404, body = "no form here".toByteArray())
        }
        assertEquals("Server request failed", refused.first?.code)
        assertEquals(400, refused.first?.httpStatus)
        assertEquals("application/json {\"msg\":\"name <hidden> at <address> missing X-Emby-Client\"} | form 404 no form here",
            refused.first?.serverDetail)
        val trace = MediaServerConnectTrace(1, "emby").apply { step("auth"); failed(refused.first!!, false) }
        assertEquals(refused.first?.serverDetail, trace.snapshot().getString("server_detail"))

        // A form the server understood and then refused the password of is a wrong password.
        val wrong = login("emby") { request, headers, _ ->
            if (request.contains("System/Info/Public")) info
            else Reply(if (headers["content-type"] == "application/json") 400 else 401, body = byteArrayOf())
        }
        assertEquals("Server authentication required", wrong.first?.code)
        assertEquals(401, wrong.first?.httpStatus)
        // Any other refusal is not retried. (403 here: the desktop JDK gives no body for a 401 to a streamed POST.)
        var tries = 0
        val denied = login("emby") { request, _, _ ->
            if (request.contains("System/Info/Public")) info else { tries++; Reply(403, body = "Invalid user or password".toByteArray()) }
        }
        assertEquals(1, tries)
        assertEquals("Invalid <hidden> or password", denied.first?.serverDetail)

        assertEquals("a <address> b <address> c <address>", MediaServerConnectTrace.serverDetail(
            "a http://nas.local:8096/x?api_key=1 b 10.0.0.2 c 0123456789abcdef0123456789abcdef", emptyList()))
        assertEquals(200, MediaServerConnectTrace.serverDetail("x".repeat(600), listOf("ab")).length)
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

    @Test fun aServerThatRefusesTheAppSaysSoInItsOwnWords() {
        // xtcloud (2026-12-17): a shared Emby that admits only the clients its group announcement lists
        // answers 403 in plain text already on the public info, so the right password never got a chance.
        val plain = "Content-Type: text/plain\r\n"
        val listed = login("emby") { _, _, _ -> Reply(403, plain, "请使用群公告中允许的客户端进行访问".toByteArray()) }
        assertEquals("Server refused access", listed.first?.code)
        assertEquals(403, listed.first?.httpStatus)
        assertEquals("请使用群公告中允许的客户端进行访问", listed.first?.serverMessage)
        assertEquals(listOf("info"), listed.second)
        val trace = MediaServerConnectTrace(1, "emby").apply { step("info"); failed(listed.first!!, false) }
        assertTrue(trace.snapshot().getBoolean("server_message_shown"))
        assertEquals("text/plain 请使用群公告中允许的客户端进行访问", trace.snapshot().getString("server_detail"))

        // At sign-in: the typed user name never comes back on screen; JSON messages are read too.
        val info = Reply(body = """{"Id":"1","Version":"4.9","ServerName":"NAS"}""".toByteArray())
        val disabled = login("jellyfin") { request, _, _ ->
            if (request.contains("System/Info/Public")) info
            else Reply(403, "Content-Type: application/json\r\n", """{"message":"Account user is disabled"}""".toByteArray())
        }
        assertEquals("Server refused access", disabled.first?.code)
        assertEquals("Account <hidden> is disabled", disabled.first?.serverMessage)
        assertEquals(listOf("info", "auth"), disabled.second)

        // A proxy's block page, an empty body or a 401 keep the old reading.
        for (reply in listOf(Reply(403, "Content-Type: text/html\r\n", "<html>blocked</html>".toByteArray()),
                Reply(403, plain, byteArrayOf()), Reply(401, plain, "Invalid".toByteArray()))) {
            val other = login("emby") { request, _, _ -> if (request.contains("System/Info/Public")) info else reply }
            assertEquals("Server authentication required", other.first?.code)
            assertEquals("", other.first?.serverMessage)
        }
        assertEquals("", refusalMessage("text/plain", "x".repeat(161)))
        assertEquals("a b", refusalMessage("text/plain", " a\r\n b "))
        assertEquals("quoted", refusalMessage("application/json", "\"quoted\""))
    }
}
