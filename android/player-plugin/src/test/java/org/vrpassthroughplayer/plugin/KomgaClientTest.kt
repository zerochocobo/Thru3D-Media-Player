package org.vrpassthroughplayer.plugin

import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import org.vrpassthroughplayer.plugin.MediaServerClientTest.Fixture
import org.vrpassthroughplayer.plugin.MediaServerClientTest.Reply
import java.util.concurrent.CopyOnWriteArrayList

class KomgaClientTest {
    private fun account(url: String) = MediaServerAccount("kt","Test",url,"secret","komga", username="reader")
    private fun reply(text: String, headers: String = "") = Reply(headers=headers,body=text.toByteArray())
    private fun raw(format: String = "PDF", status: String = "READY") = JSONObject()
        .put("id","B1").put("seriesId","S1").put("name","book")
        .put("media",JSONObject().put("mediaProfile",format).put("status",status).put("pagesCount",9))
        .put("metadata",JSONObject().put("title","中文").put("number","2"))
        .put("readProgress",JSONObject().put("page",4))
    @Test fun loginReusesSessionOnlyWithinAccountAndRetriesOnceOnExpiration() {
        val seen = CopyOnWriteArrayList<Map<String,String>>()
        Fixture { request,h,_ ->
            seen.add(h)
            when {
                request.contains("/users/me") -> reply("{\"id\":\"reader\",\"roles\":[]}","Set-Cookie: KOMGA-SESSION=abcd1234; HttpOnly\r\n")
                h["cookie"] != null -> Reply(401,body=byteArrayOf())
                else -> reply("[]")
            }
        }.use { server ->
            val a = account(server.url)
            MediaServerHttp(a).use { assertEquals("Test",KomgaClient(a,it).probe()) }
            assertTrue(seen[0]["authorization"]!!.startsWith("Basic "))
            assertEquals("KOMGA-SESSION=abcd1234",seen[1]["cookie"])
            assertNull(seen[1]["authorization"])
            assertEquals(seen[0]["authorization"],seen[2]["authorization"])
            val key = a.copy(username="")
            MediaServerHttp(key).use { KomgaClient(key,it).probe() }
            assertEquals("secret",seen.last()["x-api-key"])
            assertNull(seen.last()["authorization"])
            assertNull(seen.last()["cookie"])
            assertFalse(key.json().toString().contains("secret"))
        }
        assertEquals("http://reader:25600",MediaServerAccount.address("reader","komga"))
    }

    @Test fun serverPagesAndSearchPreserveBookIdentityAndFilters() {
        val calls = CopyOnWriteArrayList<Pair<String,String>>()
        Fixture { path,_,body ->
            calls.add(path to body)
            reply("{\"totalElements\":808,\"content\":[${raw()}]}")
        }.use { server ->
            val a = account(server.url)
            MediaServerHttp(a).use {
                val client = KomgaClient(a,it)
                val q = JSONObject().put("parent_id","s-S1").put("page",2).put("q","中文")
                    .put("reading","UNREAD").put("format","PDF").put("ready",true)
                val response = client.browse(q)
                assertTrue(calls[0].first.startsWith("POST /api/v1/books/list?page=1&size=48 "))
                assertEquals("中文", JSONObject(calls[0].second).getString("fullTextSearch"))
                for (field in listOf("seriesId","S1","readStatus","mediaProfile","mediaStatus","deleted"))
                    assertTrue(calls[0].second.contains(field))
                assertEquals(808,response.getInt("total"))
                val entry = response.getJSONArray("entries").getJSONObject(0)
                assertEquals("medialib://kt/book/B1.pages",entry.getString("uri"))
                assertEquals(4,entry.getInt("read_page"))
                assertTrue(client.cover(entry.getString("id")).path.endsWith("/books/B1/thumbnail"))
                q.remove("q")
                client.browse(q.put("sort","volume").put("direction","ASC"))
                assertTrue(calls.last().first.contains("sort=metadata.numberSort,asc"))
                client.browse(q.put("parent_id","r-List"))
                assertTrue(calls.last().first.contains("/readlists/List/books?page=1&size=48"))
                val epub = raw("EPUB")
                assertEquals("medialib://kt/book/B1.epub",client.book(epub).getString("uri"))
                epub.getJSONObject("media").put("epubDivinaCompatible",true)
                assertEquals("pdf",client.book(epub).getString("kind"))
                assertFalse(client.book(raw("DIVINA","UNKNOWN")).getBoolean("ready"))
                assertEquals("Book analysis pending",assertThrows(MediaServerFailure::class.java) {
                    KomgaReading.requireReady(raw("DIVINA","UNKNOWN"))
                }.code)
                assertThrows(MediaServerFailure::class.java) { KomgaUri.parse(entry.getString("uri")+"?key=x",true) }
            }
        }
    }

    @Test fun imagePageStartsAtOneRetriesConversionAndRejectsAccessDenial() {
        val paths = CopyOnWriteArrayList<String>()
        Fixture { path,_,_ ->
            paths.add(path)
            when {
                path.contains("/pages/2?") -> Reply(403,body=byteArrayOf())
                path.contains("convert=jpeg") -> reply("image","Content-Type: image/jpeg\r\n")
                else -> reply("other","Content-Type: image/avif\r\n")
            }
        }.use { server ->
            val a = account(server.url)
            MediaServerHttp(a).use {
                assertEquals("image",String(KomgaReading.pageBytes(a,it,"B1",0)))
                assertEquals(2,paths.size)
                assertTrue(paths.first().contains("/books/B1/pages/1?"))
                assertEquals("Book access denied", assertThrows(MediaServerFailure::class.java) {
                    KomgaReading.pageBytes(a,it,"B1",1)
                }.code)
                assertEquals(3,paths.size)
            }
        }
    }

    @Test fun epubReadsOnceWithoutSeekingAndChecksLength() {
        var closed = false
        val src = KomgaReading.sequential("EPUB".byteInputStream(),-1,4) { closed = true }
        src.use {
            val buffer = ByteArray(2)
            src.open().use { reader ->
                assertEquals(2,reader.read(0,buffer,2))
                assertEquals("EP",String(buffer))
                assertThrows(IllegalStateException::class.java) { reader.read(0,buffer,2) }
                assertEquals(2,reader.read(2,buffer,2))
                assertEquals("UB",String(buffer))
            }
            assertThrows(IllegalStateException::class.java) { src.open() }
        }
        assertTrue(closed)
        assertThrows(MediaServerFailure::class.java) { KomgaReading.sequential("".byteInputStream(),3,4) {} }
    }
}
