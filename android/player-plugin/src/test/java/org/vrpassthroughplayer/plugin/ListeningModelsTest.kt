package org.vrpassthroughplayer.plugin

import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File

class ListeningModelsTest {
    @get:Rule val temporary = TemporaryFolder()

    private fun repository(path: String) = JSONObject(File(generateSequence(File("").absoluteFile) { it.parentFile }
        .first { File(it, "third_party/narration").isDirectory }, path).readText())

    @Test fun everyListedLanguageHasAModelOfItsOwn() {
        val catalog = repository("app/godot/i18n/listening_packs.json")
        val seen = mutableMapOf<String, String>()
        for (language in catalog.keys()) {
            assertTrue(language, ListeningModels.supports(ListeningModels.BUILTIN, language))
            val pack = ListeningModels.Pack.of(catalog, language)
            assertTrue(language, pack.identity.matches(Regex("[a-f0-9]{64}")))
            assertNull("$language repeats ${seen[pack.identity]}", seen.put(pack.identity, language))
        }
        // Only what the language uses counts: another joiner in the same model changes nothing.
        val before = ListeningModels.Pack.of(catalog, "es").identity
        val files = catalog.getJSONObject("es").getJSONObject("files")
        files.put("joiner.it.onnx", JSONObject().put("bytes", 1).put("sha256", "0".repeat(64)))
        assertEquals(before, ListeningModels.Pack.of(catalog, "es").identity)
        files.getJSONObject("encoder.onnx").put("sha256", "0".repeat(64))
        assertNotEquals(before, ListeningModels.Pack.of(catalog, "es").identity)
        assertEquals("model_missing", runCatching { ListeningModels.Pack.of(catalog, "xx") }.exceptionOrNull()?.message)
        for (bad in listOf("", "auto", "../ja", "JA", "zh-hans", "no-Bokmål")) assertFalse(bad, ListeningModels.supports(ListeningModels.BUILTIN, bad))
    }

    @Test fun perLanguagePacksBelongOnlyToTheSmallRecognizer() {
        val spec = ListeningTaskSpec("1".repeat(64), "file:///test", "film", "de", "zh-Hans", 20.0, 1,
            -1, false, 0.0, true, false)
        for (lang in listOf("de", "es", "ar", "sr-Cyrl", "kmr")) {
            val task = spec.copy(language=lang)
            assertEquals(task, ListeningTaskSpec.parse(task.json()))
            assertTrue(runCatching { ListeningTaskSpec.parse(task.copy(backend="sensevoice").json()) }.isFailure)
            val cfg = JSONObject().put("enabled",true).put("lead",12).put("language",lang)
            assertEquals(lang, ListeningPolicy.Config.parse(cfg.toString()).language)
            assertTrue(runCatching { ListeningPolicy.Config.parse(cfg.put("backend","sensevoice").toString()) }.isFailure)
        }
    }

    @Test fun oldConfigsAndTasksAreBuiltinAndInvalidPairsAreRejected() {
        val json = JSONObject("""{"enabled":true,"language":"ja","lead":12}""")
        fun config() = ListeningPolicy.Config.parse(json.toString())
        assertEquals("tinyasr", config().backend)
        for (lang in listOf("auto", "ja", "zh", "ko", "en", "yue")) {
            json.put("language", lang).put("backend", "sensevoice")
            assertEquals(lang, config().language)
            json.put("backend", "tinyasr")
            assertEquals(lang != "auto", runCatching { config() }.isSuccess)
        }
        json.put("language", "ja").put("backend", "unknown")
        assertTrue(runCatching { config() }.isFailure)
        val spec = ListeningTaskSpec("1".repeat(64), "file:///test", "film", "ja", "", 20.0, 1,
            -1, false, 0.0, true, false, ListeningModels.senseId, "sensevoice")
        assertEquals(spec, ListeningTaskSpec.parse(spec.json()))
        val old = spec.json().apply { remove("model"); remove("backend") }
        assertEquals("tinyasr", ListeningTaskSpec.parse(old).backend)
        // A film queued for the recognizer before this one goes on with this one, under its own identity.
        val earlier = ListeningTaskSpec.parse(spec.json().put("backend", "moonshine").put("model", "b".repeat(64)))
        assertEquals("tinyasr", earlier.backend); assertEquals("", earlier.model)
        old.put("listening", true)
        assertFalse(ListeningTaskPolicy.delegated(spec, old))
        assertEquals("playback_priority", ListeningTaskPolicy.blocked(spec, old, true, false, "playback"))
        assertTrue(ListeningTaskPolicy.delegated(spec, old.put("backend", "sensevoice")))
        assertTrue(runCatching { ListeningTaskSpec.parse(old.put("language", "fr")) }.isFailure)
    }

