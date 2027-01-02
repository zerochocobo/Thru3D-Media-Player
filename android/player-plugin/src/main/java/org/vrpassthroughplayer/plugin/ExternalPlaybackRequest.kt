package org.vrpassthroughplayer.plugin

import java.io.File
import java.net.URI
import java.util.Locale
import org.json.JSONArray
import org.json.JSONObject

/** Validated, transient input. Never serialize this object into diagnostics or history. */
internal class ExternalPlaybackRequest private constructor(
    val action: String,
    val uri: String,
    val title: String,
    val mime: String,
    val headers: Map<String, String>,
    val scheme: String,
    val loopback: Boolean,
) {
    companion object {
        val headerNames = setOf("user-agent", "referer", "cookie", "authorization", "accept", "accept-language",
            "x-emby-token", "x-mediabrowser-token")

        fun parse(action: String?, text: String?, title: String? = null, mime: String? = null,
                  headers: Map<String, String> = emptyMap(), privateRoots: List<File> = emptyList()): ExternalPlaybackRequest {
            require(action == android.content.Intent.ACTION_VIEW || action == android.content.Intent.ACTION_SEND) { "UNSUPPORTED_ACTION" }
            require(text != null && text.length in 1..8192 && text.none { it.isISOControl() }) { "INVALID_URI" }
            val address = ExternalPlaybackAddress.of(text)
            val value = try { URI(address.text) } catch (_: Exception) { throw IllegalArgumentException("INVALID_URI") }
            val scheme = value.scheme?.lowercase(Locale.ROOT)
            require(scheme in setOf("file", "content", "http", "https")) { "UNSUPPORTED_SCHEME" }
            if (action == android.content.Intent.ACTION_SEND) {
                require(scheme == "content" && mime?.matches(Regex("video/[A-Za-z0-9.*+_-]+", RegexOption.IGNORE_CASE)) == true) { "INVALID_SHARED_VIDEO" }
            }
            require(value.rawUserInfo == null) { "URI_CREDENTIALS_NOT_SUPPORTED" }
            if (scheme == "http" || scheme == "https") {
                require(!value.host.isNullOrBlank()) { "INVALID_HOST" }
                require(value.port in -1..65535) { "INVALID_URI" }
            } else if (scheme == "content") {
                require(!value.rawAuthority.isNullOrBlank() && !value.rawPath.isNullOrEmpty()) { "INVALID_URI" }
            } else {
                require(value.rawAuthority.isNullOrEmpty() && !value.path.isNullOrEmpty() && value.query == null && value.fragment == null) { "INVALID_FILE_URI" }
                require(value.path.none { it.isISOControl() }) { "INVALID_FILE_URI" }
                val file = try { File(value).canonicalFile } catch (_: Exception) { throw IllegalArgumentException("INVALID_FILE_URI") }
                require(privateRoots.none { root ->
                    val base = root.canonicalFile.toPath()
                    file.toPath().startsWith(base)
                }) { "PRIVATE_FILE_DENIED" }
            }
            val cleanHeaders = linkedMapOf<String, String>()
            headers.forEach { (key, content) ->
                val name = key.lowercase(Locale.ROOT)
                require(name in headerNames) { "UNSUPPORTED_HEADER" }
                require(content.length <= 8192 && content.none { it == '\r' || it == '\n' || it == '\u0000' }) { "INVALID_HEADER" }
                require(!cleanHeaders.containsKey(name)) { "DUPLICATE_HEADER" }
                cleanHeaders[name] = content
            }
            if (address.authorization.isNotEmpty()) cleanHeaders.putIfAbsent("authorization", address.authorization)
            val host = value.host?.removePrefix("[")?.removeSuffix("]")?.lowercase(Locale.ROOT).orEmpty()
            val loopback = host == "localhost" || host == "::1" || host == "0:0:0:0:0:0:0:1" ||
                host.matches(Regex("127\\.[0-9]{1,3}\\.[0-9]{1,3}\\.[0-9]{1,3}"))
            val cleanTitle = title.orEmpty().filterNot { it.isISOControl() }
            val titleEnd = cleanTitle.offsetByCodePoints(0, minOf(256, cleanTitle.codePointCount(0, cleanTitle.length)))
            // A provider's address keeps its characters: the read permission was given for exactly that one.
            return ExternalPlaybackRequest(action, if (scheme == "content") text else address.text, cleanTitle.substring(0, titleEnd),
                mime.orEmpty().take(128), cleanHeaders.toMap(), scheme!!, loopback)
        }
    }

    // Prevent accidental URL/token disclosure through logging, exceptions or data-class output.
    override fun toString() = "ExternalPlaybackRequest(scheme=$scheme, loopback=$loopback)"
}

/**
 * Other apps hand over addresses as they keep them: with the spaces and brackets of a file name, or the account in front
 * of the host. Both are put the way HTTP has them. What is already right keeps every character, for it may be signed.
 */
