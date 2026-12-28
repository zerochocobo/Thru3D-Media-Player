package org.vrpassthroughplayer.plugin

import android.content.SharedPreferences
import android.graphics.Bitmap
import android.os.Handler
import android.os.Looper
import org.json.JSONArray
import org.json.JSONObject
import org.mozilla.geckoview.AllowOrDeny
import org.mozilla.geckoview.GeckoResult
import org.mozilla.geckoview.GeckoRuntime
import org.mozilla.geckoview.GeckoSession
import org.mozilla.geckoview.WebExtension
import org.mozilla.geckoview.WebExtensionController
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.security.MessageDigest

/** What the extension manager decides without Gecko. */
internal object WebBrowserExtensionRules {
    /** The store's extensions (its themes cannot be used here). Its old Android section now leads to the same
     *  list, which also has some made for desktop Firefox only; those install, and may miss a part of the browser. */
    const val STORE = "https://addons.mozilla.org/firefox/extensions/"
    const val UPDATE_INTERVAL_MS = 24 * 60 * 60 * 1000L
    private const val SCHEME = "moz-extension://"

    /** An extension's file from the store's own host. Where the store shows "Download file" instead of "Add to
     * Firefox", the answer comes as a download: 9TWAUQV9 ended with files it could do nothing with. */
    fun storeFile(url: String): Boolean {
        val address = runCatching { java.net.URI(url) }.getOrNull() ?: return false
        return address.scheme.equals("https", ignoreCase = true) && address.host.equals("addons.mozilla.org", ignoreCase = true) &&
            address.userInfo == null && address.port in setOf(-1, 443) && address.path.orEmpty().endsWith(".xpi", ignoreCase = true)
    }

    /** The notice for a failed install; empty when the user cancelled or Gecko finishes it later. */
    fun failure(code: Int): String = when (code) {
        WebExtension.InstallException.ErrorCodes.ERROR_USER_CANCELED, WebExtension.InstallException.ErrorCodes.ERROR_POSTPONED -> ""
        WebExtension.InstallException.ErrorCodes.ERROR_NETWORK_FAILURE -> "extension_network"
        WebExtension.InstallException.ErrorCodes.ERROR_INCORRECT_HASH, WebExtension.InstallException.ErrorCodes.ERROR_CORRUPT_FILE -> "extension_damaged"
        WebExtension.InstallException.ErrorCodes.ERROR_BLOCKLISTED, WebExtension.InstallException.ErrorCodes.ERROR_SOFT_BLOCKED,
        WebExtension.InstallException.ErrorCodes.ERROR_SIGNEDSTATE_REQUIRED -> "extension_blocked"
        WebExtension.InstallException.ErrorCodes.ERROR_INCOMPATIBLE, WebExtension.InstallException.ErrorCodes.ERROR_UNSUPPORTED_ADDON_TYPE,
        WebExtension.InstallException.ErrorCodes.ERROR_UNEXPECTED_ADDON_TYPE -> "extension_incompatible"
        else -> "extension_failed"
    }

    /** Why Gecko keeps an extension off whatever its switch says; empty when only the user decides. */
    fun blocked(flags: Int): String = when {
        flags and (WebExtension.DisabledFlags.BLOCKLIST or WebExtension.DisabledFlags.SOFT_BLOCKLIST or WebExtension.DisabledFlags.SIGNATURE) != 0 -> "blocked"
        flags and WebExtension.DisabledFlags.APP_VERSION != 0 -> "incompatible"
        else -> ""
    }

    /** Gecko leaves updates to the app. A clock set back must not postpone them for good. */
    fun updateDue(last: Long, now: Long): Boolean = last <= 0 || now < last || now - last >= UPDATE_INTERVAL_MS

    /** The extension whose own page this address is ([bases]: base address to id), or null. */
    fun owner(url: String, bases: Map<String, String>): String? {
        if (!url.startsWith(SCHEME)) return null
        return bases.entries.firstOrNull { (base, _) -> base.length > SCHEME.length + 1 && base.endsWith("/") && url.startsWith(base) }?.value
    }

    /** Names and descriptions come from the extension: one line, no control or direction characters. */
    fun line(text: String?, limit: Int): String = text.orEmpty().map { if (it.isWhitespace() || it.isISOControl()) ' ' else it }
        .filterNot { it in '\u202A'..'\u202E' || it in '\u2066'..'\u2069' || it == '\u200E' || it == '\u200F' }
        .joinToString("").replace(Regex(" {2,}"), " ").trim().take(limit)

    fun list(values: Array<String>?, limit: Int): JSONArray =
        JSONArray(values.orEmpty().map { line(it, 120) }.filter { it.isNotEmpty() }.distinct().take(limit))

