package org.vrpassthroughplayer.plugin

import org.junit.Assert.*
import org.junit.Test
import org.mozilla.geckoview.GeckoSessionSettings

class GeckoLoginPrivacyTest {
    @Test fun aPrivateLoginNeverSharesCookiesWithTheBrowserOrAnotherLogin() {
        val first = GeckoLoginSession.settings("a", privateMode = true, desktop = true)
        val second = GeckoLoginSession.settings("b", privateMode = true, desktop = true)
        assertTrue(first.usePrivateMode)
        assertTrue(second.usePrivateMode)
        assertNotNull(first.contextId)
        assertNotEquals(first.contextId, second.contextId)
    }

    @Test fun ordinaryLoginsKeepTheBrowserProfile() {
        val settings = GeckoLoginSession.settings("a", privateMode = false, desktop = false)
        assertFalse(settings.usePrivateMode)
        assertNull(settings.contextId)
    }

    @Test fun privacyDoesNotChangeTheRequestedPageMode() {
        for (isPrivate in listOf(true, false)) {
            val desktop = GeckoLoginSession.settings("a", isPrivate, desktop = true)
            assertEquals(GeckoSessionSettings.USER_AGENT_MODE_DESKTOP, desktop.userAgentMode)
            assertEquals(GeckoSessionSettings.VIEWPORT_MODE_DESKTOP, desktop.viewportMode)
            val mobile = GeckoLoginSession.settings("a", isPrivate, desktop = false)
            assertEquals(GeckoSessionSettings.USER_AGENT_MODE_MOBILE, mobile.userAgentMode)
            assertEquals(GeckoSessionSettings.VIEWPORT_MODE_MOBILE, mobile.viewportMode)
        }
    }

    @Test fun privatePagesKeepTheFontsOfOrdinaryPages() {
        // Gecko hides vendor fonts from private pages by default; Chinese became boxes on PICO 4 Ultra.
        val source = listOf("src/main/java/org/vrpassthroughplayer/plugin/WebBrowser.kt",
            "android/web-browser/src/main/java/org/vrpassthroughplayer/plugin/WebBrowser.kt")
            .map { java.io.File(it) }.first { it.isFile }.readText()
        val engine = source.substringAfter("internal fun engine(owner: Activity)").substringBefore("private fun hardwareAv1")
        assertTrue(engine.contains("setGeckoPref(\"privacy.fingerprintingProtection.pbmode\", false,"))
    }
}
