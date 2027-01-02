package org.vrpassthroughplayer.plugin

import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class PikpakWebLoginTest {
    @Test fun authorizeUrlCarriesPkceAndLoopbackRedirect() {
        val url = PikpakWebLogin.authorizeUrl(PikpakWebLogin.CLIENT, "challenge", "state")
        assertTrue(url.startsWith("https://mypikpak.com/drive/auth-center?client_id=${PikpakWebLogin.CLIENT}"))
        assertTrue("redirect_uri=http%3A%2F%2F127.0.0.1%3A53682%2Fcallback" in url && "response_type=code" in url)
        assertTrue("scope=files%3Aread" in url && "state=state" in url)
        assertTrue("code_challenge=challenge" in url && url.endsWith("code_challenge_method=S256"))
    }
    @Test fun callbackIsRecognisedAndParsed() {
        val value = "http://127.0.0.1:53682/callback?code=a%2Bb&state=s1"
        assertTrue(PikpakWebLogin.callback(value))
        assertFalse(PikpakWebLogin.callback("http://127.0.0.1:53682/callbackx?code=1"))
        assertFalse(PikpakWebLogin.callback("http://127.0.0.1:5368/callback?code=1"))
        assertFalse(PikpakWebLogin.callback("https://mypikpak.com/?redirect=http://127.0.0.1:53682/callback"))
        assertEquals(mapOf("code" to "a+b", "state" to "s1"), PikpakWebLogin.parameters(value))
    }
    @Test fun mainFrameStaysOnPikpak() {
        assertTrue(PikpakWebLogin.allowed("https://mypikpak.com/drive/auth-center?client_id=x", true))
        assertTrue(PikpakWebLogin.allowed("https://user.mypikpak.net/login", true))
        assertFalse(PikpakWebLogin.allowed("https://mypikpak.com.example/", true))
        assertFalse(PikpakWebLogin.allowed("http://mypikpak.com/", true))
        assertFalse(PikpakWebLogin.allowed("https://mypikpak.com:8443/", true))
        assertTrue(PikpakWebLogin.allowed("https://captcha.example/frame", false))
        assertTrue(PikpakWebLogin.allowed("about:blank", false))
        assertFalse(PikpakWebLogin.allowed("about:blank", true))
    }
    @Test fun additionKeepsOnlyTheRefreshCredential() {
        val addition = PikpakWebLogin.addition(JSONObject().put("refresh_token", "r").put("access_token", "a"))
        assertEquals("r", addition.getString("refresh_token"))
        assertEquals("", addition.getString("root_folder_id"))
        assertFalse(addition.has("access_token"))
        assertThrows(IllegalArgumentException::class.java) { PikpakWebLogin.addition(JSONObject()) }
    }
    @Test fun providerUsesTokenMount() {
        assertFalse(CloudDrive.TRIAL_PROVIDERS.containsKey(CloudDrive.PIKPAK))
        assertEquals("PikPak（测试版）", CloudDrive.PROVIDERS[CloudDrive.PIKPAK])
        assertTrue(OpenListBackend.supported(CloudDrive.PIKPAK))
        val orders = CloudLibrary.sortOrders(CloudDrive.PIKPAK)
        assertEquals(listOf("name_asc", "name_desc", "modified_desc", "modified_asc", "source"), (0 until orders.length()).map { orders.getString(it) })
        assertEquals("modified_desc", CloudLibrary.effectiveOrder(CloudDrive.PIKPAK, "modified_desc"))
        assertEquals("source", CloudLibrary.effectiveOrder(CloudDrive.PIKPAK, "size_desc"))
        for (other in listOf(CloudDrive.THUNDER, CloudDrive.OPEN123)) assertEquals("source", CloudLibrary.effectiveOrder(other, "modified_desc"))
        assertEquals(100, CloudPaging.defaultSize(CloudDrive.PIKPAK))
    }
}
