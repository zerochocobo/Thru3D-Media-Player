package org.vrpassthroughplayer.plugin

import org.json.JSONObject
import java.io.Closeable
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit

/** Metadata from PlaybackInfo, retained independently of MPV and proxy/STRM URLs.
 * [activity] is Stash's: what its server keeps of a viewing (see StashClient.watched). */
internal data class MediaServerPlaybackContext(val itemId: String, val mediaSourceId: String, val playSessionId: String,
    val audioStreams: Set<Int> = emptySet(), val subtitleStreams: Set<Int> = emptySet(), val activity: JSONObject? = null)

/** How a server is told about a viewing: a request of its own for each event, or Stash's three figures. */
internal fun reportPlayback(account: MediaServerAccount, http: MediaServerHttp, path: String, body: JSONObject) {
    if (account.provider == "stash") StashClient(account, http).watched(body)
    else http.bytes(account.endpoint(path), 65536, body)
}

internal data class MediaServerPlaybackState(val positionMs: Long, val paused: Boolean, val canSeek: Boolean,
    val muted: Boolean = false, val volume: Int = 100, val audio: Int? = null, val subtitle: Int? = null,
    val speed: Double = 1.0, val seek: Long = 0, val audioChoice: String = "", val subtitleChoice: String = "") {
    fun event(previous: MediaServerPlaybackState?): String = when {
        previous == null -> "TimeUpdate"
        paused != previous.paused -> if (paused) "Pause" else "Unpause"
        audio != previous.audio || audioChoice != previous.audioChoice -> "AudioTrackChange"
        subtitle != previous.subtitle || subtitleChoice != previous.subtitleChoice -> "SubtitleTrackChange"
        volume != previous.volume || muted != previous.muted -> "VolumeChange"
        speed != previous.speed -> "PlaybackRateChange"
        else -> "TimeUpdate" // A confirmed seek is a position update, not an undocumented EventName.
    }
    fun changed(previous: MediaServerPlaybackState?) = previous == null ||
        copy(positionMs = previous.positionMs) != previous
}

/** One bounded, ordered writer. Playback/render threads never wait for the server.
 * Only the newest pending progress survives slow IO; a stopped slot cannot accept more state.
 */
