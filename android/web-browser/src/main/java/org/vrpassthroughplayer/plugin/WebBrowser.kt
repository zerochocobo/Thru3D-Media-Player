package org.vrpassthroughplayer.plugin

import android.app.Activity
import android.content.pm.ApplicationInfo
import android.media.MediaCodecList
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.view.InputDevice
import android.view.KeyEvent
import android.view.KeyCharacterMap
import android.view.MotionEvent
import android.view.Surface
import android.view.View
import android.view.ViewGroup
import android.view.inputmethod.EditorInfo
import android.view.inputmethod.InputConnection
import android.view.inputmethod.BaseInputConnection
import org.json.JSONArray
import org.json.JSONObject
import org.mozilla.geckoview.AllowOrDeny
import org.mozilla.geckoview.GeckoDisplay
import org.mozilla.geckoview.GeckoPreferenceController
import org.mozilla.geckoview.GeckoResult
import org.mozilla.geckoview.GeckoRuntime
import org.mozilla.geckoview.Autocomplete
import org.mozilla.geckoview.GeckoRuntimeSettings
import org.mozilla.geckoview.GeckoSession
import org.mozilla.geckoview.GeckoSessionSettings
import org.mozilla.geckoview.WebExtension
import org.mozilla.geckoview.WebRequestError
import org.mozilla.geckoview.MediaSession
import org.vrpassthroughplayer.plugin.WebBrowserTabBudget.Memory
import org.vrpassthroughplayer.plugin.WebBrowserTabBudget.Request as TabRequest
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import android.util.AtomicFile
import java.io.File

/** Bounded tabs and peer display slots. All Gecko and Surface calls run on Android UI. */
class WebBrowser(private val activity: () -> Activity?) : AutoCloseable {
    /** UI catalog lookup (English key to the player's language) for pages the browser draws itself. */
    var translate: (String) -> String = { it }
    companion object {
        private const val EXTENSION_ID = "web-video@thru3d.local"
        private const val LONG_TAP_NEVER_MS = 3_600_000
        private const val CONTEXT_WAIT_MS = 600L
        private const val PICK_CLICK_GUARD_MS = 1500L
        private const val SELECTION_WAIT_MS = 700L
        private const val NATIVE_APP = "thru3d_video"
        // Gecko owns a profile separate from Android WebView; account login pages share it, except
        // the ones that sign in privately (GeckoLoginSession.privateMode).
        // A process has one runtime; recreating an Activity closes its sessions, not Gecko itself.
        private var runtime: GeckoRuntime? = null
        internal lateinit var proxyStartup: GeckoProxyStartup
            private set
        private var runtimeViewport: WebBrowserViewport? = null
        /** Saved website logins, shared by the process's one Gecko profile. */
        internal var logins: WebBrowserLogins? = null
        @Synchronized private fun viewport(lowEnd: Boolean = false, units: Int? = null): WebBrowserViewport =
            runtimeViewport ?: (if (units == null) WebBrowserViewport(lowEnd) else WebBrowserViewport(lowEnd, units))
                .also { runtimeViewport = it }
        internal fun loginViewport(): WebBrowserViewport = viewport()
        // Select once before Gecko starts: its density and screen size are process-wide.
        // The returned units keep Godot in sync if an earlier non-UI request already
        // created the runtime; a changed choice applies after the next app start.
        internal fun configureViewport(lowEnd: Boolean, units: Int): Int = viewport(lowEnd, units).pixelUnits
        // WebXR pages take a different Gecko (WebVrNative.prepare), also chosen once per process. Off, the
        // browser starts exactly as without the feature.
        private var webVrWanted = false
        private var webVrRunning = false
        /** Whether WebXR is, or will be, there in this process. */
        @Synchronized internal fun configureWebVr(on: Boolean): Boolean {
            if (runtime == null) webVrWanted = on
            return if (runtime == null) webVrWanted else webVrRunning
        }
        /** Gecko reads and writes saved logins through this; it only saves what the user confirmed. */
        private fun loginStorage(store: WebBrowserLogins) = object : Autocomplete.StorageDelegate {
            override fun onLoginFetch(domain: String): GeckoResult<Array<Autocomplete.LoginEntry>> =
                GeckoResult.fromValue(store.fetch(domain).also { found ->
                    if (found.isNotEmpty()) WebBrowserTrail.mark("web.login", "fetch logins=${found.size} named=${found.count { it.username.isNotEmpty() }}")
                }.map { login ->
                    Autocomplete.LoginEntry.Builder().guid(login.guid).origin(login.origin).formActionOrigin(login.formActionOrigin.ifEmpty { null })
                        .httpRealm(login.httpRealm.ifEmpty { null }).username(login.username).password(login.password).build()
                }.toTypedArray())
            override fun onLoginSave(login: Autocomplete.LoginEntry) {
                store.save(login.origin, login.formActionOrigin.orEmpty(), login.httpRealm.orEmpty(), login.username.orEmpty(),
                    login.password.orEmpty(), login.guid, System.currentTimeMillis())
            }
            override fun onLoginUsed(login: Autocomplete.LoginEntry, usedFields: Int) = store.used(login.guid, System.currentTimeMillis())
        }
        /** One process runtime; login sessions have no ordinary tab delegates. */
        internal fun engine(owner: Activity): GeckoRuntime {
            check(Looper.myLooper() == Looper.getMainLooper())
            NetworkProxy.initialize(owner.applicationContext)
            val profile = viewport()
            runtime?.let { return it }
            val settings = GeckoRuntimeSettings.Builder()
            webVrRunning = webVrWanted && WebVrNative.prepare(owner, settings)
            return GeckoRuntime.create(owner.applicationContext,
                settings.remoteDebuggingEnabled(false).consoleOutput(false)
                    .displayDensityOverride(profile.density).displayDpiOverride(profile.dpi)
                    .screenSizeOverride(profile.width, profile.height).loginAutofillEnabled(true)
                    // Mozilla's store installs through navigator.mozAddonManager, which only its own pages get.
                    .extensionsWebAPIEnabled(true).build()).also {
                    proxyStartup = GeckoProxyStartup(NetworkProxy.browser)
                    runtime = it
                    proxyStartup.start()
                    val store = WebBrowserLogins.open(owner.applicationContext).also { saved -> logins = saved }
                    it.autocompleteStorageDelegate = loginStorage(store)
                    // Gecko otherwise offers AV1 through its software decoder, so sites such as
                    // Bilibili pick it on XR2 Gen 1 headsets (Quest 2, PICO Neo3, QIYU) and the CPU
                    // decode starves rendering. Without AV1 they serve HEVC/H.264, decoded in hardware.
                    // Bilibili also reads the WebRTC codec list: with only the media pref off it still
                    // chose AV1 (Quest 3, 2026-11-17). Default branch of this process only; a
                    // debuggable build can force it via a file.
                    if (!hardwareAv1() || forcedNoAv1(owner)) for (pref in listOf("media.av1.enabled", "media.webrtc.codec.video.av1.enabled"))
                        GeckoPreferenceController.setGeckoPref(pref, false, GeckoPreferenceController.PREF_BRANCH_DEFAULT)
                    // Private pages otherwise see only the fonts Gecko lists for the system language, and on
                    // PICO 4 Ultra Chinese turned into boxes (2026-11-02). Private windows and the private
                    // sign-in windows get the same fonts and protections as ordinary tabs without this.
                    GeckoPreferenceController.setGeckoPref("privacy.fingerprintingProtection.pbmode", false, GeckoPreferenceController.PREF_BRANCH_DEFAULT)
                    // Right clicks only come from pick mode: a page that cancels contextmenu must not
                    // hide what the user asked to save.
                    GeckoPreferenceController.setGeckoPref("dom.event.contextmenu.enabled", false, GeckoPreferenceController.PREF_BRANCH_DEFAULT)
                    // A trigger or pinch held on the page is a touch held still, and after this delay Gecko
                    // makes it a long tap: a context menu instead of the click on release. A slow pinch
                    // with the eyes aiming is held that long. The right click has its own way in (pick
                    // mode's mouse button), so a held touch never becomes one.
                    GeckoPreferenceController.setGeckoPref("ui.click_hold_context_menus.delay", LONG_TAP_NEVER_MS, GeckoPreferenceController.PREF_BRANCH_DEFAULT)
                }
        }
        private fun hardwareAv1(): Boolean = MediaCodecList(MediaCodecList.REGULAR_CODECS).codecInfos.any { codec ->
            !codec.isEncoder && codec.isHardwareAccelerated && codec.supportedTypes.any { it.equals("video/av01", true) }
        }
        private fun forcedNoAv1(owner: Activity): Boolean =
            (owner.applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE) != 0 &&
                File(owner.filesDir, "browser_no_av1").exists()
    }
    private class Tab(val id: Int, var session: GeckoSession, var window: Int, val opener: Int = 0, val incognito: Boolean = false) {
        var openerLinked = opener != 0
        var awake = true
        var savedState: GeckoSession.SessionState? = null
        var parkedReturn: JSONObject? = null
        var touched = 0L
        var protectedInput = false
        var pendingUrl: String? = null
        var url = "about:blank"
        var title = ""
        var progress = 0
        var loading = false
        var startPage = true
        var back = false
        var forward = false
        var editing = false
        var keyboardVisible = false
        var keyboardManual = false
        var editor: InputConnection? = null
        var editorAction = EditorInfo.IME_ACTION_UNSPECIFIED
        var editorType = 0
        var error = ""
        var navigation = 0L
        var playback: MediaSession? = null
        var playing = false
        var pauseToken = 0L
        var lastMediaReport = 0L
        var pauseWasPlaying = false
        var pauseHasDom = false
        val pauseReports = mutableMapOf<WebExtension.Port, Pair<Long, Boolean>>()
        val ports = mutableMapOf<WebExtension.Port, Long>()
        val media = mutableMapOf<WebExtension.Port, JSONArray>()
        val fullscreen = WebBrowserFullscreen()
        var fullscreenPort: WebExtension.Port? = null
        var restorePosition: Pair<Double, Boolean>? = null
        var restoreThroughScript = false
        var restoreOrigin = ""
        var capturedFullscreenRequest = 0L
        /** Focus video: every frame's video geometry for one request, gathered for Godot to choose. */
        var videoLocate: JSONObject? = null
        // P0 is per-tab and process-local. Production remains on the verified backend
        // until the pinned Gecko response/SPA and device playback gates have passed.
        var bilibiliProbe = "off"
        var douyinCaptureEnabled = true
        val sources = mutableMapOf<WebExtension.Port, JSONArray>()
        val weiboClicks = mutableMapOf<WebExtension.Port, Long>()
        var weiboRequest = 0L
        var weiboSelection = ""
        val bilibiliClicks = mutableMapOf<WebExtension.Port, Long>()
        val tencentClicks = mutableMapOf<WebExtension.Port, Long>()
        val miguClicks = mutableMapOf<WebExtension.Port, Long>()
        val cctvClicks = mutableMapOf<WebExtension.Port, Long>()
        val mangoClicks = mutableMapOf<WebExtension.Port, Long>()
        val youkuClicks = mutableMapOf<WebExtension.Port, Long>()
        val niconicoClicks = mutableMapOf<WebExtension.Port, Long>()
        val twitchClicks = mutableMapOf<WebExtension.Port, Long>()
        val tiktokClicks = mutableMapOf<WebExtension.Port, Long>()
        val instagramClicks = mutableMapOf<WebExtension.Port, Long>()
        val instagramReturns = mutableMapOf<String,Pair<WebExtension.Port,JSONObject>>()
        val tedClicks = mutableMapOf<WebExtension.Port, Long>()
        val redbullClicks = mutableMapOf<WebExtension.Port, Long>()
        val streamableClicks = mutableMapOf<WebExtension.Port, Long>()
        val redditClicks = mutableMapOf<WebExtension.Port, Long>()
        val naverReturns = mutableMapOf<String,Pair<WebExtension.Port,JSONObject>>()
        val naverClicks = mutableMapOf<WebExtension.Port, Long>()
        val archiveClicks = mutableMapOf<WebExtension.Port, Long>()
        val odyseeClicks = mutableMapOf<WebExtension.Port, Long>()
        val dailymotionClicks = mutableMapOf<WebExtension.Port, Long>()
        val iqiyiClicks = mutableMapOf<WebExtension.Port, Long>()
        val douyinClicks = mutableMapOf<WebExtension.Port, Long>()
        var betaRequest = 0L
        var betaSelection = ""
        var fullScreen = false
        val pageBetaVisibility = WebBrowserBetaVisibility()
        val render = WebBrowserRenderWatch()
        /** WebBrowserLoadError reason of the last failed load; the failed address while its error page loads. */
        var errorReason = ""
        var errorPage = ""
        var errorPageAt = 0L
        var httpStatus = 0
        var httpStatusUrl = ""
        val mediaTrace = mutableMapOf<WebExtension.Port, MediaTrace>()
        /** The page's open `<select>` list, alert() or confirm(), drawn by Godot until answered. */
        var prompt: WebBrowserPrompt? = null
        /** Pick mode: what the last click landed on, offered as a menu until chosen. */
        var element: WebBrowserPick.Element? = null
        /** A sent login waiting for Save or Never: kept through the redirect after signing in, like a browser's key icon. */
        var loginOffer: WebBrowserLogins.Offer? = null
        /** The navigation whose account choice was already offered: one ask per page, then the fields are the user's. */
        var loginSelectNavigation = -1L
        /** A pick-mode right click is on its way; only then does Gecko's context menu open ours. */
        var contextArmed = 0L
        /** When the last pick-mode right click was sent; a link it lands on must not load. */
        var pickClickAt = 0L
        /** An extension's popup: the page under it stays the extensions' active tab. */
        var extensionPopup = false
        /** The extension that opened this tab, which may also close it. */
        var extensionOwner = ""
    }
    private class MediaTrace(val videos: Int, val playing: Int, val ready: Long, val error: Long,
        val activeFrames: Map<Long, WebBrowserVideoFrames>)
    private val ui = Handler(Looper.getMainLooper())
    private val closed = AtomicBoolean(false)
    private val exiting = AtomicBoolean(false)
    private val tabs = mutableListOf<Tab>()
    private val playbackHold = WebBrowserPlaybackHold()
    private fun syncPlaybackPriority() {
        // Inactive releases drawing/decoding resources, but must not demote the
        // one document promised for return to an expendable background process.
        tabs.filter { it.awake }.forEach { tab -> tab.session.setPriorityHint(
            if (playbackHold.protects(tab.id, tab.navigation)) GeckoSession.PRIORITY_HIGH else GeckoSession.PRIORITY_DEFAULT) }
    }
    private class PendingRetention(val owner: WebBrowserPlaybackHold.Owner, val ports: Set<WebExtension.Port>,
        val ticket: WebBrowserMediaRelease.Ticket) { val suspended = mutableSetOf<WebExtension.Port>() }
    private var pendingRetention: PendingRetention? = null
    private class MediaReadback(val tab: Tab, val navigation: Long, val ports: Set<WebExtension.Port>,
        val result: java.util.concurrent.CompletableFuture<JSONObject>) { val received = mutableSetOf<WebExtension.Port>() }
    private val mediaReadbacks = mutableMapOf<String, MediaReadback>()
    private fun invalidatePlaybackHold(tab: Tab) {
        playbackHold.invalidate(tab.id)
        syncPlaybackPriority()
        pendingRetention?.takeIf { it.owner.tab == tab.id }?.let { it.ticket.complete(false); pendingRetention = null }
    }
    private var extension: WebExtension? = null
    private val cookies = WebBrowserCookies()
    private var extensionState = "pending"
    private class Window(val id: Int) {
        var tab = 0
        /** Pick mode is on in this window: its page swallows clicks (see media.js). */
        var picking = false
        var display: GeckoDisplay? = null
        var owner: Tab? = null
        var drawCallback: Runnable? = null
        var surface: Surface? = null
        var width = 1280
        var height = 800
        var generation = 0L
        var detachedThrough = 0L
        var needsSurface = false
    }
    private val windows = (1..WebBrowserTabBudget.MAX_TABS).map(::Window)
    private val windowLimit: Int get() = if (viewport().lowEnd) 2 else WebBrowserTabBudget.MAX_TABS
    private var changingLayout = false
    private var layoutRevision = 0L
    /** A window's tabs are either all private or all ordinary; an empty one takes the kind of its first tab. */
    private fun incognito(windowId: Int) = tabs.any { it.window == windowId && it.incognito }
    private fun freeWindow(): Int? = (1..windowLimit).firstOrNull { id -> tabs.none { it.window == id } }
    private var focusedWindow = 1
    private var nextTabId = 0
    private var nextBetaRequest = 0L
    private var operationError = ""
    private fun window(id: Int = focusedWindow) = windows.first { it.id == id }
    private fun current(): Tab? = tabs.firstOrNull { it.id == window().tab }
    private fun displayed(tab: Tab): Boolean = active && tab.awake && window(tab.window).tab == tab.id
    private var active = false
    private var downTime = 0L
    /** Pick mode's held left button (a text selection drag), separate from touch input. */
    private var mouseDownTime = 0L
    private class SelectionRead(val tab: Tab, val navigation: Long, val request: Long, val ports: Set<WebExtension.Port>) {
        val texts = mutableMapOf<WebExtension.Port, String>()
    }
    private var selectionRead: SelectionRead? = null
    private var selectionSerial = 0L
    /** Pick mode's current click: the request the page's top frame answers with what lies under it. */
    private var pickRequest = 0L
    /** One-off result for Godot's address bar: copied, nothing selected, cannot save. */
    private var pageNotice = JSONObject()
    private var noticeSerial = 0L
    private fun notice(kind: String, count: Int = 0) {
        pageNotice = JSONObject().put("serial", ++noticeSerial).put("kind", kind).put("count", count); publish()
    }
    private var input: BrowserInput? = null
    @Volatile private var customKeyboard = false
    private val keyboardSession = WebBrowserKeyboardSession()
    private var keyboardShowSerial = 0L
    private var keyboardEditorSerial = 0L
    private var library: WebBrowserLibrary? = null
    private var networkPolicy: WebBrowserNetworkPolicy? = null
    private var recordHistory = false
    @Volatile private var libraryState = "{\"bookmarks\":[],\"history\":[]}"
    private val downloads = WebBrowserDownloads(WebBrowserDownloads.MediaStoreSink { activity()?.applicationContext }) {
        ui.post { if (!closed.get()) publish() }
    }
    private val libraryRequest = java.util.concurrent.atomic.AtomicInteger()
    private val historyWriter = java.util.concurrent.Executors.newSingleThreadExecutor { Thread(it, "BrowserHistory").apply { isDaemon = true } }
    @Volatile private var libraryResult = "{}"
    @Volatile private var bookmarkServiceContext: android.content.Context? = null
    private val bookmarkShare = WebBookmarkShare(
        asset = { path -> activity()?.assets?.open(path)?.use { it.readBytes() } ?: error("asset") },
        handle = { request, alive ->
            val result = java.util.concurrent.CompletableFuture<JSONObject>()
            ui.post {
                if (!result.isDone) {
                    val response = try {
                        if (closed.get() || !alive()) JSONObject().put("error", "expired")
                        else (store()?.remote(request) ?: JSONObject().put("error", "storage_failed")).also { publishLibrary() }
                    } catch (_: Exception) { JSONObject().put("error", "storage_failed") }
                    result.complete(response)
                }
            }
            try { result.get(5, TimeUnit.SECONDS) }
            catch (_: Exception) { result.cancel(false); JSONObject().put("error", "storage_failed") }
        },
        onStop = {
            bookmarkServiceContext?.let { WebBookmarkService.end(it) }
            bookmarkServiceContext = null
        }
    )
    @Volatile private var state = "{}"
    init { WebBrowserSurfaceBridge.install(this) }

    // Called from Godot's main thread several times per second: append, never reparse.
    @Volatile private var memoryCheckedAt = 0L
    @Volatile private var memoryTight = false
    /** Refresh on admission. Only the frequent status polls reuse the two-second sample. */
    private fun readMemory(): Memory {
        val manager = activity()?.getSystemService(android.content.Context.ACTIVITY_SERVICE) as? android.app.ActivityManager
        val info = android.app.ActivityManager.MemoryInfo()
        val memory = when {
            manager == null || runCatching { manager.getMemoryInfo(info) }.isFailure -> Memory.TIGHT
            info.lowMemory -> Memory.LOW
            info.availMem <= 0 || info.availMem < info.threshold * 2 -> Memory.TIGHT
            else -> Memory.NORMAL
        }
        memoryTight = memory != Memory.NORMAL
        memoryCheckedAt = SystemClock.uptimeMillis()
        return memory
    }
    private fun memoryTight(): Boolean {
        if (SystemClock.uptimeMillis() - memoryCheckedAt > 2000) readMemory()
        return memoryTight
    }
    fun snapshot(): String = state.dropLast(1) + (if (state.length > 2) "," else "") + "\"session_ready\":" + cookies.isReady() + ",\"memory_tight\":" + memoryTight() + "}"
    /** Debug worker-only readback. Never activates, reloads, resumes or releases a held page. */
    fun refreshMediaForDiagnostics(): JSONObject {
        check(Looper.myLooper() != Looper.getMainLooper())
        val result = java.util.concurrent.CompletableFuture<JSONObject>()
        ui.post {
            try {
                check(mediaDiagnosticsEnabled() && !closed.get())
                check(mediaReadbacks.isEmpty())
                val tab = current() ?: error("No current tab")
                val ports = tab.ports.filterValues { it == tab.navigation }.keys.toSet()
                check(tab.awake && ports.isNotEmpty())
                val request = java.util.UUID.randomUUID().toString()
                mediaReadbacks[request] = MediaReadback(tab, tab.navigation, ports, result)
                ui.postDelayed({ mediaReadbacks.remove(request)?.result?.completeExceptionally(IllegalStateException("Media readback timed out")) }, 4000)
                ports.forEach { it.postMessage(JSONObject().put("action", "snapshot").put("snapshot_request", request)) }
            } catch (error: Exception) { result.completeExceptionally(error) }
        }
        return result.get(5, TimeUnit.SECONDS)
    }
    /** Worker-only snapshot. Signed media locations never enter publish()/Godot/history. */
    fun mediaForExtraction(url: String): JSONObject? {
        return mediaForSelectedExtraction(url, "")
    }
    private fun extractionSources(tab: Tab): List<JSONObject> =
        tab.sources.values.flatMap { list -> (0 until list.length()).map { list.getJSONObject(it) } }

