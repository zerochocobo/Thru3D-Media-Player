package org.vrpassthroughplayer.plugin

import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.nio.file.Files
import java.util.Base64
import org.json.JSONArray
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.*
import org.junit.Before
import org.junit.Test

class LocalLibraryTest {
    private lateinit var root: File
    private val crop = MediaServerPreview.crop

    @Before fun setUp() { root = Files.createTempDirectory("local-library").toFile(); MediaServerPreview.clear() }
    @After fun tearDown() { root.deleteRecursively(); MediaServerPreview.crop = crop; MediaServerPreview.clear() }

    private fun file(path: String, text: String = "x"): File = File(root, path).apply { parentFile!!.mkdirs(); writeText(text) }
    private fun path(relative: String) = File(root, relative).path.replace('\\', '/')
    private fun scan(previous: LocalLibraryData = LocalLibraryData.EMPTY) =
        LocalLibraryScanner(previous, now = { 2_000_000_000_000L }).scan(listOf(path("")))

    // ---- NFO ----

    @Test fun nfoReadsMovieFieldsWithoutExpandingEntities() {
        val nfo = LocalLibraryNfo.parse("""<?xml version="1.0"?>
            <!DOCTYPE movie [<!ENTITY boom "BOOM">]>
            <movie><title>Tom &amp; Jerry &boom;</title><originaltitle><![CDATA[猫和老鼠 <1>]]></originaltitle>
            <year>1992</year><plot>A &#x4e2d; plot</plot><genre>Comedy / Family</genre><genre>Comedy</genre>
            <actor><name>Tom</name><role>Cat</role></actor><actor><name>Jerry</name></actor>
            <runtime>84 min</runtime><rating>7,5</rating><thumb aspect="poster">poster.jpg</thumb>
            <fanart><thumb>fanart.jpg</thumb></fanart></movie>""".toByteArray())!!
        assertEquals("movie", nfo.root)
        assertEquals("Tom & Jerry &boom;", nfo.title)
        assertEquals("猫和老鼠 <1>", nfo.originalTitle)
        assertEquals(1992, nfo.year)
        assertEquals("A 中 plot", nfo.plot)
        assertEquals(listOf("Comedy", "Family"), nfo.genres)
        assertEquals(listOf("Tom" to "Cat", "Jerry" to ""), nfo.actors)
        assertEquals(84, nfo.runtimeMinutes)
        assertEquals(7.5, nfo.rating, 0.001)
        assertEquals(listOf("poster.jpg"), nfo.posters)
        assertEquals(listOf("fanart.jpg"), nfo.fanart)
    }

    @Test fun nfoMultiEpisodeRangeAndBrokenFiles() {
        val nfo = LocalLibraryNfo.parse("<episodedetails><title>A</title><season>1</season><episode>3</episode></episodedetails>\n<episodedetails><title>B</title><season>1</season><episode>4</episode></episodedetails>".toByteArray())!!
        assertEquals(1, nfo.season); assertEquals(3, nfo.episode); assertEquals(4, nfo.episodeEnd); assertEquals("A", nfo.title)
        assertNull(LocalLibraryNfo.parse("<movie><title>Unclosed".toByteArray().copyOf(0)))
        assertNull(LocalLibraryNfo.parse("<html><body>x</body></html>".toByteArray()))
        assertNull(LocalLibraryNfo.parse("<movie><title>x</title".toByteArray()))
        val gbk = "<movie><title>你好</title></movie>".toByteArray(charset("GBK"))
        assertEquals("你好", LocalLibraryNfo.parse(gbk)!!.title)
        val deep = "<movie>" + "<a>".repeat(20) + "</movie>"
        assertNull(LocalLibraryNfo.parse(deep.toByteArray()))
    }

    // ---- Names ----

    @Test fun namesGiveTitlesYearsEpisodesAndParts() {
        assertEquals("The Matrix", LocalLibraryNames.title("The.Matrix.1999.1080p.BluRay.x264.mkv"))
        assertEquals(1999, LocalLibraryNames.year("The.Matrix.1999.1080p.BluRay.x264.mkv"))
        assertEquals("Heat", LocalLibraryNames.title("[Group] Heat (1995).mp4"))
        assertEquals(LocalLibraryNames.Episode(1, 2, -1, "Dark"), LocalLibraryNames.episode("Dark.S01E02.Lies.mkv"))
        assertEquals(LocalLibraryNames.Episode(2, 5, 6, ""), LocalLibraryNames.episode("S02E05-E06.mkv"))
        assertEquals(3, LocalLibraryNames.episode("1x03.mkv")!!.episode)
        assertNull(LocalLibraryNames.episode("第3集.mp4"))
        assertEquals(3, LocalLibraryNames.episode("第3集.mp4", 1)!!.episode)
        assertEquals(7, LocalLibraryNames.episode("07.mkv", 2)!!.episode)
        assertEquals(1, LocalLibraryNames.season("Season 01"))
        assertEquals(2, LocalLibraryNames.season("第2季"))
        assertEquals(0, LocalLibraryNames.season("Specials"))
        assertNull(LocalLibraryNames.season("Seasoning"))
        assertEquals("film" to 2, LocalLibraryNames.part("Film.cd2.avi"))
        assertTrue(LocalLibraryNames.immersive("clip_180_LR.mp4"))
        assertFalse(LocalLibraryNames.immersive("Apollo 13 (1995).mkv"))
        assertTrue(LocalLibraryNames.extra("Movie-trailer.mp4"))
        assertTrue(LocalLibraryNames.sortKey("第2集") < LocalLibraryNames.sortKey("第10集"))
    }

    // ---- Scan and recognition ----

