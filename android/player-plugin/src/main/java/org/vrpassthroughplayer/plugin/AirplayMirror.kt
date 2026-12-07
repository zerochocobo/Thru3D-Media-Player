package org.vrpassthroughplayer.plugin

import android.graphics.SurfaceTexture
import android.media.*
import android.opengl.GLES11Ext
import android.opengl.GLES30
import android.os.Handler
import android.os.HandlerThread
import android.util.Log
import android.view.Surface
import org.json.JSONObject
import java.nio.ByteBuffer
import java.util.concurrent.atomic.AtomicBoolean

/**
 * One independent mirror decoder. Godot owns the OES texture; SurfaceTexture stays on its GL thread.
 *
 * AirPlay senders key-frame only when the format changes, so a decoder that is stopped can come back
 * only from the retained GOP. While a session is kept ([idle]) the decoder therefore keeps running with
 * its output moved to a private sink, and a window that returns takes the output back with
 * setOutputSurface: no key frame is needed. Every failure falls back to stopping and parking as before.
 */
internal class AirplayMirror(private val render: (Runnable) -> Unit, private val captions: AirplayCaptions) {
    private val thread = HandlerThread("Thru3D-Airplay-Mirror").apply { start() }
    private val worker = Handler(thread.looper)
    // AirPlay senders key-frame only on format changes, so a parked window can come back
    // only from the retained GOP; 2 MB ran out within seconds of a 1920x1920 stream.
    private val packets = AirplayPackets(16 * 1024 * 1024)
    private val lock = Any()
    private val pending = AtomicBoolean(false)
    private val scheduled = AtomicBoolean(false)
    private val attaching = AtomicBoolean(false)
    private val videoResetPending = AtomicBoolean(false)
    private val audioResetPending = AtomicBoolean(false)
    private val displayGeneration = java.util.concurrent.atomic.AtomicLong()
    private val receivedVideo = java.util.concurrent.atomic.AtomicLong()
    private val receivedAudio = java.util.concurrent.atomic.AtomicLong()
    private var nextDiagnosticMs = 0L
    @Volatile var epoch = 0L; private set
    @Volatile var width = 1280; private set
    @Volatile var height = 720; private set
    @Volatile var error = ""; private set
    @Volatile var audioError = ""; private set
    @Volatile var muted = false
        set(value) {
            field = value
            worker.post { runCatching { if (value) { audioOutput = -1; audioBuffer = null; waitingAudio = null; track?.pause(); track?.flush(); audio?.flush() } else { audioError = ""; track?.play() } }.onFailure { failAudio(it) } }
        }
    private var texture: SurfaceTexture? = null
    private var surface: Surface? = null
    private var direct = false
    private var layerSlot = 0
    private var surfaceWidth = 0
    private var surfaceHeight = 0
    private var video: MediaCodec? = null
    @Volatile private var videoConfig = ByteArray(0)
    private var audio: MediaCodec? = null
    private var track: AudioTrack? = null
    private var audioCodec = 8
    private var samples = 480
    private var sampleRate = 44100
    private var audioChannels = 2
    private var pcmPacket: AirplayPackets.Packet? = null
    private var pcmBuffer: ByteBuffer? = null
    @Volatile private var sourceName = "AirPlay"
    private var baseNs = 0L
    private var wallNs = 0L
    private var frames = 0L
    private var submittedFrames = 0L
    private var videoInputs = 0L
    private var revision = 0L
    private var decodedWidth = 0
    private var decodedHeight = 0
    private var outputWidth = 0
    private var outputHeight = 0
    private val released = java.util.ArrayDeque<Long>()
    private var matrix = FloatArray(16).also { android.opengl.Matrix.setIdentityM(it, 0) }
    private var waitingVideo: AirplayPackets.Packet? = null
    private var waitingAudio: AirplayPackets.Packet? = null
    private var audioBytes = 0L
    private var audioOutput = -1
    private var audioBuffer: ByteBuffer? = null
    private var audioDueNs = 0L
    private var decodedAudioRate = 0
    private var decodedAudioChannels = 0
    private val info = MediaCodec.BufferInfo()
    @Volatile private var attached = false
    @Volatile private var suspended = false
    @Volatile private var playerPipe: AirplayPlayerPipe? = null
    private var playerMux: AirplayMatroska? = null
    /** The decoder is running with nothing to show: the display is parked, or the player has the stream. */
    @Volatile private var idle = false
    private var idleSinceNs = 0L
    private var sink: ImageReader? = null
    private var onSink = false
    private var videoWidth = 0
    private var videoHeight = 0
    /** Replayed GOP, then live packets, waiting to be muxed for the player while the decoder runs on. */
    private val playerBacklog = java.util.ArrayDeque<AirplayPackets.Packet>()
    private var playerBacklogBytes = 0
    private var playerFromNs = 0L
    private var playerOriginNs = 0L
    // adb shell setprop debug.vrpp.airplay.live_switch 0 returns to stopping the decoder on every park.
    private val liveSwitch = runCatching { Class.forName("android.os.SystemProperties").getMethod("get", String::class.java)
        .invoke(null, "debug.vrpp.airplay.live_switch") != "0" }.getOrDefault(true)
    /** Numbers only: no sender identity or media. */
    fun summary(): String = "video_packets=${receivedVideo.get()} audio_packets=${receivedAudio.get()} ready=${packets.videoReady()} " +
        synchronized(lock) { "decoded=$videoInputs shown=$frames picture=${width}x$height" } +
        " attached=$attached in_player=${playerActive()} suspended=$suspended idle=$idle" +
        (if (error.isEmpty()) "" else " video_error") + (if (audioError.isEmpty()) "" else " audio_error")
    fun playerActive(): Boolean = playerPipe?.closed == false
    fun claimPlayer(): android.os.ParcelFileDescriptor? = playerPipe?.claim()
    fun openPlayer(id: Long): Boolean {
        // MPV decodes for itself and has to start at a key frame, so it needs the retained GOP either way.
        if (id != epoch || id <= 0 || attached || attaching.get() || playerPipe != null || !packets.resumable()) return false
        val pipe = runCatching { AirplayPlayerPipe() }.getOrElse {
            Log.w("Thru3D-Airplay", "Player pipe unavailable: ${it.javaClass.simpleName}"); return false
        }
        playerPipe = pipe
        worker.post {
            if (epoch != id || playerPipe !== pipe) { pipe.close(); return@post }
            playerBacklog.clear(); playerBacklogBytes = 0; playerFromNs = 0; playerOriginNs = 0
            playerMux = null // A rotation may invalidate the retained GOP before this worker runs.
            if (idle) {
                // The live decoder is past this GOP; only the player gets it again.
                val gop = packets.replaySnapshot()
                if (gop.isEmpty()) { Log.w("Thru3D-Airplay", "Player refused: retained GOP gone"); pipe.close(); return@post }
                gop.forEach { playerBacklog.addLast(it); playerBacklogBytes += it.data.size }
                playerFromNs = gop.last().ns; playerOriginNs = playerFromNs
                packets.live(); suspended = false; audioError = ""
            } else resumePackets()
            error = ""; worker.removeCallbacks(pump); worker.post(pump)
        }
        return true
    }
    private val pump = object : Runnable {
        override fun run() {
            if (!attached && !playerActive() && !idle) return
            val runningEpoch = epoch
            if (idle && !playerActive() && System.nanoTime() - idleSinceNs > IDLE_LIMIT_NS) {
                // A headset left asleep under a running mirror must not decode for hours.
                Log.i("Thru3D-Airplay", "Idle decoder stopped after its limit"); parkIdle(); return
            }
            runCatching {
                for (attempt in 0 until 8) {
                    val p = waitingVideo ?: packets.take(true) ?: break
                    if (baseNs == 0L) { baseNs = p.ns; wallNs = System.nanoTime() + 100_000_000 }
                    if (!feedVideo(p)) { waitingVideo = p; break }
                    waitingVideo = null
                }
                drainVideo()
                feedPlayerBacklog()
            }.onFailure {
                Log.w("Thru3D-Airplay", "Video decoder failed: ${it.javaClass.simpleName} idle=$idle")
                CastTrail.shared.add("airplay video decoder failed ${it.javaClass.simpleName} idle=$idle")
                if (idle) {
                    // Nobody is looking at this decoder. Lose it quietly; the player's own pipe goes on.
                    if (playerActive()) { idle = false; stopVideo(); waitingVideo = null } else parkIdle()
                } else { if (epoch == runningEpoch) error = "$sourceName decoder unavailable"; playerPipe?.close(); stopCodecs() }
            }
            if (error.isEmpty()) runCatching {
                for (attempt in 0 until 8) {
                    val p = waitingAudio ?: packets.take(false) ?: break
                    if (!feedAudio(p)) { waitingAudio = p; break }
                    waitingAudio = null
                }
                drainAudio()
                playerMux?.let { playerPipe?.offer(it.silence(baseNs + (System.nanoTime() - wallNs).coerceAtLeast(0))) }
            }.onFailure { failAudio(it) }
            if ((attached || playerActive() || idle) && error.isEmpty()) worker.postDelayed(this, 5)
        }
    }
    fun begin(id: Long, paused: Boolean = false, source: String = "AirPlay") { sourceName = source; epoch = id; packets.clear(); error = ""; audioError = ""; audioBytes = 0; receivedVideo.set(0); receivedAudio.set(0); nextDiagnosticMs = 0; suspended = paused; if (paused) packets.park() }
    fun size(w: Int, h: Int) {
        if (w !in 16..1920 || h !in 16..1920) return
        synchronized(lock) { width = w; height = h }
    }
    fun audioFormat(codec: Int, spf: Int, rate: Int = 44100, channels: Int = 2) {
        if (codec !in listOf(0, 4, 8) || spf !in listOf(480, 512, 960, 1024) || rate !in listOf(44100, 48000) || channels !in 1..2 || (codec == 8 && (rate != 44100 || channels != 2))) return
        worker.post { if (codec != audioCodec || spf != samples || rate != sampleRate || channels != audioChannels) stopAudio(); audioCodec = codec; samples = spf; sampleRate = rate; audioChannels = channels; audioError = ""; Log.i("Thru3D-Airplay", "Audio format codec=$codec samples=$spf rate=$rate channels=$channels") }
    }
    fun packet(video: Boolean, bytes: ByteArray, ns: Long, codec: Int) {
        if (epoch <= 0) return
        (if (video) receivedVideo else receivedAudio).incrementAndGet()
        if (ns <= 0 || bytes.size > 2*1024*1024) return
        packets.offer(AirplayPackets.Packet(video, bytes, ns, codec))
    }
    fun discontinuity(video: Boolean) {
        packets.discontinuity(video)
        val pending = if (video) videoResetPending else audioResetPending
        if (pending.compareAndSet(false, true)) worker.post {
            try { if (video) { waitingVideo = null; stopVideo() } else stopAudio() }
            finally { pending.set(false) }
        }
    }
    fun attach(id: Long, textureId: Int): Boolean {
        if (id <= 0 || id != epoch || textureId <= 0 || attached || !attaching.compareAndSet(false, true)) return false
        val generation = displayGeneration.incrementAndGet()
        worker.post { render(Runnable {
            if (epoch != id || generation != displayGeneration.get()) { attaching.set(false); return@Runnable }
            runCatching {
                synchronized(lock) {
                    texture = preserveOes { SurfaceTexture(textureId) }.apply {
                        setDefaultBufferSize(width, height)
                        setOnFrameAvailableListener({ if (epoch == id) pending.set(true) }, worker)
                    }
                    surface = Surface(texture); direct = false; layerSlot = 0; attached = true
                }
                worker.post { bindDisplay("texture"); worker.post(pump) }
            }.onFailure { error = "AirPlay decoder unavailable" }
            attaching.set(false)
        }) }
        return true
    }
    fun attachLayer(id: Long, producer: Surface, slot: Int, w: Int, h: Int): Boolean {
        if (id <= 0 || id != epoch || slot !in 6..7 || w !in 16..1920 || h !in 16..1920 ||
            (attached && !direct) || !attaching.compareAndSet(false, true)) return false
        val generation = displayGeneration.incrementAndGet()
        worker.post {
            if (id == epoch && generation == displayGeneration.get()) {
                val replacing = attached && direct
                worker.removeCallbacks(pump)
                // Same picture size on a new producer: move the running decoder across.
                val moved = replacing && w == videoWidth && h == videoHeight && retarget(producer, "layer_replacement")
                if (replacing && !moved) { stopVideo(); waitingVideo = null; packets.restartVideo() }
                synchronized(lock) {
                    surface = producer; direct = true; surfaceWidth = w; surfaceHeight = h
                    frames = 0; submittedFrames = 0; videoInputs = 0
                    // A decoder that keeps running will not announce its format again.
                    if (video == null) { decodedWidth = 0; decodedHeight = 0; outputWidth = 0; outputHeight = 0 }
                    else { decodedWidth = outputWidth; decodedHeight = outputHeight }
                    layerSlot = slot // Publish only after the previous codec has stopped writing.
                    attached = true; error = ""
                }
                if (!replacing) bindDisplay("layer")
                Log.i("Thru3D-Airplay", "Video producer bound slot=$slot ${w}x$h replacement=$replacing")
                worker.post(pump)
            }
            attaching.set(false)
        }
        return true
    }
    fun frame(): JSONObject {
        val id = epoch
        val now = android.os.SystemClock.elapsedRealtime()
        if (id > 0 && now >= nextDiagnosticMs) {
            nextDiagnosticMs = now + 5000
            // Numeric pipeline state only; no sender identity, PIN, keys or media payload.
            Log.i("Thru3D-Airplay", "Mirror pipeline epoch=$id target=${width}x$height video_packets=${receivedVideo.get()} audio_packets=${receivedAudio.get()} config_bytes=${packets.config.size} ready=${packets.videoReady()} resumable=${packets.resumable()} replay_bytes=${packets.replayBytes()} attached=$attached output=${decodedWidth}x$decodedHeight frames=$frames video_inputs=$videoInputs submitted_frames=$submittedFrames slot=$layerSlot direct=$direct video_error=${error.isNotEmpty()} audio_bytes=$audioBytes suspended=$suspended idle=$idle on_sink=$onSink")
        }
        if (attached && !direct && scheduled.compareAndSet(false, true)) render(Runnable {
            try {
                synchronized(lock) {
                    if (id == epoch && pending.getAndSet(false)) texture?.let {
                        preserveOes { it.updateTexImage() }; it.getTransformMatrix(matrix); decodedWidth = outputWidth; decodedHeight = outputHeight; frames++
                    }
                }
            } catch (_: Exception) { error = "$sourceName decoder unavailable" }
            finally { scheduled.set(false) }
        })
        return synchronized(lock) { val completed = org.json.JSONArray(); while (released.isNotEmpty()) completed.put(released.removeFirst())
            JSONObject().put("epoch", epoch).put("width", if (decodedWidth > 0) decodedWidth else width).put("height", if (decodedHeight > 0) decodedHeight else height)
            .put("frames", frames).put("submitted_frames", submittedFrames).put("video_inputs", videoInputs)
            .put("revision", revision).put("released", completed).put("muted", muted).put("error", error)
            .put("target_width", width).put("target_height", height).put("layer_slot", layerSlot)
            .put("video_ready", packets.videoReady()).put("resumable", packets.resumable()).put("on_layer", direct).put("suspended", suspended).put("audio_error", audioError).put("audio_bytes", audioBytes)
            .put("transform", org.json.JSONArray(matrix.map { it.toDouble() })) }
    }
    private fun feedVideo(p: AirplayPackets.Packet): Boolean {
        playerPipe?.let { pipe ->
            if (!idle && playerBacklog.isEmpty()) { pipe.offer(playerMux().video(p.data, packets.config, p.ns)); return true }
            // The decoder below keeps its own pace; the player takes this packet after the replayed GOP.
            // A packet the decoder had no room for comes back here; it is queued for the player once.
            if (p.ns > playerFromNs) {
                playerFromNs = p.ns
                playerBacklog.addLast(p); playerBacklogBytes += p.data.size
                if (playerBacklogBytes > PLAYER_BACKLOG_LIMIT) { Log.w("Thru3D-Airplay", "Player backlog overflow"); pipe.close(); playerBacklog.clear(); playerBacklogBytes = 0 }
            }
            if (!idle) return true
        }
        // An Android-surface swapchain keeps its original producer geometry on some runtimes.
        // Wait for the AirPlay-only replacement before submitting a differently shaped frame.
        if (attached && direct && (width != surfaceWidth || height != surfaceHeight)) return false
        val config = packets.config
        if (video != null && !videoConfig.contentEquals(config)) {
            stopVideo()
        }
        if (video == null) {
            if (config.isEmpty() || AirplayPackets.nals(p.data).none { (p.data[it.first].toInt() and 31) == 5 }) return true
            val format = MediaFormat.createVideoFormat("video/avc", width, height)
            for (span in AirplayPackets.nals(config)) {
                val type = config[span.first].toInt() and 31
                if (type in 7..8) format.setByteBuffer(if (type == 7) "csd-0" else "csd-1", ByteBuffer.wrap(byteArrayOf(0,0,0,1) + config.copyOfRange(span.first, span.last+1)))
            }
            format.setInteger(MediaFormat.KEY_MAX_INPUT_SIZE, 2*1024*1024)
            format.setInteger(MediaFormat.KEY_PRIORITY, 0)
            videoWidth = width; videoHeight = height
            // With no display (parked, or the player has the stream) the decoder starts on the sink.
            val target = (if (attached) synchronized(lock) { surface } else null) ?: sinkSurface()
            onSink = target === sink?.surface
            video = MediaCodec.createDecoderByType("video/avc").also { decoder ->
                decoder.configure(format, target, null, 0)
                decoder.setOnFrameRenderedListener({ current, _, _ ->
                    if (video === current && attached && direct) synchronized(lock) { decodedWidth = outputWidth; decodedHeight = outputHeight; frames++ }
                }, worker)
                decoder.start()
            }
            Log.i("Thru3D-Airplay", "Video decoder started ${width}x$height path=${if (onSink) "sink" else if (direct) "layer" else "texture"}")
            CastTrail.shared.add("airplay video decoder started ${width}x$height path=${if (onSink) "sink" else if (direct) "layer" else "texture"}")
            videoConfig = config
        }
        return feed(video!!, p).also { if (it) synchronized(lock) { videoInputs++ } }
    }
    private fun feedAudio(p: AirplayPackets.Packet): Boolean {
        if ((muted && !captions.accepting && !playerActive()) || audioError.isNotEmpty() || baseNs == 0L || p.ns < baseNs - 100_000_000) return true
        if (p.codec != audioCodec) return true
        if (audioCodec == 0) {
            val due = wallNs + p.ns - baseNs
            val now = System.nanoTime()
            if (now > due + 200_000_000) { pcmPacket = null; pcmBuffer = null; return true }
            if (now < due - 10_000_000) return false
            if (pcmPacket !== p) {
                pcmPacket = p; pcmBuffer = ByteBuffer.wrap(p.data)
                captions.offer(pcmBuffer!!, sampleRate, audioChannels)
                playerMux?.let { playerPipe?.offer(it.audio(p.data, p.ns)) }
            }
            val buffer = pcmBuffer!!
            if (!muted && !playerActive()) {
                if (track == null) track = createTrack(sampleRate, audioChannels)
                val written = track!!.write(buffer, buffer.remaining(), AudioTrack.WRITE_NON_BLOCKING)
                check(written >= 0) { "AudioTrack write failed" }
                audioBytes += written
                if (buffer.hasRemaining()) return false
            }
            pcmPacket = null; pcmBuffer = null
            return true
        }
        if (audio == null) {
            val csd = MirrorAudioFormat.aacConfig(audioCodec, samples, sampleRate, audioChannels)
            val format = MediaFormat.createAudioFormat("audio/mp4a-latm", sampleRate, audioChannels)
            format.setInteger(MediaFormat.KEY_PCM_ENCODING, AudioFormat.ENCODING_PCM_16BIT)
            format.setByteBuffer("csd-0", ByteBuffer.wrap(csd)); format.setInteger(MediaFormat.KEY_MAX_INPUT_SIZE, 65536)
            audio = MediaCodec.createDecoderByType("audio/mp4a-latm").also { it.configure(format, null, null, 0); it.start() }
        }
        return feed(audio!!, p)
    }
    private fun feed(codec: MediaCodec, p: AirplayPackets.Packet): Boolean {
        val index = codec.dequeueInputBuffer(0)
        if (index < 0) return false
        val buffer = codec.getInputBuffer(index)!!
        check(buffer.capacity() >= p.data.size) { "Mirror access unit exceeds decoder input" }
        buffer.clear(); buffer.put(p.data)
        codec.queueInputBuffer(index, 0, p.data.size, ((p.ns - baseNs)/1000).coerceAtLeast(0), 0)
        return true
    }
    private fun drainVideo() {
        val codec = video ?: return
        repeat(8) {
            val index = codec.dequeueOutputBuffer(info, 0)
            if (index == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                val format = codec.outputFormat
                val w = if (format.containsKey("crop-right")) format.getInteger("crop-right") - format.getInteger("crop-left", 0) + 1 else format.getInteger(MediaFormat.KEY_WIDTH)
                val h = if (format.containsKey("crop-bottom")) format.getInteger("crop-bottom") - format.getInteger("crop-top", 0) + 1 else format.getInteger(MediaFormat.KEY_HEIGHT)
                if (w in 16..1920 && h in 16..1920) synchronized(lock) {
                    outputWidth = w; outputHeight = h; decodedWidth = w; decodedHeight = h; revision++
                }
            } else if (index >= 0 && onSink) {
                codec.releaseOutputBuffer(index, false) // decoded to stay in step with the stream, never shown
            } else if (index >= 0) {
                val target = wallNs + info.presentationTimeUs*1000
                codec.releaseOutputBuffer(index, target.coerceIn(System.nanoTime(), System.nanoTime()+200_000_000))
                // Queueing to a Surface precedes its consumer's rendered notification. An XR
                // layer must be submitted before that notification can be used as evidence.
                if (info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG == 0) synchronized(lock) { submittedFrames++ }
            } else return
        }
    }
    private fun drainAudio() {
        val codec = audio ?: return
        repeat(8) {
            if (audioOutput >= 0) {
                if (!muted && !playerActive()) {
                    if (System.nanoTime() < audioDueNs - 10_000_000) return
                    val buffer = audioBuffer
                    if (buffer != null && buffer.hasRemaining()) {
                        val written = track?.write(buffer, buffer.remaining(), AudioTrack.WRITE_NON_BLOCKING) ?: 0
                        check(written >= 0) { "AudioTrack write failed" }
                        audioBytes += written
                        if (buffer.hasRemaining()) return
                    }
                }
                codec.releaseOutputBuffer(audioOutput, false); audioOutput = -1; audioBuffer = null
            }
            val index = codec.dequeueOutputBuffer(info, 0)
            if (index == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                track?.release()
                val f = codec.outputFormat; val rate = f.getInteger(MediaFormat.KEY_SAMPLE_RATE)
                val channels = f.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
                decodedAudioRate = if (f.getInteger(MediaFormat.KEY_PCM_ENCODING, AudioFormat.ENCODING_PCM_16BIT) == AudioFormat.ENCODING_PCM_16BIT) rate else 0
                decodedAudioChannels = channels
                if (playerActive()) {
                    check(rate == sampleRate && channels == audioChannels) { "AirPlay PCM format changed" }
                    track = null
                } else track = createTrack(rate, channels)
                Log.i("Thru3D-Airplay", "Audio output started rate=$rate channels=${f.getInteger(MediaFormat.KEY_CHANNEL_COUNT)}")
            } else if (index >= 0) {
                audioOutput = index; audioBuffer = codec.getOutputBuffer(index)
                audioBuffer?.position(info.offset); audioBuffer?.limit(info.offset+info.size)
                if (info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG == 0)
                    audioBuffer?.let { captions.offer(it, decodedAudioRate, decodedAudioChannels) }
                playerMux?.let { mux ->
                    audioBuffer?.let { buffer ->
                        val bytes = ByteArray(buffer.remaining()); buffer.duplicate().get(bytes)
                        playerPipe?.offer(mux.audio(bytes, baseNs + info.presentationTimeUs * 1000))
                    }
                }
                audioDueNs = wallNs + info.presentationTimeUs*1000
            } else return
        }
    }
    private fun resumePackets() {
        val liveNs = packets.resume()
        if (liveNs > 0) { baseNs = liveNs; wallNs = System.nanoTime() + 100_000_000 }
        suspended = false; audioError = ""
    }
    private fun playerMux(): AirplayMatroska = playerMux ?: AirplayMatroska(width, height, sampleRate, audioChannels,
        if (playerOriginNs > 0) playerOriginNs else baseNs).also { playerMux = it }
    private fun feedPlayerBacklog() {
        val pipe = playerPipe ?: return
        repeat(8) {
            val p = playerBacklog.pollFirst() ?: return
            playerBacklogBytes -= p.data.size
            pipe.offer(playerMux().video(p.data, packets.config, p.ns))
        }
    }
    private fun sinkSurface(): Surface {
        sink?.let { if (it.width == videoWidth && it.height == videoHeight) return it.surface else it.close() }
        // Frames are released unrendered while the decoder is here; the listener only guards a stray one.
        return ImageReader.newInstance(videoWidth, videoHeight, android.graphics.ImageFormat.PRIVATE, 1).also { reader ->
            reader.setOnImageAvailableListener({ runCatching { it.acquireNextImage()?.close() } }, worker); sink = reader
        }.surface
    }
    /** Move the running decoder to [target] without a key frame. False: restart it the old way. */
    private fun retarget(target: Surface, name: String): Boolean {
        val codec = video ?: return false
        if (!liveSwitch) return false
        return try { codec.setOutputSurface(target); Log.i("Thru3D-Airplay", "Video output switched target=$name ${videoWidth}x$videoHeight"); true }
        catch (failure: Exception) { Log.w("Thru3D-Airplay", "Video output switch failed target=$name: ${failure.javaClass.simpleName}"); false }
    }
    /** A display came back. Take the idle decoder's output, or restart from the retained GOP as before. */
    private fun bindDisplay(name: String) {
        if (idle) {
            idle = false
            val target = synchronized(lock) { surface }
            val fits = !direct || (surfaceWidth == videoWidth && surfaceHeight == videoHeight)
            if (target != null && fits && (!onSink || retarget(target, name))) {
                onSink = false; packets.live(); suspended = false; audioError = ""
                synchronized(lock) { frames = 0; submittedFrames = 0; decodedWidth = outputWidth; decodedHeight = outputHeight }
                return
            }
            stopVideo(); waitingVideo = null; packets.park()
        }
        resumePackets()
    }
    /** Give up the idle decoder: from here the session waits on its retained GOP, as it always did. */
    private fun parkIdle() {
        idle = false; stopVideo(); waitingVideo = null; packets.park()
    }
    fun detach(id: Long, keepSession: Boolean = false) {
        if (id != epoch) return
        playerPipe?.close(); playerPipe = null
        if (suspended && !attached && !attaching.get()) {
            if (!keepSession) {
                epoch = 0; suspended = false; packets.clear()
                worker.post { idle = false; playerMux = null; playerBacklog.clear(); playerBacklogBytes = 0; worker.removeCallbacks(pump); stopCodecs() }
            }
            return
        }
        displayGeneration.incrementAndGet()
        if (keepSession) suspended = true
        else { epoch = 0; suspended = false; packets.clear() }
        attached = false
        worker.post {
            playerMux = null; playerBacklog.clear(); playerBacklogBytes = 0
            worker.removeCallbacks(pump)
            // Keep following the stream so the next display needs no key frame.
            if (keepSession && epoch == id && video != null && (onSink || retarget(sinkSurface(), "idle"))) {
                onSink = true; idle = true; idleSinceNs = System.nanoTime()
                packets.idle(); stopAudio(); worker.post(pump)
            } else {
                idle = false
                if (keepSession && epoch == id) packets.park()
                stopCodecs()
            }
            if (direct) synchronized(lock) { surface = null; direct = false; layerSlot = 0; frames = 0; decodedWidth = 0; decodedHeight = 0; released.addLast(id) }
            else render(Runnable { synchronized(lock) {
                surface?.release(); surface = null; texture?.release(); texture = null
                pending.set(false); frames = 0; decodedWidth = 0; decodedHeight = 0; released.addLast(id)
            } })
        }
    }
    fun detachAndWait(id: Long, keepSession: Boolean = false): Boolean {
        detach(id, keepSession)
        val stopped = java.util.concurrent.CountDownLatch(1)
        worker.post { stopped.countDown() }
        return try { stopped.await(1500, java.util.concurrent.TimeUnit.MILLISECONDS) }
        catch (_: InterruptedException) { Thread.currentThread().interrupt(); false }
    }
    private fun failAudio(failure: Throwable) {
        playerPipe?.close()
        audioError = "$sourceName audio unavailable"
        Log.w("Thru3D-Airplay", "Audio decoder failed: ${failure.javaClass.simpleName}")
        stopAudio()
    }
    private fun stopAudio() {
        captions.discontinuity(); decodedAudioRate = 0; decodedAudioChannels = 0
        audio?.let { runCatching { it.stop() }; runCatching { it.release() } }; audio = null
        track?.let { runCatching { it.stop() }; runCatching { it.release() } }; track = null
        audioOutput = -1; audioBuffer = null; waitingAudio = null; pcmPacket = null; pcmBuffer = null
    }
    private fun createTrack(rate: Int, channels: Int): AudioTrack {
        val mask = if (channels == 1) AudioFormat.CHANNEL_OUT_MONO else AudioFormat.CHANNEL_OUT_STEREO
        return AudioTrack.Builder().setAudioAttributes(AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_MEDIA).setContentType(AudioAttributes.CONTENT_TYPE_MOVIE).build())
            .setAudioFormat(AudioFormat.Builder().setEncoding(AudioFormat.ENCODING_PCM_16BIT).setSampleRate(rate).setChannelMask(mask).build())
            .setBufferSizeInBytes(AudioTrack.getMinBufferSize(rate, mask, AudioFormat.ENCODING_PCM_16BIT).coerceAtLeast(16384)).build().also { it.play() }
    }
    private fun stopCodecs() {
        stopVideo()
        stopAudio(); baseNs = 0; waitingVideo = null
    }
    private fun stopVideo() {
        val old = video; video = null
        old?.let { runCatching { it.stop() }; runCatching { it.release() } }
        sink?.close(); sink = null; onSink = false; videoWidth = 0; videoHeight = 0
        videoConfig = ByteArray(0)
        synchronized(lock) { frames = 0; submittedFrames = 0; videoInputs = 0; decodedWidth = 0; decodedHeight = 0; outputWidth = 0; outputHeight = 0 }
    }
    fun close() { detach(epoch); worker.post { thread.quitSafely() } }
    private companion object {
        const val IDLE_LIMIT_NS = 10L * 60 * 1_000_000_000
        const val PLAYER_BACKLOG_LIMIT = 16 * 1024 * 1024
    }
    private fun <T> preserveOes(action: () -> T): T {
        val binding = IntArray(1); GLES30.glGetIntegerv(GLES11Ext.GL_TEXTURE_BINDING_EXTERNAL_OES, binding, 0)
        return try { action() } finally { GLES30.glBindTexture(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, binding[0]) }
    }
}
