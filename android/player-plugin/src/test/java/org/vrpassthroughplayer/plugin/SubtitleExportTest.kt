package org.vrpassthroughplayer.plugin

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File
import java.nio.file.AccessDeniedException

class SubtitleExportTest {
    @get:Rule val temp = TemporaryFolder()
    private val raw = "1\r\n00:00:01,000 --> 00:00:02,000\r\nПривет!\r\n".toByteArray()
    private val video = "剧集 #100%.S01E02.mkv"
    private val name = "剧集 #100%.S01E02.ru.srt"
    private val store by lazy { DownloadedSubtitleStore(temp.newFolder()) }
    private val cache by lazy { temp.newFolder() }
    private val uri by lazy {
        store.link("a", JSONObject().put("format", "srt").put("language", "ru").put("label", "remote/../release")
            .put("work", "tv/1/1/2").put("ref", "1"), raw)
    }

    private fun save(target: SubtitleExport.Target?, key: String = "a", stop: CloudCancellation = CloudCancellation()) =
        SubtitleExport.run(store, key, uri, target, cache, stop)

    @Test fun localCopyIsIndependentAndNeverReplacesAnExistingFile() {
        val parent = temp.newFolder()
        val target = SubtitleExport.Target(video) { input, stop -> SubtitleExport.writeLocal(parent, input, stop) }
        val file = File(parent, name)
        assertEquals(name, save(target).getString("exported"))
        assertArrayEquals(raw, file.readBytes())
        assertEquals(mapOf(name to uri), store.exports("a"))
        assertEquals("export_exists", save(target).getString("error"))
        file.writeText("external edits")
        assertEquals("export_exists", save(target).getString("error"))
        assertEquals("external edits", file.readText())
        assertTrue(cache.list()!!.isEmpty())
        store.remove("a", uri)
        assertTrue(store.exports("a").isEmpty())
        assertTrue(file.exists())
    }

    @Test fun publishOnlyOwnedRawBytesUnderVideoNameAndClearStaging() {
        var calls = 0
        val target = SubtitleExport.Target(video) { input, _ ->
            calls++
            assertTrue(input.unchanged())
            assertEquals(name, input.file.name)
            assertArrayEquals(raw, input.file.readBytes())
            "copied"
        }
        assertEquals("export_missing", save(target, "b").getString("error"))
        assertEquals("export_source", save(null).getString("error"))
        assertTrue(save(target, stop = CloudCancellation().apply { cancel() }).has("error"))
        assertEquals(0, calls)
        assertEquals(name, save(target).getString("exported"))
        assertEquals(1, calls)
        store.link("b", store.find("tv/1/1/2", "1")!!, null)
        assertTrue(store.exports("b").isEmpty())
        assertTrue(cache.list()!!.isEmpty())
        File(store.open("a", uri).location).writeText("bad")
        assertEquals("export_missing", save(target).getString("error"))
        assertEquals(1, calls)
    }

    @Test fun failedUploadsKeepDownloadAndReportActionableErrors() {
        for ((result, code) in mapOf("exists" to "export_exists", "folder" to "export_folder",
            "check" to "export_check", "failed" to "export_failed", "changed" to "export_failed",
            "denied" to "export_denied", "disabled" to "export_disabled", "login" to "export_login")) {
            val reply = save(SubtitleExport.Target(video) { _, _ ->
                when (result) {
                    "denied" -> throw AccessDeniedException("private")
                    "disabled" -> throw SubtitleExport.Failure("export_disabled")
                    "login" -> throw CloudFailure("cloud_login_required")
                    else -> result
                }
            })
            assertEquals(code, reply.getString("error"))
            assertFalse(reply.toString().contains("private"))
            assertTrue(cache.list()!!.isEmpty() && store.exports("a").isEmpty())
            assertArrayEquals(raw, File(store.open("a", uri).location).readBytes())
        }
    }