    private fun sample() {
        file("Movies/The Matrix (1999)/The.Matrix.1999.1080p.mkv")
        file("Movies/The Matrix (1999)/poster.jpg")
        file("Movies/The Matrix (1999)/movie.nfo", "<movie><title>The Matrix</title><year>1999</year><genre>Sci-Fi</genre><actor><name>Keanu Reeves</name></actor></movie>")
        file("Movies/The Matrix (1999)/extras/trailer.mp4")
        file("Movies/Heat (1995).mp4")
        file("Movies/Alien (1979).mkv")
        file("Movies/Alien (1979)-poster.jpg")
        file("Movies/Split (2001)/Film.cd1.avi")
        file("Movies/Split (2001)/Film.cd2.avi")
        file("Shows/Dark/tvshow.nfo", "<tvshow><title>Dark</title><genre>Mystery</genre></tvshow>")
        file("Shows/Dark/poster.jpg")
        file("Shows/Dark/Season 01/Dark.S01E01.mkv")
        file("Shows/Dark/Season 01/Dark.S01E02.mkv")
        file("Shows/Dark/Season 02/Dark.S02E01.mkv")
        file("Misc/Friends.S01E01.mkv")
        file("Misc/Friends.S01E02.mkv")
        file("Misc/clip_180_LR.mp4")
        file("Misc/holiday.mp4")
        file("Misc/notes.txt")
        file("Hidden/.nomedia")
        file("Hidden/secret.mp4")
        file("Misc/extrafanart/fanart1.jpg")
    }

    @Test fun scanRecognizesFilmsSeriesPartsAndExtras() {
        sample()
        val data = scan()
        val byName = data.entries.associateBy { it.basename }
        assertFalse("a .nomedia folder is skipped", byName.containsKey("secret.mp4"))
        assertEquals("movie", byName.getValue("The.Matrix.1999.1080p.mkv").category)
        assertEquals("The Matrix", byName.getValue("The.Matrix.1999.1080p.mkv").title)
        assertEquals(listOf("Sci-Fi"), byName.getValue("The.Matrix.1999.1080p.mkv").genres)
        assertTrue(byName.getValue("The.Matrix.1999.1080p.mkv").poster!!.path.endsWith("/poster.jpg"))
        assertEquals("extra", byName.getValue("trailer.mp4").category)
        assertEquals("movie", byName.getValue("Heat (1995).mp4").category)
        assertNull("a shared folder's art is not given to one of several films", byName.getValue("Heat (1995).mp4").poster)
        assertTrue(byName.getValue("Alien (1979).mkv").poster!!.path.endsWith("Alien (1979)-poster.jpg"))
        val cd1 = byName.getValue("Film.cd1.avi"); val cd2 = byName.getValue("Film.cd2.avi")
        assertEquals(cd1.partKey, cd2.partKey); assertEquals(1, cd1.part); assertEquals(2, cd2.part)
        val dark = data.groups.single { it.type == "series" && it.title == "Dark" }
        assertTrue(dark.poster!!.path.endsWith("Dark/poster.jpg"))
        val darkEpisodes = data.entries.filter { it.seriesId == dark.id }
        assertEquals(3, darkEpisodes.size)
        assertEquals(2, darkEpisodes.map { it.seasonId }.toSet().size)
        assertEquals("S01E02", byName.getValue("Dark.S01E02.mkv").title)
        val friends = data.groups.single { it.type == "series" && it.title == "Friends" }
        assertEquals(2, data.entries.count { it.seriesId == friends.id })
        assertEquals("vr", byName.getValue("clip_180_LR.mp4").category)
        assertEquals("other", byName.getValue("holiday.mp4").category)
        assertEquals(listOf("ok"), data.locations.map { it.state })
    }

    @Test fun savedPiecesOfFilmsAreNeitherEpisodesNorFilms() {
        val range = "_00-12-34.567--00-13-00.000"
        file("Movies/Thru3D/S01E01$range.mkv"); file("Movies/Thru3D/S01E02$range.mp4")
        file("Movies/Thru3D/Dark.S01E02$range.mkv"); file("Movies/Thru3D/Dark.S01E02.mp4")
        file("Movies/Thru3D/Heat (1995)$range.mkv"); file("Movies/Thru3D/clip_180_LR$range.mkv")
        file("Movies/Thru3D/Film.cd1$range.mkv"); file("Movies/Thru3D/Film.cd2$range.mkv")
        file("Movies/Thru3D/recording_20261231_153012_123.mkv")
        file("Shows/Dark/Season 01/Dark.S01E02.mkv"); file("Shows/Dark/Season 01/Dark.S01E02${range}_left_2.mkv")
        // By a viewer's own rule: more behind the time, other separators.
        file("Shows/Dark/Season 01/00-12-34.567--00-13-00.000 Dark.S01E02 trip.mkv"); file("Shows/Dark/Season 01/clip-Dark.S01E02-00-12-34.567--00-13-00.000-20261231.mkv")
        file("Heat (1995)/Heat.mkv"); file("Heat (1995)/poster.jpg"); file("Heat (1995)/Heat$range (1).mp4")
        val data = scan()
        val pieces = data.entries.filter { it.folder.endsWith("/Thru3D") || range.drop(1) in it.basename }
        assertEquals(13, pieces.size)
        assertTrue(pieces.all { it.seriesId.isEmpty() && it.seasonId.isEmpty() && it.episode < 0 && it.partKey.isEmpty() })
        assertEquals("the show itself is still there, with its one episode", 1, data.entries.count { it.category == "episode" })
        assertEquals(listOf("Dark"), data.groups.filter { it.type == "series" }.map { it.title })
        val byName = data.entries.associateBy { it.basename }
        assertEquals("other", byName.getValue("Heat (1995)$range.mkv").category)
        assertEquals("vr", byName.getValue("clip_180_LR$range.mkv").category)
        assertEquals("the range tells two pieces of a film apart", "Heat (1995)$range", byName.getValue("Heat (1995)$range.mkv").title)
        val heat = byName.getValue("Heat.mkv")
        assertEquals("movie", heat.category); assertNotNull("a piece beside a film takes nothing from it", heat.poster)
        assertEquals("other", byName.getValue("Heat$range (1).mp4").category); assertNull(byName.getValue("Heat$range (1).mp4").poster)
        // An index of the version before is read anew once, though no folder changed.
        val old = LocalLibraryData.from(data.json().put("version", 3))!!
        assertTrue(LocalLibraryChanges.check(old).total > 0)
        assertEquals(0, LocalLibraryChanges.check(scan(old)).total)
    }

    @Test fun libraryRoundTripsThroughJson() {
        sample()
        val data = scan()
        val copy = LocalLibraryData.from(JSONObject(data.json().toString()))!!
        assertEquals(data.entries, copy.entries)
        assertEquals(data.groups, copy.groups)
        assertEquals(data.directories, copy.directories)
        assertEquals(data.signatures, copy.signatures)
        assertNull(LocalLibraryData.from(JSONObject().put("version", 99)))
    }

