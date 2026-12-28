package org.vrpassthroughplayer.plugin

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class WebBrowserExtensionsTest {
    private val rules = WebBrowserExtensionRules

    /** 9TWAUQV9: "Download file" on the store's page saved the extension instead of installing it. */
    @Test
    fun onlyTheStoresOwnFilesAreInstalled() {
        assertTrue(rules.storeFile("https://addons.mozilla.org/firefox/downloads/file/4412673/ublock_origin-1.62.0.xpi"))
        assertTrue(rules.storeFile("https://addons.mozilla.org/firefox/downloads/latest/some-id/latest.XPI?src=page"))
        for (other in listOf("http://addons.mozilla.org/a.xpi", "https://addons.mozilla.org.example.com/a.xpi", "https://example.com/addons.mozilla.org/a.xpi",
            "https://addons.mozilla.org@example.com/a.xpi", "https://user@addons.mozilla.org/a.xpi", "https://addons.mozilla.org:8443/a.xpi",
            "https://addons.mozilla.org/firefox/files/source.zip", "https://addons.mozilla.org/get?name=a.xpi", "blob:https://addons.mozilla.org/a.xpi", "", "not an address"))
            assertFalse(other, rules.storeFile(other))
    }

    @Test
    fun aRefusedInstallSaysNothingAndTheOthersSayWhy() {
        assertEquals("", rules.failure(-100))
        assertEquals("", rules.failure(-101))
        assertEquals("extension_network", rules.failure(-1))
        assertEquals("extension_damaged", rules.failure(-3))
        assertEquals("extension_blocked", rules.failure(-5))
        assertEquals("extension_blocked", rules.failure(-10))
        assertEquals("extension_incompatible", rules.failure(-11))
        assertEquals("extension_failed", rules.failure(-8))
        assertEquals("extension_failed", rules.failure(12345))
    }

    @Test
    fun onlyMozillaOrTheEngineCanHoldAnExtensionOff() {
        assertEquals("", rules.blocked(0))
        assertEquals("", rules.blocked(2)) // The user's own switch.
        assertEquals("blocked", rules.blocked(4 or 2))
        assertEquals("blocked", rules.blocked(16))
        assertEquals("incompatible", rules.blocked(32))
    }

    @Test
    fun updatesAreLookedForOnceADayEvenAfterTheClockMovedBack() {
        val day = rules.UPDATE_INTERVAL_MS
        assertTrue(rules.updateDue(0, 5 * day))
        assertFalse(rules.updateDue(5 * day, 5 * day + 1000))
        assertTrue(rules.updateDue(5 * day, 6 * day))
        assertTrue(rules.updateDue(9 * day, 5 * day))
    }

    @Test
    fun onlyPagesOfAnInstalledExtensionBelongToIt() {
        val bases = mapOf("moz-extension://1111-aaaa/" to "one@test", "moz-extension://2222-bbbb/" to "two@test")
        assertEquals("one@test", rules.owner("moz-extension://1111-aaaa/options.html#tab", bases))
        assertEquals("two@test", rules.owner("moz-extension://2222-bbbb/", bases))
        assertNull(rules.owner("moz-extension://1111-aaaa.evil/", bases))
        assertNull(rules.owner("moz-extension://3333-cccc/popup.html", bases))
        assertNull(rules.owner("https://example.com/moz-extension://1111-aaaa/", bases))
        // A damaged base address must not open every extension page.
        assertNull(rules.owner("moz-extension://3333-cccc/", mapOf("moz-extension://" to "x", "" to "y")))
    }

    @Test
    fun namesStayOnOneLineAndCannotTurnTheTextRound() {
        assertEquals("Block ads now", rules.line("  Block\n ads\t\tnow\u0000 ", 80))
        assertEquals("safe gpj.exe", rules.line("safe \u202Egpj.exe\u2066\u200F", 80))
        assertEquals("abc", rules.line("abcdef", 3))
        assertEquals("", rules.line(null, 80))
        val list = rules.list(arrayOf("tabs", "tabs", "", "storage", "alarms"), 2)
        assertEquals(listOf("tabs", "storage"), (0 until list.length()).map { list.getString(it) })
    }

    @Test
    fun anIconIsWrittenAsStraightRgbaRowsAfterItsHeader() {
        val bytes = rules.iconBytes(2, 1, intArrayOf(0x80112233.toInt(), 0xFFFEDCBA.toInt()))
        assertEquals(listOf(0x54, 0x33, 0x44, 0x49, 2, 0, 0, 0, 1, 0, 0, 0, 2, 0, 0, 0,
            0x11, 0x22, 0x33, 0x80, 0xFE, 0xDC, 0xBA, 0xFF), bytes.map { it.toInt() and 0xFF })
    }

    @Test
    fun anUpdateGetsItsOwnIconFile() {
        val name = rules.iconName("../../one@test", "1.0")
        assertTrue(Regex("[0-9a-f]{40}\\.t3di").matches(name))
        assertNotEquals(name, rules.iconName("../../one@test", "1.1"))
        assertEquals(name, rules.iconName("../../one@test", "1.0"))
    }
}