    @Test fun namesAreBoundToRealVideoAndValidatedSubtitleMetadata() {
        assertEquals("M.zh-Hant.ass", SubtitleExport.name("M.mkv", "zh-Hant", "ass"))
        assertEquals("M.und.vtt", SubtitleExport.name("M.mp4", "../../bad", "vtt"))
        for (bad in listOf("../movie.mp4", "movie.strm", "movie.iso", "A".repeat(250) + ".mkv", ".mp4"))
            assertThrows(SubtitleExport.Failure::class.java) { SubtitleExport.name(bad, "ru", "srt") }
    }

    @Test fun identicalCopyDoesNotUseOneOfEightSlotsButEditsRemainVisible() {
        val parent = temp.newFolder()
        val movie = File(parent, video).also { it.writeText("video") }
        val target = SubtitleExport.Target(video) { input, stop -> SubtitleExport.writeLocal(parent, input, stop) }
        save(target)
        val records = store.exports("a")
        val skip: (SidecarSubtitles.Track) -> Boolean = { track ->
            records[track.title]?.let { SubtitleExport.matches(track, it) } == true
        }
        fun children() = parent.listFiles()!!.map { CloudFile(it.name, false, it.length(), "/"+it.name) }
        fun cloud() = SidecarSubtitles.forCloud("/$video", children(), skip) { File(parent, it.name).absolutePath }
        for (i in 1..8) File(parent, video.substringBeforeLast('.') + ".z$i.srt").writeText("another track")
        val local = SidecarSubtitles.forLocal(movie, skip)
        assertEquals(8, local.size)
        assertFalse(local.any { it.title == name })
        assertEquals(local, cloud())
        File(parent, name).writeText("external changes")
        assertEquals(name, cloud().first().title)
        assertEquals(name, SidecarSubtitles.forLocal(movie, skip).first().title)
    }

    private class Drive(val entries: Map<String, List<CloudFile>>) : CloudClient {
        override fun page(path: String, offset: Int, refresh: Boolean): CloudPage {
            assertTrue(refresh)
            return CloudPage(entries.getValue(path), -1)
        }
        override fun list(path: String): List<CloudFile> = error("unbounded list")
        override fun find(path: String): CloudFile = error("unverified path")
        override fun resolve(file: CloudFile): CloudLink = error("no playback URL")
    }

    @Test fun verifyParentAndPlayingFileForHistoryAndNormalOpens() {
        val movie = CloudFile(video, false, 100, "/shows/$video", modified = 42, objectId = "123")
        val folder = CloudFile("shows", true, 0, "/shows", objectId = "45")
        val drive = Drive(mapOf("/" to listOf(folder), "/shows" to listOf(movie)))
        val ids = ArrayList<String>()
        assertEquals("45", SubtitleExport.cloudFolder(movie, "") { ids.add(it); drive })
        assertEquals(listOf("", "45"), ids)
        assertEquals("45", SubtitleExport.cloudFolder(movie, "45") { assertEquals("45", it); drive })
        val root = CloudFile(video, false, 100, "/$video")
        assertEquals("", SubtitleExport.cloudFolder(root, "") { Drive(mapOf("/" to listOf(root))) })
        for (wrong in listOf(emptyList(), listOf(movie, movie),
            listOf(CloudFile(video, false, 100, movie.id, objectId = "124")),
            listOf(CloudFile(video, false, 99, movie.id, objectId = "123")))) {
            assertThrows(SubtitleExport.Failure::class.java) {
                SubtitleExport.cloudFolder(movie, "45") { Drive(mapOf("/shows" to wrong)) }
            }
        }
    }

    @Test fun aPlayedFilmIsTheSameFileWhateverTimeTheDriveGivesForIt() {
        fun place(played: CloudFile, found: CloudFile) = SubtitleExport.cloudFolder(played, "45") { Drive(mapOf("/shows" to listOf(found))) }
        fun film(modified: Long, objectId: String, size: Long = 100) = CloudFile(video, false, size, "/shows/$video", modified = modified, objectId = objectId)
        // 115: opening a film and finding it by name report two different times for one ID.
        assertEquals("45", place(film(42, "123"), film(99, "123")))
        assertThrows(SubtitleExport.Failure::class.java) { place(film(42, "123"), film(42, "124")) }
        assertThrows(SubtitleExport.Failure::class.java) { place(film(42, "123"), film(99, "123", 101)) }
        // A drive that names files by path alone has nothing but size and time to go by.
        val path = "/shows/$video"
        assertEquals("45", place(film(42, path), film(42, path)))
        assertThrows(SubtitleExport.Failure::class.java) { place(film(42, path), film(99, path)) }
        assertThrows(SubtitleExport.Failure::class.java) { place(film(42, "123"), film(99, "")) }
    }