    @Test fun rescanKeepsAddedTimesAndMissingLocationKeepsItsEntries() {
        sample()
        val first = scan()
        val again = LocalLibraryScanner(first, now = { 3_000_000_000_000L }).scan(listOf(path("")))
        assertEquals(first.entries.associate { it.path to it.added }, again.entries.associate { it.path to it.added })
        val gone = File(root.parentFile, root.name + "-gone").path.replace('\\', '/')
        val missing = LocalLibraryScanner(first).scan(listOf(path(""), gone))
        assertEquals(first.entries.size, missing.entries.size)
        assertEquals("missing", missing.locations.single { it.path == gone }.state)
        assertEquals(listOf(path("")), LocalLibraryScanner.merge(listOf(path(""), path("Movies"), path("") + "/")))
    }

    @Test fun rescanReportsDiscoveryAndOrganizationAndReplacesTheMediaList() {
        val old = file("Movies/Old.mp4")
        val first = scan()
        assertTrue(old.delete())
        file("Movies/New.mp4")
        file("Photos/Trip.jpg")
        val progress = mutableListOf<LocalLibraryScanner.Progress>()
        val next = LocalLibraryScanner(first, progress = { progress.add(it) }).scan(listOf(path("")))
        assertEquals(2, progress.last { it.phase == "discover" }.found)
        assertEquals("organize", progress.last().phase)
        assertEquals(1, progress.last().total)
        assertEquals(1, progress.last().organized)
        assertEquals(path("Movies/New.mp4"), next.entries.single().path)
        assertEquals(path("Photos/Trip.jpg"), next.items.single().path)
    }

    @Test fun cancelledScanStops() {
        sample()
        var calls = 0
        try {
            LocalLibraryScanner(LocalLibraryData.EMPTY, cancelled = { ++calls > 3 }).scan(listOf(path("")))
            fail("expected cancellation")
        } catch (_: LocalLibraryScanner.Cancelled) {}
    }

    @Test fun changeCheckCountsOnlyMediaChanges() {
        sample()
        // Directory times in the past, so that any change moves them.
        root.walkTopDown().filter { it.isDirectory }.forEach { it.setLastModified(1_000_000_000_000L) }
        val data = scan()
        assertEquals(0, LocalLibraryChanges.check(data).total)
        file("Misc/readme.txt"); File(root, "Misc").setLastModified(1_500_000_000_000L)
        assertEquals("an unrelated file is not a change", 0, LocalLibraryChanges.check(data).total)
        file("Misc/new film (2020).mp4"); File(root, "Misc").setLastModified(1_600_000_000_000L)
        File(root, "Movies/Heat (1995).mp4").delete(); File(root, "Movies").setLastModified(1_600_000_000_000L)
        val summary = LocalLibraryChanges.check(data)
        assertEquals(1, summary.added)
        assertEquals(1, summary.removed)
        File(root, "Movies/Alien (1979)-poster.jpg").apply { writeText("new picture"); setLastModified(1_700_000_000_000L) }
        assertEquals(1, LocalLibraryChanges.check(data).updated)
    }

    @Test fun anAbsentLocationIsNotAChangeButADeletedFileIs() {
        file("Drive/film.mp4"); file("Phone/clip.mp4"); file("Phone/Trip/a.jpg")
        root.walkTopDown().filter { it.isDirectory }.forEach { it.setLastModified(1_000_000_000_000L) }
        val data = LocalLibraryScanner(LocalLibraryData.EMPTY).scan(listOf(path("Drive"), path("Phone")))
        // Unplugged: the next scan keeps its files, so it must not ask for one on every visit.
        File(root, "Drive").renameTo(File(root, "Elsewhere"))
        assertEquals(0, LocalLibraryChanges.check(data).total)
        File(root, "Phone/Trip").deleteRecursively(); File(root, "Phone/clip.mp4").delete()
        File(root, "Phone").setLastModified(1_500_000_000_000L)
        assertTrue(LocalLibraryChanges.check(data).removed >= 2)
        val next = LocalLibraryScanner(data).scan(listOf(path("Drive"), path("Phone")))
        assertEquals(listOf(path("Drive/film.mp4")), next.entries.map { it.path })
        assertTrue(next.items.isEmpty())
        assertEquals(0, LocalLibraryChanges.check(next).total)
    }

    @Test fun onlyAFileThatIsCertainlyNotThereIsMissing() {
        file("a.mp4")
        assertFalse(LocalLibrary.missing(path("a.mp4")))
        assertTrue(LocalLibrary.missing(path("b.mp4")))
        assertTrue(LocalLibrary.missing(path("gone/b.mp4")))
    }

    @Test fun whatHappenedDuringAScanOutlivesIt() {
        file("Films/a.mp4"); file("Films/b.mp4"); file("Films/c.mp4"); file("Trip/one.jpg"); file("Trip/two.jpg")
        val before = LocalLibraryIndex(scan())
        val edits = LocalLibraryEdits(); edits.begin()
        val built = scan(before.data) // read before any of the following
        val starred = before.data.entries.first { it.path == path("Films/c.mp4") }.id
        var now = before.withFavorite(starred, true)
        fun change(edit: (LocalLibraryData) -> LocalLibraryData) { now = LocalLibraryIndex(edits.apply(now.data, edit), now.favorites) }
        change { it.changed(path("Films/a.mp4"), null) }
        change { it.changed(path("Films/b.mp4"), path("Films/new.mp4"), 5, 6) }
        change { it.changed(path("Trip"), null, folder = true) }
        val next = now.rebuilt(built, edits)
        assertEquals(setOf(starred), next.favorites)
        assertEquals(listOf(path("Films/c.mp4")), next.data.entries.map { it.path })
        assertEquals(listOf(path("Films/new.mp4") to 5L), next.data.items.map { it.path to it.size })
        assertEquals("the folders the scan read are its own", built.signatures, next.data.signatures)
        // The next scan starts with nothing to repeat.
        edits.end(); edits.begin()
        assertSame(built, edits.onto(built))
    }

    @Test fun aFileTheLibraryDidNotListYetIsAlsoForgottenByTheScan() {
        file("Films/a.mp4")
        val before = scan(); file("Films/copied.mp4")
        val edits = LocalLibraryEdits(); edits.begin()
        val built = scan(before)
        assertSame(before, edits.apply(before) { it.changed(path("Films/copied.mp4"), null) })
        assertEquals(listOf(path("Films/a.mp4")), edits.onto(built).entries.map { it.path })
    }

