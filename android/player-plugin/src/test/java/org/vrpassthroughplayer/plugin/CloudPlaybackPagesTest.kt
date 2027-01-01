package org.vrpassthroughplayer.plugin

import org.junit.Assert.*
import org.junit.Test

class CloudPlaybackPagesTest {
    private fun file(name: String) = CloudFile(name, false, 100, "/movies/$name")
    private val first = listOf(file("film.mp4"), file("film.srt"), file("other.ass"), file("film.si.mix.m4a"))
    private val second = listOf(file("next.mp4"), file("film.en.srt"))

    @Test fun rawPlaybackPagesRemainBoundedAndPreserveUnknownFileTypes() {
        val cache = CloudPlaybackPages()
        val files = listOf(file("film.mp4"), file("film.si.mix.m4a"), file("film.srt"), file("future.sidecar_new"))
        cache.replace("account", "identity", "/movies", files, true)
        assertEquals(files, cache.forVideo("account", "identity", "/movies/film.mp4").files)
        val largePage = (1..1000).map { file("film$it.mp4") }
        cache.replace("large", "identity", "/movies", largePage)
        assertEquals(1000, cache.forVideo("large", "identity", "/movies/film1.mp4").files.size)
        val tooMany = largePage + file("film1001.mp4")
        for (complete in listOf(false, true))
            assertThrows(IllegalArgumentException::class.java) { cache.replace("other", "identity", "/movies", tooMany, complete) }
    }
    @Test fun aFolderOfTheSameNameDoesNotHideTheFilmsId() {
        val cache = CloudPlaybackPages(); val path = "/movies/film.mp4"
        val film = CloudFile("film.mp4", false, 100, path, objectId = "77"); val folder = CloudFile("film.mp4", true, 0, path, objectId = "78")
        fun id(files: List<CloudFile>): String? {
            cache.replace("account", "identity", "/movies", files)
            return cache.forVideo("account", "identity", path).files.singleOrNull { it.id == path && !it.folder }?.objectId
        }
        assertEquals("77", id(listOf(folder, film)))
        assertNull(id(listOf(folder)))
        assertNull("Two films of one name stay ambiguous", id(listOf(film, CloudFile("film.mp4", false, 90, path, objectId = "79"))))
    }
    /** 2FUXQT54, 9NDR2QD3: six pages of a 115 folder were on screen and only the last one's IDs were known. */
    @Test fun everyLoadedPageOfTheOpenFolderKeepsItsIds() {
        val cache = CloudPlaybackPages()
        fun film(name: String, id: String) = CloudFile(name, false, 100, "/movies/$name", objectId = id)
        fun load(offset: Int, vararg files: CloudFile, order: String = "created_desc", refresh: Boolean = false, directory: String = "/movies") =
            cache.replace("a", "i", directory, files.toList(), folderId = "7", offset = offset, order = order, refresh = refresh)
        fun id(name: String) = cache.forVideo("a", "i", "/movies/$name").files.singleOrNull { it.name == name && !it.folder }?.objectId
        load(0, film("one.mp4", "1"), film("one.srt", "2")); load(48, film("two.mp4", "3")); load(96, film("three.mp4", "4"),
            CloudFile("BDMV", true, 0, "/movies/BDMV", objectId = "5"))
        assertEquals(listOf("1", "3", "4"), listOf("one.mp4", "two.mp4", "three.mp4").map(::id))
        // The film's own page, as when it was the only one: what lies beside it there is offered.
        assertEquals(listOf("one.srt"), CloudPlaybackPages.Playback("/movies/one.mp4", "i", cache.forVideo("a", "i", "/movies/one.mp4")).subtitleNames())
        assertEquals("7", cache.forVideo("a", "i", "/movies/two.mp4").folderId)
        load(0, film("one.mp4", "1")) // Page one again, from the listing's own memory: the others stay.
        assertEquals("3", id("two.mp4")); assertEquals("5", cache.childFolderId("a", "i", "/movies/BDMV"))
        // The folder grew by one between two pages: the same film twice is one film, two films of one name are none.
        load(144, film("three.mp4", "4"), film("four.mp4", "6")); assertEquals("4", id("three.mp4"))
        load(192, film("four.mp4", "8")); assertNull(id("four.mp4"))
        load(0, film("new.mp4", "9"), refresh = true); assertNull(id("two.mp4")); assertEquals("9", id("new.mp4"))
        load(48, film("two.mp4", "3")); load(0, film("a.mp4", "10"), order = "name_asc"); assertNull(id("two.mp4"))
        load(48, film("b.mp4", "11"), order = "name_asc"); load(0, film("c.mp4", "12"), directory = "/other"); assertNull(id("a.mp4"))
    }
    @Test fun aVeryLongFolderKeepsItsLatestPages() {
        val cache = CloudPlaybackPages()
        for (page in 0 until 6) cache.replace("a", "i", "/movies", (0 until 1000).map { file("film${page * 1000 + it}.mp4") }, offset = page * 1000)
        assertTrue(cache.forVideo("a", "i", "/movies/film1999.mp4").files.isEmpty())
        for (kept in listOf(2000, 5999)) assertEquals(1000, cache.forVideo("a", "i", "/movies/film$kept.mp4").files.size)
    }
    @Test fun aListedFolderGivesItsOwnObjectId() {
        // A BDMV folder is opened from its film folder's page; drives that list by ID need BDMV's own ID.
        val cache = CloudPlaybackPages()
        cache.replace("account", "identity", "/films/Film", listOf(CloudFile("BDMV", true, 0, "/films/Film/BDMV", objectId = "f42"),
            CloudFile("CERTIFICATE", true, 0, "/films/Film/CERTIFICATE", objectId = "f43")), folderId = "f41")
        assertEquals("f42", cache.childFolderId("account", "identity", "/films/Film/BDMV"))
        assertEquals("", cache.childFolderId("account", "other", "/films/Film/BDMV"))
        assertEquals("", cache.childFolderId("account", "identity", "/films/Other/BDMV"))
        assertEquals("", cache.childFolderId("account", "identity", "/films/Film/STREAM"))
    }
    private class NoDirectoryClient : CloudClient {
        var searches = 0
        var directoryRequests = 0
        var failure = false
        override fun page(path: String, offset: Int, refresh: Boolean): CloudPage { directoryRequests++; error("No extra directory requests") }
        override fun list(path: String): List<CloudFile> { directoryRequests++; error("Never enumerate sibling pages") }
        override fun find(path: String): CloudFile = error("Discovery must preserve returned identities")
        override fun resolve(file: CloudFile): CloudLink = error("Only selected tracks may be resolved")
        override fun companions(path: String, pageFiles: List<CloudFile>): List<CloudFile> {
            searches++
            if (failure) throw CloudFailure()
            return listOf(CloudFile("film.zh.srt", false, 100, "/movies/film.zh.srt"))
        }
    }

