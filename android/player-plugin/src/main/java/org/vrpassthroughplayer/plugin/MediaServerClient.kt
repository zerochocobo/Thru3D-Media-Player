package org.vrpassthroughplayer.plugin

import org.json.JSONArray
import org.json.JSONObject
import java.io.Closeable
import java.net.HttpURLConnection
import java.net.URI
import java.util.concurrent.ConcurrentHashMap

/** Errors crossing into Godot are codes, never credential-bearing URLs. The one piece of a server's body that is
 * kept is [serverDetail], on a refused sign-in only. */
internal class MediaServerFailure(val code: String, val httpStatus: Int = 0, val transportError: String = "",
    /** For an HTTP status failure: "none", "same_host" or "other_host" (host and port) — never the address itself. */
    val redirect: String = "",
    /** For a refused redirect: the kind of host it pointed to (see MediaServerConnectTrace.hostKind). */
    val redirectHost: String = "",
    /** For a body refused as not media: the type the server named (type/subtype only), so a log can settle what it sent. */
    val mediaType: String = "",
    /** For a refused sign-in: the start of what the server answered, already cut and redacted
     * (see MediaServerConnectTrace.serverDetail). Diagnostics only, never shown. */
    val serverDetail: String = "",
    /** For a sign-in the server refused with 403 and a line of plain text (e.g. a shared server's "use a client from
     * our announcement"): that line, shown to the user beside "Server refused access" so a refusal of the app is not
     * read as a wrong password. */
    val serverMessage: String = "") : Exception(code) {
    fun withDetail(detail: String) = MediaServerFailure(code, httpStatus, transportError, redirect, redirectHost, mediaType, detail, serverMessage)
    fun withMessage(message: String) = MediaServerFailure(code, httpStatus, transportError, redirect, redirectHost, mediaType, serverDetail, message)
}
/** A user may play only so many films at once on this server, and it counts that many now. */
internal fun tooManyStreams(error: MediaServerFailure): Boolean =
    error.code == NO_ORIGINAL && error.serverDetail.startsWith("error=RateLimitExceeded ")
/** What a 403 said in words a person can read: a short plain-text body, or the message of a small JSON one.
 * A web page (a proxy's block page) or anything long says nothing to show. One line, at most 160 characters. */
internal fun refusalMessage(type: String, body: String): String {
    val kind = type.lowercase()
    val text = when {
        kind == "text/plain" -> body
        kind.endsWith("json") -> runCatching {
            val value = org.json.JSONTokener(body).nextValue()
            when (value) {
                is String -> value
                is JSONObject -> listOf("message", "Message", "error", "Error", "detail").firstNotNullOfOrNull { key ->
                    value.optString(key).takeIf { it.isNotBlank() } }.orEmpty()
                else -> ""
            }
        }.getOrDefault("")
        else -> ""
    }
    val line = text.map { if (it.isISOControl() || it.isWhitespace()) ' ' else it }.joinToString("")
        .replace(Regex(" {2,}"), " ").trim()
    return if (line.isEmpty() || line.contains('<') || line.length > 160) "" else line
}
internal fun redirectKind(redirects: Int, from: URI, to: URI): String =
    if (redirects == 0) "none" else if (from.host.equals(to.host, true) && from.port == to.port) "same_host" else "other_host"
private val WEB_SCHEME = Regex("^https?(?=://)", RegexOption.IGNORE_CASE)
private val LOCATION_PARTS = Regex("((?:[A-Za-z][A-Za-z0-9+.-]*:)?//[^/?#]*)?([^?#]*)([?][^#]*)?(#.*)?", RegexOption.DOT_MATCHES_ALL)
/**
 * A media address from a server. Gateways and STRM files often leave a file name unescaped (spaces,
 * brackets, braces), which browsers accept and URI does not; such a path or query is escaped. The host part never is.
 * A byte-order mark from a text file and a capitalised scheme are not part of the address.
 */
internal fun mediaAddress(location: String): URI? {
    val value = location.trim { it.isWhitespace() || it == '\uFEFF' }.replace(WEB_SCHEME) { it.value.lowercase() }
    runCatching { return URI(value) }
    val (site, path, query, fragment) = LOCATION_PARTS.matchEntire(value)?.destructured ?: return null
    return runCatching { URI(site + escapeLocation(path) + escapeLocation(query) + escapeLocation(fragment)) }.getOrNull()
}
internal fun redirectTarget(from: URI, location: String): URI? = mediaAddress(location)?.let { from.resolve(it) }
private fun escapeLocation(part: String): String = buildString {
    part.forEachIndexed { i, c ->
        val escaped = c == '%' && part.drop(i + 1).take(2).let { it.length == 2 && it.all { h -> h in "0123456789abcdefABCDEF" } }
        // The delimiter that opens a query or fragment stays itself.
        // Beyond ASCII only spaces and control characters are illegal, such as a full-width space in a file name.
        val legal = (c.code > 127 && !Character.isSpaceChar(c) && !Character.isISOControl(c)) || c in 'a'..'z' || c in 'A'..'Z' || c in '0'..'9' || c in "-_.!~*'();/?:@&=+$," ||
            (c == '#' && i == 0) || escaped
        if (legal) append(c) else c.toString().toByteArray().forEach { append("%%%02X".format(it.toInt() and 0xFF)) }
    }
}
internal fun mediaRequire(value: Boolean, code: String = "Invalid server response") {
    if (!value) throw MediaServerFailure(code)
}

internal data class MediaServerAddress(val base: String, val fixups: List<String>)

