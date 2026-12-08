package org.vrpassthroughplayer.plugin

import android.content.Context
import android.os.Handler
import android.os.HandlerThread
import org.json.JSONObject
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.Locale

/** Realtime 2D->3D: every presented mono frame carries a near map in the pair's R8 mask (both
 * halves), sharing the color's immutable slot, fences and display gates with Alpha. The shader
 * shifts each eye's color sampling by the near map (flat SBS 3D, not VR).
 *
 * The video never waits for depth. Each frame is published at once with the latest near map. Depth is
 * a bounded two-stage pipeline: [DepthWorker] runs one GPU inference at a time while [DepthPost]
 * stabilizes the previous result. While the GPU is busy the newest staged frame waits (a newer one
 * replaces it), so the next inference starts as soon as the GPU is free instead of one or two frames
 * later. Three input/raw buffers bound the work in flight; ZipDepth uses the device tier's input.
 * Before the first result (cold compile) and for good if the model cannot run, frames show in 2D
 * (depth_ran=false) and the reason is reported in stats.
 *
 * A frame taken for inference is not published until its own map is ready, at most the limit [DepthHold]
 * gives this headset, so the picture and its depth are the same frame (Quest 3: 26-30 ms, depth 0 frames
 * behind instead of 1.0-1.1); [audioDelayMs] keeps the sound with the later picture.
 * Debug builds: adb shell setprop debug.vrpp.depth.hold_ms N (one fixed limit, 0 = off). */
