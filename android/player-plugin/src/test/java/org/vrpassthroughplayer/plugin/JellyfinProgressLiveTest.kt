package org.vrpassthroughplayer.plugin

import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Assume.assumeTrue
import org.junit.Test
import java.util.UUID

/** Opt-in, against a real server. Another device watches; what the headset then reads is checked, and the sample is put back. */
class JellyfinProgressLiveTest {
    private val url = System.getenv("VRPP_JELLYFIN_TEST_URL").orEmpty()
    private val username = System.getenv("VRPP_JELLYFIN_TEST_USERNAME").orEmpty()
    private val password = System.getenv("VRPP_JELLYFIN_TEST_PASSWORD")

    private fun signIn(): MediaServerAccount {
        assumeTrue("Optional local Jellyfin progress integration", url.isNotEmpty() && username.isNotEmpty() && password != null)
        val anonymous = MediaServerAccount(UUID.randomUUID().toString(), "Thru3D progress test", MediaServerAccount.address(url), "", "jellyfin")
        return MediaServerHttp(anonymous).use { EmbyClient(anonymous, it).login(username, password!!) }
    }

    private fun MediaServerHttp.json(account: MediaServerAccount, path: String, body: JSONObject? = null, method: String = if (body == null) "GET" else "POST"): JSONObject {
        val raw = String(bytes(account.endpoint(path), 4 * 1024 * 1024, body, method = method), Charsets.UTF_8)
        return if (raw.isBlank()) JSONObject() else JSONObject(raw)
    }

    @Test fun whatAnotherDeviceWatchedIsReadWithItsDateOnHomeAndDetail() {
        val headset = signIn(); val phone = signIn()
        MediaServerHttp(headset).use { http -> MediaServerHttp(phone).use { other ->
            val client = EmbyClient(headset, http)
            val item = http.json(headset, "Users/${headset.userId}/Items?Recursive=true&IncludeItemTypes=Movie&Limit=50&EnableUserData=true")
                .getJSONArray("Items").objects().firstOrNull { item ->
                    val state = item.optJSONObject("UserData") ?: JSONObject()
                    item.optLong("RunTimeTicks") > 3600L * 10000000 && state.optLong("PlaybackPositionTicks") == 0L && !state.optBoolean("Played")
                }
            assumeTrue("Need an unwatched film longer than an hour", item != null)
            val id = item!!.getString("Id")
            fun watch(from: Long, to: Long) {
                val body = { seconds: Long -> JSONObject().put("ItemId", id).put("MediaSourceId", id).put("CanSeek", true)
                    .put("PlayMethod", "DirectPlay").put("PositionTicks", seconds * 10000000) }
                other.json(phone, "Sessions/Playing", body(from))
                other.json(phone, "Sessions/Playing/Progress", body(to))
                other.json(phone, "Sessions/Playing/Stopped", body(to))
            }
            try {
                val began = System.currentTimeMillis()
                watch(0, 1500)
                val rows = mapOf("resume" to client.homeResume().getJSONArray("resume").objects().first { it.getString("id") == id },
                    "recent" to client.home(JSONObject()).getJSONArray("recent_opened").objects().first { it.getString("id") == id },
                    "detail" to client.detail(id))
                for ((where, row) in rows) {
                    assertEquals(where, 1500_000L, row.getLong("position_ms"))
                    assertTrue(where, row.getLong("server_played_ms") in began - 5000..System.currentTimeMillis() + 5000)
                    assertFalse(where, row.optBoolean("position_unknown"))
                }
                watch(1500, 2400)
                assertEquals(2400_000L, client.detail(id).getLong("position_ms"))
                watch(2400, 7100) // near the end: the server calls it watched and starts it over
                val finished = client.detail(id)
                assertEquals(0L, finished.getLong("position_ms"))
                assertTrue(finished.getLong("server_played_ms") >= began - 5000)
                assertTrue(client.homeResume().getJSONArray("resume").objects().none { it.getString("id") == id })
                println("Live Jellyfin progress: resume row, recent row, detail and a finished film verified")
            } finally {
                http.json(headset, "UserPlayedItems/$id?UserId=${headset.userId}", method = "DELETE")
                other.json(phone, "Sessions/Logout", JSONObject()); http.json(headset, "Sessions/Logout", JSONObject())
            }
        } }
    }

    @Test fun aSeasonIsListedByEpisodeNumber() {
        val account = signIn()
        MediaServerHttp(account).use { http ->
            try {
                val client = EmbyClient(account, http)
                val episode = http.json(account, "Users/${account.userId}/Items?Recursive=true&IncludeItemTypes=Episode&Limit=50")
                    .getJSONArray("Items").objects().firstOrNull { it.optInt("IndexNumber") > 1 && it.optString("SeasonId").isNotBlank() }
                assumeTrue("Need a numbered episode", episode != null)
                val detail = client.detail(episode!!.getString("Id"))
                val queue = client.browse(JSONObject().put("mode", "episode_queue").put("page", 1)
                    .put("series_id", detail.getString("series_id")).put("season_id", detail.getString("season_id"))).getJSONArray("entries").objects()
                val numbers = queue.map { it.getInt("episode_number") }
                assertEquals(numbers.sorted(), numbers)
                assertTrue(queue.any { it.getString("id") == episode.getString("Id") })
                println("Live Jellyfin season: $numbers")
            } finally { http.json(account, "Sessions/Logout", JSONObject()) }
        }
    }
}
