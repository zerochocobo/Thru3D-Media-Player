package org.vrpassthroughplayer.plugin

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.opengl.GLES30
import android.opengl.EGL14
import android.content.Intent
import android.content.IntentFilter
import android.os.BatteryManager
import android.os.Handler
import android.os.Looper
import android.media.AudioManager
import android.text.format.DateFormat
import androidx.media3.common.util.UnstableApi
import android.util.Log
import org.godotengine.godot.Godot
import org.godotengine.godot.GodotHost
import org.godotengine.godot.plugin.GodotPlugin
import org.godotengine.godot.plugin.SignalInfo
import org.godotengine.godot.plugin.UsedByGodot
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.util.concurrent.ArrayBlockingQueue
import java.util.concurrent.ThreadPoolExecutor
import java.util.concurrent.TimeUnit
import java.util.concurrent.RejectedExecutionException
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger
import javax.microedition.khronos.egl.EGLConfig
import javax.microedition.khronos.opengles.GL10

@UnstableApi
class QuestPlayerPlugin(godot: Godot) : GodotPlugin(godot) {
    private val closed = AtomicBoolean(false)
    private val capabilityRefresh = CapabilityRefresh(failed = { kind ->
        Log.e("VRPassthroughPlayer", "Could not refresh capability reports ($kind)")
    })
    init { activity?.let { NetworkProxy.initialize(it) } }
    private val proxyTest = NetworkProxyTestConnection()
    private val systemVolume = SystemMediaVolume(is_space_pro()) { activity?.applicationContext }
    private val keyboardDraft = SystemKeyboardDraft { activity }
    private val pcConnection = PcConnection { activity?.applicationContext }
    @UsedByGodot fun ps5_saved_account(): String =
        if (closed.get()) "" else activity?.applicationContext?.let { Ps5Hosts.rememberedAccount(it) }.orEmpty()

    @UsedByGodot fun pc_command(operation: String, args: String): Int = pcConnection.command(operation, args)
    @UsedByGodot fun pc_status(): String = pcConnection.poll()
    @UsedByGodot fun ps5_xr(epoch: Int, buttons: Int, lx: Int, ly: Int, rx: Int, ry: Int) {
        pcConnection.xrController(epoch, buttons, lx, ly, rx, ry)
    }

    @UsedByGodot fun ps5_triggers(epoch: Int, left: Int, right: Int): ByteArray =
        pcConnection.triggerEffects(epoch, left, right)
    @UsedByGodot fun ps5_rumble(epoch: Int): Int = pcConnection.rumble(epoch)
    @UsedByGodot fun ps5_motion(epoch: Int, numbers: FloatArray): Int = pcConnection.motion(epoch, numbers)
    @UsedByGodot fun pc_input(epoch: Int, type: Int, x: Int, y: Int, text: String) {
        pcConnection.input(epoch, type, x, y, text)
    }
    /** PICO only: takes the external mouse for this window; see [MouseCapture]. */
    @UsedByGodot fun capture_mouse(enabled: Boolean) { activity?.let { ExternalInputProbe.captureMouse(it, enabled) } }
    private val toolboxCamera = ToolboxCamera { activity }
    private val toolSphere = ToolboxPixels.Sphere()
    @androidx.annotation.Keep
    private external fun photoScan(action: Int, header: ByteArray, pixels: ByteArray, assets: android.content.res.AssetManager): ByteArray?
    @androidx.annotation.Keep
    private external fun photoScanControl(action: Int): Int

