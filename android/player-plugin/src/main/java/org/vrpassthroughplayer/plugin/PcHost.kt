package org.vrpassthroughplayer.plugin

import android.util.Base64
import android.util.Xml
import android.view.Surface
import org.json.JSONArray
import org.json.JSONObject
import org.xmlpull.v1.XmlPullParser
import java.io.ByteArrayOutputStream
import java.io.IOException
import java.net.HttpURLConnection
import java.net.Proxy
import java.net.URL
import java.security.KeyFactory
import java.security.KeyStore
import java.security.SecureRandom
import java.security.cert.CertificateException
import java.security.cert.CertificateFactory
import java.security.cert.X509Certificate
import java.security.spec.PKCS8EncodedKeySpec
import java.util.UUID
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import javax.net.ssl.*

internal object PcNative {
    init { System.loadLibrary("quest_pc_stream") }
    external fun identity(): Array<String>?
    external fun pin(): String?
    external fun pair(host: PcHost, pin: String, cert: String, key: String, id: String): Int
    external fun launchFlags(): String
    external fun attach(surface: Surface?): Boolean
    external fun start(host: String, version: String, gfe: String, session: String, formats: Int,
                       key: ByteArray, kid: Int, width: Int, height: Int, bitrate: Int, hevc: Boolean): Int
    external fun stop()
    external fun interrupt()
    external fun stats(): IntArray
    external fun input(type: Int, x: Int, y: Int, text: ByteArray?)
    external fun gamepad(op: Int, flags: Int, lt: Int, rt: Int, x: Int, y: Int, rx: Int, ry: Int): Int
    external fun rumble(): Int
}

// Only fixed labels go into the diagnostic log. Never log a URL, PIN or certificate.
internal class PcProblem(val code: String, val reason: String = code) : Exception(code)

internal object PcPairing {
    private val uuid = Regex("[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}")

    fun checkStatus(status: Int, secure: Boolean, kind: String) {
        if (secure && status == 401) throw PcProblem("unpaired", "${kind}_401")
    }

    fun failure(e: Throwable): PcProblem = when (e) {
        is PcProblem -> e
        is SSLException -> PcProblem("tls", e.javaClass.simpleName)
        is IOException -> PcProblem("network", e.javaClass.simpleName)
        is UnsatisfiedLinkError -> PcProblem("unavailable")
        else -> PcProblem("protocol", e.javaClass.simpleName)
    }

    // Provider exceptions may contain the address, request or certificate. Only
    // emit a known category, even when the useful alert is several causes down.
    fun tlsDetail(error: SSLException): String {
        var next: Throwable? = error
        repeat(6) {
            val cause = next ?: return "other"
            val text = cause.message.orEmpty().lowercase().replace('_',' ')
            when {
                "alert internal error" in text || "alert number 80" in text || "fatal alert: internal error" in text -> return "internal_error"
                "certificate required" in text || "alert number 116" in text -> return "certificate_required"
                "unknown ca" in text -> return "unknown_ca"
                "bad certificate" in text -> return "bad_certificate"
                "protocol version" in text -> return "protocol_version"
                "connection reset" in text -> return "reset"
                cause is java.io.EOFException || "unexpected eof" in text || "connection closed" in text -> return "closed"
                cause is CertificateException -> return "certificate"
                "alert handshake failure" in text || "alert number 40" in text || "fatal alert: handshake failure" in text -> return "handshake_failure"
            }
            next = cause.cause
        }
        return "other"
    }

    fun uid(info: JSONObject): String {
        val id = info.optString("uniqueid").trim()
        if (id.isEmpty() || id.length > 128) throw PcProblem("protocol", "missing_uid")
        return id
    }

    // Called only over TLS pinned by the completed PIN challenge or the saved certificate.
    // The unauthenticated discovery response cannot establish or supersede this identity.
    fun verify(savedUid: String?, waitForHost: () -> Unit, readInfo: () -> JSONObject): JSONObject {
        fun read(): JSONObject {
            val info = readInfo()
            val id = uid(info)
            if (savedUid != null && savedUid != id && !(uuid.matches(id) && id.equals(savedUid, true))) {
                throw PcProblem("identity", "verified_uid_changed")
            }
            when (info.optString("PairStatus")) {
                "1" -> return info
                "0" -> throw PcProblem("unpaired", "pair_status_0")
                else -> throw PcProblem("protocol", "invalid_pair_status")
            }
        }
        try {
            return read()
        } catch (e: Exception) {
            // A host may still be publishing a new authorization. Retry only this
            // read, never the PIN exchange, application launch or a changed peer.
            if (savedUid != null || !(e is IOException || e is PcProblem && e.code == "unpaired")) throw e
            waitForHost()
            return read()
        }
    }
}

