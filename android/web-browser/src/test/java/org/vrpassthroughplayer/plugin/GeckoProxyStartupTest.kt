package org.vrpassthroughplayer.plugin

import org.junit.Assert.*
import org.junit.Test

class GeckoProxyStartupTest {
    @Test fun defaultsDoNotWriteOrDelayGecko() {
        val startup = GeckoProxyStartup(ProxyPolicy.DEFAULT)
        startup.start()
        assertTrue(startup.settings.isEmpty())
        assertTrue(startup.ready)
        var result: Boolean? = null
        startup.whenReady { result = it }
        assertEquals(true, result)
    }

    @Test fun firstTabAndLoginWaitForAllEffectiveSettings() {
        val policy = ProxyPolicy.create("proxy.test", 8118, bypassHosts = "example.test")
        val startup = GeckoProxyStartup(policy)
        val settings = startup.settings
        assertEquals("proxy.test", settings["network.proxy.http"])
        assertEquals(8118, settings["network.proxy.http_port"])
        assertEquals("proxy.test", settings["network.proxy.ssl"])
        assertEquals(8118, settings["network.proxy.ssl_port"])
        assertEquals(1, settings["network.proxy.type"])
        assertEquals(policy.geckoBypass, settings["network.proxy.no_proxies_on"])
        val events = mutableListOf<Boolean>()
        startup.whenReady { events.add(it) }
        startup.whenReady { events.add(it) }
        assertTrue(events.isEmpty())
        assertFalse(startup.failed)
        assertFalse(startup.ready)
        startup.verify(settings)
        assertTrue(startup.ready)
        startup.whenReady { events.add(it) }
        assertEquals(listOf(true, true, true), events)
    }

    @Test fun transientMismatchGetsOneRetryWithTheOriginalDeadline() {
        for (outcome in listOf("success", "failure", "timeout")) {
            val startup = GeckoProxyStartup(ProxyPolicy.create("proxy.example.org", 3128))
            var attempts = 0
            val queue = mutableListOf<Runnable>()
            startup.applyWithRetry({ complete ->
                attempts++
                complete(if (attempts == 1) startup.settings - "network.proxy.ssl"
                    else if (outcome == "success") startup.settings else null)
            }) { queue.add(it) }
            assertFalse(startup.ready)
            assertFalse(startup.failed)
            if (outcome == "timeout") startup.verify(null)
            queue.single().run()
            assertEquals(1, queue.size)
            assertEquals(if (outcome == "timeout") 1 else 2, attempts)
            assertEquals(outcome == "success", startup.ready)
            assertEquals(outcome != "success", startup.failed)
        }
    }

    @Test fun timeoutMissingAndShadowedPrefsNeverAllowDirectFallback() {
        val policy = ProxyPolicy.create("127.0.0.1", 7890)
        val wanted = GeckoProxyStartup(policy).settings
        for (readback in listOf(null, wanted - "network.proxy.ssl", wanted + ("network.proxy.type" to 5))) {
            val startup = GeckoProxyStartup(policy)
            val events = mutableListOf<Boolean>()
            startup.whenReady { events.add(it) }
            startup.verify(readback)
            startup.verify(wanted) // Late completion after the timeout must not restart a failed login.
            startup.whenReady { events.add(it) }
            assertTrue(startup.failed)
            assertFalse(startup.ready)
            assertEquals(listOf(false, false), events)
        }
    }
}
