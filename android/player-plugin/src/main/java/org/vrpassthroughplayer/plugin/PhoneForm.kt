package org.vrpassthroughplayer.plugin

import org.json.JSONArray
import org.json.JSONObject
import java.io.BufferedInputStream
import java.net.Inet4Address
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.NetworkInterface
import java.net.ServerSocket
import java.net.Socket
import java.net.URLDecoder
import java.security.SecureRandom
import kotlin.concurrent.thread

/**
 * A form the viewer fills in on a phone or computer instead of typing in the headset:
 * http://<Wi-Fi address>:<port>/<code>, open for twenty minutes or until one submission.
 * Write-only: the page never shows a value already stored in the headset, and what is
 * submitted is handed to the caller once and then forgotten here. Nothing is logged.
 */
internal class PhoneForm(private val clock: () -> Long = System::currentTimeMillis) {
    class Field(val id: String, val label: String, val type: String, val value: String, val hint: String,
                val max: Int, val options: List<Pair<String, String>>)
    class Reply(val status: Int, val body: String)

    private var code = ""
    private var title = ""
    private var note = ""
    private var submit = ""
    private var done = ""
    private var steps = emptyList<Pair<String, String>>()
    private var fields = emptyList<Field>()
    private var until = 0L
    private var misses = 0
    private var values: JSONObject? = null
    private var server: ServerSocket? = null
    /** waiting, received (values not collected yet), stopped. */
    @get:Synchronized var state = "stopped"
        private set

    /** Accepts the form definition; returns the code that opens it. */
    @Synchronized fun open(spec: JSONObject, random: SecureRandom = SecureRandom()): String {
        val rows = spec.getJSONArray("fields")
        require(rows.length() in 1..12)
        fields = (0 until rows.length()).map { index ->
            val row = rows.getJSONObject(index)
            val id = row.getString("id")
            val type = row.optString("type", "text")
            require(Regex("[a-z_]{1,24}").matches(id) && type in TYPES)
            val options = row.optJSONArray("options") ?: JSONArray()
            Field(id, row.optString("label").take(80), type, if (type == "password") "" else row.optString("value").take(MAX_VALUE),
                row.optString("hint").take(200), row.optInt("max", 400).coerceIn(1, MAX_VALUE),
                (0 until options.length().coerceAtMost(24)).map { options.getJSONObject(it).let { o -> o.getString("value").take(80) to o.optString("label").take(80) } })
        }
        require(fields.map { it.id }.toSet().size == fields.size)
        title = spec.optString("title").take(80); note = spec.optString("note").take(300)
        val told = spec.optJSONArray("steps") ?: JSONArray()
        steps = (0 until told.length().coerceAtMost(8)).map { told.getJSONObject(it).let { step -> step.optString("text").take(300) to step.optString("copy").take(400) } }
        submit = spec.optString("submit", "Save").take(40); done = spec.optString("done", "Saved").take(200)
        code = (1..4).map { ALPHABET[random.nextInt(ALPHABET.length)] }.joinToString("")
        until = clock() + OPEN_MS; misses = 0; values = null; state = "waiting"
        return code
    }

    /** The submitted values, once. */
    @Synchronized fun collect(): JSONObject? = values.also { values = null; if (it != null) state = "stopped" }

    @Synchronized fun expired(): Boolean = state == "waiting" && clock() > until

    @Synchronized fun handle(method: String, target: String, body: String, remote: InetAddress?): Reply {
        if (state != "waiting" || clock() > until) return Reply(410, page(title, "<p>${escape(CLOSED)}</p>"))
        if (remote == null || !(remote.isSiteLocalAddress || remote.isLoopbackAddress || remote.isLinkLocalAddress)) return Reply(403, "")
        val path = target.substringBefore('?').trimEnd('/')
        if (path == "/favicon.ico") return Reply(404, "")
        if (!path.equals("/$code", ignoreCase = true)) {
            // A guessed address: a few misses close the form until it is opened again in the headset.
            if (++misses >= MAX_MISSES) { state = "stopped"; values = null }
            return Reply(404, "")
        }
        if (method == "GET" || method == "HEAD") return Reply(200, page(title, form()))
        if (method != "POST") return Reply(405, "")
        val sent = decode(body)
        val result = JSONObject()
        for (field in fields) {
            val raw = sent[field.id] ?: continue
            val value = raw.replace("\r\n", "\n").filter { it == '\n' && field.type == "textarea" || it.code >= 32 }.trim().take(field.max)
            if (field.type == "select" && field.options.none { it.first == value }) continue
            // An empty password keeps the one already stored.
            if (field.type == "password" && value.isEmpty()) continue
            result.put(field.id, value)
        }
        values = result; state = "received"
        return Reply(200, page(title, "<p class=ok>${escape(done)}</p>"))
    }

