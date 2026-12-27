package org.vrpassthroughplayer.plugin

import org.codelibs.jcifs.smb.config.PropertyConfiguration
import org.codelibs.jcifs.smb.context.BaseContext
import org.codelibs.jcifs.smb.impl.NtlmPasswordAuthenticator
import org.codelibs.jcifs.smb.impl.SmbFile
import org.codelibs.jcifs.smb.impl.SmbRandomAccessFile
import org.junit.Assert.*
import org.junit.Assume.assumeTrue
import org.junit.Test
import java.net.URI

/** Optional local fixture server; no real account or media is accessed. */
class SmbLoopbackTest {
    @Test fun reloadsEachEpisodeSubtitleFromTheCorrectSmbFolder() {
        val host = System.getenv("VRPP_SMB_EPISODE_FIXTURE_HOST").orEmpty()
        assumeTrue(host.isNotEmpty())
        val base = BaseContext(PropertyConfiguration(SmbClientPolicy.properties(false)))
        val connection = SmbConnection(
            create = { base.withCredentials(NtlmPasswordAuthenticator("", "vrtest", "fixture-only")) },
            dispose = { it.close() })
        try {
            val names = listOf("2_Korean.srt", "3_English.srt", "4_Chinese.srt", "5_Japanese.srt")
            LocalStreamServer().use { streams ->
                for (episode in listOf(1, 2, 1)) {
                    val stem = "剧集 #1 S01Ep0$episode"
                    val tracks = smbSubtitleTracks("$stem.mp4", "smb://$host/fixture/", connection) { source, name ->
                        streams.publish(source, name)
                    }
                    assertEquals(listOf("$stem.srt") + names, tracks.map { it.title })
                    val expected = listOf("same-directory $episode") + names.map { "episode $episode $it" }
                    SubtitleTextSources(SubtitleCharsetDetector::detect).use { text ->
                        val prepared = tracks.map(text::prepare)
                        assertEquals(tracks.map { it.title }, prepared.map { it.title })
                        assertEquals(expected, prepared.map { URI(it.location).toURL().readText().trim().lineSequence().last() })
                    }
                    tracks.forEach { streams.revoke(it.location) }
                }
            }
        } finally {
            connection.close()
            base.close()
        }
    }

    /** Forwards to the fixture and counts the connections; [delayMs] each way, or nothing at all while [silent]. */
    private class Relay(target: String, private val delayMs: Long) : AutoCloseable {
        private val host = target.substringBefore(':'); private val port = target.substringAfter(':').toInt()
        private val server = java.net.ServerSocket(0, 50, java.net.InetAddress.getByName("127.0.0.1"))
        private val open = java.util.concurrent.ConcurrentLinkedQueue<java.net.Socket>()
        val accepted = java.util.concurrent.atomic.AtomicInteger()
        @Volatile var silent = false
        val address get() = "127.0.0.1:${server.localPort}"
        init { thread { while (true) {
            val near = server.accept(); accepted.incrementAndGet()
            val far = java.net.Socket(host, port)
            for ((from, to) in listOf(near to far, far to near)) { open.add(from); from.tcpNoDelay = true; thread { pump(from, to) } }
        } } }
        private fun thread(work: () -> Unit) = Thread { runCatching(work) }.apply { isDaemon = true; start() }
        private fun pump(from: java.net.Socket, to: java.net.Socket) = try {
            val buffer = ByteArray(65536)
            while (true) {
                val count = from.getInputStream().read(buffer)
                if (count < 0) break
                if (delayMs > 0) Thread.sleep(delayMs)
                while (silent) Thread.sleep(20)
                to.getOutputStream().write(buffer, 0, count)
            }
        } finally { from.close(); to.close() }
        override fun close() { server.close(); open.forEach { it.close() } }
    }

