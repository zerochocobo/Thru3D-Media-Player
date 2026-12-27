package org.vrpassthroughplayer.plugin

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class WebBrowserPromptTest {
    private fun option(id: String, label: String, selected: Boolean = false, disabled: Boolean = false,
        separator: Boolean = false, items: List<WebBrowserPrompt.Option>? = null) =
        WebBrowserPrompt.Option(id, label, selected, disabled, separator, items)

    @Test fun groupsBecomeHeadingsAndSeparatorsDrop() {
        val list = WebBrowserPrompt.items(listOf(
            option("1", " 人気順 ", selected = true),
            option("s", "", separator = true),
            option("g", "期間", items = listOf(option("2", "配信開始日"), option("3", "古い順", disabled = true))),
            option("h", "off", disabled = true, items = listOf(option("4", "x")))))
        assertEquals(6, list.length())
        assertEquals("人気順", list.getJSONObject(0).getString("label"))
        assertTrue(list.getJSONObject(0).getBoolean("selected"))
        val heading = list.getJSONObject(1)
        assertTrue(heading.getBoolean("group")); assertTrue(heading.getBoolean("disabled")); assertFalse(heading.getBoolean("selected"))
        assertEquals(1, list.getJSONObject(2).getInt("depth"))
        assertTrue(list.getJSONObject(5).getBoolean("disabled")) // inside a disabled optgroup
        assertEquals(setOf("1", "2"), WebBrowserPrompt.enabledIds(JSONObject().put("items", list)))
    }

    @Test fun longListsAreCapped() {
        val list = WebBrowserPrompt.items((0 until 2000).map { option("$it", "item $it") })
        assertEquals(WebBrowserPrompt.MAX_ITEMS, list.length())
    }

    @Test fun aHeadsetQuestionIsAnsweredOnce() {
        val answers = mutableListOf<Boolean>()
        val asked = WebBrowserPrompt.webVr("3d.example.com") { answers.add(it) }
        assertEquals("web_vr", asked.json.getString("kind"))
        assertTrue(asked.answer(JSONObject().put("response", "confirm")))
        asked.dismiss() // the page left before the panel closed
        assertEquals(listOf(true), answers)
        WebBrowserPrompt.webVr("3d.example.com") { answers.add(it) }.dismiss()
        assertEquals(listOf(true, false), answers)
    }

    @Test fun webVrNeedsGeckoWithoutItsGpuProcess() {
        for (line in listOf("dom.vr.webxr.enabled: true", "layers.gpu-process.enabled: false", "webgl.allow-in-parent: true"))
            assertTrue(line, WebVrNative.CONFIG.contains("  $line\n"))
    }
}
