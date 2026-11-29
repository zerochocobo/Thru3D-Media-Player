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
}
