package org.vrpassthroughplayer.plugin

import org.json.JSONObject
import org.mozilla.geckoview.GeckoRuntime
import org.mozilla.geckoview.GeckoSession
import org.mozilla.geckoview.WebExtension

/** The official Thunder review page expects this native bridge. Only the
 * explicitly bound login session receives the transient challenge. */
class GeckoLoginVerification(private val review: JSONObject, private val result: (JSONObject) -> Unit,
    /** Step names and page addresses only; the caller strips queries before recording. */
    private val trace: (String, String?) -> Unit = { _, _ -> }) {
    private var closed = false
    private var port: WebExtension.Port? = null
    fun attach(runtime: GeckoRuntime, session: GeckoSession, ready: (Boolean) -> Unit) {
        runtime.webExtensionController.ensureBuiltIn("resource://android/assets/thunder-login/", ID).accept({ extension ->
            if (closed) return@accept
            if (extension == null) { trace("extension_missing", null); ready(false); return@accept }
            session.webExtensionController.setMessageDelegate(extension, object : WebExtension.MessageDelegate {
                override fun onConnect(incoming: WebExtension.Port) {
                    if (closed || incoming.sender.session !== session || !incoming.sender.isTopLevel ||
                        incoming.sender.webExtension.id != ID || incoming.sender.url != PAGE) {
                        trace("bridge_rejected session=${incoming.sender.session === session} top=${incoming.sender.isTopLevel}", incoming.sender.url)
                        incoming.disconnect(); return
                    }
                    trace("bridge_connected", null)
                    port?.disconnect(); port = incoming
                    incoming.setDelegate(object : WebExtension.PortDelegate {
                        override fun onPortMessage(message: Any, active: WebExtension.Port) {
                            if (closed || active !== port) return
                            val data = message as? JSONObject ?: return
                            when (data.optString("type")) {
                                "ready" -> { trace("bridge_ready", null); active.postMessage(JSONObject().put("type", "review").put("review", review)) }
                                // Page-side step labels; anything outside a short label alphabet is dropped.
                                "trace" -> data.optString("event").takeIf { it.matches(EVENT) }?.let { trace("page $it", null) }
                                "verified" -> {
                                    val key = data.optString("credit_key")
                                    if (key.length !in 1..8192) { trace("verified_rejected length=${key.length}", null); return }
                                    trace("verified", null)
                                    closed = true
                                    result(JSONObject().put("credit_key", key))
                                    active.disconnect(); port = null
                                }
                            }
                        }
                        override fun onDisconnect(active: WebExtension.Port) { if (port === active) { port = null; trace("bridge_disconnected", null) } }
                    })
                }
            }, "thunder_login")
            trace("extension_ready", null)
            ready(true)
        }, { trace("extension_failed", null); ready(false) })
    }
    fun close() { closed = true; port?.disconnect(); port = null }
    companion object {
        private const val ID = "thunder-login@thru3d.local"
        private const val PAGE = "https://i.xunlei.com/xlcaptcha/android.html"
        private val EVENT = Regex("[A-Za-z0-9_.=:, -]{1,160}")
    }
}