    fun iconName(id: String, version: String?): String =
        MessageDigest.getInstance("SHA-1").digest("$id\n${version.orEmpty()}".toByteArray()).joinToString("") { "%02x".format(it) } + ".t3di"

    /** The player's own picture hand-over (raw_image.gd): a 16-byte header, then straight-alpha RGBA rows. */
    fun iconBytes(width: Int, height: Int, argb: IntArray): ByteArray {
        require(width in 1..1024 && height in 1..1024 && argb.size == width * height)
        val out = ByteBuffer.allocate(16 + argb.size * 4).order(ByteOrder.LITTLE_ENDIAN)
            .put("T3DI".toByteArray(Charsets.US_ASCII)).putInt(width).putInt(height).putInt(2)
        for (pixel in argb) out.putInt((pixel and 0xFF00FF00.toInt()) or ((pixel ushr 16) and 0xFF) or ((pixel and 0xFF) shl 16))
        return out.array()
    }
}

/**
 * Firefox extensions the user adds from Mozilla's store. They live in the browser's one Gecko profile
 * and run on every page of it. Gecko installs only signed ones, and only after [Ask] is answered.
 * Our own built-in extensions are never listed. All calls are on the Android UI thread.
 */
internal class WebBrowserExtensions(private val host: Host) {
    interface Host {
        val iconFolder: File?
        val preferences: SharedPreferences?
        fun changed()
        fun notice(kind: String)
        fun sessions(): List<GeckoSession>
        /** An open session showing the extension's popup over the page, or null when there is no room. */
        fun popup(name: String): GeckoSession?
        /** A session Gecko opens itself, for a tab the extension asked for. */
        fun newTab(extension: String, url: String, shown: Boolean): GeckoSession?
        fun openPage(url: String)
        /** Closes a tab the extension opened itself; false for the user's own tabs. */
        fun closeTab(extension: String, session: GeckoSession): Boolean
        fun allowed(url: String): Boolean
    }

    /** An install, an update that wants more, or an extension asking for more: waits for the user. */
    private class Ask(val id: Long, val json: JSONObject, val answer: (Boolean) -> Unit)

    private val ui = Handler(Looper.getMainLooper())
    private var runtime: GeckoRuntime? = null
    private var closed = false
    private var ready = false
    private val known = linkedMapOf<String, WebExtension>()
    private val bases = mutableMapOf<String, String>()
    private val actions = mutableMapOf<String, WebExtension.Action>()
    private val icons = mutableMapOf<String, String>()
    private val asks = ArrayDeque<Ask>()
    private var askSerial = 0L
    private var refusedAt = 0L
    private val fetching = mutableSetOf<String>()
    private var listSerial = 0L
    private var items = JSONArray()
    private var activeSession: GeckoSession? = null
    private var respawns = 0

    fun start(engine: GeckoRuntime) {
        if (runtime != null || closed) return
        runtime = engine
        val controller = engine.webExtensionController
        controller.promptDelegate = prompts
        controller.setAddonManagerDelegate(manager)
        controller.setExtensionProcessDelegate(object : WebExtensionController.ExtensionProcessDelegate {
            // Gecko stops all extensions, our page reader included, when their process keeps dying.
            override fun onDisabledProcessSpawning() {
                if (closed || respawns >= MAX_RESPAWNS) return
                respawns++
                WebBrowserTrail.mark("web.extensions", "process_stopped respawn=$respawns", force = true)
                ui.postDelayed({ if (!closed) controller.enableExtensionProcessSpawning() }, RESPAWN_DELAY_MS)
            }
        })
        refresh { ui.postDelayed(::updateAll, UPDATE_DELAY_MS) }
    }

    fun close() {
        closed = true
        refuseAll()
        ui.removeCallbacksAndMessages(null)
    }

    /** The name of the extension whose own page this is, or empty. */
    fun page(url: String): String = owner(url)?.let { known[it] }?.let(::name).orEmpty()
    fun owner(url: String): String? = WebBrowserExtensionRules.owner(url, bases)

    fun json(): JSONObject = JSONObject().put("ready", ready).put("items", items)
        .put("ask", asks.firstOrNull()?.let { JSONObject(it.json.toString()).put("id", it.id) } ?: JSONObject())

    /** Every page session answers its extensions' own tab requests. */
    fun bind(session: GeckoSession) = known.values.forEach { bind(session, it) }