internal data class MediaServerAccount(val id: String, val name: String, val base: String, val key: String,
    val provider: String = "stash", val userId: String = "", val username: String = "",
    /** Emby, Jellyfin, fnOS: the Client name this app gives the server, typed by the user; blank is Thru3D. */
    val client: String = "") {
    fun json(secret: Boolean = false) = JSONObject().put("id", id).put("name", name).put("base", base)
        .put("provider", provider).apply {
            if (secret) { put("key", key); put("user_id", userId); put("username", username) }
            if (client.isNotEmpty()) put("client", client)
        }
    /** The Client value of the MediaBrowser authorization header. */
    fun clientName() = client.ifEmpty { DEFAULT_CLIENT }
    fun endpoint(path: String) = URI(base.trimEnd('/') + "/" + path.trimStart('/'))
    fun accepts(uri: URI): Boolean {
        val home = URI(base)
        fun port(u: URI) = if (u.port >= 0) u.port else if (u.scheme == "https") 443 else 80
        return uri.scheme == home.scheme && uri.host?.equals(home.host, true) == true && port(uri) == port(home) &&
            uri.rawUserInfo == null && uri.fragment == null
    }
    companion object {
        const val DEFAULT_CLIENT = "Thru3D"
        const val CLIENT_MAX = 40
        /** Shared servers may admit only the client names their owner lists. The user can type another name here;
         * the app ships none. It goes inside a quoted header value, so printable ASCII without quote or backslash. */
        fun clientName(raw: String): String {
            val value = raw.trim()
            mediaRequire(value.length <= CLIENT_MAX && value.all { it in ' '..'~' && it != '"' && it != '\\' }, "Invalid client name")
            return if (value == DEFAULT_CLIENT) "" else value
        }
        fun address(raw: String, provider: String = ""): String = normalize(raw, provider).base
        /** What a sign-in form accepts, plus which corrections were applied (fixed names, for diagnostics). */
        /** defaultPorts: a bare host gets the provider's usual port. The split form (MediaServerAddressForm) says
         * its own port, where blank means 80 or 443, so it passes false. */
        fun normalize(raw: String, provider: String = "", defaultPorts: Boolean = true): MediaServerAddress {
            var input = raw.trim()
            val fixups = ArrayList<String>()
            // Emby and Jellyfin apps take a bare host (and port) and assume http on 8096.
            val mediaBrowser = provider == "emby" || provider == "jellyfin"
            val bareHost = (provider == "fnos" || provider == "komga" || mediaBrowser) && !input.contains("://")
            if (bareHost) fixups.add("scheme_added")
            if (mediaBrowser && input.contains('#')) {
                // An address copied from the web app ends in #!/home or #/home.html; the API never takes a fragment.
                input = input.substringBefore('#'); fixups.add("fragment_removed")
            }
            var uri = try { URI(if (bareHost) "http://$input" else input) } catch (_: Exception) { throw MediaServerFailure("Invalid server address") }
            mediaRequire(uri.scheme in setOf("http", "https") && !uri.host.isNullOrBlank() && uri.rawUserInfo == null &&
                uri.rawQuery == null && uri.fragment == null && uri.port in -1..65535, "Invalid server address")
            if (mediaBrowser) {
                // .../web/index.html is the web app beside the API root (the same root under a /emby proxy prefix).
                val path = uri.rawPath.orEmpty()
                val api = path.replace(WEB_APP, "")
                if (api != path) {
                    uri = URI(uri.scheme + "://" + uri.rawAuthority + api); fixups.add("web_path_removed")
                }
            }
            val defaultPort = when (provider) { "komga" -> KomgaClient.DEFAULT_PORT; "fnos" -> 8005; "emby", "jellyfin" -> 8096; else -> -1 }
            if (defaultPorts && defaultPort > 0 && uri.scheme == "http" && uri.port == -1 && uri.path.trim('/').isEmpty() &&
                (bareHost || (provider == "fnos" && uri.host.matches(Regex("[0-9.]+"))))) {
                fixups.add("port_defaulted")
                return MediaServerAddress(URI("http", null, uri.host, defaultPort, null, null, null).toASCIIString(), fixups)
            }
            return MediaServerAddress(uri.toASCIIString().trimEnd('/'), fixups)
        }
        private val WEB_APP = Regex("""/web(/index\.html)?/*$""", RegexOption.IGNORE_CASE)
    }
}

/**
 * The sign-in form's address as three parts (user, 2026-12-17: many users cannot type a port): http or https
 * (http by default), a domain or IP, and a port where blank means 80 or 443. A new form starts with the
 * provider's usual port filled in, so a LAN server still works untouched.
 * The host field may still hold a whole pasted address: its own scheme moves to the switch as it is typed,
 * and a port written into it (host:port) wins over the port field.
 */
internal object MediaServerAddressForm {
    data class Parts(val https: Boolean, val host: String, val port: String)
    /** What a new form's port field starts with. */
    fun usualPort(provider: String): String = when (provider) {
        "emby", "jellyfin" -> "8096"; "fnos" -> "8005"; "komga" -> KomgaClient.DEFAULT_PORT.toString(); "plex" -> "32400"; else -> ""
    }
    private val SCHEME = Regex("""^\s*([A-Za-z][A-Za-z0-9+.-]*)://""")
    /** A saved or discovered address back into the form; a default port is left blank. */
    fun split(base: String): Parts {
        val text = base.trim()
        val https = text.startsWith("https://", true)
        val rest = text.replace(SCHEME, "")
        if (rest.isEmpty()) return Parts(https, "", "")
        val uri = runCatching { URI((if (https) "https://" else "http://") + rest) }.getOrNull()
        if (uri?.host == null) return Parts(https, rest, "")
        val port = if (uri.port == -1 || uri.port == (if (https) 443 else 80)) "" else uri.port.toString()
        return Parts(https, uri.host + uri.rawPath.orEmpty().trimEnd('/'), port)
    }
    /** A scheme typed or pasted into the host field: the scheme it names (null for none) and the rest. */
    fun pastedScheme(host: String): Pair<Boolean?, String> {
        val found = SCHEME.find(host) ?: return null to host
        return when (found.groupValues[1].lowercase()) {
            "http" -> false to host.substring(found.range.last + 1)
            "https" -> true to host.substring(found.range.last + 1)
            else -> null to host
        }
    }
    /** The address the parts name, before MediaServerAccount.normalize; fixups records what was taken apart. */
    fun compose(https: Boolean, host: String, port: String, fixups: MutableList<String> = ArrayList()): String {
        // Full-width colon and slash come from a system IME left in Chinese.
        var rest = host.trim().replace('：', ':').replace('／', '/')
        var secure = https
        pastedScheme(rest).let { (scheme, after) ->
            if (scheme != null) { secure = scheme; rest = after; fixups.add("host_scheme") }
            else mediaRequire(!SCHEME.containsMatchIn(rest), "Invalid server address") // ftp:// and the like
        }
        rest = rest.trim()
        mediaRequire(rest.isNotEmpty() && rest.none { it.isWhitespace() }, "Invalid server address")
        val cut = rest.indexOfAny(charArrayOf('/', '?', '#')).let { if (it < 0) rest.length else it }
        var authority = rest.substring(0, cut)
        val path = rest.substring(cut)
        var number = port.trim()
        val inline = Regex("""^(\[[^\]]*]|[^:\[\]]*):(\d*)$""").matchEntire(authority)
        if (inline != null) {
            authority = inline.groupValues[1]
            if (inline.groupValues[2].isNotEmpty()) { number = inline.groupValues[2]; fixups.add("host_port") }
        } else if (authority.count { it == ':' } >= 2 && !authority.startsWith("[")) authority = "[$authority]" // bare IPv6
        mediaRequire(authority.isNotEmpty(), "Invalid server address")
        if (number.isNotEmpty()) mediaRequire(number.length <= 5 && number.all { it in '0'..'9' } && number.toInt() in 1..65535, "Invalid port")
        return (if (secure) "https://" else "http://") + authority + (if (number.isEmpty()) "" else ":$number") + path
    }
    fun normalize(https: Boolean, host: String, port: String, provider: String): Pair<String, MediaServerAddress> {
        val fixups = ArrayList<String>()
        val raw = compose(https, host, port, fixups)
        val address = MediaServerAccount.normalize(raw, provider, defaultPorts = false)
        return raw to address.copy(fixups = fixups + address.fixups)
    }
}

