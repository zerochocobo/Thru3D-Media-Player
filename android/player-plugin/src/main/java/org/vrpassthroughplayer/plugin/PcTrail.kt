package org.vrpassthroughplayer.plugin

import java.io.File
import java.nio.file.Files
import java.nio.file.StandardCopyOption
import java.text.SimpleDateFormat
import java.util.Locale

/** A bounded history for the PC control channel. Do not pass URLs, host data, PINs or exception messages. */
internal class PcTrail(private val enabled: () -> Boolean = { PlaybackPrivacy.diagnostics }) {
    private val lines = ArrayDeque<String>()
    private val clock = SimpleDateFormat("MM-dd HH:mm:ss.SSS", Locale.US)
    private var loaded = false
    private var revision = 0

    // Read and checkpoint on the serial connection worker. Export can also see an in-flight request.
    private fun load(dir: File) {
        if (loaded) return
        loaded = true
        runCatching {
            val file = File(dir, FILE)
            if (file.length() in 1L..65536L) lines.addAll(file.readLines().takeLast(LIMIT))
        }
    }

    @Synchronized fun begin(dir: File, epoch: Int, operation: String): Attempt? {
        if (!enabled()) return null
        load(dir)
        val op = when (operation) {
            "scan", "probe", "pair", "repair", "forget", "start", "stop", "quit" -> operation
            else -> "other"
        }
        return Attempt(epoch, revision).also { it.note("begin op=$op") }
    }

    inner class Attempt(private val epoch: Int, private val version: Int) {
        private val start = System.nanoTime()
        private var lastStats: IntArray? = null
        private var sampleMs = 0L
        private var loggedMs = 0L
        private var audioState = ""

        // Called from serialized playing polls. Keep counters only, never PCM or device details.
        fun audio(stats: IntArray, nowMs: Long = (System.nanoTime() - start) / 1_000_000) {
            if (stats.size < 17) return
            val old = lastStats
            val duration = nowMs - sampleMs
            if (old != null && duration < 3000) return
            lastStats = stats
            sampleMs = nowMs
            if (old == null) return
            // PcNative.stats: written packets, RTP bytes, decoded packets, nonzero packets,
            // failed output attempts and last AAudio error. Subtraction handles counter wrap.
            val rx = stats[11] - old[11]
            val decoded = stats[13] - old[13]
            val nonzero = stats[14] - old[14]
            val written = stats[2] - old[2]
            val state = when {
                rx == 0 -> "no_data"
                decoded == 0 -> "no_decode"
                written == 0 -> "no_write"
                nonzero == 0 -> "silent"
                else -> "writing"
            }
            if (state == audioState && stats[15] == old[15] && nowMs - loggedMs < 60000) return
            audioState = state
            loggedMs = nowMs
            note("audio state=$state ms=$duration bytes=$rx decoded=$decoded nonzero=$nonzero " +
                "written=$written failures=${stats[15]} last_error=${stats[16]}")
        }

        fun note(detail: String) = synchronized(this@PcTrail) {
            if (version != revision || !enabled()) return@synchronized
            val elapsed = (System.nanoTime() - start) / 1_000_000
            val time = clock.format(System.currentTimeMillis())
            lines.addLast("$time epoch=$epoch +${elapsed}ms " + detail.take(192))
            while (lines.size > LIMIT) lines.removeFirst()
        }

        fun checkpoint(dir: File) = synchronized(this@PcTrail) {
            if (version != revision || !enabled()) return@synchronized
            // A full disk must not prevent pairing or replace the previous log with a partial file.
            runCatching {
                val tmp = File(dir, "$FILE.new")
                tmp.writeText(lines.joinToString("\n"))
                Files.move(tmp.toPath(), File(dir,FILE).toPath(),
                    StandardCopyOption.REPLACE_EXISTING, StandardCopyOption.ATOMIC_MOVE)
            }
            Unit
        }
    }

    @Synchronized fun section(dir: File): String {
        if (!enabled()) return ""
        load(dir)
        if (lines.isEmpty()) return ""
        return lines.joinToString("\n", "== PC connections (oldest first) ==\n", "\n")
    }

    @Synchronized fun clear(dir: File) {
        revision++
        lines.clear()
        loaded = true
        File(dir,FILE).delete()
        File(dir,"$FILE.new").delete()
    }

    companion object {
        val shared = PcTrail()
        private const val FILE = "pc-diagnostics.log"
        private const val LIMIT = 192
    }
}
