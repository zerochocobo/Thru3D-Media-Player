package org.vrpassthroughplayer.plugin

import org.junit.Assert.*
import org.junit.Assume.assumeTrue
import org.junit.Test
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.ArrayBlockingQueue
import java.util.concurrent.TimeUnit

/**
 * The player's own client and session against a real server. Skipped unless one is named:
 * tools/Test-RemoteListening.ps1 -Server http://127.0.0.1:8080/v1 -Film en=film.wav;zh=other.wav
 * Each film is a 16 kHz mono 16-bit WAV with its voice levels beside it (film.levels, 32-bit floats per 512 samples).
 */
class RemoteListeningLiveTest {
    private val server = System.getenv("THRU3D_LISTENING_SERVER").orEmpty()
    private fun service(base: String) = RemoteListening.Service.parse("""{"base":"$base","model":"","key":""}""")!!
    private fun ask(base: String, wav: ByteArray): RemoteListening.Outcome? {
        val box = ArrayBlockingQueue<RemoteListening.Outcome>(1)
        RemoteListeningClient.ask(service(base), "en", wav) { box.offer(it) }
        return box.poll(15, TimeUnit.SECONDS)
    }

    @Test fun failuresOfARealConnectionGetTheirNames() {
        assumeTrue(server.isNotEmpty())
        val quiet = RemoteListening.wav(ShortArray(16000), 0, 16000)
        assertEquals("wrong", (ask(server.removeSuffix("/v1") + "/elsewhere", quiet) as RemoteListening.Outcome.Failed).reason)
        assertEquals("offline", (ask("http://127.0.0.1:9/v1", quiet) as RemoteListening.Outcome.Failed).reason)
        assertEquals("wrong", (ask(server, ByteArray(4000) { it.toByte() }) as RemoteListening.Outcome.Failed).reason)
        // Dropped halfway, as a seek does: no answer comes, and the next one does.
        var late = false
        RemoteListeningClient.ask(service(server), "en", RemoteListening.wav(ShortArray(160000), 0, 160000)) { late = true }.close()
        assertTrue(ask(server, quiet) is RemoteListening.Outcome.Heard); assertFalse(late)
    }

    @Test fun aRealServerCaptionsShortFilms() {
        assumeTrue(server.isNotEmpty())
        val report = StringBuilder()
        for (film in System.getenv("THRU3D_LISTENING_FILM").orEmpty().split(';').filter { it.isNotBlank() }) {
            val (language, path) = film.split('=', limit = 2)
            val bytes = ByteBuffer.wrap(File(path).readBytes()).order(ByteOrder.LITTLE_ENDIAN); bytes.position(44)
            val pcm = ShortArray(bytes.remaining() / 2); bytes.asShortBuffer().get(pcm)
            val meter = ByteBuffer.wrap(File(path.removeSuffix(".wav") + ".levels").readBytes()).order(ByteOrder.LITTLE_ENDIAN).asFloatBuffer()
            val length = pcm.size / 16000.0; var at = 0; var windows = 0
            val health = RemoteListening.Health()
            val session = RemoteListeningSession(0.0, language, health, { wav, done -> RemoteListeningClient.ask(service(server), language, wav, done) }, { samples, speech ->
                val count = minOf(16000, pcm.size - at); pcm.copyInto(samples, 0, at, at + count); at += count
                val done = at / 512 - windows; for (i in 0 until done) speech[i] = meter.get(windows + i); windows += done
                RemoteListeningSession.Read(count, done, at / 16000.0, at >= pcm.size, length)
            }, null)
            val lines = ArrayList<ListeningPolicy.Cue>(); val late = ArrayList<String>(); val began = System.nanoTime()
            // Twice as fast as the film, so that a minute of it does not take one.
            while (true) {
                val position = (System.nanoTime() - began) / 1e9 * 2
                if (position > length + 2) break
                while (session.busy(position, 2.0, 25)) session.step(position, 2.0, 25)
                session.take().first.forEach { lines += it; if (it.start < position) late += "%.1f s".format(position - it.start) }
                Thread.sleep(20)
            }
            report.append("$language ${session.report()} late=$late\n")
            lines.forEach { report.append("  %6.2f - %6.2f  %s\n".format(it.start, it.end, it.text)) }
            File(System.getenv("THRU3D_LISTENING_REPORT") ?: "live.txt").writeText(report.toString())
            assertEquals("", health.problem); assertTrue("The whole film was answered", session.finished); assertTrue(lines.isNotEmpty())
            for ((a, b) in lines.zip(lines.drop(1))) assertTrue("$a then $b", a.start < b.start && a.end <= b.start + .5)
            assertTrue(lines.all { it.end > it.start && it.end <= length + .5 })
        }
    }
}
