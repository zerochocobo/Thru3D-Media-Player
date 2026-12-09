package org.vrpassthroughplayer.plugin

import android.app.ActivityManager
import android.app.ApplicationExitInfo
import android.content.Context
import android.os.Build
import android.util.Log
import java.io.File
import java.io.InputStream
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.concurrent.Executors

/**
 * Keeps what a crash leaves behind, so a user only has to reopen the app and save the log: whether the
 * last session ended abnormally (its [CrashTrail] marker), the system's exit record and stack where
 * Android keeps one (API 30+, native tombstone on 31+), a Java exception, the last steps, and the crashed
 * process's own logcat, copied before newer lines push it out. A crash is also saved to Download once.
 * Everything stored is already redacted ([DiagnosticLogs.redact]).
 */
internal object CrashRecords {
    private const val TAG = "CrashRecords"
    private const val REPORT = "last_report.txt"
    private const val PENDING = "pending_save"
    private const val JAVA_CRASH = "java_crash.txt"
    private const val EXIT_SEEN = "exit_seen"
    private const val LOG_BYTES = 1536 * 1024
    /** The copy in Download keeps the newest part of the process log; Save log still carries all of it. */
    private const val DOWNLOAD_LOG_BYTES = 256 * 1024
    private const val PROCESS_LOG = "\n-- Log of the crashed process --\n"
    /** Godot's user:// marker of the QIYU sharp display's first seconds (qiyu_sxr_trial.gd); only that headset writes it. */
    private const val SXR_TRIAL = "qiyu_sxr_trial"
    private val worker = Executors.newSingleThreadExecutor { Thread(it, "CrashRecords").apply { isDaemon = true } }
    @Volatile private var started = false
    /** Settings > Diagnostic log: whether a crash is also written to Download (the report is kept either way). */
    @Volatile var saveToDownload = true

    fun directory(context: Context) = File(context.filesDir, "diagnostics/crash")

    /** As early as possible in the process: the crashed process's logcat is overwritten as this one logs. */
    @Synchronized fun start(context: Context) {
        if (started) return
        started = true
        val app = context.applicationContext
        val directory = directory(app).apply { mkdirs() }
        val pid = android.os.Process.myPid()
        val previous = runCatching { CrashTrail.open(File(directory, "trail.bin"), pid) }
            .onFailure { Log.w(TAG, "Step ring unavailable: ${it.javaClass.simpleName}") }.getOrNull()
        installHandler(directory, pid)
        CrashTrail.mark("app.start", "api=${Build.VERSION.SDK_INT}")
        // Read before Godot starts and takes the marker away.
        val sxrTrial = runCatching { File(app.filesDir, SXR_TRIAL).exists() }.getOrDefault(false)
        worker.execute {
            runCatching { analyze(app, directory, previous, sxrTrial) }
                .onFailure { Log.w(TAG, "Crash record failed: ${it.javaClass.simpleName}") }
        }
    }

    private fun installHandler(directory: File, pid: Int) {
        val previous = Thread.getDefaultUncaughtExceptionHandler()
        Thread.setDefaultUncaughtExceptionHandler { thread, error ->
            runCatching {
                CrashTrail.mark("java.crash", error.javaClass.simpleName)
                File(directory, JAVA_CRASH).writeText("pid=$pid\nthread=${thread.name}\ntime=${stamp(System.currentTimeMillis())}\n\n" +
                    error.stackTraceToString().take(64 * 1024))
            }
            if (previous != null) previous.uncaughtException(thread, error)
            else { android.os.Process.killProcess(pid); kotlin.system.exitProcess(10) }
        }
    }

    fun foreground(value: Boolean) = CrashTrail.foreground(value)
    fun cleanExit() { CrashTrail.mark("app.exit"); CrashTrail.cleanExit() }

    class Exit(val pid: Int, val process: String, val reason: Int, val status: Int, val importance: Int,
               val pssKb: Long, val rssKb: Long, val timestamp: Long, val description: String, val trace: () -> String?) {
        val name get() = REASONS.getOrElse(reason) { "REASON_$reason" }
        /**
         * What the user saw as a crash: a fault, or the system ending it while in front. Being ended from outside
         * (SIGKILL or SIGTERM, or the task removed as the user closes the app) is not a fault: closing from the
         * system menu can end the process before onDestroy marks the session clean.
         */
        fun crash(foreground: Boolean) = reason in setOf(4, 5, 6, 7, 9) || (foreground && reason in setOf(0, 2, 3, 12, 13) &&
            !(reason == 2 && status in KILL_SIGNALS) && !(reason == 13 && description.contains("remove task", ignoreCase = true)))
        fun summary() = "$name status=$status at ${stamp(timestamp)} process=$process pid=$pid importance=$importance " +
            "pss=${pssKb / 1024}MB rss=${rssKb / 1024}MB" + (if (description.isEmpty()) "" else " \"$description\"")
    }
    /** SIGKILL and SIGTERM end a process that did not fault; SIGSEGV and SIGABRT can show up as SIGNALED too. */
    private val KILL_SIGNALS = setOf(9, 15)
    private val REASONS = listOf("UNKNOWN", "EXIT_SELF", "SIGNALED", "LOW_MEMORY", "CRASH", "CRASH_NATIVE", "ANR",
        "INITIALIZATION_FAILURE", "PERMISSION_CHANGE", "EXCESSIVE_RESOURCE_USAGE", "USER_REQUESTED", "USER_STOPPED",
        "DEPENDENCY_DIED", "OTHER", "FREEZER", "PACKAGE_STATE_CHANGE", "PACKAGE_UPDATED")