internal class DepthVideoProbe(
    private val scope: MediaSessionGate.Scope,
    private val context: () -> Context?,
    private val release: (Long) -> Unit,
    private val ready: () -> Unit,
    private val completed: (JSONObject, ByteBuffer, ByteBuffer) -> Boolean,
    private val mapReady: () -> Unit = {},
    /** The graph this generation runs; the session staged its inputs at the same size. */
    private val model: DepthNative.VideoModel = DepthNative.videoModel(),
) : AutoCloseable {
    private val worker = DepthWorker.handler
    private val lock = Any()
    private val gate = FramePairGate(scope).apply { setAlpha(true) }
    private var closed = false
    @Volatile private var handle = 0L // set on the depth worker once compiled
    @Volatile private var error = ""   // non-empty: depth cannot run, frames stay 2D
    // Latest finished map (one copy per eye half: the bridge's upload rejects aliased inputs) and the
    // frame it belongs to. Published maps are never written again.
    private var latest: Pair<ByteBuffer, ByteBuffer>? = null // lock
    private var latestFrame = -1L          // lock
    private var latestPtsUs = -1L          // lock: source time of latestFrame
    private var lastSubmitted = -1L        // lock: a backwards jump (seek, loop) drops the old scene's map
    /** A staged model input and its raw inverse depth; owned by one pipeline stage at a time. */
    private class Job(val rgb: ByteBuffer, val raw: ByteBuffer) { var frameId = -1L; var ptsUs = -1L; var submittedNs = 0L; val content = IntArray(4) }
    private val free = ArrayDeque<Job>()   // lock
    private var jobs = 0                   // lock: allocated, at most JOBS
    private var inferring = false          // lock: one GPU inference at a time
    private var pending: Job? = null       // lock: newest input waiting for the GPU
    private var replaced = 0L              // lock: pending inputs superseded by a newer frame
    private var lastAcceptedPtsUs = -1L    // lock: source time of the latest frame taken for inference
    /** A frame waiting for its own map ([staged]) or behind one that does, in frame order. */
    private class Held(val id: FramePairGate.Identity, val descriptor: String, val token: Long, val sinceNs: Long, val staged: Boolean, val limitNs: Long)
    private val waiting = ArrayDeque<Held>() // lock
    private val order = Any()                // publishing in frame order; taken before lock, never inside it
    private val holdRule = DepthHold(debugHoldMs())
    private var heldOwn = 0L                 // lock: held frames published with their own map
    private var heldLate = 0L                // lock: held frames published with another map (limit, replaced, skipped)
    /** Average wait of published frames (ms). */
    @Volatile var holdMs = 0.0; private set
    @Volatile private var holdSamples = 0L
    /** The audio delay MPV should apply for the held picture (ms); null until this generation has measured
     * enough frames, so a seek (a new generation) leaves the delay where it was instead of pulsing it. */
    val audioDelayMs: Double? get() = if (holdSamples >= HOLD_SETTLE_FRAMES) holdMs else null
    /** Minimum source-time gap between frames taken for inference (caps the rate near 30 Hz). Measured
     * in video time, not wall time: a frame that waited behind the GPU must not push the next one out
     * (wall-time gaps made every other 30 fps frame miss the gate, ~19 maps/s on an idle GPU). */
    private val intervalNs = debugIntervalMs() * 1_000_000L
    private var count = 0L
    @Volatile private var cuts = 0L
    @Volatile private var flatFrames = 0L // maps repeated because the model's output was flat
    @Volatile private var inputGain = 1.0 // exposure gain of the model input (dark pictures)
    private var lastInferred = -1L // post thread only: source frame of the previous stabilized map
    private var inferred = 0L
    private val dims = listOf(model.width, model.height)
    private val flat = flatPlanes(model.width * model.height)
    /** Diagnostic log: the graph and where it runs (384x224 on the GPU, 320x192@cpu2 on two CPU threads). */
    private val profileTag = if (model.threads > 0) "${model.shape}@cpu${model.threads}" else model.shape
    private val plane = dims[0] * dims[1]
    @Volatile var processMs = 0.0; private set   // inference + stabilizer wall time per map
    @Volatile private var inferMs = 0.0          // GPU stage: upload, run, readback wait
    @Volatile private var stabilizeMs = 0.0      // CPU stage: near-map stabilizer
    @Volatile private var latencyMs = 0.0        // frame submitted -> its map ready
    @Volatile private var info = ""
    // Diagnostic log window (lock): every LOG_INTERVAL_NS one QuestDepth line shows how far depth trails.
    private var windowStartNs = 0L
    private val pairs = DepthPairCounts()
    private var windowUpdates = 0L
    /** Debug short capture (debug.vrpp.depth.capture), opened with the first frame of this generation. */
    @Volatile private var capture: DepthCapture? = null
    private var captureTried = false // order
    @Volatile private var inferStages = "{}"
    @Volatile private var postStages = "{}"
    fun stats(): Map<String, Any> = mapOf("depth_process_ms_avg" to processMs, "depth_infer_ms_avg" to inferMs,
        "depth_stabilize_ms_avg" to stabilizeMs, "depth_latency_ms_avg" to latencyMs, "depth_updates" to inferred,
        "depth_interval_ms" to intervalNs / 1_000_000L, "depth_pending_replaced" to synchronized(lock) { replaced },
        "depth_hold_limit_ms" to holdRule.limitMs(latencyMs), "depth_hold_ms_avg" to holdMs,
        "depth_held_own" to synchronized(lock) { heldOwn }, "depth_held_late" to synchronized(lock) { heldLate },
        "depth_stages" to JSONObject(inferStages).also { stages ->
            JSONObject(postStages).let { post -> post.keys().forEach { stages.put(it, post.get(it)) } }
        }.toString(),
        "depth_runtime" to info, "depth_ready" to (handle > 0), "depth_error" to error)

    /** Gives this probe's compiled model to the next generation (seek, redraw) of the same video, so it
     * does not reopen the OpenCL session and show 2D meanwhile. A later [close] leaves it open. */
    fun handOff(): Pair<Long, String>? = synchronized(lock) {
        if (closed || handle <= 0L || error.isNotEmpty()) null else (handle to info).also { handle = 0L; latest = null }
    }

    /** [adopted]: a model handed off by the previous generation. Its stabilizer restarts on the first map
     * (latest is empty), and the worker orders this after the old generation's in-flight inference. */
    fun start(adopted: Pair<Long, String>? = null) {
        if (adopted != null) {
            worker.post {
                val kept = synchronized(lock) { if (closed) false else { handle = adopted.first; true } }
                if (!kept) DepthNative.close(adopted.first) else { info = adopted.second; ready() }
            }
            return
        }
        worker.post {
            try {
                if (synchronized(lock) { closed }) return@post
                val host = context() ?: error("Depth activity unavailable")
                val began = System.nanoTime()
                val created = model.create(host)
                check(created > 0) { "Depth prepare failed" }
                val description = DepthNative.describe(created)
                val dimensions = JSONObject(description)
                if (dimensions.getInt("width") != dims[0] || dimensions.getInt("height") != dims[1]) {
                    DepthNative.close(created)
                    error("Video depth input dimensions differ")
                }
                val kept = synchronized(lock) { if (closed) false else { handle = created; true } }
                if (!kept) DepthNative.close(created) else { info = description; ready() }
                // Exported diagnostics: a cold OpenCL compile shows as a long wait here.
                android.util.Log.i("QuestDepth", "video depth model ready ms=%d kept=%b".format(Locale.US, (System.nanoTime() - began) / 1_000_000, kept))
            } catch (failure: Throwable) {
                error = failure.message ?: failure.javaClass.simpleName
                android.util.Log.w("QuestDepth", "2D->3D unavailable, playing 2D: $error")
            }
        }
    }

    fun acceptsPair(pair: JSONObject): Boolean = synchronized(lock) { !closed && gate.accepts(identity(pair)) }
    fun presented(pair: JSONObject): Boolean = synchronized(lock) { !closed && gate.presented(identity(pair)) }
    private fun identity(pair: JSONObject) = FramePairGate.Identity(pair.getInt("session_id"), pair.getInt("logical_session_id"),
        pair.getInt("generation"), pair.getLong("frame_id"), pair.getLong("pts_us"), pair.getInt("format_revision"),
        pair.getLong("effect_revision"), pair.getLong("model_generation"), pair.getLong("slot_token"))

    /** The next frame's model input would be used: stage it (otherwise the bridge skips the readback).
     * A frame is taken when its source time is at least the interval after the last one taken (or
     * time went back: seek, loop); while the GPU is busy it replaces the pending one. */
    fun wantsInput(frameId: Long, ptsUs: Long): Boolean = synchronized(lock) {
        val due = lastAcceptedPtsUs < 0 || ptsUs < lastAcceptedPtsUs || (ptsUs - lastAcceptedPtsUs) * 1000 >= intervalNs
        val wanted = due && !closed && handle > 0L && latestFrame != frameId && pending?.frameId != frameId &&
            (if (inferring) pending != null || available() else available())
        if (wanted) lastAcceptedPtsUs = ptsUs
        wanted
    }
    private fun available() = free.isNotEmpty() || jobs < JOBS // lock
    private fun take(): Job? = free.removeFirstOrNull() // lock
        ?: if (jobs < JOBS) { jobs++; Job(direct(plane * 12), direct(plane * 4)) } else null

    /** [rgb] is the bridge's staged mono input (float32 CHW), valid only during this call; null when
     * this frame was not staged for the model. */
    fun submit(ticket: DecodedFrameGate.Ticket, token: Long, rgb: ByteBuffer?, descriptor: JSONObject) = synchronized(order) {
        var start: Job? = null
        var staged = false
        var dropped: List<Held> = emptyList()
        val id = synchronized(lock) {
            val identity = gate.identify(ticket, token)
            if (closed || identity == null) null else {
                if (identity.frameId < lastSubmitted) {
                    latest = null; latestFrame = -1L; latestPtsUs = -1L
                    pending?.let { free.addLast(it) }; pending = null
                    // Frames of the scene left behind were never shown; they are not shown now.
                    dropped = waiting.toList(); waiting.clear()
                }
                lastSubmitted = identity.frameId
                if (rgb != null && handle > 0L && rgb.capacity() == plane * 12) {
                    val job = if (!inferring) take() else pending?.also { replaced++ } ?: take()?.also { pending = it }
                    if (job != null) {
                        // Copy: the slot (and its staged input) is handed to the display below.
                        job.rgb.clear(); job.rgb.put(rgb.duplicate().apply { clear() }); job.rgb.clear()
                        job.frameId = identity.frameId; job.ptsUs = identity.ptsUs; job.submittedNs = System.nanoTime()
                        contentPixels(descriptor, job.content)
                        if (!inferring) { inferring = true; start = job }
                        staged = true
                    }
                }
                identity
            }
        }
        dropped.forEach { release(it.token) }
        if (id == null) { release(token); return@synchronized }
        if (!captureTried) { captureTried = true; capture = DepthCapture.open(context(), id.generation, dims[0], dims[1], model.shape) }
        // Maps too slow to wait for (DepthHold) would only delay the picture: publish at once.
        val latency = latencyMs
        val limitMs = holdRule.limitMs(latency)
        val hold = holdRule.holds(latency) && synchronized(lock) {
            (staged || waiting.isNotEmpty()).also { if (it) waiting.addLast(Held(id, descriptor.toString(), token, System.nanoTime(), staged, limitMs * 1_000_000L)) }
        }
        if (hold) DepthPost.handler.postDelayed({ drain(-1L) }, limitMs + 1)
        else present(id, descriptor.toString(), token, -1L)
        start?.let { job -> worker.post { infer(job) } }
    }

    /** Publishes one frame with the latest map (order). [sinceNs]: when it began to wait; negative: it did not. */
    private fun present(id: FramePairGate.Identity, descriptor: String, token: Long, sinceNs: Long) {
        val near: Pair<ByteBuffer, ByteBuffer>
        val nearFrame: Long
        val nearPtsUs: Long
        val line = synchronized(lock) {
            near = latest ?: flat; nearFrame = latestFrame; nearPtsUs = latestPtsUs
            if (sinceNs >= 0) { if (near !== flat && nearFrame == id.frameId) heldOwn++ else heldLate++ }
            // A frame that waited can carry a later frame's map (its own inference was replaced): a negative gap.
            observe(id.frameId, if (near !== flat) id.frameId - nearFrame else null)
        }
        capture?.frame(id.frameId, id.ptsUs, if (near !== flat) nearFrame else -1L, if (near !== flat) nearPtsUs else -1L,
            if (sinceNs >= 0) (System.nanoTime() - sinceNs) / 1e6 else 0.0)
        if (holdRule.enabled) {
            holdMs = holdMs * 0.95 + (if (sinceNs >= 0) (System.nanoTime() - sinceNs) / 1e6 else 0.0) * 0.05
            holdSamples++
        }
        line?.let { android.util.Log.i("QuestDepth", it) }
        val ran = near !== flat
        val kernel = JSONObject().put("cuts", cuts).put("near_frame_id", nearFrame).put("frames_behind", if (ran) id.frameId - nearFrame else -1)
            .put("near_pts_us", if (ran) nearPtsUs else -1L)
        if (!publish(id, descriptor, near, ran, kernel)) release(token)
    }

    /** Publishes the frames that need wait no longer: those up to [through] (its map is the latest now, or
     * never comes), frames behind them that were not taken for inference, and any held past the limit. */
    private fun drain(through: Long) = synchronized(order) {
        var released = false
        while (true) {
            val next = synchronized(lock) {
                val head = waiting.firstOrNull()
                if (closed || head == null) null
                else if (head.id.frameId <= through || (released && !head.staged) || System.nanoTime() - head.sinceNs >= head.limitNs) waiting.removeFirst()
                else null
            } ?: break
            present(next.id, next.descriptor, next.token, next.sinceNs)
            released = true
        }
    }

    /** Counts one published frame (lock); every LOG_INTERVAL_NS returns the summary line for the
     * diagnostic log: depth maps and video frames per second, and how many frames the shown map trails. */
    private fun observe(frameId: Long, gap: Long?): String? {
        val now = System.nanoTime()
        if (windowStartNs == 0L) { windowStartNs = now; windowUpdates = inferred }
        pairs.add(gap)
        val elapsed = now - windowStartNs
        if (elapsed < LOG_INTERVAL_NS) return null
        val seconds = elapsed / 1e9
        val line = "video depth maps_per_s=%.1f frames_per_s=%.1f behind_avg=%s behind_max=%d latency_ms=%.0f infer_ms=%.0f stabilize_ms=%.0f replaced=%d cuts=%d profile=%s ready=%b error=%s frame=%d hold_ms=%.0f held_own=%d held_late=%d input_gain=%.2f flat=%d %s".format(
            Locale.US, (inferred - windowUpdates) / seconds, pairs.frames / seconds,
            pairs.behindAverage?.let { "%.1f".format(Locale.US, it) } ?: "-",
            pairs.behindMax, latencyMs, inferMs, stabilizeMs, replaced, cuts, profileTag, handle > 0, error.ifEmpty { "-" }, frameId,
            holdMs, heldOwn, heldLate, inputGain, flatFrames, pairs.fields())
        windowStartNs = now; windowUpdates = inferred
        pairs.reset()
        return line
    }

    /** True hands the color lease to the GL uploader. */
    private fun publish(id: FramePairGate.Identity, descriptor: String, near: Pair<ByteBuffer, ByteBuffer>, ran: Boolean,
                        kernel: JSONObject): Boolean {
        val result = JSONObject(descriptor).put("effect_revision", id.effectRevision)
            .put("session_id", id.decoderId).put("logical_session_id", id.logicalSessionId).put("generation", id.generation)
            .put("model_generation", id.modelGeneration).put("inference_ran", ran).put("depth_ran", ran)
            .put("pair_identity_verified", true).put("alpha_kind", "depth_near_map")
            .put("alpha_transport", "cpu").put("alpha_gpu_uploaded", false).put("pair_presented", false)
            .put("depth_kernel", kernel).put("depth_error", error)
        val accepted = synchronized(lock) {
            if (closed || !gate.accepts(id)) false else { count++; result.put("depth_pairs", count); true }
        }
        return accepted && completed(result, near.first, near.second)
    }

    /** GPU stage on [DepthWorker]: hands the raw map to [DepthPost], then starts the pending frame. */
    private fun infer(job: Job) {
        var handed = false
        val frameId = job.frameId
        try {
            val active = handle
            if (active <= 0L || synchronized(lock) { closed }) return
            val started = System.nanoTime()
            val kernel = try {
                JSONObject(DepthNative.infer(active, job.rgb, job.raw))
            } catch (failure: Throwable) {
                failed(active, failure); return
            }
            inferMs = inferMs * 0.9 + (System.nanoTime() - started) / 1e6 * 0.1
            inferStages = kernel.optJSONObject("stages")?.toString() ?: "{}"
            inputGain = kernel.optDouble("input_gain", inputGain)
            if (kernel.optString("state") != "ready") return
            kernel.optJSONArray("picture")?.takeIf { it.length() == 4 && it.getInt(2) > 0 && it.getInt(3) > 0 }?.let { picture ->
                // Bars burned into the frame (filled before inference) are no more picture than the letterbox.
                val x0 = maxOf(job.content[0], picture.getInt(0)); val y0 = maxOf(job.content[1], picture.getInt(1))
                val x1 = minOf(job.content[0] + job.content[2], picture.getInt(0) + picture.getInt(2))
                val y1 = minOf(job.content[1] + job.content[3], picture.getInt(1) + picture.getInt(3))
                if (x1 > x0 && y1 > y0) { job.content[0] = x0; job.content[1] = y0; job.content[2] = x1 - x0; job.content[3] = y1 - y0 }
            }
            // Handler order keeps the stabilizer in source order.
            DepthPost.handler.post { stabilize(active, job, started) }
            handed = true
        } finally {
            val next = synchronized(lock) {
                if (!handed && !closed) free.addLast(job)
                inferring = false
                // A pending frame from before a seek was already dropped by submit.
                val waiting = pending?.takeIf { !closed && handle > 0L }
                pending = null
                if (waiting != null) inferring = true
                waiting
            }
            next?.let { worker.post { infer(it) } }
            if (!handed) drain(frameId) // no map comes for this frame
        }
    }

    /** CPU stage on [DepthPost]. The stabilizer's rates are per source frame: skipped frames count. */
    private fun stabilize(active: Long, job: Job, started: Long) {
        val frameId = job.frameId
        try {
            if (synchronized(lock) { closed } || handle != active) return
            val near = direct(plane * 4)
            val reset = synchronized(lock) { latest == null } || lastInferred < 0 || frameId <= lastInferred
            val step = if (reset) 1 else (frameId - lastInferred).coerceIn(1L, 1000L).toInt()
            lastInferred = frameId
            val kernel = try {
                JSONObject(DepthNative.stabilize(active, job.raw, job.rgb, near, reset, step,
                    job.content[0], job.content[1], job.content[2], job.content[3]))
            } catch (failure: Throwable) {
                if (!synchronized(lock) { closed }) failed(active, failure)
                return
            }
            val now = System.nanoTime()
            processMs = processMs * 0.9 + (now - started) / 1e6 * 0.1
            latencyMs = latencyMs * 0.9 + (now - job.submittedNs) / 1e6 * 0.1
            stabilizeMs = stabilizeMs * 0.9 + kernel.optDouble("stabilize_ms", 0.0) * 0.1
            cuts = kernel.optLong("cuts", cuts)
            flatFrames = kernel.optLong("flat_frames", flatFrames)
            postStages = kernel.optJSONObject("stages")?.toString() ?: "{}"
            if (kernel.optString("state") != "ready") return
            val updated = synchronized(lock) {
                // A seek while this ran: its scene is gone.
                if (!closed && frameId <= lastSubmitted && (latestFrame < 0 || frameId >= latestFrame)) {
                    val copy = direct(near.capacity()).put(near.duplicate().apply { clear() }).apply { clear() }
                    latest = near to copy; latestFrame = frameId; latestPtsUs = job.ptsUs; inferred++
                    true
                } else false
            }
            if (updated) capture?.map(frameId, job.ptsUs, job.raw, near, job.rgb, job.content)
            if (updated) mapReady()
            // Debug A/B of the depth input size: one line per 50 maps.
            if (updated && BuildConfig.DEBUG && inferred % 50 == 0L) android.util.Log.i("QuestDepth",
                "video depth profile=$profileTag infer_ms_avg=${"%.1f".format(inferMs)} " +
                    "latency_ms_avg=${"%.1f".format(latencyMs)} updates=$inferred")
        } finally {
            synchronized(lock) { if (!closed) free.addLast(job) }
            drain(frameId) // its map is the latest now (or never comes)
        }
    }

    /** The picture's pixels inside the model input (letterbox excluded); the whole map without a rect. */
    private fun contentPixels(descriptor: JSONObject, out: IntArray) {
        val rect = descriptor.optJSONArray("model_content_rect")
        if (rect == null || rect.length() != 4) { out[0] = 0; out[1] = 0; out[2] = dims[0]; out[3] = dims[1]; return }
        val x0 = Math.round(rect.getDouble(0) * dims[0]).toInt().coerceIn(0, dims[0] - 1)
        val y0 = Math.round(rect.getDouble(1) * dims[1]).toInt().coerceIn(0, dims[1] - 1)
        val x1 = Math.round((rect.getDouble(0) + rect.getDouble(2)) * dims[0]).toInt().coerceIn(x0 + 1, dims[0])
        val y1 = Math.round((rect.getDouble(1) + rect.getDouble(3)) * dims[1]).toInt().coerceIn(y0 + 1, dims[1])
        out[0] = x0; out[1] = y0; out[2] = x1 - x0; out[3] = y1 - y0
    }

    /** A model that cannot run stays off for this session; the video goes on in 2D. */
    private fun failed(active: Long, failure: Throwable) {
        error = failure.message ?: failure.javaClass.simpleName
        android.util.Log.w("QuestDepth", "2D->3D inference failed, playing 2D: $error")
        val owned = synchronized(lock) { (handle == active).also { if (it) { handle = 0L; latest = null } } }
        // The worker serializes this after any in-flight inference of the same handle.
        if (owned) worker.post { DepthNative.close(active) }
        drain(Long.MAX_VALUE) // 2D from here on
    }

    override fun close() {
        val previous: Long
        val held: List<Held>
        synchronized(lock) {
            if (closed) return
            closed = true; gate.close()
            previous = handle; handle = 0; latest = null
            pending = null; free.clear()
            held = waiting.toList(); waiting.clear()
        }
        held.forEach { release(it.token) }
        capture?.close()
        // The worker serializes this after any in-flight inference; a stabilizer call still running
        // keeps its own native reference, and later ones see the closed handle and stop.
        if (previous > 0) worker.post { DepthNative.close(previous) }
    }

    companion object {
        /** Default source-time gap between frames taken for depth. Debug builds: adb shell setprop debug.vrpp.depth.interval_ms N. */
        // 28 ms: every frame of 24/25/30 fps video, every other frame of 50/60 fps (at most ~30 maps/s).
        // A busy GPU starts the pending frame as soon as it finishes; jobs never accumulate beyond JOBS.
        private const val INTERVAL_MS = 28L
        /** Input/raw buffers: one inferring, one pending, one being stabilized. */
        private const val JOBS = 3
        /** Diagnostic log summary interval (kept by the compact log, which thins only listed periodic lines). */
        private const val LOG_INTERVAL_NS = 10_000_000_000L
        private fun direct(bytes: Int): ByteBuffer = ByteBuffer.allocateDirect(bytes).order(ByteOrder.LITTLE_ENDIAN)
        private fun debugIntervalMs(): Long {
            if (!BuildConfig.DEBUG) return INTERVAL_MS
            return try {
                val value = Class.forName("android.os.SystemProperties").getMethod("get", String::class.java)
                    .invoke(null, "debug.vrpp.depth.interval_ms") as String
                value.toLongOrNull()?.coerceIn(0L, 2000L) ?: INTERVAL_MS
            } catch (_: Throwable) { INTERVAL_MS }
        }
        /** Frames before the measured wait sets the audio delay (the average needs about two seconds). */
        private const val HOLD_SETTLE_FRAMES = 48L
        /** Debug override of [DepthHold]'s limit (ms); -1: none. */
        private fun debugHoldMs(): Long {
            if (!BuildConfig.DEBUG) return -1L
            return try {
                val value = Class.forName("android.os.SystemProperties").getMethod("get", String::class.java)
                    .invoke(null, "debug.vrpp.depth.hold_ms") as String
                value.toLongOrNull()?.coerceIn(0L, 200L) ?: -1L
            } catch (_: Throwable) { -1L }
        }
        /** Pass-through mask: never written, so every 2D pair of one model size can share it (two distinct planes). */
        private val flats = HashMap<Int, Pair<ByteBuffer, ByteBuffer>>()
        private fun flatPlanes(plane: Int): Pair<ByteBuffer, ByteBuffer> =
            synchronized(flats) { flats.getOrPut(plane) { direct(plane * 4) to direct(plane * 4) } }
    }
}

