package org.vrpassthroughplayer.plugin

import java.nio.file.Files
import java.nio.file.StandardCopyOption
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class MediaFileMoveTest {
    private class Store : MediaFileMove.Store {
        val files = mutableMapOf("share/day/A_180_LR.mp4" to MediaFileMove.Stamp(123, 16))
        var writes = 0
        var loseReply = false
        override fun directory(path: String, create: Boolean) {}
        override fun stamp(path: String) = files[path]
        override fun uri(path: String) = "smb://id/$path"
        override fun move(from: String, to: String, expected: MediaFileMove.Stamp) {
            writes++
            check(files[from] == expected && to !in files)
            files[to] = files.remove(from)!!
            if (loseReply) error("connection lost")
        }
    }
    private val name = "A_180_LR.mp4"
    private val src = "share/day/$name"
    private val dest = "share/day/.thru3d_deleted/$name"
    private fun request(op: String = "trash") = JSONObject().put("operation", op).put("title", name)
        .put("size", 123).put("modified", 16L)

    @Test fun lostReplyAndRestoreDoNotResendOrOverwrite() {
        val fs = Store()
        fs.loseReply = true
        val outcome = MediaFileMove.run(fs, src, request()) {}
        assertEquals("smb://id/$dest", outcome.getString("new_uri"))
        assertEquals(1, fs.writes)
        fs.files[src] = MediaFileMove.Stamp(321, 45)
        assertThrows(IllegalStateException::class.java) { MediaFileMove.run(fs, dest, request("restore")) {} }
        assertEquals(321, fs.files[src]!!.size)
        assertEquals(1, fs.writes)
        fs.files.remove(src)
        MediaFileMove.run(fs, dest, request("restore")) {}
        assertEquals(2, fs.writes)
        assertEquals(setOf(src), fs.files.keys)
    }

    @Test fun rejectsChangesAndPreservesVrSuffix() {
        val fs = Store()
        assertThrows(IllegalStateException::class.java) { MediaFileMove.run(fs, src, request().put("modified", 22)) {} }
        assertThrows(IllegalArgumentException::class.java) { MediaFileMove.run(fs, dest, request()) {} }
        assertThrows(IllegalArgumentException::class.java) { MediaFileMove.run(fs, src, request("move").put("destination", "share/../tmp")) {} }
        assertThrows(IllegalStateException::class.java) { MediaFileMove.run(fs, src, request()) { error("disabled") } }
        assertEquals(0, fs.writes)
        fs.files[dest] = MediaFileMove.Stamp(444, 88)
        val result = MediaFileMove.run(fs, src, request()) {}
        assertTrue(result.getString("new_title").endsWith("_$name"))
        assertEquals(444, fs.files[dest]!!.size)
        assertEquals(1, fs.writes)
    }

    @Test fun putsAsideWhateverTheListsShowExceptDiscsAndLinks() {
        fun put(title: String): Int {
            val fs = Store()
            fs.files.clear(); fs.files["share/day/$title"] = MediaFileMove.Stamp(123, 16)
            runCatching { MediaFileMove.run(fs, "share/day/$title", request().put("title", title)) {} }
            if (fs.writes > 0) assertEquals(setOf("share/day/.thru3d_deleted/$title"), fs.files.keys)
            return fs.writes
        }
        for (title in listOf("song.mp3", "book.epub", "comic.cbz", "film.mkv", "photo.jpg")) assertEquals(title, 1, put(title))
        for (title in listOf("disc.iso", "link.strm", "VIDEO_TS.ifo", "disc.img", "index.bdmv", "notes.docx")) assertEquals(title, 0, put(title))
    }

    @Test fun updatesOnlyScannedFoldersWhenRestoringOrMoving() {
        val library = LocalLibraryData.EMPTY.copy(locations = listOf(LocalLocation("share")),
            directories = mapOf("share/day" to 1L, "share/keep" to 2L))
        val restored = library.moved(dest, src, 123, 16)
        assertEquals(src, restored.items.single().path)
        assertEquals("video", restored.items.single().kind)
        assertTrue(restored.moved(src, null, 123, 16).items.isEmpty())
        assertTrue(restored.moved(src, "share/unlisted/$name", 123, 16).items.isEmpty())
        assertEquals("share/keep/$name", restored.moved(src, "share/keep/$name", 123, 16).items.single().path)
    }

    @Test fun realFilesRestoreUnchangedAndCountHiddenContents() {
        val base = java.io.File("build/quick-move").apply { mkdirs() }.canonicalFile
        val root = Files.createTempDirectory(base.toPath(), "fixture-").toFile()
        try {
            val folder = root.resolve("day").apply { mkdir() }
            val file = folder.resolve(name).apply { writeText("test-media") }
            val sub = folder.resolve("A_180_LR.srt").apply { writeText("keep") }
            val local = MediaFileMove.Local(root, { a, b ->
                Files.move(java.io.File(a).toPath(), java.io.File(b).toPath(), StandardCopyOption.ATOMIC_MOVE, StandardCopyOption.REPLACE_EXISTING)
            }, { it.absolutePath })
            val req = request().put("size", file.length()).put("modified", file.lastModified())
            val moved = MediaFileMove.run(local, file.invariantSeparatorsPath, req) {}
            val trash = java.io.File(moved.getString("new_uri"))
            assertEquals("test-media", trash.readText())
            assertFalse(file.exists())
            assertEquals("keep", sub.readText())
            assertEquals(1, DeleteTree.local(folder).summary().getInt("recycled"))
            MediaFileMove.run(local, trash.invariantSeparatorsPath, req.put("operation", "restore")) {}
            assertEquals("test-media", file.readText())
            assertFalse(trash.exists())
            val elsewhere = root.resolve("other").apply { mkdir() }
            MediaFileMove.run(local, file.invariantSeparatorsPath, req.put("operation", "move").put("destination", elsewhere.invariantSeparatorsPath)) {}
            assertEquals("test-media", elsewhere.resolve(name).readText())
            assertFalse(file.exists())
        } finally { root.deleteRecursively() }
    }
}
