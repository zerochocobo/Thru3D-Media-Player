package org.vrpassthroughplayer.plugin

import android.app.Activity
import android.content.Context
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.net.wifi.WifiManager
import android.os.SystemClock
import org.json.JSONArray
import org.json.JSONObject
import java.net.Inet4Address
import java.util.UUID
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicInteger

/** In-process account workflows, independent of Android windows and the Godot render loop.
 * A snapshot survives focus loss; cancelled sessions cannot commit late authentication results. */
internal class AccountManager(private val host: () -> Activity?) {
    private val hidden = CloudLibrary.hiddenSessions
    private val ids = AtomicInteger()
    private val connectSerials = AtomicInteger()
    private val worker = Executors.newFixedThreadPool(2) { Thread(it, "PlayerAccount") }
    @Volatile private var session: Session? = null
    @Volatile private var closed = false
    private fun context(): Context = host()?.applicationContext ?: error("Activity unavailable")

    private class Session(val id: Int, val kind: String, val provider: String, val accountId: String) : AccountSessionGuard() {
        val inputs = listOf("name", "base", "host", "port", "client", "username", "password", "sms").associateWith { AccountInput() }
        @Volatile var state = "form"
        var error = ""
        var errorCode = ""
        /** A media server's own words when it refused sign-in (MediaServerFailure.serverMessage). */
        var errorDetail = ""
        /** The media-server form's address switch; host and port are the other two parts (MediaServerAddressForm). */
        var https = false
        /** The user edited the port, so switching http/https no longer fills or clears it. */
        var portEdited = false
        var busy = false
        var revision = 0
        var old: MediaServerAccount? = null
        var savedWebDavLogin: JSONObject? = null
        var sms: Cloud115Auth.Result.Sms? = null
        var smsSent = false
        var nextSmsAt = 0L
        var challenge: Cloud115Auth.Challenge? = null
        var challengeVersion = 0
        var answer: Cloud115Auth.Answer? = null
        var retry = "password"
        var result = JSONObject()
        lateinit var privateAccess: Hidden115Sessions.Access
        var privateFolder = "/"
        var auth: Cloud115Auth? = null
        var thunder: ThunderAuth? = null
        @Volatile var http: MediaServerHttp? = null
        @Volatile var discovery: MediaServerDiscovery? = null
        /** The latest media-server sign-in attempt, for the form's diagnostics. */
        @Volatile var connect: MediaServerConnectTrace? = null
        var web: AccountWebLogin? = null
        @Volatile var plex: PlexAuth? = null
        var plexPin: PlexAuth.Pin? = null
        var plexExpiresAt = 0L
        val plexClientId = UUID.randomUUID().toString()
        var plexServers = emptyList<PlexAuth.Server>()
        var plexToken: String? = null
        fun value(key: String) = inputs.getValue(key).text()
        fun set(key: String, text: String) { inputs.getValue(key).clear(); inputs.getValue(key).append(text) }
    }

    @Synchronized fun open(kind: String, provider: String, accountId: String, raw: String): Int {
        if (closed || kind !in setOf("cloud", "server", "dav", "discover", "ps5") || raw.length > 4096) return -1
        if (kind == "cloud" && provider !in CloudDrive.PROVIDERS && !(BuildConfig.DEBUG && provider in CloudDrive.TRIAL_PROVIDERS) && !(provider == CloudDrive.P115 && accountId.isNotEmpty())) return -1
        if (kind == "server" && provider !in setOf("emby", "jellyfin", "fnos", "stash", "xbvr", "plex", "komga")) return -1
        cancel(session?.id ?: 0)
        val s = Session(ids.incrementAndGet(), kind, provider, accountId)
        session = s
        try {
            val app = context()
            val data = if (raw.isEmpty()) JSONObject() else JSONObject(raw)
            if (kind == "server") {
                s.old = if (accountId.isEmpty()) null else MediaServerStore.get(app, accountId)
                require(s.old == null || s.old!!.provider == provider)
                s.set("name", s.old?.name ?: data.optString("name", providerName(provider)))
                val parts = MediaServerAddressForm.split(s.old?.base ?: data.optString("base"))
                s.https = parts.https; s.set("host", parts.host)
                s.set("port", if (s.old == null && parts.host.isEmpty()) MediaServerAddressForm.usualPort(provider) else parts.port)
                s.set("username", s.old?.username ?: "")
                s.set("client", s.old?.client ?: "")
            } else if (kind == "cloud") {
                CloudLibrary.start(app)
                val all = CloudLibrary.accounts()
                val old = (0 until all.length()).map(all::getJSONObject).find { it.getString("id") == accountId }
                require(accountId.isEmpty() || old?.optString("provider") == provider)
                s.set("name", old?.getString("name") ?: if (CloudDrive.direct115(provider))
                    data.optString("name", CloudDrive.providerName(provider)) else CloudDrive.providerName(provider))
                s.auth = if (provider == CloudDrive.P115) Cloud115Auth() else null
                s.thunder = if (provider == CloudDrive.THUNDER) ThunderAuth() else null
                if (provider == CloudDrive.WEBDAV) {
                    val metadata = if (accountId.isEmpty()) JSONObject() else CloudLibrary.webDavMetadata(accountId)
                    s.set("base", metadata.optString("base", data.optString("base", "http://")))
                    s.set("username", metadata.optString("username", data.optString("username")))
                    s.savedWebDavLogin = metadata
                }
            }
            if (kind == "ps5") {
                require(provider == "psn")
                s.state = "web"
                lateinit var login: Ps5Login
                login = Ps5Login { code ->
                    task(s) {
                        val id = login.account(code)
                        // Save before reporting success: the headset can sleep before the next UI poll.
                        if (!Ps5Hosts.rememberAccount(app, id)) throw Ps5Login.RequestError("PSN-STORAGE")
                        commit(s) { s.result.put("ps5_id", id); s.state = "done" }
                    }
                }
                s.web = InAppWebLogin(host, provider, { false }, psn = login)
                s.web!!.open()
            }
            if (kind == "dav") task(s) { dav(s, app) }
            if (kind == "discover") task(s) { discover(s, app) }
        } catch (_: Exception) { s.error = "Account settings unavailable"; s.revision++ }
        return s.id
    }