internal object MediaLibraryUri {
    private val serverId = Regex("[A-Za-z0-9-]{1,64}")
    // Item IDs are path segments and cover cache filenames. The server ID is a URI host.
    // 64 was enough for every known server; one server's folder items were refused for something about their ids.
    internal const val ITEM_PATTERN = "[A-Za-z0-9_-]{1,128}"
    private val plainItemId = Regex(ITEM_PATTERN)
    private const val WRAPPED = "id64-"
    private const val WRAPPED_BYTES = 1024
    private val wrappedItemId = Regex("$WRAPPED[A-Za-z0-9_-]{2,1366}")
    const val SOURCE_MAX = 512
    fun validServerId(id: String) = serverId.matches(id)
    fun validItemId(id: String) = plainItemId.matches(id) || wrappedItemId.matches(id)
    /** a NAS's own Emby-compatible server may name an item with anything, such as its file's path.
     * An id outside the safe set travels through the app as a prefix and base64url, which fits every rule an
     * ordinary id meets, and only [serverItemId] turns it back, when a request is built. A path that steps
     * upwards names something other than the listed item and stays refused. */
    fun wrapItemId(raw: String): String {
        if (plainItemId.matches(raw) && !raw.startsWith(WRAPPED)) return raw
        val bytes = raw.toByteArray(Charsets.UTF_8)
        mediaRequire(raw.isNotBlank() && raw.split('/', '\\').none { it == "." || it == ".." } && raw.none { it.isISOControl() } &&
            bytes.size <= WRAPPED_BYTES && String(bytes, Charsets.UTF_8) == raw, "Invalid media identity")
        return WRAPPED + java.util.Base64.getUrlEncoder().withoutPadding().encodeToString(bytes)
    }
    fun serverItemId(id: String): String {
        mediaRequire(validItemId(id), "Invalid media identity")
        if (!id.startsWith(WRAPPED)) return id
        val raw = try { String(java.util.Base64.getUrlDecoder().decode(id.removePrefix(WRAPPED)), Charsets.UTF_8) }
            catch (_: IllegalArgumentException) { throw MediaServerFailure("Invalid media identity") }
        mediaRequire(wrapItemId(raw) == id, "Invalid media identity")
        return raw
    }
    /** A cover's file name: a wrapped id can be longer than a file name may be. */
    fun fileStem(id: String): String = if (id.length <= 128) id else "long-" +
        java.security.MessageDigest.getInstance("SHA-256").digest(id.toByteArray()).joinToString("") { "%02x".format(it) }

    fun photo(server: String, id: String): String {
        mediaRequire(validServerId(server) && validItemId(id))
        return "medialib://$server/photo/$id"
    }
    fun isPhoto(value: String): Boolean = value.startsWith("medialib://") &&
        runCatching { URI(value).path.orEmpty().startsWith("/photo/") }.getOrDefault(false)
    fun photoIdentity(value: String): Pair<String, String> {
        val u = try { URI(value) } catch (_: Exception) { throw MediaServerFailure("Invalid media identity") }
        val id = u.path.orEmpty().removePrefix("/photo/")
        mediaRequire(u.host != null && photo(u.host, id) == value, "Invalid media identity")
        return u.host to id
    }
    fun scene(server: String, id: String, sourceId: String = ""): String {
        mediaRequire(validServerId(server) && validItemId(id))
        mediaRequire(sourceId.length <= SOURCE_MAX && sourceId.none { it.isISOControl() }, "Invalid media identity")
        return "medialib://$server/scene/$id" + if (sourceId.isEmpty()) "" else "?" + mediaQuery(mapOf("source" to sourceId))
    }
    fun parse(value: String): Pair<String, String> = identity(value).let { it.first to it.second }
    fun identity(value: String): Triple<String, String, String> {
        val u = try { URI(value) } catch (_: Exception) { throw MediaServerFailure("Invalid media identity") }
        val id = u.path.orEmpty().removePrefix("/scene/")
        val source = try {
            if (u.rawQuery == null) "" else {
                mediaRequire(u.rawQuery.startsWith("source="), "Invalid media identity")
                java.net.URLDecoder.decode(u.rawQuery.removePrefix("source="), "UTF-8")
            }
        } catch (_: Exception) { throw MediaServerFailure("Invalid media identity") }
        mediaRequire(u.scheme == "medialib" && u.port == -1 && u.rawUserInfo == null && u.fragment == null &&
            u.host != null && scene(u.host, id, source) == value, "Invalid media identity")
        return Triple(u.host, id, source)
    }
}

internal fun mediaId(id: String): String {
    mediaRequire(MediaLibraryUri.validItemId(id), "Invalid media identity")
    return id
}