    private val photoTrainer by lazy {
        runCatching {
            System.loadLibrary("quest_photo_scan")
            photoScanControl(2) == 1
        }.getOrDefault(false)
    }
    @UsedByGodot fun toolbox_photo_scan_enabled(): Boolean = photoTrainer
    @UsedByGodot fun toolbox_photo_scan_control(action: Int): Int =
        if (photoTrainer && action in -1..1) photoScanControl(action) else 0
    @UsedByGodot fun toolbox_photo_scan(action: Int, header: ByteArray, pixels: ByteArray): ByteArray {
        if (!toolbox_photo_scan_enabled() || (action != 0 && (closed.get() || Looper.getMainLooper().isCurrentThread))) return ByteArray(0)
        val assets = activity?.assets ?: return ByteArray(0)
        return runCatching { photoScan(action, header, pixels, assets) }.getOrNull() ?: ByteArray(0)
    }
    @UsedByGodot fun toolbox_resample(rgb: ByteArray, config: String): ByteArray = ToolboxPixels.resample(rgb, config)
    @UsedByGodot fun toolbox_sphere(rgb: ByteArray, config: String): ByteArray = toolSphere.process(rgb, config)
    // Called synchronously by the Godot scan worker after capture, never on the camera executor.
    @UsedByGodot fun toolbox_scan_refine(core: ByteArray, views: ByteArray): ByteArray {
        if (closed.get() || Looper.getMainLooper().isCurrentThread || !VideoLayerNative.available()) return ByteArray(0)
        return runCatching { scanRefine(core, views) }.getOrNull() ?: ByteArray(0)
    }
    @androidx.annotation.Keep
    private external fun scanRefine(core: ByteArray, views: ByteArray): ByteArray?
    @androidx.annotation.Keep
    private external fun scanControl(action: Int): Int
    @UsedByGodot fun toolbox_scan_control(action: Int): Int =
        if (!VideoLayerNative.available()) 0 else runCatching { scanControl(action) }.getOrDefault(0)
    @UsedByGodot fun toolbox_camera_status(): String = toolboxCamera.status()
    @UsedByGodot fun toolbox_camera_start(stereo: Boolean) = toolboxCamera.start(stereo)
    @UsedByGodot fun toolbox_camera_start_photo() = toolboxCamera.start(true, ToolboxCamera.Mode.PHOTO)
    @UsedByGodot fun toolbox_camera_start_panorama(stereo: Boolean) = toolboxCamera.start(stereo, ToolboxCamera.Mode.PANORAMA)
    @UsedByGodot fun toolbox_camera_start_video(json: String) = toolboxCamera.startVideo(json)
    @UsedByGodot fun toolbox_video_record(json: String): Boolean = toolboxCamera.record(json)
    @UsedByGodot fun toolbox_video_finish(): Boolean = toolboxCamera.finishRecording()
    @UsedByGodot fun toolbox_video_files(): String = toolboxCamera.videoFiles()
    @UsedByGodot fun toolbox_photo_shoot(json: String): Boolean = toolboxCamera.shoot(json)
    @UsedByGodot fun toolbox_photo_edit(index: Int, json: String): Boolean = toolboxCamera.edit(index,json)
    @UsedByGodot fun toolbox_photo_preview(): ByteArray = toolboxCamera.preview()
    @UsedByGodot fun toolbox_photo_files(): String = toolboxCamera.photoFiles()
    @UsedByGodot fun toolbox_camera_take(): ByteArray = toolboxCamera.take()
    @UsedByGodot fun toolbox_camera_stop() = toolboxCamera.stop()
    @UsedByGodot fun toolbox_camera_save(rgb: ByteArray, width: Int, height: Int, panorama: Boolean) =
        toolboxCamera.save(rgb, width, height, panorama)
    @UsedByGodot fun system_media_volume(): String = systemVolume.status()
    @UsedByGodot fun set_system_media_volume(percent: Double, showUi: Boolean): Long = systemVolume.set(percent, showUi)
    @UsedByGodot fun restore_legacy_media_volume(percent: Double): Long = systemVolume.set(percent, false, onlyIfMax = true)
    // Co-watch voices (CoWatchVoice.kt). Every package declares the microphone; co-watch itself is Debug only.
    private val coWatchVoice = CoWatchVoice { activity?.applicationContext }
    @UsedByGodot fun co_watch_voice_start(): String = if (closed.get()) "error" else coWatchVoice.start()
    @UsedByGodot fun co_watch_voice_stop() = coWatchVoice.stop()
    @UsedByGodot fun co_watch_voice_set(muted: Boolean, style: Int, tone: Boolean) {
        coWatchVoice.muted = muted
        coWatchVoice.style = style.coerceIn(0, CoWatchVoice.STYLES - 1)
        coWatchVoice.tone = tone
    }
    @UsedByGodot fun co_watch_voice_take(): ByteArray = coWatchVoice.take()
    @UsedByGodot fun co_watch_voice_put(peer: Long, packet: ByteArray) = coWatchVoice.put(peer, packet)
    @UsedByGodot fun co_watch_voice_pcm(peer: Long): ByteArray = coWatchVoice.pcm(peer)
    @UsedByGodot fun co_watch_voice_drop(peer: Long) = coWatchVoice.drop(peer)
    @UsedByGodot fun co_watch_voice_status(): String = coWatchVoice.status()
    @Volatile private var signalsReady = false
    // Godot delivers every plugin signal through GLSurfaceView's event queue, which keeps running
    // while paused and in the first milliseconds after resume with no current EGL context. A handler
    // that builds a mesh there gets buffer 0 and the next glDrawArrays reads address 0 (11-18, ).
    // Signals from pause until the first draw with a context wait here and go out in order.
    private val heldSignals = ArrayDeque<Pair<String, Array<out Any?>>>()
    private var holdSignals = false
    @Volatile private var drawWithoutContextMarked = true
    @Volatile private var playbackPrivacyConfigured = false
    internal fun externalPlaybackProbeHostReady(): Boolean =
        signalsReady && playbackPrivacyConfigured && !closed.get() && activity?.hasWindowFocus() == true
    @UsedByGodot fun external_playback_poll(): String {
        if (!externalPlaybackProbeHostReady()) return "{}"
        val refused = activity?.let(ExternalPlaybackRefusals::take)
        val request = ExternalPlaybackPending.claim()?.let { pending ->
            runCatching { sources.externalPlayback(pending.first.request, pending.second) }.getOrNull()
        } ?: "{}"
        return if (refused == null) request else JSONObject(request).put("refused", refused).toString()
    }
    /** Settings > General > Files. False when Android did not take it. */
    @UsedByGodot fun external_playback_offer(wanted: Boolean): Boolean =
        activity?.let { ExternalPlaybackActivity.offer(it.applicationContext, wanted) } ?: false
    // The renderer (cast ownership/state) outlives the network receiver: backgrounding (e.g. the
    // headset taken off) stops LAN exposure, and resuming reopens it on the same port.
    private var dlnaRenderer: DlnaRenderer? = null
    private var dlnaReceiver: DlnaReceiver? = null
    private var dlnaLock: android.net.wifi.WifiManager.MulticastLock? = null
    private var dlnaPort = 0
    private val airplayReceiver = AirplayReceiver({ activity?.applicationContext }, { runOnRenderThread(it) })
    @UsedByGodot fun airplay_receiver_poll(): String = airplayReceiver.poll()
    @UsedByGodot fun airplay_receiver_attach(epoch: Long, texture: Int): Boolean = !closed.get() && airplayReceiver.attach(epoch, texture)
    @UsedByGodot fun airplay_receiver_attach_layer(epoch: Long, slot: Int, width: Int, height: Int): Boolean = !closed.get() && slot in 6..7 &&
        WebBrowserLayerNative.surface(slot)?.let { airplayReceiver.attachLayer(epoch, it, slot, width, height) } == true
    @UsedByGodot fun airplay_receiver_open_player(epoch: Long): Boolean = !closed.get() && airplayReceiver.openPlayer(epoch)
    @UsedByGodot fun airplay_receiver_captions(epoch: Long, language: String): Boolean = !closed.get() && airplayReceiver.captions(epoch, language)
    @UsedByGodot fun airplay_receiver_caption_status(epoch: Long): String = airplayReceiver.captionStatus(epoch)
    @UsedByGodot fun airplay_receiver_detach_layer(epoch: Long): Boolean = airplayReceiver.detachLayer(epoch)
    @UsedByGodot fun airplay_receiver_suspend(epoch: Long): Boolean = airplayReceiver.suspend(epoch)
    @UsedByGodot fun airplay_receiver_disconnect(epoch: Long) { airplayReceiver.disconnect(epoch) }
    @UsedByGodot fun airplay_receiver_muted(value: Boolean) { airplayReceiver.muted(value) }
    @UsedByGodot fun airplay_receiver_require_password(value: Boolean) { if (!closed.get()) airplayReceiver.requirePassword(value) }
    @UsedByGodot @Synchronized fun dlna_receiver_enable(enabled: Boolean): Boolean {
        airplayReceiver.enable(enabled && !closed.get())
        stopDlnaNetwork(); dlnaRenderer?.detach(); dlnaRenderer = null; dlnaPort = 0
        if (!enabled || closed.get()) return !enabled
        dlnaRenderer = DlnaRenderer()
        return startDlnaNetwork() || run { dlna_receiver_enable(false); false }
    }
    private fun startDlnaNetwork(): Boolean {
        val renderer = dlnaRenderer ?: return false
        val app = activity?.applicationContext ?: return false
        val preferences = app.getSharedPreferences("dlna_receiver", android.content.Context.MODE_PRIVATE)
        val id = preferences.getString("udn", null) ?: ("uuid:" + java.util.UUID.randomUUID()).also { preferences.edit().putString("udn", it).apply() }
        return runCatching {
            dlnaLock = (app.getSystemService(android.content.Context.WIFI_SERVICE) as? android.net.wifi.WifiManager)?.createMulticastLock("Thru3DReceiver")?.apply { setReferenceCounted(false); acquire() }
            dlnaReceiver = DlnaReceiver(id, renderer = renderer).also { it.start(preferredPort = dlnaPort) }
            true
        }.getOrElse { stopDlnaNetwork(); false }
    }
    private fun stopDlnaNetwork() {
        dlnaReceiver?.let { if (it.port > 0) dlnaPort = it.port; it.close() }; dlnaReceiver = null
        runCatching { if (dlnaLock?.isHeld == true) dlnaLock?.release() }; dlnaLock = null
    }
    @Synchronized private fun dlnaForeground(foreground: Boolean) {
        airplayReceiver.foreground(foreground)
        if (dlnaRenderer == null) return
        if (!foreground) stopDlnaNetwork() else if (dlnaReceiver == null) startDlnaNetwork()
    }
    @UsedByGodot @Synchronized fun dlna_receiver_poll(): String {
        val renderer = dlnaRenderer ?: return "{}"
        return (dlnaReceiver?.status() ?: renderer.poll().put("running", false).put("name", "Thru3D").put("address", "").put("error", "")).toString()
    }
    @UsedByGodot @Synchronized fun dlna_receiver_accept(token: Long): String = dlnaRenderer?.accept(token)?.toString() ?: "{}"
    @UsedByGodot @Synchronized fun dlna_receiver_navigate(token: Long, direction: Int): Int =
        runCatching { dlnaRenderer?.navigate(token, direction) ?: -1 }.getOrDefault(-1)
    @UsedByGodot @Synchronized fun dlna_receiver_reject(token: Long) { dlnaRenderer?.reject(token) }
    @UsedByGodot @Synchronized fun dlna_receiver_finish(token: Long) { dlnaRenderer?.finish(token) }
    @UsedByGodot @Synchronized fun dlna_receiver_detach() { dlnaRenderer?.detach() }
    @UsedByGodot @Synchronized fun dlna_receiver_publish(json: String) { runCatching { dlnaRenderer?.publish(JSONObject(json)) } }
    private val favoritesVault = FavoritesVault()
    private val favoritesTasks = FavoritesVaultTasks(favoritesVault)
    @UsedByGodot fun favorites_vault_begin(operation: String, path: String, password: String, payload: String): Int =
        if (closed.get()) 0 else favoritesTasks.begin(operation, path, password, payload)
    @UsedByGodot fun favorites_vault_result(id: Int): String = favoritesTasks.take(id)
    /** Settings > Diagnostic log. Sent before [set_playback_privacy], which saves a pending crash report. */
    @UsedByGodot fun set_crash_report_save(enabled: Boolean) { CrashRecords.saveToDownload = enabled }
    // Keep the two-argument JNI signature for existing Godot exports. Only the history policy applies.
    @Suppress("UNUSED_PARAMETER")
    @UsedByGodot fun set_playback_privacy(mode: String, legacyProtectedFavorites: Boolean) {
        capabilityRefresh.discard()
        PlaybackPrivacy.mode = mode.takeIf { it in setOf("all", "local", "none") } ?: "none"
        if (!PlaybackPrivacy.networkHistory) komgaProgress.clear()
        if (!PlaybackPrivacy.diagnostics) activity?.let(CloudRequestTrail::clear)
        if (!PlaybackPrivacy.diagnostics) activity?.let { PcTrail.shared.clear(it.noBackupFilesDir) }
        if (!PlaybackPrivacy.diagnostics) SmbTrail.shared.clear()
        OpenListBackend.updateDiagnostics()
        sources.serverPlaybackPrivacyChanged()
        webBrowser.setHistoryEnabled(PlaybackPrivacy.networkHistory)
        WebBrowserTrail.hosts = PlaybackPrivacy.diagnostics
        runCatching { MpvSourceNative.setPrivacy(!PlaybackPrivacy.diagnostics) }
        playbackPrivacyConfigured = true
        activity?.let { host -> CrashRecords.privacyReady(host, PlaybackPrivacy.mode) { path ->
            if (signalsReady && !closed.get()) emitSignal("diagnostic_log", JSONObject().put("action", "save").put("ok", true).put("path", path).put("crash", true).toString())
        } }
    }
    /** Per-file settings cleanup of recognized live-subtitle text. */
    @UsedByGodot fun clear_listening_cache(networkOnly: Boolean): Boolean {
        listeningTasks.clear(networkOnly)
        return activity?.applicationContext?.let { ListeningCueCache.clear(it.filesDir, networkOnly) } ?: false
    }
    @UsedByGodot fun clear_playback_private_data() {
        capabilityRefresh.discard()
        webBrowser.clearHistory()
        WebBrowserTrail.clear()
        activity?.let(CloudRequestTrail::clear)
        SmbTrail.shared.clear()
        OpenListBackend.updateDiagnostics(clear = true)
        sources.clearPlaybackReferences()
        activity?.applicationContext?.let { app ->
            CrashRecords.clear(app)
            PcTrail.shared.clear(app.noBackupFilesDir)
            File(app.filesDir, "diagnostics").listFiles()?.filter {
                it.name == "capabilities.json" || it.name == "capabilities_latest.json" ||
                    (it.name.startsWith("capability-refresh-") && it.name.endsWith(".tmp")) ||
                    it.name.matches(Regex("mpv_player_[0-9]+\\.json"))
            }?.forEach { it.delete() }
        }
    }
    @UsedByGodot fun favorites_vault_open(path: String, password: String): String = try {
        org.json.JSONObject().put("ok", true).put("data", favoritesVault.open(path, password)).toString()
    } catch (failure: Exception) { org.json.JSONObject().put("error", if (failure.message == "Try again shortly") "Try again shortly" else "Incorrect password or damaged favorites").toString() }
    @UsedByGodot fun favorites_vault_create(path: String, password: String, payload: String): String = try {
        org.json.JSONObject().put("ok", true).put("data", favoritesVault.create(path, password, payload)).toString()
    } catch (_: Exception) { org.json.JSONObject().put("error", "Favorites save failed").toString() }
    @UsedByGodot fun favorites_vault_save(path: String, payload: String): Boolean =
        !closed.get() && !favoritesTasks.busy() && runCatching { favoritesVault.save(path, payload) }.getOrDefault(false)
    @UsedByGodot fun favorites_vault_lock() { favoritesVault.lock() }
    private val requestId = AtomicInteger(0)
    private val probe = ThreadPoolExecutor(1, 1, 0, TimeUnit.MILLISECONDS,
        ArrayBlockingQueue(1), { task -> Thread(task, "QuestCapabilityProbe") },
        ThreadPoolExecutor.DiscardOldestPolicy())
    @Volatile private var graphicsSnapshot = "{\"observed\":false}"
    private val media = LocalVideoBridge({ activity?.applicationContext }, { runOnRenderThread(it) }) { name, id, json ->
        if (!closed.get()) emitSignal(name, id, json)
    }
    private val picker = LocalVideoPicker({ activity }) { json ->
        if (!closed.get()) emitSignal("local_video_selected", json)
    }
    private val localAccess = LocalVideoAccess({ activity?.applicationContext }) { id, json ->
        if (!closed.get()) emitSignal("local_video_access", id, json)
    }
    private val rvm = RvmBenchmarkRunner({ activity?.applicationContext }) { id, json ->
        if (!closed.get()) emitSignal("rvm_benchmark_result", id, json)
    }
    // queueEvent runs on the GL thread, but Godot can have released its EGL context
    // there. Native GL work must wait for an actual draw callback with a current context.
    private val controlledRenderTasks = ArrayBlockingQueue<Runnable>(16)
    private val controlled = ControlledVideoBridge({ activity?.applicationContext }, {
        check(controlledRenderTasks.offer(it)) { "Controlled render task capacity exhausted" }
    }) { name, id, json ->
        if (!closed.get()) emitSignal(name, id, json)
    }
    private val sources: MediaSources = MediaSources({ activity }, beforeMutation = { uri ->
        check(!originalCapture.uses(uri)) { "Capture is still saving" }
        mpv.awaitFileRelease(uri)
    }) { id, json -> if (!closed.get()) emitSignal("media_list", id, json) }
    private val originalCapture = OriginalCapture({ activity?.applicationContext }, sources::capturePlayable, sources::releaseMediaStream, sources::captureAudio,
        { id->mpv.captureOwner(id) },{id->mpv.captureAudioFlush(id)}, { id->pipImages.retain(id) }, { id->pipImages.release(id) },
        { uri -> mpv.listeningSharedPath(uri)?.let(sources::retainClip) })
    private val embeddedCover = EmbeddedCover({ activity?.applicationContext }, sources::capturePlayable, sources::releaseMediaStream)
    private val localThumbnails = LocalThumbnailPrefetch({ activity?.applicationContext },
        smb = sources::smbThumbnail, dlna = sources::dlnaThumbnail, dlnaChildren = sources::dlnaThumbnailChildren, slots = 3)
    @UsedByGodot fun local_thumbnail_request(json: String): Int = if (closed.get()) -1 else localThumbnails.request(json)
    @UsedByGodot fun local_thumbnail_state(id: Int): String = localThumbnails.state(id)
    @UsedByGodot fun local_thumbnail_take(id: Int): ByteArray = localThumbnails.take(id)
    @UsedByGodot fun local_thumbnail_cancel(id: Int) { localThumbnails.cancel(id) }
    @UsedByGodot fun local_thumbnail_abandon(id: Int) { localThumbnails.abandon(id) }
    @UsedByGodot fun request_embedded_cover(uri: String): Int = if(closed.get())0 else embeddedCover.request(uri)
    @UsedByGodot fun embedded_cover_state(id: Int): String = embeddedCover.state(id)
    @UsedByGodot fun take_embedded_cover(id: Int): ByteArray = embeddedCover.take(id)
    @UsedByGodot fun cancel_embedded_cover(id: Int) { embeddedCover.cancel(id) }
    @UsedByGodot fun original_capture_supported(): Boolean = !closed.get() && originalCapture.supported()
    /** Requests may ask for one eye, or for the view ahead. */
    @UsedByGodot fun original_capture_views_supported(): Boolean = original_capture_supported() && PipScreenshotNative.available()
    /** What a naming rule calls a screenshot and a recording. Text only: nothing is read, saved or looked up. */
    @UsedByGodot fun original_capture_names(json: String): String = originalCapture.names(json)
    @UsedByGodot fun original_capture_request(json: String): Int = if (closed.get()) 0 else originalCapture.request(json)
    @UsedByGodot fun original_capture_status(id: Int): String = if (closed.get()) "{}" else originalCapture.status(id)
    @UsedByGodot fun original_capture_clock(id: Int,positionUs: Long,playing: Boolean) {if(!closed.get())originalCapture.clock(id,positionUs,playing)}
    @UsedByGodot fun original_capture_pip(id: Int,positionUs: Long,recipe: String) {if(!closed.get())originalCapture.pip(id,positionUs,recipe)}
    @UsedByGodot fun original_capture_stop(id: Int,endUs: Long): Boolean = !closed.get() && originalCapture.stop(id,endUs)
    @UsedByGodot fun original_capture_cancel(id: Int): Boolean = !closed.get() && originalCapture.cancel(id)
    private val accounts = AccountManager { activity }
    private val panoramaOriginals = PanoramaOriginals { activity?.applicationContext?.filesDir?.let { java.io.File(it, "online-panoramas") } }
    private val panoramaBrowser = PanoramaBrowser({ activity }, panoramaOriginals)
    private val panoramaRegions = PanoramaRegions { activity?.applicationContext }
    private val panoramaPictures = PanoramaPictures({ activity?.applicationContext }, panoramaOriginals)
    @UsedByGodot fun panorama_original_view(uri: String) { if (!closed.get()) panoramaBrowser.view(uri) }
    @UsedByGodot fun panorama_save_pictures(uri: String, title: String, spherical: Boolean): Boolean =
        !closed.get() && panoramaPictures.save(uri, title, spherical)
    @UsedByGodot fun panorama_save_status(): String = if (closed.get()) "{}" else panoramaPictures.snapshot()
    @UsedByGodot fun panorama_browse(url: String) { if (!closed.get()) panoramaBrowser.navigate(url) }
    @UsedByGodot fun panorama_browser_status(): String = if (closed.get()) "{}" else panoramaBrowser.snapshot()
    @UsedByGodot fun panorama_browser_frame(): ByteArray = if (closed.get()) ByteArray(0) else panoramaBrowser.frame()
    @UsedByGodot fun panorama_browser_action(action: String, x: Float, y: Float, text: String) {
        if (!closed.get()) panoramaBrowser.action(action, x, y, text)
    }
    @UsedByGodot fun panorama_browser_pause(paused: Boolean) { if (!closed.get()) panoramaBrowser.pause(paused) }
    @UsedByGodot fun panorama_regions_open(path: String): Int = if (closed.get()) 0 else panoramaRegions.open(path)
    @UsedByGodot fun panorama_stereo_regions_open(path: String, strength: Double): Int =
        if (closed.get() || !strength.isFinite() || strength !in 0.0..2.0) 0 else panoramaRegions.open(path, strength.toFloat())
    @UsedByGodot fun panorama_regions_status(id: Int): String = if (closed.get()) "{}" else panoramaRegions.snapshot(id)
    @UsedByGodot fun panorama_regions_request(id: Int, column: Int, row: Int): Boolean = !closed.get() && panoramaRegions.request(id, column, row)
    @UsedByGodot fun panorama_regions_close(id: Int) { if (!closed.get()) panoramaRegions.release(id) }
    // A VR photo at its own resolution on the compositor: see [PhotoDetail]. Godot's render thread.
    private val photoDetail = PhotoDetail()
    @UsedByGodot fun photo_detail_open(id: Int, shownWidth: Int): Int = openPhotoDetail(id, shownWidth, null)
    @UsedByGodot fun photo_detail_open_lens(id: Int, shownWidth: Int, fov: Int, across: Int, down: Int): Int =
        openPhotoDetail(id, shownWidth, PhotoDetail.Lens(fov, across, down))
    private fun openPhotoDetail(id: Int, shownWidth: Int, lens: PhotoDetail.Lens?): Int {
        if (closed.get() || !UnityScene.available()) return 0
        if (!runCatching { VideoLayerNative.compressedOffered() }.getOrDefault(false)) return 0
        val limits = runCatching { VideoLayerNative.compositorLimits() }.getOrDefault("").split(' ').mapNotNull { it.toIntOrNull() }
        if (limits.size != 3) return 0
        return photoDetail.open(photos.lease(id) ?: return 0, limits[1], limits[2], shownWidth, lens)
    }
    @UsedByGodot fun photo_detail_status(token: Int): String = photoDetail.snapshot(token)
    @UsedByGodot fun photo_detail_upload(token: Int, budgetUs: Int): Int = photoDetail.upload(token, budgetUs)
    @UsedByGodot fun photo_detail_close(token: Int) { photoDetail.close(token) }
    private val webBrowser = WebBrowser { activity }.apply {
        translate = { text -> activity?.applicationContext?.let { UiLanguage.tr(it, text, text) } ?: text }
    }
    private val webVideoResolver = WebVideoResolver({ activity?.applicationContext }, sources::rememberWebVideo, webBrowser::cookiesForExtraction, webBrowser::mediaForExtraction, webBrowser::mediaForSelectedExtraction, webBrowser::pageForExtraction, webBrowser::privateCookiesForExtraction)
    private val bilibiliDanmaku = BilibiliDanmaku()
    @UsedByGodot fun quest_netflix_available(): Boolean =
        !closed.get() && activity?.let { QuestNetflix.available(it) } == true
    @UsedByGodot fun open_quest_netflix(failure: String): Boolean =
        !closed.get() && activity?.let { QuestNetflix.open(it, failure) } == true
    @UsedByGodot fun web_browser_navigate(url: String) { if (!closed.get()) webBrowser.navigate(url) }
    @UsedByGodot fun web_browser_status(): String {
        if (closed.get()) return "{}"
        return runCatching {
            JSONObject(webBrowser.snapshot()).also { state ->
                val page = runCatching { WebVideoPage.parse(state.optString("url")) }.getOrNull()
                // A top-level player declaration also works for aliases unknown to the URL extractor.
                val videos = state.optJSONArray("videos")
                val spatialCover = state.optBoolean("network_capture_enabled") && (page?.site == "web" ||
                    videos != null && (0 until videos.length()).any { videos.optJSONObject(it)?.optString("id")?.startsWith("spatial-") == true })
                state.put("native_supported", state.optString("direct_selection").isNotEmpty() ||
                    state.optBoolean("legacy_capture_available") || page != null || spatialCover)
                state.put("spatial_cover", spatialCover)
            }.toString()
        }.getOrDefault("{}")
    }
    @UsedByGodot fun web_browser_library(): String = if (closed.get()) "{}" else webBrowser.librarySnapshot()
    @UsedByGodot fun web_browser_library_edit(request: String): Int = if (closed.get()) -1 else webBrowser.editLibrary(request)
    @UsedByGodot fun web_browser_action(command: String) { if (!closed.get()) webBrowser.action(command) }
    @UsedByGodot fun web_browser_command(request: String) { if (!closed.get()) webBrowser.command(request) }
    @UsedByGodot fun web_browser_window_pointer(window: Int, command: String, x: Float, y: Float, scroll: Float) {
        if (!closed.get()) webBrowser.windowPointer(window, command, x, y, scroll)
    }
    @UsedByGodot fun web_browser_input(command: String, text: String) { if (!closed.get()) webBrowser.input(command, text) }
    fun captureWebBrowserForDiagnostics(done: (android.graphics.Bitmap?) -> Unit) = webBrowser.captureFrame(done)
    fun refreshWebBrowserForDiagnostics(): JSONObject {
        check(BuildConfig.DEBUG)
        val readback = webBrowser.refreshMediaForDiagnostics()
        val snapshot = JSONObject(web_browser_status())
        check(snapshot.optInt("tab_id") == readback.optInt("tab_id") && snapshot.optLong("navigation") == readback.optLong("navigation"))
        for (key in listOf("snapshot_request", "snapshot_ports", "snapshot_confirmed")) snapshot.put(key, readback.get(key))
        return snapshot
    }
    fun configureBilibiliProbe(tab: Int, mode: String) {
        check(BuildConfig.DEBUG)
        webBrowser.configureBilibiliProbe(tab, mode)
    }
    fun configureDouyinProbe(tab: Int, enabled: Boolean) {
        check(BuildConfig.DEBUG)
        webBrowser.configureDouyinProbe(tab, enabled)
    }
    /** Worker-only, deliberately excludes media URLs, cookies and header values. */
    fun probeWebBrowserMediaForDiagnostics(): JSONObject {
        val snapshot = JSONObject(webBrowser.snapshot())
        val page = snapshot.optString("url")
        val players = snapshot.optJSONArray("videos") ?: JSONArray()
        val weibo = (0 until players.length()).map { players.getJSONObject(it) }.filter { it.optBoolean("weibo_ready") }
        val chosen = weibo.singleOrNull { it.optBoolean("weibo_selected") } ?: weibo.singleOrNull()
        val media = (if (chosen != null) webBrowser.mediaForSelectedExtraction(page,chosen.optString("selection")) else webBrowser.mediaForExtraction(page))
            ?: return JSONObject().put("available", false)
        fun counts(key: String, allowed: List<String>): JSONObject {
            val input = media.optJSONObject(key) ?: return JSONObject()
            return JSONObject().also { result -> allowed.filter(input::has).forEach { result.put(it, input.optInt(it).coerceIn(-1, 4 * 1024 * 1024)) } }
        }
        val result = JSONObject().put("available", true)
            .put("tencent_enabled",media.optBoolean("tencent_enabled"))
            .put("tencent_ready",media.optBoolean("tencent_ready"))
            .put("tencent_id",media.optJSONObject("tencent")?.optString("id").orEmpty())
            .put("tencent_inline_chars",media.optJSONObject("tencent")?.optString("playlist")?.length ?: 0)
            .put("tencent_shape",WebBrowserTencent.diagnosticShape(media.optJSONArray("tencent_shape")))
            .put("tencent_capture",counts("tencent_capture",listOf("metadata","requests","api_resources","api_before_policy","api_script","api_xhr","api_fetch",
                "response_seen","early_responses","json_ok","json_vinfo","json_vi","json_code_ok","json_id","json_size","json_duration","json_filename")))
            .put("tencent_status",media.optString("tencent_status").takeIf { it in setOf("idle","observing","normalized","unsupported_data","invalid_data","http_rejected","stream_error","context_changed","timeout","oversize","redirected","cancelled") } ?: "unknown")
            .put("weibo_ready", media.optBoolean("weibo_ready"))
            .put("weibo_page", media.optJSONObject("weibo")?.optString("page").orEmpty())
            .put("douyin_page_id", WebBrowserDouyin.pageId(page).orEmpty())
            .put("douyin_enabled", media.optBoolean("douyin_enabled"))
            .put("douyin_metadata", media.optJSONObject("douyin") != null)
            .put("douyin_api_paths", JSONArray().also { paths ->
                val input = media.optJSONArray("douyin_api_paths") ?: JSONArray()
                for (i in 0 until minOf(32, input.length())) {
                    val value = input.optString(i)
                    if (value.matches(Regex("/aweme/v1/web/[a-z_/{}]{1,160}"))) paths.put(value)
                }
            })
            .put("douyin_dom", counts("douyin_dom", listOf("render_data", "render_current", "flight_scripts", "flight_current", "flight_video", "inline_current",
                "inline_model", "inline_audio", "resource_entries", "resource_api", "resource_related", "resource_detail",
                "resource_detail_current", "resource_detail_other_host", "resource_detail_worker", "resource_detail_fetch")))
            .put("douyin_diagnostics", counts("douyin_diagnostics", listOf("metadata_count", "page_metadata", "source_id_matches", "dimension_matches", "duration_matches", "address_matches", "observed_source",
                "metadata_chars", "bound_chars", "request_files", "video_request_matches", "decoded_request_matches", "audio_request_matches", "audio_video_overlap", "object_request_matches", "request_id_matches")))
            .put("douyin_boundary", counts("douyin_boundary", listOf("reported", "js_ready", "enabled", "protected", "chars", "size_ok", "exact_page", "same_video_page", "frame_ok", "id_ok", "accepted")))
            .put("douyin_observation", counts("douyin_observation", listOf("started", "worker", "tabless_worker", "prefetch", "document_url_matches", "headers", "status", "body", "bytes", "parsed", "detail", "id_string", "id_matches", "normalized", "video", "ads", "images", "encrypted", "drm_zero_string", "tracks", "dimensioned_tracks", "https_addresses", "duration_valid", "data_detail", "response_code")))
            .put("bilibili_probe", media.optString("bilibili_probe"))
            .put("bilibili_response_api", media.optBoolean("bilibili_response_api"))
            .put("bilibili_api_count", media.optInt("bilibili_api_count").coerceIn(0, 4))
            .put("bilibili_view_count", media.optInt("bilibili_view_count").coerceIn(0, 4))
            .put("bilibili_binding", media.optString("bilibili_binding").takeIf { it in setOf("off", "adapter_unavailable", "not_read",
                "unsupported_page", "initial_json_missing", "video_data_missing", "page_map_mismatch", "part_missing", "mapped",
                "protected", "multiple_players", "response_cid_missing", "video_id_mismatch", "full_duration_missing", "full_duration_mismatch",
                "player_duration_mismatch", "matched") } ?: "unknown")
            .put("bilibili_status", media.optString("bilibili_status").takeIf { it in setOf("idle", "observing", "normalized",
                "unsupported_data", "unavailable", "invalid_json", "timeout", "oversize", "http_rejected", "stream_error", "cancelled", "context_changed") } ?: "unknown")
            .put("bilibili_enabled", media.optBoolean("bilibili_enabled"))
            .put("bilibili_metadata", media.optJSONObject("bilibili") != null)
            .put("bilibili_pair_counts", WebVideoBilibiliCapture.diagnostics(media))
            .put("bilibili_pair", runCatching {
                val source = WebVideoPage.parse(page)
                WebVideoBilibiliCapture.formats(WebVideoBilibiliCapture.episodePage(source, media) ?: source, media) != null
            }.getOrDefault(false))
        for (key in listOf("id", "width", "height", "duration", "playing", "protected", "blob", "network_enabled", "network_epoch"))
            result.put(key, media.opt(key))
        val source = runCatching { java.net.URI(media.optString("source")) }.getOrNull()
        result.put("source_scheme", source?.scheme.orEmpty())
        result.put("source_extension", source?.path?.substringAfterLast('.', "")?.takeIf { it.matches(Regex("[A-Za-z0-9]{1,8}")) }.orEmpty())
        // Shape only: identifier-like path segments masked, query parameter names without values.
        result.put("source_shape", source?.rawPath.orEmpty().split('/').joinToString("/") {
            if (it.length > 24 || it.any(Char::isDigit) && !it.contains('.')) "{id}" else it.take(32) })
        result.put("source_query_keys", JSONArray(source?.rawQuery.orEmpty().split('&').map { it.substringBefore('=').take(32) }.filter(String::isNotEmpty).take(24)))
        result.put("server", media.optBoolean("server"))
        val network = media.optJSONArray("network") ?: JSONArray()
        val summary = JSONArray()
        for (i in 0 until network.length()) {
            val item = network.getJSONObject(i)
            val uri = runCatching { java.net.URI(item.optString("url")) }.getOrNull()
            summary.put(JSONObject().put("kind", item.optString("kind")).put("mime", item.optString("mime"))
                .put("extension", uri?.path?.substringAfterLast('.', "")?.takeIf { it.matches(Regex("[A-Za-z0-9]{1,8}")) }.orEmpty()))
        }
        return result.put("network", summary)
    }
    fun probeWebBrowserSystemInput(done: (JSONObject) -> Unit) = webBrowser.probeSystemInput(done)
    @UsedByGodot fun web_browser_pointer(command: String, x: Float, y: Float, scroll: Float) {
        if (!closed.get()) webBrowser.pointer(command, x, y, scroll)
    }
    @UsedByGodot fun web_video_resolve(url: String): Int = if (closed.get()) 0 else webVideoResolver.begin(url)
    @UsedByGodot fun web_video_open_captured(url: String, selection: String): Int = if (closed.get()) 0 else webVideoResolver.begin(url, selection = selection, directFile = true)
    @UsedByGodot fun web_video_resolve_beta(url: String): Int = if (closed.get()) 0 else webVideoResolver.begin(url, bilibiliBeta = true)
    @UsedByGodot fun web_video_resolve_selected(url: String, selection: String): Int =
        if (closed.get() || selection.isEmpty() || selection.length > 512) 0 else webVideoResolver.begin(url, bilibiliBeta = true, selection = selection)
    @UsedByGodot fun web_video_status(): String = if (closed.get()) "{}" else webVideoResolver.snapshot()
    @UsedByGodot fun web_video_projection(uri: String): String = if (closed.get()) "{}" else sources.webVideoProjection(uri)
    @UsedByGodot fun web_video_fallback(uri: String): Boolean =
        !closed.get() && webVideoResolver.fallback(uri, sources::webVideoFallback)
    @UsedByGodot fun web_video_cancel() = webVideoResolver.cancel()
    @UsedByGodot fun web_video_needs_resolve(uri: String): Boolean = !closed.get() && sources.webVideoNeedsResolve(uri)
    @UsedByGodot fun bilibili_danmaku_fetch(cid: String, segment: Int): Int = bilibiliDanmaku.fetch(cid, segment)
    @UsedByGodot fun bilibili_danmaku_poll(id: Int): String = bilibiliDanmaku.poll(id)
    @UsedByGodot fun bilibili_danmaku_cancel(id: Int) = bilibiliDanmaku.cancel(id)
    @UsedByGodot fun mpv_danmaku_segment(id: Int, segment: Int): String = mpv.danmakuSegment(id, segment)
    private val mpv: MpvVideoBridge = MpvVideoBridge({ activity?.applicationContext }, {
        check(controlledRenderTasks.offer(it)) { "Player render task capacity exhausted" }
    }, { name, id, json -> if (!closed.get()) emitSignal(name, id, json) }, sources::filmSource, sources::sidecarAudio,
        sources::releaseMediaStream, sources::sidecarSubtitles, sources::streamProgress, sources::streamFailure,
        sources::subtitleFiles, sources::openSubtitleFile, sources::subtitleIdentity, sources::enableInterleaveCache,
        sources::finishIsoPreflight, sources::voiceReference, sources::openSubtitleUri, sources::playbackView, sources::prepareListening, sources::retainListeningAudio, sources::listeningInput,
        webBrowser::awaitMediaRelease, airplayReceiver::claimPlayer, sources::streamReadState, sources::subtitleTarget, sources::recoveredDisc,
        sources::streamRefusal, sources::streamJumped, sources::discImage, sources::insvFolder, sources::sharePairedReads, sources::reverseView)
    private val backgroundAudio = BackgroundAudioImport({ activity?.applicationContext }, sources::audioDownload, sources::releasePhotoStream) { id, json ->
        if (!closed.get()) emitSignal("background_audio_imported", id, json)
    }
    @UsedByGodot fun import_background_audio(uri: String, title: String): Int = if (closed.get()) -1 else backgroundAudio.start(uri, title)
    @UsedByGodot fun cancel_background_audio_import(id: Int) = backgroundAudio.cancel(id)
    @UsedByGodot fun background_audio_import_progress(id: Int): Double = backgroundAudio.progress(id)
    @UsedByGodot fun remove_background_audio(path: String): Boolean = backgroundAudio.remove(path)
    @UsedByGodot fun background_audio_storage(): String = backgroundAudio.storage()
    private fun directoryAudioSource(uri: String): String = when {
        uri.startsWith("content://") -> sources.archiveStream(uri)
        uri.startsWith("file://") -> requireNotNull(android.net.Uri.parse(uri).path)
        else -> sources.audioDownload(uri)
    }
    private val musicPlayback = BackgroundAudioPlayback({ activity?.applicationContext }, ::directoryAudioSource, sources::releasePhotoStream)
    @UsedByGodot fun load_directory_audio(uri: String, position: Double): Int = if (closed.get()) 0 else musicPlayback.load(uri, position, resolveUri = true)
    @UsedByGodot fun load_background_audio(path: String, position: Double): Int = if (closed.get()) 0 else musicPlayback.load(path, position)
    @UsedByGodot fun control_background_audio(id: Int, playing: Boolean, volume: Double, position: Double): Boolean = musicPlayback.control(id, playing, volume, position)
    @UsedByGodot fun background_audio_status(): String = musicPlayback.status()
    @UsedByGodot fun stop_background_audio() = musicPlayback.stop()
    private val musicPreview = BackgroundAudioPlayback({ activity?.applicationContext }, ::directoryAudioSource, sources::releasePhotoStream)
    @UsedByGodot fun preview_background_audio(uri: String): Int = if (closed.get()) 0 else musicPreview.load(uri, 0.0, resolveUri = true)
    @UsedByGodot fun control_audio_preview(id: Int, playing: Boolean, volume: Double): Boolean = musicPreview.control(id, playing, volume, -1.0)
    @UsedByGodot fun seek_audio_preview(id: Int, position: Double): Boolean = musicPreview.seekTo(id, position)
    @UsedByGodot fun audio_preview_status(): String = musicPreview.status()
    @UsedByGodot fun stop_audio_preview() = musicPreview.stop()

