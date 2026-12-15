package org.vrpassthroughplayer.plugin

import org.json.JSONObject
import java.io.Closeable
import java.net.ConnectException
import java.net.InetSocketAddress
import java.net.Socket
import java.net.SocketTimeoutException
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit

/** Only started by "Test connection". A CONNECT reply checks the proxy with no site credentials or media.
 * No data is sent through the resulting tunnel. Close the socket as soon as the status is known. */
internal class NetworkProxyTestConnection : Closeable {
    private val worker = Executors.newSingleThreadExecutor { Thread(it, "ProxyTest") }
    private var serial = 0
    private var socket: Socket? = null
    private var deadline = 0L
    private var result: String? = null

    @Synchronized fun begin(json: String): Int {
        if (worker.isShutdown) return 0
        val id = ++serial
        cancel()
        result = null
        val target = try {
            val input = JSONObject(json)
            ProxyPolicy.create(input.optString("host"), input.optString("port").toIntOrNull() ?: 0)
        } catch (e: Exception) {
            result = e.message?.takeIf { it == "host" || it == "port" } ?: "failed"
            return id
        }
        val current = Socket()
        socket = current
        deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(8)
        worker.submit {
            val outcome = current.use {
                try {
                    it.connect(InetSocketAddress(target.host, target.port), 4000)
                    it.soTimeout = 4000
                    it.getOutputStream().write("CONNECT example.com:443 HTTP/1.1\r\nHost: example.com:443\r\n\r\n".toByteArray(Charsets.US_ASCII))
                    val input = it.getInputStream().buffered()
                    val line = StringBuilder()
                    while (line.length < 512) {
                        val b = input.read()
                        if (b == -1 || b == 10) break
                        line.append(b.toChar())
                    }
                    when (Regex("""HTTP/1\.[01] (\d{3})(?:[ \r].*)?""").matchEntire(line.toString().trimEnd())?.groupValues?.get(1)) {
                        "200" -> ""
                        "407" -> "auth"
                        else -> "failed"
                    }
                } catch (_: SocketTimeoutException) { "timeout" }
                catch (_: ConnectException) { "refused" }
                catch (_: Exception) { "failed" }
            }
            synchronized(this) {
                if (current === socket) { socket = null; result = outcome }
            }
        }
        return id
    }

    @Synchronized fun poll(id: Int): String {
        if (id != serial || id <= 0) return """{"state":"error","error":"failed"}"""
        if (result == null && System.nanoTime() > deadline) {
            cancel()
            result = "timeout"
        }
        val state = when (result) { null -> "pending"; "" -> "ok"; else -> "error" }
        return JSONObject().put("state", state).put("error", result.orEmpty()).toString()
    }

    private fun cancel() {
        runCatching { socket?.close() }
        socket = null
    }

    @Synchronized override fun close() {
        serial++
        cancel()
        worker.shutdownNow()
    }
}