    private fun form(): String {
        val out = StringBuilder()
        if (note.isNotEmpty()) out.append("<p class=note>").append(escape(note)).append("</p>")
        if (steps.isNotEmpty()) {
            out.append("<ol>")
            for ((text, copy) in steps) {
                out.append("<li>").append(escape(text))
                if (copy.startsWith("https://")) out.append("<br><a target=_blank rel=noreferrer href=\"").append(escape(copy)).append("\">").append(escape(copy)).append("</a>")
                else if (copy.isNotEmpty()) out.append("<code>").append(escape(copy)).append("</code>")
                out.append("</li>")
            }
            out.append("</ol>")
        }
        out.append("<form method=post autocomplete=off>")
        for (field in fields) {
            out.append("<label>").append(escape(field.label))
            when (field.type) {
                "select" -> {
                    out.append("<select name=").append(field.id).append('>')
                    for ((value, label) in field.options) out.append("<option value=\"").append(escape(value)).append('"')
                        .append(if (value == field.value) " selected" else "").append('>').append(escape(label.ifEmpty { value })).append("</option>")
                    out.append("</select>")
                }
                "textarea" -> out.append("<textarea name=").append(field.id).append(" rows=5 maxlength=").append(field.max)
                    .append(" placeholder=\"").append(escape(field.hint)).append("\">").append(escape(field.value)).append("</textarea>")
                else -> out.append("<input name=").append(field.id).append(" type=").append(if (field.type == "password") "password" else "text")
                    .append(" maxlength=").append(field.max).append(" autocapitalize=off autocorrect=off spellcheck=false placeholder=\"")
                    .append(escape(field.hint)).append("\" value=\"").append(escape(field.value)).append("\">")
            }
            out.append("</label>")
        }
        return out.append("<button>").append(escape(submit)).append("</button></form>").toString()
    }

    /** Starts listening on the Wi-Fi address; returns {"url": ...} or {"error": ...}. */
    fun start(spec: JSONObject): JSONObject {
        stop()
        val address = runCatching { wifiAddress() }.getOrNull() ?: return JSONObject().put("error", "wifi")
        val key = runCatching { open(spec) }.getOrElse { return JSONObject().put("error", "invalid") }
        val socket = PORTS.firstNotNullOfOrNull { port ->
            runCatching { ServerSocket().apply { reuseAddress = true; bind(InetSocketAddress(address, port), 8) } }.getOrNull()
        } ?: run { stop(); return JSONObject().put("error", "port") }
        synchronized(this) { server = socket }
        thread(name = "PhoneForm", isDaemon = true) {
            while (!socket.isClosed) {
                val client = runCatching { socket.accept() }.getOrNull() ?: break
                if (synchronized(this) { state } != "waiting" || expired()) { runCatching { client.close() }; break }
                thread(isDaemon = true) { runCatching { serve(client) } }
            }
            runCatching { socket.close() }
        }
        return JSONObject().put("url", "http://${address.hostAddress}:${socket.localPort}/$key")
            .put("address", "${address.hostAddress}:${socket.localPort}/$key").put("minutes", OPEN_MS / 60000)
    }