    private fun bind(session: GeckoSession, extension: WebExtension) {
        session.webExtensionController.setTabDelegate(extension, object : WebExtension.SessionTabDelegate {
            override fun onCloseTab(source: WebExtension?, session: GeckoSession): GeckoResult<AllowOrDeny> =
                answer(!closed && source != null && host.closeTab(source.id, session))
            override fun onUpdateTab(extension: WebExtension, session: GeckoSession, details: WebExtension.UpdateTabDetails): GeckoResult<AllowOrDeny> =
                answer(!closed && (details.url == null || host.allowed(details.url!!)))
        })
    }

    /** Extensions ask for "the active tab": the page the user looks at, kept while a popup covers it. */
    fun activate(session: GeckoSession?) {
        val controller = runtime?.webExtensionController ?: return
        if (session == null || session === activeSession) return
        activeSession?.takeIf { it.isOpen }?.let { controller.setTabActive(it, false) }
        activeSession = session
        controller.setTabActive(session, true)
    }

    fun command(request: JSONObject) {
        val controller = runtime?.webExtensionController ?: return
        when (request.optString("action")) {
            "extension_answer" -> {
                val ask = asks.firstOrNull()?.takeIf { it.id == request.optLong("ask") } ?: return
                asks.removeFirst()
                val allow = request.optBoolean("allow")
                if (!allow) refusedAt = System.currentTimeMillis()
                WebBrowserTrail.mark("web.extensions", "answer kind=${ask.json.optString("kind")} allow=$allow")
                ask.answer(allow); host.changed()
            }
            "extension_enable" -> known[request.optString("id")]?.let { extension ->
                val on = request.optBoolean("on")
                (if (on) controller.enable(extension, WebExtensionController.EnableSource.USER)
                else controller.disable(extension, WebExtensionController.EnableSource.USER)).accept({ refresh() }, { failed("enable", it) })
            }
            "extension_remove" -> known[request.optString("id")]?.let { extension ->
                controller.uninstall(extension).accept({ refresh() }, { failed("remove", it) })
            }
            "extension_options" -> known[request.optString("id")]?.metaData?.optionsPageUrl?.takeIf { it.isNotEmpty() }?.let(host::openPage)
            "extension_run" -> known[request.optString("id")]?.let { extension ->
                val action = actions[extension.id]
                if (action != null) action.click() else extension.metaData.optionsPageUrl?.takeIf { it.isNotEmpty() }?.let(host::openPage)
            }
        }
    }

    /** Installs what [WebBrowserExtensionRules.storeFile] recognised, with the question the store's own button leads
     * to. True when it is taken care of; another click while the file is on its way changes nothing. */
    fun install(url: String): Boolean {
        val controller = runtime?.webExtensionController ?: return false
        if (closed) return false
        if (!fetching.add(url)) return true
        WebBrowserTrail.mark("web.extensions", "install from file", force = true)
        controller.install(url).accept({ fetching.remove(url); refresh() }, { failure ->
            fetching.remove(url)
            installFailed((failure as? WebExtension.InstallException)?.code ?: WebExtension.InstallException.ErrorCodes.ERROR_NETWORK_FAILURE)
        })
        return true
    }

    /** The browser went away with a question open: the answer is no, and it can be asked again. */
    fun refuseAll() {
        while (asks.isNotEmpty()) asks.removeFirst().answer(false)
    }

    private fun failed(step: String, failure: Throwable?) {
        WebBrowserTrail.mark("web.extensions", "$step failed ${failure?.javaClass?.simpleName.orEmpty()}", force = true)
        if (closed) return
        host.notice("extension_failed"); refresh()
    }

    private fun ask(kind: String, extension: WebExtension, permissions: Array<String>?, origins: Array<String>?, data: Array<String>?,
        answer: (Boolean) -> Unit) {
        if (closed || extension.isBuiltIn || asks.size >= MAX_ASKS) { answer(false); return }
        WebBrowserTrail.mark("web.extensions", "ask kind=$kind permissions=${permissions?.size ?: 0} origins=${origins?.size ?: 0}")
        asks.addLast(Ask(++askSerial, JSONObject().put("kind", kind).put("name", name(extension))
            .put("permissions", WebBrowserExtensionRules.list(permissions, 32))
            .put("origins", WebBrowserExtensionRules.list(origins, 64)).put("data", WebBrowserExtensionRules.list(data, 16)), answer))
        host.changed()
    }