    @Test fun completeSinglePageSkipsSearchForBothTrackTypesAndManualSelector() {
        val cache = CloudPlaybackPages()
        cache.replace("account", "mount", "/movies", first, complete = true)
        val client = NoDirectoryClient()
        val selected = CloudPlaybackPages.Playback("/movies/film.mp4", "mount", cache.forVideo("account", "mount", "/movies/film.mp4"))
        assertEquals(1, SidecarAudio.forCloud(selected.path, selected.automatic(client)) { it.name }.size)
        assertEquals(1, SidecarSubtitles.forCloud(selected.path, selected.automatic(client)) { it.name }.size)
        assertEquals(listOf("film.srt", "other.ass"), selected.subtitleNames())
        assertEquals("other.ass", selected.subtitle("other.ass").name)
        assertEquals(0, client.searches)
        assertEquals(0, client.directoryRequests)
    }

    @Test fun multiplePagesSearchOnceAndManualSelectorNeverExposesSearchOnlyFiles() {
        val client = NoDirectoryClient()
        val selected = CloudPlaybackPages.Playback("/movies/film.mp4", "mount", CloudPlaybackPages.Selection(first, false))
        repeat(2) { assertEquals(listOf("film.zh.srt"), selected.automatic(client).map { it.name }) }
        assertEquals(1, client.searches)
        assertEquals(0, client.directoryRequests)
        assertEquals(listOf("film.srt", "other.ass"), selected.subtitleNames())
        assertThrows(CloudFailure::class.java) { selected.subtitle("film.zh.srt") }
        assertThrows(CloudFailure::class.java) { selected.subtitle("../other.srt") }
        assertEquals(1, client.searches)
    }

