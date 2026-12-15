package org.vrpassthroughplayer.plugin

import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import org.vrpassthroughplayer.plugin.MediaServerClientTest.Fixture
import org.vrpassthroughplayer.plugin.MediaServerClientTest.Reply
import java.time.Instant
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

class KomgaProgressTest {
    private val instant = Instant.parse("2026-12-01T00:00:01Z")

    @Test fun fixedBookUsesSamePositionsAndResumePolicyAsComics() {
        val progress = JSONObject().put("read_page",2).put("modified",105)
        val settings = JSONObject().put("at","0/0/0")
        assertNull(KomgaReading.restorePage(progress,settings,3))
        settings.put("komga_saved",100)
        assertEquals("0/1/0",KomgaReading.restorePage(progress,settings,3))
        assertNull(KomgaReading.restorePage(progress.put("own_device",true),settings,3))
        assertNull(KomgaReading.restorePage(progress.put("own_device",false).put("modified",99),settings,3))
        settings.put("at","")
        assertEquals("0/2/0",KomgaReading.restorePage(progress.put("read_page",10),settings,3))
        assertEquals("0/0/0",KomgaReading.restorePage(progress.put("completed",true),settings,3))
        val stream = object : KomgaReading.Pages {
            override val pages = 3
            override val komga = KomgaPlace("medialib://test/book/vol.pages","DIVINA")
            override val progress = JSONObject()
            override fun validate() {}
            override fun image(page: Int, request: CloudCancellation?): ByteArray = error("no image required for opening")
            override fun close() {}
        }
        KomgaSheets(stream,"Volume",BookStyle()).use {
            val meta = it.describe()
            assertEquals("Volume",meta.getString("title"))
            assertTrue(meta.getBoolean("fixed"))
            assertEquals("0/2/0",meta.getJSONArray("at").getString(2))
        }
    }
    private fun account(url: String) = MediaServerAccount("test","Reading",url,"key","komga")
    private fun chapter(href: String) = BookChapter("",BookFlow(listOf(
        BookBlock.Text("abcd",emptyList(),0,false),BookBlock.Text("efgh",emptyList(),0,false)),emptyMap()),href)

    @Test fun putsOneBasedPagesAcceptsEmptyResponseAndDoesNotRetryConflict() {
        val calls = CopyOnWriteArrayList<String>()
        val writes = CopyOnWriteArrayList<JSONObject>()
        Fixture { request,_,body ->
            calls.add(request)
            if (request.startsWith("GET")) Reply(body=writes.first().toString().toByteArray()) else {
                writes.add(JSONObject(body))
                Reply(if (writes.size == 1) 204 else 409,body=byteArrayOf())
            }
        }.use { server ->
            val a = account(server.url)
            val place = KomgaPlace("medialib://test/book/vol.pages","PDF")
            MediaServerHttp(a).use { http ->
                place.send(a,http,"2",false,instant) { true }
                assertTrue(calls.single().startsWith("PUT /api/v1/books/vol/progression "))
                val payload = writes.single()
                assertEquals(2,payload.getJSONObject("locator").getJSONObject("locations").getInt("position"))
                assertEquals(instant.toString(),payload.getString("modified"))
                val raw = JSONObject().put("id","vol").put("readProgress",JSONObject().put("page",2))
                val position = KomgaPlace.resume(a,http,raw)
                assertEquals(2,position.getInt("read_page"))
                assertTrue(position.getBoolean("own_device"))
                assertEquals(instant.epochSecond,position.getLong("modified"))
                val error = assertThrows(MediaServerFailure::class.java) {
                    place.send(a,http,"1",false,instant.minusSeconds(2)) { true }
                }
                assertEquals(409,error.httpStatus)
                place.send(a,http,"3",false,instant) { false }
                assertEquals(2,writes.size)
            }
        }
    }

    @Test fun mapsEncodedEpubHrefAndUsesValidatedPositionsAcrossFontChanges() {
        val chapters = KomgaChapters(listOf(chapter("cover.xhtml"),chapter("OPS/a +中.xhtml")))
        val writes = CopyOnWriteArrayList<JSONObject>()
        val paths = CopyOnWriteArrayList<String>()
        val rows = org.json.JSONArray()
        for ((i,p) in listOf(0.0,0.5,0.875).withIndex()) rows.put(JSONObject()
            .put("href","OPS/a +中.xhtml").put("type","application/xhtml+xml")
            .put("locations",JSONObject().put("progression",p).put("position",i+1)))
        Fixture { request,_,body ->
            paths.add(request)
            if (request.startsWith("GET")) Reply(body=JSONObject().put("positions",rows).toString().toByteArray())
            else { writes.add(JSONObject(body).getJSONObject("locator")); Reply(204,body=byteArrayOf()) }
        }.use { server ->
            val a = account(server.url)
            val text = KomgaPlace("medialib://test/book/vol.epub","EPUB",chapters)
            MediaServerHttp(a).use { http ->
                text.send(a,http,"1/1/1",false,instant) { true }
                assertEquals("OPS/a%20%2B%E4%B8%AD.xhtml",writes.single().getString("href"))
                assertEquals("1/1/1",chapters.restore(writes.single()))
                text.send(a,http,"1/1/2",true,instant) { true }
                assertEquals("1/1/3",chapters.restore(writes.last()))
                text.send(a,http,"0/0/0",false,instant) { true }
                assertEquals(2,writes.size)
                assertEquals(1,paths.count { it.startsWith("GET") })
                val fixed = KomgaPlace("medialib://test/book/fixed.pages","EPUB")
                fixed.send(a,http,"2",false,instant) { true }
                assertEquals(2,writes.last().getJSONObject("locations").getInt("position"))
            }
        }
    }

    @Test fun rapidTurnsCoalesceAndPrivacyCancelsPendingBooks() {
        val sent = CountDownLatch(1)
        val calls = CopyOnWriteArrayList<String>()
        Fixture { _,_,body -> calls.add(body); sent.countDown(); Reply(204,body=byteArrayOf()) }.use { server ->
            val first = KomgaPlace("medialib://test/book/one.pages","DIVINA")
            val other = KomgaPlace("medialib://test/book/two.pages","DIVINA")
            KomgaProgress { account(server.url) }.use { worker ->
                worker.turn(other,"99",false)
                worker.clear()
                for (page in 1..4) worker.turn(first,page.toString(),false)
                assertTrue(sent.await(6,TimeUnit.SECONDS))
                assertEquals(4,JSONObject(calls.single()).getJSONObject("locator").getJSONObject("locations").getInt("position"))
            }
        }
    }
}
