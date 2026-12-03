package org.vrpassthroughplayer.plugin

import android.app.Activity
import org.json.JSONObject
import java.net.URI

/** GuangYaPan Web OAuth + PKCE with its registered thru3d:// redirect. */
internal class GuangyaWebLogin(host: () -> Activity?, authorized: (JSONObject) -> Boolean,
    exchange: ((JSONObject, CloudCancellation) -> JSONObject)? = null) :
    PkceWebLogin(host, authorized, exchange, Spec("/guangya-auth", "GuangyaOAuth", Companion::clientId, Companion::authorizeUrl, Companion::callback, Companion::allowed)) {

    companion object {
        const val REDIRECT = "thru3d://oauth/guangyapan"
        private const val PICO_CLIENT = "av7rsoJS2g0dIaXH"
        private const val META_CLIENT = "av7r1lQqdEuV1Er3"
        /** The Meta store package has its own registered client; every other package shares one. */
        fun clientId(packageName: String) = if (packageName.startsWith("com.thru3d.quest")) META_CLIENT else PICO_CLIENT
        fun authorizeUrl(client: String, challenge: String, state: String): String {
            val q = PkceWebLogin::query
            return "https://www.guangyapan.com/oauth/?client_id=${q(client)}&response_type=code&scope=${q("user offline")}" +
                "&code_challenge=$challenge&code_challenge_method=S256&redirect_uri=${q(REDIRECT)}&state=$state"
        }
        fun callback(value: String) = value.startsWith("$REDIRECT?") || value == REDIRECT
        fun parameters(value: String) = PkceWebLogin.parameters(value)
        /** The page and its sign-in calls stay on GuangYaPan; verification widgets may frame other https hosts. */
        fun allowed(value: String, mainFrame: Boolean): Boolean {
            if (!mainFrame && value == "about:blank") return true
            val uri = runCatching { URI(value) }.getOrNull() ?: return false
            if (uri.scheme != "https" || uri.rawUserInfo != null || uri.port !in setOf(-1, 443)) return false
            return !mainFrame || CloudDrive.within(uri.host, "guangyapan.com")
        }
        fun addition(value: JSONObject): JSONObject {
            val client = value.optString("client_id")
            require((client == PICO_CLIENT || client == META_CLIENT) && value.optString("refresh_token").length in 1..16384)
            return JSONObject().put("root_folder_id", "").put("client_id", client).put("refresh_token", value.getString("refresh_token"))
        }
    }
}