    fun accounts(kind: String): String = try {
        val app = context()
        if (kind == "cloud") { CloudLibrary.start(app); CloudLibrary.accounts().toString() }
        else JSONArray().apply { MediaServerStore.accounts(app).forEach { put(it.json().put("username", it.username).put("has_password", it.key.isNotEmpty())) } }.toString()
    } catch (_: Exception) { "null" }

    fun snapshot(id: Int): String {
        val s = session?.takeIf { it.id == id && !it.cancelled } ?: return "{}"
        synchronized(s) {
            val pairingExpired = s.provider == "plex" && s.state == "plex_link" && s.plexToken == null &&
                s.plexPin != null && SystemClock.elapsedRealtime() >= s.plexExpiresAt
            val fields = JSONObject()
            for ((name, input) in s.inputs) fields.put(name, if (name in setOf("password", "sms")) "" else input.text())
            if (s.kind == "server") fields.put("base", serverBase(s, preview = true))
            val value = JSONObject().put("id", id).put("state", s.state).put("busy", s.busy)
                .put("error", if (pairingExpired) "Pairing code expired" else s.error).put("pairing_expired", pairingExpired)
                .put("revision", s.revision).put("fields", fields).put("password_length", s.inputs.getValue("password").length)
                .put("sms_length", s.inputs.getValue("sms").length).put("sms_sent", s.smsSent)
                .put("challenge_revision", s.challengeVersion)
                .put("sms_wait", ((s.nextSmsAt - SystemClock.elapsedRealtime() + 999) / 1000).coerceAtLeast(0))
                .put("has_password", (s.old?.key?.isNotEmpty() == true || RemoteWebDav.retainsSavedLogin(s.savedWebDavLogin, s.value("base"), s.value("username")))).put("result", s.result)
                .put("editing_account", s.accountId.isNotEmpty())
            if (s.errorCode.isNotEmpty()) value.put("error_code", s.errorCode)
            if (s.errorDetail.isNotEmpty()) value.put("error_detail", s.errorDetail)
            if (s.kind == "server") value.put("https", s.https).put("port_default", if (s.https) "443" else "80")
            s.connect?.let { value.put("connect", it.snapshot()) }
            s.challenge?.let { c ->
                value.put("prompt", android.util.Base64.encodeToString(c.prompt, android.util.Base64.NO_WRAP))
                    .put("choices", android.util.Base64.encodeToString(c.choices, android.util.Base64.NO_WRAP))
            }
            s.web?.let { value.put("web", it.snapshot()) }
            return value.toString()
        }
    }

    // Only the open form's new input. Saved credentials and tokens live outside inputs.
    fun inputDraft(id: Int, field: String): String {
        val s = session?.takeIf { it.id == id } ?: return ""
        synchronized(s) {
            if (s.cancelled || s.busy) return ""
            return when {
                field == "password" && s.state == "form" -> s.value(field)
                field == "sms" && s.state == "sms" -> s.value(field)
                else -> ""
            }
        }
    }