    /** Exit records Android added since the last launch (none below API 30). */
    private fun exits(context: Context, directory: File): List<Exit> {
        if (Build.VERSION.SDK_INT < 30) return emptyList()
        val manager = context.getSystemService(ActivityManager::class.java) ?: return emptyList()
        val seenFile = File(directory, EXIT_SEEN)
        val seen = runCatching { seenFile.readText().trim().toLong() }.getOrDefault(0L)
        val list = manager.getHistoricalProcessExitReasons(context.packageName, 0, 8).filter { it.timestamp > seen }
        if (list.isNotEmpty()) seenFile.writeText(list.maxOf { it.timestamp }.toString())
        return list.map { info ->
            Exit(info.pid, info.processName.orEmpty(), info.reason, info.status, info.importance, info.pss, info.rss,
                info.timestamp, info.description.orEmpty()) { trace(info) }
        }
    }

    private fun trace(info: ApplicationExitInfo): String? {
        val bytes = runCatching { info.traceInputStream?.use { read(it, 8 * 1024 * 1024) } }.getOrNull() ?: return null
        return when (info.reason) {
            ApplicationExitInfo.REASON_CRASH_NATIVE -> runCatching { NativeTombstone.describe(bytes) }
                .getOrElse { "Tombstone present but unreadable (${bytes.size} bytes)" }
            ApplicationExitInfo.REASON_ANR -> String(bytes, Charsets.UTF_8).take(256 * 1024)
            else -> null
        }
    }

    private fun read(input: InputStream, limit: Int): ByteArray {
        val out = java.io.ByteArrayOutputStream()
        val buffer = ByteArray(64 * 1024)
        while (out.size() < limit) {
            val count = input.read(buffer, 0, minOf(buffer.size, limit - out.size()))
            if (count < 0) break
            out.write(buffer, 0, count)
        }
        return out.toByteArray()
    }

    private fun analyze(context: Context, directory: File, previous: CrashTrail.Session?, sxrTrial: Boolean) {
        val exits = exits(context, directory)
        val javaFile = File(directory, JAVA_CRASH)
        val java = if (previous == null) null else runCatching { javaFile.readText() }.getOrNull()?.takeIf { it.startsWith("pid=${previous.pid}\n") }
        javaFile.delete()
        if (previous == null || previous.clean) return
        val main = exits.firstOrNull { it.pid == previous.pid }
        val crashed = decide(java != null, main?.let { it.crash(previous.foreground) }, previous.foreground, sxrTrial)
        if (!crashed) {
            // Unclean but not a crash: the step ring keeps why, so a saved log still tells the two apart.
            CrashTrail.mark("exit.previous", (main?.let { "${it.name} status=${it.status} \"${it.description.take(60)}\"" } ?: "no record") +
                " front=${previous.foreground}")
            return
        }
        CrashTrail.mark("crash.found", main?.name ?: if (java != null) "JAVA" else if (sxrTrial) "SXR_TRIAL" else "UNCLEAN")
        // Copy the crashed process's lines first; this process is filling the same ring buffer.
        val processLog = runCatching { DiagnosticLogs.logcat(previous.pid, "-t", "30000") }.getOrDefault("")
        val crashBuffer = runCatching { DiagnosticLogs.logcat(null, "-b", "crash", "-t", "400") }.getOrDefault("")
        val report = DiagnosticLogs.redact(compose(previous, exits, main, java, processLog, crashBuffer, sxrTrial))
        val file = File(directory, REPORT)
        val temporary = File(directory, "$REPORT.tmp")
        temporary.writeText(report)
        if (!temporary.renameTo(file)) { file.delete(); temporary.renameTo(file) }
        File(directory, PENDING).writeText(System.currentTimeMillis().toString())
    }

