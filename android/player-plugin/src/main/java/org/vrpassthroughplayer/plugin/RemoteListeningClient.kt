package org.vrpassthroughplayer.plugin

import android.content.Context
import okhttp3.Call
import okhttp3.Callback
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import okhttp3.Response
import org.json.JSONObject
import java.io.IOException
import java.net.ConnectException
import java.net.NoRouteToHostException
import java.net.Proxy
import java.net.SocketTimeoutException
import java.net.UnknownHostException
import java.util.UUID
import java.util.concurrent.TimeUnit

/** Sends audio to the viewer's computer and keeps which computer that is. Addresses, keys and text are never logged. */
internal object RemoteListeningClient {
    /** Address, model and key in one encrypted record, kept out of backups. */
    private object Secret : WrappedSecret("thru3d_listening_v1", "listening-service.bin", 2048)
    private const val LARGEST_ANSWER = 1L shl 20
    private val client by lazy {
        // Never through a proxy: this is a computer at home, and one address is asked, not whatever it points to.
        OkHttpClient.Builder().proxy(Proxy.NO_PROXY).followRedirects(false).followSslRedirects(false).retryOnConnectionFailure(true)
            .connectTimeout(2, TimeUnit.SECONDS).readTimeout(12, TimeUnit.SECONDS).callTimeout(12, TimeUnit.SECONDS).build()
    }
    private val patient by lazy { client.newBuilder().readTimeout(45, TimeUnit.SECONDS).callTimeout(50, TimeUnit.SECONDS).build() }
    private var loaded = false
    private var saved: RemoteListening.Service? = null
    private val conditions = HashMap<String, RemoteListening.Health>()

    @Synchronized fun service(context: Context): RemoteListening.Service? {
        if (!loaded) { saved = RemoteListening.Service.parse(Secret.load(context)); loaded = true }
        return saved
    }
    @Synchronized fun health(service: RemoteListening.Service) = conditions.getOrPut(service.id) { RemoteListening.Health() }
    /** An empty [text] forgets the computer. An empty key keeps the one saved for the same address. */
    @Synchronized fun save(context: Context, text: String): Boolean {
        if (text.isEmpty()) return Secret.save(context, "").also { if (it) { saved = null; loaded = true } }
        val next = complete(context, text) ?: return false
        if (!Secret.save(context, next.json().toString())) return false
        saved = next; loaded = true; conditions.remove(next.id)
        return true
    }
    private fun complete(context: Context, text: String): RemoteListening.Service? {
        val next = RemoteListening.Service.parse(text) ?: return null
        val before = service(context)
        return if (next.key.isEmpty() && before != null && before.base == next.base) next.copy(key = before.key) else next
    }
    /** For the form: everything but the key, of which only the last characters come back. */
    fun state(context: Context): JSONObject {
        val service = service(context) ?: return JSONObject().put("saved", false)
        return JSONObject().put("saved", true).put("id", service.id).put("base", service.base).put("model", service.model)
            .put("key", if (service.key.isEmpty()) "" else "••••" + if (service.key.length >= 12) service.key.takeLast(4) else "")
            .put("problem", health(service).problem)
    }

    fun ask(service: RemoteListening.Service, language: String, wav: ByteArray, done: (RemoteListening.Outcome) -> Unit): AutoCloseable =
        send(client, service, language, wav, done)

    private fun send(client: OkHttpClient, service: RemoteListening.Service, language: String, wav: ByteArray, done: (RemoteListening.Outcome) -> Unit): AutoCloseable {
        val boundary = "thru3d-" + UUID.randomUUID()
        val request = Request.Builder().url(service.url).header("User-Agent", "Thru3D").header("Accept", "application/json")
            .apply { if (service.key.isNotEmpty()) header("Authorization", "Bearer " + service.key) }
            .post(RemoteListening.body(boundary, wav, RemoteListening.fields(service, language)).toRequestBody("multipart/form-data; boundary=$boundary".toMediaType())).build()
        val began = System.nanoTime()
        val call = client.newCall(request)
        call.enqueue(object : Callback {
            override fun onFailure(call: Call, e: IOException) { if (!call.isCanceled() || e is java.io.InterruptedIOException) done(RemoteListening.Outcome.Failed(reason(e))) }
            override fun onResponse(call: Call, response: Response) {
                val outcome = try {
                    response.use {
                        val source = it.body?.source()
                        if (source != null && source.request(LARGEST_ANSWER)) RemoteListening.Outcome.Failed("wrong")
                        else RemoteListening.answer(it.code, source?.readUtf8().orEmpty(), it.header("Retry-After"), (System.nanoTime() - began) / 1_000_000)
                    }
                } catch (error: IOException) { RemoteListening.Outcome.Failed(reason(error)) }
                done(outcome)
            }
        })
        return AutoCloseable { call.cancel() }
    }
    internal fun reason(error: IOException) = when {
        error is ConnectException || error is NoRouteToHostException || error is UnknownHostException -> "offline"
        // OkHttp words a connection that never opened differently from an answer that never came.
        error is SocketTimeoutException && error.message.orEmpty().startsWith("failed to connect") -> "offline"
        error is java.io.InterruptedIOException -> "timeout"
        else -> "network"
    }

    private var testing: AutoCloseable? = null
    private var verdict = JSONObject()
    private var tests = 0
    /** Asks the computer in [text] to recognize [sample]; the result is read with [tested]. */
    @Synchronized fun test(context: Context, text: String, sample: ByteArray, language: String): Int {
        stopTest()
        val id = ++tests
        val service = complete(context, text)
        if (service == null) { verdict = JSONObject().put("id", id).put("result", "address"); return id }
        verdict = JSONObject().put("id", id).put("result", "")
        val seconds = (sample.size - 44) / 2.0 / RemoteListening.RATE
        testing = send(patient, service, language, sample) { outcome ->
            val answer = JSONObject().put("id", id).put("seconds", seconds)
            when (outcome) {
                is RemoteListening.Outcome.Heard -> answer.put("result", if (outcome.sentences.isEmpty()) "silent" else "heard").put("ms", outcome.millis)
                is RemoteListening.Outcome.Failed -> answer.put("result", outcome.reason)
            }
            synchronized(this) { if (tests == id) verdict = answer }
        }
        return id
    }
    @Synchronized fun tested(id: Int): JSONObject = if (verdict.optInt("id") == id) verdict else JSONObject()
    @Synchronized fun stopTest() { tests++; testing?.close(); testing = null }
}