    fun input(id: Int, field: String, action: String, text: String) {
        val s = session?.takeIf { it.id == id } ?: return
        if (action == "paste") {
            if (s.state.startsWith("hidden")) return
            val activity = host() ?: return
            synchronized(s) {
                if (s.cancelled || s.busy || field !in s.inputs) return
                s.busy = true; s.revision++
            }
            activity.runOnUiThread {
                try {
                    val clipboard = activity.getSystemService(Context.CLIPBOARD_SERVICE) as? android.content.ClipboardManager
                    val value = clipboard?.primaryClip?.takeIf { it.itemCount > 0 }?.getItemAt(0)?.text?.toString()?.trimEnd('\r', '\n').orEmpty()
                    commit(s) {
                        if (value.length > 2048) s.error = "Input too long"
                        else if (value.isNotEmpty() && value.none { it == '\u0000' || it == '\n' || it == '\r' }) {
                            s.inputs.getValue(field).clear(); s.inputs.getValue(field).append(value)
                            if (field == "port") s.portEdited = true
                            if (field == "host" && s.kind == "server") hostScheme(s)
                        }
                    }
                } catch (_: Exception) { synchronized(s) { if (!s.cancelled) s.error = "Account settings unavailable" } }
                finally { synchronized(s) { s.busy = false; s.revision++ } }
            }
            return
        }
        synchronized(s) {
            if (s.cancelled || s.busy || text.length > 4096) return
            val input = s.inputs[field] ?: return
            if (s.state == "hidden_key" && (field != "password" || action !in setOf("append", "backspace", "clear") ||
                    action == "append" && (text.length != 1 || text[0] !in '0'..'9' || input.length >= 6))) return
            if (field == "port" && action == "append" && text.any { it !in '0'..'9' }) return
            when (action) {
                "append" -> input.append(text)
                "backspace" -> input.backspace()
                "clear" -> input.clear()
                "replace" -> if (text.none { it == '\u0000' || it == '\n' || it == '\r' }) { input.clear(); input.append(text) }
            }
            if (field == "port") s.portEdited = true
            if (field == "host" && s.kind == "server") hostScheme(s)
            s.revision++
        }
    }

    /** A scheme typed or pasted into the host field moves to the http/https switch. */
    private fun hostScheme(s: Session) {
        val (scheme, rest) = MediaServerAddressForm.pastedScheme(s.value("host"))
        if (scheme != null) { s.set("host", rest); setHttps(s, scheme) }
    }
    /** A new form's untouched port follows the switch: the usual port for http, blank (443) for https. */
    private fun setHttps(s: Session, https: Boolean) {
        if (s.https == https) return
        s.https = https
        if (s.old != null || s.portEdited) return
        val usual = MediaServerAddressForm.usualPort(s.provider)
        if (https && s.value("port") == usual) s.set("port", "")
        else if (!https && s.value("port").isEmpty()) s.set("port", usual)
    }
    /** The server address the form names: blank for an empty host (Plex's optional address). [preview] never throws. */
    private fun serverBase(s: Session, preview: Boolean = false): String {
        if (s.value("host").isBlank()) return ""
        return if (preview) runCatching { MediaServerAddressForm.compose(s.https, s.value("host"), s.value("port")) }.getOrDefault("")
        else MediaServerAddressForm.normalize(s.https, s.value("host"), s.value("port"), s.provider).second.base
    }

