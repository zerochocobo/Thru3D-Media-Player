package org.vrpassthroughplayer.plugin

import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File
import java.net.HttpURLConnection
import java.net.URL

class SidecarSubtitlesTest {
    @get:Rule val episodeFixture = TemporaryFolder()

    @Test fun pickerFiltersFilesAndKeepsDirectoriesWithoutExposingUnsupportedFormats() {
        val rows = org.json.JSONArray().put(org.json.JSONObject().put("title", "Subtitles").put("container", true))
        for (name in listOf("字幕.SRT", "film.ass", "film.ssa", "film.vtt", "film.smi", "film.sami", "film.sub", "film.mp4", "film.sup", "film.idx", ".hidden.srt", "../bad.srt"))
            rows.put(org.json.JSONObject().put("title", name).put("container", false))
        val filtered = SidecarSubtitles.directoryEntries(rows)
        // An IDX stands for the SUB of its name as well.
        assertEquals(listOf("Subtitles", "字幕.SRT", "film.ass", "film.ssa", "film.vtt", "film.smi", "film.sami", "film.sup", "film.idx"),
            (0 until filtered.length()).map { filtered.getJSONObject(it).getString("title") })
        assertTrue(filtered.getJSONObject(0).getBoolean("container"))
    }

    @Test fun externalSourcesAcceptOnlySubtitleFilesFromSupportedLibraryLocations() {
        for (uri in listOf("file:///storage/emulated/0/Subtitles/film.srt", "smb://saved/share/Subtitles/film.ass", "cloud://saved/Subtitles/film.srt", "usb://session/disk/film.srt",
            "content://com.android.externalstorage.documents/tree/ABCD%3A/document/ABCD%3Afilm.srt"))
            assertEquals(if (uri.endsWith(".ass")) "film.ass" else "film.srt", SidecarSubtitles.sourceName(uri))
        assertEquals("notes:film.srt", SidecarSubtitles.sourceName("file:///storage/notes:film.srt"))
        val smb = java.net.URI("smb", "saved", "/share/字幕 #1.srt", null).toASCIIString()
        assertEquals("字幕 #1.srt", SidecarSubtitles.sourceName(smb))
        assertEquals("/share/字幕 #1.srt", java.net.URI(smb).path)
        for (uri in listOf("https://server/film.srt", "smb://user:password@server/share/film.srt", "file://server/film.srt", "cloud://saved/../film.srt", "cloud://saved/%2e%2e/film.srt", "cloud://saved/film.mp4", "cloud://saved/film.pgs", "cloud://saved/film.srt?token=x", "content://other/document/film.srt"))
            assertThrows(uri, Exception::class.java) { SidecarSubtitles.sourceName(uri) }
    }

    @Test fun manualCandidatesIncludeUnrelatedNamesAndAllMatchingVersionsWithoutOpeningFiles() {
        val variants = (1..30).map { "film.$it.srt" }
        val names = variants + listOf("different release.ass", "字幕.SRT", "film.srt/", "../escape.srt", "folder\\escape.srt", ".hidden.srt", "film.zip", "film.idx", "film.sup", "bad\n.srt")
        val selected = SidecarSubtitles.files(names + names)
        assertEquals(34, selected.size)
        assertTrue(selected.containsAll(variants))
        assertTrue(selected.containsAll(listOf("different release.ass", "字幕.SRT", "film.idx", "film.sup")))
        assertEquals(8, SidecarSubtitles.select("film.mp4", names).size)
    }

    @Test fun directoryCapabilitiesKeepTheOriginalSourceIncludingUnescapedSpaces() {
        for (uri in listOf("file:///storage/Film name.mp4", "usb://disk/Film%20name.mp4", "smb://saved/share/Film name.mp4", "cloud://saved/Film%20name.mp4",
            "content://com.android.externalstorage.documents/tree/ABCD%3AFilms/document/ABCD%3AFilms%2Ffilm.mp4"))
            assertTrue(uri, SidecarSubtitles.supportsDirectory(uri))
        for (uri in listOf("http://example.test/film.mp4", "https://example.test/film.mp4", "dlna://saved/123", "medialib://saved/123", "content://media/external/video/42"))
            assertFalse(uri, SidecarSubtitles.supportsDirectory(uri))
    }

    @Test fun exactSrtThenAssRemainFirstEvenWithManyVariants() {
        val names = (1..20).map { "film.$it.ass" } + listOf("film.ssa", "FILM.ASS", "film.SRT")
        assertEquals(listOf("film.SRT", "FILM.ASS"), SidecarSubtitles.select("film.mkv", names).take(2))
    }