    @Test fun aFilmThatIsNotOpenIsPlacedByItsPathAlone() {
        val movie = CloudFile(video, false, 100, "/shows/$video", modified = 42, objectId = "123")
        val folder = CloudFile("shows", true, 0, "/shows", objectId = "45")
        val drive = Drive(mapOf("/" to listOf(folder), "/shows" to listOf(movie)))
        val ids = ArrayList<String>()
        assertEquals("45", SubtitleExport.cloudFolder(movie.id, "") { ids.add(it); drive })
        assertEquals(listOf("", "45"), ids)
        assertEquals("45", SubtitleExport.cloudFolder(movie.id, "45") { assertEquals("45", it); drive })
        assertEquals("", SubtitleExport.cloudFolder("/$video", "") { Drive(mapOf("/" to listOf(CloudFile(video, false, 100, "/$video")))) })
        // Missing, two of the name, a folder of the name, an empty file: nothing is written beside any of them.
        for (wrong in listOf(emptyList(), listOf(movie, movie), listOf(CloudFile(video, true, 0, movie.id, objectId = "9")),
            listOf(CloudFile(video, false, 0, movie.id, objectId = "123")))) {
            assertThrows(SubtitleExport.Failure::class.java) {
                SubtitleExport.cloudFolder(movie.id, "45") { Drive(mapOf("/shows" to wrong)) }
            }
        }
    }

    private fun row(id: String, name: String = video, folder: Boolean = false) = JSONObject()
        .put("id", id).put("name", name).put("is_dir", folder).put("size", if (folder) 0 else 100)

    private fun drive115(provider: String = CloudDrive.OPEN115, search: JSONArray = JSONArray(),
                         list: (String, Int) -> Pair<Int, JSONArray>): (String) -> CloudClient = { folder ->
        OpenListBackend.Client("/12345678-1234-1234-1234-123456789abc", provider, folder) { _, route, body ->
            val dir = body!!.getString("path")
            assertEquals(if (dir == "/") "" else "45", body.getString("folder_id"))
            val data = when (route) {
                "/matches115" -> JSONObject().put("content", search)
                "/list115" -> {
                    val offset = body.getInt("offset")
                    assertEquals(200, body.getInt("page_size"))
                    assertEquals(offset == 0, body.getBoolean("refresh"))
                    val (total, rows) = list(dir, offset)
                    JSONObject().put("total", total).put("content", rows)
                }
                else -> error(route)
            }
            JSONObject().put("data", data)
        }
    }

    @Test fun missing115SearchHitIsCheckedInTheOriginalDirectoryForToolboxAndPlayback() {
        val movie = CloudFile(video, false, 100, "/shows/$video", objectId = "123")
        for (provider in listOf(CloudDrive.OPEN115, CloudDrive.CLIENT115)) {
            val drive = drive115(provider) { dir, offset ->
                when (dir) {
                    "/" -> 1 to JSONArray().put(row("45", "shows", true))
                    "/shows" -> 2 to JSONArray().put(if (offset == 0) row("99", "other.mp4") else row("123"))
                    else -> error(dir)
                }
            }
            assertEquals("45", SubtitleExport.cloudFolder(movie.id, "", drive))
            assertEquals("45", SubtitleExport.cloudFolder(movie, "45", drive))
            val other = CloudFile(video, false, 100, movie.id, objectId = "124")
            assertThrows(SubtitleExport.Failure::class.java) { SubtitleExport.cloudFolder(other, "45", drive) }
        }
    }