    fun action(id: Int, action: String, raw: String) {
        val s = session?.takeIf { it.id == id && !it.cancelled } ?: return
        if (raw.length > 4096) return
        val data = runCatching { if (raw.isEmpty()) JSONObject() else JSONObject(raw) }.getOrNull() ?: return
        if (action.startsWith("hidden_")) {
            if (s.kind != "cloud" || s.provider != CloudDrive.CLIENT115 || s.accountId.isEmpty()) return
            val op = if (action == "hidden_key") {
                val mount = CloudLibrary.client115Mount(s.accountId) ?: return
                synchronized(s) {
                    if (s.busy || s.cancelled || s.state != "form") return
                    s.inputs.getValue("password").clear()
                    s.privateFolder = data.optString("path", "/")
                    val saved = hidden.current(s.accountId, mount)
                    s.privateAccess = saved ?: Hidden115Sessions.Access(s.accountId, mount, UUID.randomUUID().toString())
                    s.error = ""; s.revision++
                    if (saved == null) { s.state = "hidden_key"; return }
                    if (saved.locking) {
                        s.state = "hidden_lock"; s.error = "Could not confirm hidden mode. Try again."
                        return
                    }
                    s.state = "hidden115"
                }
                "resume"
            } else action.removePrefix("hidden_")
            if (op == "close") {
                synchronized(s) {
                    if (s.busy || s.state !in setOf("hidden115", "hidden_lock")) return
                    // Remove names before waiting for the network. The UI may retry
                    // a failed close, but cannot continue browsing in this state.
                    hidden.locking(s.privateAccess)
                    s.state = "hidden_lock"; s.result = JSONObject(); s.revision++
                }
                task(s) {
                    try {
                        lockHidden(s.privateAccess)
                        commit(s) { s.state = "hidden_closed" }
                    } catch (_: Exception) {
                        if (!s.cancelled) commit(s) { s.error = "Could not confirm hidden mode. Try again." }
                    }
                }
                return
            }
            if (op !in setOf("unlock", "resume", "pick", "parent", "prev", "next")) return
            if (s.state != (if (op == "unlock") "hidden_key" else "hidden115")) return
            task(s) {
                val secret = synchronized(s) {
                    val value = s.value("password")
                    s.inputs.getValue("password").clear()
                    value
                }
                var approved = false
                try {
                    val item = if (op == "unlock") s.privateFolder else data.optString("id")
                    val result = CloudLibrary.hidden115(s.privateAccess, op, secret, item)
                    commit(s) {
                        s.result = result
                        if (op == "unlock") { hidden.opened(s.privateAccess); approved = true }
                        s.state = if (result.has("uri")) "hidden_play" else "hidden115"
                    }
                } catch (e: Exception) {
                    if (!s.cancelled) commit(s) {
                        s.error = if (op == "unlock") "Could not unlock. Check your 115 security key." else "Could not open this item."
                    }
                } finally {
                    // A cancelled password prompt must not grant access after it disappears.
                    if (op == "unlock" && s.cancelled && !approved) closeHidden(s.privateAccess)
                }
            }
            return
        }
        if (s.state.startsWith("hidden")) return
        if (action == "scheme") {
            synchronized(s) {
                if (s.busy || s.kind != "server" || s.state != "form") return
                setHttps(s, data.optBoolean("https")); s.revision++
            }
            return
        }
        if (action == "web" || action == "web_sms" && s.provider == CloudDrive.CLIENT115) {
            synchronized(s) {
                if (s.busy || s.kind != "cloud" || (!CloudDrive.cookie115(s.provider) && s.provider != CloudDrive.GUANGYA &&
                    s.provider != CloudDrive.PIKPAK && !CloudDrive.isWebSession(s.provider) && !OpenListAuth.supported(s.provider))) return
                s.error = ""; s.errorCode = ""; s.state = "web"; s.revision++
                if (s.web == null) {
                    val authorized: (OpenListAuth.Credential) -> Boolean = { credential ->
                        task(s) {
                            CloudLibrary.connectOAuth(credential, s.value("name").ifBlank { CloudDrive.providerName(s.provider) }, s.accountId.ifEmpty { null },
                                { block -> commit(s, block) })
                            commit(s) { s.state = "done"; s.inputs.values.forEach { it.clear() } }
                            s.web?.close()
                        }
                    }
                    s.web = if (s.provider == CloudDrive.GUANGYA) GuangyaWebLogin(host, { credential ->
                        task(s) {
                            CloudLibrary.connectGuangya(credential, s.value("name").ifBlank { CloudDrive.providerName(s.provider) },
                                s.accountId.ifEmpty { null }, { block -> commit(s, block) })
                            commit(s) { s.state = "done"; s.inputs.values.forEach { it.clear() } }
                            s.web?.close()
                        }
                    })
                    else if (s.provider == CloudDrive.PIKPAK) PikpakWebLogin(host, { credential ->
                        task(s) {
                            CloudLibrary.connectPikpak(credential, s.value("name").ifBlank { CloudDrive.providerName(s.provider) },
                                s.accountId.ifEmpty { null }, { block -> commit(s, block) })
                            commit(s) { s.state = "done"; s.inputs.values.forEach { it.clear() } }
                            s.web?.close()
                        }
                    })
                    else if (CloudDrive.isWebSession(s.provider)) InAppWebLogin(host, s.provider, { false }, webSession = { addition ->
                        task(s) {
                            CloudLibrary.connectWebSession(s.provider, addition, s.value("name").ifBlank { CloudDrive.providerName(s.provider) },
                                s.accountId.ifEmpty { null }, { block -> commit(s, block) })
                            commit(s) { s.state = "done"; s.inputs.values.forEach { it.clear() } }
                            s.web?.close()
                        }
                    })
                    else if (OpenListAuth.supported(s.provider)) CloudWebLogin(host, s.provider, authorized)
                        else InAppWebLogin(host, s.provider, { cookie -> task(s) { connect(s, cookie) } }, authorized, sms115 = action == "web_sms")
                }
                s.web!!.open()
            }
            return
        }
        task(s) {
            val app = context()
            when (action) {
                "plex_authorize" -> { require(s.kind == "server" && s.provider == "plex"); authorizePlex(s) }
                "plex_confirm" -> { require(s.kind == "server" && s.provider == "plex" && s.state == "plex_link"); confirmPlex(s, app) }
                "plex_select" -> { require(s.kind == "server" && s.provider == "plex" && s.state == "plex_servers");
                    val server = s.plexServers.firstOrNull { it.id == data.optString("server_id") } ?: throw MediaServerFailure("Video unavailable")
                    connectPlex(s, app, server)
                }
                "save_server" -> { require(s.kind == "server"); saveServer(s, app) }
                "save_webdav" -> {
                    require(s.kind == "cloud" && s.provider == CloudDrive.WEBDAV)
                    CloudLibrary.connectWebDav(s.value("name").ifBlank { "WebDAV" }, s.value("base"), s.value("username"),
                        s.value("password"), s.accountId.ifEmpty { null }, { block -> commit(s, block) })
                    commit(s) { s.state = "done"; s.inputs.values.forEach { it.clear() } }
                }
                "rename" -> { require(s.kind == "cloud" && s.accountId.isNotEmpty()); commit(s) { CloudLibrary.rename(s.accountId, s.value("name")); s.state = "done" } }
                "password", "send_sms", "verify_sms", "captcha", "answer" -> {
                    require(s.kind == "cloud")
                    if (s.provider == CloudDrive.THUNDER) {
                        require(action == "password")
                        loginThunder(s)
                    } else { require(s.provider == CloudDrive.P115); login(s, action, data) }
                }
                "dav_enable" -> { require(s.kind == "dav"); commit(s) { CloudWebDav.setEnabled(app, data.optBoolean("enabled")) }; dav(s, app) }
                "dav_reset" -> { require(s.kind == "dav"); commit(s) { CloudWebDav.resetPassword(app) }; dav(s, app) }
                "dav_show" -> { require(s.kind == "dav"); val state = CloudWebDav.status(app); commit(s) { s.result.put("password", state.password); s.revision++ } }
                else -> error("Invalid action")
            }
        }
    }

