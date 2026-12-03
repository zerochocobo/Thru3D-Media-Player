package org.vrpassthroughplayer.plugin

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.AtomicFile
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.security.KeyStore
import java.util.UUID
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/**
 * Website passwords the user chose to save. Gecko asks to save after a login form is sent and
 * fills the fields from [fetch] on the next visit. The file is sealed with a non-exportable
 * Android Keystore key; Godot only ever sees sites and user names, never a password.
 */
class WebBrowserLogins(private val read: () -> String?, private val write: (String) -> Unit) {
    /** A login the page just sent, held until the user answers; [json] leaves the password out. */
    class Offer private constructor(val id: Long, val origin: String, val formActionOrigin: String, val httpRealm: String,
        val username: String, val password: String, val guid: String?, val update: Boolean) {
        fun json(): JSONObject = JSONObject().put("id", id).put("site", site(origin)).put("username", username.take(MAX_LABEL)).put("update", update)
        companion object {
            private var next = 0L
            fun from(origin: String, formActionOrigin: String, httpRealm: String, username: String, password: String, guid: String?, update: Boolean) =
                Offer(++next, origin, formActionOrigin, httpRealm, username, password, guid, update)
        }
    }

    data class Login(val guid: String, val origin: String, val formActionOrigin: String, val httpRealm: String,
        val username: String, val password: String, val created: Long, val used: Long)

    private var loaded = false
    private val logins = mutableListOf<Login>()
    private val never = mutableSetOf<String>()
    /** Whether to offer saving after a login; filling saved logins goes on either way. */
    var offer = true
        private set
    /** Bumped on every change, so a status poll can tell the list moved. */
    var serial = 0L
        private set

    private fun load() {
        if (loaded) return
        loaded = true
        val text = runCatching { read() }.getOrNull() ?: return
        val data = runCatching { JSONObject(text) }.getOrNull() ?: return
        offer = data.optBoolean("offer", true)
        data.optJSONArray("never")?.let { list -> (0 until list.length()).map { list.optString(it) }.filter { it.isNotEmpty() }.forEach { never.add(it) } }
        val list = data.optJSONArray("logins") ?: return
        for (index in 0 until minOf(list.length(), MAX_LOGINS)) {
            val item = list.optJSONObject(index) ?: continue
            val origin = item.optString("origin")
            if (item.optString("guid").isEmpty() || origin.isEmpty() || item.optString("password").isEmpty()) continue
            logins.add(Login(item.optString("guid"), origin, item.optString("form"), item.optString("realm"),
                item.optString("username"), item.optString("password"), item.optLong("created"), item.optLong("used")))
        }
    }

    private fun store() {
        serial++
        val list = JSONArray()
        for (login in logins) list.put(JSONObject().put("guid", login.guid).put("origin", login.origin).put("form", login.formActionOrigin)
            .put("realm", login.httpRealm).put("username", login.username).put("password", login.password)
            .put("created", login.created).put("used", login.used))
        runCatching { write(JSONObject().put("offer", offer).put("never", JSONArray(never.sorted())).put("logins", list).toString()) }
    }

    /** Logins for pages whose host is [domain] or under it, as Gecko asks by base domain. */
    fun fetch(domain: String): List<Login> {
        load()
        val wanted = domain.lowercase().trimEnd('.')
        if (wanted.isEmpty()) return emptyList()
        return logins.filter { login -> host(login.origin).let { it == wanted || it.endsWith(".$wanted") } }
    }
    fun all(): List<Login> { load(); return logins.toList() }

