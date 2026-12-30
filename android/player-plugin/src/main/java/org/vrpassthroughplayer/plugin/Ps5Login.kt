package org.vrpassthroughplayer.plugin

import android.net.Uri
import android.util.Base64
import org.json.JSONObject
import java.net.URL
import java.util.UUID
import javax.net.ssl.HttpsURLConnection

/** Local account lookup following chiaki-ng scripts/psn-account-id.py.
 * Only the eight-byte Remote Play identifier leaves the Android session. */
internal class Ps5Login(private val submit: (String) -> Boolean) {
    private val state = UUID.randomUUID().toString()
    private val endpoint = "https://auth.api.sonyentertainmentnetwork.com/2.0/oauth"
    private val redirect = "https://remoteplay.dl.playstation.net/remoteplay/redirect"
    val start = "$endpoint/authorize?service_entity=urn:service-entity:psn&response_type=code" +
        "&client_id=${ChiakiClient.CLIENT_ID}&redirect_uri=$redirect&scope=psn:clientapp" +
        "&ui=pr&service_logo=ps&layout_type=popup&smcid=remoteplay&prompt=always&PlatformPrivacyWs1=minimal&state=$state"

    fun intercept(url: String, main: Boolean): Boolean {
        val uri = Uri.parse(url)
        if (uri.scheme != "https" || uri.userInfo != null || uri.port !in listOf(-1, 443)) return true
        val host = uri.host ?: return true
        if (host == "remoteplay.dl.playstation.net") {
            if (main && uri.encodedPath == "/remoteplay/redirect") {
                val code = uri.getQueryParameter("code").orEmpty()
                submit(if (uri.getQueryParameters("state") == listOf(state) &&
                    uri.getQueryParameters("code").size == 1 && code.length in 1..2048) code else "")
            }
            return true
        }
        return main && listOf("sonyentertainmentnetwork.com", "playstation.com", "sony.com", "playstation.net")
            .none { host == it || host.endsWith(".$it") }
    }

    class RequestError(val stage: String) : Exception()
    fun account(code: String): String {
        if (code.isEmpty()) throw RequestError("PSN-CALLBACK")
        val body = "grant_type=authorization_code&code=${Uri.encode(code)}&redirect_uri=${Uri.encode(redirect)}"
        val token = request("$endpoint/token", body).getString("access_token")
        require(token.isNotBlank() && token != "." && token != "..")
        val number = request("$endpoint/token/${Uri.encode(token)}").getString("user_id").toULong()
        return Base64.encodeToString(ByteArray(8) { (number shr (8 * it)).toByte() }, Base64.NO_WRAP)
    }

    private fun request(url: String, body: String? = null): JSONObject {
        val connection = URL(url).openConnection() as HttpsURLConnection
        try {
            connection.instanceFollowRedirects = false
            connection.useCaches = false
            connection.connectTimeout = 10000
            connection.readTimeout = 15000
            val client = "${ChiakiClient.CLIENT_ID}:${ChiakiClient.CLIENT_SECRET}"
            connection.setRequestProperty("Authorization", "Basic " + Base64.encodeToString(client.toByteArray(), Base64.NO_WRAP))
            if (body != null) {
                connection.doOutput = true
                connection.setRequestProperty("Content-Type", "application/x-www-form-urlencoded")
                connection.outputStream.use { it.write(body.toByteArray()) }
            }
            val response = connection.responseCode
            if (response != 200) throw RequestError((if (body == null) "ID-" else "PSN-") + response)
            return connection.inputStream.bufferedReader().use { JSONObject(it.readText()) }
        } finally {
            connection.disconnect()
        }
    }
}
