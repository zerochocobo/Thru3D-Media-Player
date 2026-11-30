package org.vrpassthroughplayer.plugin

import android.app.Activity
import org.json.JSONObject
import java.net.URI
import java.net.URLDecoder

internal class ThunderWebLogin(host: () -> Activity?, private val challenge: JSONObject,
    private val verified: (JSONObject) -> Boolean) : AccountWebLogin {
    private var closed = false
    private var completed = false
    private val review = challenge.optJSONObject("review")?.let { data ->
        require(ThunderAuth.allowed(data.getString("reviewurl")))
        GeckoLoginVerification(data, { answer -> finish(answer) }) { event, url -> ThunderLoginTrace.record(event, url) }
    }
    private val kind = challenge.getString("kind")
    private val gecko = GeckoLoginSession(host, verification = review,
        trace = { event, url -> ThunderLoginTrace.record(event, url) }) { url, main -> route(url, main) }
    init {
        require(ThunderAuth.allowed(challenge.getString("url")))
        ThunderLoginTrace.record("challenge kind=$kind review=${review != null}", challenge.getString("url"))
    }
    private fun route(url: String, main: Boolean): String? {
        val answer = if (closed || !main || kind != "captcha") null else callback(url)
        val next = when {
            closed -> null
            answer != null -> { finish(answer); null }
            ThunderAuth.allowed(url) -> url
            else -> null
        }
        val outcome = when { closed -> "closed"; answer != null -> "callback"; next != null -> "allow"; else -> "deny" }
        ThunderLoginTrace.record("nav main=$main $outcome${callbackShape(url)}", url)
        return next
    }
    /** Why an address that looks like the app callback was not taken as one. */
    private fun callbackShape(raw: String): String = runCatching {
        if (!raw.startsWith("xlaccsdk01:", ignoreCase = true)) return ""
        val uri = URI(raw)
        val values = uri.rawQuery.orEmpty().split('&').map { it.split('=', limit = 2) }.filter { it.size == 2 }.associate { it[0] to it[1] }
        " cb_host=${uri.host == "xunlei.com"} cb_path=${uri.path == "/callback"} state=${when (values["state"]) { null -> "none"; "harbor" -> "ok"; else -> "other" }}" +
            " token=${values.containsKey("captcha_token")} frag_token=${uri.rawFragment.orEmpty().contains("captcha_token")}"
    }.getOrDefault(" cb_unparsable")
    private fun finish(answer: JSONObject) {
        val accepted = !closed && !completed && verified(answer)
        ThunderLoginTrace.record("answer accepted=$accepted closed=$closed completed=$completed fields=${answer.keys().asSequence().joinToString(",")}")
        if (accepted) { completed = true; gecko.pause(true) }
    }
    private fun callback(raw: String): JSONObject? = runCatching {
        val uri = URI(raw)
        if (uri.scheme != "xlaccsdk01" || uri.host != "xunlei.com" || uri.path != "/callback") return null
        val values = uri.rawQuery.orEmpty().split('&').map { it.split('=', limit = 2) }.filter { it.size == 2 }
            .associate { URLDecoder.decode(it[0], "UTF-8") to URLDecoder.decode(it[1], "UTF-8") }
        if (values["state"] != "harbor") return null
        val token = values["captcha_token"] ?: return null
        require(token.length in 1..8192)
        JSONObject().put("captcha_token", token)
    }.getOrNull()
    override fun open() { gecko.open(challenge.getString("url")) }
    override fun snapshot(): JSONObject = gecko.snapshot()
    override fun frame(): ByteArray = ByteArray(0)
    override fun action(action: String, x: Float, y: Float, text: String) { if (!closed && !completed) gecko.action(action, x, y, text) }
    override fun pause(value: Boolean) { gecko.pause(value) }
    override fun close() { closed = true; gecko.close() }
}
