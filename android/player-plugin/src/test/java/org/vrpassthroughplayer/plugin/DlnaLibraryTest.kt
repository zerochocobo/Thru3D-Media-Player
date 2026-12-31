package org.vrpassthroughplayer.plugin

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import java.net.URI

class DlnaLibraryTest {
    @Test fun directoryReportsDocumentAndAttachmentKindsWithoutAPlaybackFallback() {
        val names = listOf("Song.flac", "Film.ja.srt", "Room.glb", "Guide.pdf", "Novel.epub")
        val entries = DlnaClient.didl(xml(names.joinToString("") { name ->
            """<item id="$name"><dc:title>${name.substringBeforeLast('.')}</dc:title><res protocolInfo="http-get:*:application/octet-stream:*">/$name</res></item>"""
        }), "http://nas:8200/")
        assertEquals(names, (0 until entries.length()).map { entries.getJSONObject(it).getString("title") })
        assertEquals(listOf("audio", "subtitle", "scene", "pdf", "book"), (0 until entries.length()).map { entries.getJSONObject(it).getString("kind") })
        assertTrue(MediaKinds.listedFileName("Film.ja.srt"))
        assertFalse(MediaKinds.supportedFileName("Film.ja.srt"))
        assertFalse(MediaKinds.listedFileName("data.xlsx"))
    }
    private fun xml(body: String) = """<DIDL-Lite xmlns="urn:schemas-upnp-org:metadata-1-0/DIDL-Lite/" xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:s="http://www.sec.co.kr/" xmlns:p="http://www.pv.com/pvns/">$body</DIDL-Lite>"""
    private fun item(body: String) = """<item id="v_1"><dc:title>Movie</dc:title>$body</item>"""
    private fun escape(s: String) = s.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;")
    private fun soap(didl: String, total: Int = Regex("<(?:item|container) ").findAll(didl).count(), update: Int = 1,
        returned: Int = Regex("<(?:item|container) ").findAll(didl).count()) =
        """<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/"><s:Body><u:BrowseResponse xmlns:u="urn:schemas-upnp-org:service:ContentDirectory:1"><u:Result>${escape(didl)}</u:Result><NumberReturned>$returned</NumberReturned><TotalMatches>$total</TotalMatches><UpdateID>$update</UpdateID></u:BrowseResponse></s:Body></s:Envelope>"""
    private val description = """<root><device><friendlyName>PT server</friendlyName><UDN>uuid:pt</UDN><serviceList><service><serviceType>urn:schemas-upnp-org:service:ContentDirectory:1</serviceType><controlURL>/control/cds</controlURL></service></serviceList></device></root>"""

    @Test fun folderArtUsesDeclaredAlbumArtThenConfirmedSmallImageResource() {
        val rows = DlnaClient.didl(xml("""
            <container id="a"><albumArtURI>/art.jpg</albumArtURI>
                <res protocolInfo="http-get:*:image/jpeg:DLNA.ORG_PN=JPEG_TN">/tiny.jpg</res></container>
            <container id="b"><res protocolInfo="http-get:*:image/png:*" resolution="320x180">/small.png</res></container>
            <container id="c"><res protocolInfo="http-get:*:image/jpeg:*" resolution="6000x3000">/original.jpg</res></container>
            <container id="d"><albumArtURI>ftp://nas/image.jpg</albumArtURI>
                <res protocolInfo="http-get:*:video/mp4:*">/original.mp4</res></container>
        """), "http://nas:8200/control/cds")
        assertEquals("http://nas:8200/art.jpg", rows.getJSONObject(0).getString("cover"))
        assertEquals("http://nas:8200/small.png", rows.getJSONObject(1).getString("cover"))
        assertFalse(rows.getJSONObject(2).has("cover"))
        assertFalse(rows.getJSONObject(3).has("cover"))
    }

    @Test fun advertisedDlnaSubtitleLeaseIsUsableForCloneSamplingWithoutFfmpegIndex() {
        CaptionFixture().use { fixture ->
            val library=fixture.library()
            val movie=fixture.browse(library)
            LocalStreamServer().use { local ->
                val subtitle=SidecarSubtitles.forDlna(library.subtitles(movie),local::publish).single()
                val input=VoiceClonePolicy.input(movie,JSONObject().put("external",true)
                    .put("filename",subtitle.location).put("stream_index",-1))
                assertEquals(0,input.stream);assertNotEquals(movie,input.path)
                assertArrayEquals(fixture.payload,URI(input.path).toURL().readBytes())
                assertTrue(input.path.contains("127.0.0.1"))
            }
        }
    }

    @Test fun displayTitlesUseSelectedResourceSuffixWithoutGuessingOrReplacingOriginalNames() {
        fun video(title: String, url: String, mime: String = "video/mp4") =
            DlnaClient.didl(xml("""<item id="v"><dc:title>${escape(title)}</dc:title><res protocolInfo="http-get:*:image/jpeg:*">/cover.jpg</res><res protocolInfo="http-get:*:$mime:*">${escape(url)}</res></item>"""))
                .getJSONObject(0).getString("title")
        assertEquals("电影.MKV", video("电影", "http://nas/media/%E7%94%B5%E5%BD%B1%2EMKV?token=x.mp4", "video/x-matroska"))
        assertEquals("Episode.01.mp4", video("Episode.01", "/media/42.mp4?filename=wrong.mkv#ignored.avi"))
        assertEquals("Original.mkv", video("Original.mkv", "/transcode/42.mp4"))
        assertEquals("Original.MP4", video("Original.MP4", "/media/42.mp4"))
        assertEquals("Movie", video("Movie", "/stream/42?filename=movie.mkv"))
        assertEquals("Movie", video("Movie", "/media/42.bin", "video/mpeg"))
        assertEquals("Movie", video("Movie", "/stream/42.jpg"))
        assertEquals("Movie", video("Movie", "http://[invalid"))
        assertEquals("movie.mp4", video("", "/media/movie.mp4"))

        val entries = DlnaClient.didl(xml("""<container id="c"><dc:title>Photos</dc:title></container>
            <item id="p"><dc:title>旅行</dc:title><class>object.item.imageItem.photo</class>
            <res protocolInfo="http-get:*:image/jpeg:*" resolution="100x100">/thumb.jpg</res>
            <res protocolInfo="http-get:*:image/png:*" resolution="2000x1000">/photo.PNG?token=1</res></item>"""))
        assertEquals("Photos", entries.getJSONObject(0).getString("title"))
        assertEquals("旅行.PNG", entries.getJSONObject(1).getString("title"))
    }

    @Test fun escapedResourceNamesWorkWhenTheServerOnlySuppliesGenericMime() {
        val names = listOf("video" to "mkv", "image" to "jpg", "audio" to "m4a")
        val entries = DlnaClient.didl(xml(names.joinToString("") { (kind, suffix) ->
            """<item id="$kind"><class>object.item.${kind}Item</class><res protocolInfo="http-get:*:application/octet-stream:*">/a+b%20%23%3F%252F%2e$suffix?sig=a%2Bb</res></item>"""
        }), "http://nas/description.xml")
        assertEquals(names.size, entries.length())
        names.forEachIndexed { index, (kind, suffix) ->
            val row = entries.getJSONObject(index)
            assertEquals(kind, row.getString("kind"))
            assertEquals("a+b #?%2F.$suffix", row.getString("title"))
            assertEquals("http://nas/a+b%20%23%3F%252F%2e$suffix?sig=a%2Bb", row.getString("uri"))
        }
    }

    @Test fun photoPreviewUsesDeclaredSmallResourceWhileOpeningUsesOriginal() {
        val rows = DlnaClient.didl(xml("""
            <item id="photo"><class>object.item.imageItem.photo</class>
                <res protocolInfo="http-get:*:image/jpeg:*" resolution="6000x4000">/original.jpg</res>
                <res protocolInfo="http-get:*:image/jpeg:DLNA.ORG_PN=JPEG_TN" resolution="160x120">/tiny.jpg</res>
            </item>
            <item id="large"><class>object.item.imageItem.photo</class>
                <res protocolInfo="http-get:*:image/jpeg:*" resolution="6000x4000">/large.jpg</res>
            </item>
        """), "http://nas/device.xml")
        val photo = rows.getJSONObject(0)
        assertEquals("http://nas/original.jpg", photo.getString("uri"))
        assertEquals("http://nas/tiny.jpg", photo.getString("thumbnail_uri"))
        assertFalse(rows.getJSONObject(1).has("thumbnail_uri"))
        assertFalse(rows.getJSONObject(1).has("cover"))
    }