    @Test fun comicVolumesJoinBooksWithoutListingOrdinaryArchives() {
        file("Books/Vol 10.CbZ"); file("Books/Vol 2.CBR")
        for (ext in listOf("txt", "zip", "rar", "7z", "tar", "001")) file("Books/notes.$ext")
        val data = scan()
        assertEquals(setOf("Vol 10.CbZ", "Vol 2.CBR"), data.items.map { it.basename }.toSet())
        assertTrue(data.items.all { it.kind == "book" })
        val index = LocalLibraryIndex(data)
        val books = index.browse(JSONObject().put("library_id", "lib-books").put("sort", "title").put("direction", "ASC"))
            .getJSONArray("entries").objects()
        assertEquals(listOf("Vol 2.CBR", "Vol 10.CbZ"), books.map { it.getString("basename") })
        assertEquals(2, index.homeLatest().getJSONArray("latest").getJSONObject(0).getJSONArray("items").length())
        val old = LocalLibraryData.from(data.json().put("version", 2).put("items", JSONArray()))!!
        assertTrue(LocalLibraryChanges.check(old).total > 0)
        val rebuilt = scan(old)
        assertEquals(data.items.map { it.path }, rebuilt.items.map { it.path })
        assertEquals(0, LocalLibraryChanges.check(rebuilt).total)
    }

    @Test fun aDriveThatWasAwayWhenTheAppWasUpdatedIsReadOnceItReturns() {
        file("Phone/clip.mp4"); file("Drive/film.mp4"); file("Drive/Comics/Vol 1.cbz")
        root.walkTopDown().filter { it.isDirectory }.forEach { it.setLastModified(1_000_000_000_000L) }
        val both = listOf(path("Phone"), path("Drive"))
        // As the version before comics left it: every folder known, the comic not listed.
        val full = LocalLibraryScanner(LocalLibraryData.EMPTY).scan(both)
        val old = LocalLibraryData.from(full.json().put("version", 2).put("items", JSONArray()))!!
        assertTrue(File(root, "Drive").renameTo(File(root, "Elsewhere")))
        val updated = LocalLibraryScanner(old).scan(both)
        assertEquals(setOf(path("Phone/clip.mp4"), path("Drive/film.mp4")), updated.entries.map { it.path }.toSet())
        assertEquals("away, nothing to read yet", 0, LocalLibraryChanges.check(updated).total)
        // Another update of the library in between, and a restart of the app, still leave it to be read.
        val again = LocalLibraryData.from(LocalLibraryScanner(updated).scan(both).json())!!
        assertEquals(0, LocalLibraryChanges.check(again).total)
        assertTrue(File(root, "Elsewhere").renameTo(File(root, "Drive")))
        File(root, "Drive").setLastModified(1_000_000_000_000L)
        assertTrue("back with the same folder times", LocalLibraryChanges.check(again).total > 0)
        val read = LocalLibraryScanner(again).scan(both)
        assertEquals(listOf("Vol 1.cbz"), read.items.map { it.basename })
        assertEquals("read once, not on every visit", 0, LocalLibraryChanges.check(read).total)
    }

    @Test fun comicCoverTellsNoCoverFromNoAnswer() {
        val comic = file("Books/Vol 1.cbr"); val cache = File(root, "cache")
        file("cache/left over")
        val asked = mutableListOf<JSONObject>()
        fun answer(value: JSONObject): (JSONObject) -> JSONObject = { asked.add(it); JSONObject().put("code", 200).put("data", value) }
        val page = LocalComicCover.page(comic, cache) { query ->
            assertEquals("an earlier page is gone", 0, cache.listFiles()!!.size)
            answer(JSONObject().put("path", file("cache/cover-1", "front").path))(query)
        }
        assertEquals("front", String(page!!))
        assertEquals(comic.path, asked.single().getString("file"))
        assertEquals(cache.path, asked.single().getString("cache"))
        assertEquals("the page is not kept twice", 0, cache.listFiles()!!.size)
        assertNull(LocalComicCover.page(comic, cache, answer(JSONObject().put("none", "Archive is damaged"))))
        // Not an answer about the comic: it is asked for again later.
        val outside = file("elsewhere", "private")
        for (value in listOf(JSONObject().put("error", "Comic could not be read"), JSONObject(), JSONObject().put("path", outside.path)))
            assertTrue(value.toString(), runCatching { LocalComicCover.page(comic, cache, answer(value)) }.isFailure)
        assertTrue(runCatching { LocalComicCover.page(comic, cache) { throw IllegalStateException("core is not running") } }.isFailure)
    }

    @Test fun onlyDedicatedComicVolumesCountAsComics() {
        assertTrue(LocalLibraryFiles.comic("Vol 1.CBZ") && LocalLibraryFiles.comic("a.cbr"))
        for (name in listOf("a.zip", "a.rar", "a.epub", "cbz", "a.cbz.txt")) assertFalse(name, LocalLibraryFiles.comic(name))
    }

    @Test fun picturesMusicBooksAndModelsAreListedButArtworkIsNot() {
        sample()
        file("Pictures/Trip/beach.jpg"); file("Pictures/Trip/folder.jpg")
        file("Music/song.flac"); file("Books/novel.epub"); file("Books/manual.pdf"); file("Books/readme.txt")
        file("Models/statue.glb")
        val items = scan().items.associate { it.path.removePrefix(path("") + "/") to it.kind }
        assertEquals(mapOf("Pictures/Trip/beach.jpg" to "image", "Music/song.flac" to "audio", "Books/novel.epub" to "book",
            "Books/manual.pdf" to "pdf", "Models/statue.glb" to "scene"), items)
    }

    @Test fun itemsKeepTheirAddedTimeAcrossUpdates() {
        file("Pictures/a.jpg")
        val first = LocalLibraryScanner(LocalLibraryData.EMPTY, now = { 1000L }).scan(listOf(path("")))
        file("Pictures/b.jpg")
        val second = LocalLibraryScanner(first, now = { 2000L }).scan(listOf(path("")))
        assertEquals(mapOf("a.jpg" to 1000L, "b.jpg" to 2000L), second.items.associate { it.basename to it.added })
        assertEquals(second, LocalLibraryData.from(JSONObject(second.json().toString())))
    }

