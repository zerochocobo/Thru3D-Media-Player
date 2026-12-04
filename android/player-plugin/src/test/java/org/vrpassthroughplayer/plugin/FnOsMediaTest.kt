package org.vrpassthroughplayer.plugin

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class FnOsMediaTest {
    @Test fun mediaAddressAndNumberedEpisodePages() {
        assertEquals("http://192.168.1.8:8005", MediaServerAccount.address("192.168.1.8", "fnos"))
        assertEquals("https://nas.example/videos", MediaServerAccount.address("https://nas.example/videos", "fnos"))
        assertEquals("http://nas:9000", MediaServerAccount.address("http://nas:9000", "fnos"))
        assertEquals("http://192.168.1.8", MediaServerAccount.address("http://192.168.1.8", "jellyfin"))
        val seasons = JSONArray().put(JSONObject().put("Id", "season-a").put("Name", "Season 1").put("Type", "Season"))
        val episodes = JSONArray((1..51).map { JSONObject().put("Id", "e$it").put("Name", "Episode $it").put("Type", "Episode") })
        MediaServerClientTest.Fixture { request, headers, _ ->
            val route = request.substringAfter(' ').substringBefore(' ')
            val items = when {
                route.startsWith("/Shows/show/Seasons?") -> seasons
                route.startsWith("/Shows/show/Episodes?") && "SeasonId=season-a" in route && "Limit=49" in route -> {
                    val start = Regex("StartIndex=([0-9]+)").find(route)!!.groupValues[1].toInt()
                    JSONArray(episodes.objects().drop(start).take(49))
                }
                else -> null
            }
            val allowed = headers["x-emby-authorization"].orEmpty().contains("Token=\"fixture\"")
            MediaServerClientTest.Reply(if (allowed && items != null) 200 else 400,
                body = JSONObject().put("Items", items).toString().toByteArray())
        }.use { server ->
            val account = MediaServerAccount("vr", "fnOS", server.url, "fixture", "fnos", "viewer")
            MediaServerHttp(account).use { http ->
                val client = mediaClient(account, http)
                val query = JSONObject().put("mode", "folders").put("parent_type", "Series").put("parent_id", "show")
                val season = client.browse(query).getJSONArray("entries").getJSONObject(0)
                assertEquals("Season", season.getString("type"))
                query.put("parent_type", "Season").put("parent_id", season.getString("id")).put("series_id", season.getString("series_id"))
                val first = client.browse(query)
                val last = client.browse(query.put("page", 2))
                assertEquals(49, first.getInt("total"))
                assertEquals(51, last.getInt("total"))
                assertEquals(48, first.getJSONArray("entries").length())
                assertEquals(3, last.getJSONArray("entries").length())
                val episode = last.getJSONArray("entries").getJSONObject(0)
                assertEquals("medialib://vr/scene/e49", episode.getString("uri"))
                assertEquals("season-a", episode.getString("season_id"))
                assertEquals("/Items/e49/Images/Primary", client.image("e49", "Primary", 0, "image", 512).path)
            }
        }
    }

    @Test fun homeRowsAndActorsMatchWhatFnOsAnswers() {
        // Shapes as the fnOS media server answered them on 2026-12-03.
        val latest = JSONArray()
            .put(JSONObject().put("Id", "folder").put("Name", "Recordings").put("Type", "CollectionFolder").put("IsFolder", true))
            .put(JSONObject().put("Id", "film").put("Name", "Film").put("Type", "Movie").put("RunTimeTicks", 1120000000L)
                .put("ImageTags", JSONObject().put("Primary", "p1")).put("BackdropImageTags", JSONArray().put("p1")))
            .put(JSONObject().put("Id", "show").put("Name", "Show").put("Type", "Series").put("IsFolder", true)
                .put("ImageTags", JSONObject().put("Primary", "s1").put("Backdrop", "s1")).put("BackdropImageTags", JSONArray().put("s1")))
        val film = JSONObject().put("Id", "film").put("Name", "Film").put("Type", "Movie").put("Overview", "About")
            .put("ImageTags", JSONObject().put("Primary", "p1")).put("BackdropImageTags", JSONArray().put("p1"))
            .put("People", JSONArray().put(JSONObject().put("Id", "actor").put("Name", "Misaki").put("Type", "Actor").put("PrimaryImageTag", "Person")))
        MediaServerClientTest.Fixture { request, headers, _ ->
            val route = request.substringAfter(' ').substringBefore(' ')
            val body: String? = when {
                route == "/Users/viewer" -> JSONObject().put("Configuration", JSONObject().put("LatestItemsExcludes", JSONArray())).toString()
                route == "/Users/viewer/Views" -> JSONObject().put("Items", JSONArray().put(JSONObject().put("Id", "lib").put("Name", "MOVIE"))).toString()
                route.startsWith("/Users/viewer/Items/Latest?") && "ParentId=lib" in route -> latest.toString()
                route == "/Users/viewer/Items/film" -> film.toString()
                else -> null
            }
            val allowed = headers["x-emby-authorization"].orEmpty().contains("Token=\"fixture\"")
            if (allowed && body != null) MediaServerClientTest.Reply(200, body = body.toByteArray())
            else MediaServerClientTest.Reply(200, body = "<!doctype html><html></html>".toByteArray()) // fnOS answers unknown routes with its web page.
        }.use { server ->
            val account = MediaServerAccount("vr", "fnOS", server.url, "fixture", "fnos", "viewer")
            MediaServerHttp(account).use { http ->
                val client = mediaClient(account, http) as EmbyClient
                assertTrue(client.capabilities().getBoolean("home_latest"))
                val items = client.homeLatest().getJSONArray("latest").getJSONObject(0).getJSONArray("items")
                assertEquals(listOf("film", "show"), items.objects().map { it.getString("id") })
                assertTrue(items.getJSONObject(0).getJSONObject("image_variants").has("Backdrop"))
                val detail = client.detail("film")
                val actor = detail.getJSONArray("performers").getJSONObject(0)
                assertEquals("Misaki", actor.getString("name"))
                assertFalse(actor.getBoolean("has_cover"))
                assertEquals("/Items/film/Images/Backdrop", client.image("film", "Backdrop", 0, "p1", 1024).path)
            }
        }
    }
}
