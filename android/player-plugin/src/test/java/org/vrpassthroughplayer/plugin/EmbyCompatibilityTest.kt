package org.vrpassthroughplayer.plugin

import java.net.URI
import java.time.Instant
import java.util.concurrent.CopyOnWriteArrayList
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class EmbyCompatibilityTest {
    private fun row(id: String, type: String, name: String = id) = JSONObject()
        .put("Id", id).put("Type", type).put("Name", name)

    private fun reply(items: List<JSONObject>, total: Int = items.size) = MediaServerClientTest.Reply(
        body = JSONObject().put("Items", JSONArray(items)).put("TotalRecordCount", total).toString().toByteArray())

    private fun runClient(provider: String = "emby", answer: (URI) -> MediaServerClientTest.Reply,
                          run: (EmbyClient, List<URI>) -> Unit) {
        val requests = CopyOnWriteArrayList<URI>()
        MediaServerClientTest.Fixture { request, _, _ ->
            val uri = URI(request.split(' ')[1])
            requests.add(uri)
            answer(uri)
        }.use { fixture ->
            val account = MediaServerAccount("test", "Test", fixture.url + "/emby", "fake", provider, "user")
            MediaServerHttp(account).use { run(EmbyClient(account, it), requests) }
        }
    }
    private fun season() = JSONObject().put("mode", "folders").put("parent_type", "Season")
        .put("parent_id", "s1").put("series_id", "show").put("season_number", 1)

    @Test fun historyAndResumeAreIndependentAndDatesRemainComparable() {
        val date = "2025-02-01T10:00:20.3456789Z"
        fun item(id: String, data: JSONObject) = row(id, "Episode").put("UserData", data).put("RunTimeTicks", 10000000000L)
        val current = item("current", JSONObject().put("PlaybackPositionTicks", 4200000000L).put("LastPlayedDate", date))
        val finished = item("done", JSONObject().put("Played", true).put("LastPlayedDate", date))
        val percent = item("fraction", JSONObject().put("PlayedPercentage", 25).put("LastPlayedDate", "invalid"))
        val sparse = item("sparse", JSONObject().put("LastPlayedDate", date))
        val zero = item("zero", JSONObject().put("PlaybackPositionTicks", 0).put("PlayedPercentage", 22))
        runClient(answer = { uri -> when {
            uri.path.endsWith("/Views") -> reply(listOf(row("tv", "CollectionFolder")))
            uri.path.endsWith("/Resume") -> reply(listOf(current, current, finished, percent, sparse, zero, row("s", "Series"), row("f", "Photo")))
            else -> reply(listOf(finished, row("new", "Movie")))
        } }) { client, req ->
            val home = client.home(JSONObject())
            assertEquals(2, req.size)
            assertTrue(home.getJSONObject("capabilities").getBoolean("home_resume"))
            assertEquals(listOf("done"), home.getJSONArray("recent_opened").objects().map { it.getString("id") })
            val rows = client.homeResume().getJSONArray("resume").objects()
            assertEquals("/emby/Users/user/Items/Resume", req.last().path)
            assertTrue(req.last().query.split('&').containsAll(listOf("MediaTypes=Video", "Recursive=true", "SortBy=DatePlayed")))
            assertEquals(listOf("current","fraction","sparse"), rows.map { it.getString("id") })
            assertEquals(420000L, rows[0].getLong("position_ms"))
            assertEquals(Instant.parse(date).toEpochMilli(), rows[0].getLong("server_played_ms"))
            assertEquals(250000L, rows[1].getLong("position_ms"))
            assertFalse(rows[1].has("server_played_ms"))
            assertTrue(rows[2].getBoolean("position_unknown"))
        }
    }

    @Test fun followsTheSeriesAndSeasonEvenWhenChildIdsAreSparse() {
        runClient(answer = { uri ->
            if (uri.path.endsWith("/Seasons")) reply(listOf(3, 1, 0).map { row("s$it", "Season").put("IndexNumber", it) })
            else reply(listOf(10, 2, 1, 2).mapIndexed { i, n -> row("file$i", "Episode").put("IndexNumber", n) })
        }) { client, req ->
            val seasons = client.browse(season().put("parent_type", "Series").put("parent_id", "show")).getJSONArray("entries").objects()
            assertEquals("/emby/Shows/show/Seasons", req.last().path)
            assertEquals(listOf(0, 1, 3), seasons.map { it.getInt("season_number") })
            assertTrue(seasons.all { it.getString("series_id") == "show" })
            val episodes = client.browse(season()).getJSONArray("entries").objects()
            assertEquals("/emby/Shows/show/Episodes", req.last().path)
            assertTrue(req.last().query.contains("SeasonId=s1") && req.last().query.contains("UserId=user"))
            assertEquals(listOf(1, 2, 2, 10), episodes.map { it.getInt("episode_number") })
            assertTrue(episodes.all { it.getString("series_id") == "show" && it.getString("season_id") == "s1" && it.getInt("season_number") == 1 })
        }
    }

    @Test fun reversedCappedPagesAreSortedTogether() {
        val entries = (1..108).reversed().map { row("ep$it", "Episode").put("IndexNumber", it) }
        runClient(answer = { uri ->
            val offset = uri.query.substringAfter("StartIndex=").substringBefore('&').toInt()
            reply(entries.drop(offset).take(46), 108)
        }) { client, req ->
            val page = client.browse(season())
            assertEquals(3, req.size)
            assertEquals(108, page.getInt("total"))
            assertEquals((1..108).toList(), page.getJSONArray("entries").objects().map { it.getInt("episode_number") })
        }
    }

    @Test fun emptyWrongRepeatedOrUnsupportedShowsDoNotHideExistingFiles() {
        for (reason in listOf("empty", "wrong", "repeated", "unsupported", "invalid")) {
            runClient(answer = { uri ->
                if (uri.path.endsWith("/Items")) reply(listOf("10","2","1").map { row("f$it", "Video", "file$it.mp4") })
                else when (reason) {
                    "empty" -> reply(emptyList())
                    "wrong" -> reply(listOf(row("ep", "Episode").put("SeasonId", "other")))
                    "repeated" -> reply(listOf(row("ep", "Episode")), 50)
                    "invalid" -> MediaServerClientTest.Reply(body = "not JSON".toByteArray())
                    else -> MediaServerClientTest.Reply(code = 404, body = byteArrayOf())
                }
            }) { client, req ->
                val result = client.browse(season())
                assertEquals("folder", result.getString("show_order"))
                assertEquals(listOf("f1", "f2", "f10"), result.getJSONArray("entries").objects().map { it.getString("id") })
                assertEquals("/emby/Users/user/Items", req.last().path)
                assertTrue(req.size in 2..3)
            }
        }
    }

    @Test fun seasonCountCanRevealCappedPagesAndVirtualEpisodesAreNotFiles() {
        val entries = (1..8).reversed().map { row("ep$it", "Episode").put("IndexNumber", it).put("IsMissing", it == 6) }
        runClient(answer = { uri ->
            val offset = uri.query.substringAfter("StartIndex=").substringBefore('&').toInt()
            reply(entries.drop(offset).take(3))
        }) { client, req ->
            val result = client.browse(season().put("parent_count", 8))
            assertEquals(3, req.size)
            assertEquals(listOf(1, 2, 3, 4, 5, 7, 8), result.getJSONArray("entries").objects().map { it.getInt("episode_number") })
        }
    }

    @Test fun manualAndFilteredViewsKeepTheirQueryAndOtherProvidersOptOut() {
        runClient(answer = { reply(emptyList()) }) { client, req ->
            client.browse(season().put("sort", "date"))
            client.browse(season().put("watched", false))
            client.browse(season().put("parent_type", "Folder"))
            client.browse(season().put("q", "show"))
            client.browse(season().put("manual_sort", true))
            assertEquals(5, req.size)
            assertTrue(req.all { it.path.endsWith("/Items") })
            assertTrue(req.first().query.contains("SortBy=PremiereDate"))
            assertTrue(req.last().query.contains("SortBy=DateCreated"))
        }
        for (provider in listOf("jellyfin", "fnos")) runClient(provider, { reply(emptyList()) }) { client, req ->
            assertFalse(client.capabilities().getBoolean("home_resume"))
            assertThrows(MediaServerFailure::class.java) { client.homeResume() }
            assertTrue(req.isEmpty())
        }
    }

    private fun manual(sort: String = "title", direction: String = "ASC") = JSONObject()
        .put("mode", "library").put("collection_type", "movies").put("library_id", "lib")
        .put("sort", sort).put("direction", direction).put("random_seed", 567)
        .put("previous_order", JSONArray(listOf("a", "b", "c")))
    private fun JSONObject.ids() = getJSONArray("entries").objects().map { it.getString("id") }
    private val movies = listOf("a" to 10, "b" to 2, "c" to 1).map { (id, n) ->
        row(id, "Movie", "movie$n").put("RunTimeTicks", n * 10000000).put("CommunityRating", n)
            .put("DateCreated", "2025-01-${n.toString().padStart(2, '0')}T11:00:00Z").put("PremiereDate", "${2000+n}-12-31")
    }

    @Test fun workingOrderNeedsNoScanAndManualProbeCannotOverrideAServerSort() {
        runClient(answer = { u ->
            reply(if (u.query.contains("SortOrder=Ascending")) movies else movies.reversed())
        }) { client, req ->
            val initial = manual().apply { remove("previous_order") }
            assertEquals(listOf("a","b","c"), client.browse(initial).ids())
            assertEquals(1, req.size)
            assertEquals(listOf("c","b","a"), client.browse(manual("title","DESC")).ids())
            assertEquals(2, req.size)
            // A custom or locale-specific order isn't the order of the display titles.
            val samePrefix = client.browse(manual())
            assertEquals("server", samePrefix.getString("sort_check"))
            assertEquals(listOf("a","b","c"), samePrefix.ids())
            assertEquals(4, req.size)
            assertTrue(req.none { it.query.contains("previous_order") || it.query.contains("verify_sort") })
            val recovered = client.browse(manual("title","DESC").put("verify_sort", true))
            assertEquals("server", recovered.getString("sort_check"))
            assertEquals(listOf("c","b","a"), recovered.ids())
            client.browse(manual().put("page",2).put("verify_sort",true))
            assertEquals(7, req.size)
        }
    }

    @Test fun ignoredDirectionsNeedDistinctKeysAndLocallyOrderAllFields() {
        runClient(answer = { reply(movies) }) { client, req ->
            for (key in listOf("title","date","duration","rating100","created_at")) {
                for (dir in listOf("ASC","DESC")) {
                    val result = client.browse(manual(key,dir))
                    assertEquals("local",result.getString("sort_check"))
                    assertEquals(if (dir == "ASC") listOf("c","b","a") else listOf("a","b","c"), result.ids())
                    assertTrue(req.last().query.contains("SortOrder=" + if (dir == "ASC") "Descending" else "Ascending"))
                }
            }
        }
        val tied = listOf(row("a","Movie","one"),row("b","Movie","two"),row("c","Folder","dir"))
            .mapIndexed { index, r -> r.put("SortName","tied").put("CommunityRating",if (index == 2) 9 else 5) }
        runClient(answer = { reply(tied, 500) }) { client, req ->
            for (key in listOf("title","duration","rating100","created_at","date")) {
                val result = client.browse(manual(key))
                assertEquals("no_values", result.getString("sort_check"))
                assertEquals(listOf("a","b","c"), result.ids())
            }
            assertEquals(10,req.size)
        }
    }

    @Test fun localOrderSpansCappedPagesAndPreservesFiltersAndSeed() {
        val rows = (1..109).reversed().map { row("m$it","Movie","film$it") }
        runClient(answer = { uri ->
            val start = uri.query.substringAfter("StartIndex=").substringBefore('&').toInt()
            reply(rows.drop(start).take(48),rows.size)
        }) { client, req ->
            val q = manual().put("verify_sort",true).put("watched",false)
            val all = client.browse(q)
            assertEquals("local",all.getString("sort_check"))
            assertEquals((1..109).map { "m$it" },all.ids())
            assertEquals(109,all.getInt("total"))
            assertTrue(req.all { it.query.contains("ParentId=lib") && it.query.contains("IsPlayed=false") })
            assertEquals(listOf(0,0,48,96),req.map { it.query.substringAfter("StartIndex=").substringBefore('&').toInt() })
            q.put("sort","random")
            val shuffled = client.browse(q).ids()
            assertEquals(109,shuffled.size)
            assertEquals(all.ids().toSet(),shuffled.toSet())
            assertEquals(shuffled,client.browse(q).ids())
            assertNotEquals(shuffled,client.browse(q.put("random_seed",70)).ids())
            assertTrue(req.drop(4).all { it.query.contains("RandomSeed=") && !it.query.contains("SortOrder=") })
        }
    }

    @Test fun cannotPublishPartialSortAndNeverRetriesAuthorization() {
        for (mode in listOf("repeated","partial","changed","huge","error","auth","invalid")) {
            runClient(answer = { uri ->
                if (mode == "huge") reply(movies, 20000)
                else if (uri.query.contains("StartIndex=0")) reply(movies, 6)
                else when(mode) {
                    "partial" -> reply(emptyList(),6)
                    "changed" -> reply(listOf(row("d","Movie")),7)
                    "invalid" -> reply(listOf(JSONObject()),6)
                    "error","auth" -> MediaServerClientTest.Reply(code=if (mode=="auth") 401 else 500,body=byteArrayOf())
                    else -> reply(movies,6)
                }
            }) { client, req ->
                if (mode == "auth") assertEquals(401,assertThrows(MediaServerFailure::class.java) { client.browse(manual()) }.httpStatus)
                else {
                    val result = client.browse(manual())
                    assertNotEquals("local",result.getString("sort_check"))
                    assertEquals(listOf("a","b","c"),result.ids())
                    assertEquals(if(mode=="huge") 20000 else 6,result.getInt("total"))
                }
                assertEquals(if(mode=="huge") 1 else 3,req.size)
            }
        }
    }

    @Test fun probesAreEmbyOnly() {
        for(provider in listOf("jellyfin","fnos")) runClient(provider,{ reply(movies) }) { client, req ->
            val original = client.browse(manual().put("verify_sort",true))
            assertFalse(original.has("sort_check"))
            assertEquals(listOf("a","b","c"), original.ids())
            assertEquals(1,req.size)
        }
    }

    @Test fun authorizationFailureIsNotRetriedAsAnOrdinaryDirectory() {
        runClient(answer = { MediaServerClientTest.Reply(code = 401, body = byteArrayOf()) }) { client, req ->
            assertEquals(401, assertThrows(MediaServerFailure::class.java) { client.browse(season()) }.httpStatus)
            assertEquals(1, req.size)
        }
    }
}