    @Test fun unavailableSearchAndMissingCacheNeverFallBackToDirectoryEnumeration() {
        val client = NoDirectoryClient().apply { failure = true }
        val selected = CloudPlaybackPages.Playback("/movies/film.mp4", "mount", CloudPlaybackPages.Selection())
        repeat(2) { assertTrue(selected.automatic(client).isEmpty()) }
        assertEquals(3, client.searches)
        assertTrue(selected.subtitleNames().isEmpty())
        assertEquals(0, client.directoryRequests)
    }

    @Test fun failedSearchRetainsCachedCompanionsAndStopsAfterBoundedRetries() {
        val client = NoDirectoryClient().apply { failure = true }
        val selected = CloudPlaybackPages.Playback("/movies/film.mp4", "mount", CloudPlaybackPages.Selection(first, false))
        assertEquals(listOf("film.srt"), SidecarSubtitles.forCloud(selected.path, selected.automatic(client)) { it.name }.map { it.title })
        assertEquals(1, SidecarAudio.forCloud(selected.path, selected.automatic(client)) { it.name }.size)
        assertEquals(3, client.searches)
        assertEquals(0, client.directoryRequests)
    }

    @Test fun coldHistoryRecoversOriginalDirectoryWithoutAVisiblePage() {
        val folders = ArrayList<String>()
        val client = object : CloudClient {
            override fun page(path: String, offset: Int, refresh: Boolean): CloudPage = error("Unexpected page")
            override fun list(path: String): List<CloudFile> { folders.add(path); return first }
            override fun find(path: String): CloudFile {
                assertEquals("/movies/other.ass", path)
                return file("other.ass")
            }
            override fun resolve(file: CloudFile): CloudLink = error("Discovery must not resolve streams")
        }
        val selected = CloudPlaybackPages.Playback("/movies/film.mp4", "mount", CloudPlaybackPages.Selection())
        assertEquals(listOf("film.srt"), SidecarSubtitles.forCloud(selected.path, selected.automatic(client)) { it.name }.map { it.title })
        selected.automatic(client)
        assertEquals(listOf("/movies"), folders)
        assertEquals("other.ass", selected.subtitle("other.ass", client).name)
        assertThrows(IllegalArgumentException::class.java) { selected.subtitle("../escape.srt", client) }
    }

    @Test fun transientSearchFailureIsRetriedAndSuccessfulResultIsShared() {
        var attempts = 0
        val client = object : CloudClient {
            override fun page(path: String, offset: Int, refresh: Boolean): CloudPage = error("Unexpected page")
            override fun list(path: String): List<CloudFile> {
                attempts++
                if (attempts == 1) throw CloudFailure()
                return first
            }
            override fun find(path: String): CloudFile = error("Unexpected lookup")
            override fun resolve(file: CloudFile): CloudLink = error("Unexpected resolve")
        }
        val selected = CloudPlaybackPages.Playback("/movies/film.mp4", "mount", CloudPlaybackPages.Selection())
        assertEquals(first, selected.automatic(client))
        assertEquals(first, selected.automatic(client))
        assertEquals(2, attempts)
        selected.cancellation.cancel()
        val cancelled = CloudPlaybackPages.Playback("/movies/film.mp4", "mount", CloudPlaybackPages.Selection())
        cancelled.cancellation.cancel()
        assertTrue(cancelled.automatic(client).isEmpty())
        assertEquals(2, attempts)
    }

    @Test fun rawCurrentPageKeepsHiddenCaptionsAndAudioWithoutCombiningPages() {
        val cache = CloudPlaybackPages()
        cache.replace("account", "mount", "/movies", first)
        val captured = cache.forVideo("account", "mount", "/movies/film.mp4").files
        assertEquals(listOf("film.srt", "other.ass"), SidecarSubtitles.files(captured.map { it.name }))
        assertEquals(listOf("film.srt"), SidecarSubtitles.forCloud("/movies/film.mp4", captured) { it.name }.map { it.title })
        assertEquals(1, SidecarAudio.forCloud("/movies/film.mp4", captured) { it.name }.size)
        cache.replace("account", "mount", "/movies", second)
        assertTrue(cache.forVideo("account", "mount", "/movies/film.mp4").files.isEmpty())
        assertEquals(first, captured) // An open video's manual selector keeps its original page.
        assertEquals(second, cache.forVideo("account", "mount", "/movies/next.mp4").files)
    }