    private fun task(s: Session, work: () -> Unit): Boolean {
        synchronized(s) {
            if (closed || s.cancelled || s.busy) return false
            s.busy = true; s.error = ""; s.errorCode = ""; s.errorDetail = ""; s.revision++
        }
        try { worker.execute {
            if (s.cancelled || closed) return@execute
            try { work() } catch (e: Exception) {
                synchronized(s) { if (!s.cancelled) {
                    if (e is MediaServerFailure && e.httpStatus > 0) s.result.put("http_status", e.httpStatus)
                    if (e is MediaServerFailure) s.errorDetail = e.serverMessage
                    if (s.kind == "ps5") {
                        s.errorCode = (e as? Ps5Login.RequestError)?.stage ?: "PSN"
                        if (BuildConfig.DEBUG) android.util.Log.i("Ps5Web", "stage=account_error code=" + s.errorCode)
                    }
                    if (e is CloudLoginFailure) s.errorCode = e.code
                    s.connect?.takeIf { it.failure === e }?.let { s.errorCode = it.errorCode(e) }
                    s.error = when (e) {
                        is MediaServerFailure -> e.code
                        is CloudLoginFailure -> when (e.reason) {
                            "cloud_login_required" -> "Sign in again."
                            "cloud_store_unavailable" -> "Cloud account storage unavailable"
                            "cloud_membership_required" -> "This cloud drive requires a membership"
                            else -> "Cloud connection failed"
                        }
                        is CloudFailure -> if (e.reason == "cloud_login_required") "Sign in again." else "Cloud connection failed"
                        else -> "Unable to connect. Please retry."
                    }
                } }
            } finally { synchronized(s) { s.busy = false; s.revision++ } }
        } } catch (_: java.util.concurrent.RejectedExecutionException) {
            synchronized(s) { s.busy = false; s.revision++ }
            return false
        }
        return true
    }

    private fun commit(s: Session, block: () -> Unit) = s.commitSession {
        check(!s.cancelled && session === s && !closed)
        block()
    }

    private fun connect(s: Session, cookie: String) {
        CloudLibrary.connect(s.provider, s.value("name").ifBlank { if (s.provider == CloudDrive.P115) "115" else CloudDrive.providerName(s.provider) }, cookie,
            s.accountId.ifEmpty { null }, { block -> commit(s, block) })
        commit(s) { s.state = "done"; s.inputs.values.forEach { it.clear() }; s.challenge = null }
        s.web?.close()
    }

