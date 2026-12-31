package org.vrpassthroughplayer.plugin

import java.net.URI
import java.net.URLDecoder
import java.util.concurrent.CopyOnWriteArrayList
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import org.vrpassthroughplayer.plugin.MediaServerClientTest.Fixture
import org.vrpassthroughplayer.plugin.MediaServerClientTest.Reply

/** The starred performers of a server. The answers have the shape Emby 4.10.3 and Jellyfin 12.2.0 gave. */
class EmbyPeopleTest {
    private fun args(request: String) = URI(request.split(' ')[1]).rawQuery.orEmpty().split('&').filter { '=' in it }
        .associate { it.substringBefore('=') to URLDecoder.decode(it.substringAfter('='), "UTF-8") }
    private fun path(request: String) = URI(request.split(' ')[1]).path
    private fun account(url: String, provider: String = "emby") = MediaServerAccount("people", "Test", url, "fake", provider, "user1")
    private fun actor(index: Int, starred: Boolean = true) = JSONObject().put("Id", "p$index").put("Name", "Actor %02d".format(index)).put("Type", "Person")
        .put("UserData", JSONObject().put("IsFavorite", starred)).put("ImageTags", JSONObject().apply { if (index == 1) put("Primary", "tag1") })
    private fun reply(body: JSONObject) = Reply(body = body.toString().toByteArray())
    private fun <T> client(url: String, provider: String = "emby", use: (EmbyClient) -> T): T =
        MediaServerHttp(account(url, provider)).use { use(EmbyClient(account(url, provider), it)) }
    private val people = JSONObject().put("mode", "people").put("favorites", true)
    private fun ask(vararg extra: Pair<String, Any>) = JSONObject(people.toString()).apply { extra.forEach { put(it.first, it.second) } }

    @Test fun embyListsStarredPeopleByPage() {
        val asked = CopyOnWriteArrayList<String>()
        Fixture { request, _, _ ->
            asked.add(request)
            val start = args(request).getValue("StartIndex").toInt()
            reply(JSONObject().put("Items", JSONArray((start until minOf(55, start + 48)).map { actor(it + 1) })).put("TotalRecordCount", 55))
        }.use { server ->
            client(server.url) { emby ->
                val first = emby.browse(ask("sort" to "created_at", "library_id" to "lib"))
                assertEquals(48, first.getJSONArray("entries").length()); assertEquals(55, first.getInt("total"))
                val query = args(asked.single())
                assertTrue(path(asked.single()).endsWith("/Persons"))
                assertEquals("IsFavorite", query["Filters"]); assertEquals("user1", query["UserId"]); assertEquals("SortName", query["SortBy"])
                assertFalse("Stars are not limited to a library", "ParentId" in query)
                val actor = first.getJSONArray("entries").getJSONObject(0)
                assertEquals("p1", actor.getString("id")); assertEquals("person", actor.getString("kind"))
                assertEquals("Actor 01", actor.getString("title")); assertTrue(actor.getBoolean("favorite"))
                assertEquals("tag1", actor.getJSONObject("cover_image").getString("image_tag")); assertTrue(actor.getBoolean("has_cover"))
                assertFalse("No portrait, no request for one", first.getJSONArray("entries").getJSONObject(1).getBoolean("has_cover"))
                // One star was taken off in between: the next page starts after the 47 still listed.
                assertEquals("p48", emby.browse(ask("page" to 2, "start_index" to 47)).getJSONArray("entries").getJSONObject(0).getString("id"))
                assertEquals(7, emby.browse(ask("page" to 2)).getJSONArray("entries").length())
            }
        }
    }

    @Test fun aSearchAmongThemHasNoSizeOfItsOwn() {
        Fixture { request, _, _ ->
            assertEquals("Act", args(request)["SearchTerm"])
            reply(JSONObject().put("Items", JSONArray((1..48).map(::actor))).put("TotalRecordCount", 0))
        }.use { server ->
            client(server.url) { emby ->
                val found = emby.browse(ask("q" to "Act"))
                assertTrue(found.getBoolean("total_open")); assertEquals(49, found.getInt("total"))
            }
        }
    }

