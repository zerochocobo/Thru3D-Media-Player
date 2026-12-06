package org.vrpassthroughplayer.plugin

import android.os.Build
import java.util.concurrent.Executors

/**
 * PICO OS 6 (Space Pro) can enhance video inside the system decoder, switched on in the system for all
 * apps and per app. Each decoder configure logs the decision (MediaPostProcPolicy) in this process,
 * with reason global_features_disabled, app_features_disabled or, for large sources (4480 px wide and
 * up in logs from 2026-12), unsupported_resolution. Users reported a much sharper picture with it on
 * (2026-12-06), so the diagnostic log has to say whether a video went through it. PICO's main log rolls
 * over within minutes of playback: the decisions are read after each video's first frame and kept here.
 * Other headsets log no such line and nothing is read there.
 */
internal object SystemVideoPostProcessing {
    private const val KEEP = 24
    internal var enabled = Build.MANUFACTURER.equals("PICO", ignoreCase = true)
    /** This process's decisions still in the log. */
    internal var logcat: () -> String = {
        val args = listOf("logcat", "-d", "-v", "threadtime", "--pid=${android.os.Process.myPid()}", "-t", "400", "MediaPostProcPolicy:V", "*:S")
        val process = ProcessBuilder(args).redirectErrorStream(true).start()
        process.inputStream.bufferedReader().readText().also { process.waitFor() }
    }
    private val reader = Executors.newSingleThreadExecutor { Thread(it, "SystemPostProc").apply { isDaemon = true } }
    private val kept = LinkedHashSet<String>()
    private val line = Regex("""^(\d\d-\d\d \d\d:\d\d:\d\d)\.\d+ +\d+ +\d+ [VDIWEF] MediaPostProcPolicy\s*: (.+)$""")
    // The app's own identity says nothing; component, mime, size, fps, allowed, frcInterp and reason stay.
    private val identity = Regex("""\b(?:package|uid|pid)=\S+ ?""")

    /** Reads the decisions still in the log; call after a video's first frame. */
    fun capture() {
        if (!enabled) return
        reader.execute { runCatching { keep(logcat()) } }
    }

    @Synchronized internal fun keep(log: String) {
        decisions(log).forEach { kept.remove(it); kept.add(it) }
        while (kept.size > KEEP) kept.remove(kept.first())
    }

    /** "MM-dd HH:mm:ss decision" rows of [log], oldest first. */
    internal fun decisions(log: String): List<String> = log.lineSequence().mapNotNull { row ->
        val match = line.matchEntire(row.trimEnd()) ?: return@mapNotNull null
        val text = match.groupValues[2].replace(identity, "").filter { it.code in 32..126 }.trim().take(240)
        "${match.groupValues[1]} $text"
    }.toList()

    /** The diagnostic log section: what was kept plus what the log still holds; empty off PICO. */
    fun section(): String {
        if (!enabled) return ""
        val fresh = runCatching { decisions(logcat()) }.getOrDefault(emptyList())
        val rows = synchronized(this) { LinkedHashSet(kept).apply { fresh.forEach { remove(it); add(it) } }.toList() }.sorted()
        return "== PICO system video enhancement (MediaPostProcPolicy, oldest first) ==\n" +
            "reason: global_features_disabled = system switch off; app_features_disabled = off for this app; " +
            "unsupported_resolution = source too large\n" +
            (if (rows.isEmpty()) "(no decision recorded)\n" else rows.takeLast(KEEP).joinToString("\n", postfix = "\n"))
    }
}