    @Test fun standaloneMultichannelTracksUseAudioSuffixesOnlyForKnownMimeTypes() {
        for ((type, extension) in mapOf("opus" to "opus", "matroska" to "mka", "ac3" to "ac3", "eac3" to "eac3")) {
            for (prefix in listOf("", "x-")) {
                val tracks = DlnaClient.didl(xml("""
                    <item id="a"><dc:title>Concert</dc:title><res protocolInfo="http-get:*:audio/$prefix$type:*">/stream/42</res></item>
                    <item id="b"><dc:title>Encore</dc:title><res protocolInfo="http-get:*:application/octet-stream:*">/encore.$extension</res></item>
                """), "http://nas:8200/description.xml")
                assertEquals(2, tracks.length())
                assertEquals("audio", tracks.getJSONObject(0).getString("kind"))
                assertEquals("Concert.$extension", tracks.getJSONObject(0).getString("audio_import_title"))
                assertEquals("Encore.$extension", tracks.getJSONObject(1).getString("title"))
            }
        }
    }

    @Test fun musicImportUsesAnHttpResourceAndKeepsTheServerTitleSeparateFromTheFileName() {
        val entries = DlnaClient.didl(xml("""
            <item id="a"><dc:title>Birdsong</dc:title><class>object.item.audioItem.musicTrack</class>
                <res protocolInfo="http-get:*:audio/flac:*">file:///music.flac</res>
                <res protocolInfo="http-get:*:audio/FLAC;rate=48000:*">/stream/42?key=123</res></item>
            <item id="b"><dc:title>Unknown</dc:title><res protocolInfo="http-get:*:audio/unknown:*">/stream/43</res></item>
            <item id="c"><dc:title>Unavailable</dc:title><res protocolInfo="http-get:*:audio/wav:*">content://music/44</res></item>
            <item id="d"><dc:title>Mix #1.FLAC</dc:title><res protocolInfo="http-get:*:audio/flac:*">/stream/45</res></item>
        """), "http://nas:8200/description.xml")
        assertEquals(3, entries.length())
        assertEquals("Birdsong", entries.getJSONObject(0).getString("title"))
        assertEquals("Birdsong.flac", entries.getJSONObject(0).getString("audio_import_title"))
        assertEquals("http://nas:8200/stream/42?key=123", entries.getJSONObject(0).getString("uri"))
        assertFalse(entries.getJSONObject(1).has("audio_import_title"))
        assertEquals("Mix #1.FLAC", entries.getJSONObject(2).getString("title"))
        assertFalse(entries.getJSONObject(2).has("audio_import_title"))
    }

    @Test fun audioSamplesUseAudioResourcesInsteadOfAlbumArtOrVideoPreviews() {
        val entries = DlnaClient.didl(xml("""<item id="a"><dc:title>Sample</dc:title><class>object.item.audioItem.musicTrack</class>
            <res protocolInfo="http-get:*:image/jpeg:*">http://nas:8200/cover.jpg</res>
            <res protocolInfo="http-get:*:video/mp4:*">/preview.mp4</res>
            <res protocolInfo="http-get:*:audio/mpeg:*" duration="0:00:12.000">/sample.MP3?token=x</res></item>
            <item id="b"><dc:title>Speech</dc:title><res protocolInfo="http-get:*:audio/mpeg:*">/stream/42</res></item>
            <item id="c"><dc:title>Reference.mp3</dc:title><res protocolInfo="http-get:*:application/octet-stream:*">/reference.mp3</res></item>
            <item id="v"><dc:title>Movie</dc:title><class>object.item.videoItem</class>
            <res protocolInfo="http-get:*:audio/mpeg:*">/audio-preview.mp3</res><res protocolInfo="http-get:*:video/mp4:*">/movie.mp4</res></item>
            <item id="d"><dc:title>Recording</dc:title><res protocolInfo="http-get:*:application/octet-stream:*">/recording.M4A</res></item>
            <item id="e"><dc:title>Reference</dc:title><res protocolInfo="http-get:*:audio/wav:*">/reference.wav</res></item>"""), "http://nas:8200/description.xml")
        assertEquals(6, entries.length())
        val audio = entries.getJSONObject(0)
        assertEquals("audio", audio.getString("kind"))
        assertEquals("Sample.MP3", audio.getString("title"))
        assertEquals("http://nas:8200/sample.MP3?token=x", audio.getString("uri"))
        assertEquals(12000L, audio.getLong("duration_ms"))
        assertEquals("http://nas:8200/cover.jpg", audio.getString("cover"))
        assertFalse(audio.has("subtitles"))
        assertEquals("audio", entries.getJSONObject(1).getString("kind"))
        assertEquals("Speech", entries.getJSONObject(1).getString("title"))
        assertEquals("Speech.mp3", entries.getJSONObject(1).getString("audio_import_title"))
        assertEquals("audio", entries.getJSONObject(2).getString("kind"))
        assertEquals("Reference.mp3", entries.getJSONObject(2).getString("title"))
        assertEquals("video", entries.getJSONObject(3).getString("kind"))
        assertEquals("http://nas:8200/movie.mp4", entries.getJSONObject(3).getString("uri"))
        assertEquals("audio", entries.getJSONObject(4).getString("kind"))
        assertEquals("Recording.M4A", entries.getJSONObject(4).getString("title"))
        assertEquals("audio", entries.getJSONObject(5).getString("kind"))
        assertEquals("Reference.wav", entries.getJSONObject(5).getString("title"))
    }

    private inner class CaptionFixture : java.io.Closeable {
        var mode = "full"
        var parentCaptions = true
        var parentAvailable = true
        var parentFault: String? = null
        var parentInMetadata = false
        var header = false
        var downloadAvailable = true
        var includeOther = false
        var unrelatedCount = 0
        var directoryVideoId = "v_1"
        var directoryResource = "/movie.mp4"
        var foreignResource = ""
        val requests = mutableListOf<String>()
        val payload = "1\n00:00:00,000 --> 00:00:02,000\nFixture subtitle\n".toByteArray()
        val fixture = MediaServerClientTest.Fixture { request, _, body ->
            when {
                request.startsWith("HEAD ") -> {
                    requests.add("head")
                    MediaServerClientTest.Reply(headers = if (header) "CaptionInfo.sec: /movie.srt\r\n" else "", body = byteArrayOf())
                }
                request.startsWith("GET ") -> MediaServerClientTest.Reply(if (downloadAvailable) 200 else 404, body = payload)
                else -> {
                    val metadata = body.contains("BrowseMetadata")
                    val id = Regex("<ObjectID>(.*?)</ObjectID>").find(body)!!.groupValues[1]
                    requests.add((if (metadata) "metadata:" else "children:") + id)
                    val fault = parentFault
                    if (!metadata && fault != null)
                        MediaServerClientTest.Reply(500, body = ("""<?xml version="1.0"?><s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/"><s:Body><s:Fault><faultcode>s:Client</faultcode><faultstring>UPnPError</faultstring><detail><UPnPError xmlns="urn:schemas-upnp-org:control-1-0">$fault</UPnPError></detail></s:Fault></s:Body></s:Envelope>""").toByteArray())
                    else if (metadata && mode == "refused")
                        MediaServerClientTest.Reply(500, body = """<?xml version="1.0"?><s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/"><s:Body><s:Fault><detail><UPnPError xmlns="urn:schemas-upnp-org:control-1-0"><errorCode>600</errorCode></UPnPError></detail></s:Fault></s:Body></s:Envelope>""".toByteArray())
                    else if ((!metadata && !parentAvailable) || (metadata && mode == "http_error"))
                        MediaServerClientTest.Reply(503, body = byteArrayOf())
                    else {
                        fun video(id: String = "v_1", captions: Boolean = true, path: String = "/movie.mp4"): String =
                            """<item id="${escape(id)}"${if (metadata && parentInMetadata) " parentID=\"0\"" else ""}><dc:title>Movie</dc:title><res protocolInfo="http-get:*:video/mp4:*">${escape(path)}</res>${if (captions) "<res protocolInfo=\"http-get:*:text/srt:*\">/${if (id == "v_1") "movie" else "other"}.srt</res>" else ""}</item>"""
                        val entries = if (!metadata && id == "unrelated") (0 until unrelatedCount).joinToString("") {
                            """<item id="unrelated-$it"><dc:title>Other $it</dc:title><res protocolInfo="http-get:*:video/mp4:*">/other-$it.mp4</res></item>"""
                        } else if (metadata) when (mode) {
                            "empty" -> ""
                            "omits" -> video(captions = false)
                            "changed_uri" -> video(path = "/movie.mp4?token=new")
                            "foreign_host" -> video(path = foreignResource)
                            "blank_video_address" -> item("<res protocolInfo=\"http-get:*:video/mp4:*\"> </res>")
                            "no_address" -> item("")
                            "no_video_resource" -> item("<res protocolInfo=\"http-get:*:text/srt:*\">/movie.srt</res>")
                            "unrecognized_video" -> item("<res protocolInfo=\"http-get:*:VIDEO/MP4:*\">/private-name?token=secret-value</res>")
                            "wrong_id" -> video(id = "other")
                            "image" -> item("<class>object.item.imageItem.photo</class><res protocolInfo=\"http-get:*:image/jpeg:*\">/photo.jpg</res>")
                            "audio" -> item("<class>object.item.audioItem.musicTrack</class><res protocolInfo=\"http-get:*:audio/mpeg:*\">/song.mp3</res>")
                            else -> video(captions = parentCaptions)
                        } else (if (mode == "removed_video") "" else video(directoryVideoId, parentCaptions, directoryResource)) +
                            if (includeOther) video(id = "other") else ""
                        val response = if (metadata && mode == "bad_count") soap(xml(entries), returned = 0)
                            else if (metadata && mode == "declared_empty") soap(xml(""), returned = 1)
                            else if (metadata && mode == "declared_empty_result") soap("", returned = 1)
                            else if (metadata && mode == "declared_two_empty") soap(xml(""), returned = 2)
                            else soap(xml(entries))
                        MediaServerClientTest.Reply(body = response.toByteArray())
                    }
                }
            }
        }
        var state = JSONObject().put("servers", JSONArray().put(DlnaClient.Server("id", "Fixture",
            fixture.url + "/description.xml", fixture.url + "/cds").json())).toString()
        fun library() = DlnaLibrary({ state }, { state = it })
        fun browse(library: DlnaLibrary) = library.browse("id", "0").getJSONObject(0).getString("uri")
        fun tracks(library: DlnaLibrary, uri: String) = SidecarSubtitles.forDlna(library.subtitles(uri)) { source, name ->
            val bytes = ByteArray(payload.size)
            source.open().use { assertEquals(payload.size, it.read(0, bytes, bytes.size)) }
            assertArrayEquals(payload, bytes)
            source.close()
            name
        }
        override fun close() = fixture.close()
    }