internal object PcEndpoint {
    fun valid(ip: String, port: Int): Boolean {
        if (port !in 1..65535 || ip.length !in 7..15) return false
        val parts = ip.split('.')
        if (parts.size != 4) return false
        val b = parts.map { s -> s.toIntOrNull()?.takeIf { it in 0..255 && it.toString() == s } ?: return false }
        return b[0] == 10 || b[0] == 192 && b[1] == 168 || b[0] == 172 && b[1] in 16..31
    }
}

// A PIN succeeded but the pinned authorization read did not finish. The
// error page's next Retry may resume this read, never launch or store a host.
internal class PcPendingVerification(private val ip: String, private val port: Int,
                                     private val identity: JSONObject) {
    fun forRetry(operation: String, address: String, httpPort: Int): JSONObject? =
        identity.takeIf { operation == "probe" && address == ip && httpPort == port }
}

// /cancel is host-wide. Only the verified app list or the live stream can supply
// its target. A delayed confirmation must not apply to a newer connection.
internal object PcQuit {
    fun target(result: JSONObject, epoch: Int, confirmed: Int): JSONObject? {
        if (confirmed != epoch || result.optInt("epoch", -1) != epoch) return null
        if (result.optString("state") !in listOf("playing", "apps")) return null
        val running = result.optInt("running")
        if (running <= 0) return null
        return JSONObject().put("ip", result.getString("ip")).put("port", result.getInt("port"))
            .put("app", running)
    }

    fun end(appId: Int, verify: () -> JSONObject, cancel: () -> JSONObject) {
        fun running() = verify().optString("currentgame").toIntOrNull()?.takeIf { it >= 0 }
            ?: throw PcProblem("protocol", "invalid_currentgame")
        if (appId <= 0) throw PcProblem("quit", "invalid_target")
        val current = running()
        if (current == 0) return
        if (current != appId) throw PcProblem("busy", "app_changed")
        // Some hosts acknowledge the request even if the application is still running.
        if (cancel().optString("cancel") != "1") throw PcProblem("quit", "cancel_refused")
        if (running() != 0) throw PcProblem("quit", "still_running")
    }
}