    @Test fun dlnaProxyKeepsTheOriginalFilenameWhenTheDisplayTitleIsALanguageLabel() {
        MediaServerClientTest.Fixture { _, _, _ ->
            MediaServerClientTest.Reply(body = "1\n00:00:00,000 --> 00:00:02,000\n字幕\n".toByteArray())
        }.use { fixture ->
            val link = MediaSubtitleLink(java.net.URI(fixture.url + "/%E5%BD%B1%E7%89%87%20%40SBS.srt?token=fixture"), "zh · SRT")
            val tracks = SidecarSubtitles.forDlna(listOf(link)) { source, name ->
                source.close()
                assertEquals("影片 @SBS.srt", name)
                "fixture-stream/$name"
            }
            assertEquals("zh · SRT", tracks.single().title)
            assertEquals("fixture-stream/影片 @SBS.srt", tracks.single().location)
        }
    }

    @Test fun localCompanionsKeepTheirFilenameAndReadablePath() {
        val folder = java.nio.file.Files.createTempDirectory("subtitle-sidecars").toFile()
        try {
            val video = java.io.File(folder, "影片 @SBS.mkv").apply { writeText("fixture") }
            for (name in listOf("影片 @SBS.ass", "影片 @SBS.srt", "影片 @SBS.en.vtt", "other.srt", "影片 @SBS.sup"))
                java.io.File(folder, name).writeText("fixture")
            java.io.File(folder, "影片 @SBS.folder.sub").mkdir()
            val tracks = SidecarSubtitles.forLocal(video)
            assertEquals(listOf("影片 @SBS.srt", "影片 @SBS.ass", "影片 @SBS.en.vtt"), tracks.map { it.title })
            assertTrue(tracks.all { java.io.File(it.location).readText() == "fixture" })
        } finally {
            check(folder.canonicalFile.parentFile == java.io.File(System.getProperty("java.io.tmpdir")).canonicalFile)
            folder.deleteRecursively()
        }
    }

    @Test fun localEpisodeFoldersKeepIdenticalLanguageNamesBoundToTheCurrentVideo() {
        val languages = listOf("2_Korean.srt", "3_English.srt", "4_Chinese.srt", "5_Japanese.srt")
        val subs = episodeFixture.newFolder("sUbS")
        fun cue(text: String) = "1\n00:00:00,100 --> 00:00:01,900\n$text\n"
        val videos = (1..2).map { number ->
            val stem = "剧集 #1 S01Ep0$number"
            val folder = File(subs, stem.replace("Ep", "EP")).apply { check(mkdir()) }
            File(episodeFixture.root, "$stem.srt").writeText(cue("same-directory $number"))
            for (name in languages) File(folder, name).writeText(cue("episode $number $name"))
            File(folder, "$stem.srt").writeText(cue("duplicate of current same-directory name"))
            File(folder, "0_Empty.srt").createNewFile()
            File(folder, "0_Directory.srt").mkdir()
            File(folder, "Notes.txt").writeText("not a subtitle")
            File(episodeFixture.root, "$stem.mp4").apply { writeText("fixture") }
        }
        File(subs, "剧集 #1 S01Ep020").apply {
            check(mkdir())
            File(this, "6_WrongEpisode.srt").writeText(cue("different episode"))
        }
        for (index in listOf(0, 1, 0)) {
            val video = videos[index]
            val sameDirectoryName = "${video.nameWithoutExtension}.srt"
            val tracks = SidecarSubtitles.forLocal(video)
            assertEquals(listOf(sameDirectoryName) + languages, tracks.map { it.title })
            val expected = listOf("same-directory ${index + 1}") + languages.map { "episode ${index + 1} $it" }
            assertEquals(expected.map(::cue), tracks.map { File(it.location).readText() })
        }
    }

    @Test fun optionalEpisodeLookupKeepsExistingTracksAndHonorsTheNativeTrackLimit() {
        val stem = "Series S01Ep01"
        val siblings = (1..7).map { "$stem.$it.srt" }
        val children = listOf("1_English.srt", "2_Chinese.srt")
        val opened = mutableListOf<String>()
        val tracks = SidecarSubtitles.forDirectoryVideo("$stem.mp4",
            list = { path -> when (path) {
                "" -> siblings + "Subs/"
                "Subs" -> listOf("$stem/", "Series S01Ep02/")
                "Subs/$stem" -> children
                else -> error("Unexpected directory: $path")
            } },
            isDirectory = { _, entry -> entry.endsWith('/') },
            open = { path, name ->
                opened.add(name)
                SidecarSubtitles.Track("$path/$name", name)
            })
        assertEquals(siblings + children.first(), tracks.map { it.title })
        assertEquals(tracks.map { it.title }, opened)

        val inaccessible = SidecarSubtitles.forDirectoryVideo("$stem.mp4",
            list = { path ->
                if (path.isNotEmpty()) throw java.nio.file.AccessDeniedException(path)
                siblings + "Subs/"
            },
            isDirectory = { _, entry -> entry.endsWith('/') },
            open = { path, name -> SidecarSubtitles.Track("$path/$name", name) })
        assertEquals(siblings, inaccessible.map { it.title })
    }