    @Test fun stableIdentityResolvesFreshUrlAfterHistoryEviction() {
        CaptionFixture().use { f ->
            val library = f.library()
            assertEquals(f.fixture.url + "/movie.mp4", library.playable("dlna://id/v_1"))
            f.unrelatedCount = 300; library.browse("id", "unrelated")
            f.mode = "changed_uri"
            assertEquals(f.fixture.url + "/movie.mp4?token=new", f.library().playable("dlna://id/v_1"))
        }
    }

    @Test fun mediaOnAnUnreachableHostOpensThroughTheServerHost() {
        CaptionFixture().use { f ->
            val port = URI(f.fixture.url).port
            // Browsing reaches 127.0.0.1; the fixture listens only there, so 127.0.0.2 refuses,
            // like the proxy-adapter address (198.18.x.x) a server PC with a TUN proxy advertises.
            f.mode = "foreign_host"
            f.foreignResource = "http://127.0.0.2:$port/movie.mp4?token=new"
            val library = f.library()
            assertEquals(f.fixture.url + "/movie.mp4?token=new", library.playable("dlna://id/v_1"))
        }
        val server = DlnaClient.Server("s", "S", "http://192.168.1.5:9000/d.xml", "http://192.168.1.5:9000/cds")
        assertEquals("http://192.168.1.5:8090/media/a%20b.mp4?x=1",
            DlnaClient.serverHostAddress(server, "http://198.18.0.1:8090/media/a%20b.mp4?x=1"))
        assertNull(DlnaClient.serverHostAddress(server, "http://192.168.1.5:8090/a.mp4"))
        assertTrue(DlnaClient.proxyAdapter("198.19.255.1"))
        assertFalse(DlnaClient.proxyAdapter("198.20.0.1"))
    }

    @Test fun imageAndAudioItemsOpenThroughTheirDlnaIdentity() {
        CaptionFixture().use { f ->
            val library = f.library()
            f.mode = "image"
            assertEquals(f.fixture.url + "/photo.jpg", library.playable("dlna://id/v_1"))
            f.mode = "audio"
            assertEquals(f.fixture.url + "/song.mp3", library.playable("dlna://id/v_1"))
            assertEquals(listOf("metadata:v_1", "metadata:v_1"), f.requests)
        }
    }

    @Test fun incompleteMetadataRechecksTheListedObjectAndUsesItsCurrentResource() {
        CaptionFixture().use { f ->
            val library = f.library()
            f.browse(library)
            for (mode in listOf("empty", "no_video_resource", "wrong_id")) {
                f.mode = mode
                f.directoryResource = "/movie.mp4?token=$mode"
                f.requests.clear()
                assertEquals(f.fixture.url + f.directoryResource, library.playable("dlna://id/v_1"))
                assertEquals(listOf("metadata:v_1", "children:0"), f.requests)
            }
        }
    }

    @Test fun historyKeepsTheKnownParentWhenCompleteMetadataOmitsIt() {
        CaptionFixture().use { f ->
            val library = f.library()
            f.browse(library)
            f.mode = "changed_uri"
            f.requests.clear()
            val fresh = library.playable("dlna://id/v_1")
            assertEquals(f.fixture.url + "/movie.mp4?token=new", fresh)
            assertEquals(listOf("metadata:v_1"), f.requests)
            library.subtitles(fresh) // Pins the played item in the same bank used after restart.
            f.unrelatedCount = 300
            library.browse("id", "unrelated")
            f.mode = "empty"
            f.directoryResource = "/movie.mp4?token=replay"
            f.requests.clear()
            assertEquals(f.fixture.url + f.directoryResource, f.library().playable("dlna://id/v_1"))
            assertEquals(listOf("metadata:v_1", "children:0"), f.requests)
        }
    }

    @Test fun parentLookupRequiresTheSameServerAndExactLiveObject() {
        CaptionFixture().use { f ->
            val data = JSONObject(f.state)
            val servers = data.getJSONArray("servers")
            servers.put(JSONObject(servers.getJSONObject(0).toString()).put("id", "other-server"))
            f.state = data.toString()
            val library = f.library()
            f.directoryVideoId = "v/+ &%20中"
            f.browse(library)
            f.mode = "empty"
            val path = "v%2F%2B%20%26%2520%E4%B8%AD"
            val requested = "metadata:v/+ &amp;%20中"
            f.requests.clear()
            assertEquals("DLNA item unavailable", assertThrows(IllegalStateException::class.java) {
                library.playable("dlna://other-server/$path")
            }.message)
            assertEquals(listOf(requested), f.requests)
            assertEquals(f.fixture.url + f.directoryResource, library.playable("dlna://id/$path"))
            f.directoryVideoId = "different" // Same URL and title, different item.
            f.requests.clear()
            assertEquals("DLNA item unavailable", assertThrows(IllegalStateException::class.java) {
                library.playable("dlna://id/$path")
            }.message)
            assertEquals(listOf(requested, "children:0"), f.requests)
        }
    }

    @Test fun invalidMetadataCountsAndUnavailableParentResourcesStayFailures() {
        CaptionFixture().use { f ->
            val library = f.library()
            f.browse(library)
            f.requests.clear()
            f.mode = "bad_count"
            assertEquals("DLNA server unavailable", assertThrows(IllegalStateException::class.java) {
                library.playable("dlna://id/v_1")
            }.message)
            assertEquals(listOf("metadata:v_1"), f.requests)

            f.mode = "empty"
            f.directoryResource = "file:///movie.mp4"
            assertEquals("DLNA item unavailable", assertThrows(IllegalStateException::class.java) {
                library.playable("dlna://id/v_1")
            }.message)
            f.parentAvailable = false
            assertEquals(f.fixture.url + "/movie.mp4", library.playable("dlna://id/v_1"))
            library.clearPlaybackReferences()
            f.requests.clear()
            assertEquals("DLNA item unavailable", assertThrows(IllegalStateException::class.java) {
                library.playable("dlna://id/v_1")
            }.message)
            assertEquals(listOf("metadata:v_1"), f.requests)
        }
    }