    fun mediaForSelectedExtraction(url: String, selection: String): JSONObject? {
        check(Looper.myLooper() != Looper.getMainLooper())
        val result = java.util.concurrent.CompletableFuture<JSONObject?>()
        ui.post {
            val tab = current()
            val candidates = if (!closed.get() && active && tab != null && (tab.url == url || selection.isNotEmpty() &&
                sameHandoffPage(tab.url, url))) extractionSources(tab) else emptyList()
            val chosen = if (selection.isEmpty()) WebBrowserMediaPolicy.extractionCandidate(candidates)
                else WebBrowserMediaPolicy.selectedCandidate(candidates, selection)
            result.complete(chosen?.let { JSONObject(it.toString()).put("title", tab?.title.orEmpty()) })
        }
        return result.get(5, TimeUnit.SECONDS)
    }
    /** The shown tab and its address, for handoffs resolved from the address rather than a captured stream. */
    fun pageForExtraction(): Pair<Int, String>? {
        check(Looper.myLooper() != Looper.getMainLooper())
        val result = java.util.concurrent.CompletableFuture<Pair<Int, String>?>()
        ui.post { result.complete(current()?.takeIf { !closed.get() && active }?.let { it.id to it.url }) }
        return result.get(5, TimeUnit.SECONDS)
    }
    fun cookiesForExtraction(url: String): JSONArray {
        check(Looper.myLooper() != Looper.getMainLooper())
        val started = java.util.concurrent.CompletableFuture<Unit>()
        ui.post {
            try { check(!closed.get() && ensure() != null); started.complete(Unit) }
            catch (error: Exception) { started.completeExceptionally(error) }
        }
        started.get(10, java.util.concurrent.TimeUnit.SECONDS)
        return cookies.snapshot(url)
    }
    /** Worker-only, asked once as a handoff begins: the private window's own cookies when [url] is the page
     * shown there, null for an ordinary page. A private page never falls back to the ordinary sign-ins. */
    fun privateCookiesForExtraction(url: String): ((String) -> JSONArray)? {
        check(Looper.myLooper() != Looper.getMainLooper())
        val result = java.util.concurrent.CompletableFuture<Boolean>()
        ui.post { result.complete(!closed.get() && current()?.let { it.incognito && sameHandoffPage(it.url, url) } == true) }
        return if (result.get(5, TimeUnit.SECONDS)) { address -> cookies.snapshot(address, incognito = true) } else null
    }
    fun captureFrame(done: (android.graphics.Bitmap?) -> Unit) {
        if (closed.get()) { done(null); return }
        dispatch {
            val current = window().display
            if (current == null) done(null)
            else current.capturePixels().accept({ bitmap -> done(bitmap) }, { _ -> done(null) })
        }
    }
    fun librarySnapshot(): String {
        val completed = libraryResult
        // The library republishes itself on every change; only the first read loads it.
        if (library == null) dispatch { store(); publishLibrary() }
        // Up to 1000 bookmarks are polled every second: append, never reparse on Godot's thread.
        return libraryState.dropLast(1) + ",\"operation\":" + completed + ",\"share\":" + bookmarkShare.status() + "}"
    }
    fun editLibrary(value: String): Int {
        if (closed.get() || value.length > 8 * 1024 * 1024) return -1
        val id = libraryRequest.incrementAndGet()
        ui.post {
            val error = try {
                if (closed.get()) "storage_failed" else {
                    val request = JSONObject(value)
                    when (request.optString("action")) {
                        "share_start" -> startBookmarkShare(request)
                        "share_stop" -> { bookmarkShare.close(); "" }
                        else -> store()?.edit(request) ?: "storage_failed"
                    }
                }
            } catch (_: Exception) { "storage_failed" }
            publishLibrary()
            libraryResult = JSONObject().put("id", id).put("state", if (error.isEmpty()) "saved" else "error")
                .put("error", error).toString()
        }
        return id
    }
    private fun startBookmarkShare(request: JSONObject): String {
        store() ?: return "storage_failed"
        if (bookmarkShare.status().optBoolean("active")) return ""
        val error = bookmarkShare.start(request.optBoolean("require_code", false))
        if (error.isNotEmpty()) return error
        return try {
            val context = activity()?.applicationContext ?: error("activity")
            // English has no file of its own.
            val texts = WebBookmarkShare.texts("/ui/${request.optString("language")}.json")?.let { path ->
                runCatching { context.assets.open(path).bufferedReader().use { JSONObject(it.readText()) } }.getOrNull() }
            val title = texts?.optString("Manage over Wi-Fi", "Manage over Wi-Fi") ?: "Manage over Wi-Fi"
            bookmarkServiceContext = context
            WebBookmarkService.begin(context, title) { bookmarkShare.close() }
            if (!bookmarkShare.status().optBoolean("active")) { WebBookmarkService.end(context); bookmarkServiceContext = null }
            ""
        } catch (_: Exception) { bookmarkShare.close(); "share_unavailable" }
    }
    fun setHistoryEnabled(enabled: Boolean) = dispatch { recordHistory = enabled; library?.recordHistory = enabled }
    fun clearHistory() = dispatch { store()?.clearHistory(); publishLibrary() }

    /** The website data list while Godot shows it: {state, sites, total}, null when closed. */
    private var siteData: JSONObject? = null
    private var siteDataSerial = 0
    private fun showSiteData(open: Boolean) {
        siteDataSerial++
        siteData = null
        if (open) { ensure(); readSiteData(siteDataSerial) }
        publish()
    }
    /** Keeps the last list on screen while it is read again. */
    private fun siteDataState(name: String) {
        siteData = JSONObject().put("state", name).put("sites", siteData?.optJSONArray("sites") ?: JSONArray())
            .put("total", siteData?.optInt("total") ?: 0)
        publish()
    }
    private fun readSiteData(serial: Int, tries: Int = 0) {
        if (serial != siteDataSerial) return
        siteDataState("loading")
        if (!cookies.isReady()) {
            // The extension connects a moment after the browser's first page.
            if (extensionState == "failed" || tries >= 40) siteDataState("failed")
            else ui.postDelayed({ if (!closed.get()) readSiteData(serial, tries + 1) }, 250)
            return
        }
        val root = activity()?.applicationContext?.let { File(it.filesDir, "mozilla") } ?: return siteDataState("failed")
        historyWriter.execute {
            val stored = runCatching { WebBrowserSites.stored(root) }.getOrDefault(JSONArray())
            ui.post {
                if (closed.get() || serial != siteDataSerial) return@post
                cookies.sites(stored) { found ->
                    if (closed.get() || serial != siteDataSerial) return@sites
                    if (found == null) { siteDataState("failed"); return@sites }
                    val history = store()?.snapshot()?.optJSONArray("history") ?: JSONArray()
                    siteData = JSONObject().put("state", "ready").put("total", found.length())
                        .put("sites", WebBrowserSites.ordered(found, (0 until history.length()).map { history.getJSONObject(it).optString("url") }))
                    publish()
                }
            }
        }
    }
    /** Signs out of [site] and forgets its data, or every site's when null, then reads the list again. */
    private fun clearSiteData(site: String?) {
        if (site != null && !WebBrowserSites.valid(site)) return
        ensure()
        val storage = runtime?.storageController ?: return
        val serial = ++siteDataSerial
        val shown = siteData != null
        if (shown) siteDataState("clearing")
        val done = { failed: Boolean ->
            if (!closed.get()) {
                if (failed) notice("site_data_failed")
                else tabs.filter { it.awake && !it.incognito && WebBrowserAddress.navigable(it.url) && !it.protectedInput &&
                    !playbackHold.protects(it.id, it.navigation) && (site == null || WebBrowserSites.covers(site, it.url)) }
                    .forEach { it.session.reload() } // A page left standing would go on as signed in.
                if (shown && siteDataSerial == serial) readSiteData(serial)
            }
        }
        (if (site == null) storage.clearData(WebBrowserSites.CLEAR) else storage.clearDataFromBaseDomain(site, WebBrowserSites.CLEAR))
            .accept({ ui.post { done(false) } }, { ui.post { done(true) } })
    }

    private fun store(): WebBrowserLibrary? {
        library?.let { return it }
        val app = activity()?.applicationContext ?: return null
        val directory = File(app.filesDir, "browser").also { it.mkdirs() }
        val file = AtomicFile(File(directory, "library.json"))
        val saved = runCatching { file.openRead().use { stream ->
            if (stream.channel.size() > 16 * 1024 * 1024) "{}" else stream.readBytes().toString(Charsets.UTF_8)
        } }.getOrDefault("{}")
        // Every write carries a sequence; an older queued visit never overwrites a newer edit.
        val sequence = java.util.concurrent.atomic.AtomicLong()
        var written = 0L
        fun write(json: String, at: Long) = synchronized(file) {
            if (at <= written) return@synchronized
            val output = file.startWrite()
            try { output.write(json.toByteArray(Charsets.UTF_8)); file.finishWrite(output); written = at }
            catch (error: Exception) { file.failWrite(output); throw error }
        }
        return WebBrowserLibrary(saved, saveLater = { json ->
            // Page-load visits must not fsync on the UI thread Gecko also uses.
            val at = sequence.incrementAndGet()
            historyWriter.execute { runCatching { write(json, at) } }
        }) { json -> write(json, sequence.incrementAndGet()) }.also {
            it.recordHistory = recordHistory; library = it
            val items = it.snapshot().getJSONArray("bookmarks")
            publishedPreviews = (0 until items.length()).map { index -> items.getJSONObject(index).optString("preview") }
                .filter { token -> token.matches(Regex("[a-f0-9]{32}")) }.toSet()
            val retained = publishedPreviews
            val previews = File(directory, "previews")
            historyWriter.execute {
                previews.listFiles()?.filter { image -> image.name.matches(Regex("[a-f0-9]{32}\\.jpg")) && image.nameWithoutExtension !in retained }
                    ?.forEach { image -> image.delete() }
            }
        }
    }
    private var publishedPreviews = emptySet<String>()
    private fun previewDirectory(): File? = activity()?.applicationContext?.let { File(it.filesDir, "browser/previews") }
    private fun publishLibrary() {
        val snapshot = library?.snapshot() ?: return
        val items = snapshot.getJSONArray("bookmarks")
        val directory = previewDirectory()
        val retained = mutableSetOf<String>()
        for (i in 0 until items.length()) {
            val item = items.getJSONObject(i)
            val token = item.optString("preview")
            if (token.matches(Regex("[a-f0-9]{32}")) && directory != null) {
                retained.add(token)
                item.put("preview_path", File(directory, "$token.jpg").absolutePath)
            }
        }
        val removed = publishedPreviews - retained
        publishedPreviews = retained
        if (directory != null && removed.isNotEmpty()) historyWriter.execute {
            removed.forEach { File(directory, "$it.jpg").delete() }
        }
        libraryState = snapshot.toString()
    }

    private var bookmarkCaptures = 0
    /** Explicit bookmark capture: source pixels from this window, before any library overlay. */
    private fun bookmarkWithPreview(id: Int, request: JSONObject) {
        val slot = window(id)
        val tab = tabs.firstOrNull { it.id == slot.tab } ?: return
        val store = store() ?: return
        val old = store.bookmarkEntry(tab.url)
        operationError = try {
            store.edit(JSONObject().put("action", "toggle_bookmark").put("url", tab.url).put("title", tab.title))
        } catch (_: Exception) { "storage_failed" }
        publishLibrary(); publish()
        if (old != null || operationError.isNotEmpty() || bookmarkCaptures >= 2) return
        val entry = store.bookmarkEntry(tab.url) ?: return
        val display = slot.display ?: return
        val page = tab.url; val navigation = tab.navigation
        val directory = previewDirectory() ?: return
        val crop = request.optJSONArray("crop")
        val values = (0..3).map { crop?.optDouble(it, Double.NaN) ?: listOf(0.0, 0.0, 1.0, 1.0)[it] }
        if (values.any { !it.isFinite() } || values[0] < 0 || values[1] < 0 || values[2] <= 0 || values[3] <= 0 ||
            values[0] + values[2] > 1.00001 || values[1] + values[3] > 1.00001) return
        val capture = runCatching { display.capturePixels() }.getOrNull() ?: return
        bookmarkCaptures++
        capture.accept({ bitmap ->
            if (bitmap == null) { bookmarkCaptures--; return@accept }
            if (closed.get() || tab.url != page || tab.navigation != navigation || slot.tab != tab.id || slot.display !== display) {
                bookmarkCaptures--; bitmap.recycle(); return@accept
            }
            historyWriter.execute {
                val token = java.util.UUID.randomUUID().toString().replace("-", "")
                val file = File(directory, "$token.jpg")
                val saved = runCatching {
                    val x = (values[0] * bitmap.width).toInt().coerceIn(0, bitmap.width - 1)
                    val y = (values[1] * bitmap.height).toInt().coerceIn(0, bitmap.height - 1)
                    val width = (values[2] * bitmap.width).toInt().coerceIn(1, bitmap.width - x)
                    val height = (values[3] * bitmap.height).toInt().coerceIn(1, bitmap.height - y)
                    val cut = android.graphics.Bitmap.createBitmap(bitmap, x, y, width, height)
                    val scale = minOf(1.0, 384.0 / maxOf(width, height))
                    val small = android.graphics.Bitmap.createScaledBitmap(cut, maxOf(1, (width * scale).toInt()), maxOf(1, (height * scale).toInt()), true)
                    try {
                        check(directory.isDirectory || directory.mkdirs())
                        file.outputStream().use { check(small.compress(android.graphics.Bitmap.CompressFormat.JPEG, 82, it)) }
                    } finally { if (small !== cut) small.recycle(); if (cut !== bitmap) cut.recycle() }
                }.isSuccess
                bitmap.recycle()
                ui.post {
                    bookmarkCaptures--
                    val attached = saved && !closed.get() && runCatching { store.attachPreview(entry, token) }.getOrDefault(false)
                    if (!attached) historyWriter.execute { file.delete() }
                    else publishLibrary()
                }
            }
        }, { _ -> bookmarkCaptures--; Unit })
    }
    private fun networkPolicy(): WebBrowserNetworkPolicy? {
        networkPolicy?.let { return it }
        val app = activity()?.applicationContext ?: return null
        val preferences = app.getSharedPreferences("browser-network-media", android.content.Context.MODE_PRIVATE)
        return WebBrowserNetworkPolicy(preferences.getString("origins", "{}").orEmpty(), { value ->
            check(preferences.edit().putString("origins", value).commit())
        }).also { networkPolicy = it }
    }
    private fun bilibiliEligible(tab: Tab) = networkPolicy()?.bilibiliEnabled(tab.url) == true
    // Prepare the explicitly selectable Beta route while the page loads; selection is
    // separate from observation so the existing player button keeps its old backend.
    private fun bilibiliEnabled(tab: Tab) = tab.bilibiliProbe !in setOf("uncapped", "network") && bilibiliEligible(tab)
    private fun douyinEnabled(tab: Tab) = WebBrowserDouyin.enabled(tab.url, tab.douyinCaptureEnabled)
    private fun networkEnabled(tab: Tab) = networkPolicy()?.enabled(tab.url) == true || tab.bilibiliProbe == "network" && bilibiliEligible(tab)
    /** Debug-only A/B/C/P0b comparison; no persistent preference, reload or account changes. */
    fun configureBilibiliProbe(tabId: Int, mode: String) {
        check(Looper.myLooper() == Looper.getMainLooper())
        check((activity()?.applicationInfo?.flags ?: 0) and android.content.pm.ApplicationInfo.FLAG_DEBUGGABLE != 0)
        require(mode in setOf("off", "uncapped", "network", "adapter"))
        val tab = current() ?: error("No focused tab")
        require(tab.id == tabId && (mode == "off" || bilibiliEligible(tab)))
        tab.bilibiliProbe = mode; tab.sources.clear(); tab.media.clear()
        sendNetworkPolicy(tab); publish()
    }
    /** Debug-only process-local override; normal Beta capture is enabled by default. */
    fun configureDouyinProbe(tabId: Int, enabled: Boolean) {
        check(Looper.myLooper() == Looper.getMainLooper())
        check((activity()?.applicationInfo?.flags ?: 0) and android.content.pm.ApplicationInfo.FLAG_DEBUGGABLE != 0)
        val tab = tabs.firstOrNull { it.id == tabId } ?: if (!enabled) return else error("Unknown tab")
        require(!enabled || current() === tab && WebBrowserDouyin.document(tab.url))
        tab.douyinCaptureEnabled = enabled; tab.sources.clear(); tab.media.clear()
        sendNetworkPolicy(tab); publish()
    }
    private fun pageBetaVisibility(tab: Tab) = JSONObject().put("action", "page_beta_visibility")
        .put("visible", displayed(tab) && tab.pageBetaVisibility.visible(tab.window, tab.navigation, tab.fullScreen))
    private fun sendPageBetaVisibility(tab: Tab) {
        val message = pageBetaVisibility(tab)
        tab.ports.keys.forEach { port -> runCatching { port.postMessage(message) } }
    }
    private fun pickMode(tab: Tab) = JSONObject().put("action", "pick_mode")
        .put("on", windows.firstOrNull { it.id == tab.window && it.tab == tab.id }?.picking == true)
    private fun sendPickMode(tab: Tab) {
        val message = pickMode(tab)
        tab.ports.keys.forEach { runCatching { it.postMessage(message) } }
    }
    private fun setPicking(id: Int, on: Boolean) {
        val slot = windows.firstOrNull { it.id == id } ?: return
        if (slot.picking == on) return
        slot.picking = on
        tabs.firstOrNull { it.id == slot.tab }?.let(::sendPickMode)
    }
    private fun networkPolicy(tab: Tab) = JSONObject().put("action", "network_policy").put("enabled", networkEnabled(tab))
            .put("tencent",WebBrowserTencent.enabled(tab.url)).put("mango",WebBrowserMango.enabled(tab.url)).put("migu",WebBrowserMigu.page(tab.url)!=null).put("cctv",WebBrowserCctv.page(tab.url)).put("youku",WebBrowserYouku.enabled(tab.url)).put("iqiyi",WebBrowserIqiyi.enabled(tab.url)).put("niconico",WebBrowserNiconico.observing(tab.url)).put("twitch",WebBrowserTwitch.enabled(tab.url)).put("tiktok",WebBrowserTikTok.observing(tab.url)).put("instagram",WebBrowserInstagram.observing(tab.url)).put("ted",WebBrowserTed.observing(tab.url)).put("redbull",WebBrowserRedBull.observing(tab.url)).put("naver",WebBrowserNaver.observing(tab.url)).put("reddit",WebBrowserReddit.observing(tab.url)).put("streamable",WebBrowserStreamable.observing(tab.url)).put("archive",WebBrowserArchive.observing(tab.url)).put("odysee",WebBrowserOdysee.observing(tab.url)).put("dailymotion",WebBrowserDailymotion.observing(tab.url)).put("dailymotion_owner",tab.url.takeIf{WebBrowserDailymotion.observing(it)}.orEmpty())
            .put("bilibili", bilibiliEnabled(tab)).put("douyin", douyinEnabled(tab)).put("weibo", WebBrowserWeibo.document(tab.url)).put("diagnostics", mediaDiagnosticsEnabled())
            .put("douyin_playback_log", DouyinPlaybackLog.document(tab.url))
            .put("redbull_prefer_avc", WebBrowserRedBull.preferAvc(tab.url))
            // Youku takes its 1080p Widevine route without touch markers; only where the certificate is already here.
            .put("youku_desktop", WebBrowserWidevine.youku(tab.url) && WebBrowserWidevine.ready())

    private fun sendNetworkPolicy(tab: Tab) {
        val message = networkPolicy(tab)
        tab.ports.keys.forEach { runCatching { it.postMessage(message) } }
    }
    private fun mediaDiagnosticsEnabled() = ((activity()?.applicationInfo?.flags ?: 0) and android.content.pm.ApplicationInfo.FLAG_DEBUGGABLE) != 0
    private fun dispatch(action: () -> Unit) {
        if (closed.get()) return
        val runnable = Runnable {
            if (!closed.get()) {
                try { action() } catch (_: Exception) {
                    current()?.error = "browser_operation_failed"
                    publish()
                }
            }
        }
        if (Looper.myLooper() == Looper.getMainLooper()) runnable.run() else ui.post(runnable)
    }

    private fun ensure(incognito: Boolean = false): Tab? {
        current()?.let { return it }
        if (tabs.isNotEmpty()) {
            if (!roomForSession(null, TabRequest.NEW_TAB)) return null
            val created = createTab(focusedWindow)
            tabs.add(created); window().tab = created.id; layoutRevision++
            created.session.open(runtime!!); bindExtension(created)
            return created
        }
        val owner = activity() ?: return null
        val engine = engine(owner)
        val tab = createTab(focusedWindow, incognito = incognito)
        tabs.add(tab); window().tab = tab.id; layoutRevision++
        tab.session.open(engine)
        privateTabsChanged()
        extensions.start(engine)
        if (!proxyStartup.ready) proxyStartup.whenReady { dispatch { resumePendingPages() } }
        engine.webExtensionController.ensureBuiltIn(BrowserExperiment.assets(owner), EXTENSION_ID)
            .accept({ installed ->
                if (!closed.get() && installed != null) {
                    extension = installed
                    BrowserExperiment.bind(installed)
                    cookies.bind(installed)
                    extensionState = "ready"
                    tabs.forEach(::bindExtension)
                    resumePendingPages()
                }
            }, { failure ->
                WebBrowserTrail.mark("web.extension", "failed ${failure?.javaClass?.simpleName.orEmpty()}", force = true)
                extensionState = "failed"
                resumePendingPages()
            })
        publish()
        return tab
    }

    /** The extension may finish before the proxy or vice versa. An extension
     * failure allows ordinary browsing, a proxy failure must never go direct. */
    private fun loadOrQueue(tab: Tab, url: String) {
        tab.pendingUrl = null
        when {
            proxyStartup.failed -> {
                tab.loading = false
                tab.error = "page_load_failed"
                tab.errorReason = "proxy"
                tab.render.loadFailed(SystemClock.uptimeMillis())
            }
            !proxyStartup.ready || extensionState == "pending" -> tab.pendingUrl = url
            else -> {
                BrowserExperiment.navigation(tab.session, url)
                tab.session.loadUri(url)
            }
        }
    }
    private fun resumePendingPages() {
        if (closed.get()) return
        tabs.filter { it.awake }.forEach { item -> item.pendingUrl?.let { loadOrQueue(item, it) } }
        publish()
    }

    /** Web addresses, and the own pages (popup, options) of extensions the user added. */
    private fun navigable(url: String) = WebBrowserAddress.navigable(url) || extensions.owner(url) != null
    private val extensions: WebBrowserExtensions = WebBrowserExtensions(object : WebBrowserExtensions.Host {
        override val iconFolder: File? get() = activity()?.applicationContext?.let { File(it.cacheDir, "web-extensions") }
        override val preferences: android.content.SharedPreferences?
            get() = activity()?.applicationContext?.getSharedPreferences("web-extensions", android.content.Context.MODE_PRIVATE)
        override fun changed() { if (!closed.get()) publish() }
        override fun notice(kind: String) = this@WebBrowser.notice(kind)
        override fun sessions() = tabs.filter { it.awake }.map { it.session }
        override fun allowed(url: String) = navigable(url)
        override fun openPage(url: String) = dispatch { openPage(focusedWindow, url) }
        override fun popup(name: String): GeckoSession? {
            if (!active) return null
            // Its button pressed again while its popup shows replaces that popup.
            current()?.takeIf { it.extensionPopup }?.let(::closeTab)
            val page = current()?.takeIf { it.awake && !it.incognito } ?: return null
            val child = coverTab(page) ?: return null
            child.extensionPopup = true; child.startPage = false; child.title = name
            child.session.open(runtime!!)
            bindDisplay(child); publish()
            return child.session
        }
        override fun newTab(extension: String, url: String, shown: Boolean): GeckoSession? {
            // Added extensions know nothing of private windows: their pages open beside them or not at all.
            val page = tabs.firstOrNull { it.id == window(ordinaryWindow(focusedWindow) ?: return null).tab }
                ?.takeIf { active } ?: return null
            val child = if (shown) coverTab(page) else {
                if (!roomForSession(null, TabRequest.NEW_TAB)) return null
                createTab(page.window, page.id).also { tabs.add(it); layoutRevision++; bindExtension(it) }
            } ?: return null
            // It outlives the page it came from; only closing it leads back there.
            child.openerLinked = false; child.extensionOwner = extension
            beginNavigation(child, url)
            if (shown) bindDisplay(child) // Gecko opens the returned session.
            publish()
            return child.session
        }
        override fun closeTab(extension: String, session: GeckoSession): Boolean {
            val tab = tabs.firstOrNull { it.awake && it.session === session } ?: return false
            if (tab.extensionOwner != extension && extensions.owner(tab.url) != extension) return false
            ui.post { if (!closed.get() && tab in tabs) closeTab(tab) }
            return true
        }
        /** A new tab over [page] in its window, as a page's own popup gets. */
        private fun coverTab(page: Tab): Tab? {
            if (!roomForSession(null, TabRequest.POPUP)) return null
            hideInput(); suspendTab(page); releaseDisplay(window(page.window))
            return createTab(page.window, page.id).also {
                tabs.add(it); window(page.window).tab = it.id; layoutRevision++; bindExtension(it)
            }
        }
    })
    /** [windowId], or when that one is private an ordinary window that is open. */
    private fun ordinaryWindow(windowId: Int): Int? = if (!incognito(windowId)) windowId
        else windows.firstOrNull { it.tab != 0 && !incognito(it.id) }?.id
    /** Opens [url] in the shown start page, or in a tab of its own that closes back to the shown page. */
    private fun openPage(asked: Int, url: String) {
        ensure() ?: return
        val windowId = ordinaryWindow(asked) ?: return
        val shown = tabs.firstOrNull { it.id == window(windowId).tab }
        val tab = if (shown != null && shown.awake && shown.startPage) shown else {
            if (!roomForSession(shown, TabRequest.NEW_TAB)) return
            createTab(windowId, shown?.id ?: 0).also { fresh ->
                fresh.openerLinked = false
                tabs.add(fresh); layoutRevision++; fresh.session.open(runtime!!); bindExtension(fresh)
                if (!selectTab(fresh)) return
            }
        }
        hideInput(); active = true
        tab.parkedReturn = null; tab.pendingUrl = null; tab.savedState = null
        tab.url = url; tab.title = ""
        beginNavigation(tab, url)
        bindDisplay(tab); tab.session.setFocused(true); attachInput(tab)
        loadOrQueue(tab, url)
        publish()
    }

