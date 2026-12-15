package org.vrpassthroughplayer.plugin

import android.content.Context
import android.util.AtomicFile
import org.json.JSONObject
import java.io.File

/** Only user-entered addresses, never credentials, request URLs or login state. */
internal class ProxySettings private constructor(
    private val browserMode: String, private val browserHost: String, private val browserPort: Int,
    private val playbackMode: String, private val playbackHost: String, private val playbackPort: Int,
    private val bypassLan: Boolean, private val bypassHosts: String
) {
    val browser = if (browserMode == "manual") ProxyPolicy.create(browserHost, browserPort, bypassLan, bypassHosts)
        else ProxyPolicy.DEFAULT
    val playback = when (playbackMode) {
        "browser" -> browser
        "manual" -> ProxyPolicy.create(playbackHost, playbackPort, bypassLan, bypassHosts)
        else -> ProxyPolicy.DEFAULT
    }

    fun json() = JSONObject()
        .put("browser_mode", browserMode).put("browser_host", browserHost).put("browser_port", browserPort)
        .put("playback_mode", playbackMode).put("playback_host", playbackHost).put("playback_port", playbackPort)
        .put("bypass_lan", bypassLan).put("bypass_hosts", bypassHosts)

    /** Only the allow-listed modes belong in a report. Never serialize the saved endpoint or exclusions. */
    fun diagnosticModes(): String = "browser=$browserMode playback=$playbackMode"

    fun changedFrom(other: ProxySettings): Boolean =
        browser.url != other.browser.url || playback.url != other.playback.url ||
            browser.enabled && browser.geckoBypass != other.browser.geckoBypass ||
            playback.enabled && playback.geckoBypass != other.playback.geckoBypass

    companion object {
        val DEFAULT = ProxySettings("default", "", 7890, "default", "", 7890, true, "")
        fun parse(text: String): ProxySettings {
            require(text.length <= 8192) { "invalid" }
            val json = JSONObject(text)
            val browser = json.getString("browser_mode")
            val playback = json.getString("playback_mode")
            require(browser in setOf("default", "manual") && playback in setOf("default", "browser", "manual")) { "invalid" }
            fun host(key: String, mode: String): String {
                val raw = json.optString(key, "").trim()
                if (raw.isEmpty() && mode != "manual") return ""
                return ProxyPolicy.normalizeHost(raw)
            }
            fun port(key: String): Int {
                val value = json.optString(key, "7890").toIntOrNull()
                require(value != null && value in 1..65535) { "port" }
                return value
            }
            val rules = json.optString("bypass_hosts", "").trim()
            ProxyPolicy.exclusions(rules)
            return ProxySettings(browser, host("browser_host", browser), port("browser_port"),
                playback, host("playback_host", playback), port("playback_port"),
                json.optBoolean("bypass_lan", true), rules)
        }
    }
}

/** Activities may be recreated while the Gecko runtime, leases and native player are still alive. */
object NetworkProxy {
    @Volatile private var active: ProxySettings? = null
    private var file: AtomicFile? = null
    private var saved = ProxySettings.DEFAULT
    val browser: ProxyPolicy get() = active?.browser ?: ProxyPolicy.DEFAULT
    val playback: ProxyPolicy get() = active?.playback ?: ProxyPolicy.DEFAULT

    @Synchronized fun initialize(context: Context) {
        if (active != null) return
        val store = AtomicFile(File(context.noBackupFilesDir, "network-proxy.json"))
        file = store
        saved = runCatching { ProxySettings.parse(store.readFully().toString(Charsets.UTF_8)) }
            .getOrDefault(ProxySettings.DEFAULT)
        active = saved
    }

    // This process may still be playing with the old routes until the next full restart.
    fun diagnosticModes(): String = (active ?: ProxySettings.DEFAULT).diagnosticModes()

    @Synchronized fun settings(): String = saved.json()
        .put("restart_required", saved.changedFrom(active ?: ProxySettings.DEFAULT)).put("error", "").toString()

    @Synchronized fun save(json: String): String {
        fun error(reason: String) = JSONObject().put("error", reason).toString()
        val next = try { ProxySettings.parse(json) } catch (e: Exception) {
            return error(e.message?.takeIf { it in setOf("host", "port", "bypass") } ?: "invalid")
        }
        val store = file ?: return error("save")
        val data = next.json().toString().toByteArray(Charsets.UTF_8)
        try {
            val out = store.startWrite()
            try {
                out.write(data)
                store.finishWrite(out)
            } catch (e: Exception) {
                store.failWrite(out)
                throw e
            }
            if (!store.readFully().contentEquals(data)) return error("save")
        } catch (_: Exception) { return error("save") }
        saved = next
        return settings()
    }
}
