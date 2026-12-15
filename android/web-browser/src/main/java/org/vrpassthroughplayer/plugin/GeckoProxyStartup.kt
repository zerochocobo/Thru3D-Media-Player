package org.vrpassthroughplayer.plugin

import android.os.Handler
import android.os.Looper
import org.mozilla.geckoview.GeckoPreferenceController
import org.mozilla.geckoview.GeckoPreferenceController.SetGeckoPreference
import java.util.concurrent.CompletableFuture

/** The single Gecko runtime serves both tabs and login windows. No user URL may
 * load until the process's proxy settings are effective. All calls are on the UI thread. */
internal class GeckoProxyStartup(policy: ProxyPolicy) {
    // Default-branch preferences last only for this runtime. In default mode leave Gecko alone.
    internal val settings: Map<String, Any> = if (!policy.enabled) emptyMap() else linkedMapOf(
        "network.proxy.http" to policy.host,
        "network.proxy.http_port" to policy.port,
        "network.proxy.ssl" to policy.host,
        "network.proxy.ssl_port" to policy.port,
        "network.proxy.no_proxies_on" to policy.geckoBypass,
        "network.proxy.type" to 1,
    )
    private val result = CompletableFuture<Boolean>().apply { if (settings.isEmpty()) complete(true) }
    val ready get() = result.getNow(false)
    val failed get() = result.isDone && !ready
    fun whenReady(callback: (Boolean) -> Unit) { result.thenAccept(callback) }

    /** A pre-existing user pref may shadow a successful write to the default branch. */
    internal fun verify(values: Map<String, Any?>?) { result.complete(values == settings) }

    fun start() {
        if (settings.isEmpty()) return
        val ui = Handler(Looper.getMainLooper())
        val timeout = Runnable { verify(null) }
        ui.postDelayed(timeout, 15_000)
        whenReady { ok ->
            ui.removeCallbacks(timeout)
            if (!ok) WebBrowserTrail.mark("web.proxy", "setup_failed", force = true)
        }
        applyWithRetry(::writeAndRead) { ui.postDelayed(it, 500) }
    }

    /** Retry one failed write or read, under the original startup deadline.
     * No retry, including a late callback, may reopen a page after the timeout. */
    internal fun applyWithRetry(apply: ((Map<String, Any?>?) -> Unit) -> Unit, schedule: (Runnable) -> Unit) {
        apply { values ->
            if (result.isDone) return@apply
            if (values == settings) verify(values)
            else schedule(Runnable { if (!result.isDone) apply(::verify) })
        }
    }

    private fun writeAndRead(done: (Map<String, Any?>?) -> Unit) {
        try {
            val branch = GeckoPreferenceController.PREF_BRANCH_DEFAULT
            val prefs = settings.map { (name, value) ->
                when (value) {
                    is Int -> SetGeckoPreference.setIntPref(name, value, branch)
                    else -> SetGeckoPreference.setStringPref(name, value as String, branch)
                }
            }
            GeckoPreferenceController.setGeckoPrefs(prefs).accept({ written ->
                if (settings.keys.any { written?.get(it) != true }) done(null)
                else readBack(done)
            }, { done(null) })
        } catch (_: Exception) { done(null) }
    }

    private fun readBack(done: (Map<String, Any?>?) -> Unit) {
        if (result.isDone) return
        try {
            GeckoPreferenceController.getGeckoPrefs(settings.keys.toList()).accept({ effective ->
                done(effective?.associate { it.pref to it.value })
            }, { done(null) })
        } catch (_: Exception) { done(null) }
    }
}