    /**
     * A Java exception or a crash-like exit record decides; without a record, an unclean exit while in front. A death in
     * the QIYU sharp display's first seconds always counts: the player may turn that display off after it.
     */
    fun decide(java: Boolean, exitSaysCrash: Boolean?, foreground: Boolean, sxrTrial: Boolean = false) =
        java || sxrTrial || (exitSaysCrash ?: foreground)

    private fun compose(previous: CrashTrail.Session, exits: List<Exit>, main: Exit?, java: String?, processLog: String, crashBuffer: String,
                        sxrTrial: Boolean) = buildString {
        append("== Last abnormal exit ==\n")
        append("Session started ").append(stamp(previous.startedMs)).append(", pid ").append(previous.pid)
            .append(", in front: ").append(if (previous.foreground) "yes" else "no").append("; recorded ").append(stamp(System.currentTimeMillis())).append('\n')
        if (sxrTrial) append("Ended during the QIYU sharp display's first seconds\n")
        append("Exit: ").append(main?.summary() ?: if (Build.VERSION.SDK_INT < 30) "no system record below Android 11" else "no system record").append('\n')
        exits.filter { it !== main }.forEach { append("Other exit: ").append(it.summary()).append('\n') }
        val stack = main?.trace?.invoke()
        append("System stack: ").append(when {
            stack != null -> "retained"
            java != null -> "Java exception below"
            crashBuffer.contains("pid: ${previous.pid},") && crashBuffer.contains("backtrace:") -> "native backtrace in the crash buffer below"
            Build.VERSION.SDK_INT < 30 -> "unavailable below Android 11; see the process log below"
            main?.reason == 5 && Build.VERSION.SDK_INT < 31 -> "native stacks need Android 12; see the process log below"
            else -> "not retained by the system; see the steps and process log below"
        }).append('\n')
        if (java != null) append("\n-- Java exception --\n").append(java).append('\n')
        if (stack != null) append(if (main?.reason == 6) "\n-- ANR trace --\n" else "\n-- Native crash --\n").append(stack).append('\n')
        append("\n-- Last steps (newest last) --\n")
        if (previous.lines.isEmpty()) append("(none)\n") else previous.lines.takeLast(160).forEach { append(it).append('\n') }
        append("\n-- Crash buffer --\n").append(crashBuffer.ifBlank { "(empty)\n" })
        append(PROCESS_LOG)
        val log = DiagnosticLogs.condense(processLog)
        append(if (log.isBlank()) "(no longer in the system log)\n" else if (log.length > LOG_BYTES) "…\n" + log.takeLast(LOG_BYTES) else log)
    }

    /** Once privacy is known: a pending crash report goes to Download unless nothing may be recorded. */
    fun privacyReady(context: Context, mode: String, saved: (String) -> Unit) {
        val app = context.applicationContext
        worker.execute {
            val directory = directory(app)
            val pending = File(directory, PENDING)
            if (!pending.exists()) return@execute
            pending.delete()
            if (mode == "none" || !saveToDownload) return@execute
            runCatching {
                val report = forDownload(File(directory, REPORT).readText())
                val name = "thru3d-crash-" + SimpleDateFormat("yyyyMMdd-HHmmss", Locale.US).format(Date()) + ".txt"
                saved(DiagnosticLogs.save(app, DiagnosticLogs.crashFile(app, report), name))
            }.onFailure { Log.w(TAG, "Crash report not saved: ${it.javaClass.simpleName}") }
        }
    }

    /** The report as saved to Download: only the newest part of the crashed process's log. */
    internal fun forDownload(report: String, limit: Int = DOWNLOAD_LOG_BYTES): String {
        val at = report.lastIndexOf(PROCESS_LOG)
        if (at < 0) return report
        val log = report.substring(at + PROCESS_LOG.length)
        if (log.length <= limit) return report
        return report.substring(0, at + PROCESS_LOG.length) + "… (earlier lines: Settings > Diagnostic log > Save log)\n" + log.takeLast(limit)
    }

    /** The last crash report (kept until a newer crash) and this session's steps, for the saved log. */
    fun exportSection(context: Context): String = buildString {
        val report = File(directory(context), REPORT)
        if (report.isFile) append(runCatching { report.readText() }.getOrDefault("== Last abnormal exit ==\n(unreadable)\n"))
        else append("== Last abnormal exit ==\nNone recorded\n")
        append("\n== Steps this session (newest last) ==\n")
        CrashTrail.current().takeLast(120).forEach { append(it).append('\n') }
    }

    /** Clearing playback records also drops the stored report (its logs may describe that playback). */
    fun clear(context: Context) {
        val directory = directory(context)
        worker.execute { listOf(REPORT, "$REPORT.tmp", PENDING, JAVA_CRASH).forEach { File(directory, it).delete() } }
    }

    private fun stamp(ms: Long) = SimpleDateFormat("yyyy-MM-dd HH:mm:ss", Locale.US).format(Date(ms))
}