    @UsedByGodot fun set_music_surround(place: String) { musicPlayback.surround(place); musicPreview.surround(place) }

    private val pdfs = PdfBridge({ activity?.applicationContext }, { uri, cancel, hint ->
        if (uri.substringBefore(':') in setOf("dlna","http","https")) sources.bookSource(uri, cancel)
        else sources.pdfSource(uri, cancel, hint)
    }) { id, json ->
        if (!closed.get()) emitSignal("archive_ready", id, json)
    }
    @UsedByGodot fun pdf_open(uri: String): Int = if (closed.get()) -1 else pdfs.open(sources.nextId(), uri)
    @UsedByGodot fun pdf_open_at(uri: String, identity: String): Int = if (closed.get()) -1 else pdfs.openAt(sources.nextId(), uri, identity)
    @UsedByGodot fun mobi_open(uri: String, identity: String): Int = if (closed.get()) -1 else pdfs.openMobi(sources.nextId(), uri, identity)
    @UsedByGodot fun pdf_retain(session: String): Boolean = !closed.get() && pdfs.retain(session)
    @UsedByGodot fun pdf_close(session: String) = pdfs.release(session)
    private fun resolveImage(uri: String, edge: Int): String = if (uri.startsWith("pdfpage://")) pdfs.resolve(uri, edge) else sources.photoPlayable(uri)
    private fun releaseImage(uri: String) {
        if (!readingPages.release(uri)) { pdfs.releaseImage(uri); sources.releasePhotoStream(uri) }
    }
    private val archives = ArchiveBridge({ activity?.applicationContext }, sources) { id, json ->
        if (!closed.get()) emitSignal("archive_ready", id, json)
    }
    @UsedByGodot fun archive_open(uri: String, title: String, password: String, persist: Boolean): Int =
        if (closed.get()) -1 else archives.open(sources.nextId(), uri, title, password, persist)
    @UsedByGodot fun archive_close(session: String) = archives.stop(session)
    @UsedByGodot fun archive_cover(uri: String): Int =
        if (closed.get()) -1 else archives.cover(sources.nextId(),uri)
    @UsedByGodot fun archive_passwords(operation: String, value: String): String = archives.passwords(operation, value).toString()
    private val readingPages = ReadingPageCache(
        load = { uri, cancel -> if (uri.startsWith("comic://")) archives.takePage(uri, cancel)
            else java.io.File(java.net.URI(pdfs.resolveReading(uri, cancel))) },
        validate = { uri -> if (uri.startsWith("comic://")) archives.validatePage(uri) else pdfs.validate(uri) },
        dispose = { file -> pdfs.releaseImage(file.toURI().toString()); file.delete() })
    @UsedByGodot fun reading_page_window(payload: String) {
        if (closed.get() || payload.length > 16384) return
        runCatching {
            val data = JSONObject(payload)
            fun list(key: String): List<String> = data.optJSONArray(key)?.let { values ->
                (0 until minOf(values.length(), 8)).map { values.getString(it) } // ReadingPageCache bounds the window itself
            } ?: emptyList()
            readingPages.window(list("keep"), list("ahead"))
        }
    }
    private val photoOriginals by lazy { activity?.applicationContext?.let { PhotoOriginals(it.cacheDir) } }
    /** Before an opening: the original may stay on the headset afterwards ([allowed], the history policy), and what its
     * folder says about it now (zero: unknown), which tells a kept one from a changed one. */
    @UsedByGodot fun keep_photo_original(uri: String, allowed: Boolean, size: Long, modified: Long) {
        if (!closed.get()) photoOriginals?.allow(uri, if (allowed) PhotoOriginals.Facts(size, modified) else null)
    }
    /** Deleting gigabytes stays off the render thread, and a count asked for afterwards sees it done. */
    private val photoOriginalsWork by lazy { java.util.concurrent.Executors.newSingleThreadExecutor { Thread(it, "PhotoOriginals").apply { isDaemon = true } } }
    @UsedByGodot fun set_photo_originals_limit(megabytes: Int) {
        if (closed.get()) return
        runCatching { photoOriginalsWork.execute { runCatching { photoOriginals?.setLimit(megabytes.coerceAtLeast(0) * 1024L * 1024) } } }
    }
    private val photos = PhotoBridge({ activity?.applicationContext }, sources::photoPlayable, ::releaseImage,
        resolveRequest = { id, uri -> if (ReadingPageCache.supported(uri)) readingPages.resolve(id, uri) else resolveImage(uri, 3072) },
        originals = { photoOriginals }) { name, id, json ->
        if (!closed.get()) emitSignal(name, id, json)
    }
    private val photoPreloads = PhotoBridge({ activity?.applicationContext }, sources::photoPlayable, ::releaseImage,
        "photo-preloads", true,
        resolveRequest = { _, uri -> if (ReadingPageCache.supported(uri)) readingPages.acquireCached(uri) else sources.photoPlayable(uri) },
        originals = { photoOriginals }) { name, id, json ->
        if (!closed.get()) emitSignal(if (name == "photo_depth") "photo_preload_depth" else name, id, json)
    }
    private val decorStereo = DecorStereo({ activity?.applicationContext },
        { mpv.playingDepth() || photos.depthPending() || photoPreloads.depthPending() }) { token, payload ->
        if (!closed.get()) emitSignal("decor_stereo_ready", token, payload)
    }
    @UsedByGodot fun request_decor_stereo(token: Int, path: String, key: String, edge: Int, strength: Double): Boolean =
        !closed.get() && decorStereo.request(token, path, key, edge, strength.toFloat())
    @UsedByGodot fun cancel_decor_stereo(token: Int) { decorStereo.cancel(token) }
    @UsedByGodot fun forget_decor_stereo(key: String) { if (!closed.get()) decorStereo.forget(key) }
    @UsedByGodot fun open_photo(uri: String): Int {
        if (closed.get()) return -1
        val id = requestId.incrementAndGet()
        archives.selectPage(id, uri)
        readingPages.select(id, uri)
        return if (photos.open(id, uri)) id else -1
    }
    @UsedByGodot fun get_photo_loading_status(id: Int): String = if (closed.get()) "" else photos.loadingStatus(id).ifEmpty { photoPreloads.loadingStatus(id) }
    @UsedByGodot fun get_photo_animation_frame(id: Int): String = if(closed.get()) "" else photos.animationFrame(id)
    @UsedByGodot fun pause_photo_animation(id: Int,paused: Boolean) = photos.pauseAnimation(id,paused)
    @UsedByGodot fun restart_photo_animation(id: Int) = photos.restartAnimation(id)
    @UsedByGodot fun set_photo_animation_depth(id: Int,enabled: Boolean): Boolean = !closed.get() && photos.setAnimationDepth(id,enabled)
    @UsedByGodot fun photo_animation_depth_pixels(id: Int,token: Long): ByteArray =
        if(closed.get()) ByteArray(0) else photos.animationDepthPixels(id,token)
    @UsedByGodot fun upload_photo_animation_frame(id: Int,token: Long,texture: Int,mipmaps: Boolean): Boolean =
        !closed.get() && photos.uploadAnimation(id,token,texture,mipmaps)
    @UsedByGodot fun photo_animation_pixels(id: Int,token: Long): ByteArray =
        if(closed.get())ByteArray(0) else photos.animationPixels(id,token)
    private val photoPreviews = PhotoPreviewBridge({ activity?.applicationContext }, sources::photoPlayable, sources::releasePhotoStream) { id, json ->
        if (!closed.get()) emitSignal("photo_preview_ready", id, json)
    }
    @UsedByGodot fun open_photo_preview(uri: String): Int {
        if (closed.get()) return -1
        val id = requestId.incrementAndGet()
        return if (photoPreviews.open(id, uri)) id else -1
    }
    @UsedByGodot fun cancel_photo_preview(id: Int) = photoPreviews.cancel(id)
    /** Pages of the wrap-around and strip layouts (comic_wrap.gd), one after another. [across]: the pixels the
     * page is worth over its short side, the width of a strip or the height of a page beside others. */
    private val comicShapes = java.util.concurrent.ConcurrentHashMap<Int, Pair<Int, Boolean>>()
    private val comicPages: PhotoPreviewBridge = PhotoPreviewBridge({ activity?.applicationContext }, sources::photoPlayable, ::releaseImage,
        "comic-wrap", resolveRequest = ::resolveComicPage,
        pixels = { id, source, target, check ->
            val (across, lying) = comicShapes[id] ?: throw InterruptedException()
            ComicPixels.write(source, target, across, lying, check)
        }) { id, json -> comicShapes.remove(id); if (!closed.get()) emitSignal("comic_page_ready", id, json) }
    private fun resolveComicPage(id: Int, uri: String): String {
        if (!ReadingPageCache.supported(uri)) return sources.photoPlayable(uri)
        val path = readingPages.fetch(uri) { comicPages.wanted(id) }
        val (across, lying) = comicShapes[id] ?: return path
        if (!lying || !uri.startsWith("pdfpage://")) return path
        // A PDF page is drawn 3072 long. A strip in one piece needs more of it to stay readable.
        val bounds = PhotoBitmap.bounds(java.io.File(java.net.URI(path)))
        val length = minOf(16384L, across.toLong() * bounds.outHeight / maxOf(1, bounds.outWidth)).toInt()
        if (bounds.outHeight != 3072 || length <= 3072) return path
        releaseImage(path)
        return pdfs.resolve(uri, length)
    }
    @UsedByGodot fun open_comic_page(uri: String, across: Int, lying: Boolean): Int {
        if (closed.get() || across !in 64..4096) return -1
        val id = requestId.incrementAndGet()
        comicShapes.keys.filter { it < id }.forEach { comicShapes.remove(it) }
        comicShapes[id] = across to lying
        return if (comicPages.open(id, uri)) id else -1
    }
    @UsedByGodot fun cancel_comic_page(id: Int) { comicShapes.remove(id); comicPages.cancel(id) }
    @UsedByGodot fun release_comic_page(id: Int) { comicShapes.remove(id); comicPages.cancel(id); comicPages.release(id) }
    @UsedByGodot fun release_photo_preview(id: Int) = photoPreviews.release(id)
    // Independent channel: gallery thumbnails must not cancel or release a PiP image request.
    private val pipImages = PhotoPreviewBridge({ activity?.applicationContext }, { resolveImage(it, 2048) }, ::releaseImage,
        "pip-images", 2048) { id, json -> if (!closed.get()) emitSignal("pip_image_ready", id, json) }
    @UsedByGodot fun open_pip_image(uri: String): Int {
        if (closed.get()) return -1
        val id = requestId.incrementAndGet()
        return if (pipImages.open(id, uri)) id else -1
    }
    @UsedByGodot fun cancel_pip_image(id: Int) = pipImages.cancel(id)
    @UsedByGodot fun release_pip_image(id: Int) = pipImages.release(id)
    private val backgroundImages = PhotoPreviewBridge({ activity?.applicationContext }, { resolveImage(it, 8192) }, ::releaseImage,
        "background-images", 8192, original = true) { id, json -> if (!closed.get()) emitSignal("background_image_ready", id, json) }
    @UsedByGodot fun open_background_image(uri: String): Int {
        if (closed.get()) return -1
        val id = requestId.incrementAndGet()
        return if (backgroundImages.open(id, uri)) id else -1
    }
    @UsedByGodot fun release_background_image(id: Int) = backgroundImages.release(id)
    @Volatile private var panoramaTextureLimit = 8192
    @UsedByGodot fun panorama_texture_fits(width: Int, height: Int): Boolean =
        maxOf(width, height) <= panoramaTextureLimit &&
            BackgroundResourceBudget.snapshot(activity?.applicationContext).spare >= width.toLong() * height * 2
    @UsedByGodot fun prepare_panorama_texture(path: String): Boolean {
        val cache = activity?.cacheDir ?: return false
        return PanoramaSceneTexture.prepare(File(path), cache) { closed.get() }
    }

    // Called by the scene worker before allocating pixels. Keep the compressed source on disk.
    @UsedByGodot fun panorama_decode_sample(width: Int, height: Int, bytes: Long, targetEdge: Int): Int {
        val pixels = width.toLong() * height
        val spare = BackgroundResourceBudget.snapshot(activity?.applicationContext).spare
        val edge = if (targetEdge > 0) targetEdge else panoramaTextureLimit
        var sample = 1
        // Allow for decoded pixels, a driver staging copy and the resident texture during upload.
        while (sample < 32 && (maxOf(width, height) > edge * sample ||
                (pixels * 12 / (sample * sample) + bytes > spare && sample < 4))) sample *= 2
        return sample
    }