    /** XF423SD8: XBVR lists 1051 films, then answers the question about any one of them with UPnP 600. */
    @Test fun aServerThatRefusesSingleItemsPlaysFromItsListing() {
        CaptionFixture().use { f ->
            val library = f.library()
            f.mode = "refused"
            // Nothing known about the film: the refusal stands, and nothing else is asked.
            assertThrows(java.io.FileNotFoundException::class.java) { library.playable("dlna://id/v_1") }
            assertEquals(listOf("metadata:v_1"), f.requests)
            f.browse(library)
            f.directoryResource = "/movie.mp4?token=fresh"
            f.requests.clear()
            assertEquals(f.fixture.url + "/movie.mp4?token=fresh", library.playable("dlna://id/v_1"))
            assertEquals("The folder gives the current address", listOf("metadata:v_1", "children:0"), f.requests)
            f.parentAvailable = false
            assertEquals("else the one listed last", f.fixture.url + "/movie.mp4?token=fresh", library.playable("dlna://id/v_1"))
            assertEquals("After a restart, the one kept on disk", f.fixture.url + "/movie.mp4", f.library().playable("dlna://id/v_1"))
            // Gone from a folder that does answer: not played from memory.
            f.parentAvailable = true
            f.directoryVideoId = "different"
            assertEquals("DLNA item unavailable", assertThrows(IllegalStateException::class.java) { library.playable("dlna://id/v_1") }.message)
        }
        // A server that is gone is not a refusal.
        CaptionFixture().use { f ->
            val library = f.library()
            f.browse(library)
            f.close()
            assertThrows(java.io.IOException::class.java) { library.playable("dlna://id/v_1") }
        }
    }

    @Test fun declaredButEmptyMetadataConfirmsTheObjectOnlyThroughAKnownParent() {
        CaptionFixture().use { f ->
            val library = f.library()
            for (mode in listOf("declared_empty", "declared_empty_result")) {
                // Without a known parent the original count failure stands and nothing else is requested.
                library.clearPlaybackReferences()
                f.mode = mode
                f.requests.clear()
                assertEquals("DLNA server unavailable", assertThrows(DlnaClient.EmptyMetadataResponse::class.java) {
                    library.playable("dlna://id/v_1")
                }.message)
                assertEquals(listOf("metadata:v_1"), f.requests)

                f.mode = "full"
                f.browse(library)
                f.mode = mode
                f.directoryResource = "/movie.mp4?token=$mode"
                f.requests.clear()
                assertEquals(f.fixture.url + f.directoryResource, library.playable("dlna://id/v_1"))
                assertEquals(listOf("metadata:v_1", "children:0"), f.requests)
                f.directoryResource = "/movie.mp4"
            }
            f.mode = "declared_empty"
            f.directoryVideoId = "different"
            f.requests.clear()
            assertEquals("DLNA item unavailable", assertThrows(IllegalStateException::class.java) {
                library.playable("dlna://id/v_1")
            }.message)
            assertEquals(listOf("metadata:v_1", "children:0"), f.requests)
            f.directoryVideoId = "v_1"
            f.directoryResource = "file:///movie.mp4"
            assertEquals("DLNA item unavailable", assertThrows(IllegalStateException::class.java) {
                library.playable("dlna://id/v_1")
            }.message)
            f.directoryResource = "/movie.mp4"
            f.parentAvailable = false
            assertTrue(library.playable("dlna://id/v_1").startsWith(f.fixture.url + "/movie.mp4"))
            f.parentAvailable = true
            // Other count mismatches keep failing before any parent request.
            for (mode in listOf("declared_two_empty", "bad_count")) {
                f.mode = mode
                f.requests.clear()
                assertEquals("DLNA server unavailable", assertThrows(IllegalStateException::class.java) {
                    library.playable("dlna://id/v_1")
                }.message)
                assertEquals(listOf("metadata:v_1"), f.requests)
            }
        }
    }

    @Test fun playbackDiagnosticsCompareTheServerResponseWithThePlayerMatch() {
        val previousLog = DlnaClient.log
        val previousMode = PlaybackPrivacy.mode
        val messages = mutableListOf<String>()
        DlnaClient.log = { messages.add(it) }
        try {
            PlaybackPrivacy.mode = "all"
            CaptionFixture().use { f ->
                val library = f.library()
                f.directoryResource = "/private-name.mp4?token=secret-value"
                f.browse(library)
                assertTrue(messages.single().startsWith("library_listing {phase=complete http=200"))
                assertTrue(messages.single().contains("parsed_rows=1 parsed_videos=1"))
                val counts = mapOf(
                    "empty" to "id_matches=0 resources=0 nonblank_addresses=0 http_addresses=0 video_http_addresses=0",
                    "wrong_id" to "id_matches=0 resources=0 nonblank_addresses=0 http_addresses=0 video_http_addresses=0",
                    "no_address" to "id_matches=1 resources=0 nonblank_addresses=0 http_addresses=0 video_http_addresses=0",
                    "no_video_resource" to "id_matches=1 resources=1 nonblank_addresses=1 http_addresses=1 video_http_addresses=0",
                    "unrecognized_video" to "id_matches=1 resources=1 nonblank_addresses=1 http_addresses=1 video_http_addresses=1",
                )
                for ((mode, expectedCounts) in counts) {
                    messages.clear()
                    f.requests.clear()
                    f.mode = mode
                    assertEquals(f.fixture.url + f.directoryResource, library.playable("dlna://id/v_1"))
                    assertEquals(listOf("metadata:v_1", "children:0"), f.requests)
                    val message = messages.single()
                    assertTrue(message.startsWith("playback_lookup outcome=parent_selected metadata={phase=complete http=200"))
                    val listed = if (mode == "no_video_resource") 1 else 0
                    assertTrue(message.contains("$expectedCounts parsed_matches=$listed parsed_videos=0 parsed_http_videos=0} parent={"))
                    assertTrue(message.endsWith("parsed_matches=1 parsed_videos=1 parsed_http_videos=1}"))
                    assertEquals(if (mode == "empty") 0 else 1, Regex("didl_objects=(\\d+)").find(message)!!.groupValues[1].toInt())
                    assertEquals(message, DiagnosticLogs.redact(DiagnosticLogs.condense(message)).trimEnd())
                    for (privateValue in listOf("v_1", "private-name", "secret-value", f.fixture.url)) {
                        assertFalse(message.contains(privateValue))
                    }
                }
                f.mode = "blank_video_address"
                messages.clear()
                library.playable("dlna://id/v_1")
                assertTrue(messages.single().contains("nonblank_addresses=0 http_addresses=0 video_http_addresses=0"))
                assertTrue(messages.single().contains("parsed_videos=1 parsed_http_videos=0"))

                f.mode = "bad_count"
                messages.clear()
                assertThrows(IllegalStateException::class.java) { library.playable("dlna://id/v_1") }
                assertTrue(messages.single().contains("phase=response_counts http=200 pages=1 didl_objects=1 page_declared=0 page_objects=1"))
                assertTrue(messages.single().endsWith("parent=not_queried"))

                f.mode = "declared_empty"
                messages.clear()
                assertEquals(f.fixture.url + f.directoryResource, library.playable("dlna://id/v_1"))
                assertTrue(messages.single().startsWith("playback_lookup outcome=parent_selected metadata={phase=response_counts http=200"))
                assertTrue(messages.single().contains("page_declared=1 page_objects=0"))
                assertTrue(messages.single().endsWith("parsed_matches=1 parsed_videos=1 parsed_http_videos=1}"))

                f.mode = "empty"
                f.parentAvailable = false
                messages.clear()
                assertEquals(f.fixture.url + f.directoryResource, library.playable("dlna://id/v_1"))
                assertTrue(messages.single().startsWith("playback_lookup outcome=listed_address metadata={phase=complete"))
                assertTrue(messages.single().contains("parent={phase=response http=503 upnp_error=no_body pages=0"))

                // UPnP action errors arrive as HTTP 500 with the code in a SOAP fault; only the
                // code is logged and the failure itself is unchanged.
                f.parentFault = "<errorCode>701</errorCode><errorDescription>No such object v_1</errorDescription>"
                messages.clear()
                library.playable("dlna://id/v_1")
                assertTrue(messages.single().contains("parent={phase=response http=500 upnp_error=701 pages=0"))
                assertFalse(messages.single().contains("No such object"))
                f.parentFault = "<errorCode>not-a-number</errorCode>"
                messages.clear()
                library.playable("dlna://id/v_1")
                assertTrue(messages.single().contains("parent={phase=response http=500 upnp_error=unparsed pages=0"))
                f.parentFault = null

                PlaybackPrivacy.mode = "none"
                f.mode = "full"
                f.parentAvailable = true
                messages.clear()
                f.browse(library)
                assertEquals(f.fixture.url + "/movie.mp4", library.playable("dlna://id/v_1"))
                assertTrue(messages.isEmpty())
            }
        } finally {
            DlnaClient.log = previousLog
            PlaybackPrivacy.mode = previousMode
        }
    }

