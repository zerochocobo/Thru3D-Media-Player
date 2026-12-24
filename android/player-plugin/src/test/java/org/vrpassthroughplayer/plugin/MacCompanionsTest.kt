package org.vrpassthroughplayer.plugin

import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class MacCompanionsTest {
    @Test fun onlyTheSecondHalfOfAPairIsLeftOut() {
        assertEquals(setOf("._Film.mkv", "._Film.srt"), MediaKinds.macCompanions(listOf("Film.mkv", "._Film.mkv", "Film.srt", "._Film.srt", "other.mp4")))
        // No file of that name here: it may be somebody's film, so it stays in sight.
        for (alone in listOf(listOf("._Film.mkv"), listOf("._Film.mkv", "Film.mp4"), listOf("._Film.mkv", "film.mkv/"), listOf("._", ".mkv", "._film")))
            assertEquals(emptySet<String>(), MediaKinds.macCompanions(alone))
        assertEquals(emptySet<String>(), MediaKinds.macCompanions(listOf(".Film.mkv", "_Film.mkv", "Film.mkv")))
    }
    @Test fun searchResultsPairWithinOneFolder() {
        fun row(path: String, folder: Boolean = false) = JSONObject().put("name", path.substringAfterLast('/')).put("path", path).put("is_dir", folder)
        val rows = listOf(row("/a/Film.mkv"), row("/a/._Film.mkv"), row("/b/._Film.mkv"), row("/c/Film.mkv", true), row("/c/._Film.mkv"))
        assertEquals(listOf("/a/._Film.mkv"), CloudLibrary.searchCompanions(rows).map { it.getString("path") })
    }
}