    @UsedByGodot fun sampled_panorama_file(path: String, sample: Int): String {
        val cache = activity?.cacheDir ?: return ""
        if (sample !in setOf(2, 4, 8, 16, 32)) return ""
        return runCatching {
            val bitmap = BitmapFactory.decodeFile(path, BitmapFactory.Options().apply {
                inSampleSize = sample
                inPreferredConfig = Bitmap.Config.ARGB_8888
            }) ?: return ""
            try {
                val file = File.createTempFile("panorama-", ".t3di", cache)
                try { BitmapTransfer.write(file, bitmap) } catch (e: Throwable) { file.delete(); throw e }
                file.path
            } finally { bitmap.recycle() }
        }.getOrDefault("")
    }
    @UsedByGodot fun preload_photo(uri: String): Int {
        if (closed.get()) return -1
        val id = requestId.incrementAndGet()
        return if (photoPreloads.open(id, uri)) id else -1
    }
    @UsedByGodot fun reading_page_cached(uri: String): Boolean = !closed.get() && readingPages.cached(uri)
    private fun readingMemory(double: Boolean): ReadingMemoryPolicy.Policy = runCatching {
            val manager = activity?.getSystemService(android.content.Context.ACTIVITY_SERVICE) as? android.app.ActivityManager
                ?: error("MEMORY_UNAVAILABLE")
            val memory = android.app.ActivityManager.MemoryInfo()
            manager.getMemoryInfo(memory)
            ReadingMemoryPolicy.evaluate(memory.totalMem, memory.availMem, memory.threshold,
                memory.lowMemory, manager.isLowRamDevice, double)
        }.getOrElse { ReadingMemoryPolicy.evaluate(0, 0, 0, true, true, double) }
    @UsedByGodot fun reading_render_policy(double: Boolean): String {
        val value = readingMemory(double)
        return JSONObject().put("budget", value.budget).put("color", value.color)
            .put("low_tier", value.lowTier).put("retain", value.retain)
            .put("copy_headroom_bytes", value.copyHeadroom).toString()
    }
    @UsedByGodot fun preload_reading_photo(uri: String): Int {
        if (closed.get()) return -1
        val id = requestId.incrementAndGet()
        return if (photoPreloads.open(id, uri, bounded = true)) id else -1
    }
    @UsedByGodot fun background_resource_policy(): String {
        val value = BackgroundResourceBudget.snapshot(if (closed.get()) null else activity?.applicationContext)
        return JSONObject().put("spare_bytes", value.spare).put("retain", value.retain)
            .put("work", value.work).put("ahead", value.ahead).put("thermal", value.thermal)
            .put("cache_limit", value.cacheLimit).put("reserve_bytes", value.reserve)
            .put("photo_model_ready", PhotoDepthRuntime.alive()).toString()
    }
    // Invoked only through RenderingServer.call_on_render_thread with its EGL context current.
    @UsedByGodot fun background_gpu_timing(action: Int): Double =
        if (closed.get()) -1.0 else runCatching { RenderBridgeNative.backgroundGpuTiming(action) }.getOrDefault(-1.0)
    @UsedByGodot fun activate_photo(id: Int): Boolean = synchronized(PhotoCache.lock) {
        if (closed.get()) return@synchronized false
        if (photos.activate(id)) return@synchronized true
        photoPreloads.promoteTo(id, photos)
    }
    @UsedByGodot fun activate_reading_photo(id: Int, uri: String): Boolean {
        if (!activate_photo(id)) return false
        archives.selectPage(id, uri)
        readingPages.select(id, uri)
        return true
    }
    @UsedByGodot fun cancel_photo(id: Int) { readingPages.cancel(id); archives.cancelPage(id); photos.cancel(id); photoPreloads.cancel(id) }
    @UsedByGodot fun release_photo(id: Int) { photos.release(id); photoPreloads.release(id) }
    /** The request's 2D-to-3D depth map may stay on disk for a later opening of the same picture. */
    @UsedByGodot fun keep_photo_depth(id: Int, allowed: Boolean) { photos.keepDepth(id, allowed); photoPreloads.keepDepth(id, allowed) }
    @UsedByGodot fun discard_photo_depth(id: Int) { photos.discardDepth(id); photoPreloads.discardDepth(id) }
    @UsedByGodot fun prepare_photo_portrait(id: Int, token: Int, strength: Double): Boolean = !closed.get() && photos.portrait(id,token,strength.toFloat())
    /** Worker thread only. The bundled catalogue's SHA-256 is verified by the caller. */
    @UsedByGodot fun photo_splat_detail(path: String, rgb: ByteArray, width: Int, height: Int): ByteArray {
        val app = activity?.applicationContext ?: return ByteArray(0)
        if (closed.get() || DepthNative.unavailable != null) return ByteArray(0)
        return runCatching {
            val model = java.io.File(path).canonicalFile
            require(model.toPath().startsWith(app.filesDir.canonicalFile.toPath()) && model.parentFile?.name == "portrait_models")
            require(model.extension == "mnn" && model.length() in 1L..150_000_000L)
            ModelPreparationGate.run {
                check(!closed.get())
                DepthNative.portraitDetail(app.assets, model.path, rgb, width, height)
            }
        }.getOrElse { ByteArray(0) }
    }
    @UsedByGodot fun save_photo_splat(data: ByteArray): Boolean =
        !closed.get() && activity?.applicationContext?.let { PhotoSplatExport.save(it, data) } == true
    @UsedByGodot fun save_drawing_glb(path: String): Boolean =
        !closed.get() && activity?.applicationContext?.let { DrawingExport.save(it, path) } == true
    @UsedByGodot fun prepare_preloaded_photo_portrait(id: Int, token: Int, strength: Double): Boolean = !closed.get() &&
        (photoPreloads.portrait(id,token,strength.toFloat(),true) || photos.portrait(id,token,strength.toFloat(),true))
    /** Portrait cutout of a photo that already holds its eyes (layout 0 mono panorama, 1 SBS, 2 TB). */
    @UsedByGodot fun prepare_photo_portrait_native(id: Int, token: Int, layout: Int): Boolean = !closed.get() && photos.portrait(id,token,0f,layout=layout)
    @UsedByGodot fun cancel_preloaded_photo_portrait() { photoPreloads.cancelBackgroundPortrait(); photos.cancelBackgroundPortrait() }
    @UsedByGodot fun cancel_photo_portrait(token: Int) = photos.cancelPortrait(token)
    @UsedByGodot fun prepare_photo_depth(id: Int): Boolean = !closed.get() && photos.depth(id)
    @UsedByGodot fun prepare_photo_scene_depth(id: Int, token: Int): Boolean = !closed.get() && token > 0 && photos.depth(id,sceneToken=token)
    @UsedByGodot fun cancel_photo_scene_depth(id: Int, token: Int) { photos.cancelSceneDepth(id,token) }
    @UsedByGodot fun prepare_preloaded_photo_depth(id: Int): Boolean = !closed.get() && (photoPreloads.depth(id) || photos.depth(id,background=true))
    @UsedByGodot fun prepare_photo_3d_view(id: Int, strength: Double, convergence: Double, rotation: Int): Boolean =
        !closed.get() && photos.depth(id,strength.toFloat(),true,rotation=rotation,convergence=convergence.toFloat())
    @UsedByGodot fun prepare_preloaded_photo_3d_view(id: Int, strength: Double, convergence: Double, rotation: Int): Boolean =
        !closed.get() && (photoPreloads.depth(id,strength.toFloat(),true,rotation=rotation,convergence=convergence.toFloat()) ||
            photos.depth(id,strength.toFloat(),true,true,rotation=rotation,convergence=convergence.toFloat()))
    /** A whole-sphere 360 panorama shown in 360 projection: DA360 depth and an omnidirectional stereo pair, reported
     * as photo_depth with "panorama": true. OpenCL and Vulkan headsets each load their own graph of the model. */
    @UsedByGodot fun prepare_panorama_3d(id: Int, strength: Double): Boolean = !closed.get() && photos.depth(id,strength.toFloat(),true,panorama=true)
    /** False when neither GPU runtime works, so no 3D button that can only fail. Probing the GPU
     * runtimes takes a moment: answered off the render thread, true until known. */
    @Volatile private var panoramaGpu: String? = null
    private val panoramaProbe = java.util.concurrent.atomic.AtomicBoolean()
    @UsedByGodot fun panorama_3d_supported(): Boolean = panoramaBackend()?.isNotEmpty() ?: true
    /** Which graph of the model this headset downloads: "opencl" or "vulkan", empty until known. */
    @UsedByGodot fun panorama_3d_backend(): String = panoramaBackend().orEmpty()
    private fun panoramaBackend(): String? {
        panoramaGpu?.let { return it }
        if (panoramaProbe.compareAndSet(false, true)) Thread({ panoramaGpu = PanoramaModel.backend }, "QuestPanoramaProbe").start()
        return null
    }
    /** The first panorama conversion since install compiles the model's GPU programs: the menu says it takes longer. */
    @UsedByGodot fun panorama_3d_cold(): Boolean = panoramaBackend() != null &&
        activity?.applicationContext?.let { PhotoDepthRuntime.panoramaColdKnown(it) } == true
    /** A flat picture's first 2D to 3D conversion on this install compiles its model first. */
    @UsedByGodot fun photo_3d_cold(): Boolean = activity?.applicationContext?.let { PhotoDepthRuntime.coldKnown(it) } == true
    @UsedByGodot fun prepare_photo_3d(id: Int, strength: Double): Boolean = !closed.get() && photos.depth(id,strength.toFloat(),true)
    @UsedByGodot fun prepare_photo_3d_rotated(id: Int, strength: Double, rotation: Int): Boolean = !closed.get() && photos.depth(id,strength.toFloat(),true,rotation=rotation)
    @UsedByGodot fun prepare_preloaded_photo_3d(id: Int, strength: Double): Boolean = !closed.get() && (photoPreloads.depth(id,strength.toFloat(),true) || photos.depth(id,strength.toFloat(),true,true))
    @UsedByGodot fun prepare_preloaded_photo_3d_rotated(id: Int, strength: Double, rotation: Int): Boolean = !closed.get() &&
        (photoPreloads.depth(id,strength.toFloat(),true,rotation=rotation) || photos.depth(id,strength.toFloat(),true,true,rotation=rotation))
    @UsedByGodot fun prepare_photo_portrait_rotated(id: Int, token: Int, strength: Double, rotation: Int): Boolean = !closed.get() && photos.portrait(id,token,strength.toFloat(),rotation=rotation)
    @UsedByGodot fun prepare_preloaded_photo_portrait_rotated(id: Int, token: Int, strength: Double, rotation: Int): Boolean = !closed.get() &&
        (photoPreloads.portrait(id,token,strength.toFloat(),true,rotation) || photos.portrait(id,token,strength.toFloat(),true,rotation))
    @UsedByGodot fun cancel_preloaded_photo_depth() { photoPreloads.cancelBackgroundDepth(); photos.cancelBackgroundDepth() }
    /** False on headsets without OpenCL (Quest 2): photos there convert with the fast model only, so the
     * menu offers no conversion choice. Answered off the render thread, true until known. */
    @UsedByGodot fun photo_quality_depth_supported(): Boolean = PhotoDepthRuntime.qualityKnown() ?: true
    /** progressive | quality | fast (PhotoDepthMode); unknown values are ignored. */
    @UsedByGodot fun set_photo_depth_mode(mode: String) { PhotoDepthMode.of(mode)?.let { PhotoDepthRuntime.mode = it } }
    /** A registered magazine spread: [split] is the left page's share of its width; 3D then treats the pages apart. */
    @UsedByGodot fun set_photo_pages(id: Int, split: Double): Boolean = !closed.get() && PhotoPages.set(id, split.toFloat())
    /** fill (default) | stretch: how a still's pair covers what the near content uncovers. */
    @UsedByGodot fun set_photo_fill_mode(mode: String) { if (mode == "fill" || mode == "stretch") PhotoStereo.stretch = mode == "stretch" }
    @UsedByGodot fun set_photo_edge_steady(enabled: Boolean) { PhotoStereo.steady = enabled }
    @UsedByGodot fun set_photo_depth_eyes(mode: Int) { PhotoStereo.eyes = mode.coerceIn(0, 2) }
    /** Quality map for the picture on screen, shown with the fast one; reported as photo_depth_refined. */
    @UsedByGodot fun refine_photo_3d(id: Int, strength: Double, convergence: Double, rotation: Int): Boolean = !closed.get() &&
        (photos.depth(id,strength.toFloat(),true,false,rotation=rotation,convergence=convergence.toFloat(),refine=true)
            || photoPreloads.depth(id,strength.toFloat(),true,false,rotation=rotation,convergence=convergence.toFloat(),refine=true))
    /** The quality map can be made without compiling its model first (9 s on Quest 3, during which every other model
     * waits). false until known. */
    @UsedByGodot fun photo_refine_ready(): Boolean =
        activity?.applicationContext?.let { PhotoDepthRuntime.coldKnown(it, PhotoDepthModel.QUALITY) } == false
    /** A picture that invites to its passthrough was opened: compile the cutout's model before the tap. */
    @UsedByGodot fun warm_photo_portrait() {
        val app = activity?.applicationContext ?: return
        RvmWorkers.prepare.post { runCatching { RvmWarmup.compile(app, PhotoPortrait.PROFILE, { closed.get() }) } }
    }
    @UsedByGodot fun update_photo_3d_strength(strength: Double) { photos.updateDepthStrength(strength.toFloat()); photoPreloads.updateDepthStrength(strength.toFloat()) }
    /** Godot's photo decode thread: a photo with EXIF quarter turns (orientation 5-8) decoded upright into a
     * T3DI file at [output], instead of Godot decoding it and turning 22 MP in place (1.47 s on Quest 3). */
    @UsedByGodot fun decode_upright_raw(path: String, orientation: Int, output: String): Boolean = runCatching {
        val bitmap = BitmapFactory.decodeFile(path, BitmapFactory.Options().apply {
            inPreferredConfig = Bitmap.Config.ARGB_8888
            inPremultiplied = false // T3DI is straight alpha
        }) ?: return@runCatching false
        try { RenderBridgeNative.writeUprightRaw(bitmap, orientation, output) } finally { bitmap.recycle() }
    }.getOrDefault(false)

    @UsedByGodot fun warm_photo_depth_runtime() {
        val app = activity?.applicationContext ?: return
        // Called on Godot's GL thread as viewing opens: the pairs made from now on stay on the GPU.
        runCatching { RenderBridgeNative.photoShareContext() }
        PhotoDepthRuntime.warm(app) { photos.depthPending() || photoPreloads.depthPending() }
    }
    @UsedByGodot fun release_photo_depth_runtime() { photos.cancelDepth(); photoPreloads.cancelDepth(); PhotoDepthRuntime.release() }
    @UsedByGodot fun photo_cache_usage(): String {
        val app = activity?.applicationContext ?: return "{}"
        return runCatching {
            val (files, bytes) = PhotoCache.usage(app.cacheDir, "photo")
            val (readingFiles, readingBytes) = PhotoCache.usage(app.cacheDir, "reading")
            val (originalFiles, originalBytes) = photoOriginalsWork.submit(java.util.concurrent.Callable { photoOriginals?.usage() }).get() ?: (0L to 0L)
            JSONObject().put("files", files + readingFiles).put("bytes", bytes + readingBytes)
                .put("reading_files", readingFiles).put("reading_bytes", readingBytes)
                .put("original_files", originalFiles).put("original_bytes", originalBytes).toString()
        }.getOrDefault("{}")
    }
    @UsedByGodot fun clear_photo_cache(): Boolean = clear_photo_originals() and clearPhotoCache(false)
    @UsedByGodot fun clear_photo_originals(): Boolean {
        if (closed.get()) return false
        return runCatching { photoOriginalsWork.execute { runCatching { photoOriginals?.clear() } } }.isSuccess
    }
    @UsedByGodot fun clear_photo_preview_cache(): Boolean = clearPhotoCache(false, "photo")
    @UsedByGodot fun clear_reading_cache(): Boolean = clearPhotoCache(false, "reading")
    @UsedByGodot fun media_server_cache_usage(): String {
        val app = activity?.applicationContext ?: return "{}"
        return runCatching {
            val (files, bytes) = MediaServerPosterCache.usage(app.cacheDir)
            JSONObject().put("files", files).put("bytes", bytes).toString()
        }.getOrDefault("{}")
    }

    @UsedByGodot fun clear_media_server_cache(): Boolean {
        val app = activity?.applicationContext ?: return false
        artworkPlayer.stop()
        return !closed.get() && runCatching { MediaServerPosterCache.clear(app.cacheDir) }.getOrDefault(false)
    }
    /** [leftovers]: only what a previous process left behind, at start; kept depth maps stay. */
    private fun clearPhotoCache(leftovers: Boolean, category: String = ""): Boolean {
        if (closed.get()) return false
        val app = activity?.applicationContext ?: return false
        return runCatching {
            synchronized(PhotoCache.lock) {
                PhotoCache.clear(app.cacheDir, photos.cacheDirectories() + photoPreloads.cacheDirectories() + photoPreviews.cacheDirectories() + comicPages.cacheDirectories() + pipImages.cacheDirectories() + archives.cacheDirectories() + pdfs.cacheDirectories() + readingPages.files(), leftovers, category)
            }
            true
        }.getOrElse { Log.w("QuestPhotoCache", "Photo cache cleanup failed", it); false }
    }
    init {
        DiagnosticRequests.attach(this)
        runCatching { activity?.let(CrashRecords::start) }
    }

    override fun getPluginName() = "QuestPlayer"

    /** Use the engine host's process restart/termination path so XR is created afresh. */
    @UsedByGodot fun finish_app(restart: Boolean) {
        if (!closed.get()) runOnHostThread {
            val host = activity as? GodotHost ?: return@runOnHostThread
            capabilityRefresh.close()
            // Godot can kill this process before onMainDestroy. Give active
            // 115 sessions a chance to relock, without blocking the UI on a network failure.
            val ui = Handler(Looper.getMainLooper())
            val ready = AtomicBoolean()
            val finish = Runnable {
                if (ready.compareAndSet(false, true)) finishAfterAccounts(host, restart)
            }
            ui.postDelayed(finish, 2000L)
            accounts.close { ui.removeCallbacks(finish); ui.post(finish) }
        }
    }

    private fun finishAfterAccounts(host: GodotHost, restart: Boolean) {
        webBrowser.shutdownForAppExit {
            val current = activity
            if (restart && current != null && RelaunchActivity.preferred() && RelaunchActivity.start(current)) {
                // RelaunchActivity kills this process; if it never does, fall back to Godot's restart.
                Handler(Looper.getMainLooper()).postDelayed({ host.onGodotRestartRequested(godot) }, RelaunchActivity.FALLBACK_MS)
            } else if (restart) host.onGodotRestartRequested(godot) else host.onGodotForceQuit(godot)
        }
    }

    /** 0: a normal launch; 1: a hand trial launch whose runtime did not enable the extension; 2: enabled. */
    @UsedByGodot fun hand_trial_state(): Int = runCatching { VideoLayerNative.handTrial() }.getOrDefault(0)

    /** Call right before finish_app(true): that restart, and only that one, tries the runtime's hands. */
    @UsedByGodot fun arm_hand_trial(): Boolean {
        val context = activity?.applicationContext ?: return false
        return HandTrial.arm(context.filesDir, android.os.Process.myUid(), context.packageName, android.os.SystemClock.elapsedRealtime())
    }

    @UsedByGodot fun hand_trial_offered(): Boolean = HandTrial.offered(android.os.Build.MANUFACTURER, android.os.Build.BRAND,
        android.os.Build.VERSION.SDK_INT, runCatching {
            Class.forName("android.os.SystemProperties").getMethod("get", String::class.java).invoke(null, "debug.vrpp.hand_trial") as? String
        }.getOrNull())

    @UsedByGodot fun disarm_hand_trial() { activity?.applicationContext?.let { HandTrial.disarm(it.filesDir) } }

    /** 0: no eye gaze (not PICO OS 6); 1: requested but the runtime did not enable it; 2: on (layer_extensions.cpp). */
    @UsedByGodot fun gaze_pinch_state(): Int = runCatching { VideoLayerNative.gazePinch() }.getOrDefault(0)
    @UsedByGodot fun is_space_pro(): Boolean = UsbClaimPolicy.pico(android.os.Build.MANUFACTURER, android.os.Build.BRAND) &&
        android.os.Build.DEVICE.equals(LayerAlphaPolicy.SPACE_PRO, ignoreCase = true)

    @UsedByGodot fun set_ui_language(choice: String) {
        activity?.applicationContext?.let { UiLanguage.setChoice(it, choice) }
    }

    override fun getPluginSignals() = setOf(
        SignalInfo("capabilities_ready", Int::class.javaObjectType, String::class.java),
        SignalInfo("android_lifecycle", String::class.java),
        SignalInfo("rvm_warmup", String::class.java),
        SignalInfo("diagnostic_log", String::class.java),
        SignalInfo("external_input", String::class.java),
        SignalInfo("pip_image_ready", Int::class.javaObjectType, String::class.java),
        SignalInfo("background_image_ready", Int::class.javaObjectType, String::class.java),
        SignalInfo("photo_ready", Int::class.javaObjectType, String::class.java),
        SignalInfo("background_audio_imported", Int::class.javaObjectType, String::class.java),
        SignalInfo("scene_file_imported", Int::class.javaObjectType, String::class.java),
        SignalInfo("photo_portrait", Int::class.javaObjectType, String::class.java),
        SignalInfo("photo_preload_portrait", Int::class.javaObjectType, String::class.java),
        SignalInfo("photo_preview_ready", Int::class.javaObjectType, String::class.java),
        SignalInfo("comic_page_ready", Int::class.javaObjectType, String::class.java),
        SignalInfo("photo_depth", Int::class.javaObjectType, String::class.java),
        SignalInfo("decor_stereo_ready", Int::class.javaObjectType, String::class.java),
        SignalInfo("photo_scene_depth", Int::class.javaObjectType, String::class.java),
        SignalInfo("photo_preload_depth", Int::class.javaObjectType, String::class.java),
        SignalInfo("photo_depth_refined", Int::class.javaObjectType, String::class.java),
        SignalInfo("media_list", Int::class.javaObjectType, String::class.java),
        SignalInfo("archive_ready", Int::class.javaObjectType, String::class.java),
        SignalInfo("book_ready", Int::class.javaObjectType, String::class.java),
        SignalInfo("book_page", Int::class.javaObjectType, Int::class.javaObjectType, String::class.java),
        SignalInfo("book_found", Int::class.javaObjectType, Int::class.javaObjectType, String::class.java),
        SignalInfo("local_video_selected", String::class.java),
        SignalInfo("local_video_access", Int::class.javaObjectType, String::class.java),
        SignalInfo("media_state", Int::class.javaObjectType, String::class.java),
        SignalInfo("media_format", Int::class.javaObjectType, String::class.java),
        SignalInfo("media_frame", Int::class.javaObjectType, String::class.java),
        SignalInfo("media_codec", Int::class.javaObjectType, String::class.java),
        SignalInfo("media_error", Int::class.javaObjectType, String::class.java),
        SignalInfo("media_released", Int::class.javaObjectType, String::class.java),
        SignalInfo("rvm_benchmark_result", Int::class.javaObjectType, String::class.java),
        SignalInfo("controlled_state", Int::class.javaObjectType, String::class.java),
        SignalInfo("controlled_frame", Int::class.javaObjectType, String::class.java),
        SignalInfo("controlled_rvm_pair", Int::class.javaObjectType, String::class.java),
        SignalInfo("controlled_error", Int::class.javaObjectType, String::class.java),
        SignalInfo("controlled_released", Int::class.javaObjectType, String::class.java),
        SignalInfo("mpv_state", Int::class.javaObjectType, String::class.java),
        SignalInfo("mpv_subtitle_files", Int::class.javaObjectType, String::class.java),
        SignalInfo("mpv_pair_available", Int::class.javaObjectType, String::class.java),
        SignalInfo("mpv_error", Int::class.javaObjectType, String::class.java),
        SignalInfo("mpv_detach", Int::class.javaObjectType, String::class.java),
        SignalInfo("mpv_released", Int::class.javaObjectType, String::class.java),
        SignalInfo("mpv_source_diagnostic", Int::class.javaObjectType, String::class.java),
        SignalInfo("mpv_debug_command", Int::class.javaObjectType, String::class.java),
        SignalInfo("mpv_pixel_mask", Int::class.javaObjectType, String::class.java),
        SignalInfo("mpv_frozen_pair", Int::class.javaObjectType, String::class.java),
    )

