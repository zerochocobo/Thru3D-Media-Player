package org.vrpassthroughplayer.plugin

import android.content.Context
import android.os.Process
import org.json.JSONArray
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.nio.ByteBuffer
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit

/** Speech recognition for a live PCM source. Audio and cues are kept in memory for this session. */
internal class AirplayCaptions(private val context: () -> Context?) : AutoCloseable {
    private val worker = Executors.newSingleThreadScheduledExecutor { Thread(it, "AirPlay-Captions") }
    private val lock = Any()
    private val audio = ByteArrayOutputStream()
    private var generation = 0L
    private var rate = 0
    private var channels = 0
    private var reset = true
    private var closed = false
    private var engine = 0L // worker only
    private var sequence = 0L
    @Volatile private var state = "off"
    @Volatile private var report = "{}"
    val accepting: Boolean get() = state == "ready"

    fun configure(language: String): Boolean = synchronized(lock) {
        if (closed || language !in listOf("", "en", "ja", "zh")) return false
        val token = ++generation
        audio.reset(); reset = true
        state = if (language.isEmpty()) "off" else "preparing"
        publish(token)
        worker.execute {
            if (!current(token)) return@execute
            release()
            if (language.isEmpty()) return@execute
            try {
                Process.setThreadPriority(Process.THREAD_PRIORITY_BACKGROUND)
                val app = context() ?: error("No application context")
                val model = ListeningModels.prepareLive(app, language) { current(token) }
                val vad = NarrationAssets.prepareVad(app) { current(token) }
                if (!current(token)) return@execute
                engine = synchronized(ListeningWorkGate.lock) {
                    if (current(token)) LiveCaptionNative.create(model.path, language, vad.path) else 0L
                }
                if (!current(token)) { release(); return@execute }
                check(engine != 0L)
                synchronized(lock) { if (current(token)) { state = "ready"; publish(token) } }
                schedule(token, language)
            } catch (error: Exception) { fail(token, error.message == "model_missing") }
            catch (_: LinkageError) { fail(token) }
        }
        true
    }

    fun offer(buffer: ByteBuffer, sampleRate: Int, channelCount: Int) {
        if (!accepting || sampleRate !in 8000..96000 || channelCount !in 1..2) return
        val length = buffer.remaining()
        val capacity = sampleRate * channelCount * 2 * BUFFER_SECONDS
        if (length !in 1..capacity || length % (channelCount * 2) != 0) return
        synchronized(lock) {
            if (!accepting) return
            if (rate != sampleRate || channels != channelCount || audio.size() + length > capacity) {
                audio.reset(); reset = true; rate = sampleRate; channels = channelCount
            }
            val copy = ByteArray(length); buffer.duplicate().get(copy); audio.write(copy)
        }
    }

    fun discontinuity() = synchronized(lock) { audio.reset(); reset = true }

    fun status(): String = report

    private fun current(token: Long) = synchronized(lock) { !closed && generation == token }

    private fun publish(token: Long, lines: JSONArray = JSONArray()) {
        report = JSONObject().put("state", state).put("generation", token).put("sequence", sequence).put("cues", lines).toString()
    }

    private fun schedule(token: Long, language: String) = synchronized(lock) {
        if (current(token)) worker.schedule({ recognize(token, language) }, 350, TimeUnit.MILLISECONDS)
    }

    private fun recognize(token: Long, language: String) {
        if (!current(token)) return
        try {
            val lines = synchronized(ListeningWorkGate.lock) {
                val batch = synchronized(lock) batch@{
                    if (!current(token) || audio.size() == 0) return@batch null
                    Pcm(audio.toByteArray(), rate, channels, reset).also { audio.reset(); reset = false }
                }
                batch?.let { JSONArray(LiveCaptionNative.recognize(engine, it.bytes, it.rate, it.channels, it.reset).decodeToString()) }
            }?.let { ListeningPolicy.live(it, language) }
            synchronized(lock) {
                if (current(token) && !lines.isNullOrEmpty()) {
                    sequence++; publish(token, JSONArray(lines.map { JSONObject().put("text", it) }))
                }
            }
            schedule(token, language)
        } catch (_: Exception) { fail(token) }
    }

    private companion object {
        /** Unread audio kept while a long sentence is recognized: at one second dense dialogue lost its sound.
         * live_captions_jni.cpp takes no more than this at once. */
        const val BUFFER_SECONDS = 3
    }

    private data class Pcm(val bytes: ByteArray, val rate: Int, val channels: Int, val reset: Boolean)

    private fun fail(token: Long, missing: Boolean = false) {
        release()
        synchronized(lock) { if (current(token)) { state = if (missing) "model_missing" else "listening_error"; audio.reset(); publish(token) } }
    }

    private fun release() {
        if (engine != 0L) LiveCaptionNative.destroy(engine)
        engine = 0
    }

    override fun close() = synchronized(lock) {
        closed = true; audio.reset(); state = "off"; publish(++generation)
        worker.execute { release() }
        worker.shutdown()
    }
}