/** Only map local data here. HTTP, envelope validation and direct item actions must still fail strictly. */
internal fun JSONArray.mediaRows(idKey: String, convert: (JSONObject) -> JSONObject?): List<JSONObject> =
    (0 until length()).mapNotNull { index ->
        val row = optJSONObject(index) ?: return@mapNotNull null
        val id = row.opt(idKey)
        if (id !is String && id !is Number) return@mapNotNull null
        try { convert(row) }
        catch (_: org.json.JSONException) { null }
        catch (e: MediaServerFailure) { if (e.code == "Invalid media identity") null else throw e }
    }

internal fun JSONArray.mediaPage(total: Int, page: Int, idKey: String, convert: (JSONObject) -> JSONObject): JSONObject {
    val entries = mediaRows(idKey, convert)
    val skipped = length() - entries.size
    // A wholly unreadable response should remain distinguishable from an empty directory.
    if (length() > 0 && entries.isEmpty()) throw MediaServerFailure("Invalid server response", serverDetail = idCheck(idKey).toString())
    val result = JSONObject().put("entries", JSONArray(entries)).put("total", total).put("page", page)
        .put("skipped", skipped)
    // Also without a skipped row when an id had to be wrapped, so a log shows which servers use such ids.
    val check = idCheck(idKey)
    if (skipped > 0 || check.getInt("long") + check.getInt("chars") > 0) result.put("id_check", check)
    return result
}

private val plainCharacters = Regex("[A-Za-z0-9_-]+")
/** What the ids of a page look like, in numbers only: how many are missing, longer than the plain
 * limit, or hold a character outside the safe set, and the longest id's length. Never an id itself.
 * An Emby server's long or unusual ids are wrapped; elsewhere such a row is skipped. */
internal fun JSONArray.idCheck(idKey: String): JSONObject {
    var missing = 0; var long = 0; var chars = 0; var longest = 0
    for (index in 0 until length()) {
        val id = optJSONObject(index)?.opt(idKey)
        if (id !is String && id !is Number) { missing++; continue }
        val text = id.toString()
        longest = maxOf(longest, text.length)
        if (!text.matches(plainCharacters)) chars++
        else if (text.length > 128) long++
    }
    return JSONObject().put("rows", length()).put("missing", missing).put("long", long).put("chars", chars)
        .put("longest", longest)
}

