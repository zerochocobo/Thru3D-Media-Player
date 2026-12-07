package org.vrpassthroughplayer.plugin

import java.net.URI
import java.text.SimpleDateFormat
import java.util.ArrayDeque
import java.util.Date
import java.util.Locale

/**
 * What cast senders did this session, for the diagnostic log. Kept apart from logcat, whose ring buffer
 * had already dropped the whole attempt in a "connected but no picture" report (6B98PEKM).
 *
 * Senders are numbered instead of named. Never pass a media address, title, PIN, key or device name.
 */
internal class CastTrail(private val now: () -> Long = System::currentTimeMillis) {
    private class Line(val first: Long, val text: String) { var last = first; var count = 1 }
    private class Sender(val first: Long) { var last = first; var agent = ""; val counts = sortedMapOf<String, Int>() }
    private val lines = ArrayDeque<Line>()
    private val senders = LinkedHashMap<String, Sender>()
    /** The mirror's state at the moment the log is taken, empty when there is none. */
    @Volatile var live: () -> String = { "" }

    /** [repeats]: a sender that retries alternates a few messages; count them instead of pushing the rest out. */
    @Synchronized fun add(text: String, repeats: Boolean = false) {
        val at = now()
        lines.descendingIterator().asSequence().take(if (repeats) MERGE else 1).firstOrNull { it.text == text }?.let { it.count++; it.last = at; return }
        lines.addLast(Line(at, text))
        while (lines.size > LINES) lines.removeFirst()
    }

    /** Traffic that repeats by itself (searches, descriptions, status polls): counted, never listed. */
    @Synchronized fun seen(peer: String, kind: String, agent: String? = null) {
        val sender = sender(peer) ?: return
        sender.last = now()
        sender.counts[kind] = (sender.counts[kind] ?: 0) + 1
        if (!agent.isNullOrEmpty()) sender.agent = agent
    }

    @Synchronized fun from(peer: String, text: String, repeats: Boolean = false) {
        val known = sender(peer)
        known?.last = now()
        add("dlna sender ${if (known == null) "?" else senders.keys.indexOf(peer) + 1}: $text", repeats)
    }

    private fun sender(peer: String): Sender? =
        senders[peer] ?: if (senders.size >= SENDERS) null else Sender(now()).also { senders[peer] = it }

    fun section(): String {
        val state = runCatching(live).getOrDefault("")
        return synchronized(this) { buildString {
            append("== Casting (this session, oldest first) ==\n")
            if (lines.isEmpty() && senders.isEmpty()) { append("(cast reception was not turned on)\n"); return@buildString }
            senders.values.forEachIndexed { index, it ->
                append("dlna sender ${index + 1}: ").append(it.counts.entries.joinToString(" ") { (kind, count) -> "$kind=$count" }.ifEmpty { "-" })
                append(" first=").append(clock(it.first)).append(" last=").append(clock(it.last))
                if (it.agent.isNotEmpty()) append(" agent=").append(it.agent)
                append('\n')
            }
            lines.forEach {
                append(clock(it.first)).append(' ').append(it.text)
                if (it.count > 1) append(" (").append(it.count).append(" times, last ").append(clock(it.last)).append(')')
                append('\n')
            }
            if (state.isNotEmpty()) append("now ").append(state).append('\n')
        } }
    }

    private fun clock(ms: Long) = SimpleDateFormat("HH:mm:ss.SSS", Locale.US).format(Date(ms))

    companion object {
        val shared = CastTrail()
        private const val LINES = 200
        private const val SENDERS = 32
        private const val MERGE = 8

        /** Printable ASCII only, bounded: these words come from the sender. */
        fun plain(text: String?, limit: Int = 96): String = text.orEmpty().filter { it in ' '..'~' }.trim().take(limit)

        /** What kind of address a sender offered, without the address: scheme, where its host is, extension. */
        fun shape(uri: String): String {
            if (uri.isBlank()) return "address=empty"
            val parsed = runCatching { URI(uri) }.getOrNull() ?: return "address=unreadable length=${uri.length}"
            val host = parsed.host.orEmpty().lowercase().removeSurrounding("[", "]").trimEnd('.')
            val where = when {
                host.isEmpty() -> "none"
                host == "localhost" || host == "0.0.0.0" || host == "::1" || host.startsWith("127.") -> "loopback"
                Regex("(10|192\\.168|172\\.(1[6-9]|2\\d|3[01]))\\..*").matches(host) || host.endsWith(".local") -> "lan"
                else -> "internet"
            }
            val scheme = parsed.scheme.orEmpty().lowercase().takeIf { Regex("[a-z][a-z0-9+.-]{0,15}").matches(it) } ?: "none"
            val extension = parsed.path.orEmpty().substringAfterLast('/').substringAfterLast('.', "").lowercase()
                .takeIf { Regex("[a-z0-9]{1,5}").matches(it) } ?: "none"
            return "address=$scheme host=$where ext=$extension length=${uri.length}"
        }
    }
}
