package org.vrpassthroughplayer.plugin

import android.content.Context
import java.io.File
import java.security.KeyStore
import java.security.cert.X509Certificate
import java.util.Base64
import javax.net.ssl.TrustManagerFactory
import javax.net.ssl.X509TrustManager

/** Native curl has no Android CA path. Export the app's default public trust anchors as PEM. */
internal object MpvTlsTrust {
    private var cached: File? = null
    /** A file written by an earlier run is reused for this long; system updates can change the anchors. */
    private const val REUSE_MS = 7L * 24 * 60 * 60 * 1000
    private const val HEADER = "-----BEGIN CERTIFICATE-----"

    @Synchronized fun prepare(context: Context): String {
        cached?.takeIf { it.isFile && it.length() > 0 }?.let { return it.absolutePath }
        val file = File(context.cacheDir, "mpv-system-ca.pem")
        // Each process used to rewrite it, so a full disk refused every open (PC3S99N2).
        if (reusable(file, System.currentTimeMillis())) { cached = file; return file.absolutePath }
        val factory = TrustManagerFactory.getInstance(TrustManagerFactory.getDefaultAlgorithm())
        factory.init(null as KeyStore?)
        val anchors = factory.trustManagers.filterIsInstance<X509TrustManager>().flatMap { it.acceptedIssuers.toList() }
        val temporary = File(context.cacheDir, "mpv-system-ca.pem.tmp")
        try {
            temporary.writeText(pem(anchors), Charsets.US_ASCII)
            check(temporary.renameTo(file)) { "System TLS certificate cache unavailable" }
        } catch (error: Exception) { temporary.delete(); throw error }
        cached = file
        return file.absolutePath
    }

    /** The CA file for one native input: required for a remote address (curl may be redirected to https), and
     * only best effort for a local file, a descriptor or this app's own loopback, which never use it. A cache
     * that cannot be written then costs nothing for what plays without it. */
    fun forInput(context: Context, input: String): String {
        if (needsCa(input)) return prepare(context)
        return try { prepare(context) } catch (error: Exception) {
            android.util.Log.w("QuestPlayer", "TLS certificate cache unavailable; local input continues: ${error.javaClass.simpleName}")
            ""
        }
    }

    fun needsCa(input: String): Boolean {
        val scheme = input.substringBefore("://", "").lowercase()
        if (scheme != "http" && scheme != "https") return false
        val host = runCatching { java.net.URI(input).host }.getOrNull().orEmpty().lowercase()
        return host !in setOf("127.0.0.1", "localhost", "::1", "[::1]")
    }

    fun reusable(file: File, now: Long): Boolean {
        if (!file.isFile || file.length() < HEADER.length) return false
        val age = now - file.lastModified()
        if (age < 0 || age > REUSE_MS) return false
        return runCatching { file.bufferedReader(Charsets.US_ASCII).use { it.readLine() == HEADER } }.getOrDefault(false)
    }

    fun pem(certificates: List<X509Certificate>): String {
        require(certificates.isNotEmpty()) { "System TLS certificates unavailable" }
        val encoder = Base64.getMimeEncoder(64, byteArrayOf(10))
        return certificates.distinctBy { encoder.encodeToString(it.encoded) }.joinToString("") {
            "-----BEGIN CERTIFICATE-----\n" + encoder.encodeToString(it.encoded) + "\n-----END CERTIFICATE-----\n"
        }
    }
}
