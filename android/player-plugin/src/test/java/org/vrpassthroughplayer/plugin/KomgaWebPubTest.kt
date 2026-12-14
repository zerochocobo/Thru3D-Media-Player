package org.vrpassthroughplayer.plugin

import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import org.vrpassthroughplayer.plugin.MediaServerClientTest.Fixture
import org.vrpassthroughplayer.plugin.MediaServerClientTest.Reply
import java.util.concurrent.CopyOnWriteArrayList

class KomgaWebPubTest {
    @Test fun authorizedChapterOnlyNoForeignRequestsOrArchive() {
        val paths = CopyOnWriteArrayList<String>()
        val manifest = """{"readingOrder":[
            {"href":"/api/v1/books/ID/resource/OPS/one.xhtml"},
            {"href":"http://example.invalid/api/v1/books/ID/resource/OPS/two.xhtml"}],
            "resources":[{"type":"image/jpeg","href":"/api/v1/books/ID/resource/OPS/art.jpg"}],
            "toc":[{"href":"/api/v1/books/ID/resource/OPS/two.xhtml#p1","title":"Second"}]}"""
        Fixture { request,_,_ ->
            paths.add(request)
            val data = when {
                request.contains("/manifest ") -> manifest
                request.contains("/resource/OPS/two.xhtml ") -> """<h1>Part 2</h1><p>Page 1</p><img src="art.jpg"/>"""
                request.contains("/art.jpg ") -> "art"
                else -> """{"id":"ID","media":{"status":"READY","mediaProfile":"EPUB"}}"""
            }
            Reply(body=data.toByteArray())
        }.use { server ->
            val account = MediaServerAccount("test","Test",server.url,"key","komga")
            val cancel = CloudCancellation()
            KomgaWebPub.open(account,"ID",cancel,JSONObject().put("at","1/5/0")) {}.use { book ->
                assertEquals(1,book.index)
                assertEquals("Second",book.chapters[1].title)
                assertTrue(book.chapters[0].flow.blocks.isEmpty())
                assertTrue(book.chapters[1].flow.blocks.any { it is BookBlock.Image && it.path == "OPS/art.jpg" })
                assertNull(book.resource("../other"))
                assertEquals("art",String(book.resource("OPS/art.jpg")!!))
                assertEquals(4,paths.size)
                assertTrue(paths.all { it.startsWith("GET /api/v1/books/ID") })
                assertFalse(paths.any { it.contains("one.xhtml") || it.contains("file ") })
            }
        }
    }
    @Test fun preferNewerRemoteButKeepExactLocalPlaceAfterOwnSyncOrRestyle() {
        val progress = JSONObject().put("modified",11.5).put("locator",JSONObject().put("href","OPS/one.xhtml"))
        val settings = JSONObject().put("komga_saved",11).put("at","1/4/0")
        assertNotNull(KomgaWebPub.remotePosition(progress,settings))
        assertNull(KomgaWebPub.remotePosition(progress,settings.put("komga_saved",12)))
        assertNull(KomgaWebPub.remotePosition(progress,settings.put("komga_saved",-1)))
        assertNull(KomgaWebPub.remotePosition(progress.put("own_device",true),settings.put("komga_saved",11)))
        assertNull(KomgaWebPub.remotePosition(progress.put("completed",true),settings.put("at","")))
    }
}