    @Test fun privateReferencesAreNotPersistedOrBackfilledLater() {
        try {
            PlaybackPrivacy.mode = "none"
            CaptionFixture().use { f ->
                val library = f.library(); val uri = f.browse(library)
                assertEquals(1, f.tracks(library, uri).size)
                assertEquals(0, JSONObject(f.state).getJSONArray("references").length())
                PlaybackPrivacy.mode = "all"
                library.browse("id", "unrelated")
                assertEquals(0, JSONObject(f.state).getJSONArray("references").length())
                library.clearPlaybackReferences()
                assertEquals(1, JSONObject(f.state).getJSONArray("servers").length())
            }
        } finally { PlaybackPrivacy.mode = "all" }
    }

    @Test fun omittedMetadataKeepsDirectorySubtitleAfterRestart() {
        CaptionFixture().use { f ->
            val uri = f.browse(f.library())
            f.mode = "omits"
            val restored = f.library()
            assertEquals(1, f.tracks(restored, uri).size)
            assertEquals(listOf("children:0", "metadata:v_1", "children:0"), f.requests)
            assertEquals("0", JSONObject(f.state).getJSONArray("references").getJSONObject(0).getString("parent_id"))
        }
    }

    @Test fun playedSubtitleReferenceSurvivesBrowsingAnotherDirectoryAndRestart() {
        CaptionFixture().use { f ->
            val library = f.library(); val uri = f.browse(library)
            assertEquals(1, f.tracks(library, uri).size)
            f.unrelatedCount = 300
            assertEquals(300, library.browse("id", "unrelated").length())
            f.mode = "omits"
            assertEquals(1, f.tracks(f.library(), uri).size)
            f.parentCaptions = false
            assertTrue(f.library().subtitles(uri).isEmpty())
            f.parentCaptions = true
            assertEquals(1, f.tracks(f.library(), uri).size)
        }
    }

    @Test fun playedSubtitleReferenceSurvivesInMemoryBrowseCacheEviction() {
        CaptionFixture().use { f ->
            val library = f.library(); val uri = f.browse(library)
            assertEquals(1, f.tracks(library, uri).size)
            f.unrelatedCount = DlnaClient.MAX_BROWSE_ITEMS
            assertEquals(DlnaClient.MAX_BROWSE_ITEMS, library.browse("id", "unrelated").length())
            f.mode = "omits"
            assertEquals(1, f.tracks(library, uri).size)
        }
    }

    @Test fun playbackReferenceBankIsBoundedAndRefreshesExistingItemsBeforeEviction() {
        MediaServerClientTest.Fixture { _, _, body ->
            assertTrue(body.contains("BrowseMetadata"))
            val id = Regex("<ObjectID>(.*?)</ObjectID>").find(body)!!.groupValues[1]
            MediaServerClientTest.Reply(body = soap(xml("""<item id="$id"><res protocolInfo="http-get:*:video/mp4:*">/$id.mp4</res><res protocolInfo="http-get:*:text/srt:*">/$id.srt</res></item>""")).toByteArray())
        }.use { fixture ->
            val server = DlnaClient.Server("id", "Fixture", fixture.url, fixture.url).json()
            val references = JSONArray()
            for (id in 0..32) references.put(JSONObject().put("uri", fixture.url + "/$id.mp4")
                .put("object_id", "$id").put("server", server))
            var state = JSONObject().put("references", references).toString()
            val library = DlnaLibrary({ state }, { state = it })
            for (id in 0..31) assertEquals(1, library.subtitles(fixture.url + "/$id.mp4").size)
            assertEquals(1, library.subtitles(fixture.url + "/0.mp4").size)
            assertEquals(1, library.subtitles(fixture.url + "/32.mp4").size)
            val bank = JSONObject(state).getJSONArray("playback_references")
            assertEquals(32, bank.length())
            val ids = (0 until bank.length()).map { bank.getJSONObject(it).getString("object_id") }
            assertFalse(ids.contains("1"))
            assertTrue(ids.contains("0"))
            assertEquals("32", ids.last())
        }
    }

    @Test fun emptyMetadataRevalidatesDirectoryInsteadOfErasingTracks() {
        CaptionFixture().use { f ->
            val library = f.library(); val uri = f.browse(library)
            f.mode = "empty"
            assertEquals(1, f.tracks(library, uri).size)
        }
    }

    @Test fun metadataUsesObjectIdAcrossVideoUrlChangesWithoutExtraDirectoryReads() {
        CaptionFixture().use { f ->
            val library = f.library(); val uri = f.browse(library)
            f.mode = "changed_uri"
            assertEquals(1, f.tracks(library, uri).size)
            assertEquals(listOf("children:0", "metadata:v_1"), f.requests)
        }
    }

    @Test fun anotherObjectWithTheSameVideoUriCannotSupplyCaptions() {
        CaptionFixture().use { f ->
            val library = f.library(); val uri = f.browse(library)
            f.mode = "wrong_id"
            assertEquals("/movie.srt", library.subtitles(uri).single().url.path)
            assertEquals(listOf("children:0", "metadata:v_1", "children:0"), f.requests)
        }
    }

    @Test fun confirmedSubtitleRemovalAndLaterAdditionAreReflectedInHistory() {
        CaptionFixture().use { f ->
            val uri = f.browse(f.library())
            f.mode = "omits"; f.parentCaptions = false
            assertTrue(f.library().subtitles(uri).isEmpty())
            f.parentCaptions = true
            assertEquals(1, f.tracks(f.library(), uri).size)
        }
    }

    @Test fun removedVideoDoesNotTakeAnotherItemsSubtitleOrItsOwnOldCache() {
        CaptionFixture().use { f ->
            val library = f.library(); val uri = f.browse(library)
            f.mode = "removed_video"; f.parentCaptions = false; f.includeOther = true
            assertTrue(library.subtitles(uri).isEmpty())
        }
    }

    @Test fun failedParentRefreshPreservesValidatedBytesButLaterRemovalClearsThem() {
        CaptionFixture().use { f ->
            val library = f.library(); val uri = f.browse(library)
            f.mode = "omits"; f.parentAvailable = false
            assertEquals(1, f.tracks(library, uri).size)
            f.parentAvailable = true; f.parentCaptions = false
            assertTrue(library.subtitles(uri).isEmpty())
        }
    }

    @Test fun legacyReferenceCanLearnParentFromMetadataAndRejectRemovedCaptions() {
        CaptionFixture().use { f ->
            val uri = f.browse(f.library())
            val data = JSONObject(f.state)
            data.getJSONArray("references").getJSONObject(0).apply { remove("parent_id"); remove("subtitle_origin") }
            f.state = data.toString()
            f.mode = "omits"; f.parentInMetadata = true; f.parentCaptions = false
            assertTrue(f.library().subtitles(uri).isEmpty())
            assertEquals("0", JSONObject(f.state).getJSONArray("references").getJSONObject(0).getString("parent_id"))
        }
    }

    @Test fun legacyReferenceWithoutParentRetainsOnlyReadableSubtitleBytes() {
        CaptionFixture().use { f ->
            val uri = f.browse(f.library())
            val data = JSONObject(f.state)
            data.getJSONArray("references").getJSONObject(0).apply { remove("parent_id"); remove("subtitle_origin") }
            f.state = data.toString(); f.mode = "omits"
            val restored = f.library()
            assertEquals(1, f.tracks(restored, uri).size)
            f.downloadAvailable = false
            assertTrue(f.tracks(restored, uri).isEmpty())
        }
    }

    @Test fun headerOnlyServersRefreshTheHeaderWithoutParentBrowseOnReplay() {
        CaptionFixture().use { f ->
            f.parentCaptions = false; f.header = true
            val library = f.library(); val uri = f.browse(library)
            assertEquals(1, f.tracks(library, uri).size)
            assertEquals(1, f.tracks(library, uri).size)
            f.header = false
            assertTrue(library.subtitles(uri).isEmpty())
            assertEquals(1, f.requests.count { it == "children:0" })
            assertEquals(3, f.requests.count { it == "head" })
        }
    }

