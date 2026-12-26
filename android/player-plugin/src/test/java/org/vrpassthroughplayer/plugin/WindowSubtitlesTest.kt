package org.vrpassthroughplayer.plugin

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.Locale

class WindowSubtitlesTest {
    private fun file(id: Int, title: String, codec: String = "subrip") = WindowSubtitle(id, title, "", codec, true, title)
    private fun inside(id: Int, title: String = "", language: String = "", codec: String = "subrip") = WindowSubtitle(id, title, language, codec, false)
    private fun starts(expected: Int, language: String, vararg tracks: WindowSubtitle) =
        assertEquals(expected, WindowSubtitles.automatic("Film.2024.mkv", tracks.toList(), WindowSubtitleRule(reading = language.replace('-', '_'))))

    @Test fun listsWhatTheWindowCanShow() {
        val status = JSONObject("""{"subtitles":[{"id":1,"external":false,"title":"","language":"chi","codec":"hdmv_pgs_subtitle","file":""},
            {"id":2,"external":false,"codec":"eia_608"},{"id":3,"external":true,"title":"Film.srt","codec":"subrip","file":"/proc/self/fd/9"}]}""")
        val found = WindowSubtitles.read(status, mapOf("/proc/self/fd/9" to "Film.srt"))
        assertEquals(listOf(1, 3), found.map { it.id })
        assertTrue(found[0].picture && !found[1].picture)
        assertEquals("Film.srt", found[1].source)
        assertTrue(WindowSubtitles.read(JSONObject(), emptyMap()).isEmpty())
    }

    @Test fun startsWithTheFileOfTheFilm() {
        starts(0, "zh-Hans", inside(1, language = "chi"))
        starts(3, "ja", inside(1), file(2, "film.2024.en.srt"), file(3, "film.2024.ass"), file(4, "Film.2024.zh.srt"))
        starts(2, "en", inside(1), file(2, "anything.srt"))
    }

    @Test fun thenInTheLanguageOfTheApp() {
        val files = arrayOf(file(1, "Film.2024.en.srt"), file(2, "Film.2024.zh.srt"), file(3, "Film.2024.zh_TW.srt"), file(4, "Film.2024.chs.ass"), file(5, "Film.2024.chs.srt"))
        starts(5, "zh-Hans", *files)
        starts(3, "zh-Hant", *files)
        starts(1, "en", *files)
        starts(0, "ja", *files)
        starts(2, "zh-Hant", files[0], files[1])
    }

    @Test fun theLanguagesOfTheSettingsComeFirst() {
        fun picks(expected: Int, order: List<String>, reading: String, vararg tracks: WindowSubtitle) =
            assertEquals(expected, WindowSubtitles.automatic("Film.2024.mkv", tracks.toList(), WindowSubtitleRule(order = order, reading = reading)))
        val own = arrayOf(inside(1, language = "eng"), inside(2, language = "chi"), inside(3, "繁體中文", "chi"), inside(4, "简体中文", "zh"), file(5, "Film.2024.srt"))
        picks(4, listOf("zh"), "zh_Hans", *own)
        picks(3, listOf("zh"), "zh_Hant", *own)
        picks(2, listOf("zh"), "en", *own)
        picks(1, listOf("en", "zh"), "zh_Hans", *own)
        picks(5, listOf("ja"), "zh_Hans", *own) // none: the file of the film
        picks(4, listOf("ja", "zh"), "zh_Hans", *own)
        picks(7, listOf("de"), "en", inside(6, language = "fre"), inside(7, language = "ger"))
        picks(7, listOf("ko"), "en", inside(6, language = "pt-BR"), inside(7, language = "kor"))
        picks(6, listOf("pt"), "en", inside(6, language = "pt-BR"), inside(7, language = "kor"))
        assertEquals(0, WindowSubtitles.automatic("Film.2024.mkv", own.toList(), WindowSubtitleRule(false, listOf("zh"), "zh_Hans")))
    }

    @Test fun findsTheTrackOfTheImmersiveApp() {
        val tracks = listOf(inside(1), inside(2), file(3, "Film.srt"))
        assertEquals(0, WindowSubtitles.find(WindowSubtitleChoice(0), tracks))
        assertEquals(2, WindowSubtitles.find(WindowSubtitleChoice(2), tracks))
        assertEquals(3, WindowSubtitles.find(WindowSubtitleChoice(7, "Film.srt"), tracks))
        assertNull(WindowSubtitles.find(WindowSubtitleChoice(3), tracks))
        assertNull(WindowSubtitles.find(WindowSubtitleChoice(3, "Other.srt"), tracks))
    }

    @Test fun choiceCrossesBothWays() {
        val sent = """{"uri":"file:///a.mkv","name":"a","subtitle_rule":{"auto":false,"order":["zh","en"],"reading":"zh_Hant"},"subtitle":{"id":2,"source":"a.srt","title":"a.srt","encoding":"gbk","delay":-1.5}}"""
        assertEquals(WindowSubtitleChoice(2, "a.srt", "a.srt", "GB18030", -1.5), WindowFilm.parse(sent)!!.subtitle)
        assertEquals(WindowSubtitleRule(false, listOf("zh", "en"), "zh_Hant"), WindowSubtitleRule.parse(sent))
        assertNull(WindowSubtitleRule.parse(""))
        assertNull(WindowSubtitleRule.parse("""{"uri":"file:///a.mkv"}"""))
        val film = WindowFilm("file:///a.mkv", "a", 0)
        assertTrue(!JSONObject(film.json()).has("subtitle"))
        val back = JSONObject(film.copy(subtitle = WindowSubtitleChoice(0, "a.srt")).json())
        assertEquals("a.srt", back.getJSONObject("subtitle").getString("source"))
        assertEquals(WindowSubtitleChoice(0, "a.srt"), WindowFilm.parse(back.toString())!!.subtitle)
    }

    @Test fun namesTracks() {
        fun name(track: WindowSubtitle) = WindowSubtitles.label(track, 4, "Subtitles", Locale.ENGLISH)
        assertEquals("Subtitles 4", name(inside(9)))
        assertEquals("Subtitles 4", name(inside(9, language = "und")))
        assertEquals("Chinese", name(inside(9, language = "chi")))
        assertEquals("German · Forced", name(inside(9, "Forced", "ger")))
        assertEquals("English (SDH)", name(inside(9, "English (SDH)", "en")))
        assertEquals("Film.en.srt", name(file(9, "Film.en.srt")))
    }
}
