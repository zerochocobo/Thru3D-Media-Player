package org.vrpassthroughplayer.plugin

import org.junit.Assert.*
import org.junit.Test
import java.io.IOException
import java.nio.file.AccessDeniedException
import java.nio.file.DirectoryIteratorException
import java.nio.file.NoSuchFileException

class StorageDocumentTreeTest {
    private fun id(value: String) = StorageDocumentPolicy.id(value)
    private fun uri(tree: String, doc: String = tree) = StorageDocumentPolicy.document(id(tree), id(doc))
    private class Provider : StorageDocumentTree.Provider {
        val allowed = mutableListOf<String>()
        val rows = mutableMapOf<Pair<String, Boolean>, List<StorageDocumentTree.Entry>>()
        var denied = false
        override fun grants() = allowed.toList()
        override fun query(uri: String, children: Boolean): List<StorageDocumentTree.Entry> {
            if (denied) throw AccessDeniedException("fixture")
            return rows[uri to children] ?: throw NoSuchFileException("fixture")
        }
    }
    private fun rejected(action: () -> Unit) { try { action(); fail("Invalid identity accepted") } catch (_: IllegalArgumentException) { } }
    @Test fun utf8PlusAndPercentAreDecodedOnceAndPreserved() {
        val expected = "1234-ABCD:电影/片+名%20🎬.mkv"
        assertEquals(expected, StorageDocumentPolicy.parse(uri("1234-ABCD:", expected)).document.text)
        rejected { StorageDocumentPolicy.parse("content://other.provider/tree/1234-ABCD%3A") }
        rejected { StorageDocumentPolicy.parse("content://user@com.android.externalstorage.documents/tree/1234-ABCD%3A") }
        rejected { StorageDocumentPolicy.parse(uri("1234-ABCD:") + "?other=1") }
    }
    @Test fun grantDoesNotAuthorizeAnotherPartitionOrParentOrSiblingPrefix() {
        val provider = Provider(); provider.allowed.add(uri("1234-ABCD:Movies"))
        val tree = StorageDocumentTree(provider)
        assertTrue(tree.authorized(uri("1234-ABCD:Movies", "1234-ABCD:Movies/电影.mkv")))
        assertFalse(tree.authorized(uri("9876-DCBA:Movies")))
        assertFalse(tree.authorized(uri("1234-ABCD:")))
        rejected { uri("1234-ABCD:Movies", "1234-ABCD:Movies2/a.mkv") }
        rejected { uri("1234-ABCD:Movies", "1234-ABCD:Movies/../a.mkv") }
        rejected { uri("1234-ABCD:", "9876-DCBA:a.mkv") }
    }
    @Test fun bothMountedPartitionsBrowseWithIndependentReadOnlyGrants() {
        val provider = Provider()
        for (volume in listOf("1234-ABCD", "9876-DCBA")) {
            val root = "$volume:"
            provider.allowed.add(StorageDocumentPolicy.tree(id(root)))
            provider.rows[uri(root) to true] = listOf(
                StorageDocumentTree.Entry(root + "电影🎬.mkv", "电影🎬.mkv", false, 6_000_000_000L),
                StorageDocumentTree.Entry(root + "Movies", "Movies", true),
                StorageDocumentTree.Entry(root + "notes.nfo", "notes.nfo", false),
                StorageDocumentTree.Entry("other:outside.mp4", "outside.mp4", false))
        }
        val tree = StorageDocumentTree(provider)
        for (volume in listOf("1234-ABCD", "9876-DCBA")) {
            val rows = tree.root(volume)
            assertEquals(2, rows.length()); assertTrue(rows.getJSONObject(0).getBoolean("container"))
            val movie = rows.getJSONObject(1)
            assertEquals(6_000_000_000L, movie.getLong("size"))
            assertEquals(volume, StorageDocumentPolicy.parse(movie.getString("uri")).document.volume)
            assertFalse(movie.getBoolean("can_delete")); assertFalse(movie.getBoolean("can_rename")); assertTrue(movie.getBoolean("read_only"))
        }
        provider.allowed.removeAt(1)
        try { tree.root("9876-DCBA"); fail("Other partition grant reused") } catch (_: AccessDeniedException) { }
    }
    @Test fun grantedFoldersListSubtitlesReadOnlyAndSubtitlePickerFiltersVideos() {
        val provider = Provider(); val root = "1234-ABCD:"
        provider.allowed.add(uri(root))
        provider.rows[uri(root) to true] = listOf(
            StorageDocumentTree.Entry(root + "Subtitles", "Subtitles", true),
            StorageDocumentTree.Entry(root + "film.mp4", "film.mp4", false, 100),
            StorageDocumentTree.Entry(root + "film.srt", "film.srt", false, 100))
        provider.rows[uri(root, root + "Subtitles") to true] = listOf(
            StorageDocumentTree.Entry(root + "Subtitles/字幕.ass", "字幕.ass", false, 100),
            StorageDocumentTree.Entry(root + "Subtitles/notes.nfo", "notes.nfo", false, 100))
        val tree = StorageDocumentTree(provider)
        val ordinary = tree.root("1234-ABCD")
        assertEquals(3, ordinary.length())
        val subtitle = (0 until ordinary.length()).map { ordinary.getJSONObject(it) }.single { it.getString("title") == "film.srt" }
        assertFalse(subtitle.getBoolean("can_rename"))
        val captions = SidecarSubtitles.directoryEntries(tree.filePath("/storage/1234-ABCD", "/storage/1234-ABCD", "1234-ABCD", false))
        assertEquals(2, captions.length())
        assertTrue(captions.getJSONObject(0).getBoolean("container"))
        assertEquals("film.srt", captions.getJSONObject(1).getString("title"))
        val nested = SidecarSubtitles.directoryEntries(tree.filePath("/storage/1234-ABCD/Subtitles", "/storage/1234-ABCD", "1234-ABCD", false))
        assertEquals(1, nested.length())
        assertEquals("字幕.ass", SidecarSubtitles.sourceName(nested.getJSONObject(0).getString("uri")))
    }
    /** A drive as the system's provider answers for it: names decide, a taken name gets a number, a folder goes with its contents. */
    private class Drive(vararg files: Pair<String, Long>) : StorageDocumentTree.Provider {
        val root = "1234-ABCD:"
        val files = sortedMapOf<String, Long?>().apply { put("Movies", null); files.forEach { put(it.first, it.second) } }
        var writes = true; var takes = true; var failAt = ""; val deleted = mutableListOf<String>()
        override fun grants() = listOf(StorageDocumentPolicy.tree(StorageDocumentPolicy.id(root)))
        override fun writable(tree: String) = writes && tree in grants()
        private fun path(uri: String) = StorageDocumentPolicy.parse(uri).document.path
        private fun entry(path: String) = StorageDocumentTree.Entry(root + path, path.substringAfterLast('/'), files[path] == null,
            files[path] ?: -1, 1000, takes, takes)
        override fun query(uri: String, children: Boolean): List<StorageDocumentTree.Entry> {
            val at = path(uri)
            if (at.isNotEmpty() && at !in files) throw NoSuchFileException("fixture")
            return if (!children) listOf(entry(at)) else files.keys.filter { it.substringBeforeLast('/', "") == at }.map(::entry)
        }
        override fun delete(uri: String) {
            val at = path(uri); if (at == failAt) throw java.io.FileNotFoundException("fixture")
            files.keys.filter { it == at || it.startsWith("$at/") }.forEach { files.remove(it); deleted.add(it) }
        }
        override fun rename(uri: String, name: String): String {
            val from = path(uri); if (from == failAt) throw java.io.FileNotFoundException("fixture")
            var to = from.substringBeforeLast('/', "") + "/" + name
            if (to in files) to = to.replaceAfterLast('.', "1").let { "$it (1)" }
            files[to] = files.remove(from)
            return StorageDocumentPolicy.document(StorageDocumentPolicy.id(root), StorageDocumentPolicy.id(root + to))
        }
        fun uri(path: String) = StorageDocumentPolicy.document(StorageDocumentPolicy.id(root), StorageDocumentPolicy.id(root + path))
        fun row(tree: StorageDocumentTree, path: String) = tree.directory(uri(path.substringBeforeLast('/', "")), false).let { rows ->
            (0 until rows.length()).map(rows::getJSONObject).single { it.getString("title") == path.substringAfterLast('/') } }
        fun request(path: String) = org.json.JSONObject().put("uri", uri(path)).put("size", files[path] ?: -1).put("modified", 1000).put("folder", files[path] == null)
    }
    private fun refused(message: String, action: () -> Unit) = try { action(); fail("Not refused") }
        catch (error: Exception) { assertEquals(message, error.message) }
    private val denied = "File deletion permission denied"