    @Test fun thru3dVirtualFilesTakeCaptionsFromDidlWithoutAHeadProbe() {
        CaptionFixture().use { f ->
            f.directoryResource = "/passthrough_seek/movie.mp4.alpha.seek.mp4?mode=alpha"
            f.parentCaptions = false; f.header = true; f.mode = "empty"
            val library = f.library(); val uri = f.browse(library)
            assertTrue(library.subtitles(uri).isEmpty())
            assertEquals(0, f.requests.count { it == "head" })
        }
        CaptionFixture().use { f ->
            f.directoryResource = "/passthrough_seek/movie.mp4.alpha.seek.mp4?mode=alpha"
            f.mode = "empty"
            val library = f.library(); val uri = f.browse(library)
            assertEquals(1, f.tracks(library, uri).size)
            assertEquals(0, f.requests.count { it == "head" })
        }
    }

    @Test fun completeMetadataAndHttpFailureKeepTheirExistingFastPaths() {
        CaptionFixture().use { f ->
            val library = f.library(); val uri = f.browse(library)
            assertEquals(1, f.tracks(library, uri).size)
            f.mode = "http_error"
            assertEquals(1, f.tracks(library, uri).size)
            assertEquals(listOf("children:0", "metadata:v_1", "metadata:v_1"), f.requests)
        }
    }

    @Test fun subtitlePrefixesMissingFromDidlDoNotBreakTheWholeDirectory() {
        val body = """<container id="folder"><dc:title>Folder</dc:title></container>
            <item id="with"><dc:title>Movie with subtitles</dc:title>
                <res protocolInfo="http-get:*:video/mp4:*" pv:subtitleFileUri="/movie.ass" pv:subtitleFileType="ass">/movie.mp4</res>
                <sec:CaptionInfoEx sec:type="srt">/movie.srt</sec:CaptionInfoEx></item>
            <item id="without"><dc:title>Other movie</dc:title><res protocolInfo="http-get:*:video/mp4:*">/other.mp4</res></item>"""
        val didl = """<?xml version="1.0" encoding="utf-8"?><DIDL-Lite xmlns="urn:schemas-upnp-org:metadata-1-0/DIDL-Lite/" xmlns:dc="http://purl.org/dc/elements/1.1/">$body</DIDL-Lite>"""
        MediaServerClientTest.Fixture { _, _, _ -> MediaServerClientTest.Reply(body = soap(didl).toByteArray()) }.use { fixture ->
            val entries = DlnaClient.browse(DlnaClient.Server("id", "test", fixture.url, fixture.url), "0")
            assertEquals(3, entries.length())
            val tracks = entries.getJSONObject(1).getJSONArray("subtitles")
            assertEquals(2, tracks.length())
            assertEquals(fixture.url + "/movie.srt", tracks.getJSONObject(0).getString("url"))
            assertEquals(fixture.url + "/movie.ass", tracks.getJSONObject(1).getString("url"))
        }
    }

    @Test fun captionNamespaceFallbackPreservesExplicitDeclarationsAndXmlValidation() {
        val video = """<item id="1"><res protocolInfo="http-get:*:video/mp4:*">http://nas/movie.mp4</res>
            <sec:CaptionInfoEx sec:type="srt">http://nas/movie.srt</sec:CaptionInfoEx></item>"""
        val foreign = """<DIDL-Lite xmlns:sec="urn:other">$video</DIDL-Lite>"""
        assertEquals(0, DlnaClient.didl(foreign).getJSONObject(0).getJSONArray("subtitles").length())
        for (bad in listOf("<DIDL-Lite><unknown:caption/></DIDL-Lite>",
            "<DIDL-Lite><item id=\"1\"><title>A & B</title></item></DIDL-Lite>",
            "<DIDL-Lite/><DIDL-Lite/>", "text<DIDL-Lite/>",
            "<!DOCTYPE DIDL-Lite [<!ENTITY x SYSTEM \"file:///private\">]><DIDL-Lite>&x;</DIDL-Lite>"))
            assertThrows(Exception::class.java) { DlnaClient.didl(bad) }
    }

    @Test fun manualLocationsValidateAndPreserveExplicitProxyPath() {
        assertEquals("http://192.168.2.10:8200", DlnaClient.address("192.168.2.10", "8200"))
        assertEquals("http://[::1]:8200", DlnaClient.address("::1", "8200"))
        assertEquals("https://nas.example:443", DlnaClient.address("nas.example", "443", "https"))
        for (port in listOf("", "0", "65536", "abc", "8200.0"))
            assertThrows(IllegalStateException::class.java) { DlnaClient.address("nas", port) }
        for (host in listOf("", "bad host", "nas:8200", "http://nas/description.xml", "user@nas"))
            assertThrows(IllegalStateException::class.java) { DlnaClient.address(host, "8200") }
        assertEquals("http://192.168.2.10:8200/description.xml", DlnaClient.descriptionLocations(" 192.168.2.10:8200 ").first())
        assertEquals(listOf("https://nas.example/proxy/device.xml?x=1"), DlnaClient.descriptionLocations("https://nas.example/proxy/device.xml?x=1"))
        assertTrue(DlnaClient.descriptionLocations("[::1]:8200").first().contains("[::1]:8200"))
        for (bad in listOf("", "ftp://nas/file", "http://user:key@nas/", "http://nas:99999/", "http://nas/#part", "bad host"))
            assertThrows(IllegalStateException::class.java) { DlnaClient.descriptionLocations(bad) }
    }

    @Test fun ptResourcesDeduplicateSecPvAndRetainLanguagesFormatsAndQueryIdentities() {
        val didl = xml(item("""<res protocolInfo="http-get:*:video/mp4:*" p:subtitleFileUri="/subs/movie.srt?mime=text/srt" p:subtitleFileType="srt">/media/movie.mp4</res>
            <res protocolInfo="http-get:*:application/x-subrip:*">/subs/movie.srt</res>
            <res protocolInfo="http-get:*:text/srt:*">/subs/movie.srt?mime=text/srt</res>
            <res protocolInfo="http-get:*:application/x-ass:*" xml:lang="zh">/subs/movie.zh.ASS</res>
            <res protocolInfo="http-get:*:application/x-ssa:*" xml:lang="ja">/subs/movie.ja.ssa</res>
            <res protocolInfo="http-get:*:text/vtt:*" xml:lang="en">/subs/movie.en.vtt</res>
            <res protocolInfo="http-get:*:text/srt:*">/caption?track=1</res>
            <res protocolInfo="http-get:*:text/srt:*">/caption?track=2</res>
            <s:CaptionInfoEx s:type="srt">/subs/movie.srt?mime=text/srt</s:CaptionInfoEx>
            <s:CaptionInfo s:type="srt">/subs/movie.srt?mime=text/srt</s:CaptionInfo>"""))
        val entries = DlnaClient.didl(didl, "http://nas:8200/description.xml")
        assertEquals(1, entries.length())
        assertEquals("http://nas:8200/media/movie.mp4", entries.getJSONObject(0).getString("uri"))
        val tracks = entries.getJSONObject(0).getJSONArray("subtitles")
        assertEquals(6, tracks.length())
        assertEquals("http://nas:8200/subs/movie.srt", tracks.getJSONObject(0).getString("url"))
        assertEquals("zh · ASS", tracks.getJSONObject(1).getString("title"))
        assertEquals("ja · SSA", tracks.getJSONObject(2).getString("title"))
        assertEquals("en · VTT", tracks.getJSONObject(3).getString("title"))
        assertNotEquals(tracks.getJSONObject(4).getString("url"), tracks.getJSONObject(5).getString("url"))
    }

