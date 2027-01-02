package org.vrpassthroughplayer.plugin

import android.app.ActivityManager
import android.content.Context
import android.net.Uri
import android.opengl.EGL14
import android.opengl.EGLContext
import android.os.Handler
import android.os.Trace
import android.os.ParcelFileDescriptor
import org.json.JSONArray
import org.json.JSONObject
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger

/** Production MPV -> shared GPU color -> immutable RVM inputs -> complete display
 * pairs. Native MPV survives mode/layout/seek generations; old display claims
 * survive invalidation only until Godot detaches them after its last draw.
 */
internal class MpvVideoBridge(
    private val context: () -> Context?,
    private val render: (Runnable) -> Unit,
    private val emit: (String, Int, String) -> Unit,
    /** Library URI (smb://, http(s)://) -> MPV location; blocks, called on the worker. */
    private val resolveNetwork: (String, CloudCancellation?) -> String = { uri, _ -> uri },
    /** Library URI -> extra M4A tracks beside the video (clone voice); blocks, called on the worker. */
    private val sidecarAudio: (String) -> List<SidecarAudio.Track> = { emptyList() },
    private val releaseNetwork: (String) -> Unit = {},
    private val sidecarSubtitles: (String, String, SidecarDanmaku, (SidecarSubtitles.Track) -> Boolean) -> List<SidecarSubtitles.Track> = { _, _, _, _ -> emptyList() },
    private val networkProgress: (String) -> TransferMeter.Snapshot? = { null },
    private val networkFailure: (String) -> PlaybackFailure? = { null },
    private val subtitleFiles: (String) -> List<String> = { emptyList() },
    private val openSubtitleFile: (String, String) -> SidecarSubtitles.Track = { _, _ -> error("Subtitle unavailable") },
    private val subtitleIdentity: (String) -> String = { "" },
    private val enableNetworkReadCache: (String, List<AudioReadSpan>) -> Boolean = { _, _ -> false },
    private val finishIsoPreflight: (String) -> Unit = {},
    private val referenceSource: (String) -> String = { it },
    private val openSubtitleUri: (String) -> SidecarSubtitles.Track = { error("Subtitle unavailable") },
    private val createNetworkPlaybackView: (String, Mp4PlaybackLayout) -> String? = { _, _ -> null },
    private val prepareListeningSource: (String) -> Unit = {},
    private val retainListeningAudio: (String, LongArray) -> Unit = { _, _ -> },
    private val listeningInput: (String) -> ListeningInput? = { null },
    private val awaitBrowserRelease: () -> Boolean = { true },
    private val openAirplay: (String) -> ParcelFileDescriptor? = { null },
    private val networkReadState: (String) -> Map<String, Long> = { emptyMap() },
    private val subtitleTarget: (String) -> SubtitleExport.Target? = { null },
    private val recoveredDisc: (String, DiscStreamRecovery.Plan) -> String? = { _, _ -> null },
    private val networkRefusal: (String) -> PlaybackFailure? = { null },
    private val networkJumped: (String) -> Unit = {},
    private val discImage: (ParcelFileDescriptor) -> String? = { null },
    /** Library URI -> the files beside an Insta360 recording; null where the source has no file names. */
    private val insvFolder: (String) -> InsvFolder? = { null },
    /** Two readers of one loopback address fetch its bytes once. */
    private val sharePairedReads: (String) -> Boolean = { false },
    /** Where to read this loopback address from to play it backwards; null: there. */
    private val reverseView: (String) -> String? = { null },
) {
    private val worker = RvmWorkers.video
    private val subtitleWorker = Executors.newSingleThreadExecutor { Thread(it, "QuestSubtitleFiles") }
    private val searchWorker = Executors.newSingleThreadExecutor { Thread(it, "SubtitleSearch") }
    private val downloads by lazy {
        DownloadedSubtitleStore(java.io.File(requireNotNull(context()).noBackupFilesDir, "subtitles"))
    }
    private val companionWorker = Executors.newSingleThreadExecutor { Thread(it, "QuestCloudCompanions") }
    private val gate = MediaSessionGate()
    private val sessions = ConcurrentHashMap<Int, Session>()
    private val hosts = ConcurrentHashMap.newKeySet<Host>()
    private val narrationRuntime=SharedNarrationEngine.native(context)
    private val narrationPreviewCache by lazy {
        val app=context() ?: error("voice_unavailable")
        NarrationPreviewCache(java.io.File(app.filesDir,"narration/previews-v2"),java.io.File(app.cacheDir,"narration/previews-v2"))
    }
    @Volatile private var foreground = true
    @Volatile private var stopped = false
    private data class PlaybackView(val uri: String, val url: String, val layout: Mp4PlaybackLayout)
    private val playbackViewLock = Any()
    private var pendingPlaybackView: PlaybackView? = null
    private var playbackViewGeneration = 0L
    @Volatile private var playbackViewUri = ""
    /** Films moved to a re-ordered view because they starved, until that view has played for a minute: such a film is
     *  not moved a second time, so a view that does not work leaves it on the way it was read before. */
    private val starvedUris = LinkedHashSet<String>()
    /** Called before an internal close/open so the next decoder gets an independently
     * owned input. User close clears the reservation immediately. */
    fun setInterleaveReopen(enabled: Boolean) {
        if (!enabled) {
            val old = synchronized(playbackViewLock) {
                playbackViewGeneration++; playbackViewUri = ""
                pendingPlaybackView.also { pendingPlaybackView = null }
            }
            old?.let { releaseNetwork(it.url) }
            return
        }
        if (synchronized(playbackViewLock) { pendingPlaybackView != null }) return
        val host = hosts.firstOrNull { !it.closing && it.playbackLayout != null } ?: return
        reservePlaybackView(host, host.playbackLayout!!)
    }
    private fun reservePlaybackView(host: Host, layout: Mp4PlaybackLayout): Boolean {
        val generation = synchronized(playbackViewLock) { playbackViewGeneration }
        val url = runCatching { createNetworkPlaybackView(host.narrationPath, layout) }.getOrNull() ?: return false
        val pending = PlaybackView(host.uri, url, layout)
        var accepted = false
        val old = synchronized(playbackViewLock) {
            if (generation == playbackViewGeneration && !host.closing && !stopped) {
                accepted = true; playbackViewUri = host.uri
                pendingPlaybackView.also { pendingPlaybackView = pending }
            } else null
        }
        if (!accepted) { releaseNetwork(url); return false }
        old?.let { releaseNetwork(it.url) }
        worker.postDelayed({
            val expired = synchronized(playbackViewLock) {
                if (pendingPlaybackView === pending) pendingPlaybackView.also { pendingPlaybackView = null } else null
            }
            expired?.let { releaseNetwork(it.url) }
        }, 15_000)
        return true
    }
    @Volatile private var comicReader: ComicReaderController? = null
    @Volatile private var globalVoiceManager: VoiceCloneController? = null
    private val globalVoiceHolds=java.util.concurrent.atomic.AtomicInteger()
    private val globalVoiceHolding get()=globalVoiceHolds.get()>0
    private val freezePending = AtomicBoolean(false)
    private val frozenFrames = ConcurrentHashMap<Long, AtomicInteger>()
    @Volatile private var debugNormalFastPath = true
    internal fun debugNormalFramePath(enabled: Boolean) { if (BuildConfig.DEBUG) debugNormalFastPath = enabled }
    @Volatile private var debugFrameCapOverride = -1
    /** Debug cadence verification only: -1 keeps the mode default. */
    internal fun debugFrameCap(fps: Int) { if (BuildConfig.DEBUG) debugFrameCapOverride = fps }
    @Volatile private var debugRoiDisabled = false
    /** Debug A/B only: run Alpha on the whole eye instead of the ROI window. */
    internal fun debugRoi(enabled: Boolean) { if (BuildConfig.DEBUG) debugRoiDisabled = !enabled }
    @Volatile private var debugZeroCopyDisabled = false
    /** Debug A/B only: CPU readback/upload transport instead of AHardwareBuffer zero-copy. */
    internal fun debugZeroCopy(enabled: Boolean) { if (BuildConfig.DEBUG) debugZeroCopyDisabled = !enabled }
    @Volatile private var debugBorrowDisabled = false
    /** Debug A/B only: copy every captured 8K color instead of holding the MPV slot. */
    internal fun debugBorrowColor(enabled: Boolean) { if (BuildConfig.DEBUG) debugBorrowDisabled = !enabled }
    @Volatile private var debugDirectDisabled = false
    /** Debug A/B only: MPV renders an 8K RGBA copy instead of handing over the decoder's image. */
    internal fun debugDirect(enabled: Boolean) { if (BuildConfig.DEBUG) debugDirectDisabled = !enabled }
    /** Alpha pairs show the decoder's own YUV image (no full-resolution RGBA render); needs borrowing. */
    private fun direct(session: Session) = if (session.alpha) session.vulkan && !debugBorrowDisabled && !debugDirectDisabled &&
        !debugZeroCopyDisabled else normalDirect(session)
    /** Normal playback shows the decoder image as well: no 8K RGBA render or bridge copy per frame.
     * With an output width cap, only sources wider than the cap get MPV's scaled RGBA (native
     * setDirectKeepsCap); narrower ones keep the decoder image, which the cap would not have changed.
     * QIYU and XR2 Gen1 Auto is 4096: a 4K60 file copied every frame at full size.
     * Not on QIYU's VR700 runtime ([decoderImageOff]): there every decoder-image clip held the whole app to the
     * video rate (30/60 fps files at 5-12 app FPS) while the copy path ran 8K60 at 58 (Dream Pro A7-P 0.19.5). */
    private fun normalDirect(session: Session) = !session.inference && session.normalFastPath && !decoderImageOff &&
        !session.host.debugRgba && !session.host.rgbaFrames && !debugBorrowDisabled && !debugDirectDisabled && !debugNormalDirectDisabled
    /** QIYU VR700 runtime (QuestPlayerPlugin.set_vr700_sync): normal playback always takes MPV's RGBA copy.
     * Sessions opened afterwards take it; debug.vrpp.mpv.vr700_direct=1 before launch keeps the decoder image for A/B. */
    @Volatile internal var decoderImageOff = false
        set(value) { field = value && debugProperty("debug.vrpp.mpv.vr700_direct") != "1" }
    @Volatile private var debugNormalDirectDisabled = false
    @Volatile var depthLayerPlatform = ""
    private fun applyDirect(handle: Long, session: Session) {
        // Debug builds: debug.vrpp.alpha.eye_full 1 hands Alpha the decoder's whole picture again (A/B).
        MpvSourceNative.setDirectKeepsCap(handle, LayerAlphaPolicy.outputSize(session.alpha, session.layerAlpha,
            InsvPreflight.firstGeneration && debugInt("debug.vrpp.alpha.eye_full", 0) != 1))
        MpvSourceNative.setDirect(handle, direct(session))
        MpvSourceNative.setOrdered(handle, ordered(session))
    }
    /** 2D->3D with the model on CPU threads takes every frame in order: one Godot frame running late no longer
     * costs a video frame (60 fps files showed 55-58 instead of 59-60). Not with the model on the GPU: there the
     * extra frames came out of the depth maps once the GPU was full (full-size 4K60 on a Quest 3: 11.6 -> 7.1
     * maps a second). Debug builds: debug.vrpp.depth.ordered 0 = never, 2 = with either. */
    private fun ordered(session: Session): Boolean {
        val rule = debugInt("debug.vrpp.depth.ordered", 1)
        return session.depth && !session.alpha && (rule == 2 || (rule == 1 && DepthNative.cpu))
    }
    /** Debug A/B only: normal playback renders and copies MPV's RGBA color instead of the decoder image. */
    internal fun debugNormalDirect(enabled: Boolean) { if (BuildConfig.DEBUG) debugNormalDirectDisabled = !enabled }
    private var audioFocus: MpvAudioFocus? = null // worker only
    @Volatile private var audioFocusState = "none"

    private inner class Host(openId: Int, val uri: String, val startMs: Int, val hardware: Boolean, val audio: Boolean, val exactStart: Boolean,
                             val maxWidth: Int, val layerRequested: Boolean = false, val alphaLayer: Boolean = false) {
        /** MPV decodes into a compositor layer surface; set when that surface was created. */
        @Volatile var layer = false
        @Volatile var layerSurface: android.view.Surface? = null
        /** Alpha plan B spike (debug: adb shell setprop debug.vrpp.layer.fanout 1): frames pass through an
         * ImageReader on their way to the layer surface. */
        @Volatile var fanout: LayerFanout? = null
        /** GPU copy prototype (debug: setprop debug.vrpp.layer.copy 1): frames drawn into the layer surface. */
        @Volatile var copy: LayerCopy? = null
        /** Picture quality mode was asked for when this file opened (plain layer playback only). */
        @Volatile var quality = false
        /** The memory saver as it was when this source opened. */
        @Volatile var memorySaver = false
        /** Where this host's decoder writes for the layer: the GPU copy (Alpha) or the debug hand-off. */
        val frames: LayerFrames? get() = copy ?: fanout
        val debugCopy = BuildConfig.DEBUG && debugProperty("debug.vrpp.layer.copy") == "1"
        // MV-HEVC: the copy draws both views of a decoder image side by side (LayerCopy.drawViews).
        /** This source's video is multi-layer HEVC on the headset's two-view hardware decoder (seen on an
         * earlier open in this process): a layer session draws both views through the layer copy. */
        val viewProbe = uri in multiviewSources
        /** Insta360 recording: its film (closed after MPV and the layer copy) and the panorama's drawn width. */
        @Volatile var insv: InsvPreflight.Film? = null
        @Volatile var insvAheadMiB = 0 // of the network cache, for each of the two lenses; 0: a local film
        @Volatile var insvWidth = 0
        val copyFlip = debugProperty("debug.vrpp.layer.copy_flip") != "0"
        val debugFanout = BuildConfig.DEBUG && try {
            Class.forName("android.os.SystemProperties").getMethod("get", String::class.java)
                .invoke(null, "debug.vrpp.layer.fanout") == "1"
        } catch (_: Throwable) { false }
        /** Debug A/B for a whole playback: adb shell setprop debug.vrpp.mpv.normal_direct 0 keeps the RGBA copy path. */
        val debugRgba = BuildConfig.DEBUG && try {
            Class.forName("android.os.SystemProperties").getMethod("get", String::class.java)
                .invoke(null, "debug.vrpp.mpv.normal_direct") == "0"
        } catch (_: Throwable) { false }
        private val openNs = System.nanoTime()
        /** Cast sources (AirPlay, DLNA) where the compositor can show pictures: MPV renders RGBA frames so
         * Godot copies each one into the picture layer instead of sampling the decoder image in the eye buffers. */
        @Volatile var rgbaFrames = false
        @Volatile var loadingPhase = "connecting"
        @Volatile var remote = Uri.parse(uri).scheme !in setOf("file", "content")
        fun elapsedMs() = (System.nanoTime() - openNs) / 1_000_000
        val startup = ConcurrentHashMap<String, Double>()
        fun markStartup(stage: String) { startup.putIfAbsent(stage, (System.nanoTime() - openNs) / 1_000_000.0) }
        @Volatile var handle = 0L
        @Volatile var sourcePreparing = true // includes preflight; handle == 0 does not mean its reader is idle
        @Volatile var discProbe = 0L
        @Volatile var owner: EGLContext? = null
        val sourceCancellation = CloudCancellation("playback", openId)
        @Volatile var closing = false
        @Volatile var closeStuckLogged = false
        @Volatile var closeRequestedMs = -1L // elapsedRealtime of the close request; diagnostics only
        @Volatile var closeReported = false
        @Volatile var playing = false // Godot starts after the first frame and per-file audio setup.
        /** The viewer plays backwards: the source itself stays paused. Cleared by an ordinary play or seek. */
        @Volatile var reversing = false
        @Volatile var reversePlaying = false
        /** What MPV reads. */
        @Volatile var path = ""
        /** The viewer steps through a paused video: every frame is shown and masked, whatever the rate limits. */
        @Volatile var stepping = false
        var speed = 1.0 // synchronized(host), retained across processing revisions
        @Volatile var subtitleDelay = 0.0 // also read by the narration clock
        var subtitlePicture = 0.0 // see MpvSourceNative.setSubtitlePicture
        @Volatile var audioEnabled = audio
        @Volatile var requestedAudioTrack = -1
        @Volatile var audioVolume = 100.0
        @Volatile var userAudioDelay = 0.0
        @Volatile var pipelineAudioDelay = 0.0
        @Volatile var audioMuted = false
        @Volatile var narrationPath = ""
        /** The MP4 box walk started when the parser found no index; the failure waits for it briefly. */
        @Volatile var boxCheck: java.util.concurrent.FutureTask<Mp4BoxCheck.Result>? = null
        @Volatile var boxCheckNs = 0L
        @Volatile var listeningPrimaryAudio = ""
        @Volatile var listeningOutputReady = false
        @Volatile var listening: ListeningController? = null
        @Volatile var discInput = false
        @Volatile var discPlaylist = -1 // requested DVD/Blu-ray title; -1 = the longest, -2 = the disc menu
        /** The owner asked for frame-sequential 3D on this open (the viewer's choice, the name or the file's tag). */
        @Volatile var frameSequential = false
        @Volatile var discTitles = "" // preflight JSON of the opened disc
        @Volatile var preflightRetried = false // diagnostics: the disc preflight ran a second time after a read failure
        @Volatile var narrationCa = ""
        @Volatile var interleavePolicy = Mp4InterleavePolicy.Decision()
        @Volatile var playbackLayout: Mp4PlaybackLayout? = null
        var interleaveCheckStarted = false // GL thread only
        @Volatile var interleaveRetry = false
        @Volatile var interleaveRestartMs = startMs
        val starved = StarvedPlayback() // GL thread only
        var starvedChecked = false // GL thread only
        @Volatile var starvedView = false // this session reads a film in playing order because it starved
        @Volatile var narration: NarrationController? = null
        @Volatile var voiceClone: VoiceCloneController? = null
        val cloneHolds=java.util.concurrent.atomic.AtomicInteger()
        val cloneHolding get()=cloneHolds.get()>0
        var cloneGainApplied=false // playback worker only
        fun needsAudio() = (audioEnabled && audioAvailable) || narration?.wantsAudio == true || narration?.wantsPreview == true || narration?.wantsPauseDrain == true || voiceClone?.wantsAudio == true
        @Volatile var audioAvailable = audio
        @Volatile var descriptor: StorageDocumentRead<ParcelFileDescriptor>? = null
        @Volatile var mirrorDescriptor: ParcelFileDescriptor? = null
        @Volatile var sidecars: List<ParcelFileDescriptor> = emptyList()
        @Volatile var networkLease: String? = null
        /** The image a recovered disc stream (networkLease) reads from. */
        @Volatile var discImageLease: String? = null
        @Volatile var subtitleLeases: List<String> = emptyList()
        val subtitleLocations = ConcurrentHashMap<String, String>() // original filename -> current lease
        val subtitleLanguages = ConcurrentHashMap<String, String>() // lease -> server language metadata
        val subtitleTrackIds = ConcurrentHashMap<String, Int>()
        val subtitleText = SubtitleTextSources(SubtitleCharsetDetector::detect)
        @Volatile var danmaku: Map<Int, String> = emptyMap()
        /** Picture subtitles beside a film without text ones. Only named: the player asks for the one it wants. */
        @Volatile var pictureSubtitles: List<String> = emptyList()
        @Volatile var subtitleEncodingLoad: SubtitleEncodingLoad? = null
        @Volatile var subtitleFileLoad: SubtitleFileLoad? = null
        @Volatile var subtitleMemoryId = ""
        @Volatile var searchClient: SubtitleSearchClient? = null
        @Volatile var exportTarget: SubtitleExport.Target? = null
        @Volatile var exportStop: CloudCancellation? = null
        val exportedNames = ConcurrentHashMap<String, String>()
        val searchRevision = AtomicInteger()
        fun downloadKey() = DownloadedSubtitleStore.videoKey(uri, subtitleMemoryId, discPlaylist)
        @Volatile var audioLeases: List<String> = emptyList()
        var cloudCompanionsStarted = false // GL thread; discovery starts after first published frame
        /** Only once MPV no longer reads them. */
        fun closeDescriptors() = synchronized(this) {
            listening?.close(); listening=null
            voiceClone?.close(); voiceClone=null
            narration?.close(); narration = null
            subtitleText.close()
            danmaku = emptyMap()
            MediaRadio.shared(context())?.reading(this, false)
            networkLease?.let(releaseNetwork); networkLease = null
            discImageLease?.let(releaseNetwork); discImageLease = null
            playbackLayout = null
            subtitleLeases.forEach(releaseNetwork); subtitleLeases = emptyList()
            audioLeases.forEach(releaseNetwork); audioLeases = emptyList()
            descriptor?.close(); descriptor = null
            mirrorDescriptor?.close(); mirrorDescriptor = null
            sidecars.forEach { runCatching { it.close() } }; sidecars = emptyList()
        }
        @Volatile var secondarySubtitleCommand = 0L
        @Volatile var subtitleCommand = 0L
        var nextStatusNs = 0L // GL only
    }
    /** Normal playback never probes the source again. Only a native alternating-seek signal
     * starts the bounded index check; a confirmed decision is consumed by one internal reopen. */
    private fun inspectInterleave(host: Host, status: JSONObject) {
        if (host.closing || stopped || host.insv != null || host.interleaveCheckStarted || host.interleavePolicy.sequential ||
            !status.optBoolean("network_interleave_suspect")) return
        host.interleaveCheckStarted = true
        worker.post {
            if (host.closing || stopped) return@post
            val decision = Mp4InterleavePolicy.inspectHttp(host.narrationPath) { host.closing || stopped }
            host.markStartup("interleave_checked_ms")
            if (host.closing || stopped) return@post
            val viewReady = decision.preferPlaybackView && decision.playbackLayout?.let { reservePlaybackView(host, it) } == true
            if (decision.sequential || viewReady) {
                val observed = runCatching { JSONObject(MpvSourceNative.status(host.handle)).optJSONObject("details")
                    ?.optDouble("position_seconds", 0.0) ?: 0.0 }.getOrDefault(0.0)
                host.interleaveRestartMs = maxOf(host.startMs, if (observed.isFinite())
                    (observed * 1000).coerceIn(0.0, Int.MAX_VALUE.toDouble()).toInt() else host.startMs)
                host.interleavePolicy = if (viewReady) decision.copy(regionCache = false, playbackLayout = null, diagnostic = "reinterleave_ready") else decision
                host.interleaveRetry = true
            } else {
                host.interleavePolicy = if (!decision.regionCache || enableNetworkReadCache(host.narrationPath, decision.audioChunks)) decision
                    else decision.copy(regionCache = false, diagnostic = "cache_unavailable")
                refreshPlayback() // Resume without reopening the decoder or changing demux order.
            }
        }
    }

    /** US8Z8X66: stored apart, and the region cache does not keep up (17 waits in 92 s on a fast network). One internal
     * reopen reads such a film in playing order. Every film that plays without waiting stays exactly as it was. */
    private fun reorderStarved(host: Host, status: JSONObject) {
        if (host.starvedView) {
            if (!host.starvedChecked && host.elapsedMs() > VIEW_PROVED_MS) {
                host.starvedChecked = true
                synchronized(playbackViewLock) { starvedUris.remove(host.uri) }
            }
            return
        }
        if (host.closing || stopped || host.starvedChecked || host.insv != null || host.playbackLayout != null || host.interleaveRetry ||
            !host.interleavePolicy.regionCache) return
        val waiting = status.optJSONObject("details")?.optString("paused_for_cache") == "yes"
        if (!host.starved.observe(System.nanoTime(), waiting, status.optLong("epoch_floor"))) return
        host.starvedChecked = true
        val first = synchronized(playbackViewLock) {
            if (starvedUris.size >= 64) starvedUris.remove(starvedUris.first())
            starvedUris.add(host.uri)
        }
        if (!first) return
        worker.post {
            if (host.closing || stopped) return@post
            val (layout, refused) = Mp4InterleavePolicy.starvedLayoutHttp(host.narrationPath) { host.closing || stopped }
            if (host.closing || stopped) return@post
            if (layout == null || !reservePlaybackView(host, layout)) {
                host.interleavePolicy = host.interleavePolicy.copy(diagnostic = "noninterleaved_tracks:" + refused.ifEmpty { "no_view" })
                return@post
            }
            val observed = runCatching { JSONObject(MpvSourceNative.status(host.handle)).optJSONObject("details")
                ?.optDouble("position_seconds", 0.0) ?: 0.0 }.getOrDefault(0.0)
            // Where the film is now, which may lie before the place it was opened at.
            host.interleaveRestartMs = if (observed.isFinite() && observed > 0)
                (observed * 1000).coerceIn(0.0, Int.MAX_VALUE.toDouble()).toInt() else host.startMs
            host.interleavePolicy = host.interleavePolicy.copy(regionCache = false, playbackLayout = null, diagnostic = STARVED_VIEW)
            host.interleaveRetry = true
        }
    }

    /** serial AWAIT_QUEUED: the file is already queued under this name (a sidecar handed to MPV at open or by
     *  cloud discovery, whose track has not appeared yet); wait for that track instead of adding it again. */
    private data class SubtitleFileLoad(val session: Int, val request: Int, val name: String,
                                        val serial: Long = 0, val location: String = "", val awaitUntil: Long = 0)
    private data class Lease(val ticket: DecodedFrameGate.Ticket, val pair: JSONObject,
                             val left: ByteBuffer, val right: ByteBuffer,
                             val producer: Long = 0L) // Borrowed MPV slot, released when this lease retires.
    private data class Alpha(val pair: JSONObject, val left: ByteBuffer, val right: ByteBuffer, var portraitPending: Boolean = false)
    /** depth: realtime 2D->3D on a mono source; its near map rides in the Alpha mask slot. Never with alpha. */
    private class Session(val scope: MediaSessionGate.Scope, val host: Host, private val requestedStereo: Boolean,
                          val profile: String, val alpha: Boolean, val vulkan: Boolean, val normalFastPath: Boolean,
                          private val requestedDepth: Boolean = false, private val requestedTopBottom: Boolean = false,
                          sourceEpochFloor: Long = 1) {
        @Volatile var spatial = false // the decoded source fixes its physical packing
        /** Threads of this session's matting model; 0: the GPU. Taken once: buffers and model follow it. */
        val alphaCpu = if (alpha) RvmNative.cpuThreads() else 0
        val stereo get() = spatial || requestedStereo
        val depth get() = requestedDepth && !spatial
        val topBottom get() = requestedTopBottom && !spatial
        val id get() = scope.decoderId
        val lock = Any()
        val disposed = AtomicBoolean(false)
        val display = PairDisplayGate(scope, depth = 2)
        val end = MpvEndGate(scope, alpha)
        val normal = FramePairGate(scope)
        @Volatile var model: RvmVideoProbe? = null
        @Volatile var depthModel: DepthVideoProbe? = null
        // 2D->3D view: eye-width fraction of the full parallax and the near value on the screen plane.
        @Volatile var depthShift = 0.035f
        @Volatile var depthConvergence = 0.35f
        @Volatile var depthForeground = 0f // -1..1, near_foreground.h
        /** Clockwise quarter turns of the screen (0..3): the pair separates the eyes across the turned picture. */
        @Volatile var depthTurns = 0
        @Volatile var depthEyes = 0
        // Publish all four margins together. The render thread may still be uploading a pair.
        @Volatile var depthTrim = FloatArray(4)
        /** Reductions Godot asked for (flat QIYU playback minifies the frame); sent to the renderer before a capture. */
        @Volatile var colorLevels = 0
        var colorLevelsSent = 0
        val depthViewQueued = AtomicBoolean(false)
        /** Both effects run a model on every presented frame and gate pairs through it. */
        val inference get() = alpha || depth
        /** Alpha plan B: frames fan out from the layer surface to RVM; masks go to the mask layer. */
        val layerAlpha get() = alpha && host.layer && host.frames != null
        val cadence = LayerAlphaCadence(LayerAlphaCadence.debugLimit()) // GL thread
        var layerMasks = 0L // GL thread
        var debugTicks = 0L // GL thread
        var audioDelay = 0.0 // seconds MPV delays the audio by: the layer's measured hold for masks
        var depthHoldMs: Double? = null // host lock: 2D->3D's hold as last measured
        /** Interpolation on the picture layer shows each frame this much later than it arrives (ms; Godot sets it). */
        @Volatile var pairDelayMs = 0.0
        @Volatile var pairDelaySet = false // from then on the delay follows it even before a hold was measured
        var maskLatencyMs = 0.0 // GL thread: capture -> mask on the layer, smoothed
        val captureNs = HashMap<Long, Long>() // GL thread: capture time of each Alpha layer token
        /** GPU copy: finished masks waiting for their frame to be drawn, and the one on the layer. The
         * memory saver holds no frames for the following mask, so it does not mix them. */
        val masks = LayerMaskSchedule<JSONObject>() // GL thread
        val masksMayBlend by lazy { !host.memorySaver && LayerMaskSchedule.debugBlend() }
        var maskBlends = 0L // GL thread: draws that mixed two masks
        var maskVectorDraws = 0L // GL thread: of those, draws that moved the masks along the motion (MaskMotionFields)
        val abAge = if (BuildConfig.RVM_DISTILL_AB && alpha) RvmAbTrace("mask_age_us") else null
        var abMaskCaptureNs = 0L
        var abMaskMixed = false
        var abLastPresented = -1L
        fun accepts(pair: JSONObject) = if (alpha) model?.acceptsPair(pair) == true else depthModel?.acceptsPair(pair) == true
        fun presented(pair: JSONObject) = if (alpha) model?.presented(pair) == true else depthModel?.presented(pair) == true
        @Volatile var roi: RoiController? = null // Alpha only; created with the renderer on the GL thread.
        val roiEnabled = alpha
        var zeroCopy = false // GL thread: the bridge stages inputs into AHardwareBuffers shared with MNN
        var portraitFailed = false // Shape failures retain the ordinary mono Alpha path.
        val portraitShots = PortraitShotDetector()
        val portraitThumbnail = ByteBuffer.allocateDirect(PortraitShotDetector.WIDTH * PortraitShotDetector.HEIGHT * 4)
        var textProtection: VideoTextProtection? = null
        var textProtectionFailure = ""
        var portraitDepth: PortraitDepth? = null
        var portraitDepthAllowed: Boolean? = null
        var borrow = false // GL thread: pairs show the MPV slot itself; no 8K copy per captured frame
        var copyingProducer = 0L // GL thread: producer lease held by the slot being staged
        @Volatile var renderer = 0L // GL only under lock
        var bridgeWaitLogged = false
        var bridgeWaitNs = 0L
        var owner: EGLContext? = null
        var copying: Pair<DecodedFrameGate.Ticket, Long>? = null
        var copyingPair: JSONObject? = null
        var pendingSource: JSONObject? = null // Retain producer lease until a consumer slot accepts the copy.
        var deferredCopies = 0L
        /** Draws that found the previous copy's GPU fence still pending; one copy is in flight, so
         * each such draw postpones the next capture by a frame. Diagnostics only. */
        var copyFenceWaits = 0L
        val leases = HashMap<Long, Lease>()
        // Host-copy model inputs: taken per capture, back when the lease retires. (Keyed by colour texture,
        // they grew by a pair per frame where each capture has a new texture, the layer path without
        // zero-copy: 256 MB of Java heap gone in seconds.)
        val buffers by lazy { MpvInputBuffers(dims[0], dims[1]) }
        val scoutBuffers = ArrayList<Pair<ByteBuffer, ByteBuffer>>() // a small ring: scout inputs are read at once
        val alphaUploads = HashMap<Long, Alpha>()
        val pairs = HashMap<Long, JSONObject>()
        val retiring = HashSet<Long>()
        var sourceEpoch = 0L
        val sourceEpochGate = MpvSourceEpochGate(sourceEpochFloor)
        var latestPair = ""
        var firstPair = false
        var captured = 0L
        var ownerDraws = 0L
        var uniquePostDrawFrames = 0L
        var lastPostDrawFrame = -1L
        var lastPostDrawEpoch = -1L
        var drawnToken = 0L
        var eyeLight: EyeFilmLight? = null
        /** 2D->3D: the depth graph of this generation (the setting when it was opened). */
        val depthSpec = DepthNative.videoModel()
        val dims = (if (depth) depthSpec.shape else profile).split('x').map { it.toInt() }
        val opaque by lazy {
            fun plane() = ByteBuffer.allocateDirect(dims[0]*dims[1]*4).order(ByteOrder.LITTLE_ENDIAN).also {
                for (i in 0 until dims[0]*dims[1]) it.putFloat(i*4, 1f)
            }
            plane() to plane()
        }
    }
    fun supported() = !stopped && MpvSourceNative.supported()
    fun captureOwner(id: Int): Long = sessions[id]?.takeIf { active(it) && !it.host.closing }
        ?.host?.handle?.takeIf { it>0 }?.let { MpvSourceNative.captureOwner(it) } ?: 0L
    fun captureAudioFlush(id: Int){sessions[id]?.host?.narration?.captureFlush()}
    /** User setting: decoded color width cap for sources opened from now on (0 = source size). */
    @Volatile var outputWidthCap = 0
    /** The film is a fisheye one shown on the sphere layer: how the layer copy unrolls it (LayerCopy.lensSize's
     * values), or null. Godot sets it before an open and when the angle or the layout changes. */
    @Volatile var layerLens: FloatArray? = null
    /** The same for Insta360 panoramas: Auto leaves them their detail on every headset (0 = the lenses' own). */
    @Volatile var insvWidthCap = 0
    /** Picture quality mode for the files opened next: plain layer playback goes through the layer copy,
     * which sharpens and grades it (LayerCopy). Alpha and 2D to 3D are unaffected. */
    @Volatile var pictureQuality = false
    /** RGBA frames instead of the decoder image for the source opened next (Host.rgbaFrames). Set per open. */
    @Volatile var rgbaFramesNext = false
    /** Insta360 recordings: hold the picture still by the camera's recorded attitude. Applies at once. */
    @Volatile var insvSteady = true
        set(value) {
            field = value
            hosts.forEach { host -> host.insv?.let { InsvNative.steady(it.handle, value) } }
        }
    /** The film at [path], or the camera's preview of it, with the path to play. [folder] finds the file of the other
     * lens, where each has its own. [named] false: only a renamed file's name hints at a recording. Null once the
     * session has ended; throws the reason a film cannot be shown. */
    private fun openInsv(app: Context, session: Session, path: String, folder: InsvFolder?, named: Boolean, tlsCaFile: String,
                         proxyUrl: String, startMs: Int): Pair<String, InsvPreflight.Film>? {
        val host = session.host
        val network = path.startsWith("http://") || path.startsWith("https://")
        host.insvAheadMiB = if (network) maxOf(64, networkCacheMiB(app, true, session.inference, host.memorySaver) / 2) else 0
        fun once(from: String, beside: String, dual: Boolean): InsvPreflight.Film {
            val probe = synchronized(host) {
                check(!host.closing && !stopped) { "Insta360 probe cancelled" }
                MpvSourceNative.beginDiscProbe().also { host.discProbe = it }
            }
            try {
                return InsvPreflight.parse(InsvNative.open(probe, from, beside, tlsCaFile, proxyUrl, dual, named, startMs.toLong(), host.insvAheadMiB))
            } finally {
                synchronized(host) { host.discProbe = 0 }
                MpvSourceNative.closeDiscProbe(probe)
            }
        }
        /** Another file of the recording, kept open until the film closes. */
        fun beside(file: String?): String? {
            val track = file?.let { folder?.open(it) } ?: return null
            val loopback = track.location.startsWith("http://127.0.0.1:")
            synchronized(host) {
                if (host.closing || stopped) {
                    track.descriptor?.close()
                    if (loopback) releaseNetwork(track.location)
                    return null
                }
                track.descriptor?.let { host.sidecars = host.sidecars + it }
                if (loopback) host.audioLeases = host.audioLeases + track.location
            }
            return track.location
        }
        val dual = debugProperty("debug.vrpp.insv.dual") != "0"
        val name = folder?.name.orEmpty()
        val listed = folder?.names.orEmpty()
        val otherName = InsvPreflight.otherLens(name)
        var main = path
        var other = ""
        if (InsvPreflight.secondLens(name)) beside(otherName)?.let { main = it; other = path }
        else if (listed.any { it.equals(otherName, true) }) other = beside(otherName).orEmpty()
        fun preview(): Pair<String, InsvPreflight.Film>? = beside(InsvPreflight.preview(name, listed))?.let { small ->
            try { small to once(small, "", false).copy(preview = true) }
            catch (refused: InsvPreflight.Refused) { android.util.Log.w("QuestInsv", "Preview not usable: ${refused.message}"); null }
        }
        // Every headset is given the original: a Quest 2 decodes both lenses of an X6 (3840x3840 at 30 fps each)
        // without a drop. Where the second decoder does not start, the camera's preview plays in its place below.
        if (!dual) preview()?.let { return it }
        if (named && network) sharePairedReads(main)
        var film = runCatching { once(main, other, dual) }
        fun refusal() = film.exceptionOrNull()?.let { it as? InsvPreflight.Refused ?: throw it }
        if (host.closing || stopped) return null
        refusal()?.let { android.util.Log.w("QuestInsv", "Not opened: ${it.message}") }
        // A folder known only in part, or not at all: ask for the other lens by its name.
        if (refusal()?.reason == "one_lens" && other.isEmpty()) beside(otherName)?.let { other = it; film = runCatching { once(main, other, dual) } }
        if (refusal()?.reason in setOf("unreadable", "other_unreadable") && !host.closing && !stopped) film = runCatching { once(main, other, dual) }
        val value = film.getOrNull()
        if (value != null) {
            // Only now known to be two tracks of one file: its second reader has to start on the shared bytes.
            if (!named && network && value.twoTracks && !value.twoFiles && sharePairedReads(main)) {
                InsvNative.close(value.handle)
                return main to once(main, other, dual)
            }
            return main to value
        }
        val reason = refusal()?.reason
        if (dual && reason in setOf("second_decoder", "one_lens", "other_unreadable"))
            preview()?.let { return it.first to it.second.copy(lensMissing = reason == "one_lens") }
        if (host.closing || stopped) return null
        val refused = refusal()!!.let { if (it.reason != "one_lens") it else
            InsvPreflight.Refused(it.reason, "${it.detail}; ${InsvPreflight.lensSearch(name, listed)}") }
        if (refused.reason == "one_lens") android.util.Log.w("QuestInsv", "Other lens missing: ${refused.detail}")
        throw PlaybackFailureException(InsvPreflight.failure(refused, host.remote, InsvPreflight.dji(name) || InsvPreflight.dji(path)))
    }
    /** Memory saver (low-memory headsets or the user's choice), for sources opened from now on: Alpha
     * holds packed copies instead of decoder buffers and keeps a smaller network cache. */
    @Volatile var memorySaver = false
    /** User setting: Alpha passthrough reads the source at this rate, one RVM pair per presented frame. */
    @Volatile private var alphaFps = RVM_VIDEO_FPS
    private val uncappedRvmComparison = BuildConfig.RVM_DISTILL_AB && debugProperty("debug.vrpp.rvm.uncapped") == "1"
    private val alphaRateLimit: Int get() = if (uncappedRvmComparison) 0 else alphaFps
    /** The player's Alpha edge: mask values remapped from [low, high] to [0, 1] (0, 1: unchanged). */
    @Volatile private var alphaEdge = floatArrayOf(0f, 1f)
    /** User setting: a frame between two masks mixes them (frames are then held one mask longer). */
    @Volatile var alphaMaskBlend = true
    fun setAlphaEdge(low: Double, high: Double): Boolean {
        if (!low.isFinite() || !high.isFinite() || low < 0.0 || high > 1.0 || high - low < 0.01) return false
        alphaEdge = floatArrayOf(low.toFloat(), high.toFloat())
        return true
    }
    /** MPV's cadence cap is atomic and resets its decimation on change, so a running session follows at once. */
    fun setAlphaFps(fps: Int): Boolean {
        if (fps !in ALPHA_FPS_RANGE) return false
        alphaFps = fps
        sessions.values.filter { it.alpha && active(it) }.forEach { session ->
            val handle = session.host.handle
            if (handle > 0) runCatching { MpvSourceNative.setFrameCap(handle, frameCap(session)) }
        }
        return true
    }
    /** 512 MiB (~40 s of 100 Mbit/s 8K) only for remote playback without Alpha/2D->3D
     * and with memory to spare; Alpha's held frames leave Quest 3 under 1 GB free. */
    private fun networkCacheMiB(app: Context, remote: Boolean, inference: Boolean, saver: Boolean): Int {
        // About 8 s of 100 Mbit/s: enough to ride out Wi-Fi dips on a headset short of memory.
        if (remote && inference && saver) return 96
        if (!remote || inference) return 256
        val memory = ActivityManager.MemoryInfo()
        (app.getSystemService(Context.ACTIVITY_SERVICE) as? ActivityManager)?.getMemoryInfo(memory) ?: return 256
        return if (!memory.lowMemory && memory.availMem >= 3L shl 30) 512 else 256
    }
    private fun frameCap(session: Session) = if (BuildConfig.DEBUG && debugFrameCapOverride >= 0) debugFrameCapOverride
        // 2D->3D shows every frame with the latest depth map; only Alpha needs one result per frame.
        else if (session.alpha && !session.layerAlpha) alphaRateLimit else 0
    private fun active(session: Session) = !stopped && !session.disposed.get() && gate.accepts(session.id)
    /** Decor pictures may wait. Don't queue their still inference ahead of a playing depth video. */
    fun playingDepth(): Boolean = sessions.values.any { it.depth && it.host.playing && !it.host.closing && active(it) }
    private fun event(name: String, session: Session, json: JSONObject) {
        json.put("session_id", session.id).put("logical_session_id", session.scope.logicalSessionId)
            .put("generation", session.scope.generation).put("backend", "Android_libmpv")
        emit(name, session.id, json.toString())
    }
    /** Sessions not yet disposed. A disposed one stays in [sessions] until the display lets go of its last frame
     * (cleanup on the GL thread); it holds no decoder slot a new open needs, and its render bridge is waited for
     * in [draw]. Counting it refused opens long after the previous video closed (12 s later). */
    private fun liveSessions() = sessions.values.count { !it.disposed.get() }
    /** Every refused open says why, in the diagnostic log (the player only shows "still closing"). */
    private fun rejectOpen(reason: String, uri: String): Int {
        runCatching {
            val held = JSONObject()
            sessions.values.take(6).forEach { held.put(it.id.toString(), "disposed=${if (it.disposed.get()) 1 else 0} " +
                "claims=${it.display.claimedCount()} pins=${it.display.pinnedCount()} retiring=${it.retiring.size} " +
                "bridge=${if (it.renderer > 0) 1 else 0} closing=${if (it.host.closing) 1 else 0}") }
            val report = JSONObject().put("kind", "open_rejected").put("reason", reason)
                .put("scheme", MpvSourceDiagnostics.scheme(uri)).put("sessions", sessions.size)
                .put("live_sessions", liveSessions()).put("held", held)
            android.util.Log.w("QuestPlayer", "Open rejected: $report")
            emitSource(0, report)
        }
        return -1
    }
    @Synchronized fun open(uri: String, startMs: Int, stereo: Boolean, profile: String,
                           alpha: Boolean, vulkan: Boolean, hardware: Boolean = true, audio: Boolean = true,
                           depth: Boolean = false, topBottom: Boolean = false, exactSeek: Boolean = false, layer: Boolean = false,
                           networkInterleaveCompat: Boolean = false, discPlaylist: Int = -1,
                           frameSequential: Boolean = false, silent: Boolean = false): Int {
        val refused = when {
            stopped -> "stopped"
            !MpvSourceNative.supported() -> "unsupported"
            liveSessions() >= 2 -> "sessions"
            startMs < 0 -> "start"
            profile !in RvmProfiles.keys -> "profile"
            depth && (alpha || stereo) -> "depth_combo"
            !MpvInputUri.accepts(uri) -> "uri"
            discPlaylist !in -2..99999 -> "disc_title"
            else -> null
        }
        if (refused != null) return rejectOpen(refused, uri)
        val id = gate.begin(); if (id <= 0) return rejectOpen("gate", uri)
        val pendingView = synchronized(playbackViewLock) { pendingPlaybackView.also { pendingPlaybackView = null } }
        val preparedView = pendingView?.takeIf { networkInterleaveCompat && it.uri == uri }
        if (pendingView != null && preparedView == null) releaseNetwork(pendingView.url)
        if (!networkInterleaveCompat) playbackViewUri = ""
        // Compositor layers carry normal playback; Alpha only in the plan B prototype (its mask becomes a
        // compositor mask layer). 2D->3D composes in Godot's shader.
        val alphaLayer = alpha && layerAlpha()
        // Only a verified view must resume exactly. Preserve the user's seek
        // policy for ordinary files and the older leading-audio compatibility.
        val host = Host(id, uri, startMs, hardware, audio, exactSeek || preparedView != null, outputWidthCap,
            layer && hardware && !depth && (!alpha || alphaLayer), alphaLayer && layer && hardware)
        host.playbackLayout = preparedView?.layout
        host.starvedView = preparedView != null && synchronized(playbackViewLock) { uri in starvedUris }
        host.memorySaver = memorySaver
        // Alpha on the layer takes the mode too, except with the memory saver: its packed copies are 8-bit
        // and made before their delay, away from where the head will look.
        host.quality = pictureQuality && host.layerRequested && !(alpha && memorySaver)
        host.rgbaFrames = rgbaFramesNext && !host.layerRequested
        host.discPlaylist = discPlaylist
        host.frameSequential = frameSequential
        host.networkLease = preparedView?.url
        host.interleaveCheckStarted = preparedView != null
        host.interleavePolicy = if (preparedView != null) Mp4InterleavePolicy.Decision(diagnostic = "reinterleaved_view")
            else Mp4InterleavePolicy.Decision(networkInterleaveCompat && playbackViewUri != uri)
        if (host.alphaLayer) layerMask = "0 0 0"
        val scope = gate.current(id) ?: run { host.closeDescriptors(); return rejectOpen("gate_scope", uri) }
        val session = Session(scope, host, stereo, profile, alpha, vulkan, debugNormalFastPath, depth,
            stereo && topBottom)
        sessions[id] = session; hosts.add(host)
        if (uri.startsWith("cloud://")) host.sourceCancellation.mark("worker_submit")
        // Diagnostics only: an earlier source still closing holds a native slot this open may wait on.
        runCatching { stuckCloses(host).firstOrNull()?.let { oldest ->
            emitSource(id, JSONObject().put("kind", "open_with_stuck_source").put("scheme", MpvSourceDiagnostics.scheme(uri))
                .put("layer_requested", host.layerRequested).put("stuck_sources", stuckCloses(host).size)
                .put("oldest_stuck_ms", closingMs(oldest)))
        } }
        sessions.values.filter { it.id != id }.forEach { dispose(it, true, "replaced") }
        prepareModel(session)
        worker.post {
            try {
                if (uri.startsWith("cloud://")) host.sourceCancellation.mark("worker_started")
                host.markStartup("worker_started_ms")
                if (host.closing || stopped) return@post
                if (!awaitBrowserRelease()) {
                    fail(session, "BROWSER_MEDIA_RELEASE_TIMEOUT", IllegalStateException("Browser session release did not finish"))
                    return@post
                }
                if (host.closing || stopped) return@post
                host.markStartup("browser_release_ms")
                val app = context() ?: error("Activity unavailable")
                // Keep Host.uri (history, modes and companions) on the shortcut, resolving only the input.
                dolbyMultiview // once, on this worker: the native source reads the answer
                val mirror = uri.startsWith("airplayvideo://")
                if (Uri.parse(uri).scheme in NETWORK_SCHEMES) MediaRadio.shared(context())?.reading(host, true)
                val resolved = if (mirror) uri else preparedView?.url ?: resolveNetwork(uri, host.sourceCancellation)
                val source = Uri.parse(resolved)
                // A local .strm file names an address elsewhere; the relay's own address is no sign of that.
                if (source.scheme in setOf("http", "https") && source.host != "127.0.0.1") MediaRadio.shared(context())?.reading(host, true)
                host.remote = host.remote || source.scheme in setOf("http", "https", "smb", "cloud", "medialib")
                host.loadingPhase = "reading"
                if (resolved != uri || source.scheme in setOf("medialib", "cloud", "smb")) host.networkLease = resolved
                var path = if (mirror) {
                    val pipe = openAirplay(uri) ?: error("AirPlay source unavailable")
                    synchronized(host) {
                        if (host.closing || stopped) { pipe.close(); return@post }
                        host.mirrorDescriptor = pipe
                    }
                    "fd://${pipe.fd}"
                } else if (source.scheme == "file") source.path ?: error("Local file path unavailable")
                else if (source.scheme in setOf("http", "https")) resolved else {
                    val file = StorageDocumentReader.open(app.contentResolver, source)
                    host.descriptor = file
                    "fd://${file.descriptor.fd}"
                }
                host.markStartup("source_resolved_ms")
                val tlsCaFile = MpvTlsTrust.forInput(app, path)
                // Select once on the worker, after resolving .strm, aliases and local stream leases.
                // The MPV handle and all independent header probes must use the same route.
                val proxyUrl = NetworkProxy.playback.proxyUrlFor(path)
                host.subtitleText.usePictures(NativeSubtitleFile.pictures(app.cacheDir))
                if (proxyUrl.isNotEmpty()) host.subtitleText.useDescriptors { bytes -> NativeSubtitleFile.open(app.cacheDir, bytes) }
                val documentName = if (source.scheme == "content") StorageDocumentReader.displayName(app.contentResolver, source).orEmpty() else ""
                var iso = Uri.parse(path).path.orEmpty().lowercase().endsWith(".iso") ||
                    source.path.orEmpty().lowercase().endsWith(".iso") || documentName.lowercase().endsWith(".iso")
                if (iso) host.loadingPhase = "reading_disc"
                // 4CD8C979: without the all-files permission a picked image can be read through the handle the
                // system gave, but every disc reader opens its own and is refused. They read it over the loopback.
                val image = host.descriptor?.descriptor
                if (iso && image != null && path.startsWith("fd://") && !DiscDescriptor.reopens(image.fd)) {
                    val lease = runCatching { discImage(image) }.getOrNull()
                    android.util.Log.i("QuestMpvIso", "Disc image cannot be opened again (all_files=" +
                        (if (android.os.Build.VERSION.SDK_INT >= 30 && android.os.Environment.isExternalStorageManager()) 1 else 0) +
                        "); " + if (lease != null) "reading through its handle" else "its handle is unreadable")
                    if (lease != null) { synchronized(host) { host.discImageLease = lease }; path = lease }
                }
                val disc = if (iso) {
                    // A menu session is sized and described by the disc's default preflight.
                    val result = try { DiscPreflight.probe(uri, path, maxOf(-1, host.discPlaylist)) { input, playlist ->
                        fun once(): String {
                            val probe = synchronized(host) {
                                check(!host.closing && !stopped) { "Disc probe cancelled" }
                                MpvSourceNative.beginDiscProbe().also { host.discProbe = it }
                            }
                            try { return MpvSourceNative.probeDisc(probe, input, playlist) }
                            finally {
                                synchronized(host) { host.discProbe = 0 }
                                MpvSourceNative.closeDiscProbe(probe)
                            }
                        }
                        try { once() }
                        catch (first: IllegalStateException) {
                            var failure = first
                            if (host.closing || stopped || failure.message?.startsWith("Disc preflight ") != true) throw failure
                            if (DiscPreflightRetry.worthRetry(input, failure.message.orEmpty())) {
                                // A drive read that stalled once (115: one 20 s range, ) fails the whole
                                // preflight; the blocks already read are cached, so a second pass is cheap.
                                android.util.Log.w("QuestMpvIso", "Preflight read failed; retrying once: " +
                                    DiscPreflightRetry.code(failure.message.orEmpty()))
                                host.preflightRetried = true
                                try { return@probe once() }
                                catch (again: IllegalStateException) {
                                    if (host.closing || stopped || again.message?.startsWith("Disc preflight ") != true) throw again
                                    failure = again
                                }
                            }
                            // The data itself repeats at different offsets. Neither rereading the
                            // directory nor rebuilding a stream over the same offsets can help.
                            if (DiscPreflightRetry.repeatingVolume(failure.message.orEmpty())) throw PlaybackFailureException(
                                PlaybackFailure("disc_image_incomplete", "parsing", failure.message.orEmpty()), failure)
                            // Unreadable volume: say what the input actually held (format markers only).
                            val (check, contents) = DiscVolumeCheck.examine(input)
                            android.util.Log.w("QuestMpvIso", "$check contents=${contents.name.lowercase()}")
                            val navigation = if (DiscNavigationCheck.applies(failure.message.orEmpty()))
                                DiscNavigationCheck.inspect(input) else null
                            if (navigation != null) android.util.Log.w("QuestMpvIso", navigation.line)
                            // The cause first: the report keeps only the start of a long detail.
                            val detail = listOfNotNull(failure.message, navigation?.line, check,
                                if (host.preflightRetried) "retried" else null).joinToString("; ")
                            // An image whose end was never written has no titles to open; name it. The film itself may still play (below).
                            if (navigation?.incomplete == true) throw PlaybackFailureException(
                                PlaybackFailure("disc_image_incomplete", "parsing", detail), failure)
                            when (contents) {
                                DiscVolumeCheck.Contents.FILM -> throw PlaybackFailureException(PlaybackFailure(FILM_NAMED_ISO, "parsing", detail), failure)
                                DiscVolumeCheck.Contents.NOT_A_DISC -> throw PlaybackFailureException(PlaybackFailure("not_a_disc", "parsing", detail), failure)
                                DiscVolumeCheck.Contents.BLANK -> throw PlaybackFailureException(PlaybackFailure("media_blank", "parsing", detail), failure)
                                DiscVolumeCheck.Contents.UNKNOWN -> throw IllegalStateException(detail, failure)
                            }
                        }
                    } } catch (failure: PlaybackFailureException) {
                        if (failure.failure.reason == FILM_NAMED_ISO && !host.closing && !stopped) {
                            android.util.Log.i("QuestMpvIso", "An ordinary film named as a disc image; playing it as a film")
                            finishIsoPreflight(path)
                            iso = false
                        } else {
                            if (failure.failure.reason != "disc_image_incomplete" || host.closing || stopped ||
                                DiscPreflightRetry.repeatingVolume(failure.failure.detail)) throw failure
                            // No menu, titles or chapters, and the end may be missing, but the film is there to watch.
                            val plan = DiscStreamRecovery.inspect(path) ?: throw failure
                            val stream = recoveredDisc(path, plan) ?: throw failure
                            synchronized(host) { host.discImageLease = host.networkLease ?: host.discImageLease; host.networkLease = stream }
                            android.util.Log.i("QuestMpvIso", "Disc navigation blank; playing the main clip: " +
                                "${if (plan.views != null) "two views" else "one view"}, ${plan.base.size} extents, ${plan.size} bytes")
                            path = stream; iso = false
                        }
                        null
                    }
                    // A failed/cancelled reader may still be unwinding network
                    // IO. Do not wait on its metadata lock just to protect a
                    // cache which will never be used for playback.
                    if (host.closing || stopped) return@post
                    if (result != null) finishIsoPreflight(path)
                    result
                } else null
                val mkv = if (!iso && MkvMvcPreflight.candidate(uri, resolved, path, documentName)) {
                    MkvMvcPreflight.inspect({
                        val probe = synchronized(host) {
                            check(!host.closing && !stopped) { "MKV probe cancelled" }
                            MpvSourceNative.beginDiscProbe().also { host.discProbe = it }
                        }
                        try { MpvSourceNative.probeMkvMvc(probe, path, tlsCaFile, proxyUrl) }
                        finally {
                            synchronized(host) { host.discProbe = 0 }
                            MpvSourceNative.closeDiscProbe(probe)
                        }
                    }) { android.util.Log.w("QuestPlayer", "MKV header unavailable; using ordinary playback", it) }
                } else null
                if (host.closing || stopped) return@post
                // 3D camcorder and tsMuxeR transport streams. Only a stream that carries both MVC views and
                // gave a decoded stereo picture takes the paired-frame route; every other .mts/.m2ts/.ts, and
                // any failure here, plays exactly as before. adb shell setprop debug.vrpp.mvc.ts 0 skips this.
                val tsMvc = if (!iso && !mirror && mkv == null && debugProperty("debug.vrpp.mvc.ts") != "0" &&
                    TsMvcPreflight.candidate(uri, resolved, path, documentName)) {
                    TsMvcPreflight.inspect({
                        val probe = synchronized(host) {
                            check(!host.closing && !stopped) { "TS probe cancelled" }
                            MpvSourceNative.beginDiscProbe().also { host.discProbe = it }
                        }
                        try { MpvSourceNative.probeTsMvc(probe, path, tlsCaFile, proxyUrl) }
                        finally {
                            synchronized(host) { host.discProbe = 0 }
                            MpvSourceNative.closeDiscProbe(probe)
                        }
                    }, { android.util.Log.w("QuestPlayer", "TS header unavailable; using ordinary playback", it) },
                        { android.util.Log.i("QuestPlayer", "MVC transport stream stays on ordinary playback: $it") })
                } else null
                if (host.closing || stopped) return@post
                // Frame-sequential 3D (eyes alternate frame by frame in an ordinary track). Asked for by the owner
                // only; the preflight measures the frame grid the pairing filter needs. A file it cannot pair, and
                // any failure here, plays as before, and the frames then do not carry the paired packing.
                // adb shell setprop debug.vrpp.fs3d 0 turns pairing and the tag detection off.
                // Insta360 originals: found by name, then by the calibration in the file. The other lens gets a
                // decoder of its own; what cannot be stitched says so, since a raw lens picture is no fallback.
                // A DLNA item's address is another question to its server: only for a file that looks like one.
                val folder = if (iso || mirror || (uri.startsWith("dlna:") && !InsvPreflight.candidate(resolved))) null else insvFolder(uri)
                val insvNamed = !iso && !mirror && InsvPreflight.candidate(uri, resolved, path, documentName, folder?.name.orEmpty())
                val film = if (insvNamed || (folder != null && InsvPreflight.renamed(folder.name))) {
                    try { openInsv(app, session, path, folder, insvNamed, tlsCaFile, proxyUrl, startMs) ?: return@post }
                    catch (refused: PlaybackFailureException) {
                        if (insvNamed) throw refused
                        host.insvAheadMiB = 0
                        null // a flat clip of the camera, or something else by that name
                    }
                } else null
                if (film != null) {
                    path = film.first; host.insv = film.second
                    host.insvWidth = debugInt("debug.vrpp.insv.width", 0).takeIf { it in 1024..8192 }?.let { it / 8 * 8 }
                        ?: InsvPreflight.outputWidth(film.second.panoramaWidth, insvWidthCap, host.layerRequested)
                    InsvNative.steady(film.second.handle, insvSteady)
                    host.quality = false // the copy draws the panorama in place of the picture settings' work
                    android.util.Log.i("QuestInsv", "${film.second.camera}: ${film.second.panoramaWidth} wide drawn at ${host.insvWidth}, " +
                        "tracks=${if (film.second.twoTracks) 2 else 1} files=${if (film.second.twoFiles) 2 else 1} ahead=${host.insvAheadMiB} attitude=${film.second.canSteady} preview=${film.second.preview} layer=${host.layerRequested}")
                }
                if (host.closing || stopped) return@post
                val fs3dAllowed = !iso && !mirror && host.insv == null && mkv == null && tsMvc == null && debugProperty("debug.vrpp.fs3d") != "0"
                val fs3d = if (host.frameSequential && fs3dAllowed) {
                    FrameSequentialPreflight.inspect({
                        val probe = synchronized(host) {
                            check(!host.closing && !stopped) { "Stereo probe cancelled" }
                            MpvSourceNative.beginDiscProbe().also { host.discProbe = it }
                        }
                        try { MpvSourceNative.probeFrameSequential(probe, path, tlsCaFile, proxyUrl) }
                        finally {
                            synchronized(host) { host.discProbe = 0 }
                            MpvSourceNative.closeDiscProbe(probe)
                        }
                    }, { android.util.Log.w("QuestPlayer", "Frame-sequential preflight failed; using ordinary playback", it) },
                        { android.util.Log.i("QuestPlayer", "Frame-sequential pairing unavailable: $it") })
                } else null
                if (fs3d != null) android.util.Log.i("QuestPlayer", "Frame-sequential 3D: ${fs3d.width}x${fs3d.height} paired, ${fs3d.spec}" +
                    if (fs3d.tagged) " (tagged)" else "")
                if (host.closing || stopped) return@post
                host.markStartup("mvc_header_ms")
                host.discInput=iso
                if (disc != null && host.discPlaylist == -2) {
                    if (disc.mvc || JSONObject(disc.json).optString("menu") !in setOf("hdmv", "dvd")) error("Disc menu unavailable")
                    host.discTitles = disc.json
                } else if (disc != null) {
                    // A default open plays the selected title explicitly from here on (narration readers too).
                    host.discPlaylist = disc.playlist; host.discTitles = disc.json
                }
                host.loadingPhase = "preparing"
                val nativePath = if (iso && path.startsWith("fd://")) "/proc/self/fd/${path.removePrefix("fd://")}" else path
                host.narrationPath = nativePath; host.narrationCa = tlsCaFile
                val surfaceWidth = disc?.width ?: mkv?.width ?: tsMvc?.width ?: fs3d?.width ?: host.insv?.let { host.insvWidth } ?: LAYER_SURFACE_SIZE
                val surfaceHeight = disc?.height ?: mkv?.height ?: tsMvc?.height ?: fs3d?.height ?: host.insv?.let { host.insvWidth / 2 } ?: LAYER_SURFACE_SIZE
                // Extra audio is optional: a failed lookup plays the video without it.
                val deferCloud = Uri.parse(uri).scheme == "cloud"
                val extra = if (audio && !deferCloud && !mirror) sidecarAudio(uri) else emptyList()
                host.listeningPrimaryAudio = extra.singleOrNull()?.takeIf { it.requiredPrimary }?.location.orEmpty()
                host.markStartup("audio_sidecars_resolved_ms")
                host.sidecars = host.sidecars + extra.mapNotNull { it.descriptor }
                host.audioLeases = host.audioLeases + extra.filter { it.location.startsWith("http://127.0.0.1:") }.map { it.location }
                if (!iso && !mirror) host.exportTarget = runCatching { subtitleTarget(uri) }.getOrNull()
                val captions = if (deferCloud || mirror) emptyList() else discoverSubtitles(host, resolved)
                host.subtitleMemoryId = runCatching { subtitleIdentity(uri) }.getOrDefault("")
                host.markStartup("subtitle_sidecars_resolved_ms")
                host.subtitleLeases = captions.map { it.location }
                captions.filter { it.language.isNotBlank() }.forEach { host.subtitleLanguages[it.location] = it.language }
                if (SidecarSubtitles.supportsDirectory(uri)) captions.forEach { host.subtitleLocations[it.title] = it.location }
                if (host.closing || stopped) { host.closeDescriptors(); return@post }
                val surfaceReleaseWait = RunningWait(10_000L)
                render(object : Runnable {
                    override fun run() {
                        if (host.closing || stopped) return
                        // A layer return followed at once by an eye-buffer reopen leaves two sources
                        // still terminating (Quest 3, 2026-11-09): wait for a slot like the Surface below.
                        val output = layerSurfaceLease.selectOutput(host, host.layerRequested,
                            closingSourcesFillSlots(host), surfaceReleaseWait.expired(android.os.SystemClock.elapsedRealtime()))
                        when (output) {
                            VideoSurfaceLease.Output.WAIT -> {
                                worker.postDelayed({ render(this) }, 16L)
                                return
                            }
                            VideoSurfaceLease.Output.SLOTS_FULL -> {
                                fail(session, "MPV_SOURCE_START_FAILED", IllegalStateException("MPV source capacity exhausted"))
                                return
                            }
                            VideoSurfaceLease.Output.SURFACE_TIMEOUT -> {
                                // The XR swapchain backs MediaCodec. RequestClose is asynchronous: never destroy
                                // its Surface while the preceding decoder can still write. Where that source
                                // waits is in the exported log (mpv_source_diagnostic close_stuck).
                                fail(session, "MPV_SURFACE_RELEASE_TIMEOUT", IllegalStateException("Previous decoder Surface is still closing"))
                                return
                            }
                            VideoSurfaceLease.Output.EYE_BUFFER, VideoSurfaceLease.Output.LAYER -> Unit
                        }
                        try {
                            host.owner = EGL14.eglGetCurrentContext()
                            host.markStartup("native_create_started_ms")
                            if (output == VideoSurfaceLease.Output.LAYER) {
                                host.layerSurface = runCatching { VideoLayerNative.createSurface(surfaceWidth, surfaceHeight) }
                                    .onFailure { android.util.Log.w("QuestPlayer", "Video layer surface unavailable", it) }.getOrNull()
                                host.layer = host.layerSurface != null
                                if (!host.layer) layerSurfaceLease.release(host) {}
                                // Alpha on the layer always copies: the hand-off made the decoder allocate a buffer per frame.
                                // Where the output cap shrinks the picture the copy reports it (scaled_down) and Godot
                                // turns the mode off for the file: the decoder's own surface shows more than that copy.
                                val quality = host.quality
                                val film = host.insv
                                if (host.layer && (film != null || host.debugCopy || host.viewProbe || host.alphaLayer || quality)) host.copy = runCatching {
                                    LayerCopy(host.layerSurface!!, surfaceWidth, surfaceHeight, host.copyFlip, holdable = host.alphaLayer,
                                        heldLimit = debugInt("debug.vrpp.layer.held", LayerCopy.HELD_LIMIT).coerceIn(2, LayerCopy.HELD_LIMIT),
                                        // The output resolution setting caps the compositor window as it caps the RGBA frames.
                                        maxOutputWidth = debugInt("debug.vrpp.layer.window_max", host.maxWidth),
                                        compact = debugProperty("debug.vrpp.layer.compact").let { if (BuildConfig.DEBUG && it.isNotEmpty()) it == "1" else host.memorySaver },
                                        quality = quality,
                                        // Debug A/B of the copy's parts, plain playback only.
                                        deep = !host.alphaLayer && (film?.tenBit == true || debugInt("debug.vrpp.layer.deep", 0) == 1),
                                        sharpen = if (host.alphaLayer) 0f else debugInt("debug.vrpp.layer.sharpen", 0).coerceIn(0, 100) / 100f,
                                        windowDegrees = debugInt("debug.vrpp.layer.window", 0).coerceIn(0, 180).toFloat(),
                                        budgetMs = debugInt("debug.vrpp.layer.budget", (LayerCopy.DEFAULT_BUDGET_MS * 10).toInt()).coerceIn(10, 200) / 10.0,
                                        tint = debugInt("debug.vrpp.layer.tint", 0) == 1, viewProbe = host.viewProbe && film == null,
                                        insv = film?.handle ?: 0L, insvWidth = host.insvWidth, lens = { if (film == null) layerLens else null })
                                        .also { it.keepFrames = host.alphaLayer; it.speed = host.speed }
                                }.onFailure { android.util.Log.w("QuestPlayer", "Layer copy unavailable", it) }.getOrNull()
                                check(film == null || !host.layer || host.copy != null) { "Insta360 panorama needs the layer copy" }
                                if (host.layer && host.copy == null && host.debugFanout) host.fanout = runCatching {
                                    LayerFanout(host.layerSurface!!, surfaceWidth, surfaceHeight, holdable = host.alphaLayer).also { it.keepFrames = host.alphaLayer }
                                }.onFailure { android.util.Log.w("QuestPlayer", "Layer fan-out unavailable", it) }.getOrNull()
                            }
                            host.handle = MpvSourceNative.create(app, nativePath, startMs, hardware, audio, host.maxWidth,
                                extra.flatMap { listOf(it.location, it.title) }.toTypedArray(),
                                captions.flatMap { listOf(it.location, it.title) }.toTypedArray(), host.exactStart,
                                if (host.layer) host.copy?.surface ?: host.fanout?.surface ?: host.layerSurface else null, disc?.mvc == true || mkv != null || tsMvc != null || fs3d != null, surfaceWidth, surfaceHeight, iso, tlsCaFile,
                                host.interleavePolicy.sequential, if (iso) host.discPlaylist else -1,
                                host.insvAheadMiB.takeIf { host.insv != null && it > 0 } ?: networkCacheMiB(app, host.remote, session.inference, host.memorySaver),
                                requiredPrimaryAudio = extra.any { it.requiredPrimary }, liveMirror = mirror, tsMvc = tsMvc != null,
                                frameSequential = fs3d?.spec.orEmpty(), detectFrameSequential = fs3dAllowed && !host.frameSequential,
                                proxyUrl = proxyUrl, silent = silent, insv = host.insv?.handle ?: 0L, insvWidth = host.insvWidth)
                            check(host.handle > 0)
                            host.path = nativePath
                            host.markStartup("native_created_ms")
                            host.loadingPhase = "reading"
                            synchronized(host) {
                                check(MpvSourceNative.setSpeed(host.handle, host.speed))
                                val serial = MpvSourceNative.setSubtitleDelay(host.handle, host.subtitleDelay)
                                check(serial > 0)
                                host.subtitleCommand = maxOf(host.subtitleCommand, serial)
                                MpvSourceNative.setSubtitlePicture(host.handle, host.subtitlePicture)
                            }
                            MpvSourceNative.setFrameCap(host.handle, frameCap(session))
                            applyDirect(host.handle, session)
                            // Native creation stays paused until focus policy has
                            // run off the Godot GL thread.
                            refreshPlayback()
                        } catch (failure: Throwable) { fail(session, "MPV_SOURCE_START_FAILED", failure) }
                    }
                })
            } catch (failure: Throwable) { fail(session, (failure as? StrmFailure)?.code ?: "MPV_LOCAL_SOURCE_FAILED", failure) }
            finally { host.sourcePreparing = false }
        }
        return id
    }
    /** Optional cloud discovery cannot hold up the first frame or the source worker. */
    private fun discoverCloudCompanions(host: Host) {
        if (host.cloudCompanionsStarted || host.closing || stopped || Uri.parse(host.uri).scheme != "cloud") return
        host.cloudCompanionsStarted = true
        companionWorker.execute {
            if (host.closing || stopped) return@execute
            val audio = if (host.audio) runCatching { sidecarAudio(host.uri) }.getOrDefault(emptyList()) else emptyList()
            val captions = if (!host.closing && !stopped) runCatching {
                discoverSubtitles(host, host.networkLease.orEmpty())
            }.getOrDefault(emptyList()) else emptyList()
            synchronized(host) {
                val freshCaptions = captions.filter { !host.subtitleLocations.containsKey(it.title) && host.subtitleFileLoad?.name != it.title }
                val accepted = !host.closing && !stopped && host.handle > 0 && runCatching {
                    MpvSourceNative.addCompanions(host.handle, audio.flatMap { listOf(it.location, it.title) }.toTypedArray(),
                        freshCaptions.flatMap { listOf(it.location, it.title) }.toTypedArray())
                }.getOrDefault(false)
                if (accepted) {
                    host.sidecars = host.sidecars + audio.mapNotNull { it.descriptor }
                    host.audioLeases = host.audioLeases + audio.filter { it.location.startsWith("http://127.0.0.1:") }.map { it.location }
                    host.subtitleLeases = host.subtitleLeases + freshCaptions.map { it.location }
                    freshCaptions.filter { it.language.isNotBlank() }.forEach { host.subtitleLanguages[it.location] = it.language }
                    freshCaptions.forEach { host.subtitleLocations[it.title] = it.location }
                    host.markStartup("cloud_companions_queued_ms")
                } else {
                    audio.forEach { it.descriptor?.close(); if (it.location.startsWith("http://127.0.0.1:")) releaseNetwork(it.location) }
                    freshCaptions.forEach { host.subtitleText.release(it.location) }
                }
                captions.filter { it !in freshCaptions }.forEach { host.subtitleText.release(it.location) }
            }
        }
    }

    /** The opened disc's selectable titles and the playing one; empty for other media or before preflight. */
    fun discTitles(id: Int): String = sessions[id]?.takeIf(::active)?.host?.discTitles.orEmpty()

    /** Only immutable, pre-encoded packets cross the render thread. Sparse parts are normal. */
    fun danmakuSegment(id: Int, segment: Int): String {
        val packets = sessions[id]?.takeIf(::active)?.host?.danmaku ?: return ""
        if (packets.isEmpty()) return ""
        return packets[segment] ?: """{"items":[]}"""
    }

    /** The headset's own web address of a network source being played (cloud, SMB, media servers),
     *  for a co-watch host to read ranges from for its guests; empty for anything else. */
    fun shareUrl(id: Int): String = sessions[id]?.takeIf(::active)?.host?.networkLease
        ?.takeIf { it.startsWith("http://127.0.0.1:") }.orEmpty()

    /** A nonblocking snapshot, also available while source resolution/ISO probing is on the worker. */
    fun loadingStatus(id: Int): String {
        val session = sessions[id]?.takeIf(::active) ?: return ""
        val host = session.host
        val progress = host.networkLease?.let(networkProgress)
        return JSONObject().put("remote", host.remote).put("phase", host.loadingPhase)
            .put("elapsed_ms", host.elapsedMs()).apply {
                if (progress != null) put("bytes", progress.bytes).put("bytes_per_second", progress.bytesPerSecond)
                // Whether a first frame waits on response headers, a stopped body, or a retry.
                host.networkLease?.let(networkReadState)?.takeIf { it.isNotEmpty() }?.let { put("read", JSONObject(it)) }
                // The source refused every try in a row: the reason is known, waiting on tells nothing more.
                host.networkLease?.let(networkRefusal)?.let { put("refused", it.json()) }
                // The last failed read nothing has made good since: what a wait that runs out was waiting on.
                host.networkLease?.let(networkFailure)?.let { put("failure", it.json()) }
                // A cold Alpha model compiles for 40 s (Quest 3S) to minutes (PICO Neo3) and holds the first frame.
                if (session.alpha) session.model?.let { model ->
                    if (!model.isReady()) {
                        put("alpha_model_preparing", true)
                        put("matte_warmup", model.warmupReason())
                    }
                }
            }.toString()
    }
    private fun prepareModel(session: Session, depthModel: Pair<Long, String>? = null) {
        if (session.depth) {
            // Depth never ends the session: until (or unless) the model runs, frames show in 2D.
            session.depthModel = DepthVideoProbe(session.scope, context, { token -> release(session, token) },
                {
                    if (active(session)) {
                        // The first paused color can arrive before depth is ready and skip input
                        // staging. Re-render that same frame now; do not resume playback or seek.
                        render(Runnable {
                            if (active(session) && session.host.handle > 0 && !session.host.layer)
                                MpvSourceNative.requestFrame(session.host.handle)
                        })
                        event("mpv_state", session, JSONObject().put("state", "effect_ready"))
                    }
                },
                { pair, left, right -> deliver(session, pair, left, right) },
                {
                    // Depth's first result is consumed by the next color capture. A paused source
                    // has none; redraw it once with the map. wantsInput(frameId) prevents a loop.
                    render(Runnable {
                        if (active(session) && session.host.handle > 0 && !session.host.layer && !session.host.playing)
                            MpvSourceNative.requestFrame(session.host.handle)
                    })
                }, session.depthSpec)
            session.depthModel!!.start(depthModel)
            return
        }
        if (!session.alpha) return
        session.model = RvmVideoProbe(session.scope, session.profile, session.vulkan, context, worker,
            { token -> release(session, token) },
            { if (active(session)) event("mpv_state", session, JSONObject().put("state", "effect_ready")) },
            { pair, left, right -> deliver(session, pair, left, right) },
            { failure -> fail(session, "MPV_RVM_FAILED", failure) }, diagnostic = false, roi = { session.roi },
            cpuThreads = session.alphaCpu)
        session.model!!.start()
    }
    /** Model result -> GL upload into the pair's mask. True hands the color lease to the uploader. */
    private fun deliver(session: Session, pair: JSONObject, left: ByteBuffer, right: ByteBuffer): Boolean {
        if (!active(session)) return false
        // Here, not in the upload: each eye's near map takes milliseconds, and the upload runs on the thread that draws.
        if (session.depth && session.renderer != 0L && pair.optBoolean("depth_ran")) RenderBridgeNative.prepareNear(session.renderer, left)
        render(Runnable {
            synchronized(session.lock) {
                if (!active(session)) { retire(session, pair.getLong("slot_token")); return@synchronized }
                try { upload(session, pair, left, right) }
                catch (failure: Throwable) { fail(session, "MPV_ALPHA_UPLOAD_FAILED", failure) }
            }
        })
        return true
    }
    /** Returns a new processing generation without reopening the MPV media/audio core. */
    @Synchronized fun revise(id: Int, stereo: Boolean, alpha: Boolean, profile: String, positionMs: Int = -1,
                             depth: Boolean = false, topBottom: Boolean = false, exactSeek: Boolean = false,
                             forwardKeyframe: Boolean = false): Int {
        val old = sessions[id] ?: return -1
        if (!active(old) || liveSessions() >= 2 || profile !in RvmProfiles.keys || (depth && (alpha || stereo))) return -1
        val host = old.host
        if (positionMs >= 0 && host.uri.startsWith("airplayvideo://")) return -1
        if (host.uri.startsWith("airplayvideo://") && host.handle <= 0) return -1
        // A layer host has no frame images for the shader effects; the owner reopens it instead. The Alpha
        // plan B prototype host fans its frames out to RVM, so it keeps the layer for Alpha.
        if (host.layer && (depth || (alpha && !host.alphaLayer))) return -1
        if (positionMs >= 0) host.networkLease?.let(networkJumped)
        if (positionMs >= 0 && (host.handle <= 0 || !MpvSourceNative.seek(host.handle, positionMs.toLong(), exactSeek, forwardKeyframe))) return -1
        if (positionMs >= 0) host.reversing = false
        if (positionMs >= 0) host.narration?.transportChanged()
        if (positionMs >= 0) host.listening?.transportChanged()
        val next = gate.replace(id); if (next <= 0) return -1
        val session = Session(gate.current(next) ?: return -1, host, stereo, profile, alpha, old.vulkan, old.normalFastPath, depth,
            stereo && topBottom, old.sourceEpochGate.floorForNextGeneration)
        // A decoder image is exported once: redrawing the current frame for a new direct session yields
        // nothing to show. Decode that frame again instead (an exact seek to its own timestamp).
        // A spontaneous boundary already supplied a new source frame. Seeking back to
        // the old displayed PTS can hit the same HLS discontinuity over and over.
        val redecodeMs = if (!host.uri.startsWith("airplayvideo://") && positionMs < 0 && !old.sourceEpochGate.revisionPending && !host.layer && direct(old) && direct(session))
            synchronized(old.lock) { old.pairs[old.drawnToken]?.optLong("pts_us", -1L) ?: -1L }.let { if (it >= 0) it / 1000 else -1L }
        else -1L
        // A model of another graph (the inference backend was changed) is not adopted: the old session closes it.
        val depthModel = if (depth && old.depthSpec == session.depthSpec) old.depthModel?.handOff() else null
        sessions[next] = session; dispose(old, false); prepareModel(session, depthModel)
        if (host.handle > 0) MpvSourceNative.setFrameCap(host.handle, frameCap(session))
        if (host.handle > 0) applyDirect(host.handle, session)
        if (host.handle > 0 && positionMs < 0 && (redecodeMs < 0 || !MpvSourceNative.seek(host.handle, redecodeMs, true)))
            MpvSourceNative.requestFrame(host.handle)
        return next
    }
    fun setPlaying(id: Int, playing: Boolean) {
        val session = sessions[id] ?: return
        if (!active(session)) return
        // A live descriptor cannot seek to re-export an already presented frame.
        // Keep decoding through effect/format revisions so the next live frame can
        // satisfy the player's first-frame gate. Foreground/focus still gate output.
        val wanted = playing || session.host.uri.startsWith("airplayvideo://")
        if(wanted&&(session.host.voiceClone?.holdsPlayback==true||globalVoiceManager?.holdsPlayback==true))return
        session.host.playing = wanted
        if (wanted) { session.host.stepping = false; session.host.copy?.everyFrame = false; session.host.reversing = false }
        if (!wanted) session.host.narration?.pauseWithVideo()
        if (!wanted && session.host.handle > 0) MpvSourceNative.setPlaying(session.host.handle, false)
        refreshPlayback(explicit = wanted)
    }
    /** One frame on from the one shown; the caller has paused the video. */
    fun stepFrame(id: Int): Boolean {
        val session = sessions[id] ?: return false
        val host = session.host
        if (!active(session) || stopped || !foreground || host.closing || host.playing || host.handle <= 0) return false
        host.stepping = true; host.copy?.everyFrame = true
        return MpvSourceNative.stepFrame(host.handle)
    }
    /** Playing backwards, on the compositor layer or through the frames Godot draws, but not where each frame is
     * worked on first (2D->3D, portrait cut-out); see [MpvSourceNative.reverse]. The source is paused meanwhile, which
     * leaves the sound, the subtitles and the clock where they were. */
    fun reverse(id: Int, command: Int, positionMs: Int, playing: Boolean): Boolean {
        val session = sessions[id] ?: return false
        val host = session.host
        if (!active(session) || stopped || host.closing || host.handle <= 0 || host.alphaLayer || host.discInput ||
            (!host.layer && session.inference)) return false
        if (command == 1) {
            if (!foreground) return false
            setPlaying(id, false)
        }
        val view = if (command == 1) runCatching { reverseView(host.path) }.getOrNull().orEmpty() else ""
        if (!MpvSourceNative.reverse(host.handle, command, positionMs.toLong(), playing && foreground, view)) return false
        host.reversing = true
        if (command != 3) host.reversePlaying = playing
        return true
    }
    fun reverseState(id: Int): IntArray {
        val host = sessions[id]?.takeIf { active(it) && (it.host.layer || !it.inference) }?.host
        return host?.takeIf { !it.closing && it.handle > 0 }?.let { MpvSourceNative.reverseState(it.handle) } ?: IntArray(0)
    }
    fun setSpeed(id: Int, speed: Double): Boolean {
        if (!speed.isFinite() || speed !in 0.25..3.0) return false
        val session = sessions[id] ?: return false
        if (session.host.uri.startsWith("airplayvideo://") && speed != 1.0) return false
        synchronized(session.host) {
            if (!active(session) || session.host.closing) return false
            if (session.host.handle > 0 && !MpvSourceNative.setSpeed(session.host.handle, speed)) return false
            if(session.host.speed!=speed)session.host.narration?.transportChanged()
            session.host.speed = speed
            session.host.copy?.speed = speed
            return true
        }
    }
    fun setAudio(id: Int, trackId: Int, volume: Double, muted: Boolean): Boolean {
        val session = sessions[id] ?: return false
        if (!active(session) || session.host.handle <= 0) return false
        if (trackId != 0 && !session.host.audioEnabled) MpvSourceNative.setPlaying(session.host.handle, false)
        val accepted = MpvSourceNative.setAudio(session.host.handle, trackId, volume, muted)
        if (accepted && trackId != session.host.requestedAudioTrack) session.host.listening?.transportChanged()
        if (accepted) { session.host.requestedAudioTrack = trackId; session.host.audioEnabled = trackId != 0; session.host.audioVolume = volume; session.host.audioMuted = muted }
        refreshPlayback(explicit = accepted && trackId != 0)
        return accepted
    }
    fun setReadHold(id: Int, hold: Boolean): Boolean {
        val session = sessions[id] ?: return false
        if (!active(session) || session.host.handle <= 0) return false
        return runCatching { MpvSourceNative.setReadHold(session.host.handle, hold) }.getOrDefault(false)
    }
    // Resolved before native creation. A first frame can beat the next status snapshot.
    fun fileAudioIdentity(id: Int): String {
        val session = sessions[id] ?: return ""
        return if (active(session)) session.host.subtitleMemoryId else ""
    }
    fun setFileAudio(id: Int, step: Int, enhanced: Boolean): Long {
        if (step !in -100..100) return 0
        val session = sessions[id] ?: return 0
        if (!active(session) || session.host.handle <= 0) return 0
        return MpvSourceNative.setFileAudio(session.host.handle, step, enhanced)
    }
    fun setSurround(id: Int, place: String, folder: String): Long {
        val session = sessions[id] ?: return 0
        if (!active(session) || session.host.handle <= 0) return 0
        return MpvSourceNative.setSurround(session.host.handle, place, folder)
    }
    fun setAudioDelay(id: Int, seconds: Double): Boolean {
        if (!seconds.isFinite() || seconds !in -10.0..10.0) return false
        val session = sessions[id] ?: return false
        val host = session.host
        synchronized(host) {
            if (!active(session) || host.closing || host.handle <= 0) return false
            if (!MpvSourceNative.setAudioDelay(host.handle, seconds + host.pipelineAudioDelay)) return false
            host.userAudioDelay = seconds
        }
        return true
    }
    fun setPairDelay(id: Int, ms: Double): Boolean {
        if (!ms.isFinite() || ms !in 0.0..500.0) return false
        val session = sessions[id] ?: return false
        if (!session.depth && (session.host.layer || session.alpha)) return false
        session.pairDelayMs = ms; session.pairDelaySet = true
        return true
    }
    fun setNarration(id: Int, json: String): Boolean {
        if (!NarrationPolicy.FEATURE_ENABLED) return false
        val session = sessions[id] ?: return false
        if (!active(session) || session.host.closing) return false
        val host = session.host
        val controller = synchronized(host) {
            host.narration ?: NarrationController(context, {
                if (host.closing || stopped || host.handle <= 0) null else NarrationController.Source(host.handle,
                    host.narrationPath, host.narrationCa, foreground, host.audioVolume, host.audioMuted, host.subtitleDelay, host.subtitleCommand,host.playing,host.userAudioDelay)
            }, { value -> if (host.handle > 0 && !host.closing) MpvSourceNative.setNarrationGain(host.handle, value) },
                { refreshPlayback() },narrationRuntime).also { host.narration=it;it.suspendForClone(host.cloneHolding||globalVoiceHolding) }
        }
        val accepted = controller.configure(json)
        if (accepted) refreshPlayback(explicit = controller.enabled)
        return accepted
    }
    fun setListening(id: Int,json: String): Boolean {
        val session=sessions[id] ?: return false
        if(!active(session)||session.host.closing)return false
        val host=session.host
        val requested=runCatching {ListeningPolicy.Config.parse(json)}.getOrNull() ?: return false
        if(host.listening==null&&!requested.enabled)return true
        val controller=synchronized(host){host.listening ?: ListeningController(context,{
            if(host.closing||stopped||host.handle<=0)null else ListeningController.Source(host.handle,host.narrationPath,host.narrationCa,
                foreground&&host.listeningOutputReady&&!host.cloneHolding&&!globalVoiceHolding,host.discInput,host.discPlaylist,host.userAudioDelay,host.uri.startsWith("cloud://"),host.listeningPrimaryAudio,
                when {!foreground->"background";!host.listeningOutputReady->"output";host.cloneHolding->"clone";globalVoiceHolding->"voice";else->""})
        },{refreshPlayback()},prepareListeningSource,networkFailure,retainListeningAudio,listeningInput).also {host.listening=it}}
        return controller.configure(json)
    }
    fun discardListeningCache(id: Int): Boolean {
        val listening=sessions[id]?.takeIf {active(it)}?.host?.listening ?: return false
        listening.discardCache();return true
    }
    fun listeningStatus(id: Int)=sessions[id]?.takeIf {active(it)}?.host?.listening?.status() ?: "{}"
    fun listeningReady(id: Int,epoch: Long){sessions[id]?.takeIf {active(it)}?.host?.listening?.ready(epoch)}
    fun listeningSharedPath(uri: String): String? = sessions.values.firstOrNull{active(it)&&!it.host.closing&&it.host.uri==uri}?.host?.narrationPath
    fun listeningTaskContext(request: JSONObject): JSONObject {
        val session=sessions[request.optInt("session_id")]
        if(session==null||!active(session)||session.host.closing)return request.put("playing",false).put("listening",false).put("buffering",false)
        val host=session.host
        val details=runCatching{JSONObject(MpvSourceNative.narrationStatus(host.handle)).getJSONObject("details")}.getOrNull() ?: return request
        val selected=details.optString("audio_track_id").toIntOrNull() ?: -1
        val tracks=details.optJSONArray("audio_tracks") ?: JSONArray()
        val track=(0 until tracks.length()).map{tracks.getJSONObject(it)}.firstOrNull{it.optInt("id")==selected}
        val cacheTrack=track?.let{ListeningPolicy.audioInput(host.narrationPath,it,host.listeningPrimaryAudio,Double.NaN)?.cacheTrack} ?: -1
        return request.put("track",cacheTrack).put("playlist",host.discPlaylist)
    }
    fun listeningTask(id: Int,request: JSONObject): ListeningTaskSpec? = runCatching {
        val session=sessions[id] ?: return null
        check(active(session)&&!session.host.closing)
        val host=session.host
        val details=JSONObject(MpvSourceNative.narrationStatus(host.handle)).getJSONObject("details")
        val selected=details.getString("audio_track_id").toInt()
        val tracks=details.getJSONArray("audio_tracks")
        val track=(0 until tracks.length()).map{tracks.getJSONObject(it)}.first{it.optInt("id")==selected}
        check(!track.optBoolean("external"))
        ListeningTaskSpec.parse(JSONObject(request.toString()).put("uri",host.uri)
            .put("duration",details.getString("duration_seconds").toDouble()).put("track",track.getInt("stream_index"))
            .put("playlist",host.discPlaylist).put("disc",host.discInput)
            .put("origin",details.optString("demuxer_start_time").toDoubleOrNull() ?: 0.0))
    }.getOrNull()
    fun voiceCloneRequest(id: Int,json: String): Boolean {
        val session=sessions[id] ?: return false
        if(!active(session)||session.host.closing||!foreground)return false
        val host=session.host
        val operation=runCatching {JSONObject(json).optString("operation")}.getOrDefault("")
        if(operation in setOf("open","preview","original","clone")){globalVoiceManager?.close();globalVoiceManager=null}
        if(operation in setOf("open","preview","original","clone")||runCatching {JSONObject(json).optBoolean("pause")}.getOrDefault(false))setPlaying(id,false)
        val controller=synchronized(host) {
            host.voiceClone ?: VoiceCloneController(context,{
                if(host.closing||stopped||host.handle<=0)null else VoiceCloneController.Source(host.handle,host.narrationPath,host.narrationCa,
                    host.subtitleDelay,host.userAudioDelay,foreground,host.audioVolume,host.audioMuted,host.discInput,host.discPlaylist,host.narration?.previewVolume ?: 1.0,
                    reference=if(host.uri.startsWith("cloud://"))({
                        val location=referenceSource(host.uri)
                        VoiceClonePolicy.Reference(location) {
                            try {
                                networkFailure(location)?.let {failure->
                                    android.util.Log.w("Thru3DVoiceClone","reference_source_reason=${failure.reason} http_status=${failure.httpStatus}")
                                }
                            } finally {releaseNetwork(location)}
                        }
                    }) else null)
            },{value->host.cloneHolds.addAndGet(if(value)1 else -1);host.narration?.suspendForClone(host.cloneHolding||globalVoiceHolding)}, {refreshPlayback(explicit=true)}, {host.narration?.awaitCloneDrain()},narrationRuntime,{narrationPreviewCache}).also {host.voiceClone=it}
        }
        return controller.request(json)
    }
    fun voiceCloneStatus(id: Int): String=sessions[id]?.takeIf {active(it)}?.host?.voiceClone?.status()?.toString() ?: "{\"opened\":false,\"revision\":0}"
    fun voiceReferenceTestStatus(id: Int): JSONObject {
        check(BuildConfig.DEBUG)
        val host=sessions[id]?.takeIf {active(it)}?.host ?: error("No active source")
        return JSONObject().put("reference_only",true).put("voice_clone",VoiceClonePolicy.referenceHealth(host.voiceClone?.status() ?: JSONObject()))
    }
    @Synchronized fun voiceManagerRequest(json: String): Boolean {
        if(stopped||!foreground||json.length>8192)return false
        val operation=runCatching {JSONObject(json).optString("operation")}.getOrNull()
        if(operation !in setOf("list","open_source","mode","scan","manual","trim","original","clone","save","preview","rename","delete","stop","close"))return false
        if(operation in setOf("open_source","scan","manual","trim","original","clone","preview","rename","delete")||JSONObject(json).optBoolean("pause"))sessions.values.filter {active(it)}.forEach {setPlaying(it.id,false)}
        if(operation!="list")comicReader?.suspend()
        if(operation!="list")hosts.forEach {it.voiceClone?.close();it.voiceClone=null}
        val controller=globalVoiceManager ?: VoiceCloneController(context,{
            val host=hosts.firstOrNull {!it.closing&&it.handle>0}
            VoiceCloneController.Source(0,"","",0.0,0.0,foreground&&!stopped,host?.audioVolume ?: 100.0,host?.audioMuted ?: false,narrationVolume=host?.narration?.previewVolume ?: 1.0)
        },{value->globalVoiceHolds.addAndGet(if(value)1 else -1);hosts.forEach {it.narration?.suspendForClone(globalVoiceHolding||it.cloneHolding)}},
            {refreshPlayback(explicit=true)},{hosts.forEach {it.narration?.awaitCloneDrain()}},narrationRuntime,{narrationPreviewCache},::openVoiceSample).also {globalVoiceManager=it}
        return controller.request(json)
    }
    @Synchronized private fun comicController(): ComicReaderController? {
        if(stopped||!foreground||!NarrationPolicy.FEATURE_ENABLED||!NarrationNative.supported())return null
        return comicReader ?: ComicReaderController(context,{foreground&&!stopped&&!globalVoiceHolding&&!hosts.any {it.cloneHolding}},narrationRuntime,{refreshPlayback(explicit=true)}).also {comicReader=it}
    }
    fun comicConfigure(voice: String,language: String)=comicController()?.configure(voice,language) ?: false
    fun comicSpeed(speed: Double)=comicController()?.setSpeed(speed) ?: false
    fun comicSpeechEnabled(value: Boolean){comicController()?.setSpeechEnabled(value)}
    fun comicTranslationMode(mode: String,language: String)=comicController()?.translationMode(mode,language) ?: false
    fun comicTranslations(epoch: Long,mode: String,json: String)=comicController()?.translations(epoch,mode,json) ?: false
    fun comicPrepare(epoch: Long,page: Int,block: Int)=comicReader?.prepare(epoch,page,block) ?: false
    fun comicPreview(voice: String,language: String,volume: Double)=comicController()?.preview(voice,language,volume) ?: false
    @Synchronized fun comicBegin(epoch: Long,ocr: Boolean=true,sections: Boolean=false): Boolean {
        if(stopped||!foreground||!NarrationPolicy.FEATURE_ENABLED||!NarrationNative.supported())return false
        return comicController()?.begin(epoch,ocr,sections) ?: false
    }
    fun comicForget(epoch: Long,page: Int)=comicReader?.forget(epoch,page) ?: false
    fun comicQueue(epoch: Long,page: Int,block: Int)=comicReader?.queue(epoch,page,block) ?: false
    fun comicText(epoch: Long,page: Int,key: String,json: String,ahead: Boolean)=comicReader?.text(epoch,page,key,json,ahead) ?: false
    fun comicPage(epoch: Long,page: Int,width: Int,height: Int,rgb: ByteArray)=comicReader?.page(epoch,page,width,height,rgb) ?: false
    fun comicAhead(epoch: Long,page: Int,width: Int,height: Int,rgb: ByteArray)=comicReader?.page(epoch,page,width,height,rgb,true) ?: false
    fun comicWarm(){comicController()?.warm()}
    fun comicStatus(epoch: Long,revision: Long)=comicReader?.status(epoch,revision) ?: "{}"
    fun comicRead(epoch: Long,page: Int,block: Int,voice: String,volume: Double)=comicReader?.read(epoch,page,block,voice,volume) ?: false
    fun comicStop(){comicReader?.cancelSpeech()}
    fun comicClear(){comicReader?.clear()}
    fun comicRelease(){comicReader?.release()}
    fun voiceManagerStatus(): String=globalVoiceManager?.status()?.toString() ?: "{}"
    /** Independent reader lease: never opens an MPV session or changes playback history. */
    private fun openVoiceSample(uri: String): VoiceCloneController.Source {
        require(uri.length<=4096&&Uri.parse(uri).scheme in setOf("file","content","usb","smb","cloud","medialib","dlna","http","https"))
        val app=context() ?: error("voice_unavailable")
        val resolved=if(uri.startsWith("cloud://"))referenceSource(uri) else resolveNetwork(uri, null)
        var descriptor: ParcelFileDescriptor?=null
        try {
            val parsed=Uri.parse(resolved)
            val path=when(parsed.scheme){
                "file"->parsed.path ?: error("voice_input_unavailable")
                "http","https"->resolved
                else->{descriptor=app.contentResolver.openFileDescriptor(parsed,"r") ?: error("voice_input_unavailable");"fd://${descriptor!!.fd}"}
            }
            val disc=parsed.path.orEmpty().endsWith(".iso",true)||Uri.parse(uri).path.orEmpty().endsWith(".iso",true)
            val held=descriptor
            return VoiceCloneController.Source(0,path,MpvTlsTrust.prepare(app),0.0,0.0,true,100.0,false,disc=disc,
                release={try {held?.close()} finally {releaseNetwork(resolved)}})
        }catch(error: Throwable){try {descriptor?.close()}finally {releaseNetwork(resolved)};throw error}
    }
    /** Explicit Debug fixture tests only; no user-media details or subtitle text. */
    fun narrationTestStatus(id: Int): JSONObject {
        check(BuildConfig.DEBUG)
        val session=sessions[id] ?: error("No active fixture")
        val app=context() ?: error("Unavailable")
        val fixture=java.io.File(Uri.parse(session.host.uri).path.orEmpty()).canonicalFile
        check(fixture.parentFile==java.io.File(app.filesDir,"fixtures").canonicalFile && fixture.name in setOf("mp06_text_subtitles.mkv","mp08_8k_long.mp4","mp08_4k.mp4"))
        val native=JSONObject(MpvSourceNative.status(session.host.handle));val details=native.optJSONObject("details") ?: JSONObject()
        val tracks=org.json.JSONArray()
        details.optJSONArray("subtitle_tracks")?.let { list -> for(i in 0 until list.length()) {
            val item=list.getJSONObject(i);val title=item.optString("title")
            tracks.put(JSONObject().put("id",item.optInt("id")).put("codec",item.optString("codec"))
                .put("language",item.optString("language")).put("stream_index",item.optInt("stream_index",-1))
                .put("fixture_language",if(title.endsWith(".narration-zh.srt"))"zh" else if(title.endsWith(".narration-en.srt"))"en" else ""))
        } }
        return (session.host.narration?.diagnosticStatus() ?: JSONObject().put("state","off"))
            .put("voice_clone",session.host.voiceClone?.status() ?: JSONObject())
            .put("session_id",id).put("focus",audioFocusState).put("base_volume",session.host.audioVolume)
            .put("user_audio_delay_seconds",session.host.userAudioDelay).put("pipeline_audio_delay_seconds",session.host.pipelineAudioDelay)
            .put("audio_tracks",details.optJSONArray("audio_tracks") ?: JSONArray())
            .put("effective_volume",details.optString("volume")).put("muted",session.host.audioMuted)
            .put("position",details.optString("position_seconds")).put("paused",details.optString("paused"))
            .put("decoder_drops",details.optString("decoder_frame_drop_count")).put("vo_drops",details.optString("vo_frame_drop_count"))
            .put("video_frame_number",details.optString("estimated_frame_number")).put("avsync_seconds",details.optString("avsync_seconds"))
            .put("paused_for_cache",details.optString("paused_for_cache")).put("audio_track",details.optString("audio_track_id"))
            .put("video_pts_us",details.optLong("video_pts_us")).put("audio_pts_us",details.optLong("audio_pts_us"))
            .put("audio_observed_monotonic_ns",details.optLong("audio_observed_monotonic_ns")).put("audio_delay_seconds",details.optString("audio_delay_seconds"))
            .put("seeks_started",native.optLong("seeks_started")).put("seeks_completed",native.optLong("seeks_completed"))
            .put("tracks",tracks).put("subtitle_track",details.optJSONObject("subtitle")?.optString("track_id"))
    }
    fun setSubtitle(id: Int, trackId: Int): Boolean {
        val session = sessions[id] ?: return false
        if (!active(session) || session.host.handle <= 0 || trackId < -1) return false
        val serial = MpvSourceNative.setSubtitle(session.host.handle, trackId)
        if (serial <= 0) return false
        synchronized(session.host) {
            session.host.subtitleCommand = maxOf(session.host.subtitleCommand, serial)
        }
        session.host.narration?.timelineChanged()
        return true
    }
    fun setSecondarySubtitle(id: Int, trackId: Int, seconds: Double): Boolean {
        val session = sessions[id] ?: return false
        if (trackId < 0 || !validSubtitleDelay(seconds)) return false
        synchronized(session.host) {
            if (!active(session) || session.host.closing || session.host.handle <= 0) return false
            val serial = MpvSourceNative.setSecondarySubtitle(session.host.handle, trackId, seconds)
            if (serial <= 0) return false
            session.host.secondarySubtitleCommand = maxOf(session.host.secondarySubtitleCommand, serial)
        }
        return true
    }
    private fun discoverSubtitles(host: Host, resolved: String): List<SidecarSubtitles.Track> {
        val records = if (host.exportTarget == null) emptyMap() else
            runCatching { downloads.exports(host.downloadKey()) }.getOrDefault(emptyMap())
        val danmaku = SidecarDanmaku()
        val tracks = sidecarSubtitles(host.uri, resolved, danmaku) { track ->
            val uri = records[track.title]
            if (uri != null && SubtitleExport.matches(track, uri)) {
                host.exportedNames[track.title] = uri
                releaseNetwork(track.location)
                true
            } else false
        }
        if (danmaku.pending && !host.closing && !stopped) companionWorker.execute {
            val packets = danmaku.load(releaseNetwork) { host.closing || stopped }
            synchronized(host) {
                if (!host.closing && !stopped) host.danmaku = packets
            }
        }
        if (tracks.isEmpty() && SidecarSubtitles.offersFiles(host.uri)) host.pictureSubtitles =
            if (SidecarSubtitles.supportsDirectory(host.uri)) danmaku.pictures else runCatching { subtitleFiles(host.uri) }.getOrDefault(emptyList())
        return prepareSubtitles(host, tracks)
    }

    private fun prepareSubtitles(host: Host, tracks: List<SidecarSubtitles.Track>): List<SidecarSubtitles.Track> =
        tracks.mapNotNull { track ->
            try { if (host.closing || stopped) null else host.subtitleText.prepare(track) }
            catch (_: Exception) { null } // One inaccessible/binary subtitle cannot stop video playback.
            finally { releaseNetwork(track.location) }
        }
    private data class SubtitleEncodingLoad(val session: Int, val request: Int, val oldId: Int,
        val oldLocation: String, val choice: String, val location: String = "", val serial: Long = 0)

    fun setSubtitleEncoding(id: Int, request: Int, trackId: Int, choice: String): Boolean {
        val session = sessions[id] ?: return false
        val host = session.host
        val encoding = SubtitleEncoding.canonical(choice) ?: return false
        val pending: SubtitleEncodingLoad
        synchronized(host) {
            if (!active(session) || request <= 0 || host.handle <= 0 || host.cloneHolding ||
                host.subtitleFileLoad != null || host.subtitleEncodingLoad != null) return false
            val tracks = JSONObject(MpvSourceNative.narrationStatus(host.handle)).optJSONObject("details")?.optJSONArray("subtitle_tracks") ?: return false
            val track = (0 until tracks.length()).map(tracks::getJSONObject).find { it.optInt("id") == trackId && it.optBoolean("external") } ?: return false
            val location = track.optString("filename")
            if (host.subtitleText.get(location) == null) return false
            pending = SubtitleEncodingLoad(id, request, trackId, location, encoding)
            host.subtitleEncodingLoad = pending
        }
        subtitleWorker.execute {
            var location = ""
            try {
                check(active(session))
                val track = host.subtitleText.recode(pending.oldLocation, encoding)
                location = track.location
                synchronized(host) {
                    check(active(session) && !host.closing && host.subtitleEncodingLoad === pending)
                    val serial = MpvSourceNative.addSubtitleFile(host.handle, location, track.title, trackId)
                    check(serial > 0)
                    host.subtitleEncodingLoad = pending.copy(location = location, serial = serial)
                }
            } catch (_: Exception) {
                if (location.isNotEmpty()) host.subtitleText.release(location)
                synchronized(host) { if (host.subtitleEncodingLoad === pending) host.subtitleEncodingLoad = null }
                if (active(session)) event("mpv_subtitle_files", session, JSONObject().put("operation", "encoding")
                    .put("request", request).put("state", "error").put("error", "Unable to change subtitle encoding"))
            }
        }
        return true
    }
    private fun subtitleEncodingResult(session: Session, tracks: JSONArray) {
        val host = session.host
        val pending = host.subtitleEncodingLoad ?: return
        if (pending.serial <= 0) return
        val raw = MpvSourceNative.subtitleFileStatus(host.handle, pending.serial)
        if (raw.isEmpty()) return
        val trackId = JSONObject(raw).optInt("track_id")
        val track = (0 until tracks.length()).map(tracks::getJSONObject).find { it.optInt("id") == trackId }
        if (trackId > 0 && track == null) return
        synchronized(host) {
            if (host.subtitleEncodingLoad !== pending) return
            host.subtitleEncodingLoad = null
            if (trackId > 0) {
                for ((key, location) in host.subtitleLocations) if (location == pending.oldLocation) {
                    host.subtitleLocations[key] = pending.location; host.subtitleTrackIds[key] = trackId
                    track?.put(if (key.contains("://")) "source_uri" else "source_file", key)
                }
                host.subtitleLanguages.remove(pending.oldLocation)?.let { language ->
                    host.subtitleLanguages[pending.location] = language; track?.put("server_language", language)
                }
                host.subtitleLeases = host.subtitleLeases - pending.oldLocation + pending.location
                host.narration?.subtitleReplaced(pending.oldId, trackId)
                host.subtitleText.release(pending.oldLocation)
            } else host.subtitleText.release(pending.location)
        }
        if (active(session)) event("mpv_subtitle_files", session, JSONObject().put("operation", "encoding")
            .put("request", pending.request).put("state", if (trackId > 0) "ready" else "error")
            .put("old_track_id", pending.oldId).put("track_id", trackId).put("encoding", pending.choice)
            .put("error", if (trackId > 0) "" else "Unable to change subtitle encoding"))
    }
    fun listSubtitleFiles(id: Int, request: Int): Boolean {
        val session = sessions[id] ?: return false
        if (!active(session) || request <= 0 || !SidecarSubtitles.offersFiles(session.host.uri)) return false
        subtitleWorker.execute {
            if (!active(session)) return@execute
            val result = try {
                val names = subtitleFiles(session.host.uri).filterNot { session.host.exportedNames.containsKey(it) }
                JSONObject().put("state", "ready").put("files", JSONArray(names))
            } catch (error: Exception) {
                JSONObject().put("state", "error").put("error", if (error is SecurityException || error is java.nio.file.AccessDeniedException)
                    "Subtitle folder access denied" else "Unable to list subtitle files")
            }
            if (active(session)) event("mpv_subtitle_files", session, result.put("operation", "list").put("request", request))
        }
        return true
    }
    fun subtitleStorage(clear: Boolean): Long = try {
        if (clear && liveSessions() > 0) -1L else downloads.storage(clear)
    } catch (_: Exception) { -1L }
    fun subtitleSearch(id: Int, request: Int, payload: String): Boolean {
        val session = sessions[id]?.takeIf(::active) ?: return false
        val host = session.host
        if (payload.length > 8192 || request <= 0 || host.discPlaylist == -2) return false
        val revision = host.searchRevision.incrementAndGet()
        host.searchClient?.cancel()
        host.exportStop?.cancel()
        if (payload.isEmpty()) return true
        searchWorker.execute {
            fun current() = active(session) && host.searchRevision.get() == revision
            if (!current()) return@execute
            val result = try {
                val input = JSONObject(payload)
                val key = host.downloadKey()
                if (input.optString("action") == "export") {
                    val stop = CloudCancellation("upload", request)
                    host.exportStop = stop
                    try {
                        if (!current()) return@execute
                        val uri = input.getString("uri")
                        if (host.uri.startsWith("usb://") || host.uri.startsWith("content://")) {
                            JSONObject().put("error", "export_read_only")
                        } else SubtitleExport.run(downloads, key, uri, host.exportTarget, requireNotNull(context()).cacheDir, stop).also {
                            if (it.has("exported")) host.exportedNames[it.getString("exported")] = uri
                        }
                    } finally { host.exportStop = null }
                } else {
                    val client = host.searchClient ?: SubtitleSearchClient(downloads).also { host.searchClient = it }
                    client.run(key, input, ::current).also {
                        if (input.optString("action") == "remove" && !it.has("error"))
                            host.exportedNames.values.removeAll { value -> value == input.optString("uri") }
                    }
                }
            } catch (_: Exception) { JSONObject().put("error", "unavailable") }
            if (current()) {
                if (result.has("error")) android.util.Log.w("QuestPlayer", "subtitle_search failed: " + result.optString("error"))
                event("mpv_subtitle_files", session, result.put("operation", "search").put("request", request))
            }
        }
        return true
    }
    fun loadSubtitleUri(id: Int, request: Int, uri: String): Boolean {
        val name = DownloadedSubtitleStore.filename(uri) ?: runCatching { SidecarSubtitles.sourceName(uri) }.getOrNull() ?: return false
        return loadSubtitleFile(id, request, name, uri)
    }
    fun loadSubtitleFile(id: Int, request: Int, name: String, uri: String = ""): Boolean {
        val session = sessions[id] ?: return false
        val host = session.host
        val key = uri.ifEmpty { name }
        synchronized(host) {
            if (!active(session) || host.handle <= 0 || request <= 0 || host.subtitleFileLoad != null || host.subtitleEncodingLoad != null ||
                (uri.isEmpty() && !SidecarSubtitles.offersFiles(host.uri)) || !SidecarSubtitles.supportedFile(name)) return false
            host.subtitleFileLoad = SubtitleFileLoad(id, request, key)
        }
        subtitleWorker.execute {
            var location = ""
            try {
                if (!active(session)) {
                    synchronized(host) { if (host.subtitleFileLoad?.session == id) host.subtitleFileLoad = null }
                    return@execute
                }
                // A previously loaded file can be selected without another download or sub-add.
                val existing = host.subtitleTrackIds[key]
                if (existing != null) {
                    synchronized(host) { host.subtitleFileLoad = null }
                    if (active(session)) event("mpv_subtitle_files", session, JSONObject().put("operation", "load")
                        .put("request", request).put("file", name).put("state", "ready").put("track_id", existing))
                    return@execute
                }
                // A remembered sidecar restored on reopen used to race the same sidecar loaded at open: before its
                // track showed up, a second sub-add listed the file twice (Space Pro log 2026-12-05).
                val queued = synchronized(host) {
                    host.subtitleLocations[key]?.takeIf { it in host.subtitleLeases }?.also { location ->
                        if (host.subtitleFileLoad?.request == request) host.subtitleFileLoad = SubtitleFileLoad(id, request, key,
                            AWAIT_QUEUED, location, android.os.SystemClock.elapsedRealtime() + QUEUED_SUBTITLE_WAIT_MS)
                    }
                }
                if (queued != null) return@execute
                val opened = ArrayList<SidecarSubtitles.Track>()
                val raw = try {
                    when {
                        uri.isEmpty() -> openSubtitleFile(host.uri, name)
                        uri.startsWith(DownloadedSubtitleStore.PREFIX) -> downloads.open(host.downloadKey(), uri)
                        else -> openSubtitleUri(uri)
                    }.also { first ->
                        opened.add(first)
                        location = host.subtitleText.prepare(first, { host.closing || !active(session) }) { extension ->
                            listOf(extension, extension.uppercase()).firstNotNullOfOrNull { half -> runCatching {
                                if (uri.isEmpty()) openSubtitleFile(host.uri, name.substringBeforeLast('.') + "." + half)
                                else openSubtitleUri(uri.substringBeforeLast('.') + "." + half)
                            }.getOrNull() }?.also(opened::add)
                        }.location
                    }
                } finally { opened.forEach { releaseNetwork(it.location) } }
                synchronized(host) {
                    if (!active(session) || host.closing || host.handle <= 0) {
                        host.subtitleText.release(location); host.subtitleFileLoad = null; return@execute
                    }
                    val stored = uri.startsWith(DownloadedSubtitleStore.PREFIX)
                    val serial = MpvSourceNative.addSubtitleFile(host.handle, location, if (stored) raw.title else name)
                    check(serial > 0)
                    if (stored) host.subtitleLanguages[location] = raw.language
                    host.subtitleLocations[key] = location
                    host.subtitleLeases = host.subtitleLeases + location
                    host.subtitleFileLoad = SubtitleFileLoad(id, request, key, serial, location)
                }
            } catch (_: Exception) {
                if (location.isNotEmpty()) host.subtitleText.release(location)
                synchronized(host) { host.subtitleFileLoad = null }
                if (active(session)) event("mpv_subtitle_files", session, JSONObject().put("operation", "load")
                    .put("request", request).put("file", name).put("state", "error").put("error", "Unable to load subtitle"))
            }
        }
        return true
    }
    /** The native load is unselected. Publish success only after its actual track is observable. */
    private fun subtitleFileResult(session: Session, details: JSONObject?) {
        val host = session.host
        val tracks = details?.optJSONArray("subtitle_tracks") ?: JSONArray()
        for (i in 0 until tracks.length()) {
            val track = tracks.getJSONObject(i)
            // Retain MPV's raw identity fields for saved choices and per-track timing.
            host.subtitleLanguages[track.optString("filename")]?.let { track.put("server_language", it) }
            host.subtitleText.get(track.optString("filename"))?.let { entry ->
                track.put("encoding", entry.choice).put("detected_encoding", entry.encoding).put("source_file", entry.identity)
            }
            val name = host.subtitleLocations.entries.firstOrNull { it.value == track.optString("filename") }?.key ?: continue
            track.put(if (name.contains("://")) "source_uri" else "source_file", name)
            if (track.optString("codec") in setOf("subrip", "ass", "ssa", "webvtt", "sami", "microdvd", "subviewer", "text", "ttml"))
                host.subtitleTrackIds[name] = track.getInt("id")
            else if (track.optString("codec") in WindowSubtitles.PICTURES)
                host.subtitleTrackIds.putIfAbsent(name, track.getInt("id")) // an IDX can hold several languages
        }
        if (host.pictureSubtitles.isNotEmpty()) details?.put("picture_subtitles", JSONArray(host.pictureSubtitles))
        subtitleEncodingResult(session, tracks)
        val pending = host.subtitleFileLoad ?: return
        if (pending.serial == AWAIT_QUEUED) {
            val track = (0 until tracks.length()).map(tracks::getJSONObject).firstOrNull { it.optString("filename") == pending.location }
                ?.optInt("id") ?: 0
            if (track <= 0 && android.os.SystemClock.elapsedRealtime() < pending.awaitUntil) return
            synchronized(host) { if (host.subtitleFileLoad !== pending) return; host.subtitleFileLoad = null }
            if (pending.session == session.id && active(session)) event("mpv_subtitle_files", session, JSONObject()
                .put("operation", "load").put("request", pending.request).put("file", pending.name)
                .put("state", if (track > 0) "ready" else "error").put("track_id", track)
                .put("error", if (track > 0) "" else "Unable to load subtitle"))
            return
        }
        if (pending.serial <= 0) return
        val raw = MpvSourceNative.subtitleFileStatus(host.handle, pending.serial)
        if (raw.isEmpty()) return
        val track = JSONObject(raw).optInt("track_id")
        if (track > 0 && (0 until tracks.length()).none { tracks.getJSONObject(it).optInt("id") == track }) return
        synchronized(host) {
            if (host.subtitleFileLoad !== pending) return
            host.subtitleFileLoad = null
            if (track <= 0) {
                host.subtitleLocations.remove(pending.name, pending.location)
                host.subtitleLeases = host.subtitleLeases - pending.location
                host.subtitleText.release(pending.location)
            }
        }
        if (pending.session == session.id && active(session)) event("mpv_subtitle_files", session, JSONObject()
            .put("operation", "load").put("request", pending.request).put("file", pending.name)
            .put("state", if (track > 0) "ready" else "error").put("track_id", track)
            .put("error", if (track > 0) "" else "Unable to load subtitle"))
    }
    fun subtitles(id: Int, afterSequence: Long): String {
        val session = sessions[id] ?: return ""
        if (!active(session) || session.host.handle <= 0 || afterSequence < 0) return ""
        val text = MpvSourceNative.subtitleStatus(session.host.handle, afterSequence)
        if (text.isEmpty() || !active(session)) return ""
        return JSONObject(text).put("session_id", session.id).put("generation", session.scope.generation)
            .put("mpv_source_handle", session.host.handle).put("required_command_id", session.host.subtitleCommand)
            .put("required_secondary_command_id", session.host.secondarySubtitleCommand).toString()
    }
    fun setSubtitlePicture(id: Int, eyeShape: Double): Boolean {
        val session = sessions[id] ?: return false
        if (!eyeShape.isFinite() || eyeShape < 0.0) return false
        synchronized(session.host) {
            if (!active(session) || session.host.closing) return false
            if (session.host.handle > 0 && !MpvSourceNative.setSubtitlePicture(session.host.handle, eyeShape)) return false
            session.host.subtitlePicture = eyeShape // for a native source still being opened, or opened again
        }
        return true
    }
    fun setSubtitleDelay(id: Int, seconds: Double): Boolean {
        val session = sessions[id] ?: return false
        if (!validSubtitleDelay(seconds)) return false
        synchronized(session.host) {
            if (!active(session) || session.host.closing) return false
            if (session.host.handle > 0) {
                val serial = MpvSourceNative.setSubtitleDelay(session.host.handle, seconds)
                if (serial <= 0) return false
                session.host.subtitleCommand = maxOf(session.host.subtitleCommand, serial)
                session.host.narration?.timelineChanged()
            }
            // Opening can still be resolving the source on the worker. Apply this
            // value when the native handle is created, before first playback.
            session.host.subtitleDelay = seconds
        }
        return true
    }
    fun subtitleBitmap(id: Int, version: Long): ByteArray = subtitleBitmap(id, version, 0xffffff)
    fun subtitleBitmap(id: Int, version: Long, rgb: Int, opacity: Float = 1f): ByteArray {
        val session = sessions[id] ?: return ByteArray(0)
        if (!active(session) || session.host.handle <= 0 || version <= 0) return ByteArray(0)
        val alpha = if (opacity.isFinite()) opacity.coerceIn(0f, 1f) else 1f
        val pixels = if (alpha != 1f) MpvSourceNative.subtitleBitmapStyled(session.host.handle, version, rgb, alpha)
            else if (rgb == 0xffffff) MpvSourceNative.subtitleBitmap(session.host.handle, version)
            else MpvSourceNative.subtitleBitmapTinted(session.host.handle, version, rgb)
        return if (active(session)) pixels else ByteArray(0)
    }
    private fun refreshPlayback(explicit: Boolean = false) {
        worker.post {
            val needsAudio = !stopped && foreground && (comicReader?.wantsAudio==true || globalVoiceManager?.wantsAudio==true || hosts.any {
                !it.closing && it.handle > 0 && (it.playing || it.narration?.wantsPreview == true || it.narration?.wantsPauseDrain == true || it.voiceClone?.wantsAudio==true) && it.needsAudio()
            })
            if (needsAudio && audioFocus == null) context()?.let { app ->
                audioFocus = MpvAudioFocus(app) { change ->
                    // Stop as soon as loss arrives; waiting for RVM work to
                    // finish must not keep audio playing over another app.
                    if (change != MpvAudioFocusGate.Change.GAIN) hosts.filter { !stopped && !it.closing && it.needsAudio() }.forEach {
                        if (change == MpvAudioFocusGate.Change.LOSS) it.playing = false
                        it.narration?.allow(false)
                        it.voiceClone?.allow(false)
                        if (it.handle > 0) MpvSourceNative.setPlaying(it.handle, false)
                    }
                    if(change != MpvAudioFocusGate.Change.GAIN){globalVoiceManager?.allow(false);comicReader?.audioFocus(false)}
                    if (change == MpvAudioFocusGate.Change.LOSS) sessions.values.filter { active(it) && it.host.needsAudio() }.forEach {
                        event("mpv_state", it, JSONObject().put("state", "paused").put("audio_focus_change", "loss"))
                    }
                    refreshPlayback()
                }
            }
            val granted = if (needsAudio) audioFocus?.acquire(explicit) == true else {
                audioFocus?.release(); true
            }
            if(comicReader?.wantsAudio==true)comicReader?.audioFocus(foreground&&granted)
            audioFocusState = if (needsAudio) audioFocus?.state() ?: "unavailable" else "none"
            if(!foreground||!granted)globalVoiceManager?.allow(false)
            hosts.forEach { host -> if (!stopped && !host.closing && host.handle > 0) {
                val allowed = foreground && host.playing && host.narration?.holdsPlayback != true && (!host.needsAudio() || granted)
                host.narration?.allow(foreground && (host.playing || host.narration?.wantsPreview == true || host.narration?.wantsPauseDrain == true) && (!host.needsAudio() || granted))
                if(!foreground||!granted)host.voiceClone?.allow(false)
                if(host.voiceClone?.wantsAudio==true||globalVoiceManager?.wantsAudio==true){
                    MpvSourceNative.setNarrationGain(host.handle,0.0);host.cloneGainApplied=true
                }else if(host.cloneGainApplied){
                    MpvSourceNative.setNarrationGain(host.handle,1.0);host.cloneGainApplied=false
                }
                MpvSourceNative.setPlaying(host.handle, allowed)
            } }
        }
    }
    fun draw() {
        for (session in sessions.values) synchronized(session.lock) {
            try {
                if (session.disposed.get()) { cleanup(session); return@synchronized }
                if (!active(session) || session.host.handle == 0L) return@synchronized
                check(session.host.owner == EGL14.eglGetCurrentContext()) { "MPV owner GL context changed" }
                if (session.renderer > 0 || session.host.layer) {
                    if (session.renderer > 0) { pollRetirements(session); finishUploads(session) }
                    // Sample the current display claim, even if a newer frame arrived after the
                    // request. The private PBO remains valid after normal retirement of this slot.
                    val light = session.eyeLight
                    if (light != null && light.pending) {
                        val token = if (session.display.drawn(session.drawnToken)) session.drawnToken else 0L
                        light.draw(session.renderer, token, (session.pairs[token]?.optInt("warp_texture_id") ?: 0) > 0)
                    }
                    if (session.display.drawn(session.drawnToken)) {
                        session.ownerDraws++
                        session.pairs[session.drawnToken]?.let { pair ->
                            val frame = pair.getLong("frame_id")
                            val epoch = pair.getLong("source_epoch")
                            if (frame != session.lastPostDrawFrame || epoch != session.lastPostDrawEpoch) {
                                session.uniquePostDrawFrames++
                                session.lastPostDrawFrame = frame
                                session.lastPostDrawEpoch = epoch
                            }
                            // A layer identity's picture needs no inference of its own (Alpha plan B masks it on the layer).
                            session.end.postDraw(identity(pair), pair.getLong("source_epoch"),
                                pair.getBoolean("inference_ran") || pair.optString("color_target") == "layer")
                        }
                    }
                }
                finishCopy(session)
                if (!session.inference && session.normalFastPath) finishUploads(session)
                if (session.copying != null) return@synchronized
                // Open/revise starts MPV paused until Godot displays the first complete pair.
                // Taking that frame before RVM is ready drops it in drain(); paused MPV then
                // has no new frame to offer and the Alpha transition never completes.
                val effectReady = !session.alpha || session.model?.isReady() == true
                if (effectReady) {
                    val source = session.pendingSource ?: MpvSourceNative.acquire(session.host.handle)
                        .takeIf { it.isNotEmpty() }?.let { JSONObject(it) }
                    session.pendingSource = null
                    if (source != null && !capture(session, source)) {
                        session.pendingSource = source
                        session.deferredCopies++
                    }
                }
                if (BuildConfig.DEBUG && session.layerAlpha && session.debugTicks++ % 144 == 0L)
                    android.util.Log.i("QuestPlayer", "layer alpha draw effectReady=$effectReady copying=${session.copying != null} " +
                        "pending=${session.pendingSource != null} model=${session.model?.isReady()} captured=${session.captured} masks=${session.layerMasks} " +
                        "playing=${session.host.playing} uploads=${session.alphaUploads.size}")
                // Alpha turned off in place: frames go on unheld (and the audio delay returns to zero below).
                // The rate first: held frames above it (all of them at startup) would fill every packed copy.
                session.host.copy?.maxFps = if (session.layerAlpha) alphaRateLimit else 0
                session.host.frames?.hold = session.layerAlpha
                if (session.layerAlpha) session.host.frames?.releaseStale(HOLD_LIMIT_MS)
                if (session.layerAlpha) showPresentedMasks(session)
                if (BuildConfig.RVM_DISTILL_AB && session.layerAlpha && session.abMaskCaptureNs > 0) {
                    val presented = session.host.frames?.presented ?: -1L
                    if (presented >= 0 && presented != session.abLastPresented) {
                        session.abLastPresented = presented
                        session.abAge?.sample((System.nanoTime() - session.abMaskCaptureNs) / 1000, session.abMaskMixed)
                    }
                }
                if (session.layerAlpha && session.copying == null && session.cadence.hasRoom(System.nanoTime()) &&
                    session.model?.isReady() == true)
                    captureFanout(session)
                if (System.nanoTime() >= session.host.nextStatusNs) {
                    session.host.nextStatusNs = System.nanoTime()+250_000_000L
                    Trace.beginSection("T3D.mpvStatus")
                    try {
                    Trace.beginSection("T3D.mpvStatus.native")
                    MpvSourceNative.setOrdered(session.host.handle, ordered(session)) // the backend can change while playing
                    val status = JSONObject(MpvSourceNative.status(session.host.handle))
                    Trace.endSection()
                    inspectInterleave(session.host, status)
                    reorderStarved(session.host, status)
                    if (BuildConfig.DEBUG && session.renderer > 0)
                        status.put("bridge", JSONObject(RenderBridgeNative.stats(session.renderer)))
                    status.put("normal_fast_path", !session.inference && session.normalFastPath)
                        .put("layer_active", session.host.layer)
                        .put("rvm_video_fps_cap", frameCap(session))
                    // Compose the user's track correction with automatic video hold, including
                    // revisions that no longer have a fanout. Both writers share the host lock.
                    synchronized(session.host) {
                        // 2D->3D holds frames for their own map, which delays the picture the same way. Its wait is
                        // short and steady, so a finer step follows it; until a new generation (a seek) has
                        // measured its own, the delay stays where it was.
                        val depthDelay = if (session.depth) session.depthModel?.audioDelayMs else null
                        if (depthDelay != null) session.depthHoldMs = depthDelay
                        val depthHold = session.depthHoldMs
                        // Godot paces the picture layer (tone-mapped frames or stereo pairs). Only
                        // stereo pairs also wait for a depth map. The decoder copy has its own delay.
                        val delay = if (session.layerAlpha) Math.round(session.host.frames?.holdMs ?: 0.0) / 1000.0
                            else if (session.pairDelaySet || (session.depth && depthHold != null)) Math.round((depthHold ?: 0.0) + session.pairDelayMs) / 1000.0
                            else if (session.depth) session.host.pipelineAudioDelay
                            else Math.round(session.host.copy?.holdMs ?: 0.0) / 1000.0
                        val step = if (session.depth) 0.008 else 0.02
                        if (Math.abs(delay - session.host.pipelineAudioDelay) >= step && MpvSourceNative.setAudioDelay(session.host.handle, delay + session.host.userAudioDelay))
                            session.host.pipelineAudioDelay = delay
                        session.audioDelay = session.host.pipelineAudioDelay
                    }
                    status.put("user_audio_delay_seconds", session.host.userAudioDelay)
                    session.host.insv?.let { status.put("insv", JSONObject(InsvNative.stats(it.handle)).put("width", session.host.insvWidth)
                        .put("source_width", it.panoramaWidth).put("preview", it.preview)) }
                    session.host.frames?.let { fanout ->
                        status.put(if (fanout is LayerCopy) "layer_copy" else "layer_fanout",
                            fanout.stats().put("masks", session.layerMasks).put("audio_delay", session.audioDelay)
                            .put("mask_latency_ms", session.maskLatencyMs).put("masks_in_flight", session.cadence.size)
                            .put("mask_blends", session.maskBlends).put("mask_interval_ms", session.masks.intervalMs)
                            .put("mask_vector_draws", session.maskVectorDraws).put("mask_motion_ms", MaskMotionFields.searchMs))
                    }
                    session.roi?.status()?.forEach { (key, value) -> status.put(key, if (value is List<*>) JSONArray(value) else value) }
                    session.model?.stats()?.forEach { (key, value) -> status.put(key, value) }
                    session.depthModel?.stats()?.forEach { (key, value) -> status.put(key, value) }
                    session.portraitDepth?.let { status.put("portrait_depth", JSONObject(it.stats())) }
                    val details = status.optJSONObject("details")
                    if (status.optJSONObject("startup_native")?.optLong("first_published_us", -1)?.let { it >= 0 } == true) {
                        // Audio metadata can arrive before the video output exists.
                        // An ASR startup hold must not prevent that first frame and
                        // trigger MPV's output-initialization watchdog.
                        session.host.listeningOutputReady = true
                        discoverCloudCompanions(session.host)
                    } else session.host.networkLease?.let(networkProgress)?.let { MpvSourceNative.setReceived(session.host.handle, it.bytes) }
                    if (session.host.subtitleMemoryId.isNotEmpty()) status.put("subtitle_memory_id", session.host.subtitleMemoryId)
                    if (session.host.danmaku.isNotEmpty()) status.put("sidecar_danmaku", true)
                    subtitleFileResult(session, details)
                    if (!details?.optString("codec").isNullOrEmpty()) {
                        val available = (details?.optJSONArray("audio_tracks")?.length() ?: 0) > 0 && session.host.audio
                        if (available != session.host.audioAvailable) {
                            session.host.audioAvailable = available; refreshPlayback()
                        }
                    }
                    val terminal = if (status.optBoolean("eof_source_resolved")) status.optJSONObject("eof_source_ticket") else null
                    session.end.observe(terminal?.let { MpvEndGate.Source(it.getLong("source_epoch"), it.getLong("frame_id"), it.getLong("pts_us")) })
                    Trace.beginSection("T3D.mpvStatus.narration")
                    val narrationStatus = session.host.narration?.status() ?: JSONObject().put("state", "off")
                    Trace.endSection()
                    Trace.beginSection("T3D.mpvStatus.emit")
                    event("mpv_state", session, status.put("alpha_requested", session.alpha).put("depth_requested", session.depth)
                        .put("startup_bridge", JSONObject(session.host.startup as Map<*, *>))
                        .put("interleave_leading_audio_bytes", session.host.interleavePolicy.leadingAudioBytes)
                        .put("network_interleave_diagnostic", session.host.interleavePolicy.diagnostic)
                        .put("network_interleave_region_cache", session.host.interleavePolicy.regionCache)
                        .put("network_reinterleaved_view", session.host.playbackLayout != null)
                        .put("network_interleave_retry", session.host.interleaveRetry)
                        .put("network_interleave_restart_ms", session.host.interleaveRestartMs)
                        .put("source_start_ms", session.host.startMs)
                        .put("captured_frames", session.captured)
                        .put("display_claims", session.display.heldClaims()).put("post_draw_frames", session.ownerDraws)
                        .put("unique_post_draw_frames", session.uniquePostDrawFrames).put("rvm_model_created", session.model != null)
                        .put("rvm_model_ready", session.model?.isReady() == true)
                        .put("producer_copy_deferred", session.deferredCopies).put("producer_copy_pending", session.pendingSource != null)
                        .put("copy_fence_waits", session.copyFenceWaits)
                        .put("eof_pair_post_draw", session.end.complete()).put("eof_presented_slot", session.end.completedSlot())
                        .put("audio_focus", audioFocusState).put("narration", narrationStatus))
                    Trace.endSection()
                    if (status.optString("state") == "failed" || status.optBoolean("render_failed")) {
                        val failure = PlaybackFailure.native(status)
                        // Whether the all-files permission was there when the system refused the file.
                        if (failure.reason == "file_access_denied") traceFileRefusal()
                        // The parser found no MP4 index. Before saying the file is incomplete, look at its
                        // boxes through the same input, off this thread and while the source's reader still exists.
                        // A format nothing recognised: record what its first bytes look like (zero fill,
                        // an archive, another container) the same way.
                        val index = failure.reason == "media_incomplete"
                        val host = session.host
                        val unexplained = PlaybackFailure.unexplainedFile(failure, host.narrationPath)
                        if (!index && !unexplained && failure.reason != "unknown_format") throw PlaybackFailureException(failure)
                        val check = host.boxCheck ?: java.util.concurrent.FutureTask {
                            if (index) Mp4BoxCheck.inspect(host.narrationPath) else Mp4BoxCheck.inspectHead(host.narrationPath)
                        }.also {
                            host.boxCheck = it; host.boxCheckNs = System.nanoTime()
                            Thread(it, "QuestMp4BoxCheck").apply { isDaemon = true }.start()
                        }
                        if (check.isDone || System.nanoTime() - host.boxCheckNs > BOX_CHECK_WAIT_NS) {
                            val result = if (check.isDone) runCatching { check.get() }.getOrNull() else null
                            android.util.Log.w("QuestPlayer", result?.line ?: if (index) "MP4 box check unavailable: timeout" else "File head check unavailable: timeout")
                            val checked = if (index) PlaybackFailure.indexChecked(failure, result)
                                else if (unexplained) PlaybackFailure.fileChecked(failure, result) else PlaybackFailure.headChecked(failure, result)
                            if (checked.reason == "file_access_denied") traceFileRefusal()
                            throw PlaybackFailureException(checked)
                        }
                    }
                    } finally { Trace.endSection() }
                }
            } catch (failure: Throwable) { fail(session, "MPV_FRAME_PIPELINE_FAILED", failure) }
        }
        for (host in hosts) if (host.closing && !host.sourcePreparing && sessions.values.none { it.host === host }) {
            try {
                if (host.handle == 0L || MpvSourceNative.close(host.handle, host.owner != EGL14.eglGetCurrentContext())) {
                    host.handle = 0
                    // Release only after MPV and its optional copy producer have stopped writing.
                    if (host.frames?.pollClosed() == false) continue
                    host.fanout = null; host.copy = null
                    host.insv?.let { film -> host.insv = null; worker.post { InsvNative.close(film.handle) } }
                    layerSurfaceLease.release(host) { if (host.layer) VideoLayerNative.destroySurface() }
                    host.layer = false; host.layerSurface = null
                    host.closeDescriptors()
                    if (host.closeReported) emitSource(0, JSONObject().put("kind", "close_finished")
                        .put("scheme", MpvSourceDiagnostics.scheme(host.uri)).put("closing_ms", closingMs(host)))
                    hosts.remove(host)
                } else if (!host.closeStuckLogged) {
                    // Diagnostics only: a source that does not finish closing keeps a native slot.
                    val wait = JSONObject(MpvSourceNative.closeWait(host.handle))
                    if (wait.optLong("closing_ms") >= 5000) {
                        host.closeStuckLogged = true
                        android.util.Log.w("QuestPlayer", "MPV source still closing: $wait")
                    }
                }
            } catch (_: Throwable) { /* Preserve ownership and retry; never close a descriptor still used by MPV. */ }
        }
        reportStuckCloses()
    }
    private fun traceFileRefusal() { runCatching {
        android.util.Log.w("QuestPlayer", "Local file refused: all_files=" +
            (if (android.os.Build.VERSION.SDK_INT >= 30 && android.os.Environment.isExternalStorageManager()) 1 else 0) +
            " sdk=" + android.os.Build.VERSION.SDK_INT)
    } }
    private fun closingMs(host: Host) =
        if (host.closeRequestedMs < 0) -1L else android.os.SystemClock.elapsedRealtime() - host.closeRequestedMs
    private fun emitSource(id: Int, json: JSONObject) = emit("mpv_source_diagnostic", id, json.toString())
    /** Diagnostics: whether the headset takes any sound, asked when a film's sound clock stopped. */
    fun probeSoundOutput(id: Int) {
        Thread({ runCatching { emitSource(id, SoundOutputProbe.run().put("kind", "sound_output_probe")) } }, "SoundOutputProbe").apply { isDaemon = true }.start()
    }
    /** Diagnostics only, once per source: where a close still waits after five seconds. A source that never
     * finishes keeps its native slot, and later opens wait behind it. */
    private fun reportStuckCloses() {
        for (host in hosts) {
            if (!host.closing || host.closeReported || closingMs(host) < MpvSourceDiagnostics.STUCK_MS) continue
            host.closeReported = true
            try {
                val attached = sessions.values.firstOrNull { it.host === host }
                val wait = if (host.handle > 0) runCatching { JSONObject(MpvSourceNative.closeWait(host.handle)) }.getOrNull() else null
                val report = MpvSourceDiagnostics.source("close_stuck", host.uri, host.loadingPhase, host.layerRequested, host.layer,
                    host.startup.containsKey("first_pair_bound_ms"), host.startup)
                    .put("closing_ms", closingMs(host))
                    .put("stage", MpvSourceDiagnostics.closeStage(host.sourcePreparing, attached != null, host.handle > 0, wait?.optString("stage")))
                    .put("held_claims", attached?.let { synchronized(it.lock) { it.display.heldClaims() } } ?: 0)
                MpvSourceDiagnostics.native(wait)?.let { report.put("native", it) }
                emitSource(attached?.id ?: 0, report)
            } catch (_: Throwable) { /* Diagnostics never change the close. */ }
        }
    }
    /** Closing sources past the stuck threshold, oldest first; diagnostics only. */
    private fun stuckCloses(except: Host) = hosts.filter { it !== except && it.closing && closingMs(it) >= MpvSourceDiagnostics.STUCK_MS }
        .sortedByDescending { closingMs(it) }
    private fun reportAbandoned(session: Session, reason: String) {
        val host = session.host
        val firstFrame = host.startup.containsKey("first_pair_bound_ms")
        if (!MpvSourceDiagnostics.abandoned(firstFrame, host.elapsedMs(), reason)) return
        try {
            val wait = if (host.handle > 0) runCatching { JSONObject(MpvSourceNative.closeWait(host.handle)) }.getOrNull() else null
            val stuck = stuckCloses(host)
            val report = MpvSourceDiagnostics.source("abandoned_before_first_frame", host.uri, host.loadingPhase,
                host.layerRequested, host.layer, false, host.startup)
                .put("reason", reason).put("elapsed_ms", host.elapsedMs()).put("source_preparing", host.sourcePreparing)
                .put("native_created", host.handle > 0).put("stuck_sources", stuck.size)
                .put("oldest_stuck_ms", stuck.firstOrNull()?.let(::closingMs) ?: -1L)
            MpvSourceDiagnostics.native(wait)?.let { report.put("native", it) }
            emitSource(session.id, report)
        } catch (_: Throwable) { /* Diagnostics never change the close. */ }
    }
    /** Render bridge slots of a 2D->3D session. Frames waiting for their own depth map keep one each
     * (DepthHold.MAX_WAITING) beside the four or five on their way to the display: with the usual seven,
     * 60 fps video lost every fifth frame on a Quest 3. */
    private val DEPTH_SLOTS = 10
    private fun capture(session: Session, source: JSONObject): Boolean {
        if (source.optString("color_target") == "layer") return captureLayer(session, source)
        val producer = source.getLong("producer_token")
        var releaseProducer = true
        try {
            check(source.getBoolean("source_ticket_valid") && source.getBoolean("producer_fence_ready") && source.getBoolean("owner_context_shared"))
            session.host.insv?.let { source.put("insv", true).put("insv_steady", it.canSteady).put("insv_preview", it.preview).put("insv_lens_missing", it.lensMissing)
                .put("source_width", it.panoramaWidth).put("source_height", it.panoramaWidth / 2).put("pixel_aspect", 1.0).put("stereo_mode", "mono") }
            if (source.optBoolean("spatial_video")) session.spatial = true
            if (source.optBoolean("multiview")) rememberMultiview(session.host.uri)
            val width = source.getInt("width"); val height = source.getInt("height")
            check(!session.stereo || (if (session.topBottom) height else width) % 2 == 0)
            val eyeWidth = if (session.stereo && !session.topBottom) width / 2 else width
            val eyeHeight = if (session.topBottom) height / 2 else height
            val epoch = source.getLong("source_epoch")
            when (session.sourceEpochGate.observe(epoch)) {
                MpvSourceEpochGate.Action.DROP -> return true
                MpvSourceEpochGate.Action.REVISE -> {
                    // HLS discontinuities and native VO resets can happen without a UI seek.
                    // Retire this producer in finally; Godot reuses its normal revision flow
                    // to invalidate the old model, queued copies and display identities.
                    event("mpv_state", session, JSONObject(MpvSourceNative.status(session.host.handle))
                        .put("source_epoch_change", JSONObject().put("previous", session.sourceEpoch).put("next", epoch)))
                    return true
                }
                MpvSourceEpochGate.Action.ACCEPT -> Unit
            }
            if (session.sourceEpoch == 0L) session.sourceEpoch = epoch
            check(session.sourceEpoch == epoch) { "Source epoch changed without processing generation reset" }
            if (session.renderer == 0L) {
                // The native registry holds two bridges. Sessions replaced a moment ago keep theirs until the
                // display lets go of their last frame; a third one waits for that instead of failing playback.
                val retiring = sessions.values.filter { it !== session && it.renderer > 0 }
                if (retiring.size >= 2) {
                    if (!session.bridgeWaitLogged) {
                        session.bridgeWaitLogged = true
                        session.bridgeWaitNs = System.nanoTime()
                        android.util.Log.w("QuestPlayer", "Session ${session.id} waits for a render bridge: " + retiring.joinToString {
                            "${it.id} disposed=${it.disposed.get()} claims=${it.display.heldClaims()} retiring=${it.retiring.size}" })
                    }
                    releaseProducer = false
                    return false
                }
                if (session.bridgeWaitLogged)
                    android.util.Log.w("QuestPlayer", "Session ${session.id} got a render bridge after ${(System.nanoTime() - session.bridgeWaitNs) / 1_000_000} ms")
                session.owner = EGL14.eglGetCurrentContext()
                session.renderer = RenderBridgeNative.create(width, height, session.dims[0], session.dims[1], session.stereo, session.topBottom)
                if (session.depth) { RenderBridgeNative.enableEdgeFill(session.renderer); RenderBridgeNative.setSlotLimit(session.renderer, DEPTH_SLOTS) }
                // Debug A/B only: 2D->3D keeps 6 of 7 slots busy (a full-size color each, 232 MB at 4K), but
                // 5 slots skipped 11% of the frames and 4 slots 30% on Quest 3, so the saver leaves them.
                val slotLimit = debugInt("debug.vrpp.bridge.slots", 0)
                if (slotLimit > 0) RenderBridgeNative.setSlotLimit(session.renderer, slotLimit)
                // Not on GPUs whose drivers cannot share AHardwareBuffers with MNN (masks stayed empty).
                if (session.alpha && session.vulkan && session.alphaCpu == 0 && !debugZeroCopyDisabled && RvmNative.zeroCopySupport() != 0)
                    session.zeroCopy = RenderBridgeNative.enableZeroCopy(session.renderer, RvmNative.stereoBatch())
                // Alpha keeps each captured MPV slot for the pair's life instead of copying 8K (~270MB
                // of bus traffic per frame); MPV has spare slots for the frames in flight.
                // Normal direct playback holds the decoder image (or, for Profile 5/software decode, the MPV
                // color) the same way, so no frame is copied at all.
                if ((session.alpha || normalDirect(session)) && !debugBorrowDisabled)
                    session.borrow = RenderBridgeNative.enableBorrowedColor(session.renderer)
                if (session.roiEnabled && !debugRoiDisabled) session.roi = RoiController(RenderBridgeNative.fullInputRect(session.renderer),
                    session.dims[0], session.dims[1], eyeWidth, eyeHeight)
            }
            val buffer = source.optLong("hardware_buffer", 0L)
            // A decoder image published for an earlier direct session: release it and wait for the next frame.
            if (buffer != 0L && !(session.borrow && (session.alpha || normalDirect(session)))) return true
            val plan = session.roi?.plan()
            // 2x reductions of the copied frame (flat QIYU playback, flat shader-parallax 2D->3D): every texture capture.
            if (buffer == 0L) {
                val levels = session.colorLevels
                if (levels != session.colorLevelsSent) { RenderBridgeNative.setColorLevels(session.renderer, levels); session.colorLevelsSent = levels }
            }
            val token = if (buffer != 0L && !session.inference)
                RenderBridgeNative.captureOpaqueBuffer(session.renderer, buffer, source.getInt("buffer_width"), source.getInt("buffer_height"))
            else if (buffer != 0L)
                RenderBridgeNative.captureBufferRoi(session.renderer, buffer, source.getInt("buffer_width"), source.getInt("buffer_height"),
                    plan?.rect ?: RenderBridgeNative.fullInputRect(session.renderer), plan?.scout ?: false)
            else if (!session.inference && session.normalFastPath)
                RenderBridgeNative.captureOpaqueTexture(session.renderer, source.getInt("color_texture_id"))
            else if (plan != null)
                RenderBridgeNative.captureTextureRoi(session.renderer, source.getInt("color_texture_id"), plan.rect, plan.scout)
            // 2D->3D stages (and later reads back) a model input only when the depth model will take it.
            else RenderBridgeNative.captureTexture(session.renderer, source.getInt("color_texture_id"),
                session.alpha || (session.depth && session.depthModel?.wantsInput(source.getLong("frame_id"), source.getLong("pts_us")) == true).also { source.put("depth_input_staged", it) })
            if (token == 0L) {
                // A full consumer ring must not consume the only remaining EOF
                // frame. Keep the immutable producer lease and retry next draw.
                releaseProducer = false
                return false
            }
            if (session.borrow) { session.copyingProducer = producer; releaseProducer = false }
            if (session.alpha && !session.stereo && !session.layerAlpha) RenderBridgeNative.stagePortraitShot(session.renderer, token)
            val ticket = DecodedFrameGate.Ticket(session.scope, source.getLong("frame_id"), source.getLong("pts_us"), 1, 1)
            val sourceAspect = eyeWidth.toDouble()/eyeHeight
            val inputAspect = session.dims[0].toDouble()/session.dims[1]
            val rect = plan?.rect?.map { it.toDouble() }
                ?: if (sourceAspect > inputAspect) { val h = inputAspect/sourceAspect; listOf(0.0, (1-h)*0.5, 1.0, h) }
                else { val w = sourceAspect/inputAspect; listOf((1-w)*0.5, 0.0, w, 1.0) }
            source.put("producer_color_texture_id", source.getInt("color_texture_id"))
                .put("mpv_source_handle", session.host.handle)
                .put("godot_context_shared", true)
                .put("slot_token", token).put("format_revision", 1).put("effect_revision", 1)
                .put("session_id", session.id).put("logical_session_id", session.scope.logicalSessionId).put("generation", session.scope.generation)
                .put("input_width", session.dims[0]).put("input_height", session.dims[1]).put("profile_key", session.profile)
                .put("input_layout", "float32_CHW_RGB_0_1").put("model_content_rect", JSONArray(rect)).put("stereo_sbs", session.stereo).put("top_bottom", session.topBottom)
                .put("source_pts_verified", true).put("source_ticket_origin", "private_same_mpv_render_transaction")
                .put("alpha_requested", session.alpha).put("depth_requested", session.depth).put("immutable_color_frame", true)
            if (plan != null) source.put("roi_window_id", plan.windowId).put("roi_scout", plan.scout).put("roi_zoomed", plan.zoomed)
            session.copying = ticket to token; session.copyingPair = source
            return true
        } finally {
            // This consumer fence follows the full-resolution GPU copy and small
            // input staging. There is never a CPU readback of the source image.
            if (releaseProducer)
                check(MpvSourceNative.release(session.host.handle, producer)) { "Producer lease release failed" }
        }
    }
    /** Alpha plan B: the newest frame fanned out from the layer surface becomes the RVM input, as a decoder
     * capture does in MPV direct mode, at the Alpha rate. Its mask goes to the mask layer (finishUploads). */
    private fun captureFanout(session: Session) {
        val frame = session.host.frames?.take() ?: return
        try {
            if (!session.host.stepping && !session.cadence.due(frame.timestampNs, alphaRateLimit)) return
            val width = frame.width; val height = frame.height
            if (LayerCopy.exceedsSlots(width, height)) return // Godot turns Alpha off for this film at its first picture
            check(!session.stereo || (if (session.topBottom) height else width) % 2 == 0)
            val eyeWidth = if (session.stereo && !session.topBottom) width / 2 else width
            val eyeHeight = if (session.topBottom) height / 2 else height
            if (session.renderer == 0L) {
                session.owner = EGL14.eglGetCurrentContext()
                session.renderer = RenderBridgeNative.create(width, height, session.dims[0], session.dims[1], session.stereo, session.topBottom)
                if (session.depth) { RenderBridgeNative.enableEdgeFill(session.renderer); RenderBridgeNative.setSlotLimit(session.renderer, DEPTH_SLOTS) }
                if (session.vulkan && session.alphaCpu == 0 && !debugZeroCopyDisabled && RvmNative.zeroCopySupport() != 0)
                    session.zeroCopy = RenderBridgeNative.enableZeroCopy(session.renderer, RvmNative.stereoBatch())
                if (session.roiEnabled && !debugRoiDisabled) session.roi = RoiController(RenderBridgeNative.fullInputRect(session.renderer),
                    session.dims[0], session.dims[1], eyeWidth, eyeHeight)
            }
            val plan = session.roi?.plan()
            val buffer = RenderBridgeNative.hardwareBufferPointer(frame.buffer)
            val token = RenderBridgeNative.captureBufferRoi(session.renderer, buffer, frame.bufferWidth, frame.bufferHeight,
                plan?.rect ?: RenderBridgeNative.fullInputRect(session.renderer), plan?.scout ?: false)
            if (token == 0L) return
            val ticket = DecodedFrameGate.Ticket(session.scope, frame.sequence, frame.timestampNs / 1000, 1, 1)
            val sourceAspect = eyeWidth.toDouble()/eyeHeight
            val inputAspect = session.dims[0].toDouble()/session.dims[1]
            val rect = plan?.rect?.map { it.toDouble() }
                ?: if (sourceAspect > inputAspect) { val h = inputAspect/sourceAspect; listOf(0.0, (1-h)*0.5, 1.0, h) }
                else { val w = sourceAspect/inputAspect; listOf((1-w)*0.5, 0.0, w, 1.0) }
            val pair = JSONObject().put("width", width).put("height", height)
                .put("buffer_width", frame.bufferWidth).put("buffer_height", frame.bufferHeight)
                .put("frame_id", frame.sequence).put("pts_us", frame.timestampNs / 1000).put("source_epoch", session.sourceEpoch)
                .put("mpv_source_handle", session.host.handle).put("slot_token", token).put("format_revision", 1).put("effect_revision", 1)
                .put("session_id", session.id).put("logical_session_id", session.scope.logicalSessionId).put("generation", session.scope.generation)
                .put("input_width", session.dims[0]).put("input_height", session.dims[1]).put("profile_key", session.profile)
                .put("input_layout", "float32_CHW_RGB_0_1").put("model_content_rect", JSONArray(rect))
                .put("stereo_sbs", session.stereo).put("top_bottom", session.topBottom)
                .put("source_pts_verified", true).put("source_ticket_origin", "layer_fanout")
                .put("alpha_requested", true).put("depth_requested", false).put("immutable_color_frame", true).put("layer_alpha", true)
            // Zero-copy model inputs need no CPU planes (finishCopy reads this key).
            if (session.zeroCopy) pair.put("hardware_buffer", buffer)
            if (plan != null) pair.put("roi_window_id", plan.windowId).put("roi_scout", plan.scout).put("roi_zoomed", plan.zoomed)
            session.copying = ticket to token; session.copyingPair = pair
            if (session.captureNs.size > 16) session.captureNs.clear() // tokens the model dropped
            val now = System.nanoTime()
            if (BuildConfig.RVM_DISTILL_AB) pair.put("ab_capture_ns", now)
            session.cadence.captured(token, frame.timestampNs, now); session.captureNs[token] = now
        } finally { frame.release() } // the capture's EGLImage holds the buffer now
    }
    /** GPU copy: a finished mask goes up once the copy thread has drawn its frame; of several, the newest
     * shown (the others are retired). A frame between two masks shows them mixed (LayerMaskSchedule). */
    private fun showPresentedMasks(session: Session) {
        val presented = session.host.frames?.presented ?: return
        session.masks.blend = alphaMaskBlend && session.masksMayBlend
        val shown = session.masks.show(presented) { retire(session, it) } ?: return
        showLayerMask(session, shown.mask.token, shown.mask.value, shown.next, shown.weight)
    }
    /** Alpha plan B: the finished mask, drawn over the frame layout into the mask swapchain (slot 2);
     * mixed with [next] by [weight] for a frame between the two. */
    private fun showLayerMask(session: Session, token: Long, pair: JSONObject, next: LayerMaskSchedule.Mask<JSONObject>? = null, weight: Float = 0f) {
        val layout = if (!session.stereo) 0 else if (session.topBottom) 2 else 1
        // A lens film shows unrolled: its mask too, at the shown picture's proportions.
        val lens = layerLens?.takeIf { session.host.copy != null }
        val shown = lens?.let { LayerCopy.lensSize(pair.getInt("width"), pair.getInt("height"), it, session.host.maxWidth) }
        val width = shown?.first ?: pair.getInt("width"); val height = shown?.second ?: pair.getInt("height")
        // An ROI window puts the model's pixels on a small part of the frame: a coarse mask swapchain blurred
        // its edges into a halo of the video's background. 2048 per eye keeps the model's detail.
        // The memory saver keeps 1536 per eye: the RGBA swapchain is 100 MB at 4096 x 2048 x 3 images.
        val perEye = if (session.host.memorySaver) 1536.0 else 2048.0
        val scale = minOf(1.0, (if (layout == 1) perEye * 2 else perEye) / width)
        val maskWidth = maxOf(2, Math.round(width * scale).toInt()); val maskHeight = maxOf(2, Math.round(height * scale).toInt())
        val values = pair.getJSONArray("model_content_rect")
        val rect = FloatArray(4) { values.getDouble(it).toFloat() }
        try {
            if (!VideoLayerNative.createImage(MASK_SLOT, maskWidth, maskHeight, 1, false) || VideoLayerNative.acquireImage(MASK_SLOT) <= 0) return
            val edge = alphaEdge
            val nextRect = next?.value?.getJSONArray("model_content_rect")?.let { window -> FloatArray(4) { window.getDouble(it).toFloat() } }
            // Both masks through one window, and the worker searched the motion between their pictures.
            val field = if (next != null && nextRect != null && nextRect.contentEquals(rect)) MaskMotionFields.between(token, next.token) else null
            val drawn = VideoLayerNative.drawMask(MASK_SLOT, RenderBridgeNative.alphaTexture(session.renderer, token), rect, layout,
                session.dims[0], session.dims[1], edge[0], edge[1],
                next?.let { RenderBridgeNative.alphaTexture(session.renderer, it.token) } ?: 0, nextRect, weight,
                field?.data, field?.width ?: 0, field?.height ?: 0, field?.id ?: 0L,
                lens?.let { floatArrayOf(it[1], it[2], it[3], it[4], pair.getInt("width").toFloat(), pair.getInt("height").toFloat()) })
            if (VideoLayerNative.releaseImage(MASK_SLOT, false) && drawn) {
                VideoLayerNative.maskDrawn()
                if (BuildConfig.RVM_DISTILL_AB) {
                    session.abMaskCaptureNs = pair.optLong("ab_capture_ns")
                    session.abMaskMixed = next != null
                }
                // layerMasks stays the count of masks from the model: a mixed draw is the same two again.
                if (next == null) session.layerMasks++ else session.maskBlends++
                if (field != null) session.maskVectorDraws++
                layerMask = "${session.layerMasks} $maskWidth $maskHeight"
            }
        } finally {
            // The frames this mask belongs with (and the earlier ones) go to the compositor in the same frame.
            // One frame newer may show with this mask too (masks come every two or three frames): no frame
            // is then more than a frame away from its mask, and none waits for the mask after next.
            session.host.frames?.releaseThrough(pair.getLong("frame_id") + 1)
        }
    }
    /** Layer frame: an identity only, the picture is already on the compositor's surface. Offered to
     * Godot like a completed pair so its claim/seek/EOF bookkeeping is unchanged. */
    /** Whether a Dolby Vision decoder lists Profile 20 (MV-HEVC, 0x100000); the native source reads it
     * from the environment when it first looks for the MV-HEVC decoder. */
    private val dolbyMultiview: Boolean by lazy {
        val rows = MultiviewCodecs.rows()
        val listed = MultiviewCodecs.dolbyMultiview(rows)
        rows.forEach { runCatching { android.util.Log.i("QuestPlayer", "Multi-view decoder: $it") } }
        runCatching { android.system.Os.setenv("THRU3D_DOLBY_MULTIVIEW", if (listed) "1" else "0", true) }
        listed
    }
    private val multiviewSources: MutableSet<String> = java.util.Collections.synchronizedSet(HashSet())
    /** Also Godot's per-file memory, before an open: the file went to the two-view decoder in an earlier run. */
    fun rememberMultiview(uri: String) {
        if (multiviewSources.size >= 256) multiviewSources.clear()
        multiviewSources.add(uri)
    }
    private fun captureLayer(session: Session, source: JSONObject): Boolean {
        val producer = source.getLong("producer_token")
        val epoch = source.getLong("source_epoch")
        if (session.sourceEpoch == 0L) session.sourceEpoch = epoch
        if (epoch < session.sourceEpoch) { MpvSourceNative.release(session.host.handle, producer); return true }
        session.sourceEpoch = epoch
        val token = ++layerTokens
        if (source.optBoolean("multiview")) {
            // The decoder writes two views and the compositor shows the first. Only the layer copy draws
            // both, and it is made with the session: Godot opens the file again, which now has one.
            rememberMultiview(session.host.uri)
            if (session.host.copy == null) source.put("multiview_reopen", true)
        }
        session.host.insv?.let { film ->
            // The surface holds the panorama; MPV only knows the lens picture it decoded.
            source.put("insv", true).put("insv_steady", film.canSteady).put("insv_preview", film.preview).put("insv_lens_missing", film.lensMissing).put("multiview", false)
                .put("width", session.host.insvWidth).put("height", session.host.insvWidth / 2)
                .put("source_width", film.panoramaWidth).put("source_height", film.panoramaWidth / 2)
                .put("pixel_aspect", 1.0).put("stereo_mode", "mono")
        }
        if (session.host.copy?.views == 2) {
            // The surface holds the full-width pair, as a software-decoded spatial video's frame does.
            session.spatial = true
            source.put("spatial_video", true).put("width", source.getInt("width") * 2).put("source_width", source.getInt("source_width") * 2)
        }
        val width = source.getInt("width"); val height = source.getInt("height")
        val pair = source.put("slot_token", token).put("mpv_source_handle", session.host.handle)
            .put("session_id", session.id).put("logical_session_id", session.scope.logicalSessionId).put("generation", session.scope.generation)
            .put("format_revision", 1).put("effect_revision", 1).put("model_generation", 1)
            .put("input_width", session.dims[0]).put("input_height", session.dims[1]).put("profile_key", session.profile)
            .put("model_content_rect", JSONArray(listOf(0.0, 0.0, 1.0, 1.0)))
            .put("stereo_sbs", session.stereo).put("top_bottom", session.topBottom)
            .put("source_pts_verified", true).put("source_ticket_origin", "compositor_layer_playback_restart_or_position")
            .put("alpha_requested", false).put("depth_requested", false).put("inference_ran", false)
            .put("pair_identity_verified", true).put("alpha_kind", "none_layer").put("alpha_texture_id", 0)
            .put("alpha_width", session.dims[0] * 2).put("alpha_height", session.dims[1])
            .put("consumer_copy_fence_ready", true).put("buffer_width", width).put("buffer_height", height)
        session.leases[token] = Lease(DecodedFrameGate.Ticket(session.scope, source.getLong("frame_id"), source.getLong("pts_us"), 1, 1),
            pair, NO_PLANES.first, NO_PLANES.second, producer)
        session.captured++
        val obsolete = session.display.offer(identity(pair))
        if (BuildConfig.DEBUG && session.captured <= 4L) android.util.Log.i("QuestPlayer", "layer pair offer token=$token obsolete=$obsolete " +
            "alpha=${session.alpha} frame=${pair.optLong("frame_id")} pts=${pair.optLong("pts_us")} head=${session.display.readyToken()}")
        if (obsolete == token) { retire(session, token); return true }
        obsolete?.let { retire(session, it) }
        session.pairs[token] = pair; session.latestPair = pair.toString()
        val head = session.display.readyToken()
        if (head != null && (head == token || obsolete != null))
            session.pairs[head]?.let { emit("mpv_pair_available", session.id, it.toString()) }
        return true
    }
    private fun finishCopy(session: Session) {
        val copying = session.copying ?: return
        if (!RenderBridgeNative.ready(session.renderer, copying.second)) { session.copyFenceWaits++; return }
        val texture = RenderBridgeNative.texture(session.renderer, copying.second)
        val bytes = session.dims[0]*session.dims[1]*3*4
        val pair = session.copyingPair ?: error("Immutable copy descriptor missing")
        if (session.alpha && !session.stereo && !session.layerAlpha && !pair.has("portrait_shot_id")) {
            RenderBridgeNative.readPortraitShot(session.renderer, copying.second, session.portraitThumbnail)
            val shot = session.portraitShots.observe(session.portraitThumbnail, pair.getLong("pts_us"))
            pair.put("portrait_shot_id", shot.shot).put("portrait_shot_cut", shot.cut)
                .put("portrait_shot_reason", shot.reason).put("portrait_shot_difference", shot.difference)
                .put("portrait_shot_correlation", shot.correlation)
            if (shot.cut) session.roi?.let { roi ->
                val full = roi.resetShot()
                val zoomed = pair.optBoolean("roi_zoomed")
                pair.put("model_content_rect", JSONArray(full.rect.toList())).put("roi_window_id", full.windowId)
                    .put("roi_zoomed", false).put("roi_scout", false)
                // The cut was detected after input staging. Re-stage this very colour, so the first
                // new-shot RVM result does not inherit the old person's crop or recurrent state.
                if (zoomed) { RenderBridgeNative.restagePortraitFull(session.renderer, copying.second); return }
            }
        }
        // Decoder HardwareBuffers can still need host readback when RVM's GPU sharing self-test fails.
        // Use the same transport decision as submitShared/readInputs below, regardless of color source.
        val buffers = session.buffers.acquire(sharedAlpha = session.alpha && session.zeroCopy)
        pair.put("color_texture_id", texture).put("consumer_copy_fence_ready", true)
        val levels = RenderBridgeNative.levelTextures(session.renderer, copying.second)
        if (levels.isNotEmpty()) pair.put("color_level_ids", JSONArray(levels.toList()))
        val image = RenderBridgeNative.colorImage(session.renderer, copying.second)
        // A string: Godot's JSON parses numbers as doubles, which cannot hold a 64-bit (tagged) pointer.
        if (image != 0L) pair.put("color_target", "external").put("color_egl_image", image.toString()).put("color_uv_scale", JSONArray(listOf(
            pair.getInt("width").toDouble() / pair.getInt("buffer_width"), pair.getInt("height").toDouble() / pair.getInt("buffer_height"))))
        val lease = Lease(copying.first, pair, buffers.first, buffers.second, session.copyingProducer)
        session.copyingProducer = 0L
        session.leases[copying.second] = lease
        session.copying = null; session.copyingPair = null; session.captured++
        if (session.alpha && session.zeroCopy) {
            pair.put("alpha_transport", "zero_copy")
            val shared = RenderBridgeNative.zeroCopyBuffers(session.renderer, copying.second, false)
            val scout = if (pair.optBoolean("roi_scout")) RenderBridgeNative.zeroCopyBuffers(session.renderer, copying.second, true) else null
            session.model!!.submitShared(copying.first, copying.second, shared, pair, scout)
        } else if (session.alpha) {
            check(RenderBridgeNative.readInputs(session.renderer, copying.second, buffers.first, buffers.second))
            val scout = if (pair.optBoolean("roi_scout")) {
                val ring = (session.captured % SCOUT_BUFFERS).toInt()
                // Scouts skip frames, so the ring index can jump past the buffers made so far.
                while (session.scoutBuffers.size <= ring) session.scoutBuffers.add(
                    ByteBuffer.allocateDirect(bytes).order(ByteOrder.LITTLE_ENDIAN) to ByteBuffer.allocateDirect(bytes).order(ByteOrder.LITTLE_ENDIAN))
                session.scoutBuffers[ring].also { check(RenderBridgeNative.readScoutInputs(session.renderer, copying.second, it.first, it.second)) }
            } else null
            session.model!!.submit(copying.first, copying.second, buffers.first, buffers.second, pair, scout?.first, scout?.second)
        } else if (session.depth) {
            // Mono: one staged eye is sufficient. Frames the model skips
            // were not staged: they show with the latest map and cost no readback.
            val staged = pair.optBoolean("depth_input_staged")
            if (staged) {
                check(RenderBridgeNative.readMonoInput(session.renderer, copying.second, buffers.first))
                session.textProtection?.observe(buffers.first,session.dims[0],session.dims[1],pair)
            }
            session.depthModel!!.submit(copying.first, copying.second, if (staged) buffers.first else null, pair)
        } else {
            pair.put("model_generation", 1).put("inference_ran", false).put("pair_identity_verified", true)
                .put("alpha_kind", "opaque_numeric_mask")
            if (session.normalFastPath) {
                check(RenderBridgeNative.alphaReady(session.renderer, copying.second)) { "Opaque mask must share the completed color fence" }
                session.alphaUploads[copying.second] = Alpha(pair, session.opaque.first, session.opaque.second)
            } else upload(session, pair, session.opaque.first, session.opaque.second)
        }
    }
    private fun textRegions(session: Session,pair: JSONObject) {
        if(!session.depth || !depthTextProtection)return
        if(depthTextProtection&&pair.optBoolean("depth_ran")&&session.textProtection==null&&session.textProtectionFailure.isEmpty()) {
            session.textProtection=VideoTextProtection(context) {
                render(Runnable { synchronized(session.lock) {
                    if(active(session)&&session.host.handle>0&&!session.host.playing)
                        MpvSourceNative.requestFrame(session.host.handle)
                } })
            }
        }
        val snapshot=try { session.textProtection?.frame(session.renderer,pair.getLong("slot_token"),pair) ?: TextProtectionTransition.Snapshot.EMPTY }
        catch(failure: Throwable) {
            session.textProtection?.failed(failure);session.textProtection?.close();session.textProtection=null
            session.textProtectionFailure="text_detection_failed"
            RenderBridgeNative.releaseTextInput(session.renderer);TextProtectionTransition.Snapshot.EMPTY
        }
        RenderBridgeNative.textRegions(session.renderer,pair.getLong("slot_token"),snapshot.regions,snapshot.weights)
        pair.put("depth_text_regions",org.json.JSONArray(snapshot.regions.toList())).put("depth_text_weights",org.json.JSONArray(snapshot.weights.toList()))
        val stats=session.textProtection?.let { JSONObject(it.stats()) }
        if(stats!=null)pair.put("text_protection",stats.put("render_regions",snapshot.regions.size/4).put("transitioning",snapshot.animating))
        pair.put("text_protection_error",if(session.textProtectionFailure.isNotEmpty())session.textProtectionFailure else stats?.optString("error","").orEmpty())
    }
    private fun upload(session: Session, pair: JSONObject, left: ByteBuffer, right: ByteBuffer) {
        val token = pair.getLong("slot_token")
        if (pair.optBoolean("layer_alpha")) session.cadence.finished(token) // room for the next frame
        check(session.leases.containsKey(token)) { "Alpha color lease unavailable" }
        if (session.depth) {
            check(RenderBridgeNative.foreground(session.renderer, session.depthForeground, session.depthConvergence))
            check(RenderBridgeNative.turns(session.renderer, session.depthTurns))
            applyDepthTrim(session)
            check(RenderBridgeNative.limitNear(session.renderer, 0L, session.depthShift))
            check(RenderBridgeNative.steadyEdges(session.renderer, depthSteady && depthStretch))
            check(RenderBridgeNative.edgeFade(session.renderer, depthFade, session.depthConvergence))
            check(RenderBridgeNative.eyes(session.renderer, session.depthEyes))
            check(RenderBridgeNative.warpLimit(session.renderer, token, if (depthFullSize) FULL_SIZE_EYE else DEFAULT_EYE))
        }
        if (pair.optString("alpha_transport") == "zero_copy") check(RenderBridgeNative.commitZeroCopyAlpha(session.renderer, token))
        else check(RenderBridgeNative.uploadAlpha(session.renderer, token, left, right))
        var portraitPending = false
        if (session.alpha && !session.stereo && !pair.optBoolean("layer_alpha") && !session.portraitFailed) {
            if (session.portraitDepthAllowed == null) {
                val gpu = android.opengl.GLES20.glGetString(android.opengl.GLES20.GL_RENDERER).orEmpty()
                val adreno = Regex("Adreno.*?(\\d{3})", RegexOption.IGNORE_CASE).find(gpu)?.groupValues?.get(1)?.toIntOrNull() ?: 0
                session.portraitDepthAllowed = session.vulkan && adreno >= 700
            }
            portraitPending = session.portraitDepth != null && session.portraitDepthAllowed == true &&
                runCatching { RenderBridgeNative.stagePortraitMask(session.renderer, token); true }.getOrDefault(false)
            if (!portraitPending) preparePortrait(session, pair)
        }
        if (session.alpha && !session.stereo && session.portraitFailed)
            pair.put("source_layout", "mono").put("presentation_mode", "portrait_flat").put("portrait_fallback", "shape_unavailable")
        if (session.depth) textRegions(session, pair)
        // Without a native pair (stretch on older GPUs) the video shader samples the color through the near map.
        if (session.depth && pair.optBoolean("depth_ran")) {
            val stereo = stereoPair(session, token)
            if (stereo > 0) {
                val size = RenderBridgeNative.warpSize(session.renderer)
                pair.put("warp_texture_id", stereo).put("warp_width", size[0]).put("warp_height", size[1])
            } else pair.remove("warp_texture_id")
        }
        session.alphaUploads[token] = Alpha(pair, left, right, portraitPending)
    }
    /** The held color's native stereo pair: the fill warp, or edge stretching. */
    private fun stereoPair(session: Session, token: Long): Int =
        if (depthStretch) RenderBridgeNative.stretch(session.renderer, token, session.depthShift, session.depthConvergence,
            VideoDepthProfiles.allowStretch650(depthLayerPlatform, session.depthSpec.threads))
        else RenderBridgeNative.warp(session.renderer, token, session.depthShift, session.depthConvergence)
    private fun preparePortrait(session: Session, pair: JSONObject) {
        val token = pair.getLong("slot_token")
        val residual = session.portraitDepth?.frame(session.renderer, token, pair, session.portraitDepthAllowed == true, alphaFps)
        session.portraitDepth?.let { pair.put("portrait_depth", JSONObject(it.stats())) }
        val rect = pair.getJSONArray("model_content_rect")
        val full = RenderBridgeNative.fullInputRect(session.renderer)
        val zoom = (rect.getDouble(2) / full[2]).coerceIn(0.25, 16.0)
        val shape = runCatching { RenderBridgeNative.preparePortrait(session.renderer, token,
            (kotlin.math.ln(zoom) / kotlin.math.ln(2.0)).toFloat(), residual) }.getOrDefault(0)
        session.portraitFailed = shape <= 0
        if (shape > 0) pair.put("portrait_texture_id", shape).put("portrait_frame_id", pair.getLong("frame_id"))
            .put("portrait_slot_token", token).put("portrait_pts_us", pair.getLong("pts_us"))
            .put("source_layout", "mono").put("presentation_mode", "portrait_mesh")
        else pair.put("presentation_mode", "portrait_flat").put("portrait_fallback", "shape_unavailable")
    }
    private fun finishUploads(session: Session) {
        session.portraitDepth?.pollInput(session.renderer)
        try { session.textProtection?.poll(session.renderer) } catch(failure: Throwable) {
            session.textProtection?.failed(failure);session.textProtection?.close();session.textProtection=null
            session.textProtectionFailure="text_readback_failed";RenderBridgeNative.releaseTextInput(session.renderer)
        }
        val iterator = session.alphaUploads.iterator()
        while (iterator.hasNext()) {
            val (token, upload) = iterator.next()
            if (session.inference && !session.accepts(upload.pair)) {
                iterator.remove(); retire(session, token); continue
            }
            if (!RenderBridgeNative.alphaReady(session.renderer, token)) continue
            if (upload.portraitPending) {
                upload.portraitPending = false
                preparePortrait(session, upload.pair)
                // The final shape has its own fence. Never publish the lease between the mask
                // readback and shape completion, or expose a texture still being written.
                continue
            }
            iterator.remove()
            if (upload.pair.optBoolean("layer_alpha")) {
                // Capture to finished mask: delayed presentation waits as long (and the audio with it).
                session.captureNs.remove(token)?.let { captured ->
                    val latency = (System.nanoTime() - captured) / 1e6
                    session.maskLatencyMs = if (session.maskLatencyMs == 0.0) latency else session.maskLatencyMs * 0.9 + latency * 0.1
                }
                if (session.host.frames?.presentsLater == true) {
                    session.masks.add(token, upload.pair.getLong("frame_id"), upload.pair, System.nanoTime())
                    if (session.maskLatencyMs > 0.0) session.host.frames?.maskLatency(session.maskLatencyMs,
                        if (alphaMaskBlend && session.masksMayBlend) session.masks.intervalMs else 0.0)
                }
                else { showLayerMask(session, token, upload.pair); retire(session, token) }
                continue
            }
            val pair = upload.pair.put("alpha_texture_id", RenderBridgeNative.alphaTexture(session.renderer, token))
                .put("alpha_width", session.dims[0]*2).put("alpha_height", session.dims[1])
                .put("alpha_texture_format", "GL_R8_numeric").put("alpha_gpu_uploaded", true).put("alpha_fence_ready", true)
                .put("alpha_slot_token", token).put("alpha_frame_id", upload.pair.getLong("frame_id"))
                .put("alpha_pts_us", upload.pair.getLong("pts_us"))
            val obsolete = session.display.offer(identity(pair))
            if (obsolete == token) { retire(session, token); continue }
            obsolete?.let { retire(session, it) }
            session.pairs[token] = pair; session.latestPair = pair.toString()
            // Godot claims the oldest ready pair; a newer one is offered once that is claimed. When a full
            // queue drops the oldest (the one Godot was told about), tell Godot the new oldest: otherwise its
            // claim of the dropped pair fails and no notice ever comes again (frozen picture at high rates).
            val head = session.display.readyToken()
            if (head != null && (head == token || obsolete != null))
                session.pairs[head]?.let { emit("mpv_pair_available", session.id, it.toString()) }
        }
    }
    private fun identity(pair: JSONObject) = FramePairGate.Identity(pair.getInt("session_id"), pair.getInt("logical_session_id"),
        pair.getInt("generation"), pair.getLong("frame_id"), pair.getLong("pts_us"), pair.getInt("format_revision"),
        pair.getLong("effect_revision"), pair.getLong("model_generation"), pair.getLong("slot_token"))
    fun setPortraitDepth(id: Int, enabled: Boolean): Boolean {
        val session = sessions[id]?.takeIf(::active) ?: return false
        if (!session.alpha || session.stereo || session.layerAlpha) return false
        render(Runnable {
            synchronized(session.lock) {
                if (!active(session)) return@synchronized
                if (enabled) {
                    if (session.portraitDepth == null) session.portraitDepth = PortraitDepth(context) {
                        render(Runnable {
                            if (active(session) && session.host.handle > 0 && !session.host.playing)
                                MpvSourceNative.requestTextureFrame(session.host.handle)
                        })
                    }
                    session.portraitDepth!!.configure(true)
                } else { session.portraitDepth?.close(); session.portraitDepth = null }
                if (session.host.handle > 0 && !session.host.playing) MpvSourceNative.requestTextureFrame(session.host.handle)
            }
        })
        return true
    }
    fun setTextProtection(enabled: Boolean) {
        // Release hold: legacy callers and saved preferences must not start the detector.
        depthTextProtection=false
        sessions.values.filter { it.depth }.forEach { session -> render(Runnable { synchronized(session.lock) {
            if(!active(session))return@synchronized
            session.textProtectionFailure=""
            if(!depthTextProtection) {
                session.textProtection?.close();session.textProtection=null
                if(session.renderer>0)RenderBridgeNative.releaseTextInput(session.renderer)
                val held=session.pairs.toMutableMap()
                session.alphaUploads.forEach { (token,alpha) -> held[token]=alpha.pair }
                held.forEach { (token,pair) ->
                    pair.put("depth_text_regions",org.json.JSONArray()).put("depth_text_weights",org.json.JSONArray()).put("text_protection_error","")
                    if(pair.optInt("warp_texture_id")>0)
                        stereoPair(session,token)
                }
            }
            if(session.host.handle>0&&!session.host.layer)MpvSourceNative.requestFrame(session.host.handle)
        } }) }
    }
    /** Steady edges on or off; a held (paused) 2D->3D frame is redrawn with the choice. */
    fun setDepthSteady(enabled: Boolean) {
        depthSteady = enabled
        sessions.forEach { (id, session) -> if (session.depth) setDepthView(id, session.depthShift.toDouble(), session.depthConvergence.toDouble()) }
    }
    /** Flat frame edges on or off; a held (paused) 2D->3D frame is redrawn with the choice. */
    fun setDepthFade(enabled: Boolean) {
        depthFade = enabled
        sessions.forEach { (id, session) -> if (session.depth) setDepthView(id, session.depthShift.toDouble(), session.depthConvergence.toDouble()) }
    }
    /** Which of the picture's eyes moves: 0 both, 1 left, 2 right. [setDepthView] follows and redraws a held frame. */
    fun setDepthEyes(id: Int, mode: Int): Boolean {
        val session = sessions[id] ?: return false
        if (!session.depth || mode !in 0..2) return false
        session.depthEyes = mode
        return true
    }
    /** Foreground scale (-1..1); a held (paused) 2D->3D frame is redrawn with it. */
    fun setDepthForeground(id: Int, scale: Double): Boolean {
        val session = sessions[id] ?: return false
        if (!session.depth || !scale.isFinite() || scale !in -1.0..1.0) return false
        session.depthForeground = scale.toFloat()
        return setDepthView(id, session.depthShift.toDouble(), session.depthConvergence.toDouble())
    }
    /** Screen quarter turns (0..3, clockwise); a held (paused) 2D->3D frame is redrawn with them. */
    fun setDepthTurns(id: Int, turns: Int): Boolean {
        val session = sessions[id] ?: return false
        if (!session.depth || turns !in 0..3) return false
        if (session.depthTurns == turns) return true
        session.depthTurns = turns
        return setDepthView(id, session.depthShift.toDouble(), session.depthConvergence.toDouble())
    }
    /** Source-space margins, independent of the scaled size of the stereo pair. */
    fun setDepthTrim(id: Int, left: Double, top: Double, right: Double, bottom: Double): Boolean {
        val session = sessions[id] ?: return false
        val next = floatArrayOf(left.toFloat(), top.toFloat(), right.toFloat(), bottom.toFloat())
        if (!session.depth || next.any { it !in 0f..1f } || left + right > 0.800001 || top + bottom > 0.800001) return false
        if (next.contentEquals(session.depthTrim)) return true
        session.depthTrim = next
        return setDepthView(id, session.depthShift.toDouble(), session.depthConvergence.toDouble())
    }
    private fun applyDepthTrim(session: Session) {
        val t = session.depthTrim
        check(RenderBridgeNative.depthTrim(session.renderer, t[0], t[1], t[2], t[3]))
    }
    /** Flat QIYU playback: [count] (0..4) 2x reductions per copied frame for the shader's minified taps. */
    fun setColorLevels(id: Int, count: Int): Boolean {
        val session = sessions[id] ?: return false
        if (count !in 0..4) return false
        session.colorLevels = count
        return true
    }
    fun setDepthView(id: Int, shift: Double, convergence: Double): Boolean {
        val session = sessions[id] ?: return false
        if (!session.depth || shift !in 0.0..0.2 || convergence !in 0.0..1.0) return false
        session.depthShift = shift.toFloat(); session.depthConvergence = convergence.toFloat()
        // Rewarp the held display texture as well: paused videos have no new frame to upload.
        // Read current values on the render thread so rapid pointer updates coalesce naturally.
        if (session.depthViewQueued.compareAndSet(false, true)) render(Runnable { synchronized(session.lock) {
            session.depthViewQueued.set(false)
            if (active(session) && session.renderer > 0 && session.owner == EGL14.eglGetCurrentContext()) {
                val token = session.drawnToken
                val pair = session.pairs[token]
                if (pair != null && session.display.owns(token)) runCatching {
                    // Both views read the limited near texture: re-limit it before any rewarp.
                    RenderBridgeNative.steadyEdges(session.renderer, depthSteady && depthStretch)
                    RenderBridgeNative.edgeFade(session.renderer, depthFade, session.depthConvergence)
                    RenderBridgeNative.eyes(session.renderer, session.depthEyes)
                    RenderBridgeNative.foreground(session.renderer, session.depthForeground, session.depthConvergence)
                    RenderBridgeNative.turns(session.renderer, session.depthTurns)
                    applyDepthTrim(session)
                    RenderBridgeNative.limitNear(session.renderer, token, session.depthShift)
                    if (pair.optInt("warp_texture_id") > 0)
                        stereoPair(session, token)
                }.onFailure { android.util.Log.w("QuestPlayer", "Depth view refresh failed", it) }
            }
        } })
        return true
    }
    fun claim(id: Int, token: Long): String {
        val session = sessions[id] ?: return ""
        val next: String?
        val claimed: String
        synchronized(session.lock) {
            if (!active(session) || session.display.claim(token) == null) return ""
            claimed = session.pairs[token]?.toString() ?: ""
            next = session.display.readyToken()?.let { session.pairs[it]?.toString() }
        }
        // The next ready pair (a burst) is drawn on Godot's following frame.
        next?.let { emit("mpv_pair_available", session.id, it) }
        return claimed
    }
    /** Capture on a real owner draw callback, while the original display claim is pinned.
     * Its returned copy outlives the old processing session, without a decoder lease. */
    fun freeze(id: Int, token: Long, request: Int): Boolean {
        val session = sessions[id] ?: return false
        if (session.host.layer) return false // the layer surface keeps showing its frame until the next one
        if (request <= 0 || !freezePending.compareAndSet(false, true)) {
            android.util.Log.w("QuestPlayer", "Frame freeze refused in session $id: another capture is pending")
            return false
        }
        synchronized(session.lock) {
            if (!active(session) || !session.display.pin(token)) {
                android.util.Log.w("QuestPlayer", "Frame freeze refused in session $id: active=${active(session)} " +
                    "drawn=${session.display.drawn(token)} owned=${session.display.owns(token)}")
                freezePending.set(false); return false
            }
        }
        try {
            render(Runnable { synchronized(session.lock) {
                val report = JSONObject().put("request_id", request).put("slot_token", token)
                try {
                    check(active(session)) { "Freeze source no longer active" }
                    val pair = JSONObject(session.pairs.getValue(token).toString())
                    val warp = pair.optInt("warp_texture_id") > 0 && !pair.getBoolean("stereo_sbs")
                    val copy = RenderBridgeNative.freezePair(session.renderer, token, warp)
                    frozenFrames[copy[0]] = AtomicInteger(1)
                    pair.put("frozen_frame_id", copy[0]).put("freeze_copy_us", copy[5])
                        .put("color_target", "texture").put("color_texture_id", copy[1])
                        .put("alpha_texture_id", copy[2]).put("color_egl_image", "0")
                        .put("warp_texture_id", if (warp) copy[1] else 0)
                    if (copy.size > 6 && copy[6] > 0) pair.put("portrait_texture_id", copy[6])
                    else pair.remove("portrait_texture_id")
                    report.put("pair", pair).put("state", "ready")
                } catch (failure: Throwable) {
                    report.put("state", "failed").put("error", failure.message)
                } finally {
                    session.display.unpin(token); freezePending.set(false)
                    release(session, token)
                }
                emit("mpv_frozen_pair", session.id, report.toString())
            } })
            return true
        } catch (_: Throwable) {
            synchronized(session.lock) { session.display.unpin(token) }
            freezePending.set(false)
            return false
        }
    }
    fun releaseFrozen(id: Long) {
        if (id <= 0) return
        render(Runnable {
            val refs = frozenFrames[id] ?: return@Runnable
            if (refs.decrementAndGet() == 0 && frozenFrames.remove(id, refs)) RenderBridgeNative.releaseFrozen(id)
        })
    }
    fun retainFrozen(id: Long): Boolean {
        val refs = frozenFrames[id] ?: return false
        while (true) {
            val count = refs.get()
            if (count <= 0) return false
            if (refs.compareAndSet(count, count + 1)) return true
        }
    }
    fun acknowledge(id: Int, token: Long): Boolean {
        val session = sessions[id] ?: return false
        synchronized(session.lock) {
            val pair = session.pairs[token] ?: return false
            // A layer identity (the picture is on the compositor's surface) carries no effect of its own: the
            // Alpha plan B mask goes to the mask layer, so it is presented without an inference result.
            val identity = pair.optString("color_target") == "layer"
            if (!active(session) || (session.inference && !identity && !session.presented(pair)) || !session.display.acknowledge(token)) return false
            // The system decoder logged whether PICO's video enhancement applies (read only on PICO).
            if (!session.firstPair) SystemVideoPostProcessing.capture()
            session.drawnToken = token; pair.put("pair_presented", true); session.firstPair = true
            session.host.markStartup("first_pair_bound_ms")
            return true
        }
    }
    fun detach(id: Int, token: Long): Boolean {
        val session = sessions[id] ?: return false
        synchronized(session.lock) { if (!session.display.detach(token)) return false }
        render(Runnable { synchronized(session.lock) {
            if (retirable(session) && !session.display.owns(token)) retire(session, token)
        } })
        return true
    }
    private fun release(session: Session, token: Long) {
        render(Runnable { synchronized(session.lock) {
            if (retirable(session) && !session.display.owns(token)) retire(session, token)
        } })
    }
    private fun retirable(session: Session) =
        session.host.layer || (session.renderer > 0 && session.owner == EGL14.eglGetCurrentContext())
    private fun retire(session: Session, token: Long) {
        check(!session.display.owns(token)) { "Cannot retire a Godot display claim" }
        MaskMotionFields.remove(token)
        session.cadence.finished(token) // a capture the model dropped frees its room at once
        val lease = session.leases.remove(token) ?: return
        session.pairs.remove(token)
        session.buffers.release(lease.left, lease.right)
        if (session.renderer > 0 && lease.pair.optString("color_target") != "layer") {
            RenderBridgeNative.retire(session.renderer, token); session.retiring.add(token)
        }
        // After the bridge fence: the MPV slot may be reused once every draw of this pair completes.
        if (lease.producer > 0) check(MpvSourceNative.release(session.host.handle, lease.producer)) { "Borrowed producer release failed" }
    }
    fun requestPixelMask(request: Int, id: Int, token: Long): Boolean {
        if (!BuildConfig.DEBUG || request <= 0) return false
        val session = sessions[id] ?: return false
        val pair = synchronized(session.lock) {
            if (!active(session) || !session.pairs.containsKey(token) || !session.display.pin(token)) return false
            JSONObject(session.pairs.getValue(token).toString())
        }
        try {
            render(Runnable { synchronized(session.lock) {
                val report = JSONObject().put("request_id", request).put("pair", pair)
                try {
                    check(session.renderer > 0 && session.owner == EGL14.eglGetCurrentContext())
                    val pixels = pair.getInt("alpha_width") * pair.getInt("alpha_height")
                    val buffer = ByteBuffer.allocateDirect(pixels)
                    check(RenderBridgeNative.readAlpha(session.renderer, token, buffer))
                    val bytes = ByteArray(pixels); buffer.position(0); buffer.get(bytes)
                    val app = context() ?: error("Activity unavailable")
                    val directory = java.io.File(app.filesDir, "diagnostics").apply { mkdirs() }
                    val name = "mpv_pixel_mask_$request.r8"
                    val temporary = java.io.File.createTempFile("mask-", ".tmp", directory)
                    try { temporary.writeBytes(bytes); check(temporary.renameTo(java.io.File(directory, name))) }
                    finally { temporary.delete() }
                    report.put("state", "ready").put("mask_file", name).put("mask_bytes", pixels)
                        .put("mask_origin", "same_pinned_pair_native_R8_readback")
                } catch (failure: Throwable) {
                    report.put("state", "failed").put("error", failure.message)
                    unpinPixelPair(id, token)
                }
                emit("mpv_pixel_mask", request, report.toString())
            } })
            return true
        } catch (_: Throwable) {
            synchronized(session.lock) { session.display.unpin(token) }
            return false
        }
    }
    fun unpinPixelPair(id: Int, token: Long): Boolean {
        if (!BuildConfig.DEBUG) return false
        return unpinPair(id, token)
    }
    /** Thumbnail or periodic sample of a layer session. Returns 0 when the session shows no layer. */
    fun requestLayerThumbnail(id: Int, width: Int, height: Int, rotation: Int, crop: FloatArray, outWidth: Int, outHeight: Int,
                              background: Boolean): Int {
        val session = sessions[id] ?: return 0
        if (!active(session) || !session.host.layer) return 0
        return LayerThumbnail.request(session.host.layerSurface, width, height, rotation, crop, outWidth, outHeight, background = background)
    }
    fun requestLayerEdges(id: Int, lines: IntArray, stride: Int): Int {
        val session = sessions[id] ?: return 0
        if (!active(session) || !session.host.layer) return 0
        return LayerThumbnail.edges(session.host.layerSurface, lines, stride)
    }
    /** Automatic stereo focus of a layer session (see StereoFocusProbe); false when nothing was started. */
    fun requestStereoFocus(id: Int, width: Int, height: Int, params: FloatArray): Boolean {
        val session = sessions[id] ?: return false
        if (!active(session) || !session.host.layer) return false
        return runCatching { StereoFocusProbe.request(session.host.layerSurface, width, height, params) }.getOrDefault(false)
    }
    fun requestLayerSnapshot(id: Int, outWidth: Int, outHeight: Int): Int {
        val session = sessions[id] ?: return 0
        if (!active(session) || !session.host.layer) return 0
        return runCatching { LayerThumbnail.snapshot(session.host.layerSurface, outWidth, outHeight) }.getOrDefault(0)
    }
    fun requestEyeLight(id: Int, token: Long): Int {
        val session = sessions[id] ?: return 0
        synchronized(session.lock) {
            if (!active(session) || session.host.layer || session.renderer <= 0 || !session.display.drawn(token)) return 0
            val light = session.eyeLight ?: EyeFilmLight().also { session.eyeLight = it }
            return light.request()
        }
    }
    fun takeEyeLight(id: Int, request: Int): ByteArray {
        val session = sessions[id] ?: return EyeFilmLight.FAILED
        synchronized(session.lock) {
            return if (active(session)) session.eyeLight?.take(request) ?: EyeFilmLight.FAILED else EyeFilmLight.FAILED
        }
    }
    fun pinPair(id: Int, token: Long): Boolean {
        val session = sessions[id] ?: return false
        synchronized(session.lock) { return active(session) && session.display.pin(token) }
    }
    fun unpinPair(id: Int, token: Long): Boolean {
        val session = sessions[id] ?: return false
        synchronized(session.lock) { if (!session.display.unpin(token)) return false }
        release(session, token)
        return true
    }
    private fun pollRetirements(session: Session) {
        val iterator = session.retiring.iterator()
        while (iterator.hasNext()) if (RenderBridgeNative.retired(session.renderer, iterator.next())) iterator.remove()
    }
    private fun cleanup(session: Session) {
        session.pendingSource?.let { source ->
            if (session.host.owner == EGL14.eglGetCurrentContext()) {
                check(MpvSourceNative.release(session.host.handle, source.getLong("producer_token")))
            } else {
                // The lost owner context cannot insert a consumer release fence.
                session.host.narration?.close(); session.host.narration = null
                session.host.listening?.close(); session.host.listening = null
                session.host.closing = true
                session.host.insv?.let { InsvNative.cancel(it.handle) }
                if (session.host.closeRequestedMs < 0) session.host.closeRequestedMs = android.os.SystemClock.elapsedRealtime()
                MpvSourceNative.close(session.host.handle, true)
            }
            session.pendingSource = null
        }
        if (session.renderer > 0) {
            if (session.owner != EGL14.eglGetCurrentContext()) {
                RenderBridgeNative.abandon(session.renderer); session.renderer = 0; session.retiring.clear()
            } else {
                session.copying?.let { RenderBridgeNative.retire(session.renderer, it.second); session.retiring.add(it.second) }
                if (session.copyingProducer > 0) MpvSourceNative.release(session.host.handle, session.copyingProducer)
                session.copyingProducer = 0L
                session.copying = null; session.copyingPair = null; session.alphaUploads.clear()
                session.leases.keys.toList().filter { !session.display.owns(it) }.forEach { retire(session, it) }
                pollRetirements(session)
            }
        }
        if (session.host.layer) session.leases.keys.toList().filter { !session.display.owns(it) }.forEach { retire(session, it) }
        if (session.display.heldClaims() > 0 || session.retiring.isNotEmpty()) return
        if (session.renderer > 0) RenderBridgeNative.close(session.renderer)
        session.renderer = 0; session.buffers.clear(); session.scoutBuffers.clear(); session.leases.clear(); session.pairs.clear()
        sessions.remove(session.id)
        event("mpv_released", session, JSONObject().put("renderer_closed", true).put("held_slots", 0))
    }
    /** reason (diagnostics only): "replaced", "closed", "failed" or "shutdown". */
    private fun dispose(session: Session, closeHost: Boolean, reason: String = "closed") {
        if (!session.disposed.compareAndSet(false, true)) return
        session.host.exportStop?.cancel()
        if (closeHost) {
            session.host.searchClient?.cancel()
            if (session.host.sourcePreparing && session.host.uri.startsWith("cloud://")) session.host.sourceCancellation.mark("cancel_requested")
            session.host.sourceCancellation.cancel()
        }
        session.model?.close(); session.depthModel?.close(); session.textProtection?.close(); session.portraitDepth?.close(); session.normal.close()
        synchronized(session.lock) { session.display.close() }
        if (closeHost) {
            // Before the close request: the core's recent modules still show what the open was waiting on.
            reportAbandoned(session, reason)
            if (session.host.closeRequestedMs < 0) session.host.closeRequestedMs = android.os.SystemClock.elapsedRealtime()
            session.host.narration?.close(); session.host.narration = null
            session.host.listening?.close(); session.host.listening = null
            session.host.closing = true
            session.host.insv?.let { InsvNative.cancel(it.handle) } // a draw may be waiting for the second lens
            synchronized(session.host) { MpvSourceNative.closeDiscProbe(session.host.discProbe) }
            if (session.host.handle > 0) MpvSourceNative.requestClose(session.host.handle)
            if (session.host.handle > 0) MpvSourceNative.setPlaying(session.host.handle, false)
            refreshPlayback()
        }
        event("mpv_detach", session, JSONObject().put("reason", "generation_invalidated"))
    }
    private fun fail(session: Session, code: String, failure: Throwable) {
        if (session.disposed.get()) return
        if (session.host.uri.startsWith("externalvideo://")) {
            // Provider exceptions can embed the temporary locator, including credentials. No external stack/message.
            android.util.Log.w("QuestPlayer", "$code in session ${session.id} (${failure.javaClass.simpleName})")
        } else android.util.Log.w("QuestPlayer", "$code in session ${session.id}", failure)
        val stage = when (session.host.loadingPhase) {
            "connecting" -> "resolving"
            "reading_disc" -> "parsing"
            "reading" -> "reading"
            else -> "output"
        }
        val upstream = session.host.networkLease?.let(networkFailure)
        val report = PlaybackFailure.report(code, failure, stage, upstream)
        // Diagnostics only: which earlier sources still hold the native slots, and the teardown step each waits on.
        if (failure.message?.contains("capacity exhausted") == true) report.put("held_sources", heldSources(session.host))
        event("mpv_error", session, report)
        gate.invalidate(session.id); dispose(session, true, "failed")
    }
    /** mpv_source.cpp admits two native sources; a closing one keeps its slot until MPV terminates. */
    private fun closingSourcesFillSlots(except: Host): Boolean {
        val others = hosts.filter { it !== except && it.handle > 0 }
        return others.size >= NATIVE_SOURCE_SLOTS && others.any { it.closing }
    }
    private fun heldSources(except: Host) = JSONArray().also { held ->
        for (host in hosts.toList()) if (host !== except && host.handle > 0) {
            val wait = runCatching { JSONObject(MpvSourceNative.closeWait(host.handle)) }.getOrElse { JSONObject().put("error", it.message) }
            held.put(wait.put("host_closing", host.closing).put("open_ms", host.elapsedMs())
                .put("session_attached", sessions.values.any { it.host === host }))
        }
    }
    fun close(id: Int) { sessions[id]?.let { gate.invalidate(id); dispose(it, true) } }
    /** File-management worker only. close() invalidates playback before GL retires its reader. */
    fun awaitFileRelease(uri: String) {
        globalVoiceManager?.close();globalVoiceManager=null
        val deadline = System.nanoTime() + 5_000_000_000L
        val prefix = uri.trimEnd('/') + "/"
        while (true) {
            val readers = hosts.filter { it.uri == uri || it.uri.startsWith(prefix) }
            if (readers.isEmpty()) return
            check(readers.all { it.closing }) { "Stop playback before file management" }
            check(System.nanoTime() < deadline) { "Playback is still closing. Try again" }
            Thread.sleep(25)
        }
    }
    fun pause() {
        comicReader?.suspend()
        globalVoiceManager?.allow(false)
        foreground = false; hosts.forEach { it.narration?.allow(false); it.voiceClone?.allow(false); if (it.handle > 0) MpvSourceNative.setPlaying(it.handle, false) }
        hosts.forEach { if (it.reversing && it.handle > 0) MpvSourceNative.reverse(it.handle, 2, 0, false) }
        refreshPlayback()
    }
    fun resume() {
        foreground = true
        hosts.forEach { if (it.reversing && it.reversePlaying && it.handle > 0) MpvSourceNative.reverse(it.handle, 2, 0, true) }
        refreshPlayback()
    }
    fun contextCreated() {
        frozenFrames.keys.toList().forEach { RenderBridgeNative.releaseFrozen(it); frozenFrames.remove(it) }
        // A real recreated context invalidates the complete pipeline. Initial
        // creation has no sessions; UI can reopen the same authorized URI.
        sessions.values.forEach { fail(it, "MPV_GL_CONTEXT_RECREATED", IllegalStateException("Owner context recreated")) }
    }
    // GL thread: layer pair tokens (no bridge slot behind them), in a range of their own: an Alpha layer
    // session also holds render bridge tokens in the same lease map.
    private var layerTokens = 1L shl 40
    private val layerSurfaceLease = VideoSurfaceLease<Host>()
    /** Debug builds: an integer system property, [fallback] when unset or not a number. */
    private fun debugInt(name: String, fallback: Int): Int = if (BuildConfig.DEBUG) debugProperty(name).toIntOrNull() ?: fallback else fallback
    private fun debugProperty(name: String): String = try {
        Class.forName("android.os.SystemProperties").getMethod("get", String::class.java).invoke(null, name) as String
    } catch (_: Throwable) { "" }
    /** Alpha on the layer: the GPU copy (LayerCopy) keeps the decoder surface path, RVM reads its held frames
     * and the mask becomes a compositor mask layer. Godot asks for it only where the runtime blends layers
     * (XR_FB_composition_layer_alpha_blend) and [LayerAlphaPolicy] allows it. Debug builds can compare the
     * eye-buffer Alpha with adb shell setprop debug.vrpp.layer.alpha 0. */
    private fun layerAlpha() = LayerAlphaPolicy.allowed()
    companion object {
        /** network_interleave_diagnostic of a session about to be reopened by reorderStarved; the player looks for it. */
        const val STARVED_VIEW = "reinterleave_starved"
        private const val VIEW_PROVED_MS = 60_000L
        /** Global video 2D->3D view (Settings > Video): true (the default, edge stretching) skips the
         * native hole-filling warp. */
        @Volatile private var depthTextProtection = false
        @Volatile var depthStretch = true
        /** 2D->3D steady edges (edge stretching only: with Fill gaps the snapped steps shred): the near map is
         * refitted to the picture's contours. */
        @Volatile var depthSteady = true
        @Volatile var depthFade = true
        /** The "3D shift" setting (depth_eyes.gd): 0 both eyes move, 1 the left, 2 the right. Web pages and scene pictures read
         * it here; films and photos, which may be shown flipped, are told of each picture's own eyes. */
        @Volatile var depthEyes = 0
        /** 2D->3D "4K full resolution": the native pair is drawn up to 3840 wide an eye instead of 2560 (a 4K
         * source loses no detail, at about 5-6 fewer video fps of 60 on Quest 3, WARP_4K_PICTURE_LAYER_20261119).
         * Follows from the next frame. */
        @Volatile var depthFullSize = false
        /** 2D->3D: a frame shown with another frame's map gets it moved to its own picture (depth_motion.gd). */
        @Volatile var depthMotion = 3 // 0 off, 1 moved with the picture, 2 fitted to its outlines, 3 both
        const val DEFAULT_EYE = 2560
        const val FULL_SIZE_EYE = 3840
        /** Alpha plan B: masks shown so far in this Alpha layer session and the mask swapchain size, "count w h". */
        @Volatile var layerMask = "0 0 0"
        const val MASK_SLOT = 2 // the picture swapchain slot Godot shows as the mask layer
        const val HOLD_LIMIT_MS = 250L // a held layer frame goes on without its mask after this        /** Nominal swapchain size: the decoder sets the buffer size; layer rects are in these units. */
        const val LAYER_SURFACE_SIZE = 4096
        const val RVM_VIDEO_FPS = 30
        val ALPHA_FPS_RANGE = 10..60
        private const val SCOUT_BUFFERS = 4
        /** How long a failure waits for the MP4 box walk before it is reported without one. */
        private const val BOX_CHECK_WAIT_NS = 4_000_000_000L
        private const val FILM_NAMED_ISO = "film_named_iso" // never reaches the player: such a file plays as a film
        /** Films whose bytes come over the network; see [MediaRadio]. */
        private val NETWORK_SCHEMES = setOf("http", "https", "smb", "cloud", "medialib", "dlna", "webvideo")
        private const val NATIVE_SOURCE_SLOTS = 2 // registry limit in native/mpv/mpv_source.cpp
        private const val AWAIT_QUEUED = -1L
        private const val QUEUED_SUBTITLE_WAIT_MS = 10_000L
        private val NO_PLANES = MpvInputBuffers.EMPTY
    }
    fun shutdown() {
        stopped = true
        comicReader?.close();comicReader=null
        setInterleaveReopen(false)
        globalVoiceManager?.close();globalVoiceManager=null
        gate.shutdown(); sessions.values.forEach { dispose(it, true, "shutdown") }
        Thread({narrationRuntime.close()},"NarrationRuntimeDispose").start()
        subtitleWorker.shutdownNow()
        searchWorker.shutdownNow()
        companionWorker.shutdownNow()
        // Android may never deliver another draw during termination. Forget old
        // owner references and let each shared native context release its objects.
        hosts.forEach { host -> if (host.handle > 0) MpvSourceNative.close(host.handle, true) }
        Thread({
            for (host in hosts.toList()) {
                while (host.handle > 0) {
                    if (MpvSourceNative.close(host.handle, true)) { host.handle = 0; break }
                    Thread.sleep(20)
                }
                while (host.sourcePreparing) Thread.sleep(20)
                host.closeDescriptors()
            }
        }, "QuestMpvDispose").start()
        // Sessions/models/resources close above; the shared RVM worker survives
        // Activity recreation so libomp never loses its final root thread.
    }
}
