package org.vrpassthroughplayer.plugin

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Test

class WebBrowserPickTest {
    private fun element(type: Int, source: String? = null, link: String? = null, text: String? = null, title: String? = null) =
        WebBrowserPick.element(1, 2, "https://page.test/list", type, source, link, text, title, null)

    @Test fun picturesInsideLinksOfferBoth() {
        val picked = element(1, "https://cdn.test/a/cover.jpg?w=300", "https://page.test/item/9", "Item nine")!!
        assertEquals(listOf("save_image", "open_link", "save_link", "copy_link", "copy_source", "copy_link_text"), picked.actions())
        val json = picked.json()
        assertEquals("image", json.getString("type"))
        assertEquals("Item nine", json.getString("title"))
        assertEquals("https://cdn.test/a/cover.jpg?w=300", json.getString("address"))
    }

    @Test fun streamedVideoCannotBeSavedButItsLinkCan() {
        val blob = element(2, "blob:https://page.test/1234")
        assertNull("A blob video alone offers nothing", blob)
        val linked = element(2, "blob:https://page.test/1234", "https://page.test/watch/1")!!
        assertEquals("none", linked.type)
        assertEquals(listOf("open_link", "save_link", "copy_link"), linked.actions())
        assertEquals(listOf("save_video", "copy_source"), element(2, "https://cdn.test/v.mp4")!!.actions())
    }

    @Test fun plainTextAndScriptLinksOfferNothing() {
        assertNull(element(0))
        assertNull(element(0, link = "javascript:void(0)", text = "Open"))
    }

    @Test fun inlinePicturesDecode() {
        val (mime, bytes) = WebBrowserPick.dataUri("data:image/png;base64,iVBORw0KGgo=")!!
        assertEquals("image/png", mime)
        assertEquals(8, bytes.size)
        assertNotNull(element(1, "data:image/gif;base64,R0lGODlhAQABAAAAACw="))
        assertEquals(listOf("save_image"), element(1, "data:image/gif;base64,R0lGODlhAQABAAAAACw=")!!.actions())
        assertNull(WebBrowserPick.dataUri("data:image/png;base64,iVBORw0KGgo=", limit = 4))
    }

    @Test fun pageKindsMapToElementTypes() {
        assertEquals(1, WebBrowserPick.kind("image"))
        assertEquals(2, WebBrowserPick.kind("video"))
        assertEquals(0, WebBrowserPick.kind("none"))
        val picked = WebBrowserPick.element(1, 2, "https://page.test", WebBrowserPick.kind("image"),
            "https://cdn.test/p.jpg", "https://page.test/next", "", "", null)!!
        assertEquals(listOf("save_image", "open_link", "save_link", "copy_link", "copy_source"), picked.actions())
    }

    @Test fun longestSelectionWins() {
        assertEquals("selected words", WebBrowserPick.chooseSelection(listOf("", "  ", "word", "selected words")))
        assertEquals("", WebBrowserPick.chooseSelection(listOf("", " ")))
        assertEquals(5, WebBrowserPick.chooseSelection(listOf("abcdefgh"), limit = 5).length)
    }
}