    @Test fun secAndPvOnlyServersWorkAndUnsafeLinksNeverBecomeTracks() {
        for (caption in listOf("<s:CaptionInfoEx s:type=\"ass\">/captions/1</s:CaptionInfoEx>",
            "<s:CaptionInfo s:type=\"ssa\">/captions/1</s:CaptionInfo>",
            "<res protocolInfo=\"http-get:*:image/jpeg:*\" p:subtitleFileUri=\"/captions/1\" p:subtitleFileType=\"vtt\">/cover.jpg</res>")) {
            val tracks = DlnaClient.didl(xml(item("<res protocolInfo=\"http-get:*:video/mp4:*\">/movie.mp4</res>$caption")), "http://nas/desc.xml")
                .getJSONObject(0).getJSONArray("subtitles")
            assertEquals(1, tracks.length())
        }
        val unsafe = listOf("file:///private.srt", "http://user:pass@nas/a.srt", "javascript:alert(1)", "http://nas/a.srt#fragment")
        val body = unsafe.joinToString("") { "<s:CaptionInfoEx s:type=\"srt\">${escape(it)}</s:CaptionInfoEx>" }
        assertEquals(0, DlnaClient.didl(xml(item("<res protocolInfo=\"http-get:*:video/mp4:*\">http://nas/movie.mp4</res>$body")))
            .getJSONObject(0).getJSONArray("subtitles").length())
    }

    @Test fun manualServerPersistsWithoutMulticastMergesAndRollsBackFailedEdits() {
        var state = ""
        var fail = false
        var found = emptyList<DlnaClient.Server>()
        MediaServerClientTest.Fixture { request, _, _ ->
            MediaServerClientTest.Reply(if (request.contains("/rootDesc.xml")) 200 else 404, body = description.toByteArray())
        }.use { fixture ->
            fun library() = DlnaLibrary({ state }, { if (fail) error("disk full"); state = it }, { found })
            val first = library()
            val endpoint = URI(fixture.url)
            val id = first.save(JSONObject().put("host", endpoint.host).put("port", endpoint.port.toString()).put("name", "Remote NAS"))
            assertEquals("uuid:pt", id)
            assertEquals(fixture.url + "/rootDesc.xml", first.servers().getJSONObject(0).getString("location"))
            val restored = library()
            found = listOf(DlnaClient.Server(id, "Auto", fixture.url + "/other.xml", fixture.url + "/other"))
            assertEquals(1, restored.refresh().length())
            assertEquals("Remote NAS", restored.servers().getJSONObject(0).getString("name"))
            assertTrue(restored.servers().getJSONObject(0).getBoolean("manual"))
            fail = true
            assertThrows(IllegalStateException::class.java) { restored.save(JSONObject().put("id", id).put("location", fixture.url).put("name", "New")) }
            assertEquals("Remote NAS", restored.servers().getJSONObject(0).getString("name"))
            assertThrows(IllegalStateException::class.java) { restored.remove(id) }
            assertEquals(1, restored.servers().length())
            fail = false
            restored.remove(id)
            assertEquals(0, restored.servers().length())
            assertEquals(0, library().servers().length())
        }
    }

    @Test fun savedEndpointsSurviveDiscoveryFailure() {
        val row = DlnaClient.Server("id", "Saved", "http://nas/description.xml", "http://nas/cds").json()
        val library = DlnaLibrary({ JSONObject().put("servers", JSONArray().put(row)).toString() }, {}, { error("multicast blocked") })
        assertEquals("Saved", library.refresh().getJSONObject(0).getString("name"))
    }

    @Test fun namespacedDescriptionsKeepServiceVersionAcrossRestart() {
        val xml = """<d:root xmlns:d="urn:schemas-upnp-org:device-1-0"><d:URLBase>/proxy/</d:URLBase><d:device><d:friendlyName>Namespaced NAS</d:friendlyName><d:UDN>uuid:v2</d:UDN><d:service><d:serviceType>urn:schemas-upnp-org:service:ContentDirectory:2</d:serviceType><d:controlURL>cds</d:controlURL></d:service></d:device></d:root>"""
        val selected = DlnaClient.describe("http://nas:8200/description.xml", xml)!!
        assertEquals("Namespaced NAS", selected.name)
        assertEquals("http://nas:8200/proxy/cds", selected.controlUrl)
        assertEquals("urn:schemas-upnp-org:service:ContentDirectory:2", selected.serviceType)
        var endpoint = ""
        var state = ""
        var browsed = false
        MediaServerClientTest.Fixture { request, headers, body ->
            if (request.contains("/proxy/cds")) {
                assertEquals("\"urn:schemas-upnp-org:service:ContentDirectory:2#Browse\"", headers["soapaction"])
                assertTrue(body.contains("xmlns:u=\"urn:schemas-upnp-org:service:ContentDirectory:2\""))
                browsed = true
                MediaServerClientTest.Reply(body = soap(this.xml("")).toByteArray())
            } else MediaServerClientTest.Reply(body = xml.toByteArray())
        }.use { fixture ->
            endpoint = fixture.url
            val library = DlnaLibrary({ state }, { state = it })
            val id = library.save(JSONObject().put("location", endpoint))
            assertEquals("Namespaced NAS", library.servers().getJSONObject(0).getString("name"))
            val restored = DlnaLibrary({ state }, {})
            assertEquals(0, restored.browse(id, "0").length())
            assertTrue(browsed)
        }
    }

    @Test fun browseReplayRefreshRemovalAndCaptionHeaderReachOriginalByteStreams() {
        var endpoint = ""
        var state = ""
        var metadata = false
        var captions = true
        var header = false
        val payload = "1\r\n00:00:00,000 --> 00:00:02,000\r\n字幕 & Subtitle\r\n".toByteArray()
        val flags = mutableListOf<String>()
        val fixture = MediaServerClientTest.Fixture { request, headers, body ->
            val path = request.split(' ')[1]
            when {
                path == "/description.xml" -> MediaServerClientTest.Reply(body = description.toByteArray())
                path == "/control/cds" -> {
                    metadata = body.contains("BrowseMetadata")
                    flags.add(if (metadata) "metadata" else "children")
                    assertTrue(body.contains("<ObjectID>${if (metadata) "v_1" else "0"}</ObjectID>"))
                    val caption = if (captions) "<res protocolInfo=\"http-get:*:application/x-subrip:*\" xml:lang=\"zh\">$endpoint/subs/movie.srt</res>" else ""
                    MediaServerClientTest.Reply(body = soap(xml(item("<res protocolInfo=\"http-get:*:video/mp4:*\">$endpoint/media/movie.mp4</res>$caption"))).toByteArray())
                }
                request.startsWith("HEAD ") -> {
                    assertEquals("1", headers["getcaptioninfo.sec"])
                    MediaServerClientTest.Reply(headers = if (header) "CaptionInfo.sec: /subs/movie.srt\r\n" else "", body = byteArrayOf())
                }
                path == "/subs/movie.srt" -> MediaServerClientTest.Reply(headers = "Content-Type: application/x-subrip\r\n", body = payload)
                else -> MediaServerClientTest.Reply(404, body = byteArrayOf())
            }
        }
        fixture.use {
            endpoint = fixture.url
            val library = DlnaLibrary({ state }, { state = it })
            val id = library.save(JSONObject().put("location", endpoint))
            val entries = library.browse(id, "0")
            val video = entries.getJSONObject(0).getString("uri")
            val restored = DlnaLibrary({ state }, { state = it })
            val links = restored.subtitles(video)
            assertTrue(metadata)
            assertEquals(1, links.size)
            val tracks = SidecarSubtitles.forDlna(links) { source, name ->
                assertEquals("movie.srt", name)
                val result = ByteArray(payload.size)
                source.open().use { reader -> assertEquals(payload.size, reader.read(0, result, result.size)) }
                assertArrayEquals(payload, result)
                source.close()
                "http://127.0.0.1/subtitle.srt"
            }
            assertEquals("zh · SRT", tracks.single().title)
            captions = false
            assertTrue(restored.subtitles(video).isEmpty())
            header = true
            assertEquals(endpoint + "/subs/movie.srt", restored.subtitles(video).single().url.toString())
            assertEquals(listOf("children", "metadata", "metadata", "children", "metadata", "children"), flags)
            assertTrue(restored.subtitles("http://unknown/video.mp4").isEmpty())
        }
    }