    private val prompts = object : WebExtensionController.PromptDelegate {
        override fun onInstallPromptRequest(extension: WebExtension, permissions: Array<String>, origins: Array<String>,
            dataCollectionPermissions: Array<String>): GeckoResult<WebExtension.PermissionPromptResponse> {
            val result = GeckoResult<WebExtension.PermissionPromptResponse>()
            // Never in private pages (the Baidu sign-in), and no usage statistics.
            ask("install", extension, permissions, origins, dataCollectionPermissions) {
                result.complete(WebExtension.PermissionPromptResponse(it, false, false))
            }
            return result
        }
        override fun onUpdatePrompt(extension: WebExtension, newPermissions: Array<String>, newOrigins: Array<String>,
            newDataCollectionPermissions: Array<String>) = answerable("update", extension, newPermissions, newOrigins, newDataCollectionPermissions)
        override fun onOptionalPrompt(extension: WebExtension, permissions: Array<String>, origins: Array<String>,
            dataCollectionPermissions: Array<String>) = answerable("optional", extension, permissions, origins, dataCollectionPermissions)
    }
    private fun answerable(kind: String, extension: WebExtension, permissions: Array<String>, origins: Array<String>, data: Array<String>): GeckoResult<AllowOrDeny> {
        val result = GeckoResult<AllowOrDeny>()
        ask(kind, extension, permissions, origins, data) { result.complete(if (it) AllowOrDeny.ALLOW else AllowOrDeny.DENY) }
        return result
    }
    private fun answer(allow: Boolean): GeckoResult<AllowOrDeny> = GeckoResult.fromValue(if (allow) AllowOrDeny.ALLOW else AllowOrDeny.DENY)

    private val manager = object : WebExtensionController.AddonManagerDelegate {
        override fun onInstalled(extension: WebExtension) {
            if (closed || extension.isBuiltIn) return
            val added = extension.id !in known
            WebBrowserTrail.mark("web.extensions", if (added) "installed" else "updated", force = true)
            if (added) host.notice("extension_added")
            refresh()
        }
        override fun onInstallationFailed(extension: WebExtension?, failure: WebExtension.InstallException) {
            if (extension?.isBuiltIn != true) installFailed(failure.code)
        }
        override fun onEnabled(extension: WebExtension) = moved(extension)
        override fun onDisabled(extension: WebExtension) = moved(extension)
        override fun onUninstalled(extension: WebExtension) = moved(extension)
        override fun onOptionalPermissionsChanged(extension: WebExtension) = moved(extension)
        /** Its options page and base address are only known once it runs. */
        override fun onReady(extension: WebExtension) = moved(extension)
    }
    private fun installFailed(code: Int) {
        if (closed) return
        WebBrowserTrail.mark("web.extensions", "install_failed code=$code", force = true)
        // Gecko reports an install the user just declined as a failure of its own.
        val kind = WebBrowserExtensionRules.failure(code)
        if (kind.isNotEmpty() && System.currentTimeMillis() - refusedAt !in 0..REFUSAL_ECHO_MS) host.notice(kind)
    }
    private fun moved(extension: WebExtension) { if (!closed && !extension.isBuiltIn) refresh() }

    private fun name(extension: WebExtension) = WebBrowserExtensionRules.line(extension.metaData.name, 80).ifEmpty { extension.id.take(80) }

    private fun refresh(done: () -> Unit = {}) {
        val controller = runtime?.webExtensionController ?: return
        val serial = ++listSerial
        controller.list().accept({ found ->
            // Several changes can be under way: only the newest answer counts.
            if (closed || serial != listSerial) return@accept
            accept(found.orEmpty().filterNot { it.isBuiltIn }); done()
        }, { failure ->
            WebBrowserTrail.mark("web.extensions", "list failed ${failure?.javaClass?.simpleName.orEmpty()}", force = true)
        })
    }

    private fun accept(found: List<WebExtension>) {
        val before = known.keys.toSet()
        known.clear(); bases.clear()
        found.sortedBy { name(it).lowercase() }.forEach { extension ->
            known[extension.id] = extension
            // Gecko leaves it out until the extension runs, whatever its annotation says.
            val base: String? = extension.metaData.baseUrl
            if (!base.isNullOrEmpty()) bases[base] = extension.id
        }
        actions.keys.retainAll(known.keys)
        icons.keys.retainAll(known.keys)
        for (extension in found) if (extension.id !in before) {
            extension.tabDelegate = tabs
            extension.setActionDelegate(buttons)
            host.sessions().forEach { bind(it, extension) }
        }
        found.forEach(::loadIcon)
        ready = true
        describe()
    }