    @UsedByGodot fun pick_local_video(): Int {
        if (closed.get()) return -1
        val id = requestId.incrementAndGet()
        runOnHostThread { if (!closed.get()) picker.open(id) }
        return id
    }
    @UsedByGodot fun cancel_local_video_pick(id: Int) { if (!closed.get()) runOnHostThread { picker.cancel(id) } }
    @UsedByGodot fun request_local_video_access(uri: String): Int {
        if (closed.get()) return -1
        val id = requestId.incrementAndGet()
        return if (localAccess.request(id, uri)) id else -1
    }
    @UsedByGodot fun cancel_local_video_access(id: Int) { localAccess.cancel(id) }
    @UsedByGodot fun open_local_video(textureId: Int, uri: String, startMs: Int): Int =
        if (closed.get()) -1 else media.open(textureId, uri, startMs)
    @UsedByGodot fun set_video_playing(id: Int, playing: Boolean) { if (!closed.get()) media.setPlaying(id, playing) }
    @UsedByGodot fun restart_video_at(id: Int, textureId: Int, positionMs: Int): Int =
        if (closed.get()) -1 else media.restart(id, textureId, positionMs)
    @UsedByGodot fun request_video_status(id: Int) { if (!closed.get()) media.requestStatus(id) }
    @UsedByGodot fun close_video(id: Int) { media.close(id) }
    @UsedByGodot fun request_rvm_benchmark(vulkan: Boolean): Int = if (closed.get() || !BuildConfig.INCLUDE_DIAGNOSTIC_MODELS) -1 else rvm.request(vulkan)
    @UsedByGodot fun request_rvm_profile_benchmark(vulkan: Boolean, profile: String): Int =
        if (closed.get() || !BuildConfig.INCLUDE_DIAGNOSTIC_MODELS) -1 else rvm.request(vulkan, profile)
    @UsedByGodot fun open_controlled_video(uri: String, startMs: Int, stereo: Boolean, profile: String): Int =
        if (closed.get()) -1 else controlled.open(uri, startMs, stereo, profile, false)
    @UsedByGodot fun request_controlled_probe(uri: String, startMs: Int, stereo: Boolean, profile: String): Int =
        if (closed.get()) -1 else controlled.open(uri, startMs, stereo, profile, true)
    internal fun requestRvmVideoProbe(uri: String, stereo: Boolean, profile: String, vulkan: Boolean): Int =
        if (closed.get()) -1 else controlled.open(uri, 0, stereo, profile, true, true, vulkan)
    internal fun cancelControlledProbe(id: Int): Int = if (controlled.cancelProbe(id)) id else -1
    @UsedByGodot fun release_controlled_frame(id: Int, token: Long): Boolean =
        !closed.get() && controlled.release(id, token)
    @UsedByGodot fun close_controlled_video(id: Int) { controlled.close(id) }
    @UsedByGodot fun set_controlled_playing(id: Int, playing: Boolean) { if (!closed.get()) controlled.setPlaying(id, playing) }
    @UsedByGodot fun request_controlled_status(id: Int) { if (!closed.get()) controlled.requestStatus(id) }
    /** Headset battery and clock style: {"level": 0..100 or -1, "charging", "plugged", "clock24"}. */
    @UsedByGodot fun device_status(): String {
        val host = activity ?: return "{}"
        val battery = host.getSystemService(BatteryManager::class.java)
        // Read the latest sticky snapshot without subscribing a receiver or requesting permissions.
        val snapshot = runCatching { host.registerReceiver(null, IntentFilter(Intent.ACTION_BATTERY_CHANGED)) }.getOrNull()
        val state = DeviceBatteryStatus.resolve(
            snapshot?.getIntExtra(BatteryManager.EXTRA_LEVEL, -1) ?: -1,
            snapshot?.getIntExtra(BatteryManager.EXTRA_SCALE, -1) ?: -1,
            snapshot?.getIntExtra(BatteryManager.EXTRA_STATUS, BatteryManager.BATTERY_STATUS_UNKNOWN) ?: BatteryManager.BATTERY_STATUS_UNKNOWN,
            snapshot?.getIntExtra(BatteryManager.EXTRA_PLUGGED, -1) ?: -1,
            runCatching { battery?.getIntProperty(BatteryManager.BATTERY_PROPERTY_CAPACITY) ?: -1 }.getOrDefault(-1),
            runCatching { battery?.isCharging ?: false }.getOrDefault(false))
        return JSONObject().put("level", state.level)
            .put("charging", state.charging).put("plugged", state.plugged)
            .put("clock24", DateFormat.is24HourFormat(host)).toString()
    }
    @UsedByGodot fun mpv_supported(): Boolean = !closed.get() && mpv.supported()
    @UsedByGodot fun set_mpv_output_width(width: Int) { if (width in 0..8192) mpv.outputWidthCap = width }
    @UsedByGodot fun set_mpv_memory_saver(enabled: Boolean) { mpv.memorySaver = enabled }
    /** The Dream Pro's sharp display (QiyuSxr, qiyu_sxr.gd). */
    @UsedByGodot fun qiyu_sxr_supported(): Boolean = QiyuSxr.supported()
    @UsedByGodot fun prepare_qiyu_sxr(): Boolean = activity?.let { QiyuSxr.prepare(it) } == true
    @UsedByGodot fun stop_qiyu_sxr() { if (QiyuSxr.ready) QiyuSxr.stop() }
    @UsedByGodot fun draw_qiyu_sxr(eyes: Int, rotation: FloatArray, room: Boolean, color: Boolean): Boolean =
        activity?.let { QiyuSxr.draw(it, eyes, rotation, room, color) } == true
    @UsedByGodot fun qiyu_sxr_room_failed(): Boolean = QiyuSxr.ready && QiyuSxr.roomFailed()

