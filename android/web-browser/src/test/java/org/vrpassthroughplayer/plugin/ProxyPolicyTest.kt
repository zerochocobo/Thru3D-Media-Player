package org.vrpassthroughplayer.plugin

import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import java.net.Proxy
import java.net.URL

class ProxyPolicyTest {
    private fun parse(change: JSONObject.() -> Unit) =
        ProxySettings.parse(ProxySettings.DEFAULT.json().apply(change).toString())

    @Test fun defaultsKeepPlatformSelectionButLoopbackIsNeverSentToAnUpstream() {
        val defaults = ProxySettings.DEFAULT
        assertNull(defaults.browser.proxyFor(URL("https://video.example.org/movie")))
        assertNull(defaults.playback.proxyFor(URL("http://192.168.5.8/test")))
        val explicit = ProxyPolicy.create("127.0.0.1", 7890, false)
        for (name in listOf("localhost", "localhost.", "a.localhost", "127.0.0.1", "127.2.3.4", "[::1]", "[::ffff:127.0.0.1]")) {
            val url = URL("http://$name:4040/token")
            assertSame(Proxy.NO_PROXY, defaults.playback.proxyFor(url))
            assertSame(Proxy.NO_PROXY, explicit.proxyFor(url))
            assertEquals("", explicit.proxyUrlFor(url.toString()))
        }
        assertEquals("http://127.0.0.1:7890", explicit.proxyUrlFor("https://video.example.org/"))
        assertEquals("http://127.0.0.1:7890", explicit.proxyUrlFor("http://192.168.0.12/media"))
        assertEquals("", explicit.proxyUrlFor("file:///video.mp4"))
    }

    @Test fun privateNetworksAreLiteralAndTheProxyItselfMayBeOnTheLan() {
        val route = ProxyPolicy.create("192.168.50.1", 8123)
        for (name in listOf("10.0.1.2", "172.16.1.2", "172.31.255.255", "192.168.1.1",
                "169.254.3.1", "[fd12::3]", "[fe80::3]", "nas", "nas.local", "nas.lan", "nas.home.arpa")) {
            assertEquals(name, "", route.proxyUrlFor("https://$name/path"))
        }
        for (name in listOf("172.15.255.255", "172.32.0.1", "192.169.1.1", "[2001:db8::3]", "notlocal.test", "nas.local.example.org")) {
            assertEquals(name, "http://192.168.50.1:8123", route.proxyUrlFor("https://$name/"))
        }
        assertTrue(route.geckoBypass.contains("172.16.0.0/12"))
        assertTrue(route.geckoBypass.contains("[fc00::]/7"))
        assertTrue(route.geckoBypass.contains("<local>"))
    }

    @Test fun exclusionsAreWholeDomainSuffixesOrExactAddresses() {
        val policy = ProxyPolicy.create("[::1]", 8888, false, "*.Example.com, .cdn.test. 203.0.113.5，2001:db8::1")
        for (name in listOf("example.com", "a.EXAMPLE.com.", "cdn.test", "a.cdn.test", "203.0.113.5", "[2001:db8:0:0::1]"))
            assertEquals(name, "", policy.proxyUrlFor("https://$name:443/video"))
        for (name in listOf("notexample.com", "example.com.tld", "203.0.113.55", "[2001:db8::2]"))
            assertEquals(name, policy.url, policy.proxyUrlFor("https://$name/"))
        assertTrue(policy.url.startsWith("http://["))
        assertTrue(policy.url.endsWith("]:8888"))
        assertFalse(policy.geckoBypass.contains("<local>"))
        assertFalse(policy.pythonBypass.contains("*"))
    }