    private fun newSession(incognito: Boolean) = GeckoSession(GeckoSessionSettings.Builder()
            // Keep the existing default Gecko profile across app launches. Session close/pause
            // must not clear site data; history preference controls only our URL history.
            // A private window's tabs share Gecko's private profile, which is never written to disk
            // (no contextId: the handoff reads their cookies by the private store alone).
            .usePrivateMode(incognito)
            .userAgentMode(GeckoSessionSettings.USER_AGENT_MODE_DESKTOP)
            .viewportMode(GeckoSessionSettings.VIEWPORT_MODE_DESKTOP)
            .suspendMediaWhenInactive(true).build())
    private fun createTab(windowId: Int, opener: Int = 0, incognito: Boolean = incognito(windowId)): Tab =
        Tab(++nextTabId, newSession(incognito), windowId, opener, incognito).also(::bindSession)
    /** Gecko forgets private cookies and sign-ins as soon as no private page is loaded at all, and tabs here
     * sleep with their session closed, or lose it when Android takes their process back. This page
     * stands by for as long as a private tab exists; closing it after the last one is what forgets them. */
    private var privateKeeper: GeckoSession? = null
    private fun privateTabsChanged() {
        val engine = runtime ?: return
        if (tabs.none { it.incognito }) {
            privateKeeper?.close(); privateKeeper = null
            downloads.forgetPrivate()
        } else if (privateKeeper == null) {
            val keeper = newSession(true); privateKeeper = keeper
            keeper.contentDelegate = object : GeckoSession.ContentDelegate {
                override fun onKill(session: GeckoSession) = lost()
                override fun onCrash(session: GeckoSession) = lost()
                private fun lost() {
                    if (closed.get() || privateKeeper !== keeper) return
                    privateKeeper = null; ui.post { if (!closed.get()) privateTabsChanged() }
                }
            }
            keeper.open(engine); keeper.setActive(false)
            // A small static page of Gecko's own, shown in the main process: a blank one would hold a page
            // process of its own, some 50 MB (measured 2026-12-25).
            keeper.loadUri("about:mozilla")
        }
    }
    /** What the diagnostic log may say about a tab's address. */
    private fun hostOf(tab: Tab, url: String = tab.url) = if (tab.incognito) "private" else WebBrowserTrail.host(url)
    private fun ownsSession(tab: Tab, session: GeckoSession) = tab.awake && tab.session === session
    private fun bindSession(tab: Tab) {
        val session = tab.session
        // Keep Gecko's default TextInputDelegate: it forwards composition, selection,
        // cursor and keyboard lifecycle to Android's InputMethodManager. A partial custom
        // delegate would suppress those notifications and break CJK input.
        installKeyboardDelegate(tab)
        session.mediaSessionDelegate = object : MediaSession.Delegate {
            override fun onActivated(session: GeckoSession, mediaSession: MediaSession) {
                if (!ownsSession(tab, session)) return
                tab.playback = mediaSession
                if (!displayed(tab)) mediaSession.pause()
                else restoreMedia(tab)

            }
            override fun onDeactivated(session: GeckoSession, mediaSession: MediaSession) {
                if (!ownsSession(tab, session)) return
                tab.playback = null; tab.playing = false; publish()
            }
            override fun onPlay(session: GeckoSession, mediaSession: MediaSession) {
                if (!ownsSession(tab, session)) return
                tab.playing = true
                if (!displayed(tab) || tab.pauseToken > 0) mediaSession.pause()
                publish()

            }
            override fun onPause(session: GeckoSession, mediaSession: MediaSession) {
                if (!ownsSession(tab, session)) return
                tab.playing = false; publish()
            }
            override fun onStop(session: GeckoSession, mediaSession: MediaSession) {
                if (!ownsSession(tab, session)) return
                tab.playing = false; publish()
            }
        }
        session.navigationDelegate = object : GeckoSession.NavigationDelegate {
            override fun onLocationChange(session: GeckoSession, url: String?,
                perms: MutableList<GeckoSession.PermissionDelegate.ContentPermission>, hasUserGesture: Boolean) {
                // Gecko's initial about:blank must not replace a queued URL or a proxy error.
                if (!ownsSession(tab, session) || !proxyStartup.ready) return
                if (current() === tab && url != null && tab.url != url) clearTabError()
                if (tab.url != url && (url == null || !sameHandoffPage(tab.url, url))) {
                    tab.pauseToken = 0; tab.pauseReports.clear()
                    tab.sources.clear()
                    // SPA navigation has no onPageStart. Do not leave the previous video's
                    // handoff button enabled until the new document reports matching tracks.
                    for (media in tab.media.values) for (i in 0 until media.length()) {
                        media.optJSONObject(i)?.put("bilibili_ready", false)
                        media.optJSONObject(i)?.put("douyin_ready", false)
                        media.optJSONObject(i)?.put("weibo_ready", false)
                        media.optJSONObject(i)?.put("spatial_playing", false)
                    }
                    // Single-page sites change location without onPageStart. Leaving the page
                    // that held a focused field ends its unsent-input protection; otherwise one
                    // search-box tap pins the tab forever and blocks every later popup.
                    if (!tab.editing) tab.protectedInput = false

            }
                // data: is never navigable here: only our error page, standing in for the failed address.
                if (url != null && !url.startsWith("data:")) tab.url = url
                if (tab.url != "about:blank") tab.startPage = false
                sendNetworkPolicy(tab)
                // Re-evaluate the old automatic Netflix denial without clearing login data.
                // Reset only this EME decision; the normal delegate still checks focus/origin.
                for (perm in perms) {
                    if (perm.permission == GeckoSession.PermissionDelegate.PERMISSION_MEDIA_KEY_SYSTEM_ACCESS &&
                        perm.value == GeckoSession.PermissionDelegate.ContentPermission.VALUE_DENY &&
                        WebBrowserMediaPolicy.resetsLegacyDenial(tab.url, perm.uri, perm.thirdPartyOrigin)) {
                        runtime?.storageController?.setPermission(perm, GeckoSession.PermissionDelegate.ContentPermission.VALUE_PROMPT)

            }
                }
                publish()

            }
            override fun onCanGoBack(session: GeckoSession, canGoBack: Boolean) {
                if (!ownsSession(tab, session)) return
                tab.back = canGoBack; publish()
            }
            override fun onCanGoForward(session: GeckoSession, canGoForward: Boolean) {
                if (!ownsSession(tab, session)) return
                tab.forward = canGoForward; publish()
            }
            override fun onLoadRequest(session: GeckoSession, request: GeckoSession.NavigationDelegate.LoadRequest): GeckoResult<AllowOrDeny> {
                if (!ownsSession(tab, session)) return GeckoResult.fromValue(AllowOrDeny.DENY)
                if (request.uri != "about:blank" && !proxyStartup.ready) return GeckoResult.fromValue(AllowOrDeny.DENY)

                val newWindow = request.target == GeckoSession.NavigationDelegate.TARGET_WINDOW_NEW
                if (!navigable(request.uri) || (newWindow && !request.hasUserGesture)) {
                    return GeckoResult.fromValue(AllowOrDeny.DENY)
                }
                // A pick-mode click only opens our element menu; it never follows the link under it.
                if (request.hasUserGesture && !request.isRedirect && tab.pickClickAt > 0 &&
                    SystemClock.uptimeMillis() - tab.pickClickAt < PICK_CLICK_GUARD_MS) {
                    return GeckoResult.fromValue(AllowOrDeny.DENY)

            }
                if (active && current() === tab && WebBrowserNavigation.reusePage(tab.url, request.triggerUri,
                    request.uri, newWindow, request.hasUserGesture, request.isDirectNavigation, request.isRedirect)) {
                    val navigation = tab.navigation
                    // Resolve the original request first. Keep normal back history and Gecko's
                    // referrer policy; do not clear/recreate the logged-in browser on handoff.
                    ui.post {
                        if (!closed.get() && active && current() === tab && tab.navigation == navigation) {
                            hideInput(); operationError = ""
                            beginNavigation(tab, request.uri)
                            session.load(GeckoSession.Loader().uri(request.uri).referrer(session))
                            publish()

            }
                    }
                    return GeckoResult.fromValue(AllowOrDeny.DENY)

            }
                if (!newWindow) BrowserExperiment.navigation(session, request.uri)
                // A same-document/hash request may never have onPageStop. Loading follows
                // real progress callbacks; leaving the start page is immediate and sticky.
                               if (!newWindow && request.uri != "about:blank") { tab.startPage = false; publish()
            }
                return GeckoResult.fromValue(AllowOrDeny.ALLOW)

            }
            override fun onNewSession(session: GeckoSession, uri: String): GeckoResult<GeckoSession>? {
                if (!ownsSession(tab, session)) return null

                if (current() !== tab || !navigable(uri) || !roomForSession(null, TabRequest.POPUP)) return null
                hideInput(); suspendTab(tab); releaseDisplay(window(tab.window))
                val child = createTab(tab.window, tab.id)
                beginNavigation(child, uri)
                tabs.add(child); window(tab.window).tab = child.id; layoutRevision++
                bindExtension(child)
                bindDisplay(child) // Gecko opens the returned session.
                publish()
                return GeckoResult.fromValue(child.session)

            }

            override fun onLoadError(session: GeckoSession, uri: String?, error: WebRequestError): GeckoResult<String>? {
                if (!ownsSession(tab, session)) return null

                tab.error = "page_load_failed"; tab.loading = false
                tab.errorReason = WebBrowserLoadError.reason(error.code)
                val detail = "category=${WebBrowserTrail.errorCategory(error.category)} code=0x${Integer.toHexString(error.code)}"
                WebBrowserTrail.mark("web.load", "error tab=${tab.id} host=${hostOf(tab, uri.orEmpty())} reason=${tab.errorReason} $detail", force = true)
                // A halted load (null) leaves the page blank; show the reason there instead. The error page
                // never bypasses a certificate failure: its only action reloads the same address.
                val page = runCatching {
                    WebBrowserLoadError.page(translate(WebBrowserLoadError.label(tab.errorReason)),
                        runCatching { java.net.URI(uri.orEmpty()).host }.getOrNull().orEmpty(), detail, translate("Retry"))
                }.getOrNull()
                if (page == null) tab.render.loadFailed(SystemClock.uptimeMillis())
                else { tab.errorPage = uri.orEmpty(); tab.errorPageAt = SystemClock.uptimeMillis() }
                publish(); return page?.let { GeckoResult.fromValue(it) }

            }
        }
        session.progressDelegate = object : GeckoSession.ProgressDelegate {
            override fun onSessionStateChange(session: GeckoSession, state: GeckoSession.SessionState) {
                if (!ownsSession(tab, session)) return
                if (tab.awake) tab.savedState = state

            }
            override fun onPageStart(session: GeckoSession, url: String) {
                if (!ownsSession(tab, session) || !proxyStartup.ready) return
                // Gecko can report a website's app-launch start before our load
                // policy rejects it. The live web document has not been replaced.
                if (!navigable(url)) return
                if (input?.tab === tab) hideInput()
                tab.keyboardManual = false
                if (!tab.awake) return
                // The error page loads as a document of the failed address: keep its reason.
                val errorPage = tab.errorPage.isNotEmpty() && tab.errorPage == url && SystemClock.uptimeMillis() - tab.errorPageAt < 5_000
                val failedReason = tab.errorReason
                tab.errorPage = ""
                beginNavigation(tab, url)
                tab.url = url
                tab.protectedInput = false
                tab.fullscreen.reset(); tab.fullscreenPort = null
                               if (tab.restoreOrigin != url) { tab.restorePosition = null; tab.restoreOrigin = ""
            }
                if (tab.parkedReturn?.optString("origin") != url) tab.parkedReturn = null
                tab.capturedFullscreenRequest = 0L
                invalidatePlaybackHold(tab)
                tab.navigation++; tab.pauseToken = 0; tab.pauseReports.clear()
                tab.weiboRequest = 0; tab.weiboSelection = ""; tab.weiboClicks.clear()
                tab.betaRequest = 0; tab.betaSelection = ""; tab.bilibiliClicks.clear()
                tab.tencentClicks.clear();tab.mangoClicks.clear();tab.miguClicks.clear();tab.cctvClicks.clear();tab.youkuClicks.clear();tab.niconicoClicks.clear();tab.twitchClicks.clear();tab.tiktokClicks.clear();tab.instagramClicks.clear();tab.instagramReturns.clear();tab.tedClicks.clear();tab.redbullClicks.clear();tab.naverClicks.clear();tab.naverReturns.clear();tab.redditClicks.clear();tab.streamableClicks.clear();tab.archiveClicks.clear();tab.odyseeClicks.clear();tab.dailymotionClicks.clear();tab.iqiyiClicks.clear();tab.douyinClicks.clear()
                tab.media.clear(); tab.mediaTrace.clear(); tab.sources.clear(); tab.fullScreen = false; tab.editor = null; tab.editing = false; tab.keyboardVisible = false
                tab.error = ""; tab.progress = 0; tab.httpStatus = 0
                if (errorPage) { tab.error = "page_load_failed"; tab.errorReason = failedReason; tab.loading = false }
                tab.render.pageStart(); WebBrowserTrail.mark("web.load", "start tab=${tab.id} nav=${tab.navigation} host=${hostOf(tab, url)}")
                publish()

            }
            override fun onPageStop(session: GeckoSession, success: Boolean) {
                if (!ownsSession(tab, session) || !proxyStartup.ready) return
                if (!tab.awake) return
                tab.loading = false
                tab.progress = 100
                if (success) tab.errorPage = "" // the error page finished; a later start of that address is a retry
                if (!success) tab.error = "page_load_failed"
                tab.render.pageStop(SystemClock.uptimeMillis(), success)
                WebBrowserTrail.mark("web.load", "stop tab=${tab.id} nav=${tab.navigation} ok=${if (success) 1 else 0}")
                               if (success && tab.error.isEmpty() && !tab.incognito) { store()?.visit(tab.url, tab.title, System.currentTimeMillis()); publishLibrary()
            }
                publish()

            }
            override fun onProgressChange(session: GeckoSession, progress: Int) {
                if (!ownsSession(tab, session)) return
                tab.progress = progress.coerceIn(0, 100); publish()
            }
        }
        session.contentDelegate = object : GeckoSession.ContentDelegate {
            override fun onTitleChange(session: GeckoSession, title: String?) {
                if (!ownsSession(tab, session)) return
                tab.title = title.orEmpty().ifEmpty { extensions.page(tab.url) }.take(512); publish()
            }
            override fun onCloseRequest(session: GeckoSession) {
                if (!ownsSession(tab, session)) return
                if (tab.opener != 0) closeTab(tab)
            }
            override fun onFullScreen(session: GeckoSession, fullScreen: Boolean) {
                if (!ownsSession(tab, session)) return
                tab.fullScreen = fullScreen; sendPageBetaVisibility(tab); updateFullscreen(tab); publish()

            }
            override fun onCrash(session: GeckoSession) {
                if (!ownsSession(tab, session)) return
                WebBrowserTrail.mark("web.process", "crash tab=${tab.id} host=${hostOf(tab)}", force = true)
                stoppedTab(tab, "browser_crashed")
            }
            override fun onKill(session: GeckoSession) {
                if (!ownsSession(tab, session)) return
                WebBrowserTrail.mark("web.process", "killed tab=${tab.id} host=${hostOf(tab)}", force = true)
                stoppedTab(tab, "browser_stopped")
            }
            override fun onFirstComposite(session: GeckoSession) {
                if (!ownsSession(tab, session)) return
                tab.render.firstComposite(); WebBrowserTrail.mark("web.paint", "first_composite tab=${tab.id} nav=${tab.navigation}")
            }
            override fun onFirstContentfulPaint(session: GeckoSession) {
                if (!ownsSession(tab, session)) return
                tab.render.contentfulPaint(); WebBrowserTrail.mark("web.paint", "contentful tab=${tab.id} nav=${tab.navigation}")
            }
            override fun onContextMenu(session: GeckoSession, screenX: Int, screenY: Int,
                element: GeckoSession.ContentDelegate.ContextElement) {
                // Only a pick-mode click opens our menu; a long touch keeps the page's own behaviour.
                if (!ownsSession(tab, session) || tab.contextArmed == 0L || SystemClock.uptimeMillis() - tab.contextArmed > CONTEXT_WAIT_MS) return
                tab.contextArmed = 0
                val picked = WebBrowserPick.element(tab.id, tab.navigation, tab.url, element.type, element.srcUri,
                    element.linkUri, element.linkText, element.title, element.altText)
                if (picked == null) { notice("pick_nothing"); return }
                tab.element = picked; publish()
            }
            override fun onExternalResponse(session: GeckoSession, response: org.mozilla.geckoview.WebResponse) {
                if (!ownsSession(tab, session) || closed.get()) { runCatching { response.body?.close() }; return }
                if (WebBrowserExtensionRules.storeFile(response.uri) && extensions.install(response.uri)) { runCatching { response.body?.close() }; return }
                val started = downloads.start(response.uri, response.headers, response.body, incognito = tab.incognito)
                WebBrowserTrail.mark("web.download", "${if (started) "start" else "refused"} tab=${tab.id} host=${hostOf(tab, response.uri)}")
                if (!started) { operationError = "download_busy"; publish() }
            }
            override fun onPaintStatusReset(session: GeckoSession) {
                if (!ownsSession(tab, session)) return
                tab.render.paintReset(); WebBrowserTrail.mark("web.paint", "reset tab=${tab.id} nav=${tab.navigation}")
            }
        }
        session.permissionDelegate = object : GeckoSession.PermissionDelegate {
            override fun onContentPermissionRequest(session: GeckoSession,
                perm: GeckoSession.PermissionDelegate.ContentPermission): GeckoResult<Int>? {
                if (!ownsSession(tab, session)) return GeckoResult.fromValue(GeckoSession.PermissionDelegate.ContentPermission.VALUE_DENY)
                if (perm.permission == GeckoSession.PermissionDelegate.PERMISSION_XR) return allowWebVr(tab, perm)
                if (perm.permission != GeckoSession.PermissionDelegate.PERMISSION_MEDIA_KEY_SYSTEM_ACCESS) return null
                val allowed = active && current() === tab && WebBrowserMediaPolicy.permitsKeys(tab.url, perm.uri, perm.thirdPartyOrigin)
                BrowserExperiment.permission(tab.url, allowed)
                return GeckoResult.fromValue(if (allowed) GeckoSession.PermissionDelegate.ContentPermission.VALUE_ALLOW
                    else GeckoSession.PermissionDelegate.ContentPermission.VALUE_DENY)

            }
        }
        // Camera/microphone and other permissions retain Gecko's default rejection behavior.
        session.promptDelegate = object : GeckoSession.PromptDelegate {
            override fun onChoicePrompt(session: GeckoSession, prompt: GeckoSession.PromptDelegate.ChoicePrompt) =
                openPrompt(tab, session, prompt) { WebBrowserPrompt.choice(prompt) }
            override fun onAlertPrompt(session: GeckoSession, prompt: GeckoSession.PromptDelegate.AlertPrompt) =
                openPrompt(tab, session, prompt) { WebBrowserPrompt.alert(prompt) }
            override fun onButtonPrompt(session: GeckoSession, prompt: GeckoSession.PromptDelegate.ButtonPrompt) =
                openPrompt(tab, session, prompt) { WebBrowserPrompt.button(prompt) }
            // Asked after a login form is sent. Gecko drops its own prompt when the page then
            // redirects, so the login is kept on the tab instead and answered from there; nothing
            // is stored unless the user picks Save.
            override fun onLoginSave(session: GeckoSession,
                request: GeckoSession.PromptDelegate.AutocompleteRequest<Autocomplete.LoginSaveOption>): GeckoResult<GeckoSession.PromptDelegate.PromptResponse> {
                val store = logins
                val login = request.options.firstOrNull()?.value
                if (ownsSession(tab, session) && !tab.incognito && store != null && login != null && !login.password.isNullOrEmpty() && store.offer && !store.refused(login.origin)) {
                    tab.loginOffer = WebBrowserLogins.Offer.from(login.origin, login.formActionOrigin.orEmpty(), login.httpRealm.orEmpty(),
                        login.username.orEmpty(), login.password.orEmpty(), login.guid, store.known(login.guid))
                    WebBrowserTrail.mark("web.login", "offer tab=${tab.id} host=${hostOf(tab, login.origin)} named=${!login.username.isNullOrEmpty()}")
                    publish()
                }
                return GeckoResult.fromValue(request.dismiss())
            }
            // Gecko asks whenever a login field is focused. A single saved account fills user name and
            // password at once; several are listed once per page. Asking again on every focus kept a
            // dialog over the very field the user was trying to type in.
            override fun onLoginSelect(session: GeckoSession,
                request: GeckoSession.PromptDelegate.AutocompleteRequest<Autocomplete.LoginSelectOption>): GeckoResult<GeckoSession.PromptDelegate.PromptResponse> {
                if (request.options.isEmpty() || !ownsSession(tab, session) || tab.loginSelectNavigation == tab.navigation)
                    return GeckoResult.fromValue(request.dismiss())
                tab.loginSelectNavigation = tab.navigation
                WebBrowserTrail.mark("web.login", "select tab=${tab.id} options=${request.options.size} named=${request.options.count { !it.value.username.isNullOrEmpty() }}")
                if (request.options.size == 1) return GeckoResult.fromValue(request.confirm(request.options[0]))
                return openPrompt(tab, session, request) { WebBrowserPrompt.loginSelect(request) }
            }
        }

            }

    private fun openPrompt(tab: Tab, session: GeckoSession, prompt: GeckoSession.PromptDelegate.BasePrompt,
        create: () -> WebBrowserPrompt): GeckoResult<GeckoSession.PromptDelegate.PromptResponse> {
        if (!ownsSession(tab, session) || !tab.awake || closed.get()) return GeckoResult.fromValue(prompt.dismiss())
        tab.prompt?.dismiss()
        val pending = create()
        tab.prompt = pending
        prompt.delegate = object : GeckoSession.PromptDelegate.PromptInstanceDelegate {
            // The page closed it (navigation, script, or the select lost focus).
            override fun onPromptDismiss(prompt: GeckoSession.PromptDelegate.BasePrompt) {
                if (tab.prompt === pending) { tab.prompt = null; publish() }
            }
        }
        WebBrowserTrail.mark("web.prompt", "open tab=${tab.id} kind=${pending.json.optString("kind")}")
        publish()
        return pending.result
    }
    /** Gecko keeps a site's yes, but asks us every time without mentioning it. */
    private fun allowWebVr(tab: Tab, perm: GeckoSession.PermissionDelegate.ContentPermission): GeckoResult<Int> {
        val kept = runtime?.storageController?.getPermissions(perm.uri, perm.contextId, perm.privateMode) ?: return askWebVr(tab, perm)
        return kept.then({ list ->
            if (list.orEmpty().any { it.permission == perm.permission && it.value == GeckoSession.PermissionDelegate.ContentPermission.VALUE_ALLOW } && webVrRunning)
                GeckoResult.fromValue(GeckoSession.PermissionDelegate.ContentPermission.VALUE_ALLOW)
            else askWebVr(tab, perm)
        }, { askWebVr(tab, perm) })
    }

    /** A page wants the headset. Gecko keeps a yes for the site; it would keep a no as well, with nowhere to take
     *  it back, so a no is forgotten and the page's button asks again. */
    private fun askWebVr(tab: Tab, perm: GeckoSession.PermissionDelegate.ContentPermission): GeckoResult<Int> {
        val denied = GeckoSession.PermissionDelegate.ContentPermission.VALUE_DENY
        fun refuse() = ui.postDelayed({ runCatching {
            runtime?.storageController?.setPermission(perm, GeckoSession.PermissionDelegate.ContentPermission.VALUE_PROMPT) } }, 500)
        if (!webVrRunning || !active || current() !== tab || !tab.awake || closed.get()) { refuse(); return GeckoResult.fromValue(denied) }
        tab.prompt?.dismiss()
        val answer = GeckoResult<Int>()
        tab.prompt = WebBrowserPrompt.webVr(WebBrowserLogins.site(perm.uri)) { allowed ->
            WebBrowserTrail.mark("web.vr", if (allowed) "allowed" else "denied")
            answer.complete(if (allowed) GeckoSession.PermissionDelegate.ContentPermission.VALUE_ALLOW else denied)
            if (!allowed) refuse()
        }
        publish()
        return answer
    }
    private fun closePrompt(tab: Tab) {
        val pending = tab.prompt ?: return
        tab.prompt = null; pending.dismiss()
    }

