package org.vrpassthroughplayer.plugin

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

class WebBrowserWidevineTest {
    @Before fun clear() = WebBrowserWidevine.reset()

    @Test fun onlyYoukuDocumentsQualify() {
        for (url in listOf("https://v.youku.com/v_show/id_X.html", "https://www.youku.com/", "https://youku.com/"))
            assertTrue(url, WebBrowserWidevine.youku(url))
        for (url in listOf("http://v.youku.com/", "https://youku.com.example/", "https://notyouku.com/", "https://v.youku.com:8443/",
            "https://user@v.youku.com/", "https://www.youtube.com/", "not a url", ""))
            assertFalse(url, WebBrowserWidevine.youku(url))
    }

    @Test fun firstAnswerIsNoUntilTheBackgroundProbeSucceeds() {
        val queued = mutableListOf<() -> Unit>()
        assertFalse(WebBrowserWidevine.ready({ true }, 0) { queued += it })
        assertEquals(1, queued.size)
        // Still running: no second probe, still no.
        assertFalse(WebBrowserWidevine.ready({ true }, 1) { queued += it })
        assertEquals(1, queued.size)
        queued.removeAt(0)()
        assertTrue(WebBrowserWidevine.ready({ error("not probed again") }, 2) { queued += it })
        assertTrue(queued.isEmpty())
    }

    @Test fun missingCertificateIsLookedAtAgainOnlyAfterAWhile() {
        var probes = 0
        val now: (() -> Unit) -> Unit = { it() }
        assertFalse(WebBrowserWidevine.ready({ probes++; false }, 0, now))
        assertFalse(WebBrowserWidevine.ready({ probes++; false }, 29_999, now))
        assertEquals(1, probes)
        assertFalse(WebBrowserWidevine.ready({ probes++; throw IllegalStateException() }, 30_000, now))
        assertEquals(2, probes)
        // Provisioned meanwhile by another site.
        assertTrue(WebBrowserWidevine.ready({ probes++; true }, 60_000, now))
        assertEquals(3, probes)
    }
}