    private fun serve(client: Socket) = client.use {
        it.soTimeout = 10_000
        val input = BufferedInputStream(it.getInputStream())
        val head = StringBuilder()
        while (head.length < 8192 && !head.endsWith("\r\n\r\n")) { val b = input.read(); if (b < 0) break; head.append(b.toChar()) }
        val lines = head.toString().split("\r\n")
        val request = lines.firstOrNull()?.split(' ') ?: return@use
        if (request.size < 2) return@use
        val length = lines.firstOrNull { l -> l.startsWith("content-length:", true) }?.substringAfter(':')?.trim()?.toIntOrNull() ?: 0
        val body = if (request[0] == "POST" && length in 1..MAX_BODY) {
            val bytes = ByteArray(length); var read = 0
            while (read < length) { val n = input.read(bytes, read, length - read); if (n < 0) break; read += n }
            String(bytes, 0, read, Charsets.UTF_8)
        } else ""
        val reply = handle(request[0], request[1], body, it.inetAddress)
        val bytes = reply.body.toByteArray(Charsets.UTF_8)
        val out = it.getOutputStream()
        out.write(("HTTP/1.1 ${reply.status} ${if (reply.status == 200) "OK" else "Error"}\r\nContent-Type: text/html; charset=utf-8\r\n" +
            "Content-Length: ${bytes.size}\r\nCache-Control: no-store\r\nReferrer-Policy: no-referrer\r\nX-Content-Type-Options: nosniff\r\n" +
            "Content-Security-Policy: default-src 'none'; style-src 'unsafe-inline'; form-action 'self'\r\nConnection: close\r\n\r\n").toByteArray())
        if (request[0] != "HEAD") out.write(bytes)
        out.flush()
        if (synchronized(this) { state } != "waiting") closeServer()
    }

    private fun closeServer() { synchronized(this) { server.also { server = null } }?.let { runCatching { it.close() } } }

    fun stop() {
        synchronized(this) { state = "stopped"; values = null; fields = emptyList(); code = "" }
        closeServer()
    }

    /** {"state": waiting|received|stopped, "values": {...}} — values appear once. */
    fun poll(): JSONObject {
        if (expired()) stop()
        val result = JSONObject()
        collect()?.let { result.put("values", it); closeServer(); return result.put("state", "received") }
        return result.put("state", synchronized(this) { state })
    }

    companion object {
        private val TYPES = setOf("text", "password", "textarea", "select")
        private const val ALPHABET = "abcdefghjkmnpqrstuvwxyz23456789"
        private const val OPEN_MS = 20 * 60 * 1000L
        private const val MAX_MISSES = 5
        private const val MAX_VALUE = 2000
        private const val MAX_BODY = 32 * 1024
        private const val CLOSED = "This page has closed. Open it again from the headset."
        private val PORTS = 8791..8796

        private fun wifiAddress(): InetAddress = NetworkInterface.getNetworkInterfaces().toList()
            .filter { it.isUp && !it.isLoopback }
            .sortedBy { if (it.name.startsWith("wlan")) 0 else 1 }
            .flatMap { it.inetAddresses.toList() }
            .first { it is Inet4Address && it.isSiteLocalAddress }

        internal fun decode(body: String): Map<String, String> = body.split('&').mapNotNull { pair ->
            val name = pair.substringBefore('=')
            if (name.isEmpty() || '=' !in pair) null
            else runCatching { URLDecoder.decode(name, "UTF-8") to URLDecoder.decode(pair.substringAfter('='), "UTF-8") }.getOrNull()
        }.toMap()

        internal fun escape(text: String): String = buildString(text.length + 16) {
            for (c in text) when (c) {
                '&' -> append("&amp;"); '<' -> append("&lt;"); '>' -> append("&gt;"); '"' -> append("&quot;"); '\'' -> append("&#39;")
                else -> append(c)
            }
        }

        private fun page(title: String, content: String) = "<!doctype html><html><head><meta charset=utf-8>" +
            "<meta name=viewport content=\"width=device-width,initial-scale=1\"><title>${escape(title)}</title><style>" +
            "body{font:16px system-ui,sans-serif;margin:0;padding:20px;background:#14161a;color:#e8eaed}" +
            "main{max-width:520px;margin:auto}h1{font-size:20px}label{display:block;margin:16px 0 0;color:#aab0b8;font-size:14px}" +
            "input,select,textarea{display:block;width:100%;box-sizing:border-box;margin-top:6px;padding:11px;font:inherit;color:#e8eaed;" +
            "background:#22262c;border:1px solid #3a4049;border-radius:8px}button{margin-top:24px;width:100%;padding:13px;font:inherit;" +
            "font-weight:600;color:#10131a;background:#7fd0ff;border:0;border-radius:8px}.note{color:#aab0b8;font-size:14px}.ok{font-size:18px}" +
            "ol{margin:0;padding-left:22px}li{margin:12px 0}a{color:#7fd0ff;overflow-wrap:anywhere}" +
            "code{display:block;margin-top:6px;padding:10px;background:#22262c;border-radius:8px;font-size:14px;overflow-wrap:anywhere;user-select:all}" +
            "</style></head><body><main><h1>${escape(title)}</h1>$content</main></body></html>"
    }
}
