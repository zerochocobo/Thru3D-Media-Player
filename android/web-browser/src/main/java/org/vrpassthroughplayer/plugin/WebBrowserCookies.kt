package org.vrpassthroughplayer.plugin

import android.os.Handler
import android.os.Looper
import org.json.JSONArray
import org.json.JSONObject
import org.mozilla.geckoview.WebExtension
import java.util.UUID
import java.util.concurrent.CompletableFuture
import java.util.concurrent.TimeUnit

/** Credentials travel only between the privileged extension and a waiting extractor worker. */
internal class WebBrowserCookies {
    private val ui = Handler(Looper.getMainLooper())
    private var port: WebExtension.Port? = null
    private class Waiting(val future: CompletableFuture<JSONArray>, val field: String, val count: Int, val chars: Int)
    private val waiting = mutableMapOf<String, Waiting>()
    @Volatile private var ready = CompletableFuture<Unit>()
    fun isReady(): Boolean = ready.isDone && !ready.isCompletedExceptionally

    fun bind(extension: WebExtension) {
        extension.setMessageDelegate(object : WebExtension.MessageDelegate {
            override fun onConnect(connection: WebExtension.Port) {
                val sender = connection.sender
                if (sender.webExtension.id != "web-video@thru3d.local" || sender.session != null ||
                    sender.environmentType != WebExtension.MessageSender.ENV_TYPE_EXTENSION) {
                    connection.disconnect(); return
                }
                port?.disconnect()
                port = connection
                ready.complete(Unit)
                connection.setDelegate(object : WebExtension.PortDelegate {
                    override fun onPortMessage(message: Any, port: WebExtension.Port) {
                        if (port !== this@WebBrowserCookies.port) return
                        val data = message as? JSONObject ?: return
                        val asked = waiting.remove(data.optString("request")) ?: return
                        val items = data.optJSONArray(asked.field)
                        if (!data.optBoolean("ok") || items == null || items.length() > asked.count ||
                            items.toString().length > asked.chars) asked.future.completeExceptionally(IllegalStateException("Browser session unavailable"))
                        else asked.future.complete(items)
                    }
                    override fun onDisconnect(port: WebExtension.Port) {
                        if (port !== this@WebBrowserCookies.port) return
                        this@WebBrowserCookies.port = null
                        ready = CompletableFuture()
                        failPending()
                    }
                })
            }
        }, "thru3d_cookies")
    }

    /** Worker-only, bounded, never writes a Cookie file or publishes credentials in browser state.
     * [incognito] reads the private windows' cookies, and only those. */
    fun snapshot(url: String, incognito: Boolean = false): JSONArray {
        check(Looper.myLooper() != Looper.getMainLooper())
        val domains = WebVideoSessionScope.domains(url)
        if (domains.isEmpty()) return JSONArray()
        // A cold URL-only handoff must wait for the persisted Gecko profile to open,
        // rather than silently extracting anonymously before the extension connects.
        ready.get(10, TimeUnit.SECONDS)
        val request = UUID.randomUUID().toString()
        val result = CompletableFuture<JSONArray>()
        ui.post {
            if (result.isDone) return@post
            val current = port
            if (current == null) result.completeExceptionally(IllegalStateException("Browser session unavailable"))
            else {
                waiting[request] = Waiting(result, "cookies", 256, 256 * 1024)
                try { current.postMessage(JSONObject().put("request", request).put("domains", JSONArray(domains)).put("private", incognito)) }
                catch (_: Exception) { waiting.remove(request); result.completeExceptionally(IllegalStateException("Browser session unavailable")) }
            }
        }
        try { return result.get(5, TimeUnit.SECONDS) }
        finally { result.cancel(false); ui.post { waiting.remove(request) } }
    }

    /** UI thread: the sites that keep cookies, merged with the [stored] files ({host, bytes}): names and
     * counts only. [done] gets null when the extension cannot answer. */
    fun sites(stored: JSONArray, done: (JSONArray?) -> Unit) {
        check(Looper.myLooper() == Looper.getMainLooper())
        val current = port ?: return done(null)
        val request = UUID.randomUUID().toString()
        val result = CompletableFuture<JSONArray>()
        result.whenComplete { sites, _ -> done(sites) } // Only ever completed on this thread.
        waiting[request] = Waiting(result, "sites", 5000, 1024 * 1024)
        try { current.postMessage(JSONObject().put("request", request).put("stored", stored)) }
        catch (_: Exception) { waiting.remove(request)?.future?.complete(null); return }
        ui.postDelayed({ waiting.remove(request)?.future?.complete(null) }, 10_000)
    }

    private fun failPending() {
        waiting.values.map { it.future }.forEach { it.completeExceptionally(IllegalStateException("Browser session unavailable")) }
        waiting.clear()
    }
    fun close() {
        ready.completeExceptionally(IllegalStateException("Browser session closed"))
        failPending(); port?.disconnect(); port = null
    }
}