    @Test fun failed115SearchReadsTheFolderButAnAnswerStands() {
        fun drive(answer: () -> JSONObject): (String) -> CloudClient = { folder ->
            OpenListBackend.Client("/12345678-1234-1234-1234-123456789abc", CloudDrive.OPEN115, folder) { _, route, _ ->
                if (route == "/matches115") CloudDiagnostics.checkCore(answer(), route)
                JSONObject().put("data", JSONObject().put("total", 1).put("content", JSONArray().put(row("123"))))
            }
        }
        fun reply(detail: String, reason: String = "") = JSONObject().put("code", 500).put("message", "Cloud request failed")
            .put("error_detail", detail).put("error_reason", reason)
        val movie = "/shows/$video"
        assertEquals("45", SubtitleExport.cloudFolder(movie, "45", drive { reply("matches115.search\n115 code: 990002, message: busy") }))
        for ((detail, reason) in listOf("matches115.search\ncloud parent changed; refresh the folder: object not found" to "cloud_file_missing",
            "matches115.search\nsign in required" to "")) {
            assertThrows(CloudFailure::class.java) { SubtitleExport.cloudFolder(movie, "45", drive { reply(detail, reason) }) }
        }
        // A report names the step and 115's own number, never a path or a message.
        val busy = assertThrows(CloudFailure::class.java) {
            CloudDiagnostics.checkCore(reply("matches115.search\n115 code: 990002, message: /shows/$video"), "/matches115")
        }
        assertEquals("reason=cloud_unavailable http=0 step=matches115.search provider=990002", SubtitleExport.label(busy))
        assertEquals("type=IOException", SubtitleExport.label(java.io.IOException("/shows/$video")))
    }

    @Test fun neverPickTheFirst115HitFromAnAmbiguousOrIncompleteDirectory() {
        fun failed(drive: (String) -> CloudClient) = assertThrows(SubtitleExport.Failure::class.java) {
            SubtitleExport.cloudFolder("/shows/$video", "45", drive)
        }.code
        val first = row("123")
        val other = row("124")
        assertEquals("45", SubtitleExport.cloudFolder("/shows/$video", "45",
            drive115(search = JSONArray().put(first)) { _, _ -> error("unnecessary listing") }))
        assertEquals("export_changed", failed(drive115(search = JSONArray().put(first).put(other)) { _, _ -> error("ambiguous") }))
        assertEquals("export_large", failed(drive115 { _, _ -> 1001 to JSONArray().put(first) }))
        for (last in listOf(other, row("123", "other.mp4"), row("", video))) {
            assertEquals("export_changed", failed(drive115 { _, offset -> 2 to JSONArray().put(if (offset == 0) first else last) }))
        }
        assertEquals("export_changed", failed(drive115 { _, offset ->
            if (offset == 0) 2 to JSONArray().put(first) else 3 to JSONArray().put(row("125", "other.mp4"))
        }))
    }