    private fun bindExtension(tab: Tab) {
        extensions.bind(tab.session)
        val installed = extension ?: return
        tab.session.webExtensionController.setMessageDelegate(installed, object : WebExtension.MessageDelegate {
            override fun onConnect(port: WebExtension.Port) {
                if (!tab.awake || port.sender.session !== tab.session || port.sender.webExtension.id != EXTENSION_ID) { port.disconnect(); return }
                tab.ports[port] = tab.navigation
                syncBilibiliDecoder()
                port.setDelegate(object : WebExtension.PortDelegate {
                    override fun onPortMessage(message: Any, port: WebExtension.Port) {
                        if (closed.get() || !tab.awake || tab.ports[port] != tab.navigation) return
                        val data = message as? JSONObject ?: return
                        if (data.toString().length > 256 * 1024) return
                        if (data.optString("type") == "document_status") {
                            // The top document's HTTP status (extension webRequest), for this navigation only.
                            val status = data.optInt("status")
                            if (status !in 100..599 || data.optString("page").substringBefore('#') != tab.url.substringBefore('#')) return
                            tab.httpStatus = status; tab.httpStatusUrl = tab.url.substringBefore('#')
                            if (status >= 400) WebBrowserTrail.mark("web.load", "http tab=${tab.id} nav=${tab.navigation} status=$status host=${hostOf(tab)}")
                            publish(); return
                        }
                        if (data.optString("type") == "restore_video_result") {
                            if (port === tab.fullscreenPort && tab.fullscreen.matches(data.optLong("request"))) {
                                tab.restoreThroughScript = false
                                if (data.optBoolean("retry")) restoreMedia(tab) else tab.restorePosition = null
                            }
                            return
                        }
                        if (data.optString("type") == "pick_at_result") {
                            if (!port.sender.isTopLevel || data.optLong("request") != pickRequest || tab.contextArmed == 0L ||
                                SystemClock.uptimeMillis() - tab.contextArmed > CONTEXT_WAIT_MS) return
                            tab.contextArmed = 0
                            val picked = WebBrowserPick.element(tab.id, tab.navigation, tab.url, WebBrowserPick.kind(data.optString("kind")),
                                data.optString("source"), data.optString("link"), data.optString("text"), data.optString("title"), null)
                            if (picked == null) { notice("pick_nothing"); return }
                            tab.element = picked; publish()
                            return
                        }
                        if (data.optString("type") == "selection_text_result") {
                            val read = selectionRead ?: return
                            if (read.tab !== tab || port !in read.ports || data.optLong("request") != read.request) return
                            read.texts[port] = data.optString("text")
                            if (read.texts.size == read.ports.size) finishSelection(read)
                            return
                        }
                        if (data.optString("type") == "locate_video_result") {
                            val locate = tab.videoLocate ?: return
                            if (data.optLong("request") != locate.optLong("request")) return
                            data.remove("type"); data.remove("request")
                            locate.getJSONArray("frames").takeIf { it.length() < 32 }?.put(data)
                            publish(); return
                        }
                        if (data.optString("type") != "media") return
                        val items = data.optJSONArray("videos") ?: return
                        tab.lastMediaReport = SystemClock.uptimeMillis()
                        traceMedia(tab, port, items)
                        if (DouyinPlaybackLog.enabled && port.sender.isTopLevel && current() === tab &&
                            DouyinPlaybackLog.document(tab.url) && displayed(tab) && WebBrowserTrail.hosts && !tab.incognito) {
                            val slot = window(tab.window)
                            val display = slot.display
                            val nav = tab.navigation
                            val generation = slot.generation
                            if (display != null) douyinLog.observe(items, display, slot.width, slot.height, tab.id, nav,
                                slot.id, generation, tab.url == DouyinPlaybackLog.CONTROL_URL) {
                                !closed.get() && active && WebBrowserTrail.hosts && current() === tab && tab.navigation == nav &&
                                    slot.display === display && slot.generation == generation && tab.ports[port] == nav
                            }
                        }
                        if (tab.pauseToken > 0 && data.optLong("pause_token") == tab.pauseToken && data.optBoolean("pause_held"))
                            tab.pauseReports[port] = tab.pauseToken to data.optBoolean("pause_has_media")
                        else tab.pauseReports.remove(port)
                        pendingRetention?.takeIf { it.owner.tab == tab.id && port in it.ports }?.let { pending ->
                            if (data.optBoolean("suspended") && data.optBoolean("pause_held") && data.optLong("pause_token") == pending.owner.token)
                                pending.suspended.add(port) else pending.suspended.remove(port)
                            if (pending.suspended.containsAll(pending.ports)) {
                                pendingRetention = null
                                pending.ticket.complete(tab.awake && holdOwner(tab) == pending.owner &&
                                    tab.ports.filterValues { it == tab.navigation }.keys.containsAll(pending.ports))
                            }
                        }
                        val safe = JSONArray()
                        val privateSources = JSONArray()
                        for (index in 0 until minOf(16, items.length())) {
                            val item = items.optJSONObject(index) ?: continue
                            val id = item.optString("id").take(64)
                            val networkEnabled = networkEnabled(tab)
                            val bilibiliEnabled = bilibiliEnabled(tab)
                            val douyinEnabled = douyinEnabled(tab)
                            val weiboEnabled = WebBrowserWeibo.document(tab.url)
                            val frame = item.optString("frame")
                            val sportsVod = networkEnabled && WebBrowserTencentSports.ownsVodFrame(tab.url, frame, port.sender.url, port.sender.isTopLevel)
                            val tencentEnabled = sportsVod || WebBrowserTencent.enabled(tab.url)
                            val cctvEnabled = port.sender.isTopLevel && WebBrowserCctv.page(tab.url)
                            val miguEnabled = WebBrowserMigu.page(tab.url)!=null
                            val mangoEnabled = WebBrowserMango.enabled(tab.url)
                            val youkuEnabled = WebBrowserYouku.enabled(tab.url)
                            val iqiyiEnabled = WebBrowserIqiyi.enabled(tab.url)
                            val niconicoEnabled = WebBrowserNiconico.enabled(tab.url)
                            val twitchEnabled = WebBrowserTwitch.enabled(tab.url)
                            val tiktokEnabled = WebBrowserTikTok.observing(tab.url)
                            val instagramEnabled = WebBrowserInstagram.observing(tab.url)
                            val tedEnabled = WebBrowserTed.observing(tab.url)
                            val redbullEnabled = WebBrowserRedBull.observing(tab.url)
                            val streamableEnabled = WebBrowserStreamable.observing(tab.url)
                            val redditEnabled = WebBrowserReddit.observing(tab.url)
                            val naverEnabled = WebBrowserNaver.observing(tab.url)
                            val archiveEnabled = WebBrowserArchive.observing(tab.url)
                            val odyseeEnabled = WebBrowserOdysee.observing(tab.url)
                            val dailymotionEnabled = WebBrowserDailymotion.enabled(tab.url)
                            val network = if (networkEnabled || bilibiliEnabled || douyinEnabled || weiboEnabled || tencentEnabled || mangoEnabled || miguEnabled || cctvEnabled || youkuEnabled || iqiyiEnabled || niconicoEnabled || twitchEnabled || tiktokEnabled || instagramEnabled || tedEnabled || redbullEnabled || naverEnabled || redditEnabled || streamableEnabled || archiveEnabled || odyseeEnabled || dailymotionEnabled) WebBrowserNetworkMedia.candidates(item,includeSegments=tencentEnabled || mangoEnabled || iqiyiEnabled || niconicoEnabled || tedEnabled || redbullEnabled || naverEnabled || redditEnabled || streamableEnabled || archiveEnabled || odyseeEnabled || dailymotionEnabled) else JSONArray()
                            val bilibili = item.optJSONObject("bilibili")?.takeIf { bilibiliEnabled &&
                                !item.optBoolean("protected") && it.toString().length <= 96 * 1024 &&
                                WebBrowserBilibiliPage.sameHandoffPage(it.optString("page"), tab.url) }
                            val biliLive = if (bilibiliEnabled && port.sender.isTopLevel && item.optString("frame") == port.sender.url)
                                WebBrowserBilibiliLive.metadata(item, tab.url, network) else null
                            val serverHeaders = item.optJSONObject("server_headers")?.let { data ->
                                data.keys().asSequence().take(4).associateWith { data.optString(it) }
                            }.orEmpty()
                            val server = !item.optBoolean("protected") && WebBrowserServerMedia.recognizes(item.optString("source"), tab.url, serverHeaders)
                            val douyin = WebBrowserDouyin.metadata(item, tab.url, douyinEnabled)
                            val weibo = WebBrowserWeibo.metadata(item, tab.url)
                            val tencent = if(tencentEnabled) WebBrowserTencent.metadata(item, if (sportsVod) frame else tab.url) else null
                            val cctv = if (cctvEnabled) WebBrowserCctv.metadata(item,tab.url) else null
                            val migu = if(miguEnabled) WebBrowserMigu.metadata(item,tab.url) else null
                            val mango = if(mangoEnabled) WebBrowserMango.metadata(item,tab.url) else null
                            val youku = if(youkuEnabled) WebBrowserYouku.metadata(item,tab.url) else null
                            val niconico=if(niconicoEnabled)WebBrowserNiconico.metadata(item,tab.url) else null
                            val twitch=if(twitchEnabled)WebBrowserTwitch.metadata(item,tab.url) else null
                            val tiktok=if(tiktokEnabled)WebBrowserTikTok.metadata(item,tab.url) else null
                            val instagram=if(instagramEnabled)WebBrowserInstagram.metadata(item,tab.url) else null
                            val ted=if(tedEnabled)WebBrowserTed.metadata(item,tab.url) else null
                            val redbull=if(redbullEnabled)WebBrowserRedBull.metadata(item,tab.url) else null
                            val streamable=if(streamableEnabled)WebBrowserStreamable.metadata(item,tab.url) else null
                            val reddit=if(redditEnabled)WebBrowserReddit.metadata(item,tab.url) else null
                            val naver=if(naverEnabled)WebBrowserNaver.metadata(item,tab.url) else null
                            val archive=if(archiveEnabled)WebBrowserArchive.metadata(item,tab.url) else null
                            val odysee=if(odyseeEnabled)WebBrowserOdysee.metadata(item,tab.url) else null
                            val dailymotion=if(dailymotionEnabled && item.optString("frame")==port.sender.url)WebBrowserDailymotion.metadata(item,tab.url) else null
                            val iqiyi = if(iqiyiEnabled) WebBrowserIqiyi.metadata(item,tab.url) else null
                            val biliIdentity = bilibili?.let {
                                "${it.optString("id")}:${it.optString("cid")}:${it.optInt("part")}:${it.optString("ep")}:${item.optInt("bilibili_selected_quality")}"
                            } ?: biliLive?.let { "live:${it.optString("room")}:${it.optInt("quality")}:${it.optInt("revision")}" }.orEmpty()
                            var captureIdentity = "${tab.id}:${tab.navigation}:${System.identityHashCode(port)}:$id:${item.optLong("network_epoch")}:${tab.bilibiliProbe}:${tab.douyinCaptureEnabled}:${weibo?.optString("page").orEmpty()}:$biliIdentity" +
                                (tencent?.let { ":tencent:${it.optString("id")}:${it.optString("revision")}" } ?: "") +
                                (cctv?.let { ":cctv:${it.optString("id")}:${it.optString("revision")}" } ?: "") +
                                (migu?.let { ":migu:${it.optString("id")}:${it.optString("revision")}" } ?: "") +
                                (mango?.let { ":mango:${it.optString("id")}:${it.optString("revision")}" } ?: "") +
                                (youku?.let { ":youku:${it.optString("id")}:${it.optString("revision")}" } ?: "") +
                                (niconico?.let { ":niconico:${it.optString("id")}:${it.optString("revision")}" } ?: "") +
                                (twitch?.let { ":twitch:${it.optString("id")}:${it.optString("revision")}" } ?: "") +
                                (tiktok?.let { ":tiktok:${it.optString("id")}:${it.optString("revision")}" } ?: "") +
                                (instagram?.let { ":instagram:${it.optString("id")}:${it.optString("revision")}" } ?: "") +
                                (ted?.let { ":ted:${it.optString("id")}:${it.optString("revision")}" } ?: "") +
                                (redbull?.let { ":redbull:${it.optString("id")}:${it.optString("revision")}" } ?: "") +
                                (streamable?.let { ":streamable:${it.optString("id")}:${it.optString("revision")}" } ?: "") +
                                (reddit?.let { ":reddit:${it.optString("id")}:${it.optString("revision")}" } ?: "") +
                                (naver?.let { ":naver:${it.optString("id")}:${it.optString("revision")}" } ?: "") +
                                (archive?.let { ":archive:${it.optString("id")}:${it.optString("revision")}" } ?: "") +
                                (odysee?.let { ":odysee:${it.optString("id")}:${it.optString("revision")}" } ?: "") +
                                (dailymotion?.let { ":dailymotion:${it.optString("id")}:${it.optString("revision")}" } ?: "") +
                                (iqiyi?.let { ":iqiyi:${it.optString("id")}:${it.optString("revision")}" } ?: "") +
                                (douyin?.let { ":douyin:${it.optString("id")}:${it.optString("revision")}" } ?: "")
                            val directAllowed = networkEnabled && !server && cctv == null && !listOf(bilibiliEnabled, douyinEnabled, weiboEnabled,
                                tencentEnabled, mangoEnabled, miguEnabled, youkuEnabled, iqiyiEnabled, niconicoEnabled, twitchEnabled, tiktokEnabled,
                                instagramEnabled, tedEnabled, redbullEnabled, naverEnabled, redditEnabled, streamableEnabled,
                                archiveEnabled, odyseeEnabled, dailymotionEnabled).any { it }
                            val observedMedia = JSONObject(item.toString()).put("network", network)
                                .put("network_enabled", networkEnabled).put("direct_allowed", directAllowed)
                            val directFile = WebBrowserDirectFile.resource(observedMedia)
                            val sports = if (item.optBoolean("sports_player") && !port.sender.isTopLevel && item.optString("frame") == port.sender.url)
                                WebBrowserTencentSports.resource(observedMedia, tab.url) else null
                            if (sports != null) captureIdentity += ":sports:" + java.security.MessageDigest.getInstance("SHA-256")
                                .digest(sports.getString("url").toByteArray()).joinToString("") { "%02x".format(it) }
                            val direct = directFile != null
                            if (directFile != null) captureIdentity += ":file:" + java.security.MessageDigest.getInstance("SHA-256")
                                .digest((item.optString("source") + "\n" + directFile.getString("url")).toByteArray())
                                .joinToString("") { "%02x".format(it) }
                            safe.put(JSONObject().put("direct_ready", direct).put("width", item.optInt("width").coerceIn(0, 32768))
                                .put("sports_kind", if (sportsVod && tencent != null && item.optBoolean("tencent_ready")) "vod" else sports?.getString("kind"))
                                .put("spatial_file", direct && port.sender.isTopLevel && item.optString("frame") == tab.url && item.optBoolean("spatial_file"))
                                .put("spatial_playing", direct && port.sender.isTopLevel && item.optString("frame") == tab.url && item.optBoolean("spatial_playing"))
                                .put("playback", WebBrowserCaptureDiagnostics.playback(item))
                                .put("id", id).put("fullscreen", item.optBoolean("fullscreen") || server && item.optBoolean("server_play"))
                                .put("server_play", server && item.optBoolean("server_play"))
                                .put("server_media", server)
                                .put("bilibili_ready", (bilibili != null || biliLive != null) && item.optBoolean("bilibili_ready"))
                                .put("douyin_ready", douyin != null && item.optBoolean("douyin_ready")).put("douyin_page",douyin?.optString("page").orEmpty())
                                .put("weibo_ready", weibo != null && item.optBoolean("weibo_ready"))
                                .put("weibo_selected", weibo != null && item.optBoolean("weibo_selected"))
                                .put("weibo_page", weibo?.optString("page").orEmpty())
                                .put("tencent_ready",tencent != null && item.optBoolean("tencent_ready"))
                                .put("tencent_page",tencent?.optString("page").orEmpty())
                                .put("cctv_ready",cctv != null)
                                .put("migu_ready",migu != null && item.optBoolean("migu_ready"))
                                .put("mango_ready",mango != null && item.optBoolean("mango_ready"))
                                .put("youku_ready",youku != null && item.optBoolean("youku_ready"))
                                .put("niconico_ready",niconico!=null && item.optBoolean("niconico_ready")).put("niconico_page",niconico?.optString("page").orEmpty())
                                .put("twitch_ready",twitch!=null && item.optBoolean("twitch_ready")).put("twitch_page",twitch?.optString("page").orEmpty())
                                .put("tiktok_ready",tiktok!=null && item.optBoolean("tiktok_ready")).put("tiktok_page",tiktok?.optString("page").orEmpty())
                                .put("instagram_ready",instagram!=null && item.optBoolean("instagram_ready")).put("instagram_page",instagram?.optString("page").orEmpty())
                                .put("ted_ready",ted!=null && item.optBoolean("ted_ready")).put("ted_page",ted?.optString("page").orEmpty())
                                .put("redbull_ready",redbull!=null && item.optBoolean("redbull_ready")).put("redbull_page",redbull?.optString("page").orEmpty())
                                .put("streamable_ready",streamable!=null && item.optBoolean("streamable_ready")).put("streamable_page",streamable?.optString("page").orEmpty())
                                .put("reddit_ready",reddit!=null && item.optBoolean("reddit_ready")).put("reddit_page",reddit?.optString("page").orEmpty())
                                .put("naver_ready",naver!=null && item.optBoolean("naver_ready")).put("naver_page",naver?.optString("page").orEmpty())
                                .put("archive_ready",archive!=null && item.optBoolean("archive_ready")).put("archive_page",archive?.optString("page").orEmpty())
                                .put("odysee_ready",odysee!=null && item.optBoolean("odysee_ready")).put("odysee_page",odysee?.optString("page").orEmpty())
                                .put("dailymotion_ready",dailymotion!=null && item.optBoolean("dailymotion_ready")).put("dailymotion_page",dailymotion?.optString("page").orEmpty())
                                .put("iqiyi_ready",iqiyi != null && item.optBoolean("iqiyi_ready")).put("iqiyi_page",iqiyi?.optString("page").orEmpty())
                                .put("iqiyi_diagnostics",if(iqiyiEnabled)WebBrowserCaptureDiagnostics.project("iqiyi",item).put("native_binding_valid",iqiyi!=null) else null)
                                .put("tiktok_diagnostics",if(tiktokEnabled)WebBrowserCaptureDiagnostics.project("tiktok",item).put("native_binding_valid",tiktok!=null) else null)
                                .put("youku_page",youku?.let { "https://v.youku.com/v_show/id_${it.optString("id")}.html" }.orEmpty())
                                .put("mango_capture", if (mangoEnabled) WebBrowserMango.captureDiagnostics(data)
                                    .put("frame_matches", item.optString("frame") == tab.url).put("binding_valid", mango != null) else null)
                                .put("mango_page",mango?.let { "https://www.mgtv.com/b/${it.optString("id")}.html" }.orEmpty())
                                .put("selection", if (sports != null || weibo != null || bilibili != null || biliLive != null || tencent != null || mango != null || migu != null || cctv != null || youku != null || iqiyi != null || douyin != null || niconico != null || twitch != null || tiktok != null || instagram != null || ted != null || redbull != null || naver != null || reddit != null || streamable != null || archive != null || odysee != null || dailymotion != null || direct) captureIdentity else "")
                                .put("network_media", networkEnabled && (network.length() > 0 || !item.optBoolean("protected") && WebBrowserNetworkMedia.address(item.optString("source")) != null))
                                .put("media_epoch", "${System.identityHashCode(port)}:$id:${item.optLong("network_epoch")}")
                                .put("protected", item.optBoolean("protected"))
                                .put("height", item.optInt("height").coerceIn(0, 32768))
                                .put("playing", item.optBoolean("playing"))
                                .put("time", item.optDouble("time", 0.0).takeIf { it.isFinite() && it >= 0 } ?: 0.0)
                                .put("beta_time",if (biliLive != null) 0.0 else instagram?.optDouble("start_seconds",item.optDouble("time",0.0)) ?: tiktok?.optDouble("start_seconds",item.optDouble("time",0.0)) ?: (item.optDouble("time",0.0).takeIf{it.isFinite()&&it>=0} ?: 0.0)))
                            val source = item.optString("source")
                            if (item.optString("frame").length <= 8192 && item.optString("agent").length <= 2048 &&
                                (source.isEmpty() || (source.length <= 16384 && (source.startsWith("https://") || source.startsWith("http://"))) || item.optBoolean("protected"))) {
                                privateSources.put(JSONObject(item.toString()).put("source", source.take(16384)).put("server", server)
                                    .put("network", network)
                                    .put("network_enabled", networkEnabled).put("direct_allowed", directAllowed)
                                    .put("bilibili_enabled", bilibiliEnabled).put("bilibili", bilibili)
                                    .put("bilibili_live", biliLive)
                                    .put("douyin_enabled", douyinEnabled).put("douyin", douyin).put("douyin_source",if(douyin!=null)item.optString("douyin_source") else "")
                                    .put("weibo_enabled", weiboEnabled).put("weibo", weibo)
                                    .put("tencent_enabled",tencentEnabled).put("tencent",tencent)
                                    .put("cctv_enabled",cctvEnabled).put("cctv",cctv).put("cctv_source",cctv?.optString("source").orEmpty())
                                    .put("migu_enabled",miguEnabled).put("migu",migu).put("migu_source",if(migu!=null)item.optString("migu_source") else "")
                                    .put("mango_enabled",mangoEnabled).put("mango",mango)
                                    .put("youku_enabled",youkuEnabled).put("youku",youku)
                                    .put("niconico_enabled",niconicoEnabled).put("niconico",niconico).put("niconico_source",if(niconico!=null)item.optString("niconico_source") else "")
                                    .put("twitch_enabled",twitchEnabled).put("twitch",twitch)
                                    .put("tiktok_enabled",tiktokEnabled).put("tiktok",tiktok).put("tiktok_source",if(tiktok!=null)item.optString("tiktok_source") else "")
                                    .put("instagram_enabled",instagramEnabled).put("instagram",instagram).put("instagram_source",if(instagram!=null)item.optString("instagram_source") else "")
                                    .put("ted_enabled",tedEnabled).put("ted",ted).put("ted_source",if(ted!=null)item.optString("ted_source") else "")
                                    .put("redbull_enabled",redbullEnabled).put("redbull",redbull).put("redbull_source",if(redbull!=null)item.optString("redbull_source") else "")
                                    .put("streamable_enabled",streamableEnabled).put("streamable",streamable).put("streamable_source",if(streamable!=null)item.optString("streamable_source") else "")
                                    .put("reddit_enabled",redditEnabled).put("reddit",reddit).put("reddit_source",if(reddit!=null)item.optString("reddit_source") else "")
                                    .put("naver_enabled",naverEnabled).put("naver",naver).put("naver_source",if(naver!=null)item.optString("naver_source") else "")
                                    .put("archive_enabled",archiveEnabled).put("archive",archive).put("archive_source",if(archive!=null)item.optString("archive_source") else "")
                                    .put("odysee_enabled",odyseeEnabled).put("odysee",odysee).put("odysee_source",if(odysee!=null)item.optString("odysee_source") else "")
                                    .put("dailymotion_enabled",dailymotionEnabled).put("dailymotion",dailymotion).put("dailymotion_source",if(dailymotion!=null)item.optString("dailymotion_source") else "").put("dailymotion_owner",if(dailymotion!=null)tab.url else "")
                                    .put("iqiyi_enabled",iqiyiEnabled).put("iqiyi",iqiyi).put("iqiyi_source",if(iqiyi!=null)item.optString("iqiyi_source") else "")
                                    .put("douyin_boundary", if (mediaDiagnosticsEnabled()) WebBrowserDouyin.metadataDiagnostics(item,tab.url,douyinEnabled,douyin != null) else null)
                                    .put("bilibili_probe", tab.bilibiliProbe)
                                    .put("diagnostic_max_height", if (tab.bilibiliProbe == "uncapped" && bilibiliEligible(tab)) 2160 else 1080)
                                    .put("sports_player", sports != null).put("sports_owner", if (sports != null || sportsVod && tencent != null) tab.url else null)
                                    .put("capture_identity", captureIdentity)
                                    .put("fullscreen", item.optBoolean("fullscreen") || server && item.optBoolean("server_play")))
                                val click = item.optLong("weibo_request")
                                if (weibo != null && item.optBoolean("weibo_selected") && click > (tab.weiboClicks[port] ?: 0) &&
                                    click in 1..Int.MAX_VALUE.toLong() && active && current() === tab && tab.pauseToken == 0L) {
                                    tab.weiboClicks[port] = click
                                    tab.weiboRequest = ++nextBetaRequest; tab.weiboSelection = captureIdentity
                                    tab.betaRequest = tab.weiboRequest; tab.betaSelection = captureIdentity
                                }
                                val biliClick = item.optLong("bilibili_request")
                                if ((bilibili != null || biliLive != null) && item.optBoolean("bilibili_ready") && biliClick > (tab.bilibiliClicks[port] ?: 0) &&
                                    biliClick in 1..Int.MAX_VALUE.toLong() && active && current() === tab && tab.pauseToken == 0L) {
                                    tab.bilibiliClicks[port] = biliClick
                                    tab.betaRequest = ++nextBetaRequest; tab.betaSelection = captureIdentity
                                }
                                val tencentClick = item.optLong("tencent_request")
                                if (tencent != null && item.optBoolean("tencent_ready") && tencentClick > (tab.tencentClicks[port] ?: 0) &&
                                    tencentClick in 1..Int.MAX_VALUE.toLong() && active && current() === tab && tab.pauseToken == 0L) {
                                    tab.tencentClicks[port] = tencentClick
                                    tab.betaRequest = ++nextBetaRequest; tab.betaSelection = captureIdentity
                                }
                                val cctvClick = item.optLong("cctv_request")
                                if (cctv != null && cctvClick > (tab.cctvClicks[port] ?: 0) &&
                                    cctvClick in 1..Int.MAX_VALUE.toLong() && active && current() === tab && tab.pauseToken == 0L) {
                                    tab.cctvClicks[port] = cctvClick
                                    tab.betaRequest = ++nextBetaRequest; tab.betaSelection = captureIdentity
                                }
                                val miguClick = item.optLong("migu_request")
                                if (migu != null && item.optBoolean("migu_ready") && miguClick > (tab.miguClicks[port] ?: 0) &&
                                    miguClick in 1..Int.MAX_VALUE.toLong() && active && current() === tab && tab.pauseToken == 0L) {
                                    tab.miguClicks[port] = miguClick
                                    tab.betaRequest = ++nextBetaRequest; tab.betaSelection = captureIdentity
                                }
                                val mangoClick = item.optLong("mango_request")
                                if (mango != null && item.optBoolean("mango_ready") && mangoClick > (tab.mangoClicks[port] ?: 0) &&
                                    mangoClick in 1..Int.MAX_VALUE.toLong() && active && current() === tab && tab.pauseToken == 0L) {
                                    tab.mangoClicks[port] = mangoClick
                                    tab.betaRequest = ++nextBetaRequest; tab.betaSelection = captureIdentity
                                }
                                val youkuClick = item.optLong("youku_request")
                                if (youku != null && item.optBoolean("youku_ready") && youkuClick > (tab.youkuClicks[port] ?: 0) &&
                                    youkuClick in 1..Int.MAX_VALUE.toLong() && active && current() === tab && tab.pauseToken == 0L) {
                                    tab.youkuClicks[port] = youkuClick
                                    tab.betaRequest = ++nextBetaRequest; tab.betaSelection = captureIdentity
                                }
                                val niconicoClick = item.optLong("niconico_request")
                                val twitchClick = item.optLong("twitch_request")
                                if (twitch != null && item.optBoolean("twitch_ready") && twitchClick > (tab.twitchClicks[port] ?: 0) &&
                                    twitchClick in 1..Int.MAX_VALUE.toLong() && active && current() === tab && tab.pauseToken == 0L) {
                                    tab.twitchClicks[port] = twitchClick
                                    tab.betaRequest = ++nextBetaRequest; tab.betaSelection = captureIdentity
                                }
                                val tiktokClick = item.optLong("tiktok_request")
                                if (tiktok != null && item.optBoolean("tiktok_ready") && tiktokClick > (tab.tiktokClicks[port] ?: 0) &&
                                    tiktokClick in 1..Int.MAX_VALUE.toLong() && active && current() === tab && tab.pauseToken == 0L) {
                                    tab.tiktokClicks[port] = tiktokClick
                                    tab.betaRequest = ++nextBetaRequest; tab.betaSelection = captureIdentity
                                }
                                val instagramClick = item.optLong("instagram_request")
                                if (instagram != null && item.optBoolean("instagram_ready") && instagramClick > (tab.instagramClicks[port] ?: 0) &&
                                    instagramClick in 1..Int.MAX_VALUE.toLong() && active && current() === tab && tab.pauseToken == 0L) {
                                    tab.instagramClicks[port] = instagramClick
                                    tab.instagramReturns.clear()
                                    tab.instagramReturns[captureIdentity] = port to WebBrowserInstagram.identity(instagram)
                                    tab.betaRequest = ++nextBetaRequest; tab.betaSelection = captureIdentity
                                }
                                val tedClick = item.optLong("ted_request")
                                if (ted != null && item.optBoolean("ted_ready") && tedClick > (tab.tedClicks[port] ?: 0) &&
                                    tedClick in 1..Int.MAX_VALUE.toLong() && active && current() === tab && tab.pauseToken == 0L) {
                                    tab.tedClicks[port] = tedClick
                                    tab.betaRequest = ++nextBetaRequest; tab.betaSelection = captureIdentity
                                }
                                val redbullClick = item.optLong("redbull_request")
                                if (redbull != null && item.optBoolean("redbull_ready") && redbullClick > (tab.redbullClicks[port] ?: 0) &&
                                    redbullClick in 1..Int.MAX_VALUE.toLong() && active && current() === tab && tab.pauseToken == 0L) {
                                    tab.redbullClicks[port] = redbullClick
                                    tab.betaRequest = ++nextBetaRequest; tab.betaSelection = captureIdentity
                                }
                                val streamableClick = item.optLong("streamable_request")
                                if (streamable != null && item.optBoolean("streamable_ready") && streamableClick > (tab.streamableClicks[port] ?: 0) &&
                                    streamableClick in 1..Int.MAX_VALUE.toLong() && active && current() === tab && tab.pauseToken == 0L) {
                                    tab.streamableClicks[port] = streamableClick
                                    tab.betaRequest = ++nextBetaRequest; tab.betaSelection = captureIdentity
                                }
                                val redditClick = item.optLong("reddit_request")
                                if (reddit != null && item.optBoolean("reddit_ready") && redditClick > (tab.redditClicks[port] ?: 0) &&
                                    redditClick in 1..Int.MAX_VALUE.toLong() && active && current() === tab && tab.pauseToken == 0L) {
                                    tab.redditClicks[port] = redditClick
                                    tab.betaRequest = ++nextBetaRequest; tab.betaSelection = captureIdentity
                                }
                                val naverClick = item.optLong("naver_request")
                                if (naver != null && item.optBoolean("naver_ready") && naverClick > (tab.naverClicks[port] ?: 0) &&
                                    naverClick in 1..Int.MAX_VALUE.toLong() && active && current() === tab && tab.pauseToken == 0L) {
                                    tab.naverClicks[port] = naverClick
                                    tab.naverReturns.clear();tab.naverReturns[captureIdentity]=port to JSONObject().put("id",id).put("epoch",item.optLong("network_epoch")).put("page",naver.getString("page")).put("revision",naver.getString("revision"))
                                    tab.betaRequest = ++nextBetaRequest; tab.betaSelection = captureIdentity
                                }
                                val archiveClick = item.optLong("archive_request")
                                if (archive != null && item.optBoolean("archive_ready") && archiveClick > (tab.archiveClicks[port] ?: 0) &&
                                    archiveClick in 1..Int.MAX_VALUE.toLong() && active && current() === tab && tab.pauseToken == 0L) {
                                    tab.archiveClicks[port] = archiveClick
                                    tab.betaRequest = ++nextBetaRequest; tab.betaSelection = captureIdentity
                                }
                                val odyseeClick = item.optLong("odysee_request")
                                if (odysee != null && item.optBoolean("odysee_ready") && odyseeClick > (tab.odyseeClicks[port] ?: 0) &&
                                    odyseeClick in 1..Int.MAX_VALUE.toLong() && active && current() === tab && tab.pauseToken == 0L) {
                                    tab.odyseeClicks[port] = odyseeClick
                                    tab.betaRequest = ++nextBetaRequest; tab.betaSelection = captureIdentity
                                }
                                val dailymotionClick = item.optLong("dailymotion_request")
                                if (dailymotion != null && item.optBoolean("dailymotion_ready") && dailymotionClick > (tab.dailymotionClicks[port] ?: 0) &&
                                    dailymotionClick in 1..Int.MAX_VALUE.toLong() && active && current() === tab && tab.pauseToken == 0L) {
                                    tab.dailymotionClicks[port] = dailymotionClick
                                    tab.betaRequest = ++nextBetaRequest; tab.betaSelection = captureIdentity
                                }
                                if (niconico != null && item.optBoolean("niconico_ready") && niconicoClick > (tab.niconicoClicks[port] ?: 0) &&
                                    niconicoClick in 1..Int.MAX_VALUE.toLong() && active && current() === tab && tab.pauseToken == 0L) {
                                    tab.niconicoClicks[port] = niconicoClick
                                    tab.betaRequest = ++nextBetaRequest; tab.betaSelection = captureIdentity
                                }
                                val iqiyiClick = item.optLong("iqiyi_request")
                                val douyinClick = item.optLong("douyin_request")
                                if (douyin != null && item.optBoolean("douyin_ready") && douyinClick > (tab.douyinClicks[port] ?: 0) &&
                                    douyinClick in 1..Int.MAX_VALUE.toLong() && active && current() === tab && tab.pauseToken == 0L) {
                                    tab.douyinClicks[port] = douyinClick
                                    tab.betaRequest = ++nextBetaRequest; tab.betaSelection = captureIdentity
                                }
                                if (iqiyi != null && item.optBoolean("iqiyi_ready") && iqiyiClick > (tab.iqiyiClicks[port] ?: 0) &&
                                    iqiyiClick in 1..Int.MAX_VALUE.toLong() && active && current() === tab && tab.pauseToken == 0L) {
                                    tab.iqiyiClicks[port] = iqiyiClick
                                    tab.betaRequest = ++nextBetaRequest; tab.betaSelection = captureIdentity
                                }
                            }
                        }
                        tab.media[port] = safe
                        updateFullscreen(tab)
                        tab.sources[port] = privateSources
                        publish()
                        val request = data.optString("snapshot_request")
                        mediaReadbacks[request]?.let { pending ->
                            if (pending.tab === tab && pending.navigation == tab.navigation && port in pending.ports) {
                                pending.received.add(port)
                                if (pending.received.containsAll(pending.ports)) {
                                    mediaReadbacks.remove(request)
                                    if (current() === tab && tab.ports.filterValues { it == tab.navigation }.keys == pending.ports)
                                        pending.result.complete(JSONObject().put("tab_id", tab.id).put("navigation", tab.navigation)
                                            .put("snapshot_request", request).put("snapshot_ports", pending.ports.size).put("snapshot_confirmed", true))
                                    else pending.result.completeExceptionally(IllegalStateException("Media readback owner changed"))
                                }
                            }
                        }
                    }
                    override fun onDisconnect(port: WebExtension.Port) {
                        tab.ports.remove(port); tab.media.remove(port); tab.mediaTrace.remove(port); tab.sources.remove(port); tab.pauseReports.remove(port); tab.weiboClicks.remove(port)
                        tab.bilibiliClicks.remove(port)
                        tab.tencentClicks.remove(port);tab.mangoClicks.remove(port);tab.miguClicks.remove(port);tab.cctvClicks.remove(port);tab.youkuClicks.remove(port);tab.niconicoClicks.remove(port);tab.twitchClicks.remove(port);tab.tiktokClicks.remove(port);tab.instagramClicks.remove(port);tab.instagramReturns.entries.removeAll{it.value.first===port};tab.tedClicks.remove(port);tab.redbullClicks.remove(port);tab.naverClicks.remove(port);tab.naverReturns.entries.removeAll{it.value.first===port};tab.redditClicks.remove(port);tab.streamableClicks.remove(port);tab.archiveClicks.remove(port);tab.odyseeClicks.remove(port);tab.dailymotionClicks.remove(port);tab.iqiyiClicks.remove(port);tab.douyinClicks.remove(port)
                        updateFullscreen(tab); publish()
                    }
                })
                port.postMessage(JSONObject().put("action", if (displayed(tab)) "resume" else "suspend"))
                port.postMessage(pageBetaVisibility(tab))
                port.postMessage(networkPolicy(tab))
                port.postMessage(pickMode(tab))
                if (tab.pauseToken > 0) port.postMessage(JSONObject().put("action", "pause_media").put("token", tab.pauseToken))
            }
        }, NATIVE_APP)
    }