internal class MediaServerPlaybackReporter(
    private val allowed: () -> Boolean = { PlaybackPrivacy.networkHistory },
    private val clock: () -> Long = { System.nanoTime() / 1_000_000 },
    private val send: (MediaServerAccount, String, JSONObject) -> Unit = { account, path, body ->
        MediaServerHttp(account, 5000, 5000).use { reportPlayback(account, it, path, body) }
    },
    /** For exported logs: provider, action and a fixed word or status. Never an address, title, item or key. */
    private val log: (String) -> Unit = {},
) : Closeable {
    private class Slot(val token: String, val account: MediaServerAccount, val context: MediaServerPlaybackContext,
        var latest: MediaServerPlaybackState) {
        var startAttempted = false
        var sent: MediaServerPlaybackState? = null
        var lastReportAt = 0L
        var playedMs = 0L
        var terminal = false
    }
    private val worker = Executors.newSingleThreadExecutor { Thread(it, "Thru3DPlaybackReports").apply { isDaemon = true } }
    private val slots = LinkedHashMap<String, Slot>()
    private var current: Slot? = null
    private var retiredToken = ""
    private var lastToken = 0L
    private var scheduled = false
    private var closed = false
    /** The server a final "Stopped" is on its way to. */
    private var stopping = ""
    /** The viewing whose stream was given up for its own reopening (see yieldStream). */
    private var yielded = ""
    private var intervalMs = 10000L
    /** By server: the last outcome, how many reports in a row failed, and the lines written about it. */
    private class Outcome { var last = ""; var failed = 0; var lines = 0 }
    private val outcomes = HashMap<String, Outcome>()

    @Synchronized fun setIntervalMs(value: Int) {
        if (closed) return
        val normalized = ((value.coerceIn(500, 20000) + 250) / 500 * 500).toLong()
        if (intervalMs == normalized) return
        intervalMs = normalized
        schedule()
    }

    /** For a viewing that is not the immersive player's: newer than all before it, older than that player's next. */
    @Synchronized fun nextToken() = (lastToken + 1).toString()

    @Synchronized fun observe(token: String, account: MediaServerAccount, context: MediaServerPlaybackContext, state: MediaServerPlaybackState) {
        val sequence = token.toLongOrNull()?.takeIf { it > 0 } ?: return
        if (closed || token == retiredToken || account.provider !in REPORTED) return
        if (current?.token != token) {
            if (slots[token]?.terminal == true) return // Its stop is still waiting to go out.
            if (sequence <= lastToken && token != yielded) return
            lastToken = maxOf(lastToken, sequence)
            yielded = ""
            current?.let { it.terminal = true }
            current = null
            // Refuse a new session rather than accumulating unbounded history during an outage.
            if (slots.size >= 16 || !allowed()) {
                note(account, "Playing", if (allowed()) "backlog" else "history_off")
                retiredToken = token; schedule(); return
            }
            val slot = Slot(token, account, context, state)
            slots[token] = slot; current = slot
        }
        val slot = current ?: return
        if (slot.terminal || slot.account != account) return
        if (!allowed()) { stop(token); return }
        slot.latest = state.copy(positionMs = state.positionMs.coerceIn(0, Long.MAX_VALUE / 10000),
            volume = state.volume.coerceIn(0, 100),
            audio = state.audio?.takeIf { it == -1 || it in slot.context.audioStreams },
            subtitle = state.subtitle?.takeIf { it == -1 || it in slot.context.subtitleStreams },
            speed = state.speed.takeIf { it.isFinite() && it in 0.1..8.0 } ?: 1.0)
        schedule()
    }
    @Synchronized fun stop(token: String) {
        if (closed) return
        lastToken = maxOf(lastToken, token.toLongOrNull() ?: 0)
        slots[token]?.terminal = true
        if (current?.token == token) current = null
        retiredToken = token
        schedule()
    }
    @Synchronized fun privacyChanged() {
        if (closed) return
        if (!allowed()) current?.let { stop(it.token) }
    }
    @Synchronized fun pause() {
        if (closed) return
        current?.let { it.latest = it.latest.copy(paused = true) }
        schedule()
    }
    @Synchronized fun invalidate(server: String) {
        if (closed) return
        slots.values.filter { it.account.id == server }.forEach { it.terminal = true }
        current?.takeIf { it.account.id == server }?.let { retiredToken = it.token; current = null }
        schedule()
    }
    /**
     * Waits until [server] has been told of every stop, at most [timeoutMs]: a film opened right after another
     * was closed must not count as a second one. A failed report ends the wait as an answered one does.
     */
    fun awaitStopped(server: String, timeoutMs: Long): Boolean {
        val deadline = System.nanoTime() + timeoutMs * 1_000_000
        synchronized(this) {
            while (!closed && (stopping == server || slots.values.any { it.terminal && it.startAttempted && it.account.id == server })) {
                val left = (deadline - System.nanoTime()) / 1_000_000
                if (left <= 0) return false
                @Suppress("PLATFORM_CLASS_MAPPED_TO_KOTLIN") (this as java.lang.Object).wait(left)
            }
        }
        return true
    }
    /**
     * MYXG3UVD, 5BEM9VK6: turning 2D to 3D on opens the same film again inside one viewing, so the server is not
     * told of a stop and still counts it as playing. Where that stream stands in the way, end it: the next state
     * starts a new one under the same token.
     */
    @Synchronized fun yieldStream(server: String) {
        val slot = current?.takeIf { !closed && it.account.id == server } ?: return
        slot.terminal = true; current = null
        yielded = slot.token
        schedule()
    }
    private fun schedule() {
        if (scheduled || slots.isEmpty()) return
        scheduled = true
        worker.execute(::drain)
    }
    private data class Report(val slot: Slot, val state: MediaServerPlaybackState, val action: String)
    private fun stopped(slot: Slot): Report { stopping = slot.account.id; return Report(slot, slot.latest, "Stopped") } // Under the lock.
    @Synchronized private fun next(): Report? {
        val iterator = slots.values.iterator()
        while (iterator.hasNext()) {
            val slot = iterator.next()
            if (slot.terminal) {
                iterator.remove()
                if (slot.startAttempted) return stopped(slot)
                continue // Cancelled before its first request: no fabricated start/stop pair.
            }
            if (!allowed()) {
                slot.terminal = true; retiredToken = slot.token; current = null
                iterator.remove()
                if (slot.startAttempted) return stopped(slot)
                continue
            }
            if (!slot.startAttempted) {
                // A lost response must not cause a duplicate Started and increment PlayCount twice.
                slot.startAttempted = true
                return Report(slot, slot.latest, "Playing")
            }
            if (slot.latest.changed(slot.sent) || clock() - slot.lastReportAt >= intervalMs) return Report(slot, slot.latest, "Progress")
        }
        scheduled = false
        return null
    }
    private fun drain() {
        while (true) {
            val report = next() ?: return
            val slot = report.slot; val state = report.state
            val path = if (report.action == "Playing") "Sessions/Playing" else "Sessions/Playing/${report.action}"
            // Pin the attempted snapshot before IO so failures cannot spin or grow a retry queue.
            var played = 0L
            val previous = synchronized(this) {
                val now = clock()
                // A process that was held still has not been playing meanwhile.
                if (slot.sent?.paused == false) played = (now - slot.lastReportAt).coerceIn(0, intervalMs * 2)
                slot.playedMs += played
                slot.sent.also { slot.sent = state; slot.lastReportAt = now }
            }
            val error = runCatching {
                send(slot.account, path, slot.context.activity?.let { watched(slot, state, report.action, it, played) } ?: body(slot, state, report.action, previous))
            }.exceptionOrNull()
            note(slot.account, report.action, outcome(error))
            if (report.action == "Stopped") synchronized(this) {
                stopping = ""
                @Suppress("PLATFORM_CLASS_MAPPED_TO_KOTLIN") (this as java.lang.Object).notifyAll()
            }
        }
    }
    private fun outcome(error: Throwable?): String = when {
        error == null -> "ok"
        error !is MediaServerFailure -> "failed"
        error.httpStatus in 100..599 -> "http_${error.httpStatus}"
        else -> MediaServerConnectTrace.transportCategory(error.transportError).lowercase().ifEmpty { "failed" }
    }
    /** "My progress does not reach the server": says so when it starts, changes and ends. In between only the
     * 10th, 100th... failure in a row, as a server that cannot be reached is asked again every few seconds. */
    @Synchronized private fun note(account: MediaServerAccount, action: String, result: String) {
        val seen = outcomes.getOrPut(account.id) { Outcome() }
        val before = seen.failed
        seen.failed = if (result == "ok" || result == "history_off") 0 else before + 1
        val worth = result != seen.last || seen.failed in setOf(10, 100, 1000)
        seen.last = result
        if (!worth || seen.lines >= 40) return
        seen.lines++
        runCatching { log("media_server_report provider=${account.provider} action=$action result=$result failed=${maxOf(before, seen.failed)}") }
    }
    private fun watched(slot: Slot, state: MediaServerPlaybackState, action: String, rule: JSONObject, played: Long): JSONObject =
        JSONObject().put("ItemId", slot.context.itemId).put("PositionTicks", state.positionMs * 10000).put("Activity", rule)
            .put("PlayedMs", played).put("PlayedTotalMs", slot.playedMs).put("Last", action == "Stopped")
    private fun body(slot: Slot, state: MediaServerPlaybackState, action: String, previous: MediaServerPlaybackState?): JSONObject {
        val result = JSONObject().put("ItemId", slot.context.itemId).put("MediaSourceId", slot.context.mediaSourceId)
            .put("PlaySessionId", slot.context.playSessionId).put("PositionTicks", state.positionMs * 10000)
        if (action != "Stopped" || slot.account.provider == "emby") {
            result.put("CanSeek", state.canSeek).put("IsPaused", state.paused).put("IsMuted", state.muted)
                .put("VolumeLevel", state.volume).put("PlayMethod", "DirectPlay")
            state.audio?.let { result.put("AudioStreamIndex", it) }
            state.subtitle?.let { result.put("SubtitleStreamIndex", it) }
            if (slot.account.provider == "emby") result.put("PlaybackRate", state.speed).put("QueueableMediaTypes", org.json.JSONArray().put("Video"))
        }
        if (action == "Progress" && slot.account.provider == "emby") result.put("EventName", state.event(previous))
        return result
    }
    @Synchronized override fun close() {
        if (closed) return
        closed = true
        slots.values.forEach { it.terminal = true }; current = null
        schedule()
        worker.shutdown() // Allow the already queued final Stop, without blocking app shutdown.
    }
    internal fun awaitIdle() { worker.submit {}.get(20, TimeUnit.SECONDS) }
    companion object {
        /** Servers that keep what was watched here. */
        private val REPORTED = setOf("emby", "jellyfin", "stash")
    }
}
