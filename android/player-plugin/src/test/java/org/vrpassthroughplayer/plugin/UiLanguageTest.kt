package org.vrpassthroughplayer.plugin

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

class UiLanguageTest {
    private val i18n = generateSequence(File("").absoluteFile) { it.parentFile }.map { File(it, "app/godot/i18n") }.first { it.isDirectory }
    private val languages = UiLanguage.parse(File(i18n, "languages.json").readText())
    private val ids = languages.map { it.getString("id") }

    @Test fun systemLocalesRespectScriptBeforeRegion() {
        mapOf("en-US" to "en", "ja-JP" to "ja", "zh-CN" to "zh", "zh-SG" to "zh",
            "zh-TW" to "zh_Hant", "zh-HK" to "zh_Hant", "zh-MO" to "zh_Hant",
            "zh-Hant-CN" to "zh_Hant", "zh-Hans-TW" to "zh", "es-MX" to "es", "es-419" to "es",
            "ko-KR" to "ko", "de-AT" to "de", "sv-SE" to "en", "" to "en")
            .forEach { (locale, expected) -> assertEquals(locale, expected, UiLanguage.resolve(languages, "auto", locale)) }
    }
    @Test fun everyListedLanguageIsChosenByItsOwnLocale() {
        for (entry in languages) assertEquals(entry.getString("id"), UiLanguage.resolve(languages, "auto", entry.getString("tag")))
    }
    @Test fun explicitChoiceOverridesSystemAndKeepsLegacyChinese() {
        assertTrue(ids.containsAll(listOf("en", "ja", "zh", "zh_Hant")))
        for (choice in ids) assertEquals(choice, UiLanguage.resolve(languages, choice, "zh-TW"))
        assertEquals("ja", UiLanguage.resolve(languages, "invalid", "ja-JP"))
    }
    @Test fun everyLanguageHasTextsTheNativeScreensCanRead() {
        for (id in ids - "en") assertTrue(id, JSONObject(File(i18n, "ui/$id.json").readText()).getString("Settings").isNotEmpty())
    }
}