/** The depth model's own thread: compiles, warms and runs it. Kept for the process lifetime like
 * the RVM workers (one OpenCL/OpenMP root, never re-created). */
internal object DepthWorker {
    val handler: Handler by lazy { Handler(HandlerThread("QuestDepth").apply { start() }.looper) }
}

/** Video depth's CPU stage (near-map stabilizer), overlapping the next GPU inference. */
internal object DepthPost {
    val handler: Handler by lazy { Handler(HandlerThread("QuestDepthPost").apply { start() }.looper) }
}

/** First use compiles and tunes the depth model's OpenCL kernels; do it before anyone asks for 3D. */
internal object DepthWarmup {
    fun cacheDirectory(context: Context) = File(context.cacheDir, "depth-mnn").apply { mkdirs() }

    /** A session started now opens without a long compile: a CPU session has none, a GPU one needs its cache. */
    fun ready(context: Context): Boolean = DepthNative.unavailable == null && (DepthNative.cpu || (DepthNative.videoModelFile(context)?.isFile
        ?: (gpuCache(context).length() > 4096)))
    /** The GPU graph's program cache. Its name hashes the model's bytes (a moment), and the menus ask while
     * 3D starts (the first-use note), so it is found once. */
    @Volatile private var cache: File? = null
    private fun gpuCache(context: Context) = cache ?: File(DepthNative.cachePath(context.assets, cacheDirectory(context).absolutePath)).also { cache = it }