    @Test fun aNewPictureIsAChange() {
        file("Pictures/a.jpg")
        root.walkTopDown().filter { it.isDirectory }.forEach { it.setLastModified(1_000_000_000_000L) }
        val data = scan()
        file("Pictures/b.png"); File(root, "Pictures").setLastModified(1_500_000_000_000L)
        assertEquals(1, LocalLibraryChanges.check(data).added)
    }

    // ---- Index ----

    private fun index(favorites: Set<String> = emptySet()): LocalLibraryIndex { sample(); return LocalLibraryIndex(scan(), favorites) }
    private fun titles(result: JSONObject) = result.getJSONArray("entries").objects().map { it.getString("title") }

    @Test fun homeListsTheVirtualLibrariesThatHaveItems() {
        val index = index()
        val recentUri = LocalLibraryIndex.fileUri(path("Movies/Heat (1995).mp4"))
        val home = index.home(JSONObject().put("recent", JSONArray().put(JSONObject().put("uri", recentUri).put("position_ms", 5000).put("duration_ms", 60000))))
        assertEquals(listOf("lib-movies", "lib-tvshows", "lib-vr", "lib-other", "lib-folders"), home.getJSONArray("libraries").objects().map { it.getString("id") })
        assertEquals("Heat", home.getJSONArray("recent_opened").getJSONObject(0).getString("title"))
        assertEquals(1, home.getJSONArray("resume").length())
        assertTrue(home.getJSONObject("capabilities").getBoolean("local_library"))
        // Only categories the NFO files fill become tabs: the sample names genres and actors but no studio.
        assertEquals(listOf("genres", "performers"), home.getJSONObject("capabilities").getJSONArray("navigation").let { list -> (0 until list.length()).map(list::getString) })
        assertTrue(home.getJSONObject("capabilities").getBoolean("all_items"))
        val latest = index.homeLatest().getJSONArray("latest")
        assertTrue(latest.length() >= 3)
    }

    @Test fun aChosenFolderIsScannedEvenWithNomediaInIt() {
        file("A/.nomedia"); file("A/B/one.jpg"); file("A/B/C/two.png"); file("A/top.jpg")
        file("A/Private/.nomedia"); file("A/Private/secret.jpg"); file("A/Private/Deep/hidden.jpg")
        fun names(vararg folders: String) = LocalLibraryScanner(LocalLibraryData.EMPTY).scan(folders.map(::path)).items.map { it.basename }.sorted()
        assertEquals(listOf("one.jpg", "two.png"), names("A/B"))
        // The folder the user picked is read; a marked folder further down still is not.
        assertEquals(listOf("one.jpg", "top.jpg", "two.png"), names("A"))
        // Folders picked themselves stay in when one above them is picked too, each file once.
        assertEquals(listOf("hidden.jpg", "one.jpg", "secret.jpg", "top.jpg", "two.png"), names("A", "A/B", "A/Private", "A/Private/Deep"))
        assertEquals(listOf("hidden.jpg", "one.jpg", "top.jpg", "two.png"), names("A", "A/Private/Deep"))
    }

    @Test fun aChosenFolderAnEarlierVersionSkippedIsReadAgain() {
        file("A/.nomedia"); file("A/B/one.jpg")
        val skipped = LocalLibraryData.EMPTY.copy(built = 1, locations = listOf(LocalLocation(path("A"), "ok", 1)))
        assertEquals(1, LocalLibraryChanges.check(skipped).added)
        val scanned = LocalLibraryScanner(skipped).scan(listOf(path("A")))
        assertEquals(listOf("one.jpg"), scanned.items.map { it.basename })
        assertEquals(0, LocalLibraryChanges.check(scanned).total)
    }

    @Test fun picturesMusicAndBooksHaveLibrariesAlbumsAndLatestRows() {
        file("Pictures/Trip/beach.jpg"); file("Pictures/Trip/hill.jpg"); file("Pictures/Cats/tom.png")
        file("Music/Blue/01 Intro.mp3"); file("Music/Blue/02 Song.mp3"); file("Music/Red/a.flac")
        file("Books/novel.epub"); file("Books/manual.pdf")
        File(root, "Pictures/Trip/beach.jpg").setLastModified(1_000_000_000_000L)
        File(root, "Pictures/Trip/hill.jpg").setLastModified(1_100_000_000_000L)
        val index = LocalLibraryIndex(scan())
        val home = index.home(JSONObject())
        assertEquals(listOf("lib-photos", "lib-music", "lib-books"), home.getJSONArray("libraries").objects().map { it.getString("id") })
        assertEquals(listOf("photos", "music", "books"), home.getJSONArray("libraries").objects().map { it.getString("collection_type") })
        // Without videos there is nothing for "All" or the category tabs to list.
        assertEquals(0, home.getJSONObject("capabilities").getJSONArray("navigation").length())
        assertFalse(home.getJSONObject("capabilities").getBoolean("all_items"))
        // A folder of pictures is an album, newest picture first; a folder of songs is a record in track order.
        val albums = index.browse(JSONObject().put("library_id", "lib-photos").put("sort", "title").put("direction", "ASC"))
        assertEquals(listOf("Cats", "Trip"), titles(albums))
        val trip = albums.getJSONArray("entries").getJSONObject(1)
        assertEquals("PhotoAlbum", trip.getString("type"))
        val photos = index.browse(JSONObject().put("parent_id", trip.getString("id"))).getJSONArray("entries").objects()
        assertEquals(listOf("hill.jpg", "beach.jpg"), photos.map { it.getString("title") })
        assertEquals("image", photos[0].getString("kind"))
        assertEquals(LocalLibraryIndex.fileUri(path("Pictures/Trip/hill.jpg")), photos[0].getString("uri"))
        assertTrue(photos[0].getBoolean("has_cover"))
        val records = index.browse(JSONObject().put("library_id", "lib-music").put("sort", "title").put("direction", "ASC"))
        assertEquals(listOf("Blue", "Red"), titles(records))
        val songs = index.browse(JSONObject().put("parent_id", records.getJSONArray("entries").getJSONObject(0).getString("id"))).getJSONArray("entries").objects()
        assertEquals(listOf("01 Intro", "02 Song"), songs.map { it.getString("title") })
        assertEquals("audio", songs[0].getString("kind"))
        val books = index.browse(JSONObject().put("library_id", "lib-books").put("sort", "title").put("direction", "ASC")).getJSONArray("entries").objects()
        assertEquals(listOf("manual", "novel"), books.map { it.getString("title") })
        assertEquals(listOf("pdf", "book"), books.map { it.getString("kind") })
        // An item's picture is asked for by its own id, which the index knows.
        val cover = photos[0].getJSONObject("cover_image")
        assertEquals(path("Pictures/Trip/hill.jpg"), index.item(cover.getString("id"))?.path)
        val latest = index.homeLatest().getJSONArray("latest").objects()
        assertEquals(listOf("lib-photos", "lib-music", "lib-books"), latest.map { it.getJSONObject("library").getString("id") })
        assertEquals(3, latest[0].getJSONArray("items").length())
        assertTrue(latest[1].getJSONArray("items").getJSONObject(0).getBoolean("container"))
        assertEquals(8, index.items().size)
    }