    private fun updateFullscreen(tab: Tab) {
        val candidate = tab.media.entries.flatMap { (port, items) ->
            (0 until items.length()).map { items.getJSONObject(it) }
                .filter { it.optBoolean("fullscreen") && it.optString("id").isNotEmpty() }.map { port to it }
        }.maxWithOrNull(compareBy<Pair<WebExtension.Port, JSONObject>> { it.second.optBoolean("playing") }
            .thenBy { it.second.optLong("width") * it.second.optLong("height") })
        tab.fullscreen.update(tab.fullScreen || candidate?.second?.optBoolean("server_play") == true,
            candidate?.let { "${System.identityHashCode(it.first)}:${it.second.optString("id")}" }.orEmpty())
        if (tab.fullscreen.active) tab.fullscreenPort = candidate?.first
    }

    private fun restoreMedia(tab: Tab) {
        if (tab.restoreThroughScript) return
        val request = tab.restorePosition ?: return
        val media = tab.playback ?: return
        if (!active || current() !== tab || !media.isActive) return
        tab.restorePosition = null; tab.restoreOrigin = ""
        media.seekTo(request.first, false)
        if (request.second) media.play() else media.pause()
    }

    private fun videoReturn(request: JSONObject) {
        val tab = tabs.firstOrNull { it.id == request.optInt("tab") } ?: return
        val capture = request.optString("action") == "capture_video"
        val parked = tab.parkedReturn
        val parkedMatch = !capture && parked != null && parked.optLong("navigation") == request.optLong("navigation", -1) &&
            parked.optLong("request") == request.optLong("request", -1) && parked.optString("origin") == request.optString("origin")
        if (!WebBrowserTwitch.sameHandoffPage(tab.url, request.optString("origin")) || (!parkedMatch && (!tab.awake ||
            tab.navigation != request.optLong("navigation", -1) || !tab.fullscreen.matches(request.optLong("request"))))) return
        val port = if (parkedMatch) null else tab.fullscreenPort?.takeIf { tab.ports[it] == tab.navigation }
        if (capture) {
            if (!active || current() !== tab || !tab.fullscreen.active) return
            port?.postMessage(JSONObject().put("action", "capture_video").put("request", tab.fullscreen.request)
                .put("id", tab.fullscreen.video.substringAfter(':')))
            tab.capturedFullscreenRequest = tab.fullscreen.request
            return
        }
        val seconds = request.optDouble("position_ms", 0.0).takeIf { it.isFinite() && it >= 0 }?.div(1000.0) ?: return
        val play = request.optBoolean("play")
        val rawVideo = tab.fullscreen.video.substringAfter(':').toIntOrNull() != null
        // A closed-shadow declarative player may have no content-script video handle.
        if (!selectTab(tab)) return
        tab.parkedReturn = null
        tab.restorePosition = seconds to play; tab.restoreOrigin = tab.url
        tab.restoreThroughScript = port != null && rawVideo
        if (request.optBoolean("exit_fullscreen")) tab.session.exitFullScreen()
        if (port != null && rawVideo) port.postMessage(JSONObject().put("action", "restore_video")
            .put("request", tab.fullscreen.request).put("time", seconds).put("play", play))
        restoreMedia(tab)
    }

    private fun beginNavigation(tab: Tab, url: String) {
        if (current() === tab) clearTabError()
        closePrompt(tab)
        tab.element = null; tab.contextArmed = 0
        if (url != "about:blank") tab.startPage = false
        tab.errorReason = ""
        tab.loading = url != "about:blank"
        tab.progress = 0
        tab.error = ""
    }

    fun navigate(value: String) = dispatch {
        val url = WebBrowserAddress.normalize(value)
        val tab = ensure() ?: return@dispatch
        if (url == null) {
            // The tab is open even though it has nowhere to go: left inactive, the panel kept waiting for it
            // and, once it was closed, held every ray press behind a hidden window (PICO 4, 2026-12-08).
            active = true
            if (tab.awake || roomForSession(null)) { wakeTab(tab); bindDisplay(tab) }
            // Not tab.error: a new tab's own about:blank load clears that before it is seen.
            notice("invalid_address"); return@dispatch
        }
        if (!tab.awake && !roomForSession(null)) return@dispatch
        hideInput()
        active = true
        tab.parkedReturn = null; tab.pendingUrl = null; tab.savedState = null
        tab.url = url; tab.title = ""
        beginNavigation(tab, url)
        wakeTab(tab, restore = false)
        bindDisplay(tab)
        tab.session.setFocused(true)
        attachInput(tab)
        loadOrQueue(tab, url)
        publish()
    }

    fun attach(value: Surface, w: Int, h: Int, id: Long, windowId: Int = 1): Boolean {
        if (closed.get() || windowId !in 1..windowLimit || !value.isValid || w !in 256..4096 || h !in 256..4096 || id <= 0) return false
        dispatch {
            val slot = window(windowId)
            if (id < slot.generation || id <= slot.detachedThrough || !value.isValid) return@dispatch
            releaseDisplay(slot)
            WebBrowserTrail.mark("web.surface", "attach w=$windowId gen=$id size=${w}x$h")
            slot.surface = value; slot.width = w; slot.height = h; slot.generation = id; slot.needsSurface = false
            // Late Surface callbacks after the last close must not resurrect a blank tab.
            tabs.firstOrNull { it.id == slot.tab }?.let(::bindDisplay)
            publish()
        }
        return true
    }
    fun detach(id: Long, windowId: Int = 1) = dispatch { if (windowId in 1..4) detachNow(id, window(windowId)) }
    fun releaseForResize(id: Long, windowId: Int): Boolean {
        if (windowId !in 1..4) return false
        val finished = CountDownLatch(1)
        val release = {
            try {
                val slot = window(windowId)
                if (id == slot.generation) { releaseDisplay(slot); slot.surface = null; WebBrowserTrail.mark("web.surface", "resize_release w=$windowId gen=$id") }
                slot.detachedThrough = maxOf(slot.detachedThrough, id)
                publish()
            } finally { finished.countDown() }
        }
        if (Looper.myLooper() == Looper.getMainLooper()) release() else ui.post { release() }
        return try { finished.await(1500, TimeUnit.MILLISECONDS) } catch (_: InterruptedException) {
            Thread.currentThread().interrupt(); false
        }
    }
    private fun detachNow(id: Long, slot: Window) {
        if (id == slot.generation) {
            WebBrowserTrail.mark("web.surface", "detach w=${slot.id} gen=$id")
            slot.owner?.let(::suspendTab)
            releaseDisplay(slot); slot.surface = null
            if (focusedWindow == slot.id) hideInput()
        }
        slot.detachedThrough = maxOf(slot.detachedThrough, id)
        publish()
    }
    fun detachBeforeSessionStop(id: Long, windowId: Int = 1): Boolean {
        if (windowId !in 1..4) return false
        if (Looper.myLooper() == Looper.getMainLooper()) { detachNow(id, window(windowId)); return true }
        val finished = CountDownLatch(1)
        ui.post { try { detachNow(id, window(windowId)) } finally { finished.countDown() } }
        return try { finished.await(1500, TimeUnit.MILLISECONDS) } catch (_: InterruptedException) {
            Thread.currentThread().interrupt(); false
        }
    }
    private fun bindDisplay(tab: Tab) {
        val slot = window(tab.window)
        val target = slot.surface ?: return
        if (!tab.awake || !target.isValid || !active || slot.tab != tab.id) return
        if (slot.owner === tab) return
        releaseDisplay(slot)
        val session = tab.session
        val next = session.acquireDisplay()
        slot.display = next; slot.owner = tab
        tab.render.bind(SystemClock.uptimeMillis())
        next.surfaceChanged(GeckoDisplay.SurfaceInfo.Builder(target).size(slot.width, slot.height)
            .newSurfaceProvider {
                if (slot.owner === tab) { WebBrowserTrail.mark("web.surface", "lost w=${slot.id} gen=${slot.generation}"); releaseDisplay(slot); slot.needsSurface = true; publish() }
            }.build())
        if (slot.display !== next) return
        // Gecko clears draw callbacks when its compositor detaches. Register for each display binding.
        val draw = Runnable {
            if (slot.display === next && ownsSession(tab, session)) tab.render.draw(SystemClock.uptimeMillis())
        }
        runCatching { session.compositorController.addDrawCallback(draw) }.onSuccess { slot.drawCallback = draw }
            .onFailure { WebBrowserTrail.mark("web.frames", "w=${slot.id} tab=${tab.id} callback_error=${it.javaClass.simpleName}") }
        tab.session.setActive(true)
        WebBrowserTrail.mark("web.display", "bind w=${slot.id} tab=${tab.id} gen=${slot.generation} size=${slot.width}x${slot.height}")
        scheduleRenderCheck()
        tab.session.setFocused(slot.id == focusedWindow)
        if (slot.id == focusedWindow) attachInput(tab)
        tab.ports.keys.forEach { runCatching { it.postMessage(JSONObject().put("action", "resume")) } }
        sendPageBetaVisibility(tab)
        sendPickMode(tab)
    }
    private fun releaseDisplay(slot: Window) {
        val old = slot.display; val owner = slot.owner; val draw = slot.drawCallback
        slot.display = null; slot.owner = null; slot.drawCallback = null
        if (old != null && owner != null) {
            if (draw != null) runCatching { owner.session.compositorController.removeDrawCallback(draw) }
            owner.render.unbind()
            WebBrowserTrail.mark("web.display", "release w=${slot.id} tab=${owner.id} draws=${owner.render.draws}")
            old.surfaceDestroyed(); owner.session.releaseDisplay(old)
        }
    }

    private fun traceMedia(tab: Tab, port: WebExtension.Port, items: JSONArray) {
        val now = SystemClock.uptimeMillis()
        val previous = tab.mediaTrace[port]?.activeFrames.orEmpty()
        val activeFrames = mutableMapOf<Long, WebBrowserVideoFrames>()
        var interval = WebBrowserVideoFrames.Interval()
        var videos = 0
        var playing = 0
        var ready = 0L
        var error = 0L
        for (index in 0 until minOf(16, items.length())) {
            val item = items.optJSONObject(index) ?: continue
            val playback = WebBrowserCaptureDiagnostics.playback(item)
            videos++
            ready = maxOf(ready, playback.optLong("ready_state"))
            error = maxOf(error, playback.optLong("error_code"))
            if (!item.optBoolean("playing")) continue
            playing++
            val id = item.optLong("id")
            val epoch = item.optLong("network_epoch")
            val decoded = playback.optLong("decoded_frames", -1)
            val presented = playback.optLong("presented_frames", -1)
            val dropped = playback.optLong("dropped_frames", -1)
            if (id <= 0 || epoch <= 0 || decoded < 0 || presented < 0 || dropped < 0 || id in activeFrames) continue
            val frames = WebBrowserVideoFrames(id, epoch, now, decoded, presented, dropped)
            activeFrames[id] = frames
            interval += frames.since(previous[id], tab.render.boundAt)
        }
        tab.mediaTrace[port] = MediaTrace(videos, playing, ready, error, activeFrames)
        val all = tab.mediaTrace.values
        val totalPlaying = all.sumOf { it.playing }
        tab.render.media(now, totalPlaying > 0, interval)
        WebBrowserTrail.change("media:${tab.id}", "web.media", "tab=${tab.id} videos=${all.sumOf { it.videos }} playing=$totalPlaying " +
            "ready=${all.maxOf { it.ready }} error=${all.maxOf { it.error }}")
    }