    /** Runs on [DepthWorker], so a session that starts meanwhile waits for this compile and then
     * opens from the cache instead of compiling a second time. */
    fun schedule(context: Context, report: (JSONObject) -> Unit) {
        if (DepthNative.unavailable != null || DepthNative.videoModelOverride != null) return // debug A/B compiles at session start
        val app = context.applicationContext
        DepthWorker.handler.post {
            val base = JSONObject().put("profile_key", "depth").put("model", "depth")
            try {
                val keep = gpuCache(app)
                cacheDirectory(app).listFiles { file -> file != keep }?.forEach { it.delete() }
                if (ready(app)) { report(base.put("state", "cached")); return@post }
                report(JSONObject(base.toString()).put("state", "warming"))
                val started = System.nanoTime()
                val described = ModelPreparationGate.run {
                    val handle = DepthNative.videoModel(onCpu = false).create(app)
                    try { JSONObject(DepthNative.describe(handle)) } finally { DepthNative.close(handle) }
                }
                report(described.put("profile_key", "depth").put("model", "depth").put("state", "ready")
                    .put("compile_ms", (System.nanoTime() - started) / 1_000_000))
            } catch (error: Throwable) {
                android.util.Log.w("QuestDepth", "Depth warmup failed: ${error.message}")
                report(base.put("state", "failed").put("message", error.message))
            }
        }
    }
}