/** A request scope; close disconnects live calls as well as preventing late requests. */
internal class MediaServerHttp(private val account: MediaServerAccount,
    private val connectTimeoutMs: Int = 10000, @Volatile internal var readTimeoutMs: Int = 15000,
    private val policy: ProxyPolicy = NetworkProxy.playback) : Closeable {
    private val live = ConcurrentHashMap.newKeySet<HttpURLConnection>()
    @Volatile private var closed = false
    fun open(uri: URI, range: String? = null, json: JSONObject? = null,
        method: String = if (json == null) "GET" else "POST", accept: String? = null,
        form: String? = null, errorDetail: Boolean = false): HttpURLConnection =
        request(uri, range, json, method, accept, allowMediaRedirect = false, form = form, errorDetail = errorDetail)

    fun openVideo(uri: URI, range: String): HttpURLConnection =
        request(uri, range, null, "GET", null, allowMediaRedirect = account.provider in setOf("emby", "jellyfin", "fnos"))

    private fun request(uri: URI, range: String?, json: JSONObject?, method: String,
        accept: String?, allowMediaRedirect: Boolean, form: String? = null, errorDetail: Boolean = false): HttpURLConnection {
        mediaRequire(method in setOf("GET", "POST", "DELETE") || (account.provider == "komga" && (
            (method == "PUT" && uri.path.endsWith("/progression")) ||
            (method == "PATCH" && uri == account.endpoint("api/v1/client-settings/user") && json != null)
        )), "Invalid server request")
        mediaRequire(account.accepts(uri), "Media address differs from server")
        var target = uri
        var sendServerCredentials = true
        repeat(6) { redirects ->
            mediaRequire(!closed && !Thread.currentThread().isInterrupted, "Request cancelled")
            val session = if (account.provider == "komga") KomgaSessions.get(account) else null
            val c = policy.openConnection(target.toURL())
            synchronized(this) {
                if (closed) { c.disconnect(); throw MediaServerFailure("Request cancelled") }
                live.add(c)
            }
            try {
                c.connectTimeout = connectTimeoutMs; c.readTimeout = readTimeoutMs; c.instanceFollowRedirects = false; c.useCaches = false
                c.setRequestProperty("Accept-Encoding", "identity")
                if (sendServerCredentials) when (account.provider) {
                    "komga" -> KomgaSessions.authorize(account, c, session)
                    "plex" -> {
                        c.setRequestProperty("Accept", "application/json")
                        c.setRequestProperty("X-Plex-Product", "Thru3D")
                        c.setRequestProperty("X-Plex-Version", "0.5.0")
                        c.setRequestProperty("X-Plex-Platform", "Android")
                        c.setRequestProperty("X-Plex-Device", "VR headset")
                        c.setRequestProperty("X-Plex-Client-Identifier", account.id)
                        if (account.key.isNotEmpty()) c.setRequestProperty("X-Plex-Token", account.key)
                    }
                    "stash" -> if (account.key.isNotEmpty()) c.setRequestProperty("ApiKey", account.key)
                    "emby", "jellyfin", "fnos" -> {
                        val scheme = if (account.provider == "emby") "Emby" else "MediaBrowser"
                        var authorization = "$scheme Client=\"${account.clientName()}\", Device=\"VR headset\", DeviceId=\"${account.id}\", Version=\"0.2\""
                        if (account.key.isNotEmpty()) {
                            // Jellyfin 12 disables legacy token headers; keep its token in the MediaBrowser header.
                            if (account.provider != "emby") authorization += ", Token=\"${account.key}\""
                            else c.setRequestProperty("X-Emby-Token", account.key)
                        }
                        c.setRequestProperty(if (account.provider == "fnos") "X-Emby-Authorization" else "Authorization", authorization)
                        // A NAS's own Emby-compatible server answered sign-in with 400. Such servers tend to
                        // read only the older header that most third-party apps still send; Emby itself reads either.
                        if (account.provider == "emby")
                            c.setRequestProperty("X-Emby-Authorization", "MediaBrowser" + authorization.removePrefix("Emby"))
                    }
                    "xbvr" -> if (account.username.isNotEmpty()) c.setRequestProperty("Authorization", "Basic " +
                        java.util.Base64.getEncoder().encodeToString("${account.username}:${account.key}".toByteArray(Charsets.UTF_8)))
                    else -> throw MediaServerFailure("Unsupported server")
                }
                if (accept != null) c.setRequestProperty("Accept", accept)
                if (range != null) c.setRequestProperty("Range", range)
                c.requestMethod = method
                if (json != null) {
                    c.doOutput = true
                    c.setRequestProperty("Content-Type", "application/json")
                    val bytes = json.toString().toByteArray(Charsets.UTF_8)
                    c.setFixedLengthStreamingMode(bytes.size)
                    c.outputStream.use { it.write(bytes) }
                } else if (form != null) {
                    c.doOutput = true
                    c.setRequestProperty("Content-Type", "application/x-www-form-urlencoded")
                    val bytes = form.toByteArray(Charsets.UTF_8)
                    c.setFixedLengthStreamingMode(bytes.size)
                    c.outputStream.use { it.write(bytes) }
                }
                val status = c.responseCode
                if (account.provider == "komga") {
                    if (status == 401 && session != null && redirects == 0) {
                        KomgaSessions.expire(account, session)
                        release(c)
                        return@repeat
                    }
                    if (status in 200..299) KomgaSessions.remember(account, c)
                    if (status == 403) throw MediaServerFailure("Book access denied", status)
                }
                if (status in setOf(301, 302, 303, 307, 308)) {
                    val next = c.getHeaderField("Location")?.let { redirectTarget(target, it) }?.let {
                        // A fragment is never sent, so it does not make a video address different.
                        if (allowMediaRedirect && it.rawFragment != null) URI(it.toString().substringBefore('#')) else it
                    }
                    fun refused(code: String) = MediaServerFailure(code, status,
                        redirect = if (next == null) "" else redirectKind(redirects + 1, uri, next), redirectHost = MediaServerConnectTrace.hostKind(next?.host))
                    // Do not replay POST credentials through ambiguous redirect semantics.
                    if (method != "GET" || json != null || form != null) throw refused("Check server address")
                    if (next == null) throw refused("Invalid server response")
                    if (!sendServerCredentials || !account.accepts(next)) {
                        if (!allowMediaRedirect || next.scheme !in setOf("http", "https") || next.host.isNullOrEmpty() ||
                            next.port !in -1..65535 || next.rawUserInfo != null) {
                            throw refused("Media address differs from server")
                        }
                        // Once off-origin, no later hop in the chain can reattach the account headers. That is also
                        // why plain http is fine here: storage links often are, and carry no account.
                        sendServerCredentials = false
                    }
                    target = next; release(c)
                } else {
                    val redirect = redirectKind(redirects, uri, target)
                    // A storage host's refusal says nothing about the account's sign-in.
                    // fnOS answered PlaybackInfo with 400. Only for that question: the rest is not made safe to log.
                    val asked = errorDetail || status == 400 && uri.path.orEmpty().endsWith("/PlaybackInfo")
                    val said = if (asked && status !in 200..299) refusal(c) else null
                    val detail = said?.let { "${it.first} ${it.second}".trim() }.orEmpty()
                    val message = if (status == 403 && sendServerCredentials && said != null) refusalMessage(said.first, said.second) else ""
                    if (message.isNotEmpty()) throw MediaServerFailure("Server refused access", status, redirect = redirect,
                        serverDetail = detail, serverMessage = message)
                    if (status == 401 || status == 403) throw MediaServerFailure(
                        if (sendServerCredentials) "Server authentication required" else "Remote media access denied", status, redirect = redirect, serverDetail = detail)
                    if (status !in 200..299) throw MediaServerFailure(
                        if (sendServerCredentials) "Server request failed" else "Remote media unavailable", status, redirect = redirect, serverDetail = detail)
                    return c
                }
            } catch (e: Exception) {
                release(c)
                throw when {
                    e is MediaServerFailure -> e
                    sendServerCredentials -> MediaServerFailure("Server unavailable", transportError = e.javaClass.simpleName)
                    // the server sent the video to another host and that host never answered.
                    // Say which kind of host and how reaching it failed, never the address.
                    else -> RemoteMediaHttp.transportFailure(e).let { MediaServerFailure(it.code, transportError = it.transportError,
                        redirect = redirectKind(redirects, uri, target), redirectHost = MediaServerConnectTrace.hostKind(target.host)) }
                }
            }
        }
        throw MediaServerFailure("Too many redirects")
    }
    /** The type and first bytes of a refusal's body, raw; the caller redacts it before it is kept. */
    private fun refusal(c: HttpURLConnection): Pair<String, String> = runCatching {
        val type = c.contentType.orEmpty().substringBefore(';').trim().take(48)
        val head = c.errorStream?.use { stream ->
            val buffer = ByteArray(512); var size = 0
            while (size < buffer.size) { val n = stream.read(buffer, size, buffer.size - size); if (n < 0) break; size += n }
            String(buffer, 0, size, Charsets.UTF_8)
        }.orEmpty()
        type to head
    }.getOrDefault("" to "")
    fun bytes(uri: URI, limit: Int, json: JSONObject? = null, textSubtitle: Boolean = false,
        method: String = if (json == null) "GET" else "POST", form: String? = null,
        errorDetail: Boolean = false): ByteArray {
        return body(open(uri, json = json, method = method, form = form, errorDetail = errorDetail), limit, textSubtitle)
    }
    /** A poster's bytes. An Emby-compatible server may answer with the address it got the picture from; like a video's,
     * it is followed without the account headers. */
    fun picture(uri: URI, limit: Int): ByteArray = body(request(uri, null, null, "GET", null,
        allowMediaRedirect = account.provider in setOf("emby", "jellyfin", "fnos")), limit)
    private fun body(c: HttpURLConnection, limit: Int, textSubtitle: Boolean = false): ByteArray {
        try {
            mediaRequire(c.contentLengthLong <= limit, "Server response too large")
            if (textSubtitle) {
                val type = c.contentType.orEmpty().lowercase()
                mediaRequire(!type.contains("html") && !type.contains("json"), "Invalid subtitle response")
            }
            return c.inputStream.use { stream ->
                val result = java.io.ByteArrayOutputStream()
                val buffer = ByteArray(16384)
                while (true) {
                    val n = stream.read(buffer); if (n < 0) break
                    mediaRequire(result.size() + n <= limit, "Server response too large")
                    result.write(buffer, 0, n)
                }
                result.toByteArray()
            }
        } finally { release(c) }
    }
    fun release(c: HttpURLConnection) { live.remove(c); c.disconnect() }
    override fun close() { synchronized(this) { closed = true }; java.util.ArrayList(live).forEach(::release) }
}

