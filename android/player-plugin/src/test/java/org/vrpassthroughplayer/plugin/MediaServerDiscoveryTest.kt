package org.vrpassthroughplayer.plugin

import org.junit.Assert.*
import org.junit.Assume.assumeTrue
import org.junit.Test
import java.net.HttpURLConnection
import java.net.URL

class MediaServerDiscoveryTest {
    private fun scanner(provider: String, requests: MutableList<String>? = null) = MediaServerDiscovery { url ->
        object : HttpURLConnection(url) {
            override fun connect() {}
            override fun disconnect() {}
            override fun usingProxy() = false
            override fun getOutputStream() = java.io.ByteArrayOutputStream()
            override fun getResponseCode(): Int {
                if (url.port == 25600) {
                    requests?.add("$requestMethod ${url.path}")
                    assertNull(getRequestProperty("Authorization"))
                    assertNull(getRequestProperty("Cookie"))
                    assertNull(getRequestProperty("X-API-Key"))
                    assertFalse(instanceFollowRedirects)
                }
                return when (provider) {
                    "locked" -> 401
                    "redirect" -> 302
                    else -> 200
                }
            }
            override fun getInputStream(): java.io.InputStream {
                assertNull(getRequestProperty("Authorization"))
                assertNull(getRequestProperty("ApiKey"))
                assertFalse(instanceFollowRedirects)
                val body = when {
                    requests != null && url.port != 25600 -> "<html>Unrelated server</html>"
                    url.path == "/manifest.json" && provider in setOf("komga", "wrongClaim", "unclaimed") ->
                        """{"name":"Komga","short_name":"Komga"}"""
                    url.path == "/api/v1/claim" && provider == "wrongClaim" -> """{"isClaimed":"true"}"""
                    url.path == "/api/v1/claim" -> """{"isClaimed":${provider != "unclaimed"}}"""
                    url.path == "/System/Info/Public" && provider == "fnos" -> """{"Id":"3","Version":"10.10.0","ProductName":"Jellyfin Server","OperatingSystem":"fnOS"}"""
                    url.path == "/System/Info/Public" && provider == "emby" -> """{"Id":"1","Version":"4","LocalAddresses":[],"RemoteAddresses":[],"ServerName":"NAS"}"""
                    url.path == "/System/Info/Public" && provider == "jellyfin" -> """{"Id":"2","Version":"10","ProductName":"Jellyfin Server"}"""
                    url.path == "/graphql" && provider == "stash" -> """{"data":{"version":{"version":"v0.31"}}}"""
                    url.path == "/api.json" && provider == "xbvr" -> """{"info":{"title":"XBVR API"},"paths":{"/api/scene/list":{}}}"""
                    else -> "<html>Unrelated server</html>"
                }
                return body.byteInputStream()
            }
        }
    }
    @Test fun identifiesAllProvidersWithoutCredentialsOrPortGuessing() {
        for (provider in listOf("emby", "jellyfin", "fnos", "stash", "xbvr", "komga")) scanner(provider).use {
            assertEquals(provider, it.identify("http://192.168.31.185:12345")?.provider)
        }
        scanner("other").use { assertNull(it.identify("http://192.168.31.185:9999")) }
        scanner("locked").use { assertEquals("", it.identify("http://192.168.31.185:9999")?.provider) }
    }
    @Test fun scansKomgaDefaultPortUsingOnlyPublicGets() {
        val requests = java.util.concurrent.CopyOnWriteArrayList<String>()
        val found = java.util.concurrent.CopyOnWriteArrayList<MediaServerDiscovery.Found>()
        scanner("komga", requests).use {
            it.scan(MediaServerDiscovery.Subnet("192.0.2.1", 32)) { item -> found.add(item) }
        }
        assertEquals(listOf("GET /manifest.json", "GET /api/v1/claim"), requests)
        assertEquals(listOf(MediaServerDiscovery.Found("http://192.0.2.1:25600", "komga", "Komga")), found)
    }
    @Test fun komgaRequiresMatchingManifestAndBooleanClaimStatus() {
        val base = "http://192.0.2.1:25600"
        scanner("unclaimed").use { assertEquals("komga", it.identify(base)?.provider) }
        for (provider in listOf("other", "locked", "wrongClaim", "redirect")) {
            scanner(provider).use { assertNotEquals("komga", it.identify(base)?.provider) }
        }
    }
    @Test fun subnetBoundsAndBroadcastValidation() {
        val small = MediaServerDiscovery.Subnet("192.168.31.185", 24)
        assertEquals("192.168.31.255", small.broadcast)
        assertEquals(254, small.hosts().size)
        assertTrue(small.contains("192.168.31.10")); assertFalse(small.contains("192.168.32.10"))
        val large = MediaServerDiscovery.Subnet("10.20.30.40", 16)
        assertTrue(large.limited); assertEquals(254, large.hosts().size)
        assertEquals("10.20.255.255", large.broadcast)
        assertEquals("http://192.168.31.185:1234/emby", MediaServerDiscovery.advertised("http://192.168.31.185:1234/emby/", "192.168.31.185", small))
        for (bad in listOf("https://evil.invalid/", "http://192.168.31.186/", "file:///etc/passwd", "http://user:pass@192.168.31.185/", "http://192.168.31.185/?key=secret"))
            assertNull(MediaServerDiscovery.advertised(bad, "192.168.31.185", small))
    }
    @Test fun closedScanCannotMakeRequests() {
        var requests = 0
        val scanner = MediaServerDiscovery { requests++; throw IllegalStateException() }
        scanner.close()
        assertNull(scanner.identify("http://192.168.31.185:9999"))
        assertEquals(0, requests)
    }
    @Test fun optionalRealServers() {
        val host = System.getenv("VRPP_DISCOVERY_TEST_HOST").orEmpty()
        assumeTrue(host.isNotBlank())
        MediaServerDiscovery().use {
            assertEquals("emby", it.identify("http://$host:8096")?.provider)
            assertEquals("stash", it.identify("http://$host:9999")?.provider)
        }
        MediaServerDiscovery().use {
            val found = java.util.concurrent.CopyOnWriteArrayList<MediaServerDiscovery.Found>()
            // Restrict the integration test to the explicitly supplied machine.
            val count = it.scan(MediaServerDiscovery.Subnet(host, 32)) { server -> found.add(server) }
            assertTrue(found.map { server -> server.provider }.containsAll(listOf("emby", "stash")))
            assertEquals(count, found.map { server -> server.address }.distinct().size)
        }
    }
}