    /** Saves a login Gecko confirmed: the same guid, or the same site and user name, is replaced. */
    fun save(origin: String, formActionOrigin: String, httpRealm: String, username: String, password: String, guid: String?, now: Long): Login? {
        load()
        if (origin.isEmpty() || password.isEmpty()) return null
        val index = logins.indexOfFirst { (guid != null && it.guid == guid) ||
            (it.origin == origin && it.httpRealm == httpRealm && it.username == username) }
        val previous = logins.getOrNull(index)
        val login = Login(previous?.guid ?: guid?.takeIf { it.isNotEmpty() } ?: UUID.randomUUID().toString(), origin, formActionOrigin,
            httpRealm, username, password, previous?.created ?: now, now)
        if (index >= 0) logins[index] = login
        else {
            if (logins.size >= MAX_LOGINS) logins.remove(logins.minByOrNull { it.used })
            logins.add(login)
        }
        store()
        return login
    }
    /** True when [guid] names a saved login: saving it again changes its password. */
    fun known(guid: String?): Boolean { load(); return guid != null && logins.any { it.guid == guid } }
    fun used(guid: String?, now: Long) {
        load()
        val index = logins.indexOfFirst { it.guid == guid }
        if (index < 0) return
        logins[index] = logins[index].copy(used = now); store()
    }
    fun remove(guids: Collection<String>): Int {
        load()
        val before = logins.size
        logins.removeAll { it.guid in guids }
        if (logins.size != before) store()
        return before - logins.size
    }

    fun refused(origin: String): Boolean { load(); return origin in never }
    fun refuse(origin: String) { load(); if (origin.isNotEmpty() && never.add(origin)) store() }
    fun setOffer(value: Boolean) { load(); if (offer != value) { offer = value; store() } }

    /** Sites and user names for the manager, newest use first; no passwords. */
    fun snapshot(): JSONArray {
        load()
        val result = JSONArray()
        logins.sortedByDescending { it.used }.take(MAX_LISTED).forEach { login ->
            result.put(JSONObject().put("guid", login.guid).put("site", site(login.origin)).put("username", login.username.take(MAX_LABEL)))
        }
        return result
    }

    companion object {
        const val MAX_LOGINS = 500
        const val MAX_LISTED = 200
        private const val MAX_LABEL = 120
        private const val ALIAS = "thru3d_web_logins_v1"

        fun host(origin: String): String = runCatching { java.net.URI(origin).host }.getOrNull()?.lowercase()
            ?: origin.substringAfter("://").substringBefore('/').substringAfterLast('@').substringBefore(':').lowercase()
        /** The host a person recognises, without the scheme. */
        fun site(origin: String): String = host(origin).ifEmpty { origin }.removePrefix("www.").take(MAX_LABEL)

        /** The store in app-private, never-backed-up storage. */
        fun open(context: Context): WebBrowserLogins {
            val file = AtomicFile(File(context.noBackupFilesDir, "web-logins.bin"))
            return WebBrowserLogins({
                if (!file.baseFile.exists() && !File(file.baseFile.path + ".bak").exists()) null
                else {
                    val data = file.readFully()
                    require(data.size > 12)
                    val cipher = Cipher.getInstance("AES/GCM/NoPadding").apply { init(Cipher.DECRYPT_MODE, key(), GCMParameterSpec(128, data, 0, 12)) }
                    String(cipher.doFinal(data, 12, data.size - 12), Charsets.UTF_8)
                }
            }, { text ->
                val cipher = Cipher.getInstance("AES/GCM/NoPadding").apply { init(Cipher.ENCRYPT_MODE, key()) }
                val sealed = cipher.iv + cipher.doFinal(text.toByteArray(Charsets.UTF_8))
                val output = file.startWrite()
                try { output.write(sealed); file.finishWrite(output) } catch (error: Exception) { file.failWrite(output); throw error }
            })
        }

        private fun key(): SecretKey {
            val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
            return (store.getEntry(ALIAS, null) as? KeyStore.SecretKeyEntry)?.secretKey ?: KeyGenerator
                .getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore").apply {
                    init(KeyGenParameterSpec.Builder(ALIAS, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                        .setKeySize(256).setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                        .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE).build())
                }.generateKey()
        }
    }
}