    private val douyinLog by lazy { DouyinPlaybackLog() }
    private var renderCheckScheduled = false
    private var lastProbe = 0L
    private fun scheduleRenderCheck() {
        if (renderCheckScheduled || closed.get()) return
        renderCheckScheduled = true
        ui.postDelayed({ renderCheckScheduled = false; if (!closed.get()) renderCheck() }, 1000)
    }
    /** Once a second while a page is shown: white verdicts, recoveries and each window's live state. */
    private fun renderCheck() {
        val now = SystemClock.uptimeMillis()
        val shown = windows.mapNotNull { slot -> slot.owner?.let { slot to it } }
        WebBrowserTrail.publish(shown.map { (slot, tab) -> renderState(slot, tab, now) })
        for ((slot, tab) in shown) {
            val frameState = when {
                tab.render.draws > 0 -> "seen"
                tab.render.composite -> "first_composite_only"
                else -> "none"
            }
            WebBrowserTrail.change("frames:${slot.id}", "web.frames", "w=${slot.id} tab=${tab.id} gen=${slot.generation} $frameState")
            // Smoothness per site: composites, hitches while video decodes and the video's shown/dropped frames.
            tab.render.perf(now)?.let { perf ->
                val host = hostOf(tab)
                WebBrowserTrail.change("perf:${slot.id}", "web.perf", "w=${slot.id} tab=${tab.id} host=$host size=${slot.width}x${slot.height} " +
                    "videos=${tab.mediaTrace.values.sumOf { it.videos }} $perf", "$host:${slot.width}x${slot.height}:${perf.signature()}")
            }
            val verdict = tab.render.verdict(now)
            for (reason in verdict.recovered) WebBrowserTrail.mark("web.white_recovered", "w=${slot.id} tab=${tab.id} reason=$reason", force = true)
            if (verdict.fresh.isEmpty()) continue
            WebBrowserTrail.mark("web.white_suspect", "reason=${verdict.fresh.joinToString(",")} " + renderState(slot, tab, now), force = true)
            probePixels(slot, tab)
        }
        if (shown.isNotEmpty()) scheduleRenderCheck()
    }
    private fun renderState(slot: Window, tab: Tab, now: Long): String {
        val r = tab.render
        val media = tab.mediaTrace.values
        return "w=${slot.id} tab=${tab.id} host=${hostOf(tab)} active=${if (active) 1 else 0} " +
            "loading=${if (tab.loading) 1 else 0} progress=${tab.progress} stop=${if (r.pageStopAt > 0) (if (r.pageOk) "ok" else "failed") else "none"} " +
            "error=${tab.error.ifEmpty { "none" }} composite=${if (r.composite) 1 else 0} contentful=${if (r.contentfulPaint) 1 else 0} " +
            "surface=${slot.width}x${slot.height} gen=${slot.generation} valid=${if (slot.surface?.isValid == true) 1 else 0} " +
            "bound_ms=${if (r.bound) now - r.boundAt else -1} draws=${r.draws} last_draw_ms=${if (r.lastDraw > 0) now - r.lastDraw else -1} " +
            "videos=${media.sumOf { it.videos }} playing=${media.sumOf { it.playing }} decoding=${if (r.decodingAt(now)) 1 else 0} " +
            "extension=$extensionState" + (if (r.lastPerf.isEmpty()) "" else " last_perf: ${r.lastPerf}")
    }
    /** What Gecko itself composited, as colour ratios: white here means the page, not the XR layer. */
    private fun probePixels(slot: Window, tab: Tab) {
        val display = slot.display ?: return
        val now = SystemClock.uptimeMillis()
        if (lastProbe > 0 && now - lastProbe < 20_000) return
        lastProbe = now
        runCatching { display.capturePixels() }.getOrNull()?.accept({ bitmap ->
            if (bitmap == null) { WebBrowserTrail.mark("web.white_probe", "w=${slot.id} tab=${tab.id} empty", force = true); return@accept }
            val columns = 48; val rows = 30
            val samples = IntArray(columns * rows) { index ->
                bitmap.getPixel((index % columns * 2 + 1) * bitmap.width / (columns * 2), (index / columns * 2 + 1) * bitmap.height / (rows * 2))
            }
            WebBrowserTrail.mark("web.white_probe", "w=${slot.id} tab=${tab.id} size=${bitmap.width}x${bitmap.height} " +
                WebBrowserPixelProbe.describe(samples), force = true)
            bitmap.recycle()
        }, { failure -> WebBrowserTrail.mark("web.white_probe", "w=${slot.id} tab=${tab.id} failed=${failure?.javaClass?.simpleName}", force = true) })
            ?: WebBrowserTrail.mark("web.white_probe", "w=${slot.id} tab=${tab.id} failed=capture", force = true)
    }

    private fun suspendTab(tab: Tab) {
        if (!tab.awake) return
        tab.restorePosition = null; tab.restoreOrigin = ""; tab.restoreThroughScript = false
        tab.editor?.finishComposingText(); tab.editor = null; tab.editing = false; tab.keyboardManual = false; tab.keyboardVisible = false
        tab.ports.keys.forEach { runCatching { it.postMessage(JSONObject().put("action", "suspend")
            .put("keep_pause", playbackHold.protects(tab.id, tab.navigation)).put("pause_token", tab.pauseToken)) } }
        tab.playback?.pause()
        tab.session.setFocused(false)
        tab.session.setActive(false)
    }

    private val mediaRelease = WebBrowserMediaRelease()
    /** Only the source worker waits. Never wait on Android UI from the frame thread. */
    fun awaitMediaRelease(): Boolean = mediaRelease.await(5000)

    private fun handoffPage(url: String) = WebBrowserBilibiliPage.handoffPage(WebBrowserTwitch.handoffPage(url))
    private fun sameHandoffPage(a: String, b: String) = a == b || handoffPage(a) == handoffPage(b)
    private fun holdOwner(request: JSONObject) = WebBrowserPlaybackHold.Owner(request.optInt("tab"),
        request.optLong("navigation", -1), handoffPage(request.optString("origin")), request.optLong("pause_token"))
    private fun holdOwner(tab: Tab) = WebBrowserPlaybackHold.Owner(tab.id, tab.navigation,
        handoffPage(tab.url), tab.pauseToken)
    private fun pauseConfirmed(tab: Tab): Boolean = tab.pauseToken > 0 &&
        tab.ports.filterValues { it == tab.navigation }.keys.let { ports ->
            ports.isNotEmpty() && ports.all { tab.pauseReports[it]?.first == tab.pauseToken } &&
                (ports.any { tab.pauseReports[it]?.second == true } || !tab.playing)
        }
    /** Keep docshell/DOM/ports. The ticket confirms the pause acknowledgement and
     * UI inactivity, not synchronous reclamation of Android hardware decoders. */
    private fun retainPage(request: JSONObject, ticket: WebBrowserMediaRelease.Ticket) {
        var suspended = false
        var awaitingReport = false
        try {
            val tab = tabs.firstOrNull { it.id == request.optInt("tab") && it.window == request.optInt("window") }
                ?: return
            if (!tab.awake || window(tab.window).tab != tab.id || memoryTight()) return
            val current = holdOwner(tab)
            if (!playbackHold.retain(holdOwner(request), current, pauseConfirmed(tab))) return
            syncPlaybackPriority()
            if (request.optBoolean("hide")) {
                pendingRetention?.ticket?.complete(false)
                val pending = PendingRetention(current, tab.ports.filterValues { it == tab.navigation }.keys.toSet(), ticket)
                pendingRetention = pending; awaitingReport = true
                ui.postDelayed({
                    if (pendingRetention === pending) { pendingRetention = null; pending.ticket.complete(false) }
                }, 4500)
                active = false; hideInput(); tabs.forEach(::suspendTab); windows.forEach(::releaseDisplay)
            }
            // Peer-window transfers retain the source lease without hiding peers.
            publish(); suspended = true
        } finally { if (!awaitingReport) ticket.complete(suspended) }
    }

    private fun resumeRetainedPage(request: JSONObject) {
        val tab = tabs.firstOrNull { it.id == request.optInt("tab") && it.window == request.optInt("window") }
        if (tab == null || !tab.awake || tab.navigation != request.optLong("navigation", -1) ||
            !sameHandoffPage(tab.url, request.optString("origin"))) {
            // A killed/navigated document cannot be reconstructed as a successful return.
            // Show surviving live windows; only an explicit user action may reload.
            active = true
            windows.forEach { slot -> tabs.firstOrNull { it.id == slot.tab && it.awake }?.let(::bindDisplay) }
            operationError = "browser_page_changed"; publish(); return
        }
        selectTab(tab)
    }

    fun action(command: String) {
        if (command == "hibernate") {
            val ticket = mediaRelease.begin()
            dispatch {
                var released = false
                try {
                    active = false; hideInput(); windows.forEach(::releaseDisplay)
                    tabs.forEach { parkTab(it, keepReturn = true) }
                    publish(); released = true
                } finally { ticket.complete(released) }
            }
        } else actionWithoutRelease(command)
    }
    private fun actionWithoutRelease(command: String) = dispatch {
        val tab = current() ?: (if (command == "resume") ensure() else null) ?: return@dispatch
        if (command in setOf("reload", "back", "forward") && !tab.awake) {
            // Gecko closes a killed/crashed session. Reloading that closed instance is a no-op.
            if (roomForSession(null)) { active = true; tab.touched = SystemClock.uptimeMillis(); wakeTab(tab); bindDisplay(tab) }
            publish(); return@dispatch
        }
        when (command) {
            "back" -> if (tab.fullScreen) tab.session.exitFullScreen() else if (tab.back) tab.session.goBack()
            "forward" -> if (tab.forward) tab.session.goForward()
            "reload" -> if (proxyStartup.ready) { tab.errorPage = ""; tab.session.reload() }
            "stop" -> { tab.pendingUrl = null; tab.session.stop(); tab.loading = false }
            "pause" -> { if (webVrRunning) WebVrNative.suspend(); active = false; tabs.forEach(::suspendTab); hideInput(); windows.forEach(::releaseDisplay) }
            "resume" -> {
                active = true
                windows.forEach { slot -> tabs.firstOrNull { it.id == slot.tab }?.let { wakeTab(it); bindDisplay(it) } }
            }
            "blur" -> { tab.session.setFocused(false); hideInput() }
            "bookmark" -> bookmarkWithPreview(focusedWindow, JSONObject())
        }
        publish()
    }

    private fun linked(tab: Tab): Boolean = tab.awake && tabs.any { it.awake &&
        (it.id == tab.opener && tab.openerLinked || it.opener == tab.id && it.openerLinked) }
    private fun unlinkSession(tab: Tab) {
        tab.openerLinked = false
        tabs.filter { it.opener == tab.id }.forEach { it.openerLinked = false }
    }
    private fun clearDocument(tab: Tab) {
        invalidatePlaybackHold(tab)
        closePrompt(tab)
        tab.loading = false
        tab.navigation++
        tab.ports.keys.toList().forEach { runCatching { it.disconnect() } }
        tab.ports.clear(); tab.media.clear(); tab.mediaTrace.clear(); tab.sources.clear(); tab.pauseToken = 0; tab.pauseReports.clear()
        tab.fullscreen.reset(); tab.fullscreenPort = null; tab.capturedFullscreenRequest = 0
        tab.fullScreen = false; tab.playback = null; tab.playing = false
        tab.restorePosition = null; tab.restoreThroughScript = false; tab.restoreOrigin = ""
        tab.editor = null; tab.editing = false; tab.protectedInput = false; tab.keyboardManual = false
        unlinkSession(tab)
    }
    private fun stoppedTab(tab: Tab, error: String) {
        // onKill/onCrash means Gecko has already closed this session. Keep only its
        // last navigation snapshot; stale media and popup links must not occupy the budget.
        tab.awake = false
        if (window(tab.window).owner === tab) releaseDisplay(window(tab.window))
        clearDocument(tab)
        if (input?.tab === tab) { hideInput(); input?.tab = null }
        tab.error = error
        publish()
    }
    private fun clearTabError() {
        when (operationError) {
            "tabs_busy", "tabs_memory", "tab_limit", "window_limit" -> operationError = ""
        }
    }
    private fun liveTab(tab: Tab) = WebBrowserTabBudget.LiveTab(
        tab.id, tab.touched, window(tab.window).tab == tab.id, tab.savedState != null || tab.url == "about:blank",
        linked(tab), tab.protectedInput, playbackHold.protects(tab.id, tab.navigation))

    private fun roomForSession(replacing: Tab?, request: TabRequest = TabRequest.WAKE): Boolean {
        val live = tabs.filter { it.awake }.map(::liveTab)
        val visible = windows.count { it.tab != 0 }
        val memory = readMemory()
        val plan = WebBrowserTabBudget.plan(request, tabs.size, live, visible, windowLimit, memory, replacing?.id)
        if (plan.error != null || (plan.park == null && live.size >= WebBrowserTabBudget.target(visible, windowLimit))) {
            WebBrowserTrail.mark("web.tabs", "request=$request result=${plan.error ?: "grow"} tabs=${tabs.size} " +
                "live=${live.size} windows=$visible limit=$windowLimit memory=$memory linked=${live.count { it.linked }} " +
                "input=${live.count { it.input }} held=${live.count { it.held }}")
        }
        if (plan.error != null) { operationError = plan.error; publish(); return false }
        clearTabError()
        plan.park?.let { id -> parkTab(tabs.first { it.id == id }) }
        return true
    }
    /** Close page docshells, scripts and decoders, retaining only Gecko's in-memory
     * history/form/scroll snapshot and our tab identity. Never clear the profile or
     * shut down the shared runtime: doing so would disrupt cookies and LAN sharing. */
    private fun parkTab(tab: Tab, keepReturn: Boolean = false) {
        if (!tab.awake || playbackHold.protects(tab.id, tab.navigation)) return
        if (keepReturn && tab.fullscreen.active) tab.parkedReturn = JSONObject()
            .put("navigation", tab.navigation).put("request", tab.fullscreen.request).put("origin", tab.url)
        suspendTab(tab)
        val slot = window(tab.window)
        if (slot.owner === tab) releaseDisplay(slot)
        clearDocument(tab)
        tab.session.textInput.setView(null)
        if (input?.tab === tab) input?.tab = null
        // Mark asleep before callbacks from close can update stale page state.
        tab.awake = false; tab.session.stop(); tab.session.close()
    }
    private fun wakeTab(tab: Tab, restore: Boolean = true) {
        if (tab.awake) return
        // Retired sessions can still have JNI/EventDispatcher work queued in Gecko.
        // Reopening that same Java/native bridge lets old work race the replacement.
        // Keep the tab/state/profile, but give every wake its own session and delegates.
        tab.session = newSession(tab.incognito); tab.awake = true; bindSession(tab)
        tab.session.open(runtime!!); tab.error = ""; operationError = ""; bindExtension(tab)
        if (restore) {
            val pending = tab.pendingUrl
            if (pending != null || !proxyStartup.ready) {
                loadOrQueue(tab, pending ?: tab.url)
            } else {
                val saved = tab.savedState
                // setActive(false) flushes asynchronously; closing immediately can retain the
                // snapshot before a same-document video switch. Never restore that old page.
                if (WebBrowserSessionState.matches(saved, tab.url)) tab.session.restoreState(saved!!)
                else tab.session.loadUri(tab.url)
            }
        }
    }
    private fun selectTab(tab: Tab): Boolean {
        val slot = window(tab.window)
        val previous = tabs.firstOrNull { it.id == slot.tab }
        if (!tab.awake && !roomForSession(previous)) return false
        hideInput(); previous?.let(::suspendTab); releaseDisplay(slot)
        wakeTab(tab)
        slot.tab = tab.id; tab.touched = SystemClock.uptimeMillis(); active = true
        focusWindow(slot.id); bindDisplay(tab); publish(); return true
    }
    private fun focusWindow(id: Int) {
        if (id !in 1..windowLimit || window(id).tab == 0) return
        if (id != focusedWindow) {
            hideInput()
            current()?.let { old ->
                // Focus moves the input/keyboard only. A second visible window keeps playing.
                old.session.setFocused(false)
            }
        }
        focusedWindow = id
        current()?.let { tab ->
            if (tab.awake) { tab.session.setFocused(true); attachInput(tab)
                tab.ports.keys.forEach { runCatching { it.postMessage(JSONObject().put("action", "resume")) } }
            }
        }
    }
    private fun layout() = WebBrowserWindowLayout(tabs.map { WebBrowserWindowLayout.Tab(it.id, it.window, it.opener, it.incognito) },
        windows.filter { it.tab != 0 }.associate { it.id to it.tab }, focusedWindow)

    private fun applyLayout(plan: WebBrowserWindowLayout): Boolean {
        val before = layout()
        if (before == plan) return true
        val retained = plan.tabs.map { it.id }.toSet()
        val visible = plan.selected.values.toSet()
        val required = tabs.count { it.id in retained && (it.awake || it.id in visible) }
        val limit = WebBrowserTabBudget.target(plan.selected.size, windowLimit)
        val toPark = tabs.filter { it.id in retained && it.awake && it.id !in visible && liveTab(it).canPark }
            .sortedBy { it.touched }.take(maxOf(0, required - limit))
        val nextLive = required - toPark.size
        // Merging must not discard unsent fields or opener chains to meet the smaller
        // background target. Keep those sessions within the device's hard window budget.
        if (nextLive > windowLimit) {
            operationError = "tabs_busy"; publish(); return false
        }
        if (WebBrowserTabBudget.layoutNeedsHeadroom(before.selected.size, plan.selected.size,
                tabs.count { it.awake }, nextLive) && readMemory() != Memory.NORMAL) {
            operationError = "tabs_memory"; publish(); return false
        }
        clearTabError()
        changingLayout = true
        try {
            hideInput(); downTime = 0
            // Only changed displays are released: a surviving cinema page never blinks or pauses.
            windows.filter { it.tab != (plan.selected[it.id] ?: 0) }.forEach(::releaseDisplay)
            tabs.filter { it.id !in visible }.forEach(::suspendTab)
            val removed = tabs.filter { it.id !in retained }
            tabs.removeAll(removed.toSet())
            removed.forEach { tab ->
                invalidatePlaybackHold(tab)
                closePrompt(tab)
                val wasAwake = tab.awake; tab.awake = false
                unlinkSession(tab)
                tab.ports.keys.toList().forEach { runCatching { it.disconnect() } }; tab.ports.clear()
                tab.session.textInput.setView(null)
                if (input?.tab === tab) input?.tab = null
                if (wasAwake) tab.session.close()
            }
            val byId = tabs.associateBy { it.id }
            tabs.clear()
            plan.tabs.forEach { entry -> byId[entry.id]?.let { it.window = entry.window; tabs.add(it) } }
            windows.forEach { it.tab = plan.selected[it.id] ?: 0 }
            toPark.forEach(::parkTab)
            if (tabs.isEmpty()) { active = false; focusedWindow = 1 }
            else {
                plan.selected.values.forEach { id -> tabs.first { it.id == id }.let { wakeTab(it); bindDisplay(it) } }
                focusWindow(plan.focused)
            }
            layoutRevision++
            privateTabsChanged()
        } finally { changingLayout = false }
        publish(); return true
    }
    private fun closeTab(tab: Tab) { applyLayout(layout().close(setOf(tab.id))) }
    fun command(value: String) {
        if (closed.get() || value.length > 8192) return
        val request = runCatching { JSONObject(value) }.getOrNull() ?: return
        if (request.optString("action") == "retain_page") {
            // Begin before posting UI work so the source worker cannot pass an old ticket.
            val ticket = mediaRelease.begin()
            dispatch { retainPage(request, ticket) }
        } else commandOnUi(request)
    }
    private fun commandOnUi(request: JSONObject) = dispatch {
        if (request.optString("action") == "keyboard_mode") {
            val enabled = request.optBoolean("enabled")
            if (customKeyboard != enabled) {
                hideInput()
                customKeyboard = enabled
                tabs.filter { it.awake }.forEach(::installKeyboardDelegate)
                current()?.let { tab ->
                    if (active) {
                        attachInput(tab)
                        if (enabled) captureKeyboardEditor(tab)
                        else input?.let { view ->
                            (view.context.getSystemService(android.content.Context.INPUT_METHOD_SERVICE) as android.view.inputmethod.InputMethodManager).restartInput(view)
                        }
                    }
                }
                publish()
            }
            return@dispatch
        }
        val id = request.optInt("window", focusedWindow)
        if (id !in 1..windowLimit) return@dispatch
        operationError = ""
        when (request.optString("action")) {
            "page_beta_visibility" -> {
                val tab = tabs.firstOrNull { it.id == window(id).tab } ?: return@dispatch
                if (tab.pageBetaVisibility.update(request, id, tab.id, tab.navigation)) sendPageBetaVisibility(tab)
            }
            "bookmark" -> bookmarkWithPreview(id, request)
            "prepare_spatial" -> {
                val tab = current() ?: return@dispatch
                if (!active || tab.window != id || tab.id != request.optInt("tab") || tab.navigation != request.optLong("navigation") ||
                    tab.url != request.optString("origin") || !networkEnabled(tab)) return@dispatch
                val port = tab.ports.entries.singleOrNull { it.value == tab.navigation && it.key.sender.isTopLevel }?.key ?: return@dispatch
                runCatching { port.postMessage(JSONObject().put("action", "prepare_spatial").put("page", tab.url)
                    .put("token", request.getLong("prepare_token"))) }
            }
            "network_capture" -> {
                val tab = tabs.firstOrNull { it.id == window(id).tab } ?: return@dispatch
                networkPolicy()?.set(tab.url, request.optBoolean("enabled"))
                tabs.filter { WebBrowserNetworkPolicy.origin(it.url) == WebBrowserNetworkPolicy.origin(tab.url) }.forEach { item ->
                    item.sources.clear()
                    item.media.values.forEach { list -> for (index in 0 until list.length()) list.getJSONObject(index).put("network_media", false) }
                    sendNetworkPolicy(item)
                }
            }
            "capture_video", "restore_video" -> videoReturn(request)
            "locate_video" -> {
                val tab = tabs.firstOrNull { it.id == request.optInt("tab") && it.window == id } ?: return@dispatch
                val number = request.optLong("request")
                if (!tab.awake || number <= 0 || tab.navigation != request.optLong("navigation", -1)) return@dispatch
                val ports = tab.ports.filterValues { it == tab.navigation }.keys
                tab.videoLocate = JSONObject().put("request", number).put("navigation", tab.navigation)
                    .put("ports", ports.size).put("frames", JSONArray())
                ports.forEach { runCatching { it.postMessage(JSONObject().put("action", "locate_video").put("request", number)) } }
            }
            "resume_retained_page" -> resumeRetainedPage(request)
            "pick_mode" -> setPicking(id, request.optBoolean("on"))
            "copy_selection" -> tabs.firstOrNull { it.id == window(id).tab }?.let(::copySelection)
            "element_action" -> {
                val tab = tabs.firstOrNull { it.id == request.optInt("tab") && it.window == id } ?: return@dispatch
                val element = tab.element ?: return@dispatch
                if (element.id != request.optLong("element")) return@dispatch
                tab.element = null
                val action = request.optString("choice")
                if (element.navigation == tab.navigation && action in element.actions()) when (action) {
                    "save_image", "save_video", "save_audio" -> saveAddress(element.source, element.page, tab.incognito)
                    "save_link" -> saveAddress(element.link, element.page, tab.incognito)
                    "copy_link" -> copyText(element.link)
                    "copy_source" -> copyText(element.source)
                    "copy_link_text" -> copyText(element.linkText)
                    "open_link" -> navigate(element.link)
                }
            }
            "download_cancel" -> downloads.cancel(request.optInt("download"))
            "download_clear" -> downloads.clear()
            "extensions_store" -> openPage(id, WebBrowserExtensionRules.STORE)
            "extension_answer", "extension_enable", "extension_remove", "extension_options", "extension_run" -> extensions.command(request)
            "logins_offer" -> { logins?.setOffer(request.optBoolean("on", true)); publish() }
            "logins_remove" -> {
                val list = request.optJSONArray("guids") ?: JSONArray()
                logins?.remove((0 until minOf(list.length(), WebBrowserLogins.MAX_LOGINS)).map { list.optString(it) }.toSet())
                publish()
            }
            "login_offer" -> {
                val tab = tabs.firstOrNull { it.id == request.optInt("tab") && it.window == id } ?: return@dispatch
                val offer = tab.loginOffer?.takeIf { it.id == request.optLong("offer") } ?: return@dispatch
                when (request.optString("response")) {
                    "save" -> logins?.save(offer.origin, offer.formActionOrigin, offer.httpRealm, offer.username, offer.password, offer.guid, System.currentTimeMillis())
                    "never" -> logins?.refuse(offer.origin)
                    else -> return@dispatch
                }
                tab.loginOffer = null; publish()
            }
            "prompt" -> {
                val tab = tabs.firstOrNull { it.id == request.optInt("tab") && it.window == id } ?: return@dispatch
                val pending = tab.prompt ?: return@dispatch
                if (pending.id != request.optLong("prompt")) return@dispatch
                if (request.optString("response") == "confirm" && !pending.answer(request)) return@dispatch
                if (request.optString("response") != "confirm") pending.dismiss()
                tab.prompt = null; publish()
            }
            "release_retained_page" -> {
                if (playbackHold.release(holdOwner(request))) {
                    syncPlaybackPriority()
                    tabs.firstOrNull { it.id == request.optInt("tab") && it.navigation == request.optLong("navigation", -1) &&
                        sameHandoffPage(it.url, request.optString("origin")) && it.pauseToken == request.optLong("pause_token") }?.let { tab ->
                        tab.ports.keys.forEach { runCatching { it.postMessage(JSONObject().put("action", "release_pause_media")
                            .put("token", tab.pauseToken).put("play", false)) } }
                        tab.pauseToken = 0; tab.pauseReports.clear(); tab.pauseWasPlaying = false; tab.pauseHasDom = false
                    }
                }
            }
            "restore_weibo", "restore_tencent", "restore_mango", "restore_migu", "restore_cctv", "restore_youku", "restore_iqiyi", "restore_douyin", "restore_niconico", "restore_twitch", "restore_tiktok", "restore_instagram", "restore_ted", "restore_redbull", "restore_naver", "restore_reddit", "restore_streamable", "restore_archive", "restore_odysee", "restore_dailymotion" -> {
                val tab = tabs.firstOrNull { it.id == request.optInt("tab") && it.window == id } ?: return@dispatch
                val action = request.optString("action")
                val origin = request.optString("origin")
                if (!tab.awake || window(id).tab != tab.id || tab.navigation != request.optLong("navigation", -1) ||
                    (if (action == "restore_twitch") !WebBrowserTwitch.sameHandoffPage(tab.url, origin) else tab.url != origin)) return@dispatch
                val selection = request.optString("selection")
                val kind=when(action) { "restore_tencent" -> "tencent"; "restore_mango" -> "mango"; "restore_migu" -> "migu"; "restore_cctv" -> "cctv"; "restore_youku" -> "youku"; "restore_niconico" -> "niconico"; "restore_twitch" -> "twitch"; "restore_tiktok" -> "tiktok"; "restore_instagram" -> "instagram"; "restore_ted" -> "ted"; "restore_redbull" -> "redbull"; "restore_naver" -> "naver"; "restore_reddit" -> "reddit"; "restore_streamable" -> "streamable"; "restore_archive" -> "archive"; "restore_odysee" -> "odysee"; "restore_dailymotion" -> "dailymotion"; "restore_iqiyi" -> "iqiyi"; "restore_douyin" -> "douyin"; else -> "weibo" }
                if(kind=="naver"){
                    val witness=tab.naverReturns.remove(selection) ?: return@dispatch
                    if(witness.first !in tab.ports)return@dispatch
                    witness.first.postMessage(JSONObject(witness.second.toString()).put("action","restore_naver")
                        .put("time",request.optLong("position_ms").coerceAtLeast(0)/1000.0).put("play",request.optBoolean("play")))
                    return@dispatch
                }
                if(kind=="instagram"){
                    val witness=tab.instagramReturns.remove(selection) ?: return@dispatch
                    if(witness.first !in tab.ports)return@dispatch
                    witness.first.postMessage(JSONObject().put("action","restore_instagram").put("identity",witness.second)
                        .put("page",tab.url).put("time",request.optLong("position_ms").coerceAtLeast(0)/1000.0).put("play",request.optBoolean("play")))
                    return@dispatch
                }
                for ((port,list) in tab.sources) for (index in 0 until list.length()) {
                    val item = list.getJSONObject(index)
                    val data=item.optJSONObject(kind) ?: continue
                    if (WebBrowserMediaPolicy.selectedCandidate(listOf(item),selection) == null) continue
                    port.postMessage(JSONObject().put("action","restore_$kind").put("id",item.optString("id"))
                        .put("epoch",item.optLong("network_epoch")).put("page",data.getString("page")).put("revision",data.optString("revision"))
                        .put("time",request.optLong("position_ms").coerceAtLeast(0)/1000.0).put("play",request.optBoolean("play")))
                }
            }
            "restore_bilibili" -> {
                val tab = tabs.firstOrNull { it.id == request.optInt("tab") && it.window == id } ?: return@dispatch
                if (!tab.awake || window(id).tab != tab.id || tab.navigation != request.optLong("navigation", -1) ||
                    !WebBrowserBilibiliPage.sameHandoffPage(tab.url, request.optString("origin"))) return@dispatch
                for ((port, list) in tab.sources) for (index in 0 until list.length()) {
                    val item = list.getJSONObject(index)
                    val selection = request.optString("selection")
                    val live = WebBrowserBilibiliLive.metadata(item, tab.url)
                    if (live != null) {
                        if (WebBrowserMediaPolicy.selectedCandidate(listOf(item), selection) == null) continue
                        port.postMessage(JSONObject().put("action", "restore_bilibili_live").put("id", item.optString("id"))
                            .put("epoch", item.optLong("network_epoch")).put("source", item.optString("bilibili_source"))
                            .put("page", live.getString("page")).put("room", live.getString("room"))
                            .put("revision", live.getInt("revision")).put("play", request.optBoolean("play")))
                        continue
                    }
                    val data = WebBrowserMediaPolicy.bilibiliReturnTarget(item, selection, tab.url) ?: continue
                    port.postMessage(JSONObject().put("action", "restore_bilibili").put("id", item.optString("id"))
                        .put("epoch", item.optLong("network_epoch")).put("source", item.optString("bilibili_source"))
                        .put("page", data.optString("page")).put("content", data.optString("id"))
                        .put("cid", data.optString("cid")).put("part", data.optInt("part")).put("ep", data.optString("ep"))
                        .put("time", request.optLong("position_ms").coerceAtLeast(0) / 1000.0).put("play", request.optBoolean("play")))
                }
            }
            "restore_direct" -> {
                val tab = tabs.firstOrNull { it.id == request.optInt("tab") && it.window == id } ?: return@dispatch
                if (!tab.awake || window(id).tab != tab.id || tab.navigation != request.optLong("navigation", -1) ||
                    tab.url != request.optString("origin")) return@dispatch
                for ((port, list) in tab.sources) for (index in 0 until list.length()) {
                    val item = list.getJSONObject(index)
                    if (item.optString("capture_identity") != request.optString("selection") || WebBrowserDirectFile.resource(item) == null) continue
                    port.postMessage(JSONObject().put("action", "restore_direct").put("id", item.optString("id"))
                        .put("epoch", item.optLong("network_epoch")).put("source", item.optString("source"))
                        .put("time", request.optLong("position_ms").coerceAtLeast(0) / 1000.0).put("play", request.optBoolean("play")))
                }
            }
            "pause_tab", "resume_tab" -> {
                val tab = tabs.firstOrNull { it.id == request.optInt("tab") && it.window == id } ?: return@dispatch
                if (!tab.awake || window(id).tab != tab.id || tab.navigation != request.optLong("navigation", -1) ||
                    !sameHandoffPage(tab.url, request.optString("origin"))) return@dispatch
                if (request.optString("action") == "pause_tab") {
                    val token = request.optLong("pause_token")
                    if (token <= 0 || token <= tab.pauseToken) return@dispatch
                    tab.pauseToken = token; tab.pauseReports.clear()
                    val originals = tab.ports.filterValues { it == tab.navigation }.keys.associateWith { port ->
                        val list = tab.media[port] ?: JSONArray()
                        (0 until list.length()).map { list.getJSONObject(it) }
                    }
                    tab.pauseHasDom = originals.values.flatten().any { it.optString("id").toLongOrNull() != null }
                    tab.pauseWasPlaying = tab.playing || originals.values.flatten().any { it.optBoolean("playing") }
                    tab.playback?.pause()
                    originals.forEach { (port, items) -> runCatching { port.postMessage(JSONObject().put("action", "pause_media").put("token", token)
                        .put("playing_ids", JSONArray(items.filter { it.optBoolean("playing") }.map { it.optString("id") }))) } }
                } else if (tab.pauseToken > 0 && tab.pauseToken == request.optLong("pause_token")) {
                    if (playbackHold.release(holdOwner(request))) syncPlaybackPriority()
                    // DOM videos restore their own saved state. MediaSession.play can arrive
                    // after a subsequent pause; use it only for players without a DOM video.
                    val dom = tab.pauseHasDom || tab.pauseReports.values.any { it.first == tab.pauseToken && it.second }
                    val restore = request.optBoolean("restore_paused") || request.optBoolean("was_playing")
                    tab.ports.keys.forEach { runCatching { it.postMessage(JSONObject().put("action", "release_pause_media")
                        .put("token", tab.pauseToken).put("play", restore)) } }
                    tab.pauseToken = 0; tab.pauseReports.clear()
                    if (!dom && restore && tab.pauseWasPlaying) tab.playback?.play()
                    tab.pauseWasPlaying = false; tab.pauseHasDom = false
                }
            }
            "focus" -> focusWindow(id)
            "site_data" -> showSiteData(request.optBoolean("open"))
            "clear_site" -> clearSiteData(request.optString("site"))
            "clear_sites" -> clearSiteData(null)
            "new", "new_window", "new_private_window" -> {
                val incognito = request.optString("action") == "new_private_window"
                if (runtime == null) { ensure(incognito); active = true; current()?.let(::bindDisplay); return@dispatch }
                val separate = incognito || request.optString("action") == "new_window"
                val destination = if (separate) freeWindow() else id
                if (destination == null) { operationError = "window_limit"; publish(); return@dispatch }
                val replacing = if (separate) null else tabs.firstOrNull { it.id == window(id).tab }
                if (!roomForSession(replacing, if (separate) TabRequest.NEW_WINDOW else TabRequest.NEW_TAB)) return@dispatch
                val tab = createTab(destination, incognito = if (separate) incognito else incognito(destination))
                tabs.add(tab); layoutRevision++; tab.session.open(runtime!!); bindExtension(tab)
                privateTabsChanged(); selectTab(tab); tab.session.loadUri("about:blank")
            }
            "select" -> tabs.firstOrNull { it.id == request.optInt("tab") && it.window == id }?.let(::selectTab)
            "close" -> tabs.firstOrNull { it.id == request.optInt("tab") && it.window == id }?.let(::closeTab)
            "close_window" -> applyLayout(layout().close(tabs.filter { it.window == id }.map { it.id }.toSet()))
            "detach", "merge", "move_tab", "merge_window" -> {
                val action = request.optString("action")
                val moving = tabs.filter { it.window == id && (action == "merge_window" || it.id == request.optInt("tab")) }
                if (moving.isEmpty()) return@dispatch
                val destination = when {
                    request.optInt("destination") > 0 -> request.optInt("destination")
                    action == "detach" || action == "move_tab" -> freeWindow()
                    else -> windows.firstOrNull { it.id != id && it.tab != 0 && incognito(it.id) == incognito(id) }?.id
                }
                // Private and ordinary tabs never share a window.
                if (destination != null && tabs.any { it.window == destination && it.incognito != incognito(id) }) return@dispatch
                if (destination == null || destination !in 1..windowLimit || destination == id ||
                    (action == "merge_window" && window(destination).tab == 0)) {
                    operationError = "window_limit"; publish(); return@dispatch
                }
                applyLayout(layout().move(moving.map { it.id }.toSet(), destination))
            }
        }
        publish()
    }
    fun windowPointer(windowId: Int, command: String, x: Float, y: Float, scroll: Float) = dispatch {
        if (windowId !in 1..windowLimit) return@dispatch
        if (command in setOf("down", "select_down", "context")) focusWindow(windowId)
        if (command == "down") setPicking(windowId, false)
        else if (command == "select_down" || command == "context") setPicking(windowId, true)
        if (windowId == focusedWindow) pointer(command, x, y, scroll)
    }

