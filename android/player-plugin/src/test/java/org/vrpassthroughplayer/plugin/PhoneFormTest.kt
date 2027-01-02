package org.vrpassthroughplayer.plugin

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import java.net.InetAddress
import java.nio.file.Files

class PhoneFormTest {
    private val lan = InetAddress.getByName("192.168.1.20")
    private var now = 1_000_000L
    private fun spec() = JSONObject().put("title", "Translation <service>").put("done", "Saved").put("fields", JSONArray()
        .put(JSONObject().put("id", "provider").put("label", "Service").put("type", "select").put("value", "gemini")
            .put("options", JSONArray().put(JSONObject().put("value", "gemini").put("label", "Gemini")).put(JSONObject().put("value", "ollama").put("label", "Ollama"))))
        .put(JSONObject().put("id", "api_key").put("label", "Key").put("type", "password").put("value", "sk-already-stored").put("max", 512))
        .put(JSONObject().put("id", "model").put("label", "Model").put("value", "m\"1").put("max", 20))
        .put(JSONObject().put("id", "style_custom").put("label", "Style").put("type", "textarea").put("max", 500)))
    private fun form() = PhoneForm { now }

    @Test fun pageIsWriteOnlyAndEscaped() {
        val form = form(); val code = form.open(spec())
        assertTrue(Regex("[a-z2-9]{4}").matches(code)); assertEquals("waiting", form.state)
        val page = form.handle("GET", "/$code", "", lan)
        assertEquals(200, page.status)
        assertFalse("A stored key is never sent to the page", page.body.contains("sk-already-stored"))
        assertTrue(page.body.contains("Translation &lt;service&gt;") && page.body.contains("value=\"m&quot;1\""))
        assertTrue(page.body.contains("<option value=\"gemini\" selected>"))
        assertEquals(200, form.handle("GET", "/${code.uppercase()}/", "", lan).status)
    }

    @Test fun stepsAreWordsLinksAndCommandsToCopy() {
        val spec = spec().put("steps", JSONArray().put(JSONObject().put("text", "Get <it>").put("copy", "https://example.com/a?b=1&c=2"))
            .put(JSONObject().put("text", "Run").put("copy", "server.exe -m \"a b\"")).put(JSONObject().put("text", "Link").put("copy", "javascript:alert(1)")))
        val form = form(); val page = form.handle("GET", "/" + form.open(spec), "", lan).body
        assertTrue(page.contains("<li>Get &lt;it&gt;<br><a target=_blank rel=noreferrer href=\"https://example.com/a?b=1&amp;c=2\">"))
        assertTrue(page.contains("<code>server.exe -m &quot;a b&quot;</code>") && page.contains("<code>javascript:alert(1)</code>"))
        assertFalse(form().let { it.handle("GET", "/" + it.open(spec()), "", lan).body.contains("<ol>") })
    }

    @Test fun submissionIsCleanedDeliveredOnceAndClosesTheForm() {
        val form = form(); val code = form.open(spec())
        val body = "provider=ollama&api_key=&model=" + "x".repeat(40) + "&style_custom=line+one%0D%0Aline%07two&extra=1"
        assertEquals(200, form.handle("POST", "/$code", body, lan).status)
        assertEquals("received", form.state)
        val values = form.collect()!!
        assertEquals("ollama", values.getString("provider"))
        assertFalse("An empty key keeps the stored one", values.has("api_key"))
        assertEquals(20, values.getString("model").length)
        assertEquals("line one\nlinetwo", values.getString("style_custom"))
        assertFalse(values.has("extra"))
        assertNull(form.collect()); assertEquals("stopped", form.state)
        assertEquals(410, form.handle("GET", "/$code", "", lan).status)
    }

    @Test fun unknownOptionsAndControlCharactersAreDropped() {
        val form = form(); val code = form.open(spec())
        form.handle("POST", "/$code", "provider=evil&api_key=%20sk-1%0A2%20&model=a%0Ab", lan)
        val values = form.collect()!!
        assertFalse(values.has("provider"))
        assertEquals("sk-12", values.getString("api_key")); assertEquals("ab", values.getString("model"))
    }

    @Test fun guessesStrangersAndTimeCloseIt() {
        val form = form(); val code = form.open(spec())
        assertEquals(403, form.handle("GET", "/$code", "", InetAddress.getByName("8.8.8.8")).status)
        assertEquals(403, form.handle("GET", "/$code", "", null).status)
        assertEquals(404, form.handle("GET", "/favicon.ico", "", lan).status)
        repeat(4) { assertEquals(404, form.handle("GET", "/zzzz", "", lan).status) }
        assertEquals("waiting", form.state)
        assertEquals(404, form.handle("GET", "/zzzy", "", lan).status)
        assertEquals("Five wrong addresses close the form", "stopped", form.state)
        assertEquals(410, form.handle("GET", "/$code", "", lan).status)
        val again = form(); val next = again.open(spec())
        now += 20 * 60 * 1000L + 1
        assertTrue(again.expired()); assertEquals(410, again.handle("POST", "/$next", "model=a", lan).status)
        assertNull(again.collect())
        assertEquals(405, form().let { f -> f.handle("PUT", "/" + f.open(spec()), "", lan).status })
    }

    @Test fun badDefinitionsAreRefused() {
        assertThrows(Exception::class.java) { form().open(JSONObject().put("fields", JSONArray())) }
        assertThrows(Exception::class.java) { form().open(JSONObject().put("fields", JSONArray().put(JSONObject().put("id", "Bad Id")))) }
        assertThrows(Exception::class.java) { form().open(JSONObject().put("fields", JSONArray().put(JSONObject().put("id", "a").put("type", "file")))) }
        assertThrows(Exception::class.java) { form().open(JSONObject().put("fields", JSONArray().put(JSONObject().put("id", "a")).put(JSONObject().put("id", "a")))) }
    }

    @Test fun translationEnginesPersistBesideTheirLines() {
        val dir = Files.createTempDirectory("engine-cues").toFile()
        try {
            val cache = ListeningCueCache.obtain(dir, "film", false)
            cache.add(ListeningPolicy.Cue(0.0, 2.0, "a")); cache.add(ListeningPolicy.Cue(3.0, 5.0, "b")); cache.cover(0.0, 10.0)
            assertTrue(cache.translate("a", "ko", "가", "", "llm:0123456789abcdef"))
            assertTrue(cache.translate("b", "ko", "나"))
            assertTrue(cache.flush(true))
            val restored = ListeningCueCache.load(dir, "film", false)
            val rows = restored.rows(restored.cues(0.0, 10.0), "ko")
            assertEquals("llm:0123456789abcdef", rows.getJSONObject(0).getString("engine")); assertEquals("", rows.getJSONObject(1).getString("engine"))
            assertTrue("The same text from another engine is a change", cache.translate("a", "ko", "가", "", "llm:0123456789abcdef~"))
            assertFalse(cache.translationsSaved())
            assertTrue(cache.translate("a", "ko", "다", "", "NOT A TAG")); assertEquals("", cache.engine("a", "ko"))
        } finally { dir.deleteRecursively() }
    }
}
