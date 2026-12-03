package org.vrpassthroughplayer.plugin

import android.app.Activity
import org.json.JSONObject
import java.net.URI

/** PikPak official OAuth + PKCE for the registered public client. The loopback redirect is
 * consumed before Gecko loads it, so no local listener exists and its port never matters. */
internal class PikpakWebLogin(host: () -> Activity?, authorized: (JSONObject) -> Boolean,
    exchange: ((JSONObject, CloudCancellation) -> JSONObject)? = null) :
    PkceWebLogin(host, authorized, exchange, Spec("/pikpak-auth", "PikpakOAuth", { CLIENT }, Companion::authorizeUrl,
        Companion::callback, Companion::allowed)) {

    companion object {
        /** Registered 2026-12-03 as "Thru3D Media Player" with files:read. Public, not a secret. */
        const val CLIENT = "4a0e710d-14b5-43af-b35a-7baba6b271af"
        const val REDIRECT = "http://127.0.0.1:53682/callback"
        const val SCOPE = "files:read"
        fun authorizeUrl(client: String, challenge: String, state: String): String {
            val q = PkceWebLogin::query
            return "https://mypikpak.com/drive/auth-center?client_id=${q(client)}&redirect_uri=${q(REDIRECT)}" +
                "&response_type=code&scope=${q(SCOPE)}&state=$state&code_challenge=$challenge&code_challenge_method=S256"
        }
        fun callback(value: String) = value.startsWith("$REDIRECT?") || value == REDIRECT
        fun parameters(value: String) = PkceWebLogin.parameters(value)
        /** The sign-in pages stay on PikPak; verification widgets may frame other https hosts. */
        fun allowed(value: String, mainFrame: Boolean): Boolean {
            if (!mainFrame && value == "about:blank") return true
            val uri = runCatching { URI(value) }.getOrNull() ?: return false
            if (uri.scheme != "https" || uri.rawUserInfo != null || uri.port !in setOf(-1, 443)) return false
            return !mainFrame || CloudDrive.within(uri.host, "mypikpak.com") || CloudDrive.within(uri.host, "mypikpak.net")
        }
        fun addition(value: JSONObject): JSONObject {
            require(value.optString("refresh_token").length in 1..16384)
            return JSONObject().put("root_folder_id", "").put("refresh_token", value.getString("refresh_token"))
        }
    }
}
