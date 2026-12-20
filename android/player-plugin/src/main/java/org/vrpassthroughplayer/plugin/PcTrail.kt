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