    private fun loginThunder(s: Session) {
        val auth = s.thunder ?: error("No login session")
        OpenListBackend.start(context())
        val result = try { CloudLoginFailure.at(CloudLoginFailure.Stage.REQUEST) { auth.login(s.value("username"), s.value("password")) } }
            catch (e: Exception) { ThunderLoginTrace.record("login_failed ${e.javaClass.simpleName} retry=${s.web != null}"); throw e }
        ThunderLoginTrace.record("login_result credential=${result.has("credential")} challenge=${result.optJSONObject("challenge")?.optString("kind") ?: "none"} retry=${s.web != null}")
        if (result.has("credential")) {
            CloudLibrary.connectThunder(result.getJSONObject("credential"), s.value("name").ifBlank { CloudDrive.providerName(CloudDrive.THUNDER) },
                s.accountId.ifEmpty { null }, { block -> commit(s, block) })
            commit(s) { s.state = "done"; s.inputs.values.forEach { it.clear() } }
            s.web?.close(); auth.close()
        } else {
            val challenge = result.getJSONObject("challenge")
            commit(s) {
                s.web?.close()
                s.state = "web"
                s.web = ThunderWebLogin(host, challenge) { answer ->
                    task(s) { auth.verified(answer); loginThunder(s) }.also { ThunderLoginTrace.record("retry_scheduled=$it") }
                }
                s.web!!.open()
            }
        }
    }

    private fun login(s: Session, action: String, data: JSONObject) {
        val auth = s.auth ?: error("No authentication session")
        if (action == "captcha") { challenge(s, auth); return }
        val operation = if (action == "answer") s.retry else action
        if (action == "answer") {
            val code = data.getString("code")
            require(code.matches(Regex("[0-9]{4}")))
            s.answer = Cloud115Auth.Answer(s.challenge?.sign ?: error("No challenge"), code)
        }
        val result = when (operation) {
            "password" -> {
                val password = s.inputs.getValue("password").copy()
                try { auth.password(s.value("username"), password, s.answer) } finally { password.fill('\u0000') }
            }
            "send_sms" -> {
                check(SystemClock.elapsedRealtime() >= s.nextSmsAt)
                auth.sendSms(s.sms ?: error("No SMS session"), s.answer)
            }
            "verify_sms" -> {
                val sms = s.sms ?: error("No SMS session")
                check(s.smsSent)
                val code = s.value("sms"); require(code.matches(Regex("[0-9]{4,8}")))
                if (sms.twoStep) auth.verifySms(sms, code) else {
                    val password = s.inputs.getValue("password").copy()
                    try { auth.password(s.value("username"), password, s.answer, code) } finally { password.fill('\u0000') }
                }
            }
            else -> error("Invalid login operation")
        }
        when (result) {
            is Cloud115Auth.Result.Connected -> connect(s, result.cookie)
            is Cloud115Auth.Result.Captcha -> { s.retry = operation; challenge(s, auth) }
            is Cloud115Auth.Result.Sms -> commit(s) {
                s.sms = result; s.smsSent = false; s.answer = null; s.challenge = null; s.state = "sms"
                if (result.twoStep) s.inputs.getValue("password").clear()
            }
            is Cloud115Auth.Result.Sent -> commit(s) {
                s.smsSent = true; s.nextSmsAt = SystemClock.elapsedRealtime() + 60000
                s.answer = null; s.challenge = null; s.state = "sms"
            }
            is Cloud115Auth.Result.Rejected -> commit(s) { s.error = "Sign-in declined (%s).".replace("%s", result.code.toString()) }
        }
    }

    private fun challenge(s: Session, auth: Cloud115Auth) {
        val value = auth.challenge()
        // Size checks are repeated by the Godot image decoder before making GPU textures.
        require(value.prompt.size <= 1024 * 1024 && value.choices.size <= 1024 * 1024)
        for (bytes in listOf(value.prompt, value.choices)) {
            val bounds = android.graphics.BitmapFactory.Options().apply { inJustDecodeBounds = true }
            android.graphics.BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
            require(bounds.outWidth in 1..2048 && bounds.outHeight in 1..2048)
        }
        commit(s) { s.answer = null; s.challenge = value; s.challengeVersion++; s.state = "captcha" }
    }

    private fun saveServer(s: Session, app: Context) {
        val trace = MediaServerConnectTrace(connectSerials.incrementAndGet(), s.provider)
        s.connect = trace
        try { saveServer(s, app, trace) } catch (e: Exception) { trace.failed(e, s.cancelled); throw e }
    }