    @Test fun sitestMatchesOnlyTheSelectedPart() {
        val stem = "4k2.com@sivr00434_8k_part1"
        val names = listOf("$stem.mp4", "$stem.srt", "$stem.si.mix.m4a", "$stem.si.wav",
            "$stem.clone/", "4k2.com@sivr00434_8k_part2.srt", "${stem}0.srt", "${stem}_old.srt")
        assertEquals(listOf("$stem.srt"), SidecarSubtitles.select("$stem.mp4", names))
    }

    @Test fun languageVariantsAndCaseAreSupportedWithExactMatchFirst() {
        assertEquals(listOf("Film.SRT", "film.en.ass", "film.zh-CN.vtt"),
            SidecarSubtitles.select("film.mp4", listOf("film.zh-CN.vtt", "film.en.ass", "Film.SRT", "film.srt/")))
        assertTrue(SidecarSubtitles.select(".mp4", listOf(".srt")).isEmpty())
        assertEquals(8, SidecarSubtitles.select("film.mp4", (1..20).map { "film.$it.srt" }).size)
    }

    @Test fun subtitleProxyPreservesUtf8AndRevokesOnClose() {
        val bytes = "1\n00:00:01,000 --> 00:00:02,000\n字幕测试\n".toByteArray(Charsets.UTF_8)
        LocalStreamServer().use { server ->
            val location = server.publish(object : StreamSource {
                override val size = bytes.size.toLong()
                override fun open() = object : StreamSource.Reader {
                    override fun read(offset: Long, buffer: ByteArray, length: Int): Int {
                        val count = minOf(length, bytes.size - offset.toInt())
                        if (count <= 0) return -1
                        bytes.copyInto(buffer, 0, offset.toInt(), offset.toInt() + count)
                        return count
                    }
                    override fun close() {}
                }
            }, "film @中文.srt")
            assertArrayEquals(bytes, URL(location).readBytes())
            server.revoke(location)
            val connection = URL(location).openConnection() as HttpURLConnection
            try { assertEquals(404, connection.responseCode) } finally { connection.disconnect() }
        }
    }

    @Test fun onlyTextGoesToThePlayerWithTheFilmAndPicturesAreNamed() {
        for (extension in listOf("srt", "vtt", "ass", "ssa", "smi", "sami", "sub")) {
            assertEquals(listOf("film.$extension"), SidecarSubtitles.select("film.mkv", listOf("film.$extension")))
        }
        assertTrue(SidecarSubtitles.select("film.mp4", listOf("film.idx", "film.sup", "film.txt", "film.srt/child")).isEmpty())
        // The pictures of an IDX are not a text track, whatever their name says.
        assertTrue(SidecarSubtitles.select("film.mp4", listOf("film.idx", "film.sub")).isEmpty())
        assertEquals(listOf("Film.SUP", "film.en.sup", "film.zh.idx"), SidecarSubtitles.pictures("film.mkv",
            listOf("film.zh.sub", "film.zh.idx", "film.en.sup", "Film.SUP", "film.fr.idx", "film.srt", "other.sup", "film2.sup", "film.a/b.sup")))
        assertTrue(SidecarSubtitles.pictures(".mkv", listOf(".sup", "..sup")).isEmpty())
        assertEquals(8, SidecarSubtitles.pictures("film.mkv", (1..20).map { "film.$it.sup" }).size)
    }
    @Test fun cachedPageDiscoveryDoesNotReadLaterPagesToFindSubtitles() {
        val offsets = ArrayList<Int>()
        val stem = "片名 @SBS"
        val client = CloudDrive(CloudDrive.P115, "UID=fixture", CloudTransport { url, _, _ ->
            val offset = java.net.URI(url).query.split('&').first { it.startsWith("offset=") }.substringAfter('=').toInt()
            offsets.add(offset)
            val data = org.json.JSONArray()
            for (i in offset until minOf(offset + CloudDrive.PAGE_SIZE, 60)) {
                val name = when (i) { 2 -> "$stem.mp4"; 55 -> "$stem.zh-CN.srt"; else -> "unrelated-$i.bin" }
                data.put(org.json.JSONObject().put("fid", "${1000 + i}").put("n", name).put("s", 80).put("pc", "pick-$i"))
            }
            CloudResponse(org.json.JSONObject().put("state", true).put("offset", offset).put("count", 60).put("data", data))
        })
        val selected = ArrayList<CloudFile>()
        val currentPage = client.page("/")
        val tracks = SidecarSubtitles.forCloud("/$stem.mp4", currentPage.files) { file -> selected.add(file); "fixture-stream" }
        assertEquals(listOf(0), offsets)
        assertTrue(tracks.isEmpty())
        assertTrue(selected.isEmpty())
    }