    @Test fun generatedSubtitlesBecomeNumberedSrtBesideTheFilm() {
        val cues = listOf(ListeningPolicy.Cue(1.0, 2.5, "こんにちは"), ListeningPolicy.Cue(3.0, 3.0, "empty span"),
            ListeningPolicy.Cue(3661.25, 3662.0, "  two\n lines "), ListeningPolicy.Cue(4000.0, 4001.0, "untranslated"))
        val text = SubtitleExport.srt(cues) { if (it.text == "untranslated") "" else it.text }
        assertEquals("1\n00:00:01,000 --> 00:00:02,500\nこんにちは\n\n2\n01:01:01,250 --> 01:01:02,000\ntwo\nlines\n\n", String(text))
        val parent = temp.newFolder()
        val target = SubtitleExport.Target(video) { input, stop -> SubtitleExport.writeLocal(parent, input, stop) }
        assertEquals("剧集 #100%.S01E02.zh-Hans.srt", SubtitleExport.generated(target, "zh-Hans", text, cache, CloudCancellation()))
        assertArrayEquals(text, File(parent, "剧集 #100%.S01E02.zh-Hans.srt").readBytes())
        fun code(action: () -> Unit) = try { action(); "" } catch (e: SubtitleExport.Failure) { e.code }
        assertEquals("export_exists", code { SubtitleExport.generated(target, "zh-Hans", text, cache, CloudCancellation()) })
        // A translation done again takes the place of the file left before, and of nothing else.
        val saved = File(parent, "剧集 #100%.S01E02.zh-Hans.srt")
        val again = "1\n00:00:01,000 --> 00:00:02,500\n你好，再译一次\n\n".toByteArray()
        val swap = SubtitleExport.Target(video, { input, stop, size -> SubtitleExport.replaceLocal(parent, input, stop, size) }) {
            input, stop -> SubtitleExport.writeLocal(parent, input, stop) }
        fun left(bytes: ByteArray, size: Int = bytes.size) = mapOf(saved.name to SubtitleExport.Left(size.toLong(), DownloadedSubtitleStore.digest(bytes)))
        fun put(place: SubtitleExport.Target, bytes: ByteArray, known: Map<String, SubtitleExport.Left> = emptyMap(), swap: Boolean = true, now: Long = 0) =
            SubtitleExport.generated(place, "zh-Hans", bytes, cache, CloudCancellation(), known, swap, now)
        assertEquals("export_exists", code { put(target, again, left(text)) })
        assertEquals("export_exists", code { put(swap, again) })
        assertEquals("export_exists", code { put(swap, again, left(text), false) })
        assertEquals("export_exists", code { put(swap, again, left(text, text.size + 1)) })
        assertEquals("export_exists", code { put(swap, text, left(text)) })
        assertArrayEquals(text, saved.readBytes())
        assertEquals(saved.name, put(swap, again, left(text)))
        assertArrayEquals(again, saved.readBytes())
        assertEquals(listOf(saved.name), parent.list()!!.toList())
        saved.writeText("edited by hand")
        assertEquals("export_exists", code { put(swap, text, left(again)) })
        assertEquals("edited by hand", saved.readText())
        // A drive cannot swap files: new text goes beside a taken name, under one with the time in it.
        val drive = SubtitleExport.Target(video, dated = true) { input, stop -> SubtitleExport.writeLocal(parent, input, stop) }
        val stamp = java.text.SimpleDateFormat("yyyyMMdd-HHmmss", java.util.Locale.US).format(java.util.Date(86_400_000L * 20000))
        val dated = "剧集 #100%.S01E02.$stamp.zh-Hans.srt"
        assertEquals(dated, put(drive, again, left(text), now = 86_400_000L * 20000))
        assertArrayEquals(again, File(parent, dated).readBytes()); assertEquals("edited by hand", saved.readText())
        // Saving the same text again adds nothing; once that file is gone it returns under its own name.
        val records = left(text) + (dated to SubtitleExport.Left(again.size.toLong(), DownloadedSubtitleStore.digest(again)))
        assertEquals("export_exists", code { put(drive, again, records, now = 86_400_000L * 20001) })
        assertEquals(setOf(saved.name, dated), parent.list()!!.toSet())
        assertTrue(File(parent, dated).delete())
        assertEquals(dated, put(drive, again, records, now = 86_400_000L * 20001))
        assertTrue(File(parent, dated).delete())
        assertEquals("export_name", code { SubtitleExport.name(video, "ja", "srt", "../x") })
        assertTrue(saved.delete())
        assertEquals("copied", SubtitleExport.replaceLocal(parent, CopyInput(File(cache, saved.name).also { it.writeBytes(text) }, text.size.toLong(), File(cache, saved.name).lastModified()), CloudCancellation(), 9))
        assertArrayEquals(text, saved.readBytes()); assertTrue(File(cache, saved.name).delete())
        assertEquals("export_source", code { SubtitleExport.generated(null, "ja", text, cache, CloudCancellation()) })
        assertEquals("export_missing", code { SubtitleExport.generated(target, "ja", ByteArray(0), cache, CloudCancellation()) })
        assertEquals("export_denied", code { SubtitleExport.generated(SubtitleExport.Target(video) { _, _ -> throw AccessDeniedException("x") }, "ja", text, cache, CloudCancellation()) })
        assertEquals(0, cache.listFiles()!!.size)
    }
}
