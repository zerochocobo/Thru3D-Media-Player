package org.vrpassthroughplayer.plugin

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import java.net.URI
import java.util.concurrent.CopyOnWriteArrayList

class EmbyEpisodeGroupTest {
    private fun request(page: Int) = JSONObject().put("series_id", "series").put("season_id", "season").put("page", page)

    @Test fun onlyNumberedEmbyEpisodesExposeThePickerIdentity() {
        val raw = JSONObject().put("Name", "A title without digits").put("Id", "ep837").put("Type", "Episode")
            .put("SeasonId", "season").put("SeriesId", "series").put("IndexNumber", 837).put("ParentIndexNumber", 1)
        MediaServerClientTest.Fixture { request, _, _ ->
            val json = if (request.contains("/Images")) "[]" else raw.toString()
            MediaServerClientTest.Reply(body = json.toByteArray())
        }.use { fixture ->
            fun detail(provider: String = "emby"): JSONObject {
                val account = MediaServerAccount("test", "Test", fixture.url + "/emby", "fake", provider, "user1")
                return MediaServerHttp(account).use { EmbyClient(account, it).detail("ep837") }
            }
            assertEquals(837, detail().getInt("episode_number"))
            assertEquals(listOf(837, 837), listOf(detail("jellyfin").getInt("episode_number"), detail("jellyfin").getInt("search_episode")))
            assertFalse(detail("fnos").has("episode_number"))
            raw.put("IsMissing", true)
            assertTrue(detail().getBoolean("unavailable"))
            raw.remove("IsMissing")
            assertFalse(detail().has("special_number"))
            raw.put("ParentIndexNumber", 0)
            assertFalse(detail().has("episode_number"))
            assertEquals(listOf(0, 837), listOf(detail().getInt("season_number"), detail().getInt("special_number")))
            assertFalse("the searches must not take a special for a season's episode", detail().has("search_episode"))
            assertFalse(detail("jellyfin").has("episode_number"))
            assertEquals(837, detail("jellyfin").getInt("special_number"))
            raw.put("ParentIndexNumber", 1).put("Type", "Movie")
            assertFalse(detail().has("episode_number"))
            raw.put("Type", "Episode").put("IndexNumber", 20261215)
            assertFalse(detail().has("episode_number"))
        }
    }

    private fun season(numbers: List<Int>, provider: String = "emby", run: (EmbyClient, List<URI>) -> Unit) {
        val calls = CopyOnWriteArrayList<URI>()
        MediaServerClientTest.Fixture { request, _, _ ->
            val uri = URI(request.split(' ')[1])
            calls.add(uri)
            val args = uri.query.split('&').associate { it.substringBefore('=') to it.substringAfter('=') }
            val filtered = numbers.filter { it >= (args["MinIndexNumber"]?.toInt() ?: 1) }
            val items = filtered.drop(args.getValue("StartIndex").toInt()).take(args.getValue("Limit").toInt()).map { n ->
                JSONObject().put("Type", "Episode").put("IndexNumber", n).put("Id", "ep$n").put("Name", "Film $n")
                    .put("SeasonId", if (n == 52) "foreign" else "season").put("IsVirtualItem", n == 53)
                    .put("SeriesName", "Show").put("ParentIndexNumber", 3)
                    .put("UserData", JSONObject().put("Played", n == 836).put("PlaybackPositionTicks", 12340000L))
            }
            MediaServerClientTest.Reply(body = JSONObject().put("TotalRecordCount", filtered.size)
                .put("Items", JSONArray(items)).toString().toByteArray())
        }.use { fixture ->
            val account = MediaServerAccount("test", "Test", fixture.url + "/emby", "fake", provider, "user1")
            MediaServerHttp(account).use { run(EmbyClient(account, it), calls) }
        }
    }