    @Test fun photoAlbumUsesTheChosenOrderBeforePagingAndWhenReopening() {
        val numbers = 1..(LocalLibraryIndex.PAGE + 5)
        val pictures = numbers.map { n ->
            // Modification order disagrees with both title directions.
            LocalItem("/Pictures/Trip/$n.jpg", "/Pictures", (n * 17L) % numbers.last, 1, 100, "image")
        }
        val index = LocalLibraryIndex(LocalLibraryData.EMPTY.copy(items = pictures))
        val albums = JSONObject().put("library_id", "lib-photos")
        val album = index.browse(albums).getJSONArray("entries").getJSONObject(0)
        val query = JSONObject().put("library_id", "lib-photos").put("mode", "folders").put("parent_id", album.getString("id"))
        fun read(sort: String, direction: String): List<String> {
            query.put("sort", sort).put("direction", direction)
            return (1..2).flatMap { titles(index.browse(query.put("page", it))) }
        }
        val ascending = numbers.map { "$it.jpg" }
        val newest = pictures.sortedByDescending { it.modified }.map { it.basename }
        assertEquals(newest, read("created_at", "DESC"))
        assertEquals(ascending, read("title", "ASC"))
        assertEquals(ascending.reversed(), read("title", "DESC"))
        assertEquals(ascending, read("title", "ASC"))
        assertEquals(newest.reversed(), read("created_at", "ASC"))
        assertEquals(album.getJSONObject("cover_image").getString("id"),
            index.browse(albums).getJSONArray("entries").getJSONObject(0).getJSONObject("cover_image").getString("id"))
    }

    @Test fun browseMoviesSeriesSeasonsAndFolders() {
        val index = index()
        val movies = index.browse(JSONObject().put("library_id", "lib-movies").put("sort", "title").put("direction", "ASC"))
        assertEquals(listOf("Alien", "Film", "Heat", "The Matrix"), titles(movies))
        assertEquals(2, movies.getJSONArray("entries").objects().single { it.getString("title") == "Film" }.getInt("part_count"))
        val shows = index.browse(JSONObject().put("library_id", "lib-tvshows").put("sort", "title").put("direction", "ASC")).getJSONArray("entries").objects()
        assertEquals(listOf("Dark", "Friends"), shows.map { it.getString("title") })
        assertTrue(shows.all { it.getBoolean("container") && it.getString("type") == "Series" })
        val seasons = index.browse(JSONObject().put("parent_id", shows[0].getString("id")).put("mode", "folders")).getJSONArray("entries").objects()
        assertEquals(listOf("Season 1", "Season 2"), seasons.map { it.getString("title") })
        val episodes = index.browse(JSONObject().put("parent_id", seasons[0].getString("id")))
        assertEquals(listOf("S01E01", "S01E02"), titles(episodes))
        // Friends has one season: its episodes show directly.
        assertEquals(listOf("S01E01", "S01E02"), titles(index.browse(JSONObject().put("parent_id", shows[1].getString("id")))))
        val locations = index.browse(JSONObject().put("library_id", "lib-folders")).getJSONArray("entries").objects()
        assertEquals(1, locations.size)
        val top = index.browse(JSONObject().put("parent_id", locations[0].getString("id"))).getJSONArray("entries").objects()
        assertEquals(listOf("Misc", "Movies", "Shows"), top.map { it.getString("title") })
        val movieFolder = index.browse(JSONObject().put("parent_id", top[1].getString("id"))).getJSONArray("entries").objects()
        assertTrue("folder view lists sub-folders first", movieFolder.first().getBoolean("container"))
        assertTrue(movieFolder.any { it.optString("basename") == "Heat (1995).mp4" })
    }

    @Test fun localServerOrdersEveryLibraryAndNestedListByTitle() {
        sample()
        for (n in listOf(10, 2, 1)) {
            file("Music/Album $n/$n.mp3")
            file("Music/Tracks/$n.mp3")
            file("Books/$n.epub")
            file("Pictures/Album $n/$n.jpg")
            file("Misc/$n.mp4")
            file("Misc/$n VR_180_LR.mp4")
        }
        val index = LocalLibraryIndex(scan())
        fun list(library: String, parent: String = ""): List<JSONObject> {
            val query = JSONObject().put("library_id", "lib-$library").put("parent_id", parent).put("sort", "title")
            fun read(direction: String) = index.browse(query.put("direction", direction)).getJSONArray("entries").objects()
            val up = read("ASC")
            assertTrue("Fixture needs multiple entries in $library/$parent", up.size >= 2)
            val down = read("DESC")
            assertEquals("$library/$parent", up.reversed().map { it.getString("title") }, down.map { it.getString("title") })
            return up
        }
        for (key in listOf("movies", "other", "vr", "books", "photos")) list(key)
        val music = list("music")
        val songs = list("music", music.single { it.getString("title") == "Tracks" }.getString("id"))
        assertEquals(listOf("1", "2", "10"), songs.map { it.getString("title") })
        val shows = list("tvshows")
        val seasons = list("tvshows", shows.first().getString("id"))
        list("tvshows", seasons.first().getString("id"))
        list("tvshows", shows.last().getString("id"))
        val rootId = index.browse(JSONObject().put("library_id", "lib-folders")).getJSONArray("entries").getJSONObject(0).getString("id")
        val folders = list("folders", rootId)
        val mixed = JSONObject().put("parent_id", folders.single { it.getString("title") == "Movies" }.getString("id")).put("sort", "title").put("direction", "DESC")
        // The existing title key ignores a leading English article.
        assertEquals(listOf("Split (2001)", "The Matrix (1999)", "Heat", "Alien"), titles(index.browse(mixed)))
    }

