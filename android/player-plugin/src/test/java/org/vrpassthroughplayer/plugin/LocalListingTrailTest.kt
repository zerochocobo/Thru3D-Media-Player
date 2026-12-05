package org.vrpassthroughplayer.plugin

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class LocalListingTrailTest {
    @Test fun countsOnlyFilesTheListLeavesOut() {
        val hidden = HashMap<String, Int>()
        LocalListingTrail.countHidden(listOf("a.mp4", "b.M2V", "c.m2v", "d.m4s", ".nomedia", "e", "f.jpg", "g.dat-ü", "h.rmvb"), hidden)
        assertEquals(mapOf("m2v" to 2, "m4s" to 1, "none" to 1, "other" to 1), hidden)
    }

    @Test fun olderVideoFormatsAreListedAsVideo() {
        val names = listOf("phone.3gp", "Movie.RMVB", "clip.rm", "flash.f4v", "camera.ASF")
        for (name in names) {
            assertTrue(name, MediaKinds.listedFileName(name) && DlnaClient.isVideoName(name))
            assertEquals(name, "video", MediaKinds.fileNameKind(name))
        }
        val hidden = HashMap<String, Int>()
        LocalListingTrail.countHidden(names, hidden)
        assertTrue(hidden.isEmpty())
    }

    @Test fun summaryCarriesKindsAndSkippedExtensionsButNoNames() {
        val entries = JSONArray()
            .put(JSONObject().put("title", "Secret Folder").put("container", true))
            .put(JSONObject().put("title", "secret.mp4").put("container", false).put("kind", "video"))
            .put(JSONObject().put("title", "photo.jpg").put("container", false).put("kind", "image"))
        val text = LocalListingTrail.summary(entries, mapOf("rmvb" to 3, "m4s" to 1), allFiles = true, mounted = false, elapsedMs = 12)
        assertEquals("shown=dir:1,image:1,video:1 hidden=4 hidden_ext=rmvb:3,m4s:1 all_files=1 mounted=0 ms=12", text)
        assertFalse(text.contains("secret", ignoreCase = true))
    }

    @Test fun summaryStaysShortWithManyExtensions() {
        val hidden = (1..9).associate { "x$it" to it }
        val text = LocalListingTrail.summary(JSONArray(), hidden, allFiles = false, mounted = true, elapsedMs = 3)
        assertTrue(text, text.startsWith("shown=- hidden=45 hidden_ext=x9:9,x8:8,x7:7,x6:6,x5:5,+4"))
        assertTrue(text.toByteArray().size < 182)
    }
}