    @Test fun directJumpAndLastPartialPage() {
        season((1..997).toList()) { client, calls ->
            val group = client.episodeGroup(request(34)).getJSONObject("episode_group")
            assertEquals(997, group.getInt("last"))
            val rows = group.getJSONArray("items").objects()
            assertEquals((826..850).toList(), rows.map { it.getInt("episode_number") })
            assertTrue(rows[10].getBoolean("watched"))
            assertEquals(1234L, rows[11].getLong("position_ms"))
            assertEquals("medialib://test/scene/ep837", rows[11].getString("uri"))
            assertEquals(2, calls.size)
            assertTrue(calls[0].query.contains("StartIndex=825&Limit=25"))
            val tail = client.episodeGroup(request(40).put("count", 997).put("last", 997))
            assertEquals(22, tail.getJSONObject("episode_group").getJSONArray("items").length())
            assertEquals(3, calls.size)
            assertTrue(calls.all { it.path == "/emby/Shows/series/Episodes" && it.query.contains("SeasonId=season") &&
                it.query.contains("UserId=user1") && it.query.contains("EnableImages=false") && !it.query.contains("Fields") })
        }
    }

    @Test fun gapsNeverShiftTargetsOrIncludeAnotherSeason() {
        season((1..100).filter { it != 7 && it != 55 }) { client, calls ->
            val group = client.episodeGroup(request(3)).getJSONObject("episode_group")
            assertEquals(100, group.getInt("last"))
            assertEquals(98, group.getInt("count"))
            assertEquals((51..75).filter { it !in listOf(52, 53, 55) },
                group.getJSONArray("items").objects().map { it.getInt("episode_number") })
            assertTrue(calls.last().query.contains("MinIndexNumber=51"))
        }
    }

    @Test fun shortSeasonAndBadPage() {
        season((1..50).toList()) { client, calls ->
            assertFalse(client.episodeGroup(request(2)).has("episode_group"))
            assertThrows(MediaServerFailure::class.java) { client.episodeGroup(request(0)) }
            assertThrows(MediaServerFailure::class.java) { client.episodeGroup(request(4001)) }
            assertEquals(1, calls.size)
        }
    }

    @Test fun playbackReadsShortSeasonsWithoutThePickerThresholdOrLibrarySort() {
        for (provider in listOf("emby", "jellyfin")) season(listOf(2, 1, 4), provider) { client, calls ->
            val data = client.browse(request(1).put("mode", "episode_queue").put("sort", "random").put("q", "old search"))
            assertEquals(setOf(1, 2, 4), data.getJSONArray("entries").objects().map { it.getInt("episode_number") }.toSet())
            assertTrue(data.getJSONArray("entries").objects().all { it.getString("series_title") == "Show" && it.getInt("season_number") == 3 })
            assertEquals(-1, data.getInt("next_offset"))
            assertEquals("/emby/Shows/series/Episodes", calls.single().path)
            assertTrue(calls.single().query.contains("SeasonId=season"))
            assertFalse(calls.single().query.contains("SortBy") || calls.single().query.contains("SearchTerm"))
        }
    }

    @Test fun playbackCursorCountsSkippedRowsAndReachesTheEndOfLongSeasons() {
        for (provider in listOf("emby", "jellyfin")) season((1..205).toList(), provider) { client, calls ->
            val page = client.browse(request(1).put("mode", "episode_queue"))
            val entries = page.getJSONArray("entries").objects()
            assertEquals(198, entries.size)
            assertFalse(entries.any { it.getInt("episode_number") in 52..53 })
            assertEquals(200, page.getInt("next_offset"))
            val tail = client.browse(request(2).put("mode", "episode_queue").put("start_index", page.getInt("next_offset")))
            assertEquals((201..205).toList(), tail.getJSONArray("entries").objects().map { it.getInt("episode_number") })
            assertEquals(-1, tail.getInt("next_offset"))
            assertTrue(calls.last().query.contains("StartIndex=200"))
        }
    }
}
