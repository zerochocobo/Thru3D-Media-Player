package org.vrpassthroughplayer.plugin

import android.util.Base64
import android.util.Xml
import android.view.Surface
import org.json.JSONArray
import org.json.JSONObject
import org.xmlpull.v1.XmlPullParser
import java.io.ByteArrayOutputStream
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
}

internal class PcProblem(val code: String) : Exception(code)

internal object PcEndpoint {
    fun valid(ip: String, port: Int): Boolean {
        if (port !in 1..65535 || ip.length !in 7..15) return false
        val parts = ip.split('.')
        if (parts.size != 4) return false
        val b = parts.map { s -> s.toIntOrNull()?.takeIf { it in 0..255 && it.toString() == s } ?: return false }
        return b[0] == 10 || b[0] == 192 && b[1] == 168 || b[0] == 172 && b[1] in 16..31
    }
}

internal class PcHost(val ip: String, val port: Int) {
    init { if (!PcEndpoint.valid(ip, port)) throw PcProblem("address") }
    var securePort = 0
    var uid = ""
    var name = ""
    var identity = JSONObject()
    private var server = ""
    private var tls: SSLSocketFactory? = null
    @Volatile private var current: HttpURLConnection? = null
    @Volatile private var cancelled = false
    fun cancel() { cancelled = true; current?.disconnect() }

    private fun cert(pem: String) = CertificateFactory.getInstance("X.509")
        .generateCertificate(pem.byteInputStream()) as X509Certificate

    private fun pinPeer(peer: String) {
        if (peer.isEmpty()) throw PcProblem("identity")
        if (tls != null && peer == server) return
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
                if (chain.firstOrNull() != expected) throw CertificateException("PC identity changed")
            }
        }
        tls = SSLContext.getInstance("TLS").apply { init(km.keyManagers, arrayOf(trust), SecureRandom()) }.socketFactory
        server = peer
    }

    private fun request(path: String, query: String, secure: Boolean, timeout: Int,
                        type: String = "", post: ByteArray? = null): ByteArray {
        if (cancelled) throw PcProblem("cancelled")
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
                conn.sslSocketFactory = tls ?: throw PcProblem("identity")
                conn.hostnameVerifier = HostnameVerifier { address, session ->
                    address == ip && session.peerCertificates.firstOrNull() == expected
                }
            }
            if (post != null) {
                conn.doOutput = true
                conn.setRequestProperty("Content-Type", type)
                conn.outputStream.use { it.write(post) }
            }
            if (conn.responseCode !in 200..299) throw PcProblem("protocol")
            return conn.inputStream.use { from ->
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
        } finally { conn.disconnect(); current = null }
    }

    // JNI calls this only while the upstream pairing context owns the request.
    fun exchange(path: String, query: String, temporary: String, timeout: Int,
                 type: String, post: ByteArray?): ByteArray? = try {
        if (temporary.isNotEmpty()) pinPeer(temporary)
        request(path, query, temporary.isNotEmpty(), if (timeout <= 0) 120000 else timeout, type, post)
    } catch (_: Exception) { null }

    private fun xml(path: String, secure: Boolean, params: String = ""): JSONObject {
        val client = identity.optString("id", "0123456789ABCDEF")
        val data = request("/" + path, "uniqueid=" + client + "&uuid=" + UUID.randomUUID() + params,
            secure, if (path == "serverinfo") 3500 else 15000)
        val p = Xml.newPullParser()
        p.setFeature(XmlPullParser.FEATURE_PROCESS_DOCDECL, false)
        p.setInput(data.inputStream(), "UTF-8")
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
                        ok = p.name == "root" && p.getAttributeValue(null,"status_code") == "200"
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
        uid = info.optString("uniqueid")
        if (securePort !in 1..65535 || uid.isBlank() || uid.length > 128 || !info.has("appversion")) throw PcProblem("protocol")
        name = info.optString("hostname", ip).filter { it >= ' ' }.take(48)
        return this
    }

    fun pair(pin: String) {
        val keys = PcNative.identity() ?: throw PcProblem("pair")
        identity = JSONObject().put("id", UUID.randomUUID().toString().replace("-", "").take(16))
            .put("cert", keys[0]).put("key", keys[1])
        val status = PcNative.pair(this, pin, keys[0], keys[1], identity.getString("id"))
        if (status != 0 || server.isEmpty()) throw PcProblem(when(status) {
            -2 -> "pin_error"; -6 -> "busy"; else -> "pair"
        })
        identity.put("peer",server).put("uid",uid)
        verified()
    }

    fun verified(): JSONObject {
        if (identity.optString("uid") != uid) throw PcProblem("identity")
        pinPeer(identity.getString("peer"))
        val info = xml("serverinfo", true)
        if (info.optString("uniqueid") != uid || info.optInt("PairStatus") != 1) throw PcProblem("identity")
        return info
    }

    fun apps(): JSONArray {
        verified()
        val entries = xml("applist",true).getJSONArray("apps")
        val result = JSONArray()
        for (i in 0 until minOf(128, entries.length())) {
            val item = entries.getJSONObject(i)
            val appId = item.optInt("ID")
            if (appId > 0) result.put(JSONObject().put("id",appId).put("name",item.optString("AppTitle").take(64)))
        }
        return result
    }

    fun launch(appId: Int, width: Int, height: Int, bitrate: Int, resume: Boolean, hevc: Boolean): Int {
        val info = verified()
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