internal class ExternalPlaybackAddress private constructor(val text: String, val authorization: String) {
    companion object {
        private const val NEVER_PLAIN = " \"<>\\^`{|}"
        private fun hex(c: Char?) = c != null && (c in '0'..'9' || c in 'a'..'f' || c in 'A'..'F')
        private fun escape(out: StringBuilder, bytes: ByteArray) =
            bytes.forEach { out.append('%').append("%02X".format(Locale.ROOT, it.toInt() and 0xff)) }

        fun of(given: String): ExternalPlaybackAddress {
            val colon = given.indexOf(':')
            if (colon < 1) return ExternalPlaybackAddress(given, "")
            val http = given.substring(0, colon).lowercase(Locale.ROOT).let { it == "http" || it == "https" }
            val named = given.startsWith("//", colon + 1)
            val from = if (named) colon + 3 else colon + 1
            val path = if (!named) from else (from until given.length).firstOrNull { given[it] in "/?#\\" } ?: given.length
            val at = if (http) given.lastIndexOf('@', path - 1).takeIf { it >= from } ?: -1 else -1
            val out = StringBuilder(given.length + 16).append(given, 0, from).append(given, if (at < 0) from else at + 1, path)
            var part = 'p' // path, then query, then fragment
            var i = path
            while (i < given.length) {
                val c = given[i]
                when {
                    c == '%' -> out.append(if (hex(given.getOrNull(i + 1)) && hex(given.getOrNull(i + 2))) "%" else "%25")
                    c.code > 127 -> {
                        val point = given.codePointAt(i)
                        escape(out, String(Character.toChars(point)).toByteArray())
                        i += Character.charCount(point) - 1
                    }
                    c in NEVER_PLAIN || part == 'p' && (c == '[' || c == ']') || part == 'f' && c == '#' -> escape(out, byteArrayOf(c.code.toByte()))
                    else -> {
                        if (c == '#') part = 'f' else if (c == '?' && part == 'p') part = 'q'
                        out.append(c)
                    }
                }
                i++
            }
            return ExternalPlaybackAddress(out.toString(), if (at > from) basic(given.substring(from, at)) else "")
        }

        private fun basic(account: String): String {
            val plain = java.io.ByteArrayOutputStream()
            var i = 0
            while (i < account.length) {
                if (account[i] == '%' && hex(account.getOrNull(i + 1)) && hex(account.getOrNull(i + 2))) {
                    plain.write(account.substring(i + 1, i + 3).toInt(16)); i += 3
                } else {
                    val point = account.codePointAt(i)
                    plain.write(String(Character.toChars(point)).toByteArray()); i += Character.charCount(point)
                }
            }
            if (':' !in account) plain.write(':'.code)
            return "Basic " + java.util.Base64.getEncoder().encodeToString(plain.toByteArray())
        }
    }
}

/** Contract evidence for diagnostics: names and value kinds only, never values. */
internal object ExternalPlaybackContract {
    const val MAX_ENTRIES = 64
    fun startMs(values: List<Any?>): Int = values.firstNotNullOfOrNull { value ->
        when (value) { is Int -> value.toLong(); is Long -> value; else -> null }
    }?.coerceIn(0, Int.MAX_VALUE.toLong())?.toInt() ?: 0

    /** File managers rarely send a title; the provider's display name keeps VR format markers in the name. */
    fun title(given: String?, scheme: String, displayName: () -> String?): String? =
        given?.takeIf { it.isNotBlank() } ?: if (scheme != "content") given
            else runCatching(displayName).getOrNull()?.takeIf { it.isNotBlank() } ?: given

    const val REDACTED = "<redacted>"
    private val namePattern = Regex("[A-Za-z0-9._-]{1,48}")

    /** Names can carry URLs or tokens too: only short, segmented identifiers are kept. */
    fun safeName(name: String?): String =
        name?.takeIf { it.matches(namePattern) && it.split('.', '_', '-').all { part -> part.length <= 24 } } ?: REDACTED

    fun kind(value: Any?): String = when (value) {
        null -> "null"
        is String -> "string"
        is Int -> "int"
        is Long -> "long"
        is Boolean -> "boolean"
        is Float -> if (value.isFinite()) "float" else "non_finite"
        is Double -> if (value.isFinite()) "double" else "non_finite"
        is Short, is Byte -> "short"
        is Char -> "char"
        is Array<*> -> if (value.isArrayOf<String>()) "string_array" else "array"
        is IntArray -> "int_array"
        is LongArray -> "long_array"
        is ByteArray -> "byte_array"
        is android.os.Bundle -> "bundle"
        is android.net.Uri -> "uri"
        is List<*> -> "list"
        is android.os.Parcelable -> "parcelable"
        is java.io.Serializable -> "serializable"
        else -> "other"
    }

    class Headers(val accepted: Map<String, String>, val received: List<String>, val dropped: List<String>)

