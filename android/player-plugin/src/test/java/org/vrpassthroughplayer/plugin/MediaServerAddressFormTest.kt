package org.vrpassthroughplayer.plugin

import org.junit.Assert.*
import org.junit.Test

/** The sign-in form's address in three parts (user, 2026-12-17): http/https, domain or IP, port (blank: 80/443). */
class MediaServerAddressFormTest {
    private fun base(https: Boolean, host: String, port: String, provider: String = "emby") =
        MediaServerAddressForm.normalize(https, host, port, provider).second.base

    @Test fun blankPortIsTheSchemesOwn() {
        assertEquals("http://192.168.1.20:8096", base(false, "192.168.1.20", "8096"))
        assertEquals("http://192.168.1.20", base(false, "192.168.1.20", ""))
        assertEquals("https://xtcloud.shop", base(true, "xtcloud.shop", ""))
        assertEquals("https://emby.example.org:8920", base(true, "emby.example.org", "8920"))
        // fnOS no longer gets 8005 behind the user's back: the form starts with it filled in instead.
        assertEquals("http://192.168.1.20", base(false, "192.168.1.20", "", "fnos"))
        assertEquals("8005", MediaServerAddressForm.usualPort("fnos"))
        assertEquals("8096", MediaServerAddressForm.usualPort("jellyfin"))
        assertEquals("", MediaServerAddressForm.usualPort("stash"))
    }

    @Test fun aWholeAddressInTheHostFieldStillWorks() {
        // Its scheme wins over the switch, a port written into it over the port field.
        assertEquals("https://nas.example.org/emby", base(false, "https://nas.example.org/emby/web/index.html#!/home", ""))
        assertEquals("http://nas.local:8920", base(false, "nas.local:8920", "8096"))
        assertEquals("http://nas.local:8096", base(false, "nas.local:", "8096"))
        assertEquals("http://192.168.1.20:8096/emby", base(false, "192.168.1.20/emby/", "8096"))
        // A system IME left in Chinese types a full-width colon.
        assertEquals("http://192.168.31.185:8096", base(false, " 192.168.31.185：8096 ", ""))
        assertEquals("http://[fd00::12]:8096", base(false, "fd00::12", "8096"))
        assertEquals("http://[fd00::12]:9000", base(false, "[fd00::12]:9000", "8096"))
        val fixups = ArrayList<String>()
        MediaServerAddressForm.compose(false, "https://a.example:444", "", fixups)
        assertEquals(listOf("host_scheme", "host_port"), fixups)
    }

    @Test fun badPartsNameWhatIsWrong() {
        for ((host, port) in listOf("" to "8096", "   " to "", "a b" to "", "ftp://nas" to "", "user:pw@nas" to ""))
            assertThrows("$host|$port", MediaServerFailure::class.java) { base(false, host, port) }
        for (port in listOf("0", "65536", "80a", "123456")) {
            val e = assertThrows(port, MediaServerFailure::class.java) { base(false, "nas", port) }
            assertEquals("Invalid port", e.code)
        }
    }

    @Test fun savedAddressesSplitBack() {
        fun split(value: String) = MediaServerAddressForm.split(value)
        assertEquals(MediaServerAddressForm.Parts(false, "192.168.1.20", "8096"), split("http://192.168.1.20:8096"))
        assertEquals(MediaServerAddressForm.Parts(true, "nas.example.org/emby", ""), split("https://nas.example.org/emby"))
        assertEquals(MediaServerAddressForm.Parts(true, "x.example", "8443"), split("https://x.example:8443/"))
        assertEquals(MediaServerAddressForm.Parts(false, "nas", ""), split("http://nas:80"))
        assertEquals(MediaServerAddressForm.Parts(false, "", ""), split(""))
        assertEquals(MediaServerAddressForm.Parts(false, "", ""), split("http://"))
        assertEquals(MediaServerAddressForm.Parts(false, "[fd00::12]", "8096"), split("http://[fd00::12]:8096"))
        // Round trip.
        for (saved in listOf("http://192.168.1.20:8096", "https://nas.example.org/emby", "http://[fd00::12]:8096", "https://x.example:8443"))
            split(saved).let { assertEquals(saved, base(it.https, it.host, it.port)) }
        assertEquals(true to "x.example", MediaServerAddressForm.pastedScheme("HTTPS://x.example"))
        assertEquals(null to "ftp://x", MediaServerAddressForm.pastedScheme("ftp://x"))
    }
}