    fun pointer(command: String, x: Float, y: Float, scroll: Float) = dispatch {
        if (!active || window().display == null || !x.isFinite() || !y.isFinite() || !scroll.isFinite()) return@dispatch
        val tab = current() ?: return@dispatch
        if (command in setOf("select_down", "select_move", "select_up", "context")) { mouseButton(tab, command, x, y); return@dispatch }
        if (command == "down") { tab.session.setFocused(true); input?.requestFocus() }
        val now = SystemClock.uptimeMillis()
        val code = when (command) {
            "down" -> { downTime = now; MotionEvent.ACTION_DOWN }
            "move" -> if (downTime > 0) MotionEvent.ACTION_MOVE else MotionEvent.ACTION_HOVER_MOVE
            "up" -> if (downTime > 0) MotionEvent.ACTION_UP else return@dispatch
            "cancel" -> if (downTime > 0) MotionEvent.ACTION_CANCEL else return@dispatch
            "scroll" -> MotionEvent.ACTION_SCROLL
            else -> return@dispatch
        }
        val mouse = code == MotionEvent.ACTION_HOVER_MOVE || code == MotionEvent.ACTION_SCROLL
        val properties = MotionEvent.PointerProperties().apply { id = 0; toolType = if (mouse) MotionEvent.TOOL_TYPE_MOUSE else MotionEvent.TOOL_TYPE_FINGER }
        val coordinates = MotionEvent.PointerCoords().apply {
            this.x = x.coerceIn(0f, 1f) * (window().width - 1); this.y = y.coerceIn(0f, 1f) * (window().height - 1)
            pressure = if (mouse) 0f else 1f; size = 1f
            if (code == MotionEvent.ACTION_SCROLL) setAxisValue(MotionEvent.AXIS_VSCROLL, scroll.coerceIn(-8f, 8f))
        }
        val event = MotionEvent.obtain(if (downTime > 0) downTime else now, now, code, 1, arrayOf(properties), arrayOf(coordinates),
            0, 0, 1f, 1f, 0, 0, if (mouse) InputDevice.SOURCE_MOUSE else InputDevice.SOURCE_TOUCHSCREEN, 0)
        try {
            if (mouse) tab.session.panZoomController.onMotionEvent(event) else tab.session.panZoomController.onTouchEvent(event)
        } finally { event.recycle() }
        if (code == MotionEvent.ACTION_UP || code == MotionEvent.ACTION_CANCEL) downTime = 0
    }

    /** Pick mode: a real mouse. Its held left button selects text like a desktop browser instead of
     * scrolling; a right click asks Gecko what is under the pointer (onContextMenu). */
    private fun mouseButton(tab: Tab, command: String, x: Float, y: Float) {
        val now = SystemClock.uptimeMillis()
        fun send(action: Int, buttons: Int, down: Long) {
            val properties = MotionEvent.PointerProperties().apply { id = 0; toolType = MotionEvent.TOOL_TYPE_MOUSE }
            val coordinates = MotionEvent.PointerCoords().apply {
                this.x = x.coerceIn(0f, 1f) * (window().width - 1); this.y = y.coerceIn(0f, 1f) * (window().height - 1)
                pressure = if (buttons != 0) 1f else 0f; size = 1f
            }
            val event = MotionEvent.obtain(down, now, action, 1, arrayOf(properties), arrayOf(coordinates),
                0, buttons, 1f, 1f, 0, 0, InputDevice.SOURCE_MOUSE, 0)
            // GeckoView routes a mouse-tool touch event with a button held to its mouse path (PanZoomController).
            try { tab.session.panZoomController.onTouchEvent(event) } finally { event.recycle() }
        }
        when (command) {
            "select_down" -> {
                tab.session.setFocused(true)
                if (mouseDownTime > 0) send(MotionEvent.ACTION_UP, MotionEvent.BUTTON_PRIMARY, mouseDownTime)
                mouseDownTime = now; send(MotionEvent.ACTION_DOWN, MotionEvent.BUTTON_PRIMARY, now)
            }
            "select_move" -> if (mouseDownTime > 0) send(MotionEvent.ACTION_MOVE, MotionEvent.BUTTON_PRIMARY, mouseDownTime)
            "select_up" -> if (mouseDownTime > 0) { tab.pickClickAt = now; send(MotionEvent.ACTION_UP, MotionEvent.BUTTON_PRIMARY, mouseDownTime); mouseDownTime = 0 }
            "context" -> {
                tab.session.setFocused(true)
                tab.element = null; tab.contextArmed = now; tab.pickClickAt = now
                val top = tab.ports.filter { (port, navigation) -> navigation == tab.navigation && port.sender.isTopLevel }.keys
                val request = ++pickRequest
                val message = JSONObject().put("action", "pick_at").put("request", request)
                    .put("x", x.coerceIn(0f, 1f).toDouble()).put("y", y.coerceIn(0f, 1f).toDouble())
                top.forEach { runCatching { it.postMessage(message) } }
                val navigation = tab.navigation
                // The page answers within a frame or two; silence means nothing there to pick.
                ui.postDelayed({
                    if (tab.contextArmed == now && tab.navigation == navigation) { tab.contextArmed = 0; notice("pick_nothing") }
                }, CONTEXT_WAIT_MS)
            }
        }
    }

    private fun copyText(text: String) {
        val clipboard = activity()?.getSystemService(android.content.Context.CLIPBOARD_SERVICE) as? android.content.ClipboardManager
        if (clipboard == null || text.isEmpty()) { notice("copy_empty"); return }
        clipboard.setPrimaryClip(android.content.ClipData.newPlainText("Thru3D", text))
        notice("copied", text.codePointCount(0, text.length))
    }

    /** Asks every frame of the page for its selected text (the extension's getSelection()), then copies the longest. */
    private fun copySelection(tab: Tab) {
        val ports = tab.ports.filterValues { it == tab.navigation }.keys.toSet()
        if (!tab.awake || ports.isEmpty()) { notice("copy_empty"); return }
        val read = SelectionRead(tab, tab.navigation, ++selectionSerial, ports)
        selectionRead = read
        ports.forEach { runCatching { it.postMessage(JSONObject().put("action", "selection_text").put("request", read.request)) } }
        ui.postDelayed({ finishSelection(read) }, SELECTION_WAIT_MS)
    }
    private fun finishSelection(read: SelectionRead) {
        if (selectionRead !== read) return
        selectionRead = null
        if (closed.get() || read.tab.navigation != read.navigation) return
        val text = WebBrowserPick.chooseSelection(read.texts.values)
        if (text.isEmpty()) notice("copy_empty") else copyText(text)
    }

    /** Saves a picture, video or link target through the page's own cookies, into the downloads list. */
    private fun saveAddress(address: String, page: String, incognito: Boolean) {
        WebBrowserPick.dataUri(address)?.let { (mime, bytes) ->
            if (!downloads.start("", mapOf("content-type" to mime), java.io.ByteArrayInputStream(bytes), incognito = incognito)) notice("download_busy")
            return
        }
        val engine = runtime
        if (engine == null || !proxyStartup.ready || !WebBrowserPick.web(address)) { notice("save_failed"); return }
        val builder = org.mozilla.geckoview.WebRequest.Builder(address)
        if (WebBrowserPick.web(page)) builder.referrer(page)
        org.mozilla.geckoview.GeckoWebExecutor(engine).fetch(builder.build(),
            if (incognito) org.mozilla.geckoview.GeckoWebExecutor.FETCH_FLAGS_PRIVATE else org.mozilla.geckoview.GeckoWebExecutor.FETCH_FLAGS_NONE).accept({ response ->
            ui.post {
                if (response == null || response.statusCode !in 200..299) { runCatching { response?.body?.close() }; notice("save_failed") }
                else if (closed.get() || !downloads.start(response.uri, response.headers, response.body, incognito = incognito)) notice("download_busy")
            }
        }, { ui.post { notice("save_failed") } })
    }

    private fun installKeyboardDelegate(tab: Tab) {
        // Observe visibility without replacing Gecko's complete system-IME behavior.
        tab.session.textInput.setDelegate(null)
        val system = tab.session.textInput.delegate
        tab.session.textInput.setDelegate(object : GeckoSession.TextInputDelegate {
            private fun owns(session: GeckoSession) = ownsSession(tab, session) && current() === tab && active
            override fun restartInput(session: GeckoSession, reason: Int) {
                if (!owns(session)) return
                keyboardEditorSerial++
                if (!customKeyboard) system.restartInput(session, reason)
                if (reason == GeckoSession.TextInputDelegate.RESTART_REASON_BLUR) {
                    if (tab.keyboardManual) {
                        tab.editing = false; tab.editor = null
                        if (customKeyboard) captureKeyboardEditor(tab)
                        publish(); return
                    }
                    keyboardShowSerial++; keyboardSession.leave(tab.id, SystemClock.uptimeMillis()); tab.keyboardVisible = false
                    tab.editing = false; tab.editor = null; publish()
                } else if (customKeyboard && (tab.keyboardManual || keyboardSession.renews(tab.id, SystemClock.uptimeMillis())))
                    captureKeyboardEditor(tab)
            }
            override fun showSoftInput(session: GeckoSession) {
                if (!owns(session)) return
                keyboardShowSerial++
                if (customKeyboard) {
                    if (keyboardSession.target?.tab != tab.id || tab.editor == null) captureKeyboardEditor(tab)
                } else {
                    system.showSoftInput(session); tab.keyboardVisible = true; publish()
                }
            }
            override fun hideSoftInput(session: GeckoSession) {
                if (!owns(session)) return
                // A manual page keyboard remains available for shortcuts after a field blurs.
                if (tab.keyboardManual) {
                    if (customKeyboard) captureKeyboardEditor(tab)
                    publish(); return
                }
                if (!customKeyboard) system.hideSoftInput(session)
                keyboardShowSerial++; keyboardSession.leave(tab.id, SystemClock.uptimeMillis()); tab.keyboardVisible = false
                tab.editing = false; tab.editor = null; publish()
            }
            override fun updateSelection(session: GeckoSession, start: Int, end: Int, composingStart: Int, composingEnd: Int) {
                if (!customKeyboard && owns(session)) system.updateSelection(session, start, end, composingStart, composingEnd)
            }
            override fun updateExtractedText(session: GeckoSession, request: android.view.inputmethod.ExtractedTextRequest,
                                             text: android.view.inputmethod.ExtractedText) {
                if (!customKeyboard && owns(session)) system.updateExtractedText(session, request, text)
            }
            override fun updateCursorAnchorInfo(session: GeckoSession, info: android.view.inputmethod.CursorAnchorInfo) {
                if (!customKeyboard && owns(session)) system.updateCursorAnchorInfo(session, info)
            }
        })
    }

    private fun captureKeyboardEditor(tab: Tab) {
        if (!customKeyboard || !active || current() !== tab || input?.tab !== tab) return
        keyboardSession.close()
        val info = EditorInfo()
        val connection = tab.session.textInput.onCreateInputConnection(info)
        tab.editor = connection
        tab.editorType = info.inputType
        tab.editorAction = info.imeOptions and EditorInfo.IME_MASK_ACTION
        tab.editing = connection != null && info.inputType != 0
        if (!tab.editing) tab.editor = null
        tab.keyboardVisible = tab.editing || tab.keyboardManual
        if (tab.keyboardVisible) {
            if (tab.editing) tab.protectedInput = true
            keyboardSession.open(tab.window, tab.id, tab.navigation)
        }
        publish()
    }

    private fun editKeyboard(target: WebBrowserKeyboardSession.Target, command: String, value: String) {
        val tab = current() ?: return
        if (!active || tab.id != target.tab || tab.window != target.window || tab.navigation != target.navigation) return
        if (command == "close") { closeCustomKeyboard(); return }
        if (value.length > 2048 || '\u0000' in value) return
        val editor = tab.editor
        if (editor == null || !tab.editing) {
            ui.post {
                if (customKeyboard && tab.keyboardManual && keyboardSession.accepts(target) && current() === tab &&
                    active && tab.navigation == target.navigation && input?.tab === tab && tab.editor == null) {
                    pageKeyboardInput(tab, command, value)
                }
            }
            return
        }
        val action = tab.editorAction
        (editor.handler ?: ui).post {
            if (!customKeyboard || !keyboardSession.accepts(target) || input?.tab !== tab || tab.editor !== editor ||
                current() !== tab || tab.navigation != target.navigation || tab.window != target.window) return@post
            fun key(code: Int) {
                editor.sendKeyEvent(KeyEvent(KeyEvent.ACTION_DOWN, code))
                editor.sendKeyEvent(KeyEvent(KeyEvent.ACTION_UP, code))
            }
            when (command) {
                "text" -> editor.commitText(value, 1)
                "backspace" -> if (!editor.getSelectedText(0).isNullOrEmpty()) editor.commitText("", 1)
                    else editor.deleteSurroundingTextInCodePoints(1, 0)
                "left" -> key(KeyEvent.KEYCODE_DPAD_LEFT)
                "right" -> key(KeyEvent.KEYCODE_DPAD_RIGHT)
                "enter" -> if (action in setOf(EditorInfo.IME_ACTION_NONE, EditorInfo.IME_ACTION_UNSPECIFIED) ||
                    !editor.performEditorAction(action)) key(KeyEvent.KEYCODE_ENTER)
            }
        }
    }

    /** Forward physical-style keys to Gecko even when no DOM text editor is focused. */
    private fun pageKeyboardInput(tab: Tab, command: String, value: String = ""): Boolean {
        if (!active || current() !== tab || input?.tab !== tab) return false
        fun event(key: KeyEvent): Boolean = when (key.action) {
            KeyEvent.ACTION_UP -> tab.session.textInput.onKeyUp(key.keyCode, key)
            KeyEvent.ACTION_MULTIPLE -> tab.session.textInput.onKeyMultiple(key.keyCode, key.repeatCount, key)
            else -> tab.session.textInput.onKeyDown(key.keyCode, key)
        }
        val request = WebBrowserPageKeyboard.input(command, value) ?: return false
        if (request is WebBrowserPageKeyboard.Input.Text) {
            val keys = KeyCharacterMap.load(KeyCharacterMap.VIRTUAL_KEYBOARD).getEvents(request.value.toCharArray())
            if (keys != null) keys.forEach { event(it) }
            else event(KeyEvent(SystemClock.uptimeMillis(), request.value, KeyCharacterMap.VIRTUAL_KEYBOARD, 0))
            return true
        }
        val code = when ((request as WebBrowserPageKeyboard.Input.Press).key) {
            WebBrowserPageKeyboard.Key.BACKSPACE -> KeyEvent.KEYCODE_DEL
            WebBrowserPageKeyboard.Key.DELETE -> KeyEvent.KEYCODE_FORWARD_DEL
            WebBrowserPageKeyboard.Key.ENTER -> KeyEvent.KEYCODE_ENTER
            WebBrowserPageKeyboard.Key.LEFT -> KeyEvent.KEYCODE_DPAD_LEFT
            WebBrowserPageKeyboard.Key.RIGHT -> KeyEvent.KEYCODE_DPAD_RIGHT
        }
        event(KeyEvent(KeyEvent.ACTION_DOWN, code)); event(KeyEvent(KeyEvent.ACTION_UP, code))
        return true
    }