    /** Bundle and MX-style string-array headers share one rule: unknown names are dropped and named. */
    fun headers(pairs: List<Pair<String?, String?>>): Headers {
        require(pairs.size <= MAX_ENTRIES) { "INVALID_HEADER" }
        val accepted = linkedMapOf<String, String>()
        val received = mutableListOf<String>()
        val dropped = mutableListOf<String>()
        for ((name, value) in pairs) {
            require(name != null) { "INVALID_HEADER" }
            val lower = name.lowercase(Locale.ROOT)
            received += safeName(lower)
            if (lower !in ExternalPlaybackRequest.headerNames) { dropped += safeName(lower); continue }
            accepted[name] = value ?: throw IllegalArgumentException("INVALID_HEADER")
        }
        return Headers(accepted, received, dropped)
    }

    fun stringArrayPairs(values: Array<String?>): List<Pair<String?, String?>> {
        require(values.size % 2 == 0 && values.size <= MAX_ENTRIES * 2) { "INVALID_HEADER" }
        return values.toList().chunked(2).map { it[0] to it[1] }
    }
}

/**
 * Why requests from other apps were turned away, for the diagnostic log: fixed words, never an address, a name or a title.
 * On disk, because the player itself may not be opened until later.
 */
internal object ExternalPlaybackRefusals {
    val codes = setOf("UNSUPPORTED_ACTION", "INVALID_URI", "INVALID_HOST", "UNSUPPORTED_SCHEME", "URI_CREDENTIALS_NOT_SUPPORTED",
        "INVALID_FILE_URI", "PRIVATE_FILE_DENIED", "UNSUPPORTED_HEADER", "INVALID_HEADER", "DUPLICATE_HEADER",
        "OWN_PROVIDER_DENIED", "INVALID_SHARED_VIDEO", "NO_ADDRESS")
    private val schemes = setOf("http", "https", "content", "file", "rtsp", "rtmp", "smb", "ftp", "mms", "udp", "rtp", "magnet")
    private const val STORE = "external_playback_refusals"
    private const val MOST = 8
    @Volatile private var empty = false

    fun code(error: Throwable): String = error.message?.takeIf { it in codes } ?: when (error) {
        is android.content.ActivityNotFoundException -> "PLAYER_NOT_STARTED"
        is SecurityException -> "PERMISSION_DENIED"
        else -> "OTHER"
    }
    fun entry(error: Throwable, scheme: String?, mime: String, action: String, at: Long): JSONObject =
        JSONObject().put("code", code(error)).put("source_scheme", when (val name = scheme?.lowercase(Locale.ROOT)) {
            null, "" -> "none"; in schemes -> name; else -> "other"
        }).put("mime", mime).put("action", action).put("at", at)
    fun append(saved: String?, entry: JSONObject): String {
        val old = runCatching { JSONArray(saved ?: "[]") }.getOrDefault(JSONArray())
        val rows = (0 until old.length()).mapNotNull(old::optJSONObject) + entry
        return JSONArray(rows.takeLast(MOST)).toString()
    }

    private fun store(context: android.content.Context) = context.getSharedPreferences(STORE, android.content.Context.MODE_PRIVATE)
    @Synchronized fun add(context: android.content.Context, entry: JSONObject) {
        store(context).let { it.edit().putString("rows", append(it.getString("rows", null), entry)).apply() }
        empty = false
    }
    /** Asked five times a second, so only the first look and one after a refusal read anything. */
    @Synchronized fun take(context: android.content.Context): JSONArray? {
        if (empty) return null
        empty = true
        val saved = store(context).getString("rows", null) ?: return null
        store(context).edit().remove("rows").apply()
        return runCatching { JSONArray(saved) }.getOrNull()?.takeIf { it.length() > 0 }
    }
}

/** Latest delivery wins; claiming removes it. No Intent, URI or receipt is persisted. */
internal class ExternalPlaybackInbox(private val clock: () -> Long = { System.nanoTime() / 1_000_000 },
                                     private val lifetimeMs: Long = 60_000) {
    data class Delivery(val id: Long, val request: ExternalPlaybackRequest, val receivedMs: Long) {
        override fun toString() = "ExternalPlaybackDelivery(id=$id)"
    }
    private var serial = 0L
    private var waiting: Delivery? = null
    @Synchronized fun offer(request: ExternalPlaybackRequest): Long {
        val id = ++serial
        waiting = Delivery(id, request, clock())
        return id
    }
    @Synchronized fun claim(id: Long): Delivery? {
        val value = waiting ?: return null
        if (value.id != id) return null
        waiting = null
        return value.takeIf { clock() - it.receivedMs in 0..lifetimeMs }
    }
    @Synchronized fun claimLatest(): Delivery? = waiting?.let { claim(it.id) }
    @Synchronized fun current(id: Long) = id == serial
    @Synchronized fun discard(id: Long) { if (waiting?.id == id) waiting = null }
    /** Drops any waiting delivery and returns a new id that only outcome-only work can hold. */
    @Synchronized fun cancel(): Long { waiting = null; return ++serial }
}
