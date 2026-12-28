package org.vrpassthroughplayer.plugin

import android.content.Context
import org.json.JSONObject
import java.io.Closeable
import java.io.File
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit

/** Independent audio-only MPV, bounded decoder buffers; Godot never waits on decoding. */
internal class BackgroundAudioPlayback(private val context: () -> Context?,
    private val sourceResolver: ((String) -> String)? = null,
    private val releaseSource: (String) -> Unit = {}) : Closeable {
    private val worker = Executors.newSingleThreadScheduledExecutor { Thread(it, "Thru3DMusic") }
    private var generation = 0
    private var path = ""
    private var resolveInput = false
    private var playing = false
    private var foreground = true
    private var volume = 0.0
    private var seek = -1.0
    private var closed = false
    @Volatile private var surround = ""
    private var appliedSurround = "" // worker only
    private var handle = 0L // worker only
    private var resolved = "" // worker only; preview owns a separate remote lease
    private var loadedGeneration = -1
    private var loadDeadline = 0L
    @Volatile private var snapshot = "{}"
    init { worker.scheduleWithFixedDelay({ tick() }, 0, 40, TimeUnit.MILLISECONDS) }

    @Synchronized fun load(value: String, position: Double, resolveUri: Boolean = false): Int {
        val app = context() ?: return 0
        if (closed || !position.isFinite() || value.isEmpty()) return 0
        if (resolveUri && sourceResolver == null) return 0
        val source = if (!resolveUri) {
            val file = runCatching { File(value).canonicalFile }.getOrNull() ?: return 0
            if (file.parentFile != File(app.filesDir, "background-audio").canonicalFile || !file.isFile) return 0
            file.path
        } else value
        generation++; path = source; resolveInput = resolveUri; playing = false; volume = 0.0; seek = if (position > 0) position else -1.0
        snapshot = JSONObject().put("generation", generation).put("state", "loading").toString()
        return generation
    }
    @Synchronized fun control(id: Int, play: Boolean, gain: Double, position: Double): Boolean {
        if (closed || id != generation || !gain.isFinite() || !position.isFinite()) return false
        playing = play; volume = gain.coerceIn(0.0, 100.0)
        if (position >= 0) seek = position
        return true
    }
    @Synchronized fun seekTo(id: Int, position: Double): Boolean {
        if (closed || path.isEmpty() || id != generation || !position.isFinite() || position < 0) return false
        seek = position
        return true
    }
    @Synchronized fun stop() { generation++; path = ""; playing = false; snapshot = "{}" }
    @Synchronized fun foreground(value: Boolean) { foreground = value }
    /** How songs are placed around the listener, empty for plain stereo. Holds for every song until it is changed. */
    fun surround(place: String) { surround = place }
    fun status() = snapshot
    private data class Desired(val id: Int, val path: String, val resolveUri: Boolean)
    private fun releaseResolved() {
        val old = resolved; resolved = ""
        if (sourceResolver != null && old.isNotEmpty()) runCatching { releaseSource(old) }
    }
    private fun closeHandle() {
        val old = handle; handle = 0
        if (old == 0L) return
        // Silence output before potentially waiting for a remote reader to terminate.
        BackgroundAudioNative.control(old, false, 0.0, -1.0)
        BackgroundAudioNative.close(old)
    }
    private fun tick() {
        val desired = synchronized(this) { if (closed) return; Desired(generation, path, resolveInput) }
        try {
            if (loadedGeneration != desired.id) {
                closeHandle(); releaseResolved(); loadedGeneration = desired.id
                if (desired.path.isEmpty()) return
                check(BackgroundAudioNative.supported())
                val app = context() ?: error("No context")
                val input = if (desired.resolveUri) requireNotNull(sourceResolver)(desired.path).also { resolved = it } else desired.path
                if (synchronized(this) { closed || generation != desired.id }) { releaseResolved(); return }
                val ca = if (desired.resolveUri) MpvTlsTrust.prepare(app) else ""
                handle = BackgroundAudioNative.open(app, input, false, ca)
                check(handle != 0L); loadDeadline = System.nanoTime() + 15_000_000_000L
                appliedSurround = ""
            }
            if (handle == 0L) return
            if (surround != appliedSurround) {
                appliedSurround = surround
                context()?.let { BackgroundAudioNative.surround(handle, appliedSurround, BackgroundAudioNative.earsFolder(it)) }
            }
            val state = JSONObject(BackgroundAudioNative.status(handle))
            if (state.optString("state") == "loading") check(System.nanoTime() < loadDeadline)
            if (state.optString("state") == "ready") {
                // Recheck ownership after native calls; late loads cannot start superseded tracks.
                synchronized(this) {
                    if (!closed && generation == desired.id) {
                        check(BackgroundAudioNative.control(handle, playing && foreground, volume, seek))
                        seek = -1.0
                    }
                }
            }
            synchronized(this) { if (!closed && generation == desired.id) snapshot = state.put("generation", desired.id).toString() }
        } catch (_: Exception) {
            closeHandle()
            releaseResolved()
            synchronized(this) { if (generation == desired.id) snapshot = JSONObject().put("generation", desired.id).put("state", "failed").toString() }
        }
    }
    override fun close() {
        synchronized(this) { if (closed) return; closed = true; playing = false }
        worker.execute { closeHandle(); releaseResolved() }
        worker.shutdown()
    }
}