    @Test fun explicitOrderOverridesDefaultTrackOrderAndSortsFolderRootsByTheirContents() {
        val files = listOf("10" to 100L, "2" to 300L, "1" to 200L)
        val data = LocalLibraryData.EMPTY.copy(
            items = files.map { (name, added) -> LocalItem("/Music/$name.mp3", "/Music", 0, 1, added, "audio") },
            locations = files.map { (name, _) -> LocalLocation("/$name") },
            entries = files.map { (name, added) -> LocalEntry(name, "video", "/$name/film.mp4", "/$name", "/$name", 0, 1, added, "Film", "movie") })
        val index = LocalLibraryIndex(data)
        val album = index.browse(JSONObject().put("library_id", "lib-music")).getJSONArray("entries").getJSONObject(0)
        val tracks = JSONObject().put("parent_id", album.getString("id")).put("sort", "created_at").put("direction", "DESC")
        assertEquals(listOf("1", "2", "10"), titles(index.browse(tracks.put("local_default_order", true))))
        tracks.remove("local_default_order")
        assertEquals(listOf("2", "1", "10"), titles(index.browse(tracks)))
        val roots = JSONObject().put("library_id", "lib-folders").put("sort", "title")
        assertEquals(listOf("1", "2", "10"), titles(index.browse(roots.put("direction", "ASC"))))
        assertEquals(listOf("10", "2", "1"), titles(index.browse(roots.put("direction", "DESC"))))
        assertEquals(listOf("2", "1", "10"), titles(index.browse(roots.put("sort", "created_at"))))
    }

    @Test fun videoFolderSortsBeforeSlicingAndKeepsRandomPagesStable() {
        val files = (1..(LocalLibraryIndex.PAGE + 5)).map { n ->
            LocalEntry("v-$n", "video", "/Movies/$n.mp4", "/Movies", "/Movies", 0, 1, 10, "Film $n", "movie",
                year = 2000 + n, rating = 10.0 - n / 10.0)
        }
        val index = LocalLibraryIndex(LocalLibraryData.EMPTY.copy(entries = files))
        val query = JSONObject().put("parent_id", LocalLibraryIds.of("d", "/Movies")).put("direction", "DESC")
        fun pages(sort: String): List<String> {
            query.put("sort", sort)
            return (1..2).flatMap { titles(index.browse(query.put("page", it))) }
        }
        val names = files.map { it.title }
        assertEquals(names.reversed(), pages("title"))
        assertEquals(names.reversed(), pages("date"))
        assertEquals(names, pages("rating100"))
        query.put("random_seed", 7)
        val random = pages("random")
        assertNotEquals(names, random)
        assertEquals(names.toSet(), random.toSet())
        assertEquals(random, pages("random"))
        query.put("q", "Film 1")
        assertEquals(names.filter { it.startsWith("Film 1") }.reversed(), pages("title"))
    }

    @Test fun searchFiltersSortAndPage() {
        val index = index()
        assertEquals(listOf("The Matrix"), titles(index.browse(JSONObject().put("q", "matrix"))))
        assertEquals(listOf("Dark"), titles(index.browse(JSONObject().put("q", "dark").put("library_id", "lib-tvshows"))))
        assertEquals(listOf("The Matrix"), titles(index.browse(JSONObject().put("genres", JSONArray().put("Sci-Fi")))))
        assertEquals(listOf("The Matrix"), titles(index.browse(JSONObject().put("performers", JSONArray().put("Keanu Reeves")))))
        val random = JSONObject().put("library_id", "lib-movies").put("sort", "random").put("random_seed", 7)
        assertEquals(titles(index.browse(random)), titles(index.browse(random)))
        val genres = index.candidates(JSONObject().put("kind", "genres")).getJSONArray("entries").objects().map { it.getString("name") }
        assertEquals(listOf("Mystery", "Sci-Fi"), genres)
        assertEquals(2, index.browse(JSONObject().put("library_id", "lib-movies").put("page", 1)).getInt("page") + 1)
    }

    @Test fun detailPartsUrisFavoritesAndImages() {
        val index = index()
        val film = index.data.entries.single { it.basename == "Film.cd1.avi" }
        val detail = index.detail(film.id)
        assertEquals(2, detail.getJSONArray("parts").length())
        assertEquals(LocalLibraryIndex.fileUri(film.path), detail.getString("uri"))
        val matrix = index.data.entries.single { it.basename == "The.Matrix.1999.1080p.mkv" }
        assertEquals("Keanu Reeves", index.detail(matrix.id).getJSONArray("actors").getJSONObject(0).getString("name"))
        assertTrue(index.imageFile(matrix.id, "Primary")!!.path.endsWith("poster.jpg"))
        val heat = index.data.entries.single { it.basename == "Heat (1995).mp4" }
        assertNull("no poster: the cover comes from the video", index.imageFile(heat.id, "Primary"))
        assertTrue(index.summary(heat).getJSONObject("cover_image").getString("image_tag").startsWith("frame-"))
        val liked = index.withFavorite(matrix.id, true)
        assertEquals(listOf("The Matrix"), titles(liked.browse(JSONObject().put("favorites", true))))
        assertTrue(liked.detail(matrix.id).getBoolean("favorite"))
        assertEquals(heat, index.entryByUri(LocalLibraryIndex.fileUri(heat.path)))
        try { index.detail("v-missing"); fail() } catch (_: MediaServerFailure) {}
    }

    @Test fun fileUrisMatchAndroidEncoding() {
        assertEquals("file:///storage/emulated/0/Movies/%E7%94%B5%E5%BD%B1%20A%2BB%23.mkv", LocalLibraryIndex.fileUri("/storage/emulated/0/Movies/电影 A+B#.mkv"))
        assertEquals("/storage/emulated/0/Movies/电影 A+B#.mkv", LocalLibraryIndex.filePath("file:///storage/emulated/0/Movies/%E7%94%B5%E5%BD%B1%20A%2BB%23.mkv"))
        assertNull(LocalLibraryIndex.filePath("file:///storage/../etc/x"))
        assertNull(LocalLibraryIndex.filePath("content://x/y"))
        assertNull(LocalLibraryIndex.filePath("file:///a/%zz"))
        assertTrue(LocalLibraryIds.of("v", "/a").matches(Regex("[A-Za-z0-9-]{1,64}")))
    }