    @Test fun aPageOfPreviewsSignsInOnceAndASilentServerEndsAPreviewSoon() {
        val fixture = System.getenv("VRPP_SMB_PREVIEW_FIXTURE_HOST").orEmpty()
        assumeTrue(fixture.isNotEmpty())
        val store = java.io.File.createTempFile("smb-previews", ".json")
        Relay(fixture, System.getenv("VRPP_SMB_PREVIEW_DELAY_MS")?.toLong() ?: 5).use { relay -> try {
            store.writeText(org.json.JSONArray().put(org.json.JSONObject().put("id", "nas").put("name", "Fixture")
                .put("host", relay.address).put("anonymous", true)).toString())
            val library = SmbLibrary(store, { error("Unexpected discovery") }, { error("Unexpected playback") },
                identify = { _, _, _ -> null }, find = { _, _ -> null })
            fun preview(number: Int) = library.thumbnailReader("smb://nas/fixture/clip$number.mp4").use { reader ->
                for (offset in listOf(0L, 65536L, 131072L)) {
                    val part = ByteArray(1024)
                    assertEquals(part.size, reader.read(offset, part, part.size))
                    assertArrayEquals(ByteArray(1024) { ((offset + it) * 31).toByte() }, part)
                }
            }
            var began = System.nanoTime()
            fun elapsed() = (System.nanoTime() - began) / 1_000_000
            repeat(18) { preview(it) }
            println("SMB previews: 18 in ${elapsed()} ms over ${relay.accepted.get()} connections")
            assertEquals(1, relay.accepted.get())
            val failures = java.util.concurrent.ConcurrentLinkedQueue<Throwable>()
            began = System.nanoTime()
            (0..1).map { lane -> Thread { try { repeat(9) { preview(it * 2 + lane) } } catch (error: Throwable) { failures.add(error) } }.apply { start() } }
                .forEach { it.join() }
            println("SMB previews: 18 in two lanes in ${elapsed()} ms")
            assertTrue(failures.toString(), failures.isEmpty())
            Thread.sleep(3000)
            preview(3)
            assertEquals(1, relay.accepted.get())
            // Silent in the middle of a picture: the reader gives up by itself and the next one starts anew.
            val stuck = library.thumbnailReader("smb://nas/fixture/clip4.mp4")
            relay.silent = true
            began = System.nanoTime()
            assertThrows(Exception::class.java) { stuck.read(0, ByteArray(4096), 4096) }
            println("SMB previews: silent server given up after ${elapsed()} ms")
            assertTrue("${elapsed()} ms", elapsed() < 2400)
            relay.silent = false
            runCatching { stuck.close() }
            preview(5)
            assertEquals(2, relay.accepted.get())
        } finally { store.delete() } }
    }

    @Test fun enumeratesSharesAndSeeksWithoutChangingStoredUriFormat() {
        val host = System.getenv("VRPP_SMB_FIXTURE_HOST") ?: ""
        assumeTrue(host.isNotEmpty())
        val base = BaseContext(PropertyConfiguration(SmbClientPolicy.properties(false)))
        val context = base.withCredentials(NtlmPasswordAuthenticator("", "vrtest", "fixture-only"))
        try {
            SmbFile("smb://$host/", context).use { root ->
                val files = root.listFiles()
                try { assertTrue(files.any { it.name.trimEnd('/') == "fixture" }) }
                finally { files.forEach { it.close() } }
            }
            SmbFile("smb://$host/fixture/", context).use { root ->
                assertTrue(root.list().contains("sample.mp4"))
                assertTrue(root.list().contains("sample.srt"))
            }
            SmbFile("smb://$host/fixture/sample.mp4", context).use { file ->
                assertEquals(262144L, file.length())
                SmbRandomAccessFile(file, "r").use { reader ->
                    for (offset in listOf(0L, 131071L, 7L, 260000L)) {
                        reader.seek(offset)
                        val actual = ByteArray(1024)
                        reader.readFully(actual)
                        assertArrayEquals(ByteArray(1024) { ((offset + it) * 31).toByte() }, actual)
                    }
                }
            }
        } finally { context.close() }
    }
}