    private fun saveServer(s: Session, app: Context, trace: MediaServerConnectTrace) {
        val old = s.old
        val (raw, address) = try { MediaServerAddressForm.normalize(s.https, s.value("host"), s.value("port"), s.provider) }
            catch (e: MediaServerFailure) { trace.address(if (s.https) "https://" else "http://", null); throw e }
        trace.address(raw, address)
        val sameServer = old?.base == address.base && old.username == s.value("username").trim()
        val client = if (s.provider in setOf("emby", "jellyfin", "fnos")) MediaServerAccount.clientName(s.value("client")) else ""
        trace.customClient = client.isNotEmpty()
        val replaceIdentity = s.provider == "komga" && (!sameServer || (old?.username.isNullOrEmpty() && s.value("password").isNotEmpty()))
        val candidate = MediaServerAccount(old?.id?.takeUnless { replaceIdentity } ?: UUID.randomUUID().toString(), s.value("name").trim().take(80).ifBlank { providerName(s.provider) },
            address.base, "", s.provider, old?.userId ?: "", s.value("username").trim(), client)
        val secret = s.value("password")
        val sameLogin = old != null && old.base == candidate.base && old.username == candidate.username && secret.isEmpty()
        trace.sameLogin = sameLogin
        if (s.provider == "plex") mediaRequire(sameLogin, "Server authentication required")
        val authenticated = if (s.provider in setOf("emby", "jellyfin", "fnos")) {
            if (sameLogin) candidate.copy(key = old!!.key) else MediaServerHttp(candidate).use { http ->
                s.http = http; check(!s.cancelled); EmbyClient(candidate, http).login(candidate.username, secret, trace::step)
            }
        } else candidate.copy(key = if (sameLogin) old!!.key else secret)
        trace.step("probe")
        MediaServerHttp(authenticated).use { http -> s.http = http; check(!s.cancelled); mediaClient(authenticated, http).probe() }
        s.http = null
        trace.step("save")
        commit(s) { synchronized(MediaServerStore) {
            check(old == null || MediaServerStore.get(app, old.id) == old)
            MediaServerStore.save(app, authenticated, old?.id); trace.succeeded(); s.state = "done"; s.inputs.values.forEach { it.clear() }
        } }
    }

    private fun authorizePlex(s: Session) {
        s.plex?.close()
        s.plexToken = null; s.plexPin = null
        val auth = PlexAuth(s.old?.id ?: s.plexClientId)
        s.plex = auth
        check(!s.cancelled)
        val pin = auth.createPin()
        commit(s) {
            s.plexPin = pin; s.plexExpiresAt = SystemClock.elapsedRealtime() + pin.expiresIn * 1000L
            s.plexServers = emptyList(); s.state = "plex_link"
            s.result = JSONObject().put("code", pin.code).put("link", "plex.tv/link")
        }
    }
    private fun confirmPlex(s: Session, app: Context) {
        val auth = s.plex ?: throw MediaServerFailure("Pairing code expired")
        val token = s.plexToken ?: run {
            val pin = s.plexPin ?: throw MediaServerFailure("Pairing code expired")
            mediaRequire(SystemClock.elapsedRealtime() < s.plexExpiresAt, "Pairing code expired")
            val approved = auth.confirm(pin)
            // Retain approval only in this native session if fetching resources needs a retry.
            commit(s) { s.plexToken = approved }
            approved
        }
        val servers = auth.servers(token)
        mediaRequire(servers.isNotEmpty(), "No Plex servers available")
        commit(s) {
            s.plexToken = null; s.plexServers = servers; s.state = "plex_servers"
            s.result = JSONObject().put("servers", JSONArray(servers.map { it.publicJson() }))
        }
        val manual = serverBase(s)
        if (manual.isNotBlank()) {
            val identity = auth.identify(manual)
            val server = servers.firstOrNull { it.id == identity } ?: throw MediaServerFailure("Server authentication required")
            connectPlex(s, app, server, listOf(PlexAuth.Connection(MediaServerAccount.address(manual), true, false)))
        } else if (servers.size == 1) connectPlex(s, app, servers.single())
    }
    private fun connectPlex(s: Session, app: Context, server: PlexAuth.Server,
        connections: List<PlexAuth.Connection> = server.connections) {
        val auth = s.plex ?: throw MediaServerFailure("Server authentication required")
        val manager = app.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
        val subnets = manager.activeNetwork?.let { manager.getLinkProperties(it) }?.linkAddresses.orEmpty().filter { it.address is Inet4Address }
            .map { MediaServerDiscovery.Subnet(it.address.hostAddress!!, it.prefixLength) }
        val targets = PlexAuth.preferredConnections(connections, subnets).filter { !server.httpsRequired || it.base.startsWith("https://") }
        val name = s.value("name").trim().take(80).ifBlank { server.name }
        val account = PlexConnectionSelector.select(targets, { s.cancelled || closed }, { auth.cancelProbes() }) { connection ->
            mediaRequire(auth.identify(connection.base, 2500, 3000) == server.id, "Wrong server type")
            auth.probe(MediaServerAccount(s.old?.id ?: s.plexClientId, name, connection.base, server.token, "plex", server.id))
        }
        commit(s) { synchronized(MediaServerStore) {
            check(s.old == null || MediaServerStore.get(app, s.old!!.id) == s.old)
            MediaServerStore.save(app, account); s.state = "done"; s.result = JSONObject()
            s.plexServers = emptyList(); s.plexPin = null; s.inputs.values.forEach { it.clear() }
        } }
        auth.close()
    }