    // ---- Seek-bar stills next to a file ----

    private fun bif(frames: Int, interval: Int = 10000): ByteArray {
        val bodies = (0 until frames).map { "frame-$it".toByteArray() }
        val start = 64 + (frames + 1) * 8
        val buffer = ByteBuffer.allocate(start + bodies.sumOf { it.size }).order(ByteOrder.LITTLE_ENDIAN)
        buffer.put(byteArrayOf(0x89.toByte(), 0x42, 0x49, 0x46, 0x0d, 0x0a, 0x1a, 0x0a)).putInt(0).putInt(frames).putInt(interval)
        buffer.position(64)
        var offset = start
        bodies.forEachIndexed { index, body -> buffer.putInt(index).putInt(offset); offset += body.size }
        buffer.putInt(-1).putInt(offset)
        bodies.forEach { buffer.put(it) }
        return buffer.array()
    }

    /** Just enough of a JPEG for its size to be read. */
    private fun jpeg(width: Int, height: Int) = byteArrayOf(0xFF.toByte(), 0xD8.toByte(), 0xFF.toByte(), 0xE0.toByte(), 0, 4, 0, 0,
        0xFF.toByte(), 0xC0.toByte(), 0, 17, 8, (height shr 8).toByte(), height.toByte(), (width shr 8).toByte(), width.toByte(), 3) + ByteArray(12)

    @Test fun embyBifBesideTheVideo() {
        val video = file("Movies/Heat (1995).mp4")
        File(video.parentFile, "Heat (1995)-320-10.bif").writeBytes(bif(5))
        val result = LocalLibraryPreview.preview(video, 25000)
        assertTrue(result.getBoolean("available"))
        assertEquals(2, result.getInt("index"))
        assertEquals("frame-2", String(Base64.getDecoder().decode(result.getString("image"))))
        assertFalse(LocalLibraryPreview.preview(file("Movies/Other.mp4"), 0).getBoolean("available"))
    }

    @Test fun jellyfinTrickplayBesideTheVideo() {
        val video = file("Shows/Ep.mkv")
        val folder = File(root, "Shows/Ep.trickplay/320 - 2x2").apply { mkdirs() }
        File(folder, "0.jpg").writeBytes(jpeg(640, 360))
        File(folder, "1.jpg").writeBytes(jpeg(640, 180))
        val cuts = mutableListOf<List<Int>>()
        MediaServerPreview.crop = { _, x, y, w, h -> cuts.add(listOf(x, y, w, h)); "cut".toByteArray() }
        val tiles = LocalLibraryPreview.trickplay(video)!!.second
        assertEquals(6, tiles.count); assertEquals(180, tiles.height)
        val result = LocalLibraryPreview.preview(video, 55000)
        assertEquals(5, result.getInt("index"))
        assertEquals(listOf(320, 0, 320, 180), cuts.single())
        assertEquals(50000, result.getLong("start_ms"))
        assertEquals(640 to 360, LocalLibraryPreview.jpegSize(jpeg(640, 360)))
    }

    @Test fun picturesCountFilesSeparatelyFromFinishedJobsAndNotifyOnlyNewSuccesses() {
        fun job(id: String) = LocalLibrary.CoverJob(id, "audio", "$id.jpg", "$id.none") { true }
        val jobs = listOf("cached", "missing", "failed", "new", "unreadable").map(::job)
        val pass = LocalLibrary.Covers(jobs, setOf("cached.jpg", "missing.none", "stale.jpg"), setOf("failed.jpg"))
        assertEquals(5, pass.total)
        assertEquals(3, pass.done)
        assertEquals(1, pass.generated)
        assertEquals(listOf("new", "unreadable"), pass.pending.map { it.id })
        assertEquals(0, pass.takeAdded().length())
        pass.finish(pass.pending.first(), true)
        pass.finish(pass.pending.last(), false)
        assertEquals(5, pass.done)
        assertEquals(2, pass.generated)
        assertEquals("[\"new\"]", pass.takeAdded().toString())
        assertEquals(0, pass.takeAdded().length())
    }

    @Test fun bothViewsUseTheSameVersionOfEachCover() {
        file("Music/test.mp3"); file("Books/test.pdf"); file("Pictures/test.jpg")
        val index = index()
        for (video in index.data.entries) {
            val image = index.primaryImage(video)
            assertEquals(index.summary(video).getJSONObject("cover_image").toString(), image.toString())
            assertEquals(video.id, image.getString("id"))
            assertEquals(video.poster?.tag ?: "frame-${video.modified}-${video.size}", image.getString("image_tag"))
        }
        for (item in index.items()) {
            val image = index.itemImage(item)
            assertEquals(index.itemNode(item).getJSONObject("cover_image").toString(), image.toString())
            assertEquals(itemId(item), image.getString("id"))
            assertEquals("art-${item.modified}-${item.size}", image.getString("image_tag"))
        }
    }

    @Test
    fun backgroundPicturesReportTheirStateAndRestAsLongAsTheyWork() {
        assertEquals("done", LocalLibrary.coverStateName(10, 10, stopped = true, playing = true, running = false))
        assertEquals("done", LocalLibrary.coverStateName(0, 0, stopped = false, playing = false, running = false))
        assertEquals("stopped", LocalLibrary.coverStateName(3, 10, stopped = true, playing = true, running = true))
        assertEquals("paused", LocalLibrary.coverStateName(3, 10, stopped = false, playing = true, running = true))
        assertEquals("paused", LocalLibrary.coverStateName(3, 10, stopped = false, playing = true, running = false))
        assertEquals("waiting", LocalLibrary.coverStateName(3, 10, stopped = false, playing = false, running = false))
        assertEquals("running", LocalLibrary.coverStateName(3, 10, stopped = false, playing = false, running = true))
        // At most half the time goes to the pictures, with a short floor and a bounded wait.
        assertEquals(LocalLibrary.REST_MIN_MS, LocalLibrary.rest(5))
        assertEquals(800L, LocalLibrary.rest(800))
        assertEquals(LocalLibrary.REST_MAX_MS, LocalLibrary.rest(60_000))
    }
}
