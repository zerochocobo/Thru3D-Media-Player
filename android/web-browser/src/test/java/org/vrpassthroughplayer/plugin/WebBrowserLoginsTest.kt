package org.vrpassthroughplayer.plugin

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class WebBrowserLoginsTest {
    private var disk: String? = null
    private fun store() = WebBrowserLogins({ disk }, { disk = it })

    @Test
    fun savedLoginsFillTheirSiteAndSubdomainsOnly() {
        val logins = store()
        logins.save("https://accounts.example.com", "https://accounts.example.com", "", "ann", "secret", null, 1)
        logins.save("https://other.test", "", "", "bob", "pw", null, 2)
        assertEquals(listOf("ann"), logins.fetch("example.com").map { it.username })
        assertEquals(listOf("ann"), logins.fetch("accounts.example.com").map { it.username })
        assertTrue(logins.fetch("ample.com").isEmpty())
        assertTrue(logins.fetch("").isEmpty())
    }

    @Test
    fun savingAgainReplacesTheSameAccount() {
        val logins = store()
        val first = logins.save("https://example.com", "", "", "ann", "old", null, 1)!!
        logins.save("https://example.com", "", "", "ann", "new", null, 5)
        assertEquals(1, logins.all().size)
        assertEquals("new", logins.all()[0].password)
        assertEquals(first.guid, logins.all()[0].guid)
        assertTrue(logins.known(first.guid))
        logins.save("https://example.com", "", "", "ann2", "x", first.guid, 6)
        assertEquals(listOf("ann2"), logins.all().map { it.username })
    }

    @Test
    fun theFileKeepsLoginsRefusalsAndTheOfferSwitch() {
        val logins = store()
        val saved = logins.save("https://example.com", "", "", "ann", "secret", null, 1)!!
        logins.refuse("https://never.test")
        logins.setOffer(false)
        val reopened = store()
        assertEquals(listOf("ann"), reopened.all().map { it.username })
        assertTrue(reopened.refused("https://never.test"))
        assertFalse(reopened.refused("https://example.com"))
        assertFalse(reopened.offer)
        assertEquals(1, reopened.remove(listOf(saved.guid)))
        assertTrue(store().all().isEmpty())
    }

    @Test
    fun theManagerListNeverCarriesPasswords() {
        val logins = store()
        logins.save("https://www.example.com:8443", "", "", "ann", "secret", null, 1)
        val item = logins.snapshot().getJSONObject(0)
        assertEquals("example.com", item.getString("site"))
        assertEquals("ann", item.getString("username"))
        assertFalse(item.toString().contains("secret"))
    }

    @Test
    fun anUnreadableFileStartsEmpty() {
        val logins = WebBrowserLogins({ throw IllegalStateException("key lost") }, { })
        assertTrue(logins.all().isEmpty())
        assertTrue(logins.offer)
    }

    @Test
    fun aHeldLoginShowsTheSiteAndUserButNotThePassword() {
        val first = WebBrowserLogins.Offer.from("https://www.example.com", "", "", "ann", "secret", null, false)
        val second = WebBrowserLogins.Offer.from("https://www.example.com", "", "", "ann", "secret", "g", true)
        assertTrue(second.id > first.id)
        val json = second.json()
        assertEquals("example.com", json.getString("site"))
        assertTrue(json.getBoolean("update"))
        assertFalse(json.toString().contains("secret"))
    }
}
