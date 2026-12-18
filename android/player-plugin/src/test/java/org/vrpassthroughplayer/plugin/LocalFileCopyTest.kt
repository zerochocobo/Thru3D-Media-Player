package org.vrpassthroughplayer.plugin

import org.codelibs.jcifs.smb.config.PropertyConfiguration
import org.codelibs.jcifs.smb.context.BaseContext
import org.codelibs.jcifs.smb.impl.NtlmPasswordAuthenticator
import org.junit.Assert.*
import org.junit.Assume.assumeTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.ByteArrayOutputStream
import java.io.IOException
import java.util.UUID

class LocalFileCopyTest {
    @get:Rule val temp = TemporaryFolder()

    private fun source(name: String = "中文 #%.mp4"): CopyInput {
        val file = temp.newFile(name)
        file.writeBytes(ByteArray(900001) { (it * 31).toByte() })
        return CopyInput(file, file.length(), file.lastModified())
    }

    @Test fun onlyCleanPathsAndEnabledProviders() {
        for (path in listOf("", "//", "share", "/../film", "/a/./b", "/a//b", "/a\\b", "/a/\u0000", "/a/"))
            for (smb in listOf(true, false)) assertFalse(path, LocalFileCopy.validPath(path, smb))
        for (path in listOf("/a/.. ", "/a:stream", "/a/b*", "/a/b?", "/a/b."))
            assertFalse(path, LocalFileCopy.validPath(path, true))
        assertTrue(LocalFileCopy.validPath("/共享/视频 #100%", true))
        for (name in listOf("", ".", "..", ".hidden", "/bad", "a/b", "a\\b", " ends ", "a".repeat(256)))
            for (smb in listOf(true, false)) assertFalse(name, LocalFileCopy.validFolderName(name, smb))
        assertTrue(LocalFileCopy.validFolderName("旅行 #100%", true))
        assertFalse(LocalFileCopy.validFolderName("ads:name", true))
        assertTrue(LocalFileCopy.validPath("/电影 #?%", false))
        assertEquals(setOf("webdav","115_open","115_client","baidu","123_open","aliyun_open","onedrive"), LocalFileCopy.providers)
    }

    @Test fun chunkingAndCancellationKeepSourceIntact() {
        val input = source()
        val out = ByteArrayOutputStream()
        val percents = mutableListOf<Int>()
        SmbFileCopy.write(input, out, {}, percents::add)
        assertArrayEquals(input.file.readBytes(), out.toByteArray())
        assertEquals(99, percents.last())
        assertTrue(percents.size > 1)
        out.reset()
        assertThrows(IOException::class.java) {
            SmbFileCopy.write(input, out, { if (out.size() > 0) throw IOException() }, {})
        }
        assertTrue(out.size().toLong() in 1 until input.size)
        assertTrue(input.unchanged())
        input.file.appendText("new")
        assertFalse(input.unchanged())
    }

    @Test fun loopbackCreateConflictCancelAndRace() {
        val host = System.getenv("VRPP_COPY_FIXTURE_HOST").orEmpty()
        assumeTrue(host.matches(Regex("127[.]0[.]0[.]1:[0-9]+")))
        val guest = System.getenv("VRPP_COPY_GUEST") == "1"
        val props = SmbClientPolicy.properties(guest)
        // The loopback Python server sends malformed compound errors for missing files.
        if (guest) props.setProperty("jcifs.client.disallowCompound", "Smb2CreateRequest,Smb2CloseRequest")
        val base = BaseContext(PropertyConfiguration(props))
        val context = if (guest) base.withGuestCredentials()
            else base.withCredentials(NtlmPasswordAuthenticator("", "vrtest", "fixture-only"))
        try {
            val input = source()
            fun remote(name: String) = SmbClientPolicy.file("smb://$host/fixture/$name", context)
            fun list() = remote("").use { it.list().toSet() }
            fun read(name: String) = remote(name).use { file ->
                ByteArray(file.length().toInt()).also { bytes ->
                    java.io.DataInputStream(file.inputStream).use { it.readFully(bytes) }
                }
            }
            assertEquals("copied", SmbFileCopy.run(context, host, "/fixture", input, {}, {}))
            assertArrayEquals(input.file.readBytes(), read(input.file.name))
            assertEquals("exists", SmbFileCopy.run(context, "$host/fixture", "/", input, {}, {}))
            // Only a file of the size the caller left there gives way.
            assertEquals("exists", SmbFileCopy.run(context, host, "/fixture", input, {}, {}, input.size + 1))
            assertEquals("copied", SmbFileCopy.run(context, host, "/fixture", input, {}, {}, input.size))
            assertArrayEquals(input.file.readBytes(), read(input.file.name))
            val before = list()
            var cancel = false
            assertThrows(IOException::class.java) {
                SmbFileCopy.run(context, host, "/fixture", source("stop.mp4"), { if (cancel) throw IOException() }, { cancel = true })
            }
            assertEquals(before, list())
            val winner = UUID.randomUUID().toString().toByteArray()
            val outcome = SmbFileCopy.run(context, host, "/fixture", source("race.mp4"), {}, {
                if (it == 99) remote("race.mp4").use { target -> target.outputStream.use { stream -> stream.write(winner) } }
            })
            assertEquals("exists", outcome)
            assertArrayEquals(winner, read("race.mp4"))
            assertEquals(before + "race.mp4", list())
            fun create() = SmbFileCopy.createFolder(context, host, "/fixture", "旅行 #%", {})
            assertEquals("created", create())
            assertEquals("exists", create())
            assertEquals("copied", SmbFileCopy.run(context, host, "/fixture/旅行 #%", input, {}, {}))
            assertArrayEquals(input.file.readBytes(), read("旅行 #%/" + input.file.name))
        } finally { context.close(); base.close() }
    }
}