    @Test fun wholeFilmsNeverMigrateBetweenBackendsInEitherDirection() {
        val models = listOf("a".repeat(64), ListeningModels.senseId)
        for (order in listOf(models, models.reversed())) {
            val root = temporary.newFolder()
            fun cache(id: String) = ListeningCueCache.obtainFor(root, "film", 20.0, "ja", id, 1, -1, false)
            val old = cache(order[0])
            old.add(ListeningPolicy.Cue(1.0, 2.0, "original"))
            assertTrue(old.translate("original", "en", "translation"))
            old.cover(0.0, 20.0)
            old.finish(20.0, 20.0)
            assertTrue(old.flush(true))
            assertTrue(old.complete(20.0))
            val next = cache(order[1])
            assertNotEquals(old.key, next.key)
            assertFalse(next.complete(20.0))
            assertNull(next.coveredEnd(1.0))
            assertEquals(0, next.count())
            assertEquals("", next.translation("original", "en"))
            assertSame(old, cache(order[0]))
            assertFalse(File(root, "models.json").readText().contains(ListeningModels.senseId))
            assertTrue(next.delete())
            assertEquals("translation", ListeningCueCache.load(root, old.key, false).translation("original", "en"))
        }
    }

    @Test fun automaticLanguagesAndTranslationKeysSurviveRestart() {
        val dir = temporary.newFolder()
        val cache = ListeningCueCache.load(dir, "auto", false)
        listOf("ja", "zh", "yue").forEachIndexed { i, lang ->
            cache.add(ListeningPolicy.clean(ListeningPolicy.Cue(i.toDouble(), i+1.0, "同", lang), "auto")!!)
        }
        assertEquals(listOf("ja", "yue"), cache.pending("zh-Hans").map { it.language })
        assertFalse(cache.translate("同", "zh-Hans", "lost language"))
        assertTrue(cache.translate("同", "zh-Hans", "A", "ja"))
        assertTrue(cache.translate("同", "zh-Hans", "B", "yue"))
        assertTrue(cache.flush(true))
        val restored = ListeningCueCache.load(dir, "auto", false)
        assertEquals(3, restored.translated("zh-Hans"))
        assertEquals("A", restored.translation("同", "zh-Hans", "ja"))
        assertEquals("B", restored.translation("同", "zh-Hans", "yue"))
        assertTrue(restored.pending("zh-Hans").isEmpty())
        assertEquals("yue", restored.rows(restored.cues(2.0,3.0), "zh-Hans").getJSONObject(0).getString("language"))
    }

    @Test fun incompleteOrCorruptDownloadsAreNotModels() {
        val root = temporary.newFolder()
        val ready = File(root, ListeningModels.MARKER)
        fun verify(active: Boolean) = runCatching { ListeningModels.verify(root) { active } }.exceptionOrNull()?.message
        assertEquals("model_missing", verify(true))
        ready.writeText("sensevoice")
        assertEquals("Cancelled", verify(false))
        assertTrue(ready.exists())
        File(root, "sensevoice-c71f0ce00bec.onnx").writeText("truncated")
        assertEquals("model_missing", verify(true))
        assertFalse(ready.exists())
    }
}
