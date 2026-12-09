package org.vrpassthroughplayer.plugin

import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.ByteArrayOutputStream
import java.io.File
import java.nio.file.Files

class CrashRecordsTest {
    private val directory: File = Files.createTempDirectory("crash-trail").toFile()

    @After fun cleanUp() { CrashTrail.detach(); directory.deleteRecursively() }

    @Test fun trailSurvivesIntoTheNextSessionAndWraps() {
        val file = File(directory, "trail.bin")
        assertNull(CrashTrail.open(file, pid = 100, nowMs = 1_000))
        repeat(CrashTrail.SLOTS + 5) { CrashTrail.mark("photo.decode", "idx=$it") }
        CrashTrail.mark("photo.texture", "x".repeat(400))
        CrashTrail.detach() // the process dies without a clean exit
        val previous = CrashTrail.open(file, pid = 200, nowMs = 2_000)!!
        assertEquals(100, previous.pid); assertEquals(1_000, previous.startedMs)
        assertFalse(previous.clean); assertTrue(previous.foreground)
        assertEquals(CrashTrail.SLOTS, previous.lines.size)
        assertTrue(previous.lines.first(), previous.lines.first().endsWith("photo.decode idx=6"))
        assertTrue(previous.lines.last().contains("photo.texture xxx"))
        // The new session starts empty.
        assertTrue(CrashTrail.current().isEmpty())
    }

    @Test fun cleanExitAndBackgroundAreRemembered() {
        val file = File(directory, "trail.bin")
        CrashTrail.open(file, pid = 1)
        CrashTrail.foreground(false); CrashTrail.cleanExit()
        CrashTrail.detach()
        val previous = CrashTrail.open(file, pid = 2)!!
        assertTrue(previous.clean); assertFalse(previous.foreground)
    }

    @Test fun pauseAndResumeAreStepsSoAResumeCrashCanBeTimed() {
        val file = File(directory, "trail.bin")
        CrashTrail.open(file, pid = 1)
        CrashTrail.foreground(false); CrashTrail.foreground(true)
        CrashTrail.mark("gl.resume_draw", "held=3")
        CrashTrail.detach() // dies right after coming back
        val previous = CrashTrail.open(file, pid = 2)!!
        assertTrue(previous.foreground); assertFalse(previous.clean)
        assertEquals(listOf("app.pause", "app.resume", "gl.resume_draw held=3"),
            previous.lines.map { it.substringAfter("] ") })
    }

    @Test fun exportedBetaStepsSurviveUnrelatedActivityAndStayBounded() {
        assertTrue(DiagnosticLogs.webBetaSection().contains("(none recorded)"))
        CrashTrail.open(File(directory, "trail.bin"), pid = 1)
        repeat(70) { CrashTrail.mark("web_beta.resolve", "id=$it") }
        CrashTrail.mark("web_beta.resolve_failed", "id=69 code=browser_format_unsupported cookie=private_value")
        repeat(CrashTrail.SLOTS + 1) { CrashTrail.mark("photo.decode", "idx=$it") }

        assertFalse(CrashTrail.current().any { "web_beta." in it })
        val lines = DiagnosticLogs.webBetaSection().lineSequence().filter { "web_beta." in it }.toList()
        assertEquals(64, lines.size)
        assertTrue(lines.first().endsWith("web_beta.resolve id=7"))
        assertTrue(lines.last().endsWith("code=browser_format_unsupported cookie=***"))
        assertFalse(lines.any { "private_value" in it })
    }

    @Test fun webStepsReachTheBrowserSectionMasked() {
        WebBrowserTrail.clear()
        assertTrue(DiagnosticLogs.webBrowserSection().contains("(none recorded)"))
        // Godot's layer states arrive as crash-trail steps, even before the ring file is mapped.
        CrashTrail.mark("web.layer", "w=1 path=xr on=1 sub=0 quad=0.00x0.00")
        CrashTrail.mark("photo.decode", "idx=1")
        WebBrowserTrail.mark("web.load", "error url=https://www.bilibili.com/video/BV1?token=private_value")
        val section = DiagnosticLogs.webBrowserSection()
        WebBrowserTrail.clear()
        assertTrue(section.startsWith("== Web browser (this session, oldest first) =="))
        assertTrue(section.contains("web.layer w=1 path=xr on=1 sub=0 quad=0.00x0.00"))
        assertFalse(section.contains("photo.decode"))
        assertFalse(section.contains("private_value"))
    }

