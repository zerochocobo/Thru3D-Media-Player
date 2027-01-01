package org.vrpassthroughplayer.plugin

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import org.vrpassthroughplayer.plugin.MediaServerClientTest.Fixture
import org.vrpassthroughplayer.plugin.MediaServerClientTest.Reply
import java.net.URI
import java.util.concurrent.ConcurrentLinkedQueue

/** The answers are those of Jellyfin 12.2 and Emby 4.10.3. */
class EmbyPictureSubtitlesTest {
    private val folder = "C:\\films\\Film (2020)\\"
    private fun subtitle(index: Int, codec: String, path: String, language: String = "", text: Boolean = false, external: Boolean = true) = JSONObject()
        .put("Type", "Subtitle").put("Index", index).put("Codec", codec).put("IsExternal", external).put("IsTextSubtitleStream", text)
        .put("Language", language).put("DisplayTitle", "English - $codec").apply { if (path.isNotEmpty()) put("Path", folder + path) }

    private fun withServer(provider: String, streams: List<JSONObject>, sup: ByteArray = ByteArray(0), use: (MediaServerLibrary, String, ConcurrentLinkedQueue<String>) -> Unit) {
        val asked = ConcurrentLinkedQueue<String>()
        val body = JSONObject().put("MediaSources", JSONArray().put(JSONObject().put("Id", "source").put("Protocol", "File").put("SupportsDirectPlay", true)
            .put("Path", folder + "Film (2020).mkv").put("Size", 64).put("MediaStreams", JSONArray(streams)))).toString().toByteArray()
        fun part(all: ByteArray, range: String): Reply {
            val (from, to) = range.removePrefix("bytes=").split('-').let { it[0].toInt() to (it[1].toIntOrNull() ?: all.lastIndex) }
            return Reply(206, "Content-Type: application/octet-stream\r\nContent-Range: bytes $from-$to/${all.size}\r\n", all.copyOfRange(from, minOf(to, all.lastIndex) + 1))
        }
        Fixture { request, headers, _ ->
            val path = URI(request.split(' ')[1]).path
            when {
                path.endsWith("/PlaybackInfo") -> Reply(body = body)
                path.contains("/Subtitles/") -> { asked.add(path); part(sup, headers["range"] ?: "bytes=0-") }
                path.endsWith("/stream") -> part(ByteArray(64), headers["range"] ?: "bytes=0-")
                else -> Reply(404, body = ByteArray(0))
            }
        }.use { fixture -> LocalStreamServer().use { local ->
            val account = MediaServerAccount("fixture", "Test", fixture.url, "key", provider, "user1", "user")
            val library = MediaServerLibrary({ null }, { local }, { 1 }, emit = { _, _ -> }, getAccount = { account })
            try { use(library, MediaLibraryUri.scene(account.id, "film"), asked) } finally { library.close() }
        } }
    }

    @Test fun supFilesAreNamedLikeFilesBesideTheFilmAndReadOnlyWhenAskedFor() {
        val sup = ByteArray(300_000) { (it * 7).toByte() }
        for ((provider, codec) in listOf("jellyfin" to "PGSSUB", "emby" to "sup")) withServer(provider, listOf(
            subtitle(1, codec, "Film (2020).en.sup", "eng"), subtitle(2, codec, "Film (2020).sup"), subtitle(3, "DVDSUB", "Film (2020).idx", "en"),
            subtitle(4, codec, "", "eng", external = false)), sup) { library, uri, asked ->
            library.playable(uri)
            assertEquals("The one of the film's own name comes first", listOf("Film (2020).sup", "Film (2020).en.sup"), library.pictureSubtitles(uri))
            assertTrue(library.sidecarSubtitles(uri).isEmpty())
            assertTrue("Nothing is read for the list", asked.isEmpty())
            val track = library.openPictureSubtitle(uri, "Film (2020).en.sup")
            assertEquals("eng", track.language)
            assertTrue(track.location.startsWith("http://127.0.0.1:") && track.location.endsWith(".sup") && !track.location.contains("key"))
            assertArrayEquals(sup, URI(track.location).toURL().readBytes())
            assertEquals(setOf("/Videos/film/source/Subtitles/1/Stream.sup"), asked.toSet())
            library.release(track.location)
            assertThrows(Exception::class.java) { URI(track.location).toURL().readBytes() }
            assertThrows(MediaServerFailure::class.java) { library.openPictureSubtitle(uri, "Film (2020).de.sup") }
        }
    }

    @Test fun textSubtitlesStayAsTheyWereAndEveryNameIsUsable() {
        withServer("jellyfin", listOf(subtitle(0, "subrip", "Film (2020).en.srt", "eng", text = true), subtitle(1, "PGSSUB", "a.sup"), subtitle(2, "PGSSUB", "b\\A.sup"),
            subtitle(3, "PGSSUB", "", "fre").put("DisplayTitle", "../Fran/çais"), subtitle(4, "PGSSUB", "").put("DisplayTitle", ""))) { library, uri, _ ->
            library.playable(uri)
            val names = library.pictureSubtitles(uri)
            assertEquals(listOf("a.sup", "A.2.sup", "Fran çais.fre.sup", "PGS.sup"), names)
            assertTrue(names.all(SidecarSubtitles::supportedFile))
        }
    }

    @Test fun otherServersAreNotAsked() {
        withServer("fnos", listOf(subtitle(1, "sup", "Film (2020).sup"))) { library, uri, _ -> assertTrue(library.pictureSubtitles(uri).isEmpty()) }
        assertTrue(SidecarSubtitles.offersFiles("medialib://server/scene/film") && !SidecarSubtitles.supportsDirectory("medialib://server/scene/film"))
        assertFalse(SidecarSubtitles.offersFiles("dlna://server/film"))
    }
}