    @Test fun jellyfinHandsTheWholeListOverAtOnce() {
        val asked = CopyOnWriteArrayList<String>()
        Fixture { request, _, _ ->
            asked.add(request)
            reply(JSONObject().put("Items", JSONArray((60 downTo 1).map(::actor))).put("TotalRecordCount", 60))
        }.use { server ->
            client(server.url, "jellyfin") { jellyfin ->
                val all = jellyfin.browse(people)
                assertEquals(60, all.getJSONArray("entries").length()); assertEquals(60, all.getInt("total"))
                assertEquals("Actor 01", all.getJSONArray("entries").getJSONObject(0).getString("title"))
                assertFalse("StartIndex" in args(asked.single())); assertFalse("Limit" in args(asked.single()))
                assertEquals(0, jellyfin.browse(ask("page" to 2)).getJSONArray("entries").length())
            }
        }
    }

    @Test fun oneStarIsReadAndChanged() {
        val asked = CopyOnWriteArrayList<String>()
        Fixture { request, _, _ ->
            asked.add(request)
            reply(if ("/FavoriteItems/" in request) JSONObject().put("IsFavorite", request.startsWith("POST")) else actor(1))
        }.use { server ->
            client(server.url) { emby ->
                val person = emby.person(JSONObject().put("scene_id", "p1")).getJSONObject("person")
                assertTrue(path(asked.last()).endsWith("/Users/user1/Items/p1")); assertTrue(person.getBoolean("favorite"))
                assertFalse(emby.favorite(JSONObject().put("scene_id", "p1").put("favorite", false)).getBoolean("favorite"))
                assertTrue(asked.last().startsWith("DELETE")); assertTrue(path(asked.last()).endsWith("/Users/user1/FavoriteItems/p1"))
                assertTrue(emby.favorite(JSONObject().put("scene_id", "p1").put("favorite", true)).getBoolean("favorite"))
            }
        }
    }

    @Test fun onlyServersKnownToKeepSuchStarsOfferThem() {
        Fixture { _, _, _ -> throw AssertionError("Nothing is asked") }.use { server ->
            for ((provider, offered) in mapOf("emby" to true, "jellyfin" to true, "fnos" to false))
                client(server.url, provider) { assertEquals(provider, offered, it.capabilities().getBoolean("favorite_people")) }
            client(server.url, "fnos") { fnos ->
                assertEquals("Server query unsupported", assertThrows(MediaServerFailure::class.java) { fnos.browse(people) }.code)
            }
        }
    }

    /** Only with EMBY_PEOPLE_PROBE=provider|address|user|password of a test server with starred performers, several
     * parted by ";". The one star it takes off is put back. Prints counts: no names. */
    @Test fun aRealServerKeepsTheStars() {
        val probes = System.getenv("EMBY_PEOPLE_PROBE").orEmpty().split(';').map { it.split('|') }.filter { it.size == 4 }
        org.junit.Assume.assumeTrue(probes.isNotEmpty())
        probes.forEach(::keepsTheStars)
    }

    private fun keepsTheStars(probe: List<String>) {
        val open = MediaServerAccount("people", "Test", MediaServerAccount.address(probe[1]), "", probe[0])
        val account = MediaServerHttp(open).use { EmbyClient(open, it).login(probe[2], probe[3]) }
        MediaServerHttp(account).use { http ->
            val emby = EmbyClient(account, http)
            fun starred(): List<JSONObject> {
                val found = ArrayList<JSONObject>(); var page = 1
                while (true) {
                    val answer = emby.browse(ask("page" to page++)); val entries = answer.getJSONArray("entries")
                    for (index in 0 until entries.length()) found.add(entries.getJSONObject(index))
                    if (entries.length() == 0 || found.size >= answer.getInt("total")) return found
                }
            }
            val before = starred(); val ids = before.map { it.getString("id") }
            println("PROBE ${probe[0]} starred=${before.size} portraits=${before.count { it.getBoolean("has_cover") }}")
            assertTrue("The test server needs starred performers", ids.isNotEmpty()); assertEquals(ids.size, ids.toSet().size)
            val one = ids.first()
            fun star() = emby.person(JSONObject().put("scene_id", one)).getJSONObject("person").getBoolean("favorite")
            assertTrue(star())
            try {
                assertFalse(emby.favorite(JSONObject().put("scene_id", one).put("favorite", false)).getBoolean("favorite"))
                assertFalse(star()); assertEquals(ids - one, starred().map { it.getString("id") })
            } finally { emby.favorite(JSONObject().put("scene_id", one).put("favorite", true)) }
            assertTrue(star()); assertEquals(ids, starred().map { it.getString("id") })
        }
    }
}
