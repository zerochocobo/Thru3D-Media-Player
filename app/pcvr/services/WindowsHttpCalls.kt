package okhttp3

import org.vrpassthroughplayer.plugin.NetworkProxy
import java.io.ByteArrayOutputStream
import java.io.Closeable
import java.io.IOException
import java.io.InputStream
import java.net.HttpURLConnection
import java.net.URI
import java.net.URLEncoder
import java.util.Date
import java.util.concurrent.TimeUnit

/** The few HTTP types the shared subtitle client names, over the JDK client and the player's own proxy. */
internal class HttpUrl(private val text: String) {
    override fun toString() = text
    fun newBuilder() = Builder(text)
    class Builder(private var text: String) {
        fun addQueryParameter(name: String, value: String) = apply {
            text += (if ('?' in text) "&" else "?") + URLEncoder.encode(name, "UTF-8") + "=" +
                URLEncoder.encode(value, "UTF-8").replace("+", "%20")
        }
        fun build() = HttpUrl(text)
    }
    companion object { fun String.toHttpUrl() = HttpUrl(this) }
}

internal class MediaType(val value: String) {
    companion object { fun String.toMediaType() = MediaType(this) }
}

internal class RequestBody(val bytes: ByteArray, val type: MediaType?) {
    companion object { fun String.toRequestBody(type: MediaType? = null) = RequestBody(toByteArray(Charsets.UTF_8), type) }
}

internal class Request(val url: HttpUrl, val body: RequestBody?) {
    class Builder {
        private var url = HttpUrl("")
        private var body: RequestBody? = null
        fun url(value: String) = apply { url = HttpUrl(value) }
        fun url(value: HttpUrl) = apply { url = value }
        fun post(value: RequestBody) = apply { body = value }
        fun build() = Request(url, body)
    }
}

internal class Headers(private val connection: HttpURLConnection) {
    fun getDate(name: String): Date? = connection.getHeaderFieldDate(name, 0L).takeIf { it > 0 }?.let(::Date)
}

internal class Source(private val input: InputStream) {
    private val held = ByteArrayOutputStream()
    /** True once at least [count] bytes are held; false at the end of a shorter body. */
    fun request(count: Long): Boolean {
        val block = ByteArray(16384)
        while (held.size() < count) {
            val n = input.read(block, 0, minOf(block.size.toLong(), count - held.size()).toInt())
            if (n < 0) return false
            held.write(block, 0, n)
        }
        return true
    }
    fun readByteArray(): ByteArray {
        while (request(held.size() + 16384L)) { }
        return held.toByteArray()
    }
}

internal class ResponseBody(private val connection: HttpURLConnection) {
    fun contentLength() = connection.contentLengthLong
    fun source() = Source(connection.inputStream)
}

internal class Response(private val connection: HttpURLConnection) : Closeable {
    val code = connection.responseCode
    val headers = Headers(connection)
    val body: ResponseBody? = ResponseBody(connection)
    fun header(name: String): String? = connection.getHeaderField(name)
    override fun close() = connection.disconnect()
}

internal interface Call {
    fun execute(): Response
    fun cancel()
    fun interface Factory { fun newCall(request: Request): Call }
}

internal class OkHttpClient private constructor(private val timeout: Int) : Call.Factory {
    /** The headset client neither follows redirects nor retries. The caller of [Call.cancel] keeps the total time. */
    class Builder {
        private var timeout = 25000
        fun followRedirects(value: Boolean) = apply { require(!value) }
        fun followSslRedirects(value: Boolean) = apply { require(!value) }
        fun retryOnConnectionFailure(value: Boolean) = apply { require(!value) }
        fun callTimeout(value: Long, unit: TimeUnit) = apply { timeout = unit.toMillis(value).toInt() }
        fun build() = OkHttpClient(timeout)
    }

    override fun newCall(request: Request): Call = object : Call {
        @Volatile private var stopped = false
        @Volatile private var connection: HttpURLConnection? = null
        override fun cancel() {
            stopped = true
            connection?.disconnect()
        }
        override fun execute(): Response {
            val c = NetworkProxy.playback.openConnection(URI(request.url.toString()).toURL())
            connection = c
            c.connectTimeout = minOf(timeout, 10000)
            c.readTimeout = minOf(timeout, 20000)
            c.instanceFollowRedirects = false
            c.useCaches = false
            c.setRequestProperty("User-Agent", "Thru3D-PCVR")
            c.setRequestProperty("Accept-Encoding", "identity")
            try {
                request.body?.let { body ->
                    c.requestMethod = "POST"
                    c.doOutput = true
                    body.type?.let { c.setRequestProperty("Content-Type", it.value) }
                    c.setFixedLengthStreamingMode(body.bytes.size)
                    c.outputStream.use { it.write(body.bytes) }
                }
                if (stopped) throw IOException("Canceled")
                return Response(c)
            } catch (e: Exception) {
                c.disconnect()
                throw if (e is IOException) e else IOException(e)
            }
        }
    }
}