    @Test fun explicitNetworksRespectBothBoundariesAndIpFamiliesWithoutResolvingNames() {
        val route = ProxyPolicy.create("proxy.example.org", 7890, false,
            "100.64.0.0/10, [2001:db8:1234:8000::]/49,192.0.2.23/32,office.example.org")
        for (host in listOf("100.64.0.0", "100.127.255.255", "[2001:db8:1234:8000::1]",
                "[2001:db8:1234:ffff::1]", "192.0.2.23", "nas.office.example.org"))
            assertEquals(host, "", route.proxyUrlFor("https://$host/"))
        for (host in listOf("100.63.255.255", "100.128.0.0", "[2001:db8:1234:7fff::1]",
                "[2001:db8:1235:8000::1]", "192.0.2.24", "100.72.1.2.example.org"))
            assertEquals(host, route.url, route.proxyUrlFor("https://$host/"))
        assertTrue(route.geckoBypass.contains("100.64.0.0/10"))
        assertTrue(route.geckoBypass.contains("]/49"))
        assertTrue(route.pythonBypass.contains("100.64.0.0/10"))
        assertFalse(ProxyPolicy.create("proxy.test", 7890).proxyUrlFor("https://100.64.0.1/").isEmpty())
        for (bad in listOf("example.com/16", "1.2.3.4/33", "::/129", "192.168.1.2/24", "10.0.0.0/8/8",
                "10.0.0.0/+8", "10.0.0.0/", "0.0.0.0/0", "[::1]/64")) {
            val error = assertThrows(IllegalArgumentException::class.java) { parse { put("bypass_hosts", bad) } }
            assertEquals(bad, "bypass", error.message)
        }
    }

    @Test fun bothProfilesRoundTripAndOnlyEffectiveChangesRequireRestart() {
        val defaults = ProxySettings.DEFAULT
        val follows = parse { put("playback_mode","browser") }
        assertFalse(follows.changedFrom(defaults))
        val both = parse {
            put("browser_mode","manual"); put("browser_host","Proxy.Lan"); put("browser_port","1234")
            put("playback_mode","browser")
        }
        assertSame(both.browser, both.playback)
        assertEquals("http://proxy.lan:1234", both.playback.url)
        assertTrue(both.changedFrom(defaults))
        assertFalse(ProxySettings.parse(both.json().toString()).changedFrom(both))
        val independent = parse {
            put("browser_mode","manual"); put("browser_host","proxy.lan")
            put("playback_mode","manual"); put("playback_host","player.lan")
        }
        assertEquals("http://proxy.lan:7890", independent.browser.url)
        assertEquals("http://player.lan:7890", independent.playback.url)
        val playback = parse { put("playback_mode","manual"); put("playback_host","player.lan") }
        assertFalse(playback.browser.enabled)
        val differentRules = ProxySettings.parse(playback.json().put("bypass_lan",false).toString())
        assertTrue(differentRules.changedFrom(playback))
    }

    @Test fun diagnosticsExposeOnlyTheTwoModeNames() {
        assertEquals("browser=default playback=default", ProxySettings.DEFAULT.diagnosticModes())
        val proxy = parse {
            put("browser_mode", "manual"); put("browser_host", "secret.example.org"); put("browser_port", 3128)
            put("playback_mode", "browser"); put("bypass_hosts", "private.lan,192.168.1.1")
        }
        assertEquals("browser=manual playback=browser", proxy.diagnosticModes())
        val separate = ProxySettings.parse(proxy.json().put("playback_mode", "manual")
            .put("playback_host", "another.example.org").toString())
        assertEquals("browser=manual playback=manual", separate.diagnosticModes())
    }

    @Test fun invalidInputCannotIntroduceCredentialsPathsOrWildcards() {
        for (host in listOf("", "user:pass@host", "http://proxy", "proxy:3128", "host/t", "x?x",
                "999.9.9.9", "host name", "a\r\nfoo", "[::z]", "127.1", "-host.test", "abc..test")) {
            val e = assertThrows(IllegalArgumentException::class.java) { parse { put("browser_mode","manual"); put("browser_host",host) } }
            assertEquals(host,"host", e.message)
        }
        for (port in listOf("0","65536","garbage","22.5","-1")) {
            val e = assertThrows(IllegalArgumentException::class.java) { parse { put("playback_port",port) } }
            assertEquals("port", e.message)
        }
        for (list in listOf("*","**.com","abc:123","foo/?secret", "a,".repeat(33))) {
            val e = assertThrows(IllegalArgumentException::class.java) { parse { put("bypass_hosts",list) } }
            assertEquals("bypass",e.message)
        }
    }
}