    @Test fun aDriveCanBeChangedOnlyWithManagementOnAWritingGrantAndAWritableDrive() {
        val drive = Drive("Movies/a.mkv" to 5L, "Android/data/x.mp4" to 1L, "Movies/notes.nfo" to 2L); drive.files["Android"] = null; drive.files["Android/data"] = null
        var managed = true; val tree = StorageDocumentTree(drive) { managed }
        fun flags(path: String) = drive.row(tree, path).let { row -> listOf("can_delete", "can_rename", "management_available", "write_grant_needed", "read_only").map(row::getBoolean) }
        assertEquals(listOf(true, true, true, false, false), flags("Movies/a.mkv"))
        assertEquals(listOf(true, false, true, false, false), flags("Movies"))
        assertEquals(listOf(false, false, false, false, true), flags("Android/data/x.mp4"))
        managed = false
        assertEquals(listOf(false, false, true, false, false), flags("Movies/a.mkv"))
        refused(denied) { tree.delete(drive.request("Movies/a.mkv"), false) }
        managed = true; drive.writes = false // a grant from before, for reading only
        assertEquals(listOf(false, false, false, true, false), flags("Movies/a.mkv"))
        refused(denied) { tree.delete(drive.request("Movies/a.mkv"), false) }
        refused(denied) { tree.rename(drive.request("Movies/a.mkv").put("new_name", "b"), true) }
        drive.writes = true; drive.takes = false // a drive with its lock on
        assertEquals(listOf(false, false, false, false, true), flags("Movies/a.mkv"))
        refused(denied) { tree.delete(drive.request("Movies/a.mkv"), false) }
        drive.takes = true
        refused("File deletion unavailable for this source") { tree.delete(drive.request("Android/data/x.mp4"), false) }
        refused("File deletion unavailable for this source") { tree.delete(drive.request("Movies").put("uri", drive.uri("")), false) }
        assertTrue(drive.deleted.isEmpty())
    }
    @Test fun aFileIsDeletedAsItWasListedAndNothingElse() {
        val drive = Drive("Movies/a b.mkv" to 5L, "Movies/c.mkv" to 6L); val tree = StorageDocumentTree(drive) { true }
        refused("File changed; refresh the folder") { tree.delete(drive.request("Movies/a b.mkv").put("size", 4), false) }
        assertTrue(tree.delete(drive.request("Movies/a b.mkv"), false).getBoolean("deleted"))
        assertEquals(listOf("Movies/a b.mkv"), drive.deleted)
        assertFalse(tree.delete(drive.request("Movies/a b.mkv"), true).getBoolean("exists"))
        assertTrue(tree.delete(drive.request("Movies/c.mkv"), true).getBoolean("exists"))
        refused("File changed; refresh the folder") { tree.delete(drive.request("Movies/a b.mkv").put("folder", false), false) }
    }
    @Test fun aFolderIsCountedFirstAndOnlyWhatWasCountedGoes() {
        val drive = Drive("Movies/F" to 0L, "Movies/F/a.mkv" to 5L, "Movies/F/.hidden" to 1L, "Movies/F/sub/b.srt" to 2L, "Movies/keep.mkv" to 9L)
        drive.files["Movies/F"] = null; drive.files["Movies/F/sub"] = null
        val tree = StorageDocumentTree(drive) { true }; val request = drive.request("Movies/F")
        val plan = tree.delete(request, false, prepare = true)
        assertEquals(3, plan.getInt("files")); assertEquals(1, plan.getInt("folders")); assertTrue(drive.deleted.isEmpty())
        refused("Folder changed; check its contents again") { tree.delete(request, false) }
        request.put("plan", plan.getString("plan")); drive.files["Movies/F/new.mkv"] = 7L
        refused("Folder changed; check its contents again") { tree.delete(request, false) }
        assertTrue(drive.deleted.isEmpty())
        drive.files.remove("Movies/F/new.mkv"); drive.failAt = "Movies/F/a.mkv"
        val partly = tree.delete(request, false)
        assertEquals("uncertain", partly.getString("state")); assertTrue("Movies/F/a.mkv" in drive.files)
        drive.failAt = ""
        request.put("plan", tree.delete(request, false, prepare = true).getString("plan"))
        assertTrue(tree.delete(request, false).getBoolean("deleted"))
        assertEquals(setOf("Movies", "Movies/keep.mkv"), drive.files.keys)
    }
    @Test fun aFilmIsRenamedWithItsSubtitlesAndPutBackWhenOneFails() {
        val drive = Drive("Movies/片 1.mkv" to 5L, "Movies/片 1.srt" to 2L, "Movies/other.mkv" to 6L); val tree = StorageDocumentTree(drive) { true }
        val request = drive.request("Movies/片 1.mkv").put("new_name", "OTHER")
        refused("A file with that name already exists") { tree.rename(request, true) }
        val plan = tree.rename(request.put("new_name", "新 名"), true)
        assertEquals(2, plan.getJSONArray("moves").length())
        assertEquals(drive.uri("Movies/新 名.mkv"), plan.getJSONArray("moves").getJSONObject(0).getString("new_uri"))
        request.put("plan", plan.getString("plan")); val before = drive.files.toMap()
        drive.failAt = "Movies/片 1.srt"
        val failed = tree.rename(request, false)
        assertFalse(failed.getBoolean("renamed")); assertFalse(failed.getBoolean("partial")); assertEquals(before, drive.files.toMap())
        drive.failAt = ""
        val done = tree.rename(request, false)
        assertTrue(done.getBoolean("renamed")); assertEquals(drive.uri("Movies/新 名.mkv"), done.getString("new_uri")); assertEquals("新 名.mkv", done.getString("new_title"))
        assertEquals(setOf("Movies", "Movies/other.mkv", "Movies/新 名.mkv", "Movies/新 名.srt"), drive.files.keys)
    }
    /** CZ4TUZ3R: a ONE X2 recording on a USB drive said its other file was missing, because the list hides that one. */
    @Test fun theOtherLensIsLeftOutOfTheListAndFoundByWhoeverPlaysTheRecording() {
        val provider = Provider(); val root = "1234-ABCD:"
        provider.allowed.add(uri(root))
        val names = listOf("VID_20230501_101010_00_001.insv", "VID_20230501_101010_10_001.insv", "LRV_20230501_101010_11_001.insv")
        provider.rows[uri(root) to true] = names.map { StorageDocumentTree.Entry(root + it, it, false, 100) }
        val tree = StorageDocumentTree(provider)
        fun titles(rows: org.json.JSONArray) = (0 until rows.length()).map { rows.getJSONObject(it).getString("title") }
        assertEquals(names.take(1), titles(tree.root("1234-ABCD")))
        assertEquals(names.toSet(), titles(tree.filePath("/storage/1234-ABCD", "/storage/1234-ABCD", "1234-ABCD", false)).toSet())
    }
    @Test fun selectedSubfolderIsShownExplicitlyAndNestedGrantsStillWork() {
        val provider = Provider(); provider.allowed.add(uri("1234-ABCD:Movies/中文"))
        provider.rows[uri("1234-ABCD:Movies/中文") to false] = listOf(StorageDocumentTree.Entry("1234-ABCD:Movies/中文", "中文", true))
        val tree = StorageDocumentTree(provider)
        assertEquals("中文", tree.root("1234-ABCD").getJSONObject(0).getString("title"))
        provider.allowed.add(uri("1234-ABCD:"))
        assertTrue(tree.authorized(uri("1234-ABCD:Movies/中文")))
        assertEquals(listOf(id("1234-ABCD:")), tree.grants("1234-ABCD"))
    }
    @Test fun revokedGrantAndMissingFolderAreNotSuccessfulEmptyDirectories() {
        val provider = Provider(); provider.allowed.add(uri("1234-ABCD:")); val tree = StorageDocumentTree(provider)
        try { tree.root("1234-ABCD"); fail("Missing reported as empty") } catch (_: NoSuchFileException) { }
        provider.denied = true
        try { tree.root("1234-ABCD"); fail("Denied reported as empty") } catch (_: AccessDeniedException) { }
    }
    @Test fun documentOnlyRootRequiresItsOwnGrantAndPreservesSelectedSubfolder() {
        val provider = Provider()
        val access = LocalStorageVolumePolicy.access("mounted", null, "1234-ABCD", true)!!
        val volume = StorageDocumentPolicy.parse(access.location).document.volume
        val tree = StorageDocumentTree(provider)
        try { tree.root(volume); fail("A logical root must not grant access") } catch (_: AccessDeniedException) { }
        provider.allowed.add(uri("9876-DCBA:"))
        try { tree.root(volume); fail("Another volume must not authorize this one") } catch (_: AccessDeniedException) { }
        provider.allowed.add(uri("1234-ABCD:Movies"))
        provider.rows[uri("1234-ABCD:Movies") to false] = listOf(StorageDocumentTree.Entry("1234-ABCD:Movies", "Movies", true))
        val rows = tree.root(volume)
        assertEquals("Movies", rows.getJSONObject(0).getString("title"))
        assertTrue(rows.getJSONObject(0).getBoolean("read_only"))
        assertFalse(rows.getJSONObject(0).getBoolean("can_delete"))
        assertFalse(tree.authorized(access.location))
    }
    @Test fun grantedEmptyDocumentOnlyRootRemainsEmptyAndRevocationStillFails() {
        val provider = Provider()
        provider.allowed.add(uri("1234-ABCD:"))
        provider.rows[uri("1234-ABCD:") to true] = emptyList()
        val tree = StorageDocumentTree(provider)
        assertEquals(0, tree.root("1234-ABCD").length())
        provider.allowed.clear()
        try { tree.root("1234-ABCD"); fail("A revoked empty tree must not appear accessible") } catch (_: AccessDeniedException) { }
    }
    @Test fun subtitlesAndRelativeStrmStayWithinTheGrantedTree() {
        val root = "1234-ABCD:Movies"
        val movie = uri(root, "$root/sub/电影.strm")
        assertEquals(uri(root, "$root/片.mkv"), StorageDocumentPolicy.relative(movie, "../片.mkv"))
        assertEquals(uri(root, "$root/sub"), StorageDocumentPolicy.parent(movie))
        assertNull(StorageDocumentPolicy.parent(uri(root)))
        rejected { StorageDocumentPolicy.relative(movie, "../../outside.mkv") }
        assertEquals(uri(root, "$root/sub/片.mkv"), StrmFile.target(movie, "片.mkv"))
    }
    @Test fun ioAndMissingFailuresNeverSendUsersToAllFilesSettings() {
        assertEquals("STORAGE_FOLDER_ACCESS_NEEDED", LocalStorageReadPolicy.failure(AccessDeniedException("test"), true, false).message)
        assertEquals("ALL_FILES_ACCESS_NEEDED", LocalStorageReadPolicy.failure(AccessDeniedException("test"), false, false).message)
        for (error in listOf(IOException("I/O"), NoSuchFileException("missing"))) {
            for (removable in listOf(false, true)) assertEquals("error", LocalStorageReadPolicy.failure(error, removable, false).state)
        }
        assertEquals("error", LocalStorageReadPolicy.failure(SecurityException(), false, true).state)
        assertEquals("STORAGE_FOLDER_ACCESS_NEEDED", LocalStorageReadPolicy.failure(DirectoryIteratorException(AccessDeniedException("fixture")), true, false).message)
    }
    @Test fun appFoldersNameTheSystemInsteadOfAskingForAGrant() {
        val denied = AccessDeniedException("test")
        for (path in listOf("/storage/emulated/0/Android/data", "/storage/emulated/0/Android/obb",
            "/storage/emulated/0/Android/data/com.example/files", "/storage/1234-ABCD/Android/data")) {
            for (allFiles in listOf(false, true)) for (removable in listOf(false, true)) {
                val failure = LocalStorageReadPolicy.failure(denied, removable, allFiles, path, 36)
                assertEquals(path, LocalStorageReadPolicy.Failure("error", LocalStorageReadPolicy.SYSTEM_PROTECTED), failure)
            }
            // Android 10 still lists them once storage access is granted.
            assertEquals("ALL_FILES_ACCESS_NEEDED", LocalStorageReadPolicy.failure(denied, false, false, path, 29).message)
            assertEquals("Storage device unavailable", LocalStorageReadPolicy.failure(NoSuchFileException("gone"), false, true, path, 36).message)
            assertEquals("Storage folder could not be read", LocalStorageReadPolicy.failure(IOException("I/O"), false, true, path, 36).message)
        }
        for (path in listOf("/storage/emulated/0/Android", "/storage/emulated/0/Android/media", "/storage/emulated/0/Android/database",
            "/storage/emulated/0/Download/Android/data"))
            assertEquals(path, "ALL_FILES_ACCESS_NEEDED", LocalStorageReadPolicy.failure(denied, false, false, path, 36).message)
    }
}