    @Test fun individualDownloadFailuresDoNotHideValidAssSsaOrVttBytes() {
        val originals = mapOf("ass" to "[Script Info]\n[Events]\nDialogue: 0,0:00:00.00,0:00:02.00,Default,,0,0,0,,{\\i1}字幕{\\i0}\\NSubtitle\n".toByteArray(),
            "ssa" to "[Script Info]\nScriptType: v4.00\n[Events]\nDialogue: Marked=0,0:00:00.00,0:00:02.00,Default,,0,0,0,,字幕\n".toByteArray(),
            "vtt" to "WEBVTT\n\n00:00:00.000 --> 00:00:02.000 align:start\n<i>字幕</i> & Subtitle\n".toByteArray())
        MediaServerClientTest.Fixture { request, _, _ ->
            val ext = request.split(' ')[1].substringAfterLast('.')
            MediaServerClientTest.Reply(body = originals[ext] ?: "<html>login</html>".toByteArray())
        }.use { fixture ->
            val links = (listOf("srt") + originals.keys).map { MediaSubtitleLink(URI(fixture.url + "/movie.$it"), it, it) }
            val tracks = SidecarSubtitles.forDlna(links) { source, name ->
                val expected = originals.getValue(name.substringAfterLast('.'))
                val result = ByteArray(expected.size)
                source.open().use { it.read(0, result, result.size) }
                assertArrayEquals(expected, result)
                source.close()
                name
            }
            assertEquals(listOf("ass", "ssa", "vtt"), tracks.map { it.title })
        }
    }

    @Test fun earlyItemsOnLargePagesHaveSubtitlesAndSelectedHistorySurvivesRestart() {
        var endpoint = ""
        var state = ""
        MediaServerClientTest.Fixture { request, _, body ->
            if (request.contains("/description.xml")) MediaServerClientTest.Reply(body = description.toByteArray())
            else {
                val numbers = if (body.contains("BrowseMetadata")) listOf(0) else (0 until 1000).toList()
                val items = numbers.joinToString("") { id -> """<item id="$id"><dc:title>Movie $id</dc:title><res protocolInfo="http-get:*:video/mp4:*">$endpoint/$id.mp4</res><res protocolInfo="http-get:*:text/srt:*">$endpoint/$id.srt</res></item>""" }
                MediaServerClientTest.Reply(body = soap(xml(items)).toByteArray())
            }
        }.use { fixture ->
            endpoint = fixture.url
            val library = DlnaLibrary({ state }, { state = it })
            val id = library.save(JSONObject().put("location", endpoint))
            assertEquals(1000, library.browse(id, "0").length())
            assertEquals(256, JSONObject(state).getJSONArray("references").length())
            val video = "$endpoint/0.mp4"
            assertEquals("$endpoint/0.srt", library.subtitles(video).single().url.toString())
            val restored = DlnaLibrary({ state }, {})
            assertEquals("$endpoint/0.srt", restored.subtitles(video).single().url.toString())
        }
    }

    @Test fun completeBrowseIncludesLaterPagesAndOffsetsCountUnsupportedItems() {
        val offsets = mutableListOf<Int>()
        MediaServerClientTest.Fixture { _, _, body ->
            assertTrue(body.contains("<SortCriteria></SortCriteria>")) // Works without server sort capabilities.
            val offset = Regex("<StartingIndex>([0-9]+)</StartingIndex>").find(body)!!.groupValues[1].toInt()
            offsets.add(offset)
            val children = when (offset) {
                0 -> """<container id="10"><dc:title>Folder10</dc:title></container><item id="unsupported"><dc:title>Spreadsheet</dc:title><res protocolInfo="http-get:*:application/octet-stream:*">/a.xlsx</res></item>"""
                2 -> """<item id="video"><dc:title>Movie10</dc:title><res protocolInfo="http-get:*:video/mp4:*">/v.mp4</res></item><container id="2"><dc:title>Folder2</dc:title></container>"""
                else -> error("Wrong offset $offset")
            }
            // The server caps each response to two, even though the client requested 1000.
            MediaServerClientTest.Reply(body = soap(xml(children), total = 4).toByteArray())
        }.use { fixture ->
            val server = DlnaClient.Server("id", "test", fixture.url, fixture.url)
            val entries = DlnaClient.browse(server, "0")
            assertEquals(listOf(0, 2), offsets)
            assertEquals(listOf("10", "2", "video"), (0 until entries.length()).map { entries.getJSONObject(it).getString("id") })
            assertEquals(fixture.url + "/v.mp4", entries.getJSONObject(2).getString("uri"))
        }
    }

    @Test fun serversWithoutCountsReadUntilEmptyRatherThanAssumingShortPageComplete() {
        val offsets = mutableListOf<Int>()
        MediaServerClientTest.Fixture { _, _, body ->
            val offset = Regex("<StartingIndex>([0-9]+)</StartingIndex>").find(body)!!.groupValues[1].toInt()
            offsets.add(offset)
            val children = if (offset < 2) """<container id="$offset"><dc:title>Folder$offset</dc:title></container>""" else ""
            val response = soap(xml(children)).replace(Regex("<(NumberReturned|TotalMatches|UpdateID)>.*?</\\1>"), "")
            MediaServerClientTest.Reply(body = response.toByteArray())
        }.use { fixture ->
            assertEquals(2, DlnaClient.browse(DlnaClient.Server("id", "test", fixture.url, fixture.url), "0").length())
            assertEquals(listOf(0, 1, 2), offsets)
        }
    }

    @Test fun repeatedChangedIncompleteOversizedAndFailedPagesNeverReturnPartialListing() {
        for (failure in listOf("repeat", "update", "total", "empty", "count", "oversize", "http")) {
            val offsets = mutableListOf<Int>()
            MediaServerClientTest.Fixture { _, _, body ->
                val offset = Regex("<StartingIndex>([0-9]+)</StartingIndex>").find(body)!!.groupValues[1].toInt()
                offsets.add(offset)
                if (offset > 0 && failure == "http") MediaServerClientTest.Reply(503, body = byteArrayOf())
                else {
                    val children = if (offset > 0 && failure == "empty") "" else
                        """<container id="${if (failure == "repeat") 0 else offset}"><dc:title>Folder</dc:title></container>"""
                    MediaServerClientTest.Reply(body = soap(xml(children),
                        total = if (failure == "oversize") 20_001 else if (offset > 0 && failure == "total") 3 else 2,
                        update = if (offset > 0 && failure == "update") 2 else 1,
                        returned = if (offset > 0 && failure == "count") 2 else if (children.isEmpty()) 0 else 1).toByteArray())
                }
            }.use { fixture ->
                assertThrows(Exception::class.java) { DlnaClient.browse(DlnaClient.Server("id", "test", fixture.url, fixture.url), "0") }
                assertEquals(if (failure == "oversize") listOf(0) else listOf(0, 1), offsets)
            }
        }
    }

    @Test fun pagedDirectoryKeepsEarlySubtitleReferencesInMemoryAndHistory() {
        var endpoint = ""
        var state = ""
        val offsets = mutableListOf<Int>()
        MediaServerClientTest.Fixture { _, _, body ->
            val metadata = body.contains("BrowseMetadata")
            val offset = Regex("<StartingIndex>([0-9]+)</StartingIndex>").find(body)!!.groupValues[1].toInt()
            if (!metadata) offsets.add(offset)
            val end = if (metadata) 1 else minOf(offset + 1000, 2100)
            val items = (offset until end).joinToString("") { id -> """<item id="$id"><dc:title>Movie$id</dc:title><res protocolInfo="http-get:*:video/mp4:*">$endpoint/$id.mp4</res><res protocolInfo="http-get:*:text/srt:*">$endpoint/$id.srt</res></item>""" }
            MediaServerClientTest.Reply(body = soap(xml(items), total = if (metadata) 1 else 2100).toByteArray())
        }.use { fixture ->
            endpoint = fixture.url
            val server = DlnaClient.Server("id", "test", endpoint, endpoint)
            state = JSONObject().put("servers", JSONArray().put(server.json())).toString()
            val library = DlnaLibrary({ state }, { state = it })
            assertEquals(2100, library.browse("id", "0").length())
            assertEquals(listOf(0, 1000, 2000), offsets)
            assertEquals(256, JSONObject(state).getJSONArray("references").length())
            assertEquals("$endpoint/0.srt", library.subtitles("$endpoint/0.mp4").single().url.toString())
            assertEquals("$endpoint/0.srt", DlnaLibrary({ state }, {}).subtitles("$endpoint/0.mp4").single().url.toString())
            assertEquals(listOf(0, 1000, 2000), offsets) // BrowseMetadata remains a single-item request.
        }
    }

    /** a film from the history whose server no longer answers. */
    @Test fun aServerThatIsNotThereIsNamed() {
        val report = PlaybackFailure.from(DlnaLibrary.ServerMissing(), "resolving")
        assertEquals("dlna_server_missing", report.reason)
        assertEquals("DLNA server unavailable", report.detail)
        assertEquals("unknown", PlaybackFailure.from(DlnaClient.EmptyMetadataResponse(), "resolving").reason)
    }
}