internal class PcHost(val ip: String, val port: Int, private val saved: JSONObject? = null,
                      private val trace: PcTrail.Attempt? = null, pending: JSONObject? = null) {
    init {
        if (!PcEndpoint.valid(ip, port)) throw PcProblem("address")
        check(saved == null || pending == null)
    }
    var securePort = 0
    var name = ""
    // Keep the same client ID for discovery, pairing and authenticated requests.
    val identity = saved ?: pending ?: JSONObject().put("id", UUID.randomUUID().toString().replace("-", "").take(16))
    var stage = "probe"
        private set
    private var pairFailure: PcProblem? = null
    private var probeUid = ""
    @Volatile private var peerCheck = "pending"
    private var server = ""
    private var newTlsFactory: (() -> SSLSocketFactory)? = null
    @Volatile private var current: HttpURLConnection? = null
    private val stop = CountDownLatch(1)
    private val cancelled get() = stop.count == 0L
    fun abortRequest() { stop.countDown(); current?.disconnect() }

    fun pendingVerification(problem: PcProblem): PcPendingVerification? {
        if (saved != null || cancelled || identity.has("uid") || !identity.has("peer")) return null
        if (stage != "serverinfo" && stage != "probe") return null
        if (problem.code != "tls" && problem.code != "network") return null
        return PcPendingVerification(ip, port, identity)
    }

    private fun cert(pem: String) = CertificateFactory.getInstance("X.509")
        .generateCertificate(pem.byteInputStream()) as X509Certificate

    private fun pinPeer(peer: String) {
        if (peer.isEmpty()) throw PcProblem("storage", "missing_peer")
        if (newTlsFactory != null && peer == server) return
        val expected = cert(peer)
        val key = identity.getString("key").lineSequence().filterNot { it.startsWith("-") }.joinToString("")
        val rsa = KeyFactory.getInstance("RSA").generatePrivate(PKCS8EncodedKeySpec(Base64.decode(key, Base64.DEFAULT)))
        val keys = KeyStore.getInstance("PKCS12").apply {
            load(null)
            setKeyEntry("client", rsa, charArrayOf(), arrayOf(cert(identity.getString("cert"))))
        }
        val km = KeyManagerFactory.getInstance(KeyManagerFactory.getDefaultAlgorithm()).apply { init(keys, charArrayOf()) }
        val trust = object : X509TrustManager {
            override fun getAcceptedIssuers() = arrayOf<X509Certificate>()
            override fun checkClientTrusted(chain: Array<X509Certificate>, auth: String) = throw CertificateException()
            override fun checkServerTrusted(chain: Array<X509Certificate>, auth: String) {
                if (chain.firstOrNull() != expected) {
                    peerCheck = "mismatch"
                    throw CertificateException("PC identity changed")
                }
                peerCheck = "matched"
            }
        }
        // Connection: close does not reset TLS session state. Use the same identity
        // and pinned peer but a new context for each request, including retries.
        val managers = km.keyManagers
        val random = SecureRandom()
        newTlsFactory = {
            SSLContext.getInstance("TLS").apply { init(managers, arrayOf(trust), random) }.socketFactory
        }
        server = peer
    }

    private fun request(path: String, query: String, secure: Boolean, timeout: Int,
                        type: String = "", post: ByteArray? = null): ByteArray {
        val step = if (path == "/unpair") "cleanup" else stage
        if (cancelled) {
            trace?.note("skip stage=$step reason=cancelled")
            throw PcProblem("cancelled")
        }
        val started = System.nanoTime()
        trace?.note("request stage=$step tls=$secure timeout_ms=$timeout")
        val target = URL(if (secure) "https" else "http", ip, if (secure) securePort else port, path + "?" + query)
        val conn = target.openConnection(Proxy.NO_PROXY) as HttpURLConnection
        current = conn
        try {
            if (cancelled) throw PcProblem("cancelled")
            conn.instanceFollowRedirects = false
            conn.useCaches = false
            conn.connectTimeout = 2500
            conn.readTimeout = timeout
            conn.setRequestProperty("Connection", "close")
            if (conn is HttpsURLConnection) {
                val expected = cert(server)
                peerCheck = "pending"
                conn.sslSocketFactory = newTlsFactory?.invoke() ?: throw PcProblem("tls")
                conn.hostnameVerifier = HostnameVerifier { address, session ->
                    val matches = session.peerCertificates.firstOrNull() == expected
                    peerCheck = if (matches) "matched" else "mismatch"
                    address == ip && matches
                }
            }
            if (post != null) {
                conn.doOutput = true
                conn.setRequestProperty("Content-Type", type)
                conn.outputStream.use { it.write(post) }
            }
            val status = conn.responseCode
            if (trace != null && conn is HttpsURLConnection) {
                val client = runCatching { !conn.localCertificates.isNullOrEmpty() }.getOrNull()
                trace.note("handshake stage=$step context=fresh peer=$peerCheck client_cert=$client")
            }
            PcPairing.checkStatus(status, secure, "http")
            if (status !in 200..299) throw PcProblem("protocol", "http_$status")
            val body = conn.inputStream.use { from ->
                val bytes = ByteArrayOutputStream()
                val chunk = ByteArray(8192)
                while (true) {
                    val n = from.read(chunk)
                    if (n < 0) break
                    if (cancelled || bytes.size() + n > 1024 * 1024) throw PcProblem("protocol")
                    bytes.write(chunk, 0, n)
                }
                bytes.toByteArray()
            }
            trace?.note("reply stage=$step http=$status bytes=${body.size} ms=${(System.nanoTime()-started)/1_000_000}")
            return body
        } catch (e: Exception) {
            val failure = when {
                e is IOException && cancelled -> PcProblem("cancelled")
                secure && e is IOException && peerCheck == "mismatch" -> PcProblem("identity", "certificate_changed")
                else -> e
            }
            if (trace != null && e is SSLException) {
                trace.note("handshake_failed stage=$step context=fresh peer=$peerCheck detail=${PcPairing.tlsDetail(e)}")
            }
            trace?.note("request_failed stage=$step reason=${PcPairing.failure(failure).reason} ms=${(System.nanoTime()-started)/1_000_000}")
            throw failure
        } finally { conn.disconnect(); current = null }
    }

    // JNI calls this only while the upstream pairing context owns the request.
    fun exchange(path: String, query: String, temporary: String, timeout: Int,
                 type: String, post: ByteArray?): ByteArray? {
        val cleanup = path == "/unpair"
        val secure = temporary.isNotEmpty()
        if (!cleanup) stage = when {
            path == "/serverinfo" -> "pair_info"
            secure -> "pair_challenge"
            timeout <= 0 -> "wait_pin"
            "&clientchallenge=" in query -> "client_challenge"
            "&serverchallengeresp=" in query -> "server_response"
            "&clientpairingsecret=" in query -> "client_proof"
            else -> "pair_exchange"
        }
        return try {
            if (secure) pinPeer(temporary)
            // Zero means wait for the user to enter the PIN. Leaving the page
            // cancels the connection. Other requests retain their finite timeouts.
            val reply = request(path, query, secure, timeout.coerceAtLeast(0), type, post)
            if (!cleanup && reply.isEmpty()) pairFailure = PcProblem("pair", "empty_reply")
            // Sunshine can send an XML 401 inside HTTP 200 on the final challenge.
            // Leave parsing of the actual challenge to the native pairing library.
            if (!cleanup && (secure || trace != null)) {
                val status = if (secure) rootStatus(reply) else runCatching { rootStatus(reply) }.getOrNull()
                trace?.note("pair_xml stage=$stage status=${status ?: "unknown"}")
                if (secure) PcPairing.checkStatus(status ?: 0, true, "xml")
            }
            reply
        } catch (e: Exception) {
            if (!cleanup) pairFailure = PcPairing.failure(e)
            null
        }
    }

    private fun rootStatus(data: ByteArray): Int? {
        val p = parser(data)
        if (p.nextTag() != XmlPullParser.START_TAG || p.name != "root") return null
        return p.getAttributeValue(null,"status_code")?.toIntOrNull()
    }

    private fun parser(data: ByteArray) = Xml.newPullParser().apply {
        setFeature(XmlPullParser.FEATURE_PROCESS_DOCDECL, false)
        setInput(data.inputStream(), "UTF-8")
    }

    private fun xml(path: String, secure: Boolean, params: String = ""): JSONObject {
        stage = if (secure) path else "probe"
        val client = identity.getString("id")
        val data = request("/" + path, "uniqueid=" + client + "&uuid=" + UUID.randomUUID() + params,
            secure, if (path == "serverinfo") 3500 else 15000)
        val p = parser(data)
        val root = JSONObject()
        val apps = JSONArray()
        var app: JSONObject? = null
        var text = ""
        var ok = false
        while (p.next() != XmlPullParser.END_DOCUMENT) {
            if (p.depth > 5) throw PcProblem("protocol")
            when (p.eventType) {
                XmlPullParser.START_TAG -> {
                    text = ""
                    if (p.depth == 1) {
                        val status = p.getAttributeValue(null,"status_code")?.toIntOrNull()
                        trace?.note("xml stage=$stage status=${status ?: "unknown"}")
                        if (p.name == "root") PcPairing.checkStatus(status ?: 0, secure, "xml")
                        ok = p.name == "root" && status == 200
                        if (!ok) throw PcProblem(if (path == "launch" || path == "resume") "launch" else "protocol")
                    }
                    if (p.name == "App") app = JSONObject()
                }
                XmlPullParser.TEXT -> text = p.text.trim()
                XmlPullParser.END_TAG -> when (p.name) {
                    "App" -> { apps.put(app); app = null }
                    "root" -> Unit
                    else -> (app ?: root).put(p.name, text)
                }
            }
        }
        if (!ok) throw PcProblem("protocol")
        return root.put("apps", apps)
    }

    fun probe(): PcHost {
        val info = xml("serverinfo", false)
        securePort = info.optInt("HttpsPort", port - 5)
        probeUid = PcPairing.uid(info)
        trace?.note("probe default_port=${port == 47989} https_advertised=${info.has("HttpsPort")} saved_uid_match=${saved?.let { it.optString("uid") == probeUid } ?: "na"}")
        if (securePort !in 1..65535 || !info.has("appversion")) throw PcProblem("protocol")
        name = info.optString("hostname", ip).filter { it >= ' ' }.take(48)
        return this
    }

    fun pair(pin: String) {
        check(saved == null && !identity.has("peer"))
        stage = "credentials"
        val keys = PcNative.identity() ?: throw PcProblem("pair")
        identity.put("cert", keys[0]).put("key", keys[1])
        val status = PcNative.pair(this, pin, keys[0], keys[1], identity.getString("id"))
        trace?.note("pair_done stage=$stage native=$status peer_received=${server.isNotEmpty()}")
        if (status != 0 || server.isEmpty()) {
            throw pairFailure ?: PcProblem(when(status) {
                -2 -> "pin_error"; -6 -> "busy"; else -> "pair"
            }, "native_$status")
        }
        identity.put("peer",server)
    }

    fun verified(): JSONObject {
        stage = "pin_peer"
        pinPeer(identity.getString("peer"))
        val info = PcPairing.verify(saved?.getString("uid"), waitForHost = {
            trace?.note("retry stage=serverinfo delay_ms=1500")
            android.util.Log.i("Thru3D-PC", "Retrying verification after PIN")
            if (stop.await(1500, TimeUnit.MILLISECONDS)) throw PcProblem("cancelled")
        }) {
            val reply = xml("serverinfo", true)
            val uid = reply.optString("uniqueid").trim()
            val paired = when (reply.optString("PairStatus")) {
                "1" -> "yes"
                "0" -> "no"
                else -> "unknown"
            }
            trace?.note("verified_reply paired=$paired uid_present=${uid.isNotEmpty()} probe_uid_match=${uid == probeUid} saved_uid_match=${saved?.let { it.optString("uid") == uid } ?: "na"}")
            reply
        }
        if (saved == null) identity.put("uid", PcPairing.uid(info))
        return info
    }

    fun apps(): JSONArray {
        val entries = xml("applist",true).getJSONArray("apps")
        val result = JSONArray()
        for (i in 0 until minOf(128, entries.length())) {
            val item = entries.getJSONObject(i)
            val appId = item.optInt("ID")
            if (appId > 0) result.put(JSONObject().put("id",appId).put("name",item.optString("AppTitle").take(64)))
        }
        return result
    }

    fun quit(appId: Int, stillCurrent: () -> Boolean) {
        if (saved == null) throw PcProblem("unpaired")
        PcQuit.end(appId, ::verified) {
            if (!stillCurrent()) throw PcProblem("cancelled")
            xml("cancel", true)
        }
    }

    fun launch(info: JSONObject, appId: Int, width: Int, height: Int, bitrate: Int, resume: Boolean, hevc: Boolean): Int {
        val running = info.optInt("currentgame")
        if (running != 0 && (running != appId || !resume)) throw PcProblem("busy")
        if (resume && running == 0) throw PcProblem("ended")
        val key = ByteArray(16)
        val random = SecureRandom()
        random.nextBytes(key)
        val kid = random.nextInt() and Int.MAX_VALUE
        val hex = key.joinToString("") { "%02x".format(it.toInt() and 255) }
        val verb = if (running == 0) "launch" else "resume"
        // Start without a virtual pad. The user can attach one via the controller-arrival event later.
        val args = "&appid=" + appId + "&mode=" + width + "x" + height + "x60&additionalStates=1&sops=1" +
            "&rikey=" + hex + "&rikeyid=" + kid + "&localAudioPlayMode=0&surroundAudioInfo=196610" +
            "&remoteControllersBitmap=0&gcmap=0&gcpersist=0" + PcNative.launchFlags()
        val url = xml(verb, true, args).optString("sessionUrl0")
        if (url.isBlank() || cancelled) throw PcProblem("launch")
        return PcNative.start(ip, info.getString("appversion"), info.optString("GfeVersion", "3.23.0.74"),
            url, info.optInt("ServerCodecModeSupport", 1), key, kid, width, height, bitrate, hevc)
    }
}