internal interface MediaLibraryClient {
    fun folderArtwork(id: String): JSONObject = throw MediaServerFailure("Server query unsupported")
    fun capabilities(): JSONObject = MediaLibraryPresentation.capabilities()
    fun home(request: JSONObject): JSONObject = MediaLibraryPresentation.home(this, request)
    fun favorite(request: JSONObject): JSONObject = throw MediaServerFailure("Server query unsupported")
    fun deleteFile(request: JSONObject): JSONObject = throw MediaServerFailure("File deletion unavailable for this source")
    fun probe(): String
    fun browse(request: JSONObject): JSONObject
    fun candidates(request: JSONObject): JSONObject
    fun detail(id: String): JSONObject
    fun cover(id: String): URI
    fun image(id: String, type: String, index: Int, tag: String, width: Int, original: Boolean = false): URI {
        mediaRequire(type == "Primary" && index == 0, "Cover unavailable")
        mediaRequire(tag.length <= 256 && width in 64..1024, "Invalid server request")
        return cover(id)
    }
    /** Reads one picture; [read] fetches and decodes an address. A client may offer a second address for the same one. */
    fun <T> readImage(id: String, type: String, index: Int, tag: String, width: Int, read: (URI) -> T): T =
        read(image(id, type, index, tag, width))
    fun coverFallback(id: String): MediaCover? = null
    /** One seek-bar still for a position, from stills the server prepared in advance. */
    fun preview(request: JSONObject): JSONObject = MediaServerPreview.unavailable()
    fun photo(id: String): MediaStreamLink = throw MediaServerFailure("Photo unavailable")
    fun stream(id: String): MediaStreamLink
    fun stream(id: String, sourceId: String): MediaStreamLink {
        mediaRequire(sourceId.isEmpty(), "Video unavailable")
        return stream(id)
    }
    /** The original called [name] in the same folder as item [id]; null when the server has none. */
    fun beside(id: String, name: String): MediaStreamLink? = null
    fun subtitles(id: String, stream: MediaStreamLink): List<MediaSubtitleLink> = stream.subtitles
    fun audio(id: String, stream: MediaStreamLink): List<MediaAudioLink> = stream.audio
}
internal data class MediaCover(val uri: URI, val x: Int, val y: Int, val width: Int, val height: Int)
internal fun mediaClient(account: MediaServerAccount, http: MediaServerHttp): MediaLibraryClient = when (account.provider) {
    "stash" -> StashClient(account, http)
    "emby", "jellyfin", "fnos" -> EmbyClient(account, http)
    "komga" -> KomgaClient(account, http)
    "xbvr" -> XbvrClient(account, http)
    "plex" -> PlexClient(account, http)
    else -> throw MediaServerFailure("Unsupported server")
}
internal class StashClient(private val account: MediaServerAccount, private val http: MediaServerHttp) : MediaLibraryClient {
    override fun capabilities(): JSONObject = MediaLibraryPresentation.landscapePages(MediaLibraryPresentation.capabilities(
        facets = listOf("tags", "performers", "studios"),
        filters = listOf("watched", "min_duration", "min_rating", "resolution"),
        excludes = listOf("tags", "performers", "studios"), tagMatchAll = true, descendants = true))
    fun query(query: String, variables: JSONObject = JSONObject()): JSONObject {
        val raw = http.bytes(account.endpoint("graphql"), 4 * 1024 * 1024,
            JSONObject().put("query", query).put("variables", variables))
        val body = try { JSONObject(String(raw, Charsets.UTF_8)) } catch (_: Exception) { throw MediaServerFailure("Invalid server response") }
        mediaRequire(body.optJSONArray("errors")?.length().let { it == null || it == 0 }, "Server query unsupported")
        return body.optJSONObject("data") ?: throw MediaServerFailure("Invalid server response")
    }
    override fun probe(): String {
        val data = query("query { version { version } findScenes(filter: {per_page: 1}) { count } }")
        return data.optJSONObject("version")?.optString("version", "") ?: ""
    }
    override fun browse(request: JSONObject): JSONObject {
        val vars = variables(request)
        val found = query("query Browse(\$page: FindFilterType, \$criteria: SceneFilterType) { findScenes(filter: \$page, scene_filter: \$criteria) { count scenes { $SUMMARY } } }", vars)
            .getJSONObject("findScenes")
        return found.getJSONArray("scenes").mediaPage(found.getInt("count"), vars.getJSONObject("page").getInt("page"), "id", ::summary)
    }
    override fun candidates(request: JSONObject): JSONObject {
        val kind = request.optString("kind", "tags")
        mediaRequire(kind in setOf("tags", "performers", "studios"))
        val method = mapOf("tags" to "findTags", "performers" to "findPerformers", "studios" to "findStudios").getValue(kind)
        val page = request.optInt("page", 1).coerceIn(1, 100000)
        val vars = JSONObject().put("filter", JSONObject().put("q", request.optString("q").take(200)).put("page", page)
            .put("per_page", 48).put("sort", "name").put("direction", "ASC"))
        val result = query("query Candidates(\$filter: FindFilterType) { $method(filter: \$filter) { count $kind { id name } } }", vars).getJSONObject(method)
        return JSONObject().put("entries", result.getJSONArray(kind)).put("total", result.getInt("count")).put("page", page)
    }
    fun rawScene(id: String): JSONObject {
        mediaId(id)
        return query("query Scene(\$id: ID!) { findScene(id: \$id) { $SUMMARY details tags { id name } performers { id name } scene_markers { id title seconds } paths { stream screenshot } } }",
            JSONObject().put("id", id)).optJSONObject("findScene") ?: throw MediaServerFailure("Video unavailable")
    }
    /** The detail page's own query. A Stash too old for the picture fields still gives the plain one. */
    private fun pictured(id: String): JSONObject = try {
        query("query Detail(\$id: ID!) { findScene(id: \$id) { $SUMMARY details tags { id name } performers { id name image_path } scene_markers { id title seconds screenshot } } }",
            JSONObject().put("id", mediaId(id))).optJSONObject("findScene") ?: throw MediaServerFailure("Video unavailable")
    } catch (error: MediaServerFailure) {
        if (error.code != "Server query unsupported" && error.httpStatus !in setOf(400, 422)) throw error
        rawScene(id)
    }
    override fun detail(id: String): JSONObject {
        val scene = pictured(id)
        val people = scene.optJSONArray("performers").records()
        val studio = scene.optJSONObject("studio")
        val result = summary(scene).put("description", scene.words("details").take(2000))
            .put("tags", scene.optJSONArray("tags") ?: JSONArray())
            // What the filters and the on-device favorites keep: no picture addresses.
            .put("performers", JSONArray(people.map { JSONObject().put("id", it.optString("id")).put("name", it.words("name")) }))
            .put("studios", JSONArray(listOfNotNull(studio)))
        result.put("backdrops", JSONArray().put(result.getJSONObject("cover_image")))
        result.put("actors", JSONArray(people.map { person ->
            val face = person.words("image_path")
            JSONObject().put("id", person.optString("id")).put("name", person.words("name")).apply {
                // Stash marks its own silhouette with this; the initial on the card says more.
                if (face.isNotBlank() && !face.contains("default=true"))
                    put("cover_image", MediaLibraryPresentation.image(person.optString("id"), "Performer", 0, Integer.toHexString(face.hashCode())))
                put("has_cover", has("cover_image"))
            }
        }))
        val markers = JSONArray()
        for (m in scene.optJSONArray("scene_markers").records().take(500)) {
            val seconds = m.optDouble("seconds", -1.0); val number = m.optString("id").toIntOrNull()
            if (seconds.isFinite() && seconds >= 0 && seconds <= 2147483) markers.put(JSONObject().put("title", m.words("title").take(150)).put("position_ms", (seconds * 1000).toLong()).apply {
                if (number != null && m.words("screenshot").isNotBlank()) put("image", MediaLibraryPresentation.image(result.getString("id"), "Chapter", number, result.optString("updated")))
            })
        }
        return result.put("markers", markers)
    }
    private fun summary(scene: JSONObject): JSONObject {
        val files = scene.optJSONArray("files") ?: JSONArray()
        // Keep all names; only an unambiguous single file is used to infer projection.
        val file = if (files.length() == 1) files.getJSONObject(0) else JSONObject()
        val id = mediaId(scene.getString("id"))
        return MediaLibraryPresentation.still(JSONObject(), id, scene.words("updated_at")).put("id", id).put("uri", MediaLibraryUri.scene(account.id, id))
            .put("title", scene.words("title").take(256).ifBlank { file.optString("basename", "Video") })
            .put("year", scene.words("date").take(4).toIntOrNull() ?: 0)
            .put("basename", file.optString("basename")).put("duration_ms", (file.optDouble("duration", 0.0) * 1000).toLong().coerceAtLeast(0))
            .put("width", file.optInt("width")).put("height", file.optInt("height"))
            .put("rating", scene.optInt("rating100")).put("studio", scene.optJSONObject("studio") ?: JSONObject())
            .put("updated", scene.optString("updated_at")).put("kind", "video")
    }
    override fun cover(id: String): URI {
        val link = rawScene(id).getJSONObject("paths").optString("screenshot")
        mediaRequire(link.isNotBlank(), "Cover unavailable")
        return account.endpoint("").resolve(link)
    }
    override fun image(id: String, type: String, index: Int, tag: String, width: Int, original: Boolean): URI {
        mediaRequire(tag.length <= 256 && width in 64..1024 && index >= 0, "Invalid server request")
        if (type in setOf("Primary", "Thumb")) { mediaRequire(index == 0, "Cover unavailable"); return cover(id) }
        val which = JSONObject().put("id", mediaId(id))
        val link = when (type) {
            "Performer" -> query("query Face(\$id: ID!) { findPerformer(id: \$id) { image_path } }", which)
                .optJSONObject("findPerformer")?.words("image_path")
            "Chapter" -> query("query Stills(\$id: ID!) { findScene(id: \$id) { scene_markers { id screenshot } } }", which)
                .optJSONObject("findScene")?.optJSONArray("scene_markers").records().firstOrNull { it.optString("id") == index.toString() }?.words("screenshot")
            else -> null
        }.orEmpty()
        mediaRequire(link.isNotBlank(), "Cover unavailable")
        return account.endpoint("").resolve(link)
    }
    override fun <T> readImage(id: String, type: String, index: Int, tag: String, width: Int, read: (URI) -> T): T {
        val address = image(id, type, index, tag, width)
        // For a marker still nobody generated, Stash answers with a PNG that says so; its real stills are JPEG.
        if (type == "Chapter") {
            val answer = http.open(address)
            val drawn = try { answer.contentType.orEmpty().startsWith("image/png", true) } finally { http.release(answer) }
            mediaRequire(!drawn, "Cover unavailable")
        }
        return read(address)
    }
    override fun coverFallback(id: String): MediaCover? {
        mediaId(id)
        val paths = query("query Cover(\$id: ID!) { findScene(id: \$id) { paths { vtt } } }", JSONObject().put("id", id))
            .optJSONObject("findScene")?.optJSONObject("paths") ?: return null
        val link = paths.optString("vtt")
        if (link.isBlank()) return null
        val vtt = account.endpoint("").resolve(link)
        return spriteCover(vtt, String(http.bytes(vtt, 512 * 1024), Charsets.UTF_8))
    }
    override fun stream(id: String): MediaStreamLink {
        val data = rawScene(id)
        val link = account.endpoint("").resolve(data.getJSONObject("paths").getString("stream"))
        mediaRequire(link.path.endsWith("/stream"), "Original stream unavailable")
        val files = data.getJSONArray("files")
        mediaRequire(files.length() > 0, "Video unavailable")
        return MediaStreamLink(link, data.optString("updated_at") + files.toString(), basename = files.getJSONObject(0).optString("basename"))
    }
    override fun audio(id: String, stream: MediaStreamLink): List<MediaAudioLink> {
        mediaId(id)
        if (stream.basename.isBlank()) return emptyList()
        // Only consume audio endpoints the server advertises. A sibling disk path is not a URL.
        val scene = query("query CompanionAudio(\$id: ID!) { findScene(id: \$id) { sceneStreams { url label mime_type } } }",
            JSONObject().put("id", id)).optJSONObject("findScene") ?: return emptyList()
        val candidates = (scene.optJSONArray("sceneStreams") ?: JSONArray()).objects().mapNotNull { endpoint ->
            val url = runCatching { account.endpoint("").resolve(endpoint.getString("url")) }.getOrNull() ?: return@mapNotNull null
            if (!account.accepts(url)) return@mapNotNull null
            val label = endpoint.optString("label")
            val name = if (label.endsWith(".m4a", true)) label else url.path.substringAfterLast('/')
            if (!name.endsWith(".m4a", true)) return@mapNotNull null
            name to url
        }.toMap()
        return SidecarAudio.select(stream.basename, candidates.keys).map { name ->
            MediaAudioLink(candidates.getValue(name), stream.identity + ":audio:" + name, SidecarAudio.title(stream.basename, name))
        }
    }
    override fun subtitles(id: String, stream: MediaStreamLink): List<MediaSubtitleLink> {
        mediaId(id)
        val scene = query("query Captions(\$id: ID!) { findScene(id: \$id) { captions { language_code caption_type } paths { caption } } }",
            JSONObject().put("id", id)).optJSONObject("findScene") ?: return emptyList()
        val path = scene.optJSONObject("paths")?.optString("caption").orEmpty()
        if (path.isBlank()) return emptyList()
        val origin = account.endpoint("").resolve(path)
        mediaRequire(account.accepts(origin), "Media address differs from server")
        return (scene.optJSONArray("captions") ?: JSONArray()).objects().mapNotNull { caption ->
            val type = caption.optString("caption_type").lowercase()
            val language = caption.optString("language_code")
            if (type !in setOf("srt", "vtt") || language.length > 80) return@mapNotNull null
            // Signed Stash caption URLs already contain a query. Preserve it when adding lang/type.
            val base = origin.toASCIIString()
            val query = mediaQuery(mapOf("lang" to language, "type" to type))
            MediaSubtitleLink(URI(base + (if (origin.rawQuery == null) "?" else "&") + query),
                (language.ifBlank { "Subtitles" } + " · " + type.uppercase()).take(150), "vtt")
        }.distinctBy { it.url }.take(8)
    }
    companion object {
        internal fun spriteCover(vtt: URI, text: String): MediaCover? {
            val cue = text.lineSequence().map { it.trim() }.firstOrNull { it.contains("#xywh=") } ?: return null
            val parts = cue.substringAfter("#xywh=").split(',').map { it.toIntOrNull() ?: return null }
            if (parts.size != 4 || parts[0] !in 0..32767 || parts[1] !in 0..32767 || parts[2] !in 1..32768 || parts[3] !in 1..32768) return null
            val uri = runCatching { vtt.resolve(cue.substringBefore('#')) }.getOrNull() ?: return null
            return MediaCover(uri, parts[0], parts[1], parts[2], parts[3])
        }
        /** Android reads a JSON null as the word "null". */
        private fun JSONObject.words(key: String): String = if (isNull(key)) "" else optString(key)
        private const val SUMMARY = "id title date updated_at rating100 studio { id name } files { id basename width height duration size }"
        fun variables(request: JSONObject): JSONObject {
            val filter = JSONObject().put("page", request.optInt("page", 1).coerceIn(1, 100000)).put("per_page", 48)
                .put("q", request.optString("q").take(200)).put("sort", request.optString("sort", "created_at").let {
                    if (it in setOf("created_at", "title", "date", "duration", "rating100")) it else "created_at"
                }).put("direction", if (request.optString("direction") == "ASC") "ASC" else "DESC")
            val criteria = JSONObject()
            for (kind in listOf("tags", "performers", "studios")) {
                fun ids(key: String): List<String> { val a = request.optJSONArray(key) ?: return emptyList()
                    mediaRequire(a.length() <= 100)
                    return (0 until a.length()).map { a.getString(it) }.distinct().onEach { mediaRequire(it.matches(Regex("[0-9]{1,20}"))) }
                }
                val include = ids(kind); val exclude = ids("exclude_$kind").filterNot { it in include }
                if (include.isNotEmpty() || exclude.isNotEmpty()) {
                    val c = JSONObject().put("value", JSONArray(include)).put("excludes", JSONArray(exclude))
                        .put("modifier", if (kind == "tags" && request.optBoolean("all_tags", true)) "INCLUDES_ALL" else "INCLUDES")
                    if (kind != "performers") c.put("depth", if (request.optBoolean("descendants")) -1 else 0)
                    // An exclusion-only query must not depend on the empty-INCLUDES interpretation.
                    if (include.isEmpty()) { c.put("value", JSONArray(exclude)).put("modifier", "EXCLUDES"); c.remove("excludes") }
                    criteria.put(kind, c)
                }
            }
            if (request.has("watched")) criteria.put("play_count", JSONObject().put("value", 0).put("modifier", if (request.optBoolean("watched")) "GREATER_THAN" else "EQUALS"))
            for ((key, remote) in listOf("min_duration" to "duration", "min_rating" to "rating100")) {
                val value = request.optInt(key, 0)
                if (value > 0) criteria.put(remote, JSONObject().put("value", value - 1).put("modifier", "GREATER_THAN"))
            }
            val resolution = request.optString("resolution")
            if (resolution in setOf("FOUR_K", "FIVE_K", "SIX_K", "SEVEN_K", "EIGHT_K", "FULL_HD"))
                criteria.put("resolution", JSONObject().put("value", resolution).put("modifier", "EQUALS"))
            return JSONObject().put("page", filter).put("criteria", criteria)
        }
    }
}