    @Test fun crashDecision() {
        assertTrue(CrashRecords.decide(java = true, exitSaysCrash = false, foreground = false))
        assertTrue(CrashRecords.decide(java = false, exitSaysCrash = null, foreground = true)) // Android 10: unclean while in front
        assertFalse(CrashRecords.decide(java = false, exitSaysCrash = null, foreground = false)) // killed in the background
        assertFalse(CrashRecords.decide(java = false, exitSaysCrash = false, foreground = true)) // e.g. USER_REQUESTED
        assertTrue(CrashRecords.decide(java = false, exitSaysCrash = null, foreground = false, sxrTrial = true)) // QIYU sharp display trial
        assertTrue(CrashRecords.decide(java = false, exitSaysCrash = false, foreground = true, sxrTrial = true))
        val exit = { reason: Int -> CrashRecords.Exit(1, "p", reason, 0, 100, 0, 0, 0, "") { null } }
        assertTrue(exit(5).crash(foreground = false)) // CRASH_NATIVE
        assertTrue(exit(3).crash(foreground = true)) // LOW_MEMORY in front
        assertFalse(exit(3).crash(foreground = false))
        assertFalse(exit(10).crash(foreground = true)) // USER_REQUESTED
        assertEquals("CRASH_NATIVE", exit(5).name)
        val ended = { reason: Int, status: Int, description: String -> CrashRecords.Exit(1, "p", reason, status, 100, 0, 0, 0, description) { null } }
        assertTrue(ended(2, 11, "").crash(foreground = true)) // SIGSEGV reported as SIGNALED (Quest 3)
        assertTrue(ended(2, 6, "").crash(foreground = true)) // SIGABRT
        assertFalse(ended(2, 9, "").crash(foreground = true)) // SIGKILL from outside
        assertFalse(ended(2, 15, "").crash(foreground = true)) // SIGTERM
        assertFalse(ended(13, 0, "remove task").crash(foreground = true)) // closed from the system menu
        assertTrue(ended(13, 0, "destroyTimeout").crash(foreground = true))
        assertTrue(ended(0, 0, "").crash(foreground = true))
    }

    @Test fun downloadCopyKeepsTheNewestProcessLog() {
        val head = "== Last abnormal exit ==\nExit: CRASH_NATIVE\n\n-- Last steps (newest last) --\nstep\n\n-- Log of the crashed process --\n"
        val log = (1..100).joinToString("") { "line %03d\n".format(it) }
        val trimmed = CrashRecords.forDownload(head + log, limit = 90)
        assertTrue(trimmed.startsWith(head))
        assertTrue(trimmed.endsWith("line 100\n"))
        assertFalse(trimmed.contains("line 001"))
        assertTrue(trimmed.length < head.length + 200)
        assertEquals(head + "short\n", CrashRecords.forDownload(head + "short\n", limit = 90))
        assertEquals("no process log", CrashRecords.forDownload("no process log", limit = 1))
    }

    private class Proto {
        val out = ByteArrayOutputStream()
        private fun varint(value: Long) { var v = value; while (v and 0x7fL.inv() != 0L) { out.write(((v and 0x7f) or 0x80).toInt()); v = v ushr 7 }; out.write(v.toInt()) }
        fun int(field: Int, value: Long) = apply { varint((field shl 3).toLong()); varint(value) }
        fun bytes(field: Int, value: ByteArray) = apply { varint(((field shl 3) or 2).toLong()); varint(value.size.toLong()); out.write(value) }
        fun text(field: Int, value: String) = bytes(field, value.toByteArray())
        fun message(field: Int, value: Proto) = bytes(field, value.out.toByteArray())
    }

    @Test fun tombstoneBecomesReadableText() {
        fun frame(pc: Long, file: String, function: String) = Proto().int(1, pc).text(6, file).text(4, function).int(5, 12)
        val crashing = Proto().int(1, 4321).text(2, "PhotoWorker")
            .message(4, frame(0x1234, "/data/app/lib/arm64/libdepth.so", "processPhoto"))
            .message(4, frame(0x5678, "/system/lib64/libc.so", "start_thread"))
        val other = Proto().int(1, 4300).text(2, "GodotMain").message(4, frame(0x9, "libgodot_android.so", "main"))
        val log = Proto().text(1, "11-02 10:00:00.000").int(2, 4300).int(3, 4321).int(4, 6).text(5, "QuestPhoto").text(6, "decode 8000x4000")
        val tombstone = Proto().int(5, 4300).int(6, 4321)
            .message(10, Proto().int(1, 11).text(2, "SIGSEGV").int(3, 1).text(4, "SEGV_MAPERR").int(8, 1).int(9, 0x10))
            .text(14, "boom")
            .message(15, Proto().text(1, "null pointer dereference"))
            .message(16, Proto().int(1, 4300).message(2, other))
            .message(16, Proto().int(1, 4321).message(2, crashing))
            .message(18, Proto().text(1, "main").message(2, log))
        val text = NativeTombstone.describe(tombstone.out.toByteArray())
        assertTrue(text, text.contains("signal 11 (SIGSEGV), code 1 (SEGV_MAPERR), fault addr 0x10"))
        assertTrue(text, text.contains("Abort message: boom") && text.contains("Cause: null pointer dereference"))
        assertTrue(text, text.contains("Crashing thread 4321 \"PhotoWorker\"") && text.contains("libdepth.so (processPhoto+12)"))
        assertTrue(text, text.indexOf("processPhoto") < text.indexOf("Other threads"))
        assertTrue(text, text.contains("4300 \"GodotMain\""))
        assertTrue(text, text.contains("E QuestPhoto: decode 8000x4000"))
    }

    @Test(expected = Exception::class) fun notATombstone() { NativeTombstone.describe("plain ANR text".toByteArray()) }
}