    private fun dav(s: Session, app: Context) {
        val value = CloudWebDav.status(app)
        commit(s) { s.state = "dav"; s.result = JSONObject().put("enabled", value.enabled).put("addresses", JSONArray(value.addresses)).put("username", "quest") }
    }

    private fun discover(s: Session, app: Context) {
        val manager = app.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
        val network = manager.activeNetwork ?: throw MediaServerFailure("Connect to Wi-Fi")
        val caps = manager.getNetworkCapabilities(network)
        val address = manager.getLinkProperties(network)?.linkAddresses?.firstOrNull { it.address is Inet4Address && it.address.isSiteLocalAddress }
        mediaRequire(caps?.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) == true && address != null, "Connect to Wi-Fi")
        val scanner = MediaServerDiscovery { network.openConnection(it) as java.net.HttpURLConnection }
        s.discovery = scanner
        val lock = (app.getSystemService(Context.WIFI_SERVICE) as WifiManager).createMulticastLock("PlayerAccountDiscovery")
        commit(s) { s.state = "discover"; s.result = JSONObject().put("servers", JSONArray()) }
        try {
            lock.acquire()
            scanner.scan(MediaServerDiscovery.Subnet(address!!.address.hostAddress!!, address.prefixLength)) { found ->
                commit(s) {
                    mediaRequire(manager.activeNetwork == network, "Network changed. Search again.")
                    s.result.getJSONArray("servers").put(JSONObject().put("name", found.name).put("base", found.address).put("provider", found.provider))
                    s.revision++
                }
            }
            mediaRequire(manager.activeNetwork == network, "Network changed. Search again.")
        } finally { scanner.close(); if (lock.isHeld) lock.release(); s.discovery = null }
    }

    fun webFrame(id: Int): ByteArray = session?.takeIf { it.id == id && !it.cancelled }?.web?.frame() ?: ByteArray(0)
    fun webAction(id: Int, action: String, x: Float, y: Float, text: String) {
        val s = session?.takeIf { it.id == id && !it.cancelled } ?: return
        synchronized(s) {
            if ((s.kind == "ps5" || CloudDrive.isWebSession(s.provider)) && s.busy) return
            if ((action == "reload" && (s.web is CloudWebLogin || s.kind == "ps5")) ||
                (CloudDrive.isWebSession(s.provider) && action in setOf("reload", "finish"))) {
                if (s.busy) return
                s.error = ""; s.errorCode = ""; s.revision++
            }
            s.web?.action(action, x, y, text)
        }
    }
    fun hiddenActive(account: String): Boolean {
        val mount = CloudLibrary.client115Mount(account) ?: return false
        return !closed && hidden.current(account, mount) != null
    }
    private fun lockHidden(access: Hidden115Sessions.Access) {
        CloudLibrary.hidden115(access, "close")
        hidden.locked(access)
    }
    private fun closeHidden(access: Hidden115Sessions.Access, done: () -> Unit = {}) {
        Thread({ try { runCatching { lockHidden(access) } } finally { done() } }, "Close115Hidden")
            .apply { isDaemon = true; start() }
    }
    fun pause(paused: Boolean) {
        val s = session ?: return
        if (paused && s.state == "hidden_key") cancel(s.id) else s.web?.pause(paused)
    }
    @Synchronized fun cancel(id: Int) {
        val s = session?.takeIf { it.id == id } ?: return
        s.cancelSession { s.inputs.values.forEach { it.clear() }; s.challenge = null; s.result = JSONObject() }
        if (s.state == "hidden_lock" && !closed) closeHidden(s.privateAccess)
        s.plexServers = emptyList(); s.plexPin = null; s.plexToken = null
        s.auth?.close(); s.thunder?.close(); s.http?.close(); s.discovery?.close(); s.web?.close(); s.plex?.close()
        session = null
    }
    @Synchronized fun close(done: () -> Unit = {}) {
        closed = true
        cancel(session?.id ?: 0)
        worker.shutdownNow()
        val active = hidden.drain()
        if (active.isEmpty()) { done(); return }
        val remaining = AtomicInteger(active.size)
        active.forEach { access ->
            closeHidden(access) { if (remaining.decrementAndGet() == 0) done() }
        }
    }
    private fun providerName(provider: String) = mapOf("komga" to "Komga", "stash" to "Stash", "emby" to "Emby", "jellyfin" to "Jellyfin", "fnos" to "FN Media", "xbvr" to "XBVR", "plex" to "Plex")[provider] ?: provider
}