    @Test fun cloudFoldersEmptyFilesAndOneUnavailableSubtitleDoNotHideAnotherTrack() {
        val files = listOf(CloudFile("film.srt", false, 10, "/folder/film.srt"),
            CloudFile("film.en.srt", false, 10, "/folder/film.en.srt"),
            CloudFile("film.zh.srt", true, 10, "/folder/film.zh.srt"),
            CloudFile("film.ja.srt", false, 0, "/folder/film.ja.srt"),
            CloudFile("other.srt", false, 10, "/folder/other.srt"))
        val tracks = SidecarSubtitles.forCloud("/folder/film.mp4", files) { file ->
            if (file.name == "film.srt") throw CloudFailure()
            assertEquals("/folder/film.en.srt", file.id)
            "fixture-stream"
        }
        assertEquals(listOf("film.en.srt"), tracks.map { it.title })
    }

    @Test fun cloudSubtitleProxyPreservesUtf8AndDoesNotRevokeTheVideo() {
        val caption = "1\n00:00:01,000 --> 00:00:02,000\n字幕测试\n".toByteArray(Charsets.UTF_8)
        val video = byteArrayOf(1, 2, 3, 4)
        fun bytesSource(data: ByteArray) = object : StreamSource {
            override val size = data.size.toLong()
            override fun open() = object : StreamSource.Reader {
                override fun read(offset: Long, buffer: ByteArray, length: Int): Int {
                    val count = minOf(length, data.size - offset.toInt())
                    if (count <= 0) return -1
                    data.copyInto(buffer, 0, offset.toInt(), offset.toInt() + count)
                    return count
                }
                override fun close() {}
            }
        }
        LocalStreamServer().use { upstream -> LocalStreamServer().use { local ->
            val origin = upstream.publish(bytesSource(caption), "film.srt")
            val xml = """<i><d p="3,1,25,255,0,0,user,0">云端弹幕</d></i>""".toByteArray()
            val xmlOrigin = upstream.publish(bytesSource(xml), "film.xml")
            val videoUrl = local.publish(bytesSource(video), "film.mp4")
            val client = object : CloudClient {
                override fun list(path: String) = listOf(CloudFile("film.srt", false, caption.size.toLong(), "/film.srt"),
                    CloudFile("film.xml", false, xml.size.toLong(), "/film.xml"))
                override fun page(path: String, offset: Int, refresh: Boolean): CloudPage = error("Unexpected call")
                override fun find(path: String): CloudFile = error("Unexpected call")
                override fun resolve(file: CloudFile) = CloudLink(if (file.name == "film.xml") xmlOrigin else origin) { emptyMap() }
            }
            val danmaku = SidecarDanmaku()
            val track = SidecarSubtitles.forCloud("/film.mp4", client.list("/"), danmaku = danmaku) { file ->
                val source = CloudStreamSource(file.size, { client.resolve(file) }) {
                    it.toURL().openConnection() as HttpURLConnection
                }
                source.prepare()
                local.publish(source, file.name)
            }.single()
            val released = mutableListOf<String>()
            val packets = danmaku.load({ released.add(it); local.revoke(it) }) { false }
            assertEquals("云端弹幕", org.json.JSONObject(packets.getValue(1)).getJSONArray("items").getJSONArray(0).getString(1))
            assertTrue(released.single().endsWith("/film.xml") && !local.hasSource(released.single()))
            assertArrayEquals(caption, URL(track.location).readBytes())
            val range = URL(track.location).openConnection() as HttpURLConnection
            try {
                range.setRequestProperty("Range", "bytes=3-12")
                assertEquals(206, range.responseCode)
                assertArrayEquals(caption.copyOfRange(3, 13), range.inputStream.use { it.readBytes() })
            } finally { range.disconnect() }
            assertArrayEquals(video, URL(videoUrl).readBytes())
            local.revoke(track.location)
            val revoked = URL(track.location).openConnection() as HttpURLConnection
            try { assertEquals(404, revoked.responseCode) } finally { revoked.disconnect() }
            assertArrayEquals(video, URL(videoUrl).readBytes())
        } }
    }
}
