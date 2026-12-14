package org.vrpassthroughplayer.plugin

import org.json.JSONObject
import java.net.URI
import java.net.URLDecoder
import java.util.UUID

/** One sign-in panel only. No JavaScript bridge, DOM scraping or page supplied
 * callback URLs. The user explicitly accepts the account with Finish sign-in.
 * Only a successful read of the personal cloud root can commit this candidate. */
internal class CloudWebSession(private val provider: String) {
    private val bitqiu = provider == CloudDrive.BITQIU
    private val origin = if (bitqiu) "https://pan.bitqiu.com" else "https://yun.139.com"
    val start = if (bitqiu) "$origin/st-login" else "$origin/w/"
    val cookieUrl = if (bitqiu) "$origin/user/getInfo" else start
    private var platform = UUID.randomUUID().toString()
    private var mobileSession: String? = null
    private var onDrive = false
    private var closed = false

    init { require(CloudDrive.isWebSession(provider)) }

    private fun atDrive(value: String): Boolean {
        if (!CloudWebNavigation.allowed(value, provider, true)) return false
        return URI(value).host == origin.removePrefix("https://")
    }

    @Synchronized fun navigation(value: String) {
        onDrive = !closed && atDrive(value)
        mobileSession = null
    }

    // WebView calls this on its network thread. Only the drive's own read-only
    // request is eligible. Never process a sign-in form, password or SMS code.
    @Synchronized fun driveRequest(value: String, method: String, headers: Map<String, String>) {
        if (closed || !onDrive || method != "POST" || !CloudWebNavigation.allowed(value, provider, false)) return
        val uri = runCatching { URI(value) }.getOrNull() ?: return
        fun header(key: String) = headers.entries.firstOrNull { it.key.equals(key, true) }?.value
        if (header("Origin")?.let { it != origin } == true) return
        if (header("Referer")?.let { !atDrive(it) } == true) return
        if (bitqiu) {
            if (atDrive(value) && uri.rawPath in listOf("/user/getInfo", "/apiToken/cfi/fs/resources/pages")) {
                header("User-Platform")?.takeIf { it.length in 1..128 && it.all { ch -> ch.code in 33..126 } }
                    ?.let { platform = it }
            }
        } else if (uri.rawPath == "/hcy/file/list" && PERSONAL.matches(uri.host.orEmpty())) {
            mobileSession = basic(header("Authorization").orEmpty())
        }
    }

    @Synchronized fun finish(page: String, cookies: String, userAgent: String): JSONObject? {
        if (closed || !onDrive || !atDrive(page)) return null
        if (bitqiu) {
            if (cookies.length !in 1..16384 || !cookies.all { it.code in 32..126 } ||
                cookies.split(';').any { '=' !in it || it.substringBefore('=').trim().isEmpty() } ||
                userAgent.length !in 1..512 || !userAgent.all { it.code in 32..126 }) return null
            return JSONObject().put("cookie", cookies).put("user_agent", userAgent).put("user_platform", platform)
        }
        // Some WebView versions omit authorization headers in request callbacks.
        // Only accept the same drive's named authorization cookie as fallback.
        val token = mobileSession ?: cookieAuthorization(cookies) ?: return null
        return JSONObject().put("authorization", token)
    }

    @Synchronized fun close() {
        closed = true
        mobileSession = null
        onDrive = false
        platform = ""
    }

    private fun basic(value: String): String? {
        if (value.length !in 7..16390 || !value.startsWith("Basic ", true)) return null
        return value.substring(6).takeIf { BASE64.matches(it) }
    }

    private fun cookieAuthorization(cookies: String): String? {
        if (cookies.length !in 1..32768 || cookies.any { it.code !in 32..126 }) return null
        val raw = cookies.split(';').singleOrNull {
            it.substringBefore('=').trim().equals("authorization", true)
        }?.substringAfter('=', "") ?: return null
        // URLDecoder normally turns a literal '+' in base64 into a space.
        val decoded = runCatching { URLDecoder.decode(raw.replace("+", "%2B"), "UTF-8") }.getOrNull() ?: return null
        return basic(decoded.removeSurrounding("\""))
    }

    companion object {
        private val PERSONAL = Regex("""personal(-[a-z0-9]+)*\.yun\.139\.com""")
        private val BASE64 = Regex("""[A-Za-z0-9+/]+={0,2}""")
    }
}