    /** QIYU's VR700 runtime (Dream Pro): the two eye-buffer sync shortcuts from JZW5614's community fork,
     * and normal playback on MPV's RGBA copy instead of the decoder image (MpvVideoBridge.decoderImageOff). */
    @UsedByGodot fun set_vr700_sync(enabled: Boolean) {
        mpv.decoderImageOff = enabled
        runCatching { MpvSourceNative.setAcquireWait(enabled) }
        runCatching { RenderBridgeNative.setOrderedPublication(enabled) }
    }
    /** Diagnostic log: "save", "share", "upload", "stop" or "recent" ([full]: every line, not the compact log);
     * the result arrives as "diagnostic_log". */
    @UsedByGodot fun diagnostic_log(action: String, header: String, full: Boolean) {
        val host = activity ?: return
        if (!closed.get()) DiagnosticLogs.request(host, action,
            header + "\nAirPlay discovery: " + airplayReceiver.discoveryDiagnostics(), full) {
            emitSignal("diagnostic_log", it.toString())
        }
    }
    /** A Godot-side step for the crash ring (stage names and sizes only). */
    @UsedByGodot fun crash_trail(stage: String, detail: String) { CrashTrail.mark(stage.take(40), detail.take(140)) }
    /** Wi-Fi band, negotiated rate and signal as JSON (NetworkLink.kt); "{}" when unreadable. */
    @UsedByGodot fun network_link(): String = runCatching {
        NetworkLink.snapshot(activity ?: return@runCatching "{}").toString()
    }.getOrDefault("{}")
    @UsedByGodot fun network_proxy_settings(): String = NetworkProxy.settings()
    @UsedByGodot fun network_proxy_save(json: String): String =
        if (closed.get()) """{"error":"save"}""" else NetworkProxy.save(json)
    @UsedByGodot fun network_proxy_test(json: String): Int = if (closed.get()) 0 else proxyTest.begin(json)
    /** "host:port" of the saved proxy route [scope] (browser or playback) for [url], or empty to connect directly. */
    @UsedByGodot fun translation_proxy_for(scope: String, url: String): String =
        (if (scope == "browser") NetworkProxy.browser else NetworkProxy.playback).let { policy ->
            if (policy.proxyUrlFor(url).isEmpty()) "" else (if (':' in policy.host) "[${policy.host}]" else policy.host) + ":" + policy.port
        }
    @UsedByGodot fun translation_key_load(): String = activity?.let { TranslationSecret.load(it.applicationContext) } ?: ""
    @UsedByGodot fun translation_key_save(value: String): Boolean =
        !closed.get() && activity?.let { TranslationSecret.save(it.applicationContext, value) } == true
    private val phoneForm = PhoneForm()
    /** A page on this headset's Wi-Fi address for typing settings on a phone; see [PhoneForm]. */
    @UsedByGodot fun phone_form_start(json: String): String =
        if (closed.get()) """{"error":"closed"}""" else runCatching { phoneForm.start(JSONObject(json)).toString() }.getOrDefault("""{"error":"invalid"}""")
    @UsedByGodot fun phone_form_poll(): String = phoneForm.poll().toString()
    @UsedByGodot fun phone_form_stop() { phoneForm.stop() }
    @UsedByGodot fun network_proxy_test_result(id: Int): String = proxyTest.poll(id)
    /** The headset's RAM in MiB (0 if unknown), for the automatic memory mode. */
    @UsedByGodot fun total_memory_mb(): Long = runCatching {
        val manager = activity?.getSystemService(android.content.Context.ACTIVITY_SERVICE) as? android.app.ActivityManager
        val memory = android.app.ActivityManager.MemoryInfo()
        manager?.getMemoryInfo(memory)
        memory.totalMem shr 20
    }.getOrDefault(0L)
    /** Alpha source frame rate; applies to the running Alpha session as well. */
    @UsedByGodot fun set_mpv_alpha_fps(fps: Int): Boolean = !closed.get() && mpv.setAlphaFps(fps)
    /** Alpha mask edge (feather/shrink) as the mask value range mapped to [0, 1]. */
    @UsedByGodot fun set_mpv_alpha_edge(low: Double, high: Double): Boolean = !closed.get() && mpv.setAlphaEdge(low, high)
    @UsedByGodot fun set_mpv_alpha_mask_blend(enabled: Boolean): Boolean { if (closed.get()) return false; mpv.alphaMaskBlend = enabled; return true }
    // Library sources: each returns a request id; the result arrives as media_list(id, json).
    /** Headset storage: path "" lists the volumes, otherwise one folder's subfolders and videos. */
    @UsedByGodot fun media_local_browse(path: String): Int {
        if (closed.get()) return -1
        val id = sources.nextId()
        runOnHostThread { if (!closed.get()) sources.browseLocal(id, path) }
        return id
    }
    /** A file listed by the local media library that internal storage no longer holds. */
    @UsedByGodot fun media_local_library_gone(uri: String): Boolean = !closed.get() && runCatching { sources.libraryFileGone(uri) }.getOrDefault(false)
    @UsedByGodot fun media_list_local(): Int = media_local_browse("")
    @UsedByGodot fun media_subtitle_local_browse(path: String): Int {
        if (closed.get()) return -1
        val id = sources.nextId()
        runOnHostThread { if (!closed.get()) sources.browseLocal(id, path, true) }
        return id
    }
    @UsedByGodot fun media_subtitle_smb_browse(server: String, path: String): Int = if (closed.get()) -1 else sources.smbBrowse(server, path, true)
    @UsedByGodot fun media_subtitle_cloud_page(path: String, offset: Int, refresh: Boolean, order: String, folderId: String): Int =
        if (closed.get()) -1 else sources.cloudBrowse(path, refresh, offset, order, folderId, true)
    /** PICO only: explicitly take a busy USB disk from the system mount, then browse it. */
    @UsedByGodot fun media_local_usb_takeover(path: String): Int {
        if (closed.get() || !path.startsWith("usb://")) return -1
        val id = sources.nextId()
        runOnHostThread { if (!closed.get()) sources.takeoverUsb(id, path) }
        return id
    }
    @UsedByGodot fun media_local_stop_storage(path: String): Int {
        if (closed.get()) return -1
        val id = sources.nextId()
        runOnHostThread { if (!closed.get()) sources.stopLocalStorage(id,path) }
        return id
    }
    // Compatibility alias; never opens an external settings Activity.
    @UsedByGodot fun media_local_storage_settings(path: String): Int = media_local_stop_storage(path)
    @UsedByGodot fun media_local_refresh_storage() { if (!closed.get()) runOnHostThread { sources.refreshLocalStorage() } }
    @UsedByGodot fun media_cloud_browse(path: String, refresh: Boolean): Int = if (closed.get()) -1 else sources.cloudBrowse(path, refresh)
    @UsedByGodot fun media_photo_directory_page(path: String, offset: Int, order: String): Int = if (closed.get()) -1 else sources.photoDirectoryPage(path, offset, order)
    @UsedByGodot fun media_photo_directory_cancel(id: Int) = sources.photoDirectoryCancel(id)
    @UsedByGodot fun media_cloud_page(path: String, offset: Int, refresh: Boolean): Int = if (closed.get()) -1 else sources.cloudBrowse(path, refresh, offset)
    @UsedByGodot fun media_cloud_sorted_page(path: String, offset: Int, refresh: Boolean, order: String): Int = if (closed.get()) -1 else sources.cloudBrowse(path, refresh, offset, order)
    @UsedByGodot fun media_cloud_page_options(path: String, offset: Int, refresh: Boolean, order: String, folderId: String, pageSize: Int, subtitlesOnly: Boolean): Int =
        if (closed.get()) -1 else sources.cloudBrowse(path, refresh, offset, order, folderId, subtitlesOnly, pageSize)
    @UsedByGodot fun media_cloud_directory_page(path: String, offset: Int, refresh: Boolean, order: String, folderId: String): Int = if (closed.get()) -1 else sources.cloudBrowse(path, refresh, offset, order, folderId)
    @UsedByGodot fun media_cloud_search(path: String, query: String, scope: String, kind: String, cursor: String, refresh: Boolean): Int = if (closed.get()) -1 else sources.cloudSearch(path, query, scope, kind, cursor, refresh)
    @UsedByGodot fun media_cloud_search_resolve(path: String, token: String): Int = if (closed.get()) -1 else sources.cloudSearchResolve(path, token)
    @UsedByGodot fun media_clipboard_text(): String = runCatching {
        val host = activity ?: return@runCatching ""
        val clipboard = host.getSystemService(android.content.Context.CLIPBOARD_SERVICE) as android.content.ClipboardManager
        clipboard.primaryClip?.takeIf { it.itemCount > 0 }?.getItemAt(0)?.text?.toString()?.take(4096) ?: ""
    }.getOrDefault("")
    @UsedByGodot fun media_file_management_enabled(enabled: Boolean) { if (!closed.get()) sources.setFileManagement(enabled) }
    @UsedByGodot fun media_file_delete(json: String): Int = if (closed.get()) -1 else sources.deleteFile(json)
    @UsedByGodot fun media_file_move(json: String): Int = if (closed.get()) -1 else sources.moveFile(json)
    @UsedByGodot fun media_file_copy(json: String): Int = if (closed.get()) -1 else sources.copyFile(json)
    @UsedByGodot fun media_file_copy_cancel(id: Int) { if (!closed.get()) sources.cancelCopy(id) }
    @UsedByGodot fun media_file_rename_prepare(json: String): Int = if (closed.get()) -1 else sources.renameFile(json, true)
    @UsedByGodot fun media_file_rename(json: String): Int = if (closed.get()) -1 else sources.renameFile(json, false)
    @UsedByGodot fun media_file_delete_prepare(json: String): Int = if (closed.get()) -1 else sources.deleteFile(json, prepare = true)
    @UsedByGodot fun media_file_delete_status(json: String): Int = if (closed.get()) -1 else sources.deleteFile(json, true)
    /** Which of several files of one name the viewer chose: their addresses are the same. Called before the film is opened. */
    @UsedByGodot fun media_cloud_choose(uri: String, objectId: String) { if (!closed.get()) CloudLibrary.choose(uri, objectId) }
    @UsedByGodot fun media_cloud_cancel(id: Int) { if (!closed.get()) sources.cloudCancel(id) }
    @UsedByGodot fun account_open(kind: String, provider: String, id: String, json: String): Int = if (closed.get()) -1 else accounts.open(kind, provider, id, json)
    @UsedByGodot fun account_list(kind: String): String = if (closed.get()) "null" else accounts.accounts(kind)
    @UsedByGodot fun account_snapshot(id: Int): String = if (closed.get()) "{}" else accounts.snapshot(id)
    @UsedByGodot fun account_input_draft(id: Int, field: String): String = if (closed.get()) "" else accounts.inputDraft(id, field)
    @UsedByGodot fun account_input(id: Int, field: String, action: String, text: String) { if (!closed.get()) accounts.input(id, field, action, text) }
    @UsedByGodot fun account_action(id: Int, action: String, json: String) { if (!closed.get()) accounts.action(id, action, json) }
    @UsedByGodot fun account_hidden115_active(id: String): Boolean = !closed.get() && accounts.hiddenActive(id)
    @UsedByGodot fun account_cancel(id: Int) { accounts.cancel(id) }
    @UsedByGodot fun license_text(id: String): String = activity?.applicationContext?.let { LicenseCatalog.text(it, id) } ?: ""
    @UsedByGodot fun account_web_frame(id: Int): ByteArray = if (closed.get()) ByteArray(0) else accounts.webFrame(id)
    @UsedByGodot fun account_web_action(id: Int, action: String, x: Float, y: Float, text: String) { if (!closed.get()) accounts.webAction(id, action, x, y, text) }
    @UsedByGodot fun media_cloud_remove(id: String): Int = if (closed.get()) -1 else sources.cloudRemove(id)
    private val artworkPlayer = MediaArtworkPlayer()
    @UsedByGodot fun media_artwork_start(path: String, edge: Int): Int {
        val app = activity?.applicationContext ?: return 0
        PhotoMemory.attach(app)
        return artworkPlayer.start(app.cacheDir, path, edge)
    }
    @UsedByGodot fun media_artwork_frame(id: Int): String = artworkPlayer.poll(id)
    @UsedByGodot fun media_artwork_pixels(id: Int, token: Long): ByteArray = artworkPlayer.pixels(id, token)
    @UsedByGodot fun media_artwork_upload(id: Int, token: Long, texture: Int): Boolean = artworkPlayer.upload(id, token, texture)
    @UsedByGodot fun media_artwork_stop(id: Int) = artworkPlayer.stop(id)
    @UsedByGodot fun media_server_request(json: String): Int = if (closed.get()) -1 else sources.serverRequest(json)
    @UsedByGodot fun media_server_cancel(id: Int) { sources.serverCancel(id) }
    @UsedByGodot fun media_server_playback(json: String) { if (!closed.get()) sources.serverPlayback(json) }
    @UsedByGodot fun set_media_server_report_interval(intervalMs: Int) { if (!closed.get()) sources.serverPlaybackReportInterval(intervalMs) }
    /** Opens the system "All files access" page (folders beyond media ones, files beside videos). */
    @UsedByGodot fun media_local_grant_all_files() { if (!closed.get()) runOnHostThread { sources.grantAllFiles() } }
    @UsedByGodot fun media_local_grant_directory(path: String) { if (!closed.get()) runOnHostThread { sources.grantLocalDirectory(path) } }
    @UsedByGodot fun media_dlna_discover(): Int = if (closed.get()) -1 else sources.dlnaDiscover()
    @UsedByGodot fun media_dlna_servers(): Int = if (closed.get()) -1 else sources.dlnaServers()
    @UsedByGodot fun media_dlna_save(json: String): Int = if (closed.get()) -1 else sources.dlnaSave(json)
    @UsedByGodot fun media_dlna_remove(id: String): Int = if (closed.get()) -1 else sources.dlnaRemove(id)
    @UsedByGodot fun media_dlna_browse(server: String, objectId: String): Int = if (closed.get()) -1 else sources.dlnaBrowse(server, objectId)
    @UsedByGodot fun media_smb_servers(): Int = if (closed.get()) -1 else sources.smbServers()
    @UsedByGodot fun media_smb_discover(): Int = if (closed.get()) -1 else sources.smbDiscover()
    /** {id?, name, host, domain, user, password}; an empty password keeps the saved one. */
    @UsedByGodot fun media_smb_save(json: String): Int = if (closed.get()) -1 else sources.smbSave(json)
    @UsedByGodot fun media_smb_connect(json: String): Int = if (closed.get()) -1 else sources.smbConnect(json)
    @UsedByGodot fun media_smb_cancel_browse() { if (!closed.get()) sources.smbCancelBrowse() }
    @UsedByGodot fun media_smb_remove(id: String): Int = if (closed.get()) -1 else sources.smbRemove(id)
    @UsedByGodot fun media_smb_browse(server: String, path: String): Int = if (closed.get()) -1 else sources.smbBrowse(server, path)
    /** Background OpenCL compile/tune for an Alpha profile; progress via "rvm_warmup". */
    @UsedByGodot fun warm_rvm(profile: String) {
        val host = activity ?: return
        // A CPU model has nothing to compile.
        if (!closed.get() && RvmNative.cpuThreads() == 0) RvmWarmup.schedule(host, profile, RvmWarmup.selected) { emitSignal("rvm_warmup", it.toString()) }
    }
    /** The selected model's kernels for [profile] are compiled; otherwise Alpha waits ~40 s for warm_rvm. */
    @UsedByGodot fun rvm_profile_ready(profile: String): Boolean {
        val host = activity ?: return false
        return !closed.get() && (RvmNative.cpuThreads() > 0 || RvmWarmup.ready(host, profile, RvmWarmup.selected))
    }
    /** AI precision: FP32 for AI passthrough and photo portraits started afterwards (slower than FP16). */
    @UsedByGodot fun set_rvm_fp32(enabled: Boolean) { RvmNative.fp32 = enabled }
    /** Video 2D->3D view: "fill" (forward warp with hole fill) or "stretch" (the shader's gather warp). */
    @UsedByGodot fun set_depth_render_mode(mode: String): Boolean {
        if (mode != "fill" && mode != "stretch") return false
        MpvVideoBridge.depthStretch = mode == "stretch"
        return true
    }
    /** Export target from XRDisplay. The generic OpenXR package keeps its own display policy. */
    @UsedByGodot fun set_depth_layer_platform(platform: String) { mpv.depthLayerPlatform = platform }
    /** Video 2D->3D steady edges (with edge stretching): depth contours follow the picture's own. */
    @UsedByGodot fun set_depth_edge_steady(enabled: Boolean) { mpv.setDepthSteady(enabled); WebBrowserDepthBridge.steadyChanged() }
    @UsedByGodot fun set_depth_edge_fade(enabled: Boolean) { mpv.setDepthFade(enabled); WebBrowserDepthBridge.steadyChanged() }
    /** The "3D shift" setting: 0 both eyes, 1 the left alone, 2 the right alone. Web pages and scene pictures follow it
     * here; films and photos are told by their displays, which may show them flipped. */
    @UsedByGodot fun set_depth_eyes(mode: Int) { MpvVideoBridge.depthEyes = mode.coerceIn(0, 2); WebBrowserDepthBridge.steadyChanged() }
    /** Video 2D->3D "4K full resolution": pairs up to 3840 wide an eye; playing videos follow from their next frame. */
    @UsedByGodot fun set_depth_full_size(enabled: Boolean) { MpvVideoBridge.depthFullSize = enabled }
    @UsedByGodot fun set_depth_motion(mode: Int) { MpvVideoBridge.depthMotion = mode.coerceIn(0, 3) }
    /** The headset whose 2D->3D depth model stays on the GPU without a choice of the user's: PICO Space Pro
     * (user decision, 2026-12-10). Every other one defaults to CPU threads (depth_backend.gd). */
    @UsedByGodot fun depth_gpu_default(): Boolean = is_space_pro()
    /** Where the 2D->3D depth model runs (depth_backend.gd): CPU threads with the smaller graph, or the GPU.
     * Video, web and animated-picture sessions started afterwards use it; a running one keeps its own. */
    @UsedByGodot fun set_depth_backend(cpu: Boolean) {
        if (DepthNative.cpu != cpu) android.util.Log.i("QuestDepth", "video depth backend ${if (cpu) "cpu" else "gpu"}")
        DepthNative.cpu = cpu
    }
    /** Which 2D->3D depth model (depth_model.gd): the project's own, or ZipDepth. As [set_depth_backend]: sessions
     * started afterwards use it. */
    @UsedByGodot fun set_depth_model(own: Boolean) {
        if (DepthNative.own != own) android.util.Log.i("QuestDepth", "video depth model ${if (own) "thru3d" else "zipdepth"}")
        DepthNative.own = own
    }
    /** Where the matting model of AI portrait passthrough runs (matte_backend.gd): CPU threads, or the GPU.
     * Video and web sessions started afterwards use it; a running one keeps its own. */
    @UsedByGodot fun set_matte_backend(cpu: Boolean) {
        if (RvmNative.cpu != cpu) android.util.Log.i("QuestRvm", "matting backend ${if (cpu) "cpu" else "gpu"}")
        RvmNative.cpu = cpu
    }
    @UsedByGodot fun set_depth_text_protection(enabled: Boolean) { mpv.setTextProtection(enabled) }
    /** "fast" (default), "lite" (the single-frame net, matte_model.gd) or "quality"; Alpha sessions opened
     * afterwards use it, on the GPU or CPU threads. */
    @UsedByGodot fun set_rvm_model(model: String): Boolean {
        if (model !in RvmWarmup.models || RvmNative.unavailable != null) return false
        RvmNative.selectGpuModel(model); RvmWarmup.selected = model
        return true
    }
    /** depth: realtime 2D->3D (mono sources only, never with alpha). */
    /** topBottom: a stereo source with the views above each other (top = left eye) instead of side by side. */
    @UsedByGodot fun open_mpv_video(uri: String, startMs: Int, stereo: Boolean, profile: String, alpha: Boolean, vulkan: Boolean,
                                    depth: Boolean, topBottom: Boolean, exactSeek: Boolean): Int {
        val interleave = videoInterleaveCompat
        videoInterleaveCompat = false
        val title = discTitle
        discTitle = -1
        val alternating = videoFrameSequential
        videoFrameSequential = false
        val software = videoSoftwareDecode
        videoSoftwareDecode = false
        val silent = videoSilentOutput
        videoSilentOutput = false
        return if (closed.get()) -1 else mpv.open(uri, startMs, stereo, profile, alpha, vulkan,
            hardware = !software, depth = depth, topBottom = topBottom,
            exactSeek = exactSeek, layer = videoLayer, networkInterleaveCompat = interleave, discPlaylist = title,
            frameSequential = alternating, silent = silent)
    }
    /** The next open only: decode on the CPU. Godot asks after the hardware decoder froze twice at one spot. */
    @Volatile private var videoSoftwareDecode = false
    @UsedByGodot fun set_mpv_software_decode(enabled: Boolean) { videoSoftwareDecode = enabled }
    /** The next open only: no sound output. Godot asks after the sound clock stood still with the picture. */
    @Volatile private var videoSilentOutput = false
    @UsedByGodot fun set_mpv_silent_output(enabled: Boolean) { videoSilentOutput = enabled }
    @UsedByGodot fun probe_sound_output(id: Int) = mpv.probeSoundOutput(id)
    /** The next open only: the file's frames alternate eyes (frame-sequential 3D). The source pairs
     * them into full side by side, or plays the file as it always did when it cannot. */
    @Volatile private var videoFrameSequential = false
    /** Per-file memory: this file's video is multi-layer HEVC on the two-view hardware decoder, so a
     * layer session starts with the layer copy that draws both views. */
    @UsedByGodot fun set_mpv_multiview(uri: String) { if (!closed.get()) mpv.rememberMultiview(uri) }
    /** Insta360 recordings: the picture held still by the camera's recorded attitude. */
    @UsedByGodot fun set_mpv_insv_output_width(width: Int) { if (width in 0..8192) mpv.insvWidthCap = width }
    /** A fisheye film on the layer: layout, half-width eyes, fov degrees, span across and down (radians), pixels
     * a degree; empty for every other picture. At once for the playing film, and for the next open. */
    @UsedByGodot fun set_mpv_layer_lens(values: FloatArray) {
        if (values.isNotEmpty() && (values.size != 6 || values.any { !it.isFinite() } || values[3] <= 0f || values[4] <= 0f || values[5] <= 0f)) return
        mpv.layerLens = values.takeIf { it.isNotEmpty() }?.copyOf()
    }
    @UsedByGodot fun set_mpv_insv_steady(enabled: Boolean) { mpv.insvSteady = enabled }
    @UsedByGodot fun set_mpv_frame_sequential(enabled: Boolean) { videoFrameSequential = enabled }
    @Volatile private var discTitle = -1
    /** One next open only: the Blu-ray playlist to play; -1 plays the longest title, -2 the disc's HDMV menu. */
    @UsedByGodot fun set_mpv_disc_title(playlist: Int): Boolean {
        if (playlist !in -2..99999) return false
        discTitle = playlist
        return true
    }
    /** JSON with the opened disc's titles and the playing playlist; empty for other media. */
    @UsedByGodot fun mpv_disc_titles(id: Int): String = if (closed.get()) "" else mpv.discTitles(id)
    @UsedByGodot fun mpv_share_url(id: Int): String = if (closed.get()) "" else mpv.shareUrl(id)
    /** The HDMV menu session's navigation state JSON. */
    @UsedByGodot fun mpv_disc_menu_state(): String = if (closed.get()) "{\"active\":false}" else MpvSourceNative.discMenuState()
    /** 24 bytes of little-endian int32 x, y, w, h, plane w, plane h, then premultiplied RGBA w*h; empty when unchanged. */
    @UsedByGodot fun mpv_disc_menu_overlay(version: Long): ByteArray {
        if (closed.get()) return ByteArray(0)
        val rect = IntArray(6)
        val pixels = runCatching { MpvSourceNative.discMenuOverlay(version, rect) }.getOrNull() ?: return ByteArray(0)
        if (rect[4] <= 0) return ByteArray(0)
        val header = java.nio.ByteBuffer.allocate(24).order(java.nio.ByteOrder.LITTLE_ENDIAN)
        rect.forEach { header.putInt(it) }
        return header.array() + pixels
    }
    /** Pointer and key input for the HDMV menu session (MpvSourceNative.discMenuInput). */
    @UsedByGodot fun mpv_disc_menu_input(kind: Int, x: Int, y: Int): Int = if (closed.get()) -1 else MpvSourceNative.discMenuInput(kind, x, y)
    @Volatile private var videoInterleaveCompat = false
    /** One next open only; Godot sends this after structural confirmation for the current source. */
    @UsedByGodot fun set_mpv_interleave_compat(enabled: Boolean) { videoInterleaveCompat = enabled; mpv.setInterleaveReopen(enabled) }
    /** The next open decodes into the compositor video layer (normal playback only). */
    @Volatile private var videoLayer = false
    @UsedByGodot fun set_mpv_video_layer(enabled: Boolean) { videoLayer = enabled }
    /** Godot's OpenXR handles (OpenXRAPIExtension); false when Android-surface swapchains are unavailable. */
    @UsedByGodot fun bind_video_layer(instance: Long, session: Long, getProcAddr: Long, playSpace: Long): Boolean =
        VideoLayerNative.bindSession(instance, session, getProcAddr, playSpace)
    /** YVR only (yvr_vr_layer.gd): the next video Surface with this many array layers, 0 as the specification has it. */
    @UsedByGodot fun set_video_surface_layers(layers: Int) { runCatching { VideoLayerNative.setSurfaceArrayLayers(layers) } }
    @UsedByGodot fun set_video_layers(count: Int, values: FloatArray): Boolean =
        runCatching { VideoLayerNative.setLayers(count, values) }.getOrDefault(false)
    // Picture layer: called on Godot's render thread (its GL context is current there).
    /** Picture swapchains by slot: 0 photos and 2D->3D pairs, 1 subtitles, 2 the photo magnifier. */
    @UsedByGodot fun create_layer_image(slot: Int, width: Int, height: Int, levels: Int, isStatic: Boolean): Boolean =
        runCatching { VideoLayerNative.createImage(slot, width, height, levels, isStatic) }.getOrDefault(false)
    @UsedByGodot fun destroy_layer_image(slot: Int) { runCatching { VideoLayerNative.destroyImage(slot) } }
    /** The picture filled ahead in one slot for the one shown in the other. Submit the layers again in the same frame. */
    @UsedByGodot fun swap_layer_images(first: Int, second: Int): Boolean =
        runCatching { VideoLayerNative.swapImages(first, second) }.getOrDefault(false)
    @UsedByGodot fun acquire_layer_image(slot: Int): Int = runCatching { VideoLayerNative.acquireImage(slot) }.getOrDefault(0)
    @UsedByGodot fun upload_layer_rows(slot: Int, y: Int, rows: Int, pixels: ByteArray, channels: Int): Boolean =
        runCatching { VideoLayerNative.uploadRows(slot, y, rows, pixels, channels) }.getOrDefault(false)
    @UsedByGodot fun copy_layer_texture(slot: Int, texture: Int): Boolean = runCatching { VideoLayerNative.copyTexture(slot, texture) }.getOrDefault(false)
    /** A photo's stereo pair straight from the GPU into the acquired layer image, in one copy. False when
     * the pair is no longer kept: the caller uploads its CPU image instead. */
    @UsedByGodot fun copy_photo_pair_to_layer(slot: Int, token: Int): Boolean = runCatching {
        val texture = RenderBridgeNative.photoPairBegin(token)
        if (texture == 0) return@runCatching false
        try { VideoLayerNative.copyTexture(slot, texture) } finally { RenderBridgeNative.photoPairEnd(token) }
    }.getOrDefault(false)
    /** Picture quality mode for a software-decoded frame: see [VideoLayerNative.enhanceTexture]. An empty
     * [grade] leaves the colours as they are. */
    @UsedByGodot fun enhance_layer_texture(slot: Int, texture: Int, sourceWidth: Int, sourceHeight: Int, eyesAcross: Int, eyesDown: Int,
                                           sharpen: Float, grade: FloatArray, denoiseStep: Float, denoiseTolerance: Float): Boolean =
        runCatching { VideoLayerNative.enhanceTexture(slot, texture, sourceWidth, sourceHeight, eyesAcross, eyesDown, sharpen,
            grade.takeIf { it.size >= 11 }, denoiseStep, denoiseTolerance) }.getOrDefault(false)
    /** [enhance_layer_texture] with Anime4K: [plugin] holds its mode, tier and doublings (see
     * [VideoLayerNative.enhanceTexturePlugin]); [frame] names the frame, whose result is kept (-1: none). */
    @UsedByGodot fun enhance_layer_texture_plugin(slot: Int, texture: Int, sourceWidth: Int, sourceHeight: Int, eyesAcross: Int, eyesDown: Int,
                                                  sharpen: Float, grade: FloatArray, denoiseStep: Float, denoiseTolerance: Float,
                                                  plugin: FloatArray, frame: Long): Boolean =
        runCatching { VideoLayerNative.enhanceTexturePlugin(slot, texture, sourceWidth, sourceHeight, eyesAcross, eyesDown, sharpen,
            grade.takeIf { it.size >= 11 }, denoiseStep, denoiseTolerance, plugin.takeIf { it.size >= 3 }, frame) }.getOrDefault(false)
    /** Anime4K could not run on the picture layer's GL. */
    @UsedByGodot fun anime4k_picture_refused(): Boolean = runCatching { VideoLayerNative.anime4kPictureRefused() }.getOrDefault(false)
    /** The picture layer's last frame went without Anime4K while its networks are being linked: draw it again. */
    @UsedByGodot fun anime4k_picture_pending(): Boolean = runCatching { VideoLayerNative.anime4kPicturePending() }.getOrDefault(false)
    /** MPV already tone-mapped this flat frame. Keep motion and sharpening continuous across its centre. */
    @UsedByGodot fun interpolate_frame_push(texture: Int, width: Int, height: Int, id: Long, before: Long, direct: Boolean,
                                           sharpen: Float, grade: FloatArray, denoiseStep: Float, denoiseTolerance: Float): Boolean =
        runCatching {
            if (direct) VideoLayerNative.interpPairPushEnhanced(texture, width, height, id, before, sharpen,
                grade.takeIf { it.size >= 11 }, denoiseStep, denoiseTolerance, eyes = 1)
            else VideoLayerNative.interpPairPush(texture, width, height, id, before, eyes = 1)
        }.getOrDefault(false)
    /** Frame interpolation for 2D->3D's stereo pairs on the picture layer: see [VideoLayerNative.interpPairPush]
     * and [VideoLayerNative.interpPairDrawPhase]. An empty [grade] leaves the colours as they are. */
    @UsedByGodot fun interpolate_pair_push(texture: Int, width: Int, height: Int, id: Long, before: Long): Boolean =
        runCatching { VideoLayerNative.interpPairPush(texture, width, height, id, before) }.getOrDefault(false)
    @UsedByGodot fun interpolate_pair_draw(slot: Int, before: Long, after: Long, phase: Float, sourceWidth: Int, sourceHeight: Int,
                                           sharpen: Float, grade: FloatArray, denoiseStep: Float, denoiseTolerance: Float): Boolean =
        interpolate_pair_draw_phase(slot, before, after, phase, sourceWidth, sourceHeight, sharpen, grade, denoiseStep, denoiseTolerance) >= 0f
    @UsedByGodot fun interpolate_pair_draw_phase(slot: Int, before: Long, after: Long, phase: Float, sourceWidth: Int, sourceHeight: Int,
                                                 sharpen: Float, grade: FloatArray, denoiseStep: Float, denoiseTolerance: Float): Float =
        runCatching { VideoLayerNative.interpPairDrawPhase(slot, before, after, phase, sourceWidth, sourceHeight, sharpen,
            grade.takeIf { it.size >= 11 }, denoiseStep, denoiseTolerance) }.getOrDefault(-1f)
    /** The same for pairs shown at their own size: see [VideoLayerNative.interpPairPushEnhanced]. */
    @UsedByGodot fun interpolate_pair_push_enhanced(texture: Int, width: Int, height: Int, id: Long, before: Long,
                                                    sharpen: Float, grade: FloatArray, denoiseStep: Float, denoiseTolerance: Float): Boolean =
        runCatching { VideoLayerNative.interpPairPushEnhanced(texture, width, height, id, before, sharpen,
            grade.takeIf { it.size >= 11 }, denoiseStep, denoiseTolerance) }.getOrDefault(false)
    @UsedByGodot fun interpolate_pair_show(slot: Int, before: Long, after: Long, phase: Float): Boolean =
        interpolate_pair_show_phase(slot, before, after, phase) >= 0f
    @UsedByGodot fun interpolate_pair_show_phase(slot: Int, before: Long, after: Long, phase: Float): Float =
        runCatching { VideoLayerNative.interpPairShowPhase(slot, before, after, phase) }.getOrDefault(-1f)
    @UsedByGodot fun interpolate_pair_release() { runCatching { VideoLayerNative.interpPairRelease() } }
    /** How much later than they arrive interpolated pictures show (ms; 0: as they come): MPV delays the
     * audio as long. */
    @UsedByGodot fun set_mpv_pair_delay(id: Int, ms: Double): Boolean = !closed.get() && mpv.setPairDelay(id, ms)
    @UsedByGodot fun video_layer_limits(): String = runCatching { VideoLayerNative.compositorLimits() }.getOrDefault("0 0 0")
    @UsedByGodot fun pip_compositor_metrics(): String = runCatching { VideoLayerNative.pipMetrics() }.getOrDefault("0 0 0 0 0")
    @UsedByGodot fun pip_compositor_samples(request: Boolean): String =
        if (BuildConfig.DEBUG) runCatching { VideoLayerNative.pipSamples(request) }.getOrDefault("") else ""
    @UsedByGodot fun pip_main_samples(request: Boolean): String =
        if (BuildConfig.DEBUG) runCatching { VideoLayerNative.pipMainSamples(request) }.getOrDefault("") else ""
    @UsedByGodot fun render_pip_atlas(slot: Int, color: Int, external: Boolean, mask: Int, active: Int, eyes: Int,
                                      common: FloatArray, windows: FloatArray): Boolean =
        runCatching { VideoLayerNative.renderPip(slot, color, external, mask, active, eyes, common, windows) }.getOrDefault(false)
    @UsedByGodot fun render_pip_feather_mask(slot: Int, feathers: FloatArray): Boolean =
        runCatching { VideoLayerNative.renderPipFeatherMask(slot, feathers) }.getOrDefault(false)
    @UsedByGodot fun remap_layer_fisheye(slot: Int, texture: Int, external: Boolean, params: FloatArray): Boolean =
        runCatching { VideoLayerNative.remapFisheye(slot, texture, external, params) }.getOrDefault(false)
    /** ChromaKey passthrough into [slot]: see [VideoLayerNative.drawChroma]. */
    @UsedByGodot fun draw_layer_chroma(slot: Int, texture: Int, external: Boolean, params: FloatArray, grade: FloatArray): Boolean =
        runCatching { VideoLayerNative.drawChroma(slot, texture, external, params, grade.takeIf { it.size >= 11 }) }.getOrDefault(false)
    /** Picture quality mode for a frame shown in the eye buffers: see [VideoLayerNative.enhanceFrameTexture]. */
    @UsedByGodot fun enhance_frame_texture(texture: Int, external: Boolean, sourceWidth: Int, sourceHeight: Int, scaleX: Float, scaleY: Float,
                                           width: Int, height: Int, eyesAcross: Int, eyesDown: Int, sharpen: Float, denoiseStep: Float,
                                           denoiseTolerance: Float): Int =
        runCatching { VideoLayerNative.enhanceFrameTexture(texture, external, sourceWidth, sourceHeight, scaleX, scaleY, width, height,
            eyesAcross, eyesDown, sharpen, denoiseStep, denoiseTolerance) }.getOrDefault(0)
    /** The fisheye remap with picture quality mode: see [VideoLayerNative.enhanceFisheye]. */
    @UsedByGodot fun enhance_layer_fisheye(slot: Int, texture: Int, external: Boolean, params: FloatArray, look: FloatArray): Boolean =
        runCatching { VideoLayerNative.enhanceFisheye(slot, texture, external, params, look) }.getOrDefault(false)
    /** Debug builds only: reads back the next remapped fisheye picture (every [step]th pixel). */
    @UsedByGodot fun request_fisheye_readback(step: Int) { if (BuildConfig.DEBUG) runCatching { VideoLayerNative.requestFisheyeReadback(step) } }
    @UsedByGodot fun take_fisheye_readback(): ByteArray =
        if (BuildConfig.DEBUG) runCatching { VideoLayerNative.takeFisheyeReadback() }.getOrDefault(ByteArray(0)) else ByteArray(0)
    @UsedByGodot fun copy_layer_band(slot: Int, texture: Int, y: Int, rows: Int): Boolean =
        runCatching { VideoLayerNative.copyBand(slot, texture, y, rows) }.getOrDefault(false)
    /** Whether Alpha may keep the compositor layer (see [LayerAlphaPolicy]; debug builds compare the two
     * with the debug.vrpp.layer.alpha property), and the mask's "masks width height". */
    @UsedByGodot fun video_layer_alpha(): Boolean = LayerAlphaPolicy.allowed()
    /** Off the mask layer, Alpha takes its own compositor picture rather than the eye buffers. */
    @UsedByGodot fun video_alpha_picture(): Boolean = LayerAlphaPolicy.picture()
    @UsedByGodot fun video_layer_mask(): String = MpvVideoBridge.layerMask
    @UsedByGodot fun copy_layer_band_masked(slot: Int, color: Int, mask: Int, y: Int, rows: Int): Boolean =
        runCatching { VideoLayerNative.copyBandMasked(slot, color, mask, y, rows) }.getOrDefault(false)
    @UsedByGodot fun release_layer_image(slot: Int, mipmaps: Boolean): Boolean =
        runCatching { VideoLayerNative.releaseImage(slot, mipmaps) }.getOrDefault(false)
    @UsedByGodot fun video_layer_color_scale_bias(): Boolean = runCatching { VideoLayerNative.colorScaleBias() }.getOrDefault(false)
    @UsedByGodot fun capture_probe_start() { activity?.let { CaptureProbe.install(it) } }
    /** 1 when Godot's GL context lists the extension, 0 when not, -1 before the context was seen. */
    @UsedByGodot fun gl_extension(name: String): Int = runCatching {
        val extensions = JSONObject(graphicsSnapshot).optJSONArray("extensions") ?: return -1
        if ((0 until extensions.length()).any { extensions.optString(it) == name }) 1 else 0
    }.getOrDefault(-1)
    @UsedByGodot fun video_layer_qiyu_passthrough(): Boolean = runCatching { VideoLayerNative.qiyuPassthrough() }.getOrDefault(false)
    @UsedByGodot fun video_layer_qiyu_passthrough_layer(enabled: Boolean): Long =
        runCatching { VideoLayerNative.qiyuPassthroughLayer(enabled) }.getOrDefault(0L)
    @UsedByGodot fun video_layer_runtime_extensions(): String = runCatching { VideoLayerNative.runtimeExtensions() }.getOrDefault("")
    @UsedByGodot fun video_layer_count(): Int = runCatching { VideoLayerNative.layerCount() }.getOrDefault(0)
    @UsedByGodot fun video_layer_address(index: Int): Long = runCatching { VideoLayerNative.layerAddress(index) }.getOrDefault(0L)
    @UsedByGodot fun revise_mpv_video(id: Int, stereo: Boolean, alpha: Boolean, profile: String, positionMs: Int, depth: Boolean,
                                      topBottom: Boolean, exactSeek: Boolean, forwardKeyframe: Boolean): Int =
        if (closed.get()) -1 else mpv.revise(id, stereo, alpha, profile, positionMs, depth, topBottom, exactSeek, forwardKeyframe)
    /** Background OpenCL compile of the 2D->3D depth model; progress via "rvm_warmup" (profile_key "depth"). */
    @UsedByGodot fun warm_depth() {
        val host = activity ?: return
        if (!closed.get()) DepthWarmup.schedule(host) { emitSignal("rvm_warmup", it.toString()) }
    }
    @UsedByGodot fun depth_ready(): Boolean {
        val host = activity ?: return false
        return !closed.get() && runCatching { DepthWarmup.ready(host) }.getOrDefault(false)
    }
    @UsedByGodot fun set_mpv_playing(id: Int, playing: Boolean) { if (!closed.get()) mpv.setPlaying(id, playing) }
    /** The paused video's next frame, decoded on from the one shown (no seek). False: nothing was started. */
    @UsedByGodot fun step_mpv_frame(id: Int): Boolean = !closed.get() && mpv.stepFrame(id)
    /** 1: play the film backwards from [positionMs] (-1: the picture on show); 2: pause or go on; 3: from another position. */
    @UsedByGodot fun mpv_reverse(id: Int, command: Int, positionMs: Int, playing: Boolean): Boolean = !closed.get() && mpv.reverse(id, command, positionMs, playing)
    @UsedByGodot fun mpv_reverse_state(id: Int): IntArray = if (closed.get()) IntArray(0) else mpv.reverseState(id)
    @UsedByGodot fun set_mpv_listening(id: Int,json: String): Boolean = !closed.get() && mpv.setListening(id,json)
    @UsedByGodot fun discard_listening_cache(id: Int): Boolean = !closed.get() && mpv.discardListeningCache(id)
    @UsedByGodot fun get_mpv_listening(id: Int): String = if(closed.get()) "{}" else mpv.listeningStatus(id)
    @UsedByGodot fun listening_ready(id: Int,epoch: Long) {if(!closed.get())mpv.listeningReady(id,epoch)}
    private val listeningTasks by lazy { ListeningTasks({activity?.applicationContext},sources::capturePlayable,
        sources::retainListening,mpv::listeningSharedPath,sources::releaseMediaStream,sources::prepareListening,
        sources::listeningInput,sources::retainListeningAudio,sources::subtitleTarget) }
    @UsedByGodot fun listening_model_directory(): String =
        activity?.filesDir?.let { ListeningModels.directory(it).absolutePath }.orEmpty()
    /** Where Godot puts the reading voice's downloads (narration_models.gd), beside the saved voices. */
    @UsedByGodot fun narration_model_directory(): String =
        activity?.filesDir?.let { java.io.File(it, "narration").absolutePath }.orEmpty()
    /** Speech recognition on the viewer's own computer (RemoteListening): where it is, without its key. */
    @UsedByGodot fun listening_service_state(): String =
        activity?.let { RemoteListeningClient.state(it.applicationContext).toString() } ?: "{}"
    /** {"base","model","key"}; empty forgets the computer. */
    @UsedByGodot fun listening_service_save(json: String): Boolean =
        !closed.get() && activity?.let { RemoteListeningClient.save(it.applicationContext, json) } == true
    /** Sends one recorded sentence there; 0 when it could not start. */
    @UsedByGodot fun listening_service_test(json: String): Int = if (closed.get()) 0 else runCatching {
        val app = activity!!.applicationContext
        RemoteListeningClient.test(app, json, app.assets.open("listening/test.wav").use { it.readBytes() }, "en")
    }.getOrDefault(0)
    @UsedByGodot fun listening_service_test_result(id: Int): String = RemoteListeningClient.tested(id).toString()
    @UsedByGodot fun listening_service_test_stop() { RemoteListeningClient.stopTest() }
    @UsedByGodot fun subtitle_tasks_request(json: String): Boolean = !closed.get() && runCatching {
        val request=JSONObject(json)
        if(request.optString("operation")=="enqueue") {
            val spec=mpv.listeningTask(request.getInt("session_id"),request) ?: return@runCatching false
            val app=activity?.applicationContext ?: return@runCatching false
            listeningTasks.enqueue(spec.copy(model=ListeningModels.identity(app,spec.backend,spec.language)))
        } else if(request.optString("operation")=="enqueue_uri") {
            // A film that is not open: read its length and audio track without playing it.
            val app=activity?.applicationContext ?: return@runCatching false
            listeningTasks.enqueueFile(request,{path->
                val job=VoiceCloneNative.createJob()
                try{JSONObject(VoiceCloneNative.probe(job,path,MpvTlsTrust.forInput(app,path),false,-1))} finally{VoiceCloneNative.cancelJob(job)}
            },{backend,language->ListeningModels.identity(app,backend,language)})
        } else listeningTasks.command(if(request.optString("operation")=="context")mpv.listeningTaskContext(request) else request)
    }.getOrDefault(false)
    @UsedByGodot fun subtitle_tasks_status(): String = if(closed.get()) "{}" else listeningTasks.status()
    @UsedByGodot fun subtitle_translation_work(): String = if(closed.get()) "{}" else listeningTasks.translationWork()
    @UsedByGodot fun subtitle_translation_store(json: String): Boolean = !closed.get() && runCatching{listeningTasks.translations(JSONObject(json))}.getOrDefault(false)
    @UsedByGodot fun set_mpv_audio(id: Int, trackId: Int, volume: Double, muted: Boolean): Boolean =
        !closed.get() && mpv.setAudio(id, trackId, volume, muted)
    /** Stops a paused network video reading ahead, so an internet speed test has the line to itself. */
    @UsedByGodot fun set_mpv_read_hold(id: Int, hold: Boolean): Boolean = !closed.get() && mpv.setReadHold(id, hold)
    /** Empty for plain stereo, "surround" for a ring of speakers, else a scene as scene_sound.gd describes it. */
    @UsedByGodot fun set_mpv_surround(id: Int, place: String): Long {
        val app = activity?.applicationContext ?: return 0
        return if (closed.get()) 0 else mpv.setSurround(id, place, BackgroundAudioNative.earsFolder(app))
    }
    @UsedByGodot fun set_sound_turn(music: Boolean, x: Double, y: Double, z: Double, w: Double) {
        if (MpvSourceNative.supported()) MpvSourceNative.setSoundTurn(music, x.toFloat(), y.toFloat(), z.toFloat(), w.toFloat())
    }
    private val soundEars = SoundEars(MpvSourceNative::setSoundEars, MpvSourceNative::soundEarsKnocks)
    /** Whose ears surround sound is made for, for everything that plays from now on; see [SoundEars]. */
    @UsedByGodot fun set_sound_ears(whose: Int) { if (!closed.get() && MpvSourceNative.supported()) soundEars.choose(whose) }
    /** What to try someone's ears with: asked for once, handed out once when it is ready. */
    @UsedByGodot fun prepare_sound_ears(whose: Int) { if (!closed.get() && MpvSourceNative.supported()) soundEars.prepare(whose) }
    @UsedByGodot fun take_sound_ears(whose: Int): ByteArray = soundEars.take(whose)
    @UsedByGodot fun mpv_file_audio_identity(id: Int): String = if (closed.get()) "" else mpv.fileAudioIdentity(id)
    @UsedByGodot fun set_mpv_file_audio(id: Int, step: Int, enhanced: Boolean): Long = if (closed.get()) 0 else mpv.setFileAudio(id, step, enhanced)
    /** Compositor cadence for layer playback: a predicted display time (OpenXR clock), the refresh
     * period and the compositor's latch lead. The trace counter (display time minus System.nanoTime)
     * verifies the clock and calibrates the lead against compositor latches in atrace. */
    @UsedByGodot fun set_mpv_vsync(displayNs: Long, periodNs: Long, latchLeadNs: Long): Boolean {
        if (closed.get() || !MpvSourceNative.supported()) return false
        if (android.os.Build.VERSION.SDK_INT >= 29) android.os.Trace.setCounter("T3D.vsyncAheadUs", (displayNs - System.nanoTime()) / 1000)
        // Frame interpolation draws for the same latches.
        LayerCopy.cadence = if (displayNs > 0 && periodNs in 5_000_000L..34_000_000L && latchLeadNs in 0L until 100_000_000L)
            longArrayOf(displayNs, periodNs, latchLeadNs, System.nanoTime()) else null
        return MpvSourceNative.setVsync(displayNs, periodNs, latchLeadNs)
    }
    /** [set_mpv_vsync] for frame interpolation's copy thread alone, on a runtime whose latches are not
     * measured (PICO...): MPV keeps releasing at its own targets. A display time more than a second from
     * System.nanoTime is on another clock: the copy then places the refresh two periods after this call,
     * which Godot makes as its frame begins (a guess, as the lead is there; the copy's stats say so). */
    @UsedByGodot fun set_copy_vsync(displayNs: Long, periodNs: Long, latchLeadNs: Long): Boolean {
        val now = System.nanoTime()
        val usable = !closed.get() && periodNs in 5_000_000L..34_000_000L && latchLeadNs in 0L until 100_000_000L
        val converted = Math.abs(displayNs - now) >= 1_000_000_000L
        LayerCopy.cadence = if (usable) longArrayOf(if (converted) now + 2 * periodNs else displayNs, periodNs, latchLeadNs, now) else null
        LayerCopy.cadenceConverted = usable && converted
        return usable
    }
    /** Frame interpolation stopped for this file (late, or refused): the copy tries it again. */
    @UsedByGodot fun retry_layer_interpolation() { LayerCopy.retries.incrementAndGet() }
    /** Picture quality mode for the files opened next (see [MpvVideoBridge.pictureQuality]). */
    @UsedByGodot fun set_layer_picture_quality(enabled: Boolean) { mpv.pictureQuality = enabled }
    @UsedByGodot fun set_mpv_rgba_frames(enabled: Boolean) { mpv.rgbaFramesNext = enabled }
    /** Its sharpening and colour grade, applied from the next video frame (see [LayerCopy.picture]). */
    @UsedByGodot fun set_layer_copy_picture(values: FloatArray): Boolean {
        if (closed.get() || values.size < 13 || values.any { !it.isFinite() }) return false
        LayerCopy.picture = values.copyOf()
        return true
    }
    /** Where the head looks in one eye's picture, for the layer copy's sharpening window (see
     * [LayerCopy.focus]). */
    @UsedByGodot fun set_layer_copy_focus(u: Float, v: Float, perDegreeU: Float, perDegreeV: Float, layout: Int, wraps: Boolean): Boolean {
        if (closed.get()) return false
        LayerCopy.focus = floatArrayOf(u, v, perDegreeU, perDegreeV, layout.toFloat(), if (wraps) 1f else 0f)
        return true
    }
    @UsedByGodot fun set_mpv_narration(id: Int, options: String): Boolean = !closed.get() && mpv.setNarration(id, options)
    @UsedByGodot fun mpv_voice_clone_request(id: Int, options: String): Boolean = !closed.get() && mpv.voiceCloneRequest(id, options)
    @UsedByGodot fun mpv_voice_clone_status(id: Int): String = if(closed.get()) "{}" else mpv.voiceCloneStatus(id)
    @UsedByGodot fun narration_voice_manager_request(options: String): Boolean = !closed.get() && mpv.voiceManagerRequest(options)
    @UsedByGodot fun narration_voice_manager_status(): String = if(closed.get()) "{}" else mpv.voiceManagerStatus()
    @UsedByGodot fun comic_reader_configure(voice: String,language: String): Boolean = !closed.get() && mpv.comicConfigure(voice,language)
    @UsedByGodot fun comic_reader_speed(speed: Double): Boolean = !closed.get() && mpv.comicSpeed(speed)
    @UsedByGodot fun comic_reader_speech_enabled(enabled: Boolean) { if(!closed.get())mpv.comicSpeechEnabled(enabled) }
    @UsedByGodot fun comic_reader_translation_mode(mode: String,language: String): Boolean = !closed.get() && mpv.comicTranslationMode(mode,language)
    @UsedByGodot fun comic_reader_translations(epoch: Long,mode: String,json: String): Boolean = !closed.get() && mpv.comicTranslations(epoch,mode,json)
    @UsedByGodot fun comic_reader_prepare(epoch: Long,page: Int,block: Int): Boolean = !closed.get() && mpv.comicPrepare(epoch,page,block)
    @UsedByGodot fun comic_reader_preview(voice: String,language: String,volume: Double): Boolean = !closed.get() && mpv.comicPreview(voice,language,volume)
    @UsedByGodot fun comic_reader_begin(epoch: Long): Boolean = !closed.get() && mpv.comicBegin(epoch)
    @UsedByGodot fun comic_reader_sections(epoch: Long): Boolean = !closed.get() && mpv.comicBegin(epoch,sections=true)
    @UsedByGodot fun comic_reader_forget(epoch: Long,page: Int): Boolean = !closed.get() && mpv.comicForget(epoch,page)
    @UsedByGodot fun comic_reader_queue(epoch: Long,page: Int,block: Int): Boolean = !closed.get() && mpv.comicQueue(epoch,page,block)
    @UsedByGodot fun comic_reader_page(epoch: Long,page: Int,width: Int,height: Int,rgb: ByteArray): Boolean = !closed.get() && mpv.comicPage(epoch,page,width,height,rgb)
    @UsedByGodot fun comic_reader_ahead(epoch: Long,page: Int,width: Int,height: Int,rgb: ByteArray): Boolean = !closed.get() && mpv.comicAhead(epoch,page,width,height,rgb)
    @UsedByGodot fun comic_reader_warm() { if(!closed.get())mpv.comicWarm() }
    /** Reading mode. A book is opened for the reader's type settings; its pages are drawn on request. */
    private val komgaProgress = KomgaProgress { id ->
        KomgaReading.account(activity?.applicationContext ?: error("Server unavailable"),id)
    }
    @UsedByGodot fun komga_page_turn(session: String, page: Int) {
        pdfs.progress(session,page)?.let { komgaProgress.turn(it,page.toString(),false) }
    }
    @UsedByGodot fun komga_book_turn(session: Int, at: String, end: Boolean) {
        books.progress(session)?.let { komgaProgress.turn(it,at,end) }
    }
    private val books = BookBridge({ activity?.applicationContext },
        { id, json -> if (!closed.get()) emitSignal("book_ready", id, json) },
        { id, page, path -> if (!closed.get()) emitSignal("book_page", id, page, path) },
        { id, token, json -> if (!closed.get()) emitSignal("book_found", id, token, json) },
        sources::bookSource)
    @UsedByGodot fun book_open(uri: String, style: String): Int = if (closed.get()) -1 else books.open(sources.nextId(), uri, style)
    @UsedByGodot fun book_render(session: Int, page: Int, edge: Int): Boolean = !closed.get() && books.render(session, page, edge)
    @UsedByGodot fun book_discard(path: String) = books.discard(path)
    @UsedByGodot fun book_close(session: Int) = books.close(session)
    @UsedByGodot fun book_search(session: Int, query: String, token: Int): Boolean = !closed.get() && books.search(session, query, token)
    @UsedByGodot fun book_excerpt(session: Int, at: String): String = if (closed.get()) "" else books.excerpt(session, at)
    /** Books read their own text aloud through the shared reading voice, without recognition. */
    @UsedByGodot fun book_reader_begin(epoch: Long): Boolean = !closed.get() && mpv.comicBegin(epoch,false)
    @UsedByGodot fun book_reader_next(epoch: Long,page: Int,block: Int): Boolean = !closed.get() && mpv.comicQueue(epoch,page,block)
    /** A page's read-aloud blocks as the reader follows them: ids, words and the paragraph's place on the page. */
    @UsedByGodot fun book_text(session: Int, page: Int): String = if (closed.get()) "" else books.text(session, page) ?: ""
    @UsedByGodot fun book_reader_page(epoch: Long,region: Int,session: Int,page: Int,ahead: Boolean): Boolean =
        !closed.get() && (books.text(session,page)?.let { mpv.comicText(epoch,region,"book:$session:$page",it,ahead) } ?: false)
    @UsedByGodot fun comic_reader_status(epoch: Long,revision: Long): String = if(closed.get()) "{}" else mpv.comicStatus(epoch,revision)
    @UsedByGodot fun comic_reader_read(epoch: Long,page: Int,block: Int,voice: String,volume: Double): Boolean = !closed.get() && mpv.comicRead(epoch,page,block,voice,volume)
    @UsedByGodot fun comic_reader_stop() { if(!closed.get())mpv.comicStop() }
    @UsedByGodot fun comic_reader_clear() { if(!closed.get())mpv.comicClear() }
    @UsedByGodot fun comic_reader_release() { if(!closed.get())mpv.comicRelease() }
    @UsedByGodot fun narration_supported(): Boolean = !closed.get() && NarrationPolicy.FEATURE_ENABLED && NarrationNative.supported()
    @UsedByGodot fun set_mpv_speed(id: Int, speed: Double): Boolean = !closed.get() && mpv.setSpeed(id, speed)
    @UsedByGodot fun set_mpv_subtitle(id: Int, trackId: Int): Boolean = !closed.get() && mpv.setSubtitle(id, trackId)
    @UsedByGodot fun set_mpv_secondary_subtitle(id: Int, trackId: Int, seconds: Double): Boolean =
        !closed.get() && mpv.setSecondarySubtitle(id, trackId, seconds)
    @UsedByGodot fun list_mpv_subtitle_files(id: Int, request: Int): Boolean = !closed.get() && mpv.listSubtitleFiles(id, request)
    @UsedByGodot fun load_mpv_subtitle_file(id: Int, request: Int, name: String): Boolean = !closed.get() && mpv.loadSubtitleFile(id, request, name)
    @UsedByGodot fun load_mpv_subtitle_uri(id: Int, request: Int, uri: String): Boolean = !closed.get() && mpv.loadSubtitleUri(id, request, uri)
    @UsedByGodot fun mpv_subtitle_search(id: Int, request: Int, payload: String): Boolean =
        !closed.get() && mpv.subtitleSearch(id, request, payload)
    @UsedByGodot fun subtitle_storage_bytes(clear: Boolean): Long =
        if (closed.get()) -1L else mpv.subtitleStorage(clear)
    @UsedByGodot fun set_mpv_subtitle_delay(id: Int, seconds: Double): Boolean = !closed.get() && mpv.setSubtitleDelay(id, seconds)
    @UsedByGodot fun set_mpv_subtitle_picture(id: Int, eyeShape: Double): Boolean = !closed.get() && mpv.setSubtitlePicture(id, eyeShape)
    @UsedByGodot fun set_mpv_subtitle_encoding(id: Int, request: Int, trackId: Int, encoding: String): Boolean =
        !closed.get() && mpv.setSubtitleEncoding(id, request, trackId, encoding)
    @UsedByGodot fun set_mpv_audio_delay(id: Int, seconds: Double): Boolean = !closed.get() && mpv.setAudioDelay(id, seconds)
    @UsedByGodot fun get_mpv_subtitles(id: Int, afterSequence: Long): String = if (closed.get()) "" else mpv.subtitles(id, afterSequence)
    @UsedByGodot fun get_mpv_loading_status(id: Int): String = if (closed.get()) "" else mpv.loadingStatus(id)
    @UsedByGodot fun get_mpv_subtitle_bitmap(id: Int, version: Long): ByteArray = if (closed.get()) ByteArray(0) else mpv.subtitleBitmap(id, version)
    @UsedByGodot fun get_mpv_subtitle_bitmap_tinted(id: Int, version: Long, rgb: Int): ByteArray = if (closed.get()) ByteArray(0) else mpv.subtitleBitmap(id, version, rgb, 1f)
    @UsedByGodot fun get_mpv_subtitle_bitmap_styled(id: Int, version: Long, rgb: Int, opacity: Float): ByteArray = if (closed.get()) ByteArray(0) else mpv.subtitleBitmap(id, version, rgb, opacity)
    @UsedByGodot fun set_mpv_color_levels(id: Int, count: Int): Boolean =
        !closed.get() && mpv.setColorLevels(id, count)
    @UsedByGodot fun set_mpv_depth_view(id: Int, shift: Double, convergence: Double): Boolean =
        !closed.get() && mpv.setDepthView(id, shift, convergence)
    @UsedByGodot fun set_mpv_depth_foreground(id: Int, scale: Double): Boolean =
        !closed.get() && mpv.setDepthForeground(id, scale)
    @UsedByGodot fun set_mpv_depth_turns(id: Int, turns: Int): Boolean =
        !closed.get() && mpv.setDepthTurns(id, turns)
    @UsedByGodot fun set_mpv_depth_eyes(id: Int, mode: Int): Boolean =
        !closed.get() && mpv.setDepthEyes(id, mode)
    @UsedByGodot fun set_mpv_depth_trim(id: Int, left: Double, top: Double, right: Double, bottom: Double): Boolean =
        !closed.get() && mpv.setDepthTrim(id, left, top, right, bottom)
    @UsedByGodot fun set_mpv_portrait_depth(id: Int, enabled: Boolean): Boolean =
        !closed.get() && mpv.setPortraitDepth(id, enabled)
    @UsedByGodot fun claim_mpv_pair(id: Int, token: Long): String = if (closed.get()) "" else mpv.claim(id, token)
    @UsedByGodot fun acknowledge_mpv_pair(id: Int, token: Long): Boolean = !closed.get() && mpv.acknowledge(id, token)
    @UsedByGodot fun detach_mpv_pair(id: Int, token: Long): Boolean = mpv.detach(id, token)
    @UsedByGodot fun freeze_mpv_pair(id: Int, token: Long, request: Int): Boolean = !closed.get() && mpv.freeze(id, token, request)
    @UsedByGodot fun release_mpv_frozen_frame(id: Long) { mpv.releaseFrozen(id) }
    @UsedByGodot fun retain_mpv_frozen_frame(id: Long): Boolean = !closed.get() && mpv.retainFrozen(id)
    @UsedByGodot fun pin_mpv_pair(id: Int, token: Long): Boolean = !closed.get() && mpv.pinPair(id, token)
    @UsedByGodot fun release_mpv_pair_pin(id: Int, token: Long): Boolean = mpv.unpinPair(id, token)
    @UsedByGodot fun request_mpv_eye_light(id: Int, token: Long): Int =
        if (closed.get()) 0 else mpv.requestEyeLight(id, token)
    @UsedByGodot fun take_mpv_eye_light(id: Int, request: Int): ByteArray =
        if (closed.get()) EyeFilmLight.FAILED else mpv.takeEyeLight(id, request)
    @UsedByGodot fun request_mpv_layer_thumbnail(id: Int, width: Int, height: Int, rotation: Int, crop: FloatArray, outWidth: Int, outHeight: Int,
                                                background: Boolean): Int =
        if (closed.get()) 0 else mpv.requestLayerThumbnail(id, width, height, rotation, crop, outWidth, outHeight, background)
    @UsedByGodot fun request_mpv_layer_edges(id: Int, lines: IntArray, stride: Int): Int =
        if (closed.get()) 0 else mpv.requestLayerEdges(id, lines, stride)
    @UsedByGodot fun get_mpv_layer_thumbnail_state(request: Int): String = LayerThumbnail.state(request)
    @UsedByGodot fun request_mpv_layer_snapshot(id: Int, outWidth: Int, outHeight: Int): Int =
        if (closed.get()) 0 else mpv.requestLayerSnapshot(id, outWidth, outHeight)
    @UsedByGodot fun cancel_mpv_layer_snapshot(request: Int) { LayerThumbnail.cancel(request) }
    @UsedByGodot fun take_mpv_layer_thumbnail(request: Int): ByteArray = LayerThumbnail.pixels(request)
    @UsedByGodot fun request_mpv_stereo_focus(id: Int, width: Int, height: Int, params: FloatArray): Boolean =
        !closed.get() && mpv.requestStereoFocus(id, width, height, params)
    @UsedByGodot fun request_lens_stereo_focus(texture: Int, external: Boolean, params: FloatArray): Boolean =
        !closed.get() && runCatching { StereoFocusProbe.requestLens(texture, external, params) }.getOrDefault(false)
    @UsedByGodot fun mpv_stereo_focus_result(): FloatArray = runCatching { StereoFocusProbe.result() }.getOrDefault(FloatArray(6))
    @UsedByGodot fun close_mpv_video(id: Int) { mpv.close(id) }
    @UsedByGodot fun request_mpv_pixel_mask(request: Int, id: Int, token: Long): Boolean =
        !closed.get() && mpv.requestPixelMask(request, id, token)
    @UsedByGodot fun release_mpv_pixel_pin(id: Int, token: Long): Boolean = mpv.unpinPixelPair(id, token)
    @UsedByGodot fun debug_monotonic_us(): Long = if (BuildConfig.DEBUG) System.nanoTime()/1000 else 0
    // Scene import.
    @UsedByGodot fun unity_scene_unpack(bundle: String, output: String, maxTexture: Int, maxSkyTexture: Int): String =
        UnityScene.run(bundle, output, maxTexture, maxSkyTexture)
    @UsedByGodot fun scene_light(input: String, output: String): String = UnityScene.lightUp(input, output)
    @UsedByGodot fun scene_texture_etc2(rgba: ByteArray, width: Int, height: Int, alpha: Boolean): ByteArray =
        UnityScene.etc2(rgba, width, height, alpha)
    /** The same for a normal map, as EAC RG11 (Image.FORMAT_ETC2_RG11). */
    @UsedByGodot fun scene_normal_etc2(rgba: ByteArray, width: Int, height: Int): ByteArray =
        UnityScene.etc2Normal(rgba, width, height)
    private val sceneFiles = SceneFileImport({ activity?.applicationContext }, sources::audioDownload, sources::releasePhotoStream) { id, json ->
        if (!closed.get()) emitSignal("scene_file_imported", id, json)
    }
    @UsedByGodot fun import_scene_file(uri: String, title: String): Int = if (closed.get()) -1 else sceneFiles.start(uri, title)
    /** The same copy for a thing to put in a scene; it answers through scene_file_imported as well. */
    @UsedByGodot fun import_prop_file(uri: String, title: String): Int = if (closed.get()) -1 else sceneFiles.start(uri, title, SceneFileImport.props)
    @UsedByGodot fun cancel_scene_file_import(id: Int) = sceneFiles.cancel(id)
    @UsedByGodot fun scene_file_import_progress(id: Int): Double = sceneFiles.progress(id)
    internal fun requestMpvPlayerCommand(json: String): Int {
        if (closed.get()) return -1
        if (BuildConfig.DEBUG) {
            val command = JSONObject(json)
            if (command.optString("operation") == "open") {
                mpv.debugNormalFramePath(command.optBoolean("normal_fast", true))
                mpv.debugFrameCap(command.optInt("frame_cap", -1))
                mpv.debugRoi(command.optBoolean("roi", true))
                mpv.debugZeroCopy(command.optBoolean("zero_copy", true))
                mpv.debugBorrowColor(command.optBoolean("borrow_color", true))
                mpv.debugDirect(command.optBoolean("direct_yuv", true))
                mpv.debugNormalDirect(command.optBoolean("normal_direct", true))
            }
        }
        val id = requestId.incrementAndGet()
        emitSignal("mpv_debug_command", id, json)
        return id
    }
    @UsedByGodot fun save_mpv_player_report(id: Int, json: String): String {
        if (!PlaybackPrivacy.diagnostics) return "PRIVACY_DISABLED"
        if (id <= 0) return "ERROR:INVALID_REQUEST"
        return try {
            JSONObject(json)
            val host = activity?.applicationContext ?: return "ERROR:ACTIVITY_UNAVAILABLE"
            val directory = File(host.filesDir, "diagnostics").apply { mkdirs() }
            val temporary = File.createTempFile("mpv-player-", ".tmp", directory)
            try {
                temporary.writeText(json)
                check(temporary.renameTo(File(directory, "mpv_player_$id.json")))
            } finally { temporary.delete() }
            "mpv_player_$id.json"
        } catch (failure: Exception) { "ERROR:" + failure.javaClass.simpleName }
    }
    /** Full fixture health, or a strictly redacted reference-only snapshot for Debug source diagnostics. */
    @UsedByGodot fun save_narration_test_status(id: Int, request: String): String {
        if (!BuildConfig.DEBUG || !request.matches(Regex("[A-Za-z0-9_-]{1,80}"))) return "UNAVAILABLE"
        return try {
            val app=activity?.applicationContext ?: return "UNAVAILABLE"
            val value=runCatching {mpv.narrationTestStatus(id)}.getOrElse {mpv.voiceReferenceTestStatus(id)}.put("request",request)
            val file=File(app.cacheDir,"narration-test-health.json")
            val temporary=File(app.cacheDir,"narration-test-health.tmp")
            temporary.writeText(value.toString());check(temporary.renameTo(file));file.name
        } catch (_: Exception) { "UNAVAILABLE" }
    }