    /** An IME connection for page shortcuts, not a hidden URL editor. Composition stays local
     * until committed; the committed characters become Gecko key events on the UI thread. */
    private inner class PageKeyboardConnection(view: View, private val owner: Tab, private val navigation: Long,
                                               private val serial: Long) : BaseInputConnection(view, true) {
        override fun getHandler(): Handler = ui
        private fun send(command: String, text: String = ""): Boolean {
            if (text.length > 2048 || '\u0000' in text) return false
            ui.post {
                if (active && current() === owner && owner.navigation == navigation && owner.keyboardManual &&
                    serial == keyboardEditorSerial && input?.tab === owner) pageKeyboardInput(owner, command, text)
            }
            return true
        }
        override fun setComposingText(text: CharSequence?, newCursorPosition: Int): Boolean =
            text != null && text.length <= 2048 && super.setComposingText(text, newCursorPosition)
        override fun commitText(text: CharSequence?, newCursorPosition: Int): Boolean {
            val sent = send("text", text?.toString().orEmpty())
            editable?.clear(); return sent
        }
        override fun deleteSurroundingText(beforeLength: Int, afterLength: Int): Boolean {
            if (!editable.isNullOrEmpty()) return super.deleteSurroundingText(beforeLength, afterLength)
            repeat(beforeLength.coerceIn(0,32)) { send("backspace") }
            repeat(afterLength.coerceIn(0,32)) { send("delete") }
            return true
        }
        override fun deleteSurroundingTextInCodePoints(beforeLength: Int, afterLength: Int): Boolean =
            deleteSurroundingText(beforeLength, afterLength)
        override fun performEditorAction(actionCode: Int): Boolean = send("enter")
        override fun sendKeyEvent(event: KeyEvent): Boolean {
            val key = KeyEvent(event)
            ui.post {
                if (active && current() === owner && owner.navigation == navigation && owner.keyboardManual &&
                    serial == keyboardEditorSerial && input?.tab === owner) {
                    when (key.action) {
                        KeyEvent.ACTION_UP -> owner.session.textInput.onKeyUp(key.keyCode, key)
                        KeyEvent.ACTION_MULTIPLE -> owner.session.textInput.onKeyMultiple(key.keyCode, key.repeatCount, key)
                        else -> owner.session.textInput.onKeyDown(key.keyCode, key)
                    }
                }
            }
            return true
        }
    }

    private inner class BrowserInput(owner: Activity) : View(owner) {
        var tab: Tab? = null
        private var imeInsetsVisible = false
        init { isFocusable = true; isFocusableInTouchMode = true; importantForAutofill = IMPORTANT_FOR_AUTOFILL_NO_EXCLUDE_DESCENDANTS }
        override fun onApplyWindowInsets(insets: android.view.WindowInsets): android.view.WindowInsets {
            if (!customKeyboard && android.os.Build.VERSION.SDK_INT >= 30) {
                val visible = insets.isVisible(android.view.WindowInsets.Type.ime())
                // Some XR runtimes use an independent floating IME without insets.
                // Only a previously reported IME may use its disappearance as dismissal.
                if (visible || imeInsetsVisible) {
                    imeInsetsVisible = visible
                    if (!visible) tab?.keyboardManual = false
                    tab?.keyboardVisible = visible; publish()
                }
            }
            return super.onApplyWindowInsets(insets)
        }
        override fun onCheckIsTextEditor(): Boolean = !customKeyboard
        // All supported Android versions use View's nullable handler (GeckoView's
        // Android 24+ path), including late IME callbacks after detachment.
        override fun onCreateInputConnection(info: EditorInfo): InputConnection? {
            if (customKeyboard) return null // Only our Gecko delegate creates the private connection.
            val owner = tab ?: return null
            val navigation = owner.navigation
            val connection = owner.session.textInput.onCreateInputConnection(info)
            val editing = connection != null && info.inputType != 0
            val pageKeys = !editing && owner.keyboardManual
            if (pageKeys) {
                info.inputType = android.text.InputType.TYPE_CLASS_TEXT or android.text.InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS
                info.imeOptions = EditorInfo.IME_ACTION_NONE or EditorInfo.IME_FLAG_NO_EXTRACT_UI
            }
            ui.post {
                if (tab === owner && owner.navigation == navigation && active && current() === owner) {
                    owner.editor = if (editing) connection else null
                    owner.editorAction = info.imeOptions and EditorInfo.IME_MASK_ACTION
                    owner.editing = editing
                    if (owner.editing) owner.protectedInput = true
                    publish()
                }
            }
            return ImeActivity.wrap(if (pageKeys) PageKeyboardConnection(this, owner, navigation, keyboardEditorSerial) else connection)
        }
        override fun onKeyPreIme(code: Int, event: KeyEvent): Boolean {
            if (code == KeyEvent.KEYCODE_BACK && event.action == KeyEvent.ACTION_UP) {
                keyboardShowSerial++; tab?.keyboardVisible = false; tab?.keyboardManual = false; publish()
            }
            return tab?.session?.textInput?.onKeyPreIme(code, event) ?: false
        }
        override fun onKeyDown(code: Int, event: KeyEvent): Boolean = tab?.session?.textInput?.onKeyDown(code, event) ?: false
        override fun onKeyUp(code: Int, event: KeyEvent): Boolean = tab?.session?.textInput?.onKeyUp(code, event) ?: false
    }

    /** Debug caller only; exercises the very same host connection used by Android IME. */
    fun probeSystemInput(done: (JSONObject) -> Unit) {
        check(Looper.myLooper() == Looper.getMainLooper())
        val view = input
        val owner = view?.tab
        val editor = owner?.editor
        if (view == null || owner == null || editor == null || !owner.editing) {
            done(JSONObject().put("connected", false)); return
        }
        val manager = view.context.getSystemService(android.content.Context.INPUT_METHOD_SERVICE) as android.view.inputmethod.InputMethodManager
        val result = JSONObject().put("served", manager.isActive(view)).put("connected", true)
        val navigation = owner.navigation
        // Gecko silently ignores edits on the wrong thread. Use the handler Android
        // uses for this connection, and never recreate the system's active editor.
        (editor.handler ?: view.handler).post {
            try {
                check(view.tab === owner && owner.navigation == navigation)
                editor.beginBatchEdit()
                try {
                    result.put("composing", editor.setComposingText("浏览", 1))
                    result.put("committed", editor.commitText("浏览器测试🙂", 1))
                } finally { editor.endBatchEdit() }
            } catch (_: Exception) { result.put("committed", false) }
            ui.post { done(result) }
        }
    }

    fun input(command: String, text: String) = dispatch {
        if (command == "custom") {
            if (!customKeyboard || text.length > 8192) return@dispatch
            val request = runCatching { JSONObject(text) }.getOrNull() ?: return@dispatch
            val target = WebBrowserKeyboardSession.Target(request.optInt("window"), request.optInt("tab"), request.optLong("navigation"), request.optLong("epoch"))
            if (!keyboardSession.accepts(target)) return@dispatch
            editKeyboard(target, request.optString("command"), request.optString("text"))
            return@dispatch
        }
        val tab = current() ?: return@dispatch
        if (!active) return@dispatch
        if (command in setOf("show", "close") && text.isNotEmpty()) {
            val target = runCatching { JSONObject(text) }.getOrNull() ?: return@dispatch
            if (target.optInt("window") != tab.window || target.optInt("tab") != tab.id || target.optLong("navigation", -1) != tab.navigation) return@dispatch
        }
        if (command == "show") {
            tab.keyboardManual = true
            tab.session.setFocused(true); attachInput(tab)
            if (customKeyboard) captureKeyboardEditor(tab)
            else input?.let { view ->
                val serial = ++keyboardShowSerial
                val navigation = tab.navigation
                val manager = view.context.getSystemService(android.content.Context.INPUT_METHOD_SERVICE) as android.view.inputmethod.InputMethodManager
                view.post {
                    if (serial != keyboardShowSerial || current() !== tab || !active || tab.navigation != navigation || input?.tab !== tab) return@post
                    manager.restartInput(view)
                    manager.showSoftInput(view, 0,
                    object : android.os.ResultReceiver(ui) {
                        override fun onReceiveResult(code: Int, data: android.os.Bundle?) {
                            if (serial != keyboardShowSerial || current() !== tab || !active || tab.navigation != navigation || input?.tab !== tab) return
                            tab.keyboardVisible = code == android.view.inputmethod.InputMethodManager.RESULT_SHOWN ||
                                code == android.view.inputmethod.InputMethodManager.RESULT_UNCHANGED_SHOWN
                            publish()
                        }
                    })
                }
            }
            return@dispatch
        }
        if (command == "close") {
            if (customKeyboard) closeCustomKeyboard()
            else { tab.session.setFocused(false); hideInput(); publish() }
            return@dispatch
        }
        if (!tab.editing) {
            if (tab.keyboardManual) pageKeyboardInput(tab, command, text)
            return@dispatch
        }
        val editor = tab.editor ?: return@dispatch
        val value = if (command == "paste") {
            val clipboard = activity()?.getSystemService(android.content.Context.CLIPBOARD_SERVICE) as? android.content.ClipboardManager
            clipboard?.primaryClip?.takeIf { it.itemCount > 0 }?.getItemAt(0)?.text?.toString()?.take(2048).orEmpty()
        } else text
        val navigation = tab.navigation
        val action = tab.editorAction
        (editor.handler ?: ui).post {
            if (input?.tab !== tab || tab.navigation != navigation || tab.editor !== editor) return@post
            when (command) {
                "text", "paste" -> if (value.length <= 2048 && '\u0000' !in value) editor.commitText(value, 1)
                "backspace" -> editor.deleteSurroundingTextInCodePoints(1, 0)
                "enter" -> {
                    if (action in setOf(EditorInfo.IME_ACTION_NONE, EditorInfo.IME_ACTION_UNSPECIFIED) || !editor.performEditorAction(action)) {
                        editor.sendKeyEvent(KeyEvent(KeyEvent.ACTION_DOWN, KeyEvent.KEYCODE_ENTER))
                        editor.sendKeyEvent(KeyEvent(KeyEvent.ACTION_UP, KeyEvent.KEYCODE_ENTER))
                    }
                }
            }
        }
    }

    private fun attachInput(tab: Tab) {
        val owner = activity() ?: return
        val view = input ?: BrowserInput(owner).also {
            (owner.window.decorView as ViewGroup).addView(it, ViewGroup.LayoutParams(1, 1)); input = it
        }
        if (view.tab !== tab) {
            view.tab?.session?.textInput?.setView(null)
            view.tab = tab
            tab.session.textInput.setView(view)
        }
        // This attached host exposes Gecko's editor directly to the system keyboard.
        // Field values and passwords never travel through the Godot UI snapshot.
        view.requestFocus()
    }

    /**
     * Puts the in-app keyboard away and leaves the page its focus, as a system keyboard does. Taking the
     * focus folded the page's suggestion list, and the next tap gave it back, which brought the keyboard
     * up again under that tap. A touch of the other hand's goes on.
     */
    private fun closeCustomKeyboard() {
        val touch = downTime
        hideInput(); downTime = touch; publish()
    }

    private fun hideInput() {
        keyboardShowSerial++
        keyboardEditorSerial++
        keyboardSession.close()
        tabs.forEach { tab ->
            tab.editor?.let { editor -> (editor.handler ?: ui).post { editor.finishComposingText() } }
            tab.editing = false; tab.editor = null; tab.keyboardVisible = false; tab.keyboardManual = false
        }
        input?.let { view ->
            val imm = view.context.getSystemService(android.content.Context.INPUT_METHOD_SERVICE) as android.view.inputmethod.InputMethodManager
            imm.hideSoftInputFromWindow(view.windowToken, 0)
            view.clearFocus()
        }
        downTime = 0
    }

    private fun tabState(tab: Tab?): JSONObject {
        val videos = JSONArray()
        tab?.media?.values?.flatMap { list -> (0 until list.length()).map { list.getJSONObject(it) } }
            ?.sortedByDescending { it.optBoolean("weibo_selected") }?.take(16)?.forEach(videos::put)
        return JSONObject().put("private", tab?.incognito == true).put("direct_selection", WebBrowserDirectFile.selection((0 until videos.length()).map { videos.getJSONObject(it) }))
            .put("legacy_capture_available", tab != null && WebBrowserMediaPolicy.legacyCaptureAvailable(tab.url,
                WebBrowserMediaPolicy.extractionCandidate(extractionSources(tab))))
            .put("tab_id", tab?.id ?: 0).put("navigation", tab?.navigation ?: 0)
            .put("network_capture_available", tab != null && WebBrowserNetworkPolicy.available(tab.url))
            .put("network_capture_enabled", tab != null && networkEnabled(tab))
            .put("bilibili_beta_available", tab != null && bilibiliEligible(tab))
            .put("douyin_beta_available", tab != null && douyinEnabled(tab))
            .put("weibo_beta_available", tab != null && WebBrowserWeibo.document(tab.url))
            .put("tencent_beta_available",tab != null && WebBrowserTencent.enabled(tab.url))
            .put("cctv_beta_available", tab != null && WebBrowserCctv.toolbarAvailable(tab.url,
                (0 until videos.length()).any { videos.getJSONObject(it).optBoolean("cctv_ready") }))
            .put("migu_beta_available",tab != null && WebBrowserMigu.page(tab.url)!=null)
            .put("mango_beta_available",tab != null && WebBrowserMango.enabled(tab.url))
            .put("youku_beta_available",tab != null && WebBrowserYouku.enabled(tab.url))
            .put("niconico_beta_available",tab != null && WebBrowserNiconico.enabled(tab.url))
            .put("twitch_beta_available",tab != null && WebBrowserTwitch.enabled(tab.url))
            .put("tiktok_beta_available",tab != null && WebBrowserTikTok.enabled(tab.url))
            .put("instagram_beta_available",tab != null && WebBrowserInstagram.enabled(tab.url))
            .put("ted_beta_available",tab != null && WebBrowserTed.enabled(tab.url))
            .put("redbull_beta_available",tab != null && WebBrowserRedBull.enabled(tab.url))
            .put("streamable_beta_available",tab != null && WebBrowserStreamable.enabled(tab.url))
            .put("reddit_beta_available",tab != null && WebBrowserReddit.enabled(tab.url))
            .put("naver_beta_available",tab != null && WebBrowserNaver.enabled(tab.url))
            .put("archive_beta_available",tab != null && WebBrowserArchive.enabled(tab.url))
            .put("odysee_beta_available",tab != null && WebBrowserOdysee.enabled(tab.url))
            .put("dailymotion_beta_available",tab != null && WebBrowserDailymotion.enabled(tab.url))
            .put("iqiyi_beta_available",tab != null && WebBrowserIqiyi.enabled(tab.url))
            .put("weibo_request", tab?.weiboRequest ?: 0).put("weibo_selection", tab?.weiboSelection.orEmpty())
            .put("beta_request", tab?.betaRequest ?: 0).put("beta_selection", tab?.betaSelection.orEmpty())
            .put("fullscreen_request", tab?.fullscreen?.request ?: 0).put("fullscreen_video", tab?.fullscreen?.active == true)
            .put("captured_fullscreen_request", tab?.capturedFullscreenRequest ?: 0)
            .put("video_locate", tab?.videoLocate?.takeIf { it.optLong("navigation") == tab.navigation } ?: JSONObject())
            .put("url", tab?.url ?: "about:blank").put("title", tab?.title.orEmpty())
            .put("extension_page", tab?.let { extensions.page(it.url) }.orEmpty())
            .put("handoff_url", handoffPage(tab?.url ?: "about:blank"))
            .put("bookmark_url", tab?.url?.let(WebBrowserAddress::recordable).orEmpty())
            .put("progress", tab?.progress ?: 0).put("back", tab?.back == true || tab?.fullScreen == true).put("forward", tab?.forward == true)
            .put("loading", tab?.loading == true)
            .put("start_page", tab != null && tab.startPage && !tab.loading && tab.url == "about:blank" && tab.error.isEmpty())
            .put("pause_token", tab?.pauseToken ?: 0)
            .put("pause_confirmed", tab != null && pauseConfirmed(tab))
            .put("retained_for_playback", tab != null && playbackHold.protects(tab.id, tab.navigation))
            .put("playing", tab != null && (tab.playing || tab.media.values.any { list -> (0 until list.length()).any { i -> list.getJSONObject(i).optBoolean("playing") } }))
            .put("error", tab?.error.orEmpty())
            .put("error_reason", tab?.takeIf { it.error == "page_load_failed" }?.errorReason.orEmpty())
            .put("http_status", tab?.takeIf { it.httpStatusUrl == it.url.substringBefore('#') }?.httpStatus ?: 0)
            .put("element", tab?.element?.takeIf { it.navigation == tab.navigation }?.json() ?: JSONObject())
            .put("prompt", tab?.prompt?.let { JSONObject(it.json.toString()).put("id", it.id) } ?: JSONObject())
            .put("login_offer", tab?.loginOffer?.json() ?: JSONObject())
            .put("editing", tab?.editing == true).put("videos", videos).put("fullscreen", tab?.fullScreen == true)
            .put("keyboard_visible", active && tab != null && current() === tab && tab.keyboardVisible)
            .put("custom_keyboard", customKeyboard && tab != null && keyboardSession.target?.tab == tab.id && tab.keyboardVisible)
            .put("keyboard_epoch", if (customKeyboard && tab != null && keyboardSession.target?.tab == tab.id) keyboardSession.target?.epoch ?: 0 else 0)
            .put("keyboard_latin", tab?.editorType?.takeIf { it != 0 }?.let { type ->
                val variation = type and android.text.InputType.TYPE_MASK_VARIATION
                (type and android.text.InputType.TYPE_MASK_CLASS) != android.text.InputType.TYPE_CLASS_TEXT ||
                    variation in setOf(android.text.InputType.TYPE_TEXT_VARIATION_URI, android.text.InputType.TYPE_TEXT_VARIATION_EMAIL_ADDRESS,
                        android.text.InputType.TYPE_TEXT_VARIATION_WEB_EMAIL_ADDRESS, android.text.InputType.TYPE_TEXT_VARIATION_PASSWORD,
                        android.text.InputType.TYPE_TEXT_VARIATION_WEB_PASSWORD, android.text.InputType.TYPE_TEXT_VARIATION_VISIBLE_PASSWORD)
            } ?: false)
            .also { result -> if (mediaDiagnosticsEnabled() && tab != null) {
                val ports = tab.ports.filterValues { it == tab.navigation }.keys
                result.put("pause_ports", ports.size)
                    .put("pause_report_ports", ports.count { tab.pauseReports[it]?.first == tab.pauseToken })
                    .put("pause_media_ports", ports.count { (tab.media[it]?.length() ?: 0) > 0 })
                    .put("pause_missing_media_ports", ports.count { (tab.media[it]?.length() ?: 0) > 0 && tab.pauseReports[it]?.first != tab.pauseToken })
                    .put("media_report_age_ms", if (tab.lastMediaReport > 0) (SystemClock.uptimeMillis() - tab.lastMediaReport).coerceIn(0, 3_600_000) else -1)
            } }
    }
    private fun syncBilibiliDecoder() {
        if (android.os.Build.MODEL != "Quest 3") return
        val tab = current()
        // Gecko may finish configuring the original decoder after Beta pauses
        // the page. The same instance must still be able to seek on return.
        // Exclude other open windows even while the browser is hidden.
        BilibiliAdaptiveSize.eligiblePage = !closed.get() && !changingLayout && tab != null && tab.awake &&
            BilibiliAdaptiveSize.videoPage(tab.url) && (displayed(tab) || playbackHold.owns(holdOwner(tab))) &&
            tabs.none { it !== tab && it.awake && window(it.window).tab == it.id } &&
            tab.ports.any { (port, navigation) -> navigation == tab.navigation &&
                port.sender.isTopLevel && port.sender.url.orEmpty().startsWith("https://www.bilibili.com/") } &&
            tab.media.none { (port, items) -> !port.sender.isTopLevel && items.length() > 0 }
    }

    private fun publish() {
        syncBilibiliDecoder()
        if (changingLayout) return
        if (active) current()?.let { shown ->
            // A popup asks about the page under it, not about itself.
            val page = if (shown.extensionPopup) tabs.firstOrNull { it.id == shown.opener } else shown
            extensions.activate(page?.takeIf { it.awake }?.session)
        } else extensions.refuseAll()
        val slots = JSONArray()
        windows.forEach { slot ->
            slots.put(tabState(tabs.firstOrNull { it.id == slot.tab }).put("id", slot.id)
                .put("attached", slot.display != null).put("generation", slot.generation)
                .put("detached_through", slot.detachedThrough).put("needs_surface", slot.needsSurface))
        }
        val entries = JSONArray()
        tabs.forEach { tab ->
            val openerLinked = linked(tab)
            entries.put(JSONObject().put("id", tab.id).put("window", tab.window).put("private", tab.incognito)
                .put("title", tab.title).put("url", tab.url).put("sleeping", !tab.awake)
                .put("protected", tab.protectedInput || openerLinked)
                .put("opener_linked", openerLinked).put("protected_input", tab.protectedInput))
        }
        val slot = window()
        state = tabState(current()).put("engine", "GeckoView").put("active", active)
            .put("attached", slot.display != null).put("generation", slot.generation)
            .put("detached_through", slot.detachedThrough).put("needs_surface", slot.needsSurface)
            .put("playing", tabs.any { it.playing || it.media.values.any { list -> (0 until list.length()).any { i -> list.getJSONObject(i).optBoolean("playing") } } })
            .put("focused_window", focusedWindow).put("windows", slots).put("tab_list", entries)
            .put("operation_error", operationError).put("live_tabs", tabs.count { it.awake })
            .put("private_windows", true).put("max_windows", windowLimit).put("max_live_tabs", windowLimit).put("layout_revision", layoutRevision)
            .put("extension", extensionState).put("tabs", tabs.size).put("downloads", downloads.snapshot())
            .put("logins", logins?.snapshot() ?: JSONArray()).put("login_offer", logins?.offer ?: true).put("page_notice", pageNotice)
            .put("extensions", extensions.json()).put("site_data", siteData ?: JSONObject()).toString()
    }

    /** Only for process exit/restart: Gecko cannot be started again in this process.
     * Session inactivity/flushSessionState does not commit localStorage to disk. Let
     * Gecko finish its profile shutdown before Godot terminates the Android process.
     * No website credentials are exported, and the Android UI thread never waits.
     */
    fun shutdownForAppExit(done: () -> Unit) {
        if (!exiting.compareAndSet(false, true)) return
        ui.post {
            val engine = runtime
            if (engine == null) { close(); done(); return@post }
            val completed = AtomicBoolean(false)
            val finish = Runnable { if (completed.compareAndSet(false, true)) done() }
            val timeout = Runnable {
                if (!completed.get()) {
                    android.util.Log.w("Thru3DBrowserPersistence", "shutdown_timeout")
                    finish.run()
                }
            }
            engine.delegate = object : GeckoRuntime.Delegate {
                override fun onShutdown() {
                    ui.removeCallbacks(timeout)
                    android.util.Log.i("Thru3DBrowserPersistence", "shutdown_complete")
                    finish.run()
                }
            }
            // Bound a broken engine's shutdown, without treating the timeout as a save.
            ui.postDelayed(timeout, 15_000)
            try {
                // Official release Gecko otherwise calls _exit during native shutdown,
                // before onShutdown can hand control back to Godot (breaking restart).
                // Change only this process's default branch, not the saved user profile.
                GeckoPreferenceController.setGeckoPref("toolkit.shutdown.fastShutdownStage", 0,
                    GeckoPreferenceController.PREF_BRANCH_DEFAULT).accept({
                        try { close(); engine.shutdown() }
                        catch (_: Exception) {
                            ui.removeCallbacks(timeout)
                            android.util.Log.w("Thru3DBrowserPersistence", "shutdown_failed")
                            finish.run()
                        }
                    }, { _ ->
                        ui.removeCallbacks(timeout)
                        android.util.Log.w("Thru3DBrowserPersistence", "shutdown_failed")
                        finish.run()
                    })
            } catch (_: Exception) {
                ui.removeCallbacks(timeout)
                android.util.Log.w("Thru3DBrowserPersistence", "shutdown_failed")
                finish.run()
            }
        }
    }

    override fun close() {
        if (!closed.compareAndSet(false, true)) return
        BilibiliAdaptiveSize.eligiblePage = false
        bookmarkShare.close()
        downloads.close()
        WebBrowserSurfaceBridge.remove(this)
        val cleanup = Runnable {
            extensions.close(); cookies.close()
            tabs.forEach(::suspendTab); windows.forEach(::releaseDisplay); hideInput()
            input?.let { (it.parent as? ViewGroup)?.removeView(it) }; input = null
            tabs.forEach { it.session.textInput.setView(null); if (it.awake) it.session.close() }; tabs.clear()
            privateKeeper?.close(); privateKeeper = null
            windows.forEach { it.surface = null; it.tab = 0 }; active = false; publish()
        }
        if (Looper.myLooper() == Looper.getMainLooper()) cleanup.run() else ui.post(cleanup)
    }
}