    private val tabs = object : WebExtension.TabDelegate {
        override fun onNewTab(source: WebExtension, details: WebExtension.CreateTabDetails): GeckoResult<GeckoSession>? {
            val url = details.url ?: "about:blank"
            if (closed || !host.allowed(url)) return null
            return host.newTab(source.id, url, details.active != false)?.let { GeckoResult.fromValue(it) }
        }
        override fun onOpenOptionsPage(source: WebExtension) {
            if (!closed) known[source.id]?.metaData?.optionsPageUrl?.takeIf { it.isNotEmpty() }?.let(host::openPage)
        }
    }
    private val buttons = object : WebExtension.ActionDelegate {
        override fun onBrowserAction(extension: WebExtension, session: GeckoSession?, action: WebExtension.Action) {
            if (session == null) keep(extension, action)
        }
        override fun onPageAction(extension: WebExtension, session: GeckoSession?, action: WebExtension.Action) {
            // Only where there is no toolbar button: one row runs one of them.
            if (session == null && extension.id !in actions) keep(extension, action)
        }
        override fun onTogglePopup(extension: WebExtension, action: WebExtension.Action) = popup(extension)
        override fun onOpenPopup(extension: WebExtension, action: WebExtension.Action) = popup(extension)
        private fun keep(extension: WebExtension, action: WebExtension.Action) {
            if (closed) return
            val fresh = extension.id !in actions
            actions[extension.id] = action
            if (fresh) describe()
        }
        private fun popup(extension: WebExtension): GeckoResult<GeckoSession>? {
            if (closed) return null
            return host.popup(known[extension.id]?.let(::name).orEmpty())?.let { GeckoResult.fromValue(it) }
        }
    }

    /** The store's picture as a file the panel can load, once per version. */
    private fun loadIcon(extension: WebExtension) {
        val folder = host.iconFolder ?: return
        val file = File(folder, WebBrowserExtensionRules.iconName(extension.id, extension.metaData.version))
        if (file.exists()) { icons[extension.id] = file.path; return }
        val request = runCatching { extension.metaData.icon.getBitmap(ICON_PIXELS) }.getOrNull() ?: return
        request.accept({ bitmap ->
            if (closed || bitmap == null || extension.id !in known) return@accept
            runCatching {
                folder.mkdirs()
                val kept = known.values.map { WebBrowserExtensionRules.iconName(it.id, it.metaData.version) }.toSet()
                folder.listFiles()?.filter { it.name !in kept }?.forEach { it.delete() }
                val part = File(folder, file.name + ".part")
                // Pixels of a picture that lives on the GPU cannot be read in place.
                val plain = if (bitmap.config == Bitmap.Config.HARDWARE) bitmap.copy(Bitmap.Config.ARGB_8888, false) else bitmap
                val pixels = IntArray(plain.width * plain.height)
                plain.getPixels(pixels, 0, plain.width, 0, 0, plain.width, plain.height)
                part.writeBytes(WebBrowserExtensionRules.iconBytes(plain.width, plain.height, pixels))
                if (part.renameTo(file)) { icons[extension.id] = file.path; describe() }
            }
        }, { })
    }

    private fun describe() {
        items = JSONArray(known.values.map { extension ->
            val data = extension.metaData
            JSONObject().put("id", extension.id).put("name", name(extension)).put("version", WebBrowserExtensionRules.line(data.version, 24))
                .put("description", WebBrowserExtensionRules.line(data.description, 160)).put("enabled", data.enabled)
                .put("blocked", WebBrowserExtensionRules.blocked(data.disabledFlags)).put("options", !data.optionsPageUrl.isNullOrEmpty())
                .put("action", data.enabled && extension.id in actions).put("icon", icons[extension.id].orEmpty())
        })
        host.changed()
    }

    /** Sites change and extensions follow: without this, one installed today would stay at today's version. */
    private fun updateAll() {
        val controller = runtime?.webExtensionController ?: return
        val preferences = host.preferences ?: return
        val now = System.currentTimeMillis()
        if (closed || known.isEmpty() || !WebBrowserExtensionRules.updateDue(preferences.getLong(CHECKED, 0), now)) return
        preferences.edit().putLong(CHECKED, now).apply()
        known.values.filter { it.metaData.enabled }.forEach { extension ->
            controller.update(extension).accept({ updated ->
                if (updated != null) WebBrowserTrail.mark("web.extensions", "update_done", force = true)
            }, { failure ->
                WebBrowserTrail.mark("web.extensions", "update_failed code=${(failure as? WebExtension.InstallException)?.code ?: 0}", force = true)
            })
        }
    }

    private companion object {
        const val MAX_ASKS = 4
        const val MAX_RESPAWNS = 3
        const val RESPAWN_DELAY_MS = 5_000L
        const val REFUSAL_ECHO_MS = 3_000L
        const val UPDATE_DELAY_MS = 30_000L
        const val ICON_PIXELS = 96
        const val CHECKED = "checked"
    }
}