    override fun onMainRequestPermissionsResult(requestCode: Int, permissions: Array<String?>?, grantResults: IntArray?) {
        if (requestCode == ToolboxCamera.REQUEST) {
            toolboxCamera.permissionResult()
            return
        }
        if (!closed.get()) sources.onPermissionResult(requestCode,
            grantResults != null && grantResults.isNotEmpty() && grantResults.all { it == android.content.pm.PackageManager.PERMISSION_GRANTED })
    }
    override fun onMainActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (!closed.get()) { sources.onActivityResult(requestCode, resultCode, data); picker.result(requestCode, resultCode, data) }
    }

    override fun emitSignal(signalName: String, vararg signalArgs: Any?) {
        synchronized(heldSignals) {
            if (holdSignals || heldSignals.isNotEmpty()) {
                // Bounded for a long stay in the background; the oldest is the least likely to matter.
                if (heldSignals.size >= 4096) Log.w("VRPassthroughPlayer", "Held signal dropped: ${heldSignals.removeFirst().first}")
                heldSignals.addLast(signalName to signalArgs); return
            }
        }
        super.emitSignal(signalName, *signalArgs)
    }

    private fun releaseHeldSignals() = synchronized(heldSignals) {
        // The crash trail gets the first draw with a context after a pause, so a resume crash can be
        // placed before or after it (the protection only holds signals until this point).
        if (holdSignals) CrashTrail.mark("gl.resume_draw", "held=${heldSignals.size}")
        holdSignals = false
        // Queued under the lock so a signal sent meanwhile cannot overtake the held ones.
        while (heldSignals.isNotEmpty()) heldSignals.removeFirst().let { super.emitSignal(it.first, *it.second) }
    }

    override fun onGLDrawFrame(gl: GL10?) {
        if (EGL14.eglGetCurrentContext() == EGL14.EGL_NO_CONTEXT) {
            // Once per pause: Godot drew a frame while no context was current.
            if (!drawWithoutContextMarked) { drawWithoutContextMarked = true; CrashTrail.mark("gl.draw_no_context") }
            return
        }
        releaseHeldSignals()
        repeat(16) { controlledRenderTasks.poll()?.run() ?: return@repeat }
        if (!closed.get()) { media.draw(); controlled.draw(); mpv.draw() }
    }

    @UsedByGodot
    fun request_capabilities(): Int {
        if (closed.get()) return -1
        val id = requestId.incrementAndGet()
        try {
            probe.execute {
                if (closed.get() || id != requestId.get()) return@execute
                val result = try {
                    DeviceCapabilities.collect(graphicsSnapshot)
                } catch (error: Exception) {
                    JSONObject().put("probe_error", error.javaClass.simpleName + ": " + (error.message ?: ""))
                }
                if (!closed.get() && id == requestId.get()) {
                    emitSignal("capabilities_ready", id, result.toString())
                }
            }
        } catch (_: RejectedExecutionException) {
            return -1
        }
        return id
    }

    // Android user://diagnostics and filesDir/diagnostics resolve to the same
    // directory. Only a passive refresh delegates publication of both files.
    @UsedByGodot fun queue_capability_refresh(json: String): Int {
        if (closed.get() || !PlaybackPrivacy.diagnostics) return -1
        val root = activity?.filesDir ?: return 0
        return capabilityRefresh.schedule(File(root, "diagnostics"), json)
    }

    @UsedByGodot fun cancel_capability_refresh() = capabilityRefresh.discard()

    @UsedByGodot
    fun save_capability_report(json: String): String {
        if (!PlaybackPrivacy.diagnostics) return "PRIVACY_DISABLED"
        val host = activity ?: return "ERROR:ACTIVITY_UNAVAILABLE"
        return try {
            JSONObject(json)
            val directory = File(host.filesDir, "diagnostics")
            if (!directory.isDirectory && !directory.mkdirs()) return "ERROR:DIRECTORY_UNAVAILABLE"
            val target = File(directory, "capabilities.json")
            val temporary = File.createTempFile("capabilities-", ".tmp", directory)
            try {
                temporary.writeText(json, Charsets.UTF_8)
                if (!temporary.renameTo(target)) return "ERROR:REPORT_RENAME_FAILED"
            } finally {
                if (temporary.exists()) temporary.delete()
            }
            target.absolutePath
        } catch (error: Exception) {
            Log.e("VRPassthroughPlayer", "Capability report could not be saved", error)
            "ERROR:" + error.javaClass.simpleName
        }
    }

    override fun onGLSurfaceCreated(gl: GL10?, config: EGLConfig?) {
        media.contextCreated()
        controlled.contextCreated()
        mpv.contextCreated()
        val report = JSONObject().put("observed", true)
            .put("vendor", GLES30.glGetString(GLES30.GL_VENDOR))
            .put("renderer", GLES30.glGetString(GLES30.GL_RENDERER))
            .put("version", GLES30.glGetString(GLES30.GL_VERSION))
        val count = IntArray(1)
        GLES30.glGetIntegerv(GLES30.GL_MAX_TEXTURE_SIZE, count, 0)
        if (count[0] > 0) panoramaTextureLimit = count[0]
        GLES30.glGetIntegerv(GLES30.GL_NUM_EXTENSIONS, count, 0)
        val extensions = JSONArray()
        for (index in 0 until count[0]) extensions.put(GLES30.glGetStringi(GLES30.GL_EXTENSIONS, index))
        graphicsSnapshot = report.put("extensions", extensions).toString()
        Log.i("VRPassthroughPlayer", "GLES context observed")
    }

    // Android can resume before Godot registers the plugin's native signals.
    override fun onGodotSetupCompleted() { activity?.let { NetworkProxy.initialize(it); CrashRecords.start(it); WebBrowserDepthBridge.install(it); ExternalInputProbe.install(it, pcConnection) { payload -> if (signalsReady && !closed.get()) emitSignal("external_input", payload) } }; WebBrowserTextureBridge.install { runOnRenderThread(it) }; signalsReady = true; clearPhotoCache(true); runCatching { panoramaOriginals.prepare() } }
    override fun onMainPause() { pcConnection.pause(); MediaRadio.shared(activity)?.foreground(false); toolboxCamera.pause(); synchronized(heldSignals) { holdSignals = true }; drawWithoutContextMarked = false; artworkPlayer.stop(); CrashRecords.foreground(false); if (!closed.get()) { sources.serverPlaybackPaused(); webBrowser.action("pause"); listeningTasks.foreground(false); readingPages.foreground(false); dlnaForeground(false); systemVolume.foreground(false); musicPlayback.foreground(false); musicPreview.foreground(false); accounts.pause(true); panoramaBrowser.foreground(false); media.pause(); controlled.pause(); mpv.pause(); if (signalsReady) emitSignal("android_lifecycle", "pause") } }
    override fun onMainResume() { toolboxCamera.resume(); MediaRadio.shared(activity)?.foreground(true); CrashRecords.foreground(true); if (!closed.get()) { activity?.volumeControlStream = AudioManager.STREAM_MUSIC; listeningTasks.foreground(true); readingPages.foreground(true); dlnaForeground(true); systemVolume.foreground(true); musicPlayback.foreground(true); musicPreview.foreground(true); accounts.pause(false); panoramaBrowser.foreground(true); media.resume(); controlled.resume(); mpv.resume(); if (signalsReady) { sources.refreshLocalStorage(); emitSignal("android_lifecycle", "resume") } } }
    override fun onMainDestroy() { coWatchVoice.stop(); close() }
    override fun onGodotTerminating() { close() }

    /** What the hardware decoder claims for a film whose picture stopped; see [PlaybackFailure.stalledDecoder]. */
    @UsedByGodot fun stalled_decoder(stream: String, early: Boolean): String =
        PlaybackFailure.stalledDecoder(runCatching { JSONObject().put("video_stream", JSONObject(stream)) }.getOrNull(), early).toString()

    /** The system keyboard's own text and caret; see [SystemKeyboardDraft]. */
    @UsedByGodot fun system_keyboard_draft(): String = keyboardDraft.read()

    /** PICO only: raw controller blocks read past XR focus; see [PicoInputNative]. */
    @UsedByGodot fun pico_controller_sample(): ByteArray = PicoInputNative.read()

    /** Keyboard edits so far, Godot fields and Gecko fields together. */
    @UsedByGodot fun ime_activity(): Long = keyboardDraft.edits + ImeActivity.count

    /** Closes the system keyboard whichever view of this activity it serves. */
    @UsedByGodot fun hide_system_keyboard() {
        val host = activity ?: return
        host.runOnUiThread {
            runCatching {
                val manager = host.getSystemService(android.content.Context.INPUT_METHOD_SERVICE) as android.view.inputmethod.InputMethodManager
                val token = host.currentFocus?.windowToken ?: host.window?.decorView?.windowToken
                if (token != null) manager.hideSoftInputFromWindow(token, 0)
            }
        }
    }

    private fun close() {
        capabilityRefresh.close()
        pcConnection.close()
        toolboxCamera.close()
        phoneForm.stop()
        keyboardDraft.close()
        artworkPlayer.close()
        CrashRecords.cleanExit()
        webVideoResolver.close()
        bilibiliDanmaku.close()
        webBrowser.close()
        WebBrowserDepthBridge.closeAll()
        WebBrowserQualityBridge.closeAll()
        activity?.let { ExternalInputProbe.close(it); CaptureProbe.close(it) }
        if (closed.compareAndSet(false, true)) { photoDetail.close(); proxyTest.close(); localThumbnails.close(); dlna_receiver_enable(false); airplayReceiver.close(); listeningTasks.close(); readingPages.close(); archives.close(); pdfs.close(); books.close(); komgaProgress.close(); originalCapture.close(); embeddedCover.close(); systemVolume.close(); favoritesTasks.close(); accounts.close(); panoramaBrowser.close(); panoramaRegions.close(); panoramaPictures.close(); panoramaOriginals.close(); musicPlayback.close(); musicPreview.close(); backgroundAudio.close(); sceneFiles.close(); decorStereo.close(); photos.close(); photoPreloads.close(); photoOriginalsWork.shutdown(); photoPreviews.close(); comicPages.close(); pipImages.close(); backgroundImages.close(); PhotoDepthRuntime.release(); picker.close(); localAccess.close(); probe.shutdownNow(); media.shutdown(); controlled.shutdown(); mpv.shutdown(); rvm.close(); sources.close() }
    }
}