    @Test fun refreshSortDirectoryAndAccountDoNotLeakOldPages() {
        val cache = CloudPlaybackPages()
        cache.replace("account", "mount", "/movies", first)
        assertTrue(cache.forVideo("different", "mount", "/movies/film.mp4").files.isEmpty())
        assertTrue(cache.forVideo("account", "mount", "/other/film.mp4").files.isEmpty())
        cache.replace("account", "mount", "/movies", second)
        assertTrue(cache.forVideo("account", "mount", "/movies/film.mp4").files.isEmpty())
        cache.replace("account", "mount", "/movies", first)
        assertTrue(cache.forVideo("account", "new-mount", "/movies/film.mp4").files.isEmpty())
        assertTrue(cache.forVideo("account", "mount", "/movies/film.mp4").files.isEmpty())
        cache.replace("account", "mount", "/movies", first)
        assertEquals(first, cache.forVideo("account", "mount", "/movies/film.mp4").files)
        cache.replace("account", "mount", "/movies", first)
        cache.remove("account")
        assertTrue(cache.forVideo("account", "mount", "/movies/film.mp4").files.isEmpty())
    }

    @Test fun duplicateVideoNamesAndUnopenedHistoryDoNotSelectAnUnrelatedPage() {
        val cache = CloudPlaybackPages()
        assertTrue(cache.forVideo("account", "mount", "/movies/film.mp4").files.isEmpty())
        cache.replace("account", "mount", "/movies", first + file("film.mp4"))
        assertTrue(cache.forVideo("account", "mount", "/movies/film.mp4").files.isEmpty())
        for (i in 0..8) cache.replace("$i", "mount", "/movies", first)
        assertTrue(cache.forVideo("0", "mount", "/movies/film.mp4").files.isEmpty())
    }

    @Test fun visibleSinglePageKeepsIdentityAndNoSearchPolicyUntilNavigationOrAccountChange() {
        val cache=CloudPlaybackPages()
        cache.replace("account","mount","/movies",first,true,"42")
        assertEquals("42",cache.forVideo("account","mount","/movies/film.mp4").folderId)
        val expired=cache.forVideo("account","mount","/movies/film.mp4")
        assertEquals(first, expired.files); assertTrue(expired.complete); assertEquals("42",expired.folderId)
        assertEquals("42",cache.folderId("account","mount","/movies"))
        assertEquals("",cache.folderId("account","new-mount","/movies"))
        assertEquals("",cache.folderId("account","mount","/other"))
        cache.remove("account")
        assertEquals("",cache.folderId("account","mount","/movies"))
    }
    /** two films of one name in a folder; the row that was pressed decides. */
    @Test fun theChosenOneOfTwoFilmsWithOneNameIsPlayed() {
        val cache = CloudPlaybackPages(); val path = "/movies/film.mp4"
        fun film(id: String, size: Long) = CloudFile("film.mp4", false, size, path, objectId = id)
        fun played() = cache.forVideo("account", "identity", path).files.singleOrNull { it.id == path && !it.folder }?.objectId
        cache.replace("account", "identity", "/movies", listOf(film("77", 100), file("film.srt"), CloudFile("film.mp4", true, 0, path, objectId = "70")), offset = 0)
        cache.replace("account", "identity", "/movies", listOf(film("79", 90), film("80", 80)), offset = 48)
        assertNull("Nothing was chosen", played())
        for (id in listOf("77", "79", "80")) { cache.choose("account", path, id); assertEquals(id, played()) }
        cache.choose("account", path, "77")
        assertEquals(listOf("film.mp4", "film.srt", "film.mp4"), cache.forVideo("account", "identity", path).files.map { it.name })
        cache.choose("account", path, "81"); assertNull("It is gone, and the others are no better than before", played())
        cache.choose("account", path, ""); assertNull(played())
        // A choice of earlier never hides the only film of that name.
        cache.choose("account", path, "77")
        cache.replace("account", "identity", "/movies", listOf(film("90", 70)), refresh = true); assertEquals("90", played())
    }
}
