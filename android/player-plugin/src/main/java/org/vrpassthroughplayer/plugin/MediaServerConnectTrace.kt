package org.vrpassthroughplayer.plugin

import org.json.JSONArray
import org.json.JSONObject
import java.net.URI

/** One media-server sign-in attempt for exported diagnostics (Godot records it as `media_server_connect`).
 * Only fixed step names, statuses, exception class names and the address's shape are kept:
 * never the address, user name, password, token or a server's response body. */
internal class MediaServerConnectTrace(val serial: Int, private val provider: String,
    private val clock: () -> Long = { System.nanoTime() / 1_000_000 }) {
    private val started = clock()
    private var stepStarted = started
    @Volatile var step = "address"; private set
    private val shape = JSONObject()
    @Volatile private var result: JSONObject? = null
    var sameLogin = false
    /** The exception this attempt failed with, so the form can show its code beside the message. */
    @Volatile var failure: Throwable? = null; private set

    @Synchronized fun address(raw: String, normalized: MediaServerAddress?) {
        shape.put("input_scheme", inputScheme(raw))
        if (normalized != null) describe(URI(normalized.base), shape).put("fixups", JSONArray(normalized.fixups))
    }
    fun step(name: String) { step = name; stepStarted = clock() }

    fun succeeded() { result = finish("ok") }
    fun failed(error: Throwable, cancelled: Boolean) {
        val value = finish(if (cancelled) "cancelled" else "failed")
        when (error) {
            is MediaServerFailure -> {
                value.put("error", error.code)
                if (error.httpStatus > 0) value.put("http_status", error.httpStatus)
                if (error.transportError.isNotEmpty()) value.put("transport", error.transportError)
                if (error.redirect.isNotEmpty()) value.put("redirect", error.redirect)
                if (error.redirectHost.isNotEmpty()) value.put("redirect_host", error.redirectHost)
            }
            else -> value.put("error", "exception").put("exception", error.javaClass.simpleName)
        }
        failure = error; result = value
    }

    /** The snapshot's `connect`: running while it lasts, then its outcome once. */
    fun snapshot(): JSONObject = result?.let { JSONObject(it.toString()) } ?: base("running")
    /** A code the form shows beside the message, e.g. "SERVER-AUTH HTTP 401" or "SERVER-INFO TLS". */
    fun errorCode(error: Throwable): String = buildString {
        append("SERVER-").append(step.uppercase())
        val failure = error as? MediaServerFailure
        val category = transportCategory(failure?.transportError.orEmpty())
        if (category.isNotEmpty()) append(' ').append(category)
        if (failure?.redirect?.let { it != "" && it != "none" } == true || failure?.redirectHost?.isNotEmpty() == true) append(" REDIRECT")
        failure?.httpStatus?.takeIf { it in 100..599 }?.let { append(" HTTP ").append(it) }
    }

    private fun finish(outcome: String) = base(outcome).put("step_ms", clock() - stepStarted)
    @Synchronized private fun base(outcome: String) = JSONObject().put("serial", serial).put("provider", provider)
        .put("outcome", outcome).put("step", step).put("elapsed_ms", clock() - started)
        .put("same_login", sameLogin).put("address", JSONObject(shape.toString()))

    companion object {
        /** The address's shape: scheme, whether a port or path prefix was given, and the kind of host. */
        fun describe(uri: URI, into: JSONObject = JSONObject()): JSONObject = into
            .put("https", uri.scheme == "https").put("port_explicit", uri.port != -1)
            .put("port", if (uri.port != -1) uri.port else if (uri.scheme == "https") 443 else 80)
            .put("path_prefix", uri.rawPath.orEmpty().trim('/').isNotEmpty()).put("host", hostKind(uri.host))

        private val ipv4 = Regex("(\\d{1,3})\\.(\\d{1,3})\\.(\\d{1,3})\\.(\\d{1,3})")
        /** Never the host itself: a class, or a NAS vendor's own service domain. */
        fun hostKind(host: String?): String {
            val h = host.orEmpty().lowercase().trim('[', ']').trimEnd('.')
            if (h.isEmpty()) return ""
            ipv4.matchEntire(h)?.let { m ->
                val (a, b) = m.destructured.toList().take(2).map { it.toInt() }
                return when {
                    a == 127 -> "loopback"
                    a == 10 || (a == 172 && b in 16..31) || (a == 192 && b == 168) -> "ipv4_private"
                    a == 100 && b in 64..127 -> "ipv4_cgnat"
                    a == 169 && b == 254 -> "ipv4_link_local"
                    else -> "ipv4_public"
                }
            }
            if (h.contains(':')) return "ipv6"
            return when {
                // ZSpace (极空间) remote access: https://remote-access-<port>.zconnect.cn behind a ZSpace sign-in.
                h == "zconnect.cn" || h.endsWith(".zconnect.cn") -> "zspace_remote"
                h == "zspace.cn" || h.endsWith(".zspace.cn") -> "zspace_site"
                h == "localhost" -> "loopback"
                !h.contains('.') || h.endsWith(".local") || h.endsWith(".lan") || h.endsWith(".home") || h.endsWith(".internal") -> "local_name"
                else -> "domain"
            }
        }
        fun inputScheme(raw: String): String {
            val input = raw.trim()
            if (!input.contains("://")) return "none"
            return when (input.substringBefore("://").lowercase()) { "http" -> "http"; "https" -> "https"; else -> "other" }
        }
        fun transportCategory(name: String): String = when {
            name.isEmpty() -> ""
            name == "UnknownHostException" -> "DNS"
            name == "SocketTimeoutException" -> "TIMEOUT"
            name == "ConnectException" || name == "NoRouteToHostException" -> "REFUSED"
            name.startsWith("SSL") || name.contains("Certificate") -> "TLS"
            else -> "NETWORK"
        }
    }
}
