package org.vrpassthroughplayer.plugin

import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicLong

class MediaServerPlaybackTest {
    private val context = MediaServerPlaybackContext("film", "version-b", "play-session", setOf(1, 3), setOf(5))
    private fun account(provider: String = "emby") = MediaServerAccount("server", "NAS", "http://127.0.0.1:1", "secret", provider, "user")
    private data class Sent(val account: MediaServerAccount, val path: String, val body: JSONObject)
    private fun state(ms: Long = 0) = MediaServerPlaybackState(ms, false, true, audio = 3, subtitle = -1)

    @Test fun orderedLifecycleTicksCadenceAndEmbyEvents() {
        val now = AtomicLong(100); val sent = CopyOnWriteArrayList<Sent>()
        MediaServerPlaybackReporter({ true }, now::get, { a, p, b -> sent += Sent(a, p, b) }).use { reporter ->
            val a = account(); var s = state(60000)
            reporter.observe("1", a, context, s); reporter.awaitIdle()
            assertEquals(listOf("Sessions/Playing"), sent.map { it.path })
            assertEquals(600000000L, sent.single().body.getLong("PositionTicks"))
            assertEquals("version-b", sent.single().body.getString("MediaSourceId"))
            assertEquals("play-session", sent.single().body.getString("PlaySessionId"))
            assertEquals(3, sent.single().body.getInt("AudioStreamIndex"))
            repeat(40) { reporter.observe("1", a, context, s.copy(positionMs = 60001L + it)) }
            reporter.awaitIdle(); assertEquals(1, sent.size)
            now.addAndGet(10000); reporter.observe("1", a, context, s.copy(positionMs = 70000)); reporter.awaitIdle()
            assertEquals("TimeUpdate", sent.last().body.getString("EventName"))
            for ((change, event) in listOf(
                s.copy(paused = true) to "Pause", s.copy(paused = false) to "Unpause",
                s.copy(audio = 1) to "AudioTrackChange", s.copy(audio = 1, subtitle = 5) to "SubtitleTrackChange",
                s.copy(audio = 1, subtitle = 5, volume = 20) to "VolumeChange",
                s.copy(audio = 1, subtitle = 5, volume = 20, speed = 1.5) to "PlaybackRateChange",
                s.copy(audio = 1, subtitle = 5, volume = 20, speed = 1.5, seek = 1, positionMs = 120000) to "TimeUpdate")) {
                s = change; reporter.observe("1", a, context, s); reporter.awaitIdle()
                assertEquals(event, sent.last().body.getString("EventName"))
            }
            reporter.stop("1"); reporter.awaitIdle()
            assertEquals("Sessions/Playing/Stopped", sent.last().path)
            assertEquals(1200000000L, sent.last().body.getLong("PositionTicks"))
            val count = sent.size
            reporter.observe("1", a, context, state()); reporter.awaitIdle(); assertEquals(count, sent.size)
        }
    }

    @Test fun windowReportsConfirmedSeeksPauseAndStopForBothServers() {
        for (provider in listOf("emby", "jellyfin")) {
            val sent = CopyOnWriteArrayList<Sent>()
            val now = AtomicLong(100)
            MediaServerPlaybackReporter({ true }, now::get, { a, p, b -> sent += Sent(a, p, b) }).use { reporter ->
                reporter.setIntervalMs(500)
                val window = WindowProgress("medialib://s/scene/film", "1")
                fun sample(position: Double, state: String = "playing", pending: Boolean = false, buffering: Boolean = false) {
                    val status = JSONObject().put("position", position).put("state", state).put("buffering", buffering)
                    val row = window.sample(status, pending) ?: return
                    reporter.observe(row.getString("token"), account(provider), context, MediaServerPlaybackState(
                        row.getLong("position_ms"), row.getBoolean("paused"), row.getBoolean("can_seek"), seek = row.getLong("seek")))
                    reporter.awaitIdle()
                }
                window.seeking()
                sample(0.0, "loading")
                sample(0.0, pending = true)
                sample(120.0, buffering = true)
                assertTrue(sent.isEmpty())
                sample(120.0)
                now.addAndGet(250)
                sample(120.25)
                assertEquals(1, sent.size)
                now.addAndGet(250)
                sample(120.5)
                sample(120.5, "paused")
                window.seeking()
                sample(120.5, "paused", pending = true)
                sample(40.0, "paused")
                sample(40.0)
                window.seeking()
                sample(300.0, pending = true)
                assertEquals(40000L, window.confirmedMs)
                reporter.stop(window.stop().getString("token"))
                reporter.awaitIdle()
                assertEquals(listOf(120000L, 120500L, 120500L, 40000L, 40000L, 40000L),
                    sent.map { it.body.getLong("PositionTicks") / 10000 })
                assertEquals("Sessions/Playing/Stopped", sent.last().path)
                assertTrue(sent[2].body.getBoolean("IsPaused"))
                assertFalse(sent[4].body.getBoolean("IsPaused"))
            }
        }
    }

    @Test fun aViewingInTheSystemWindowNeverSilencesTheImmersivePlayer() {
        val sent = CopyOnWriteArrayList<Sent>()
        MediaServerPlaybackReporter({ true }, send = { a, p, b -> sent += Sent(a, p, b) }).use { reporter ->
            val a = account()
            reporter.observe("5000", a, context, state(1000)); reporter.awaitIdle(); reporter.stop("5000"); reporter.awaitIdle()
            val window = reporter.nextToken()
            reporter.observe(window, a, context, state(2000)); reporter.awaitIdle()
            reporter.observe(window, a, context, state(4300)); reporter.stop(window); reporter.awaitIdle()
            assertEquals(43000000L, sent.last().body.getLong("PositionTicks"))
            reporter.observe("6000", a, context, state(4400)); reporter.awaitIdle()
            assertEquals(listOf("Sessions/Playing", "Sessions/Playing/Stopped", "Sessions/Playing", "Sessions/Playing/Stopped", "Sessions/Playing"), sent.map { it.path })
        }
    }

    @Test fun jellyfinUsesItsOwnBodiesAndUnknownTracksAreNeverGuessed() {
        val sent = CopyOnWriteArrayList<Sent>()
        MediaServerPlaybackReporter({ true }, send = { a, p, b -> sent += Sent(a, p, b) }).use { reporter ->
            reporter.observe("1", account("jellyfin"), context, state().copy(audio = 77, subtitle = 88)); reporter.awaitIdle()
            assertFalse(sent.last().body.has("AudioStreamIndex")); assertFalse(sent.last().body.has("SubtitleStreamIndex"))
            reporter.observe("1", account("jellyfin"), context, state(2147483648L).copy(paused = true)); reporter.awaitIdle()
            assertFalse(sent.last().body.has("EventName")); assertFalse(sent.last().body.has("PlaybackRate"))
            assertEquals(21474836480000L, sent.last().body.getLong("PositionTicks"))
            reporter.stop("1"); reporter.awaitIdle()
            assertEquals(setOf("ItemId", "MediaSourceId", "PlaySessionId", "PositionTicks"), sent.last().body.keys().asSequence().toSet())
        }
    }

    @Test fun configurableCadenceIsGlobalAndChangesWithoutRestartingPlayback() {
        val now = AtomicLong(100); val sent = CopyOnWriteArrayList<Sent>()
        MediaServerPlaybackReporter({ true }, now::get, { a, p, b -> sent += Sent(a, p, b) }).use { reporter ->
            reporter.observe("1", account(), context, state()); reporter.awaitIdle()
            // Shortening the interval uses the previous attempt's time, not a fresh ten-second delay.
            now.addAndGet(500); reporter.setIntervalMs(500); reporter.awaitIdle()
            assertEquals(listOf("Sessions/Playing", "Sessions/Playing/Progress"), sent.map { it.path })
            now.addAndGet(499); reporter.observe("1", account(), context, state(999)); reporter.awaitIdle()
            assertEquals(2, sent.size)
            now.incrementAndGet(); reporter.observe("1", account(), context, state(1000)); reporter.awaitIdle()
            assertEquals(3, sent.size)
            reporter.setIntervalMs(20000); reporter.awaitIdle()
            now.addAndGet(19999); reporter.observe("1", account(), context, state(20999)); reporter.awaitIdle()
            assertEquals(3, sent.size)
            now.incrementAndGet(); reporter.observe("1", account(), context, state(21000)); reporter.awaitIdle()
            assertEquals(4, sent.size)
            // User events still report immediately even at the longest interval.
            reporter.observe("1", account(), context, state(21000).copy(paused = true)); reporter.awaitIdle()
            assertEquals("Pause", sent.last().body.getString("EventName"))
            reporter.stop("1"); reporter.awaitIdle()
            reporter.observe("2", account("jellyfin"), context, state()); reporter.awaitIdle()
            val count = sent.size
            now.addAndGet(19999); reporter.observe("2", account("jellyfin"), context, state(19999)); reporter.awaitIdle()
            assertEquals(count, sent.size)
            now.incrementAndGet(); reporter.observe("2", account("jellyfin"), context, state(20000)); reporter.awaitIdle()
            assertEquals(count + 1, sent.size)
            assertEquals(1, sent.count { it.path == "Sessions/Playing" && it.account.provider == "jellyfin" })
        }
    }

    @Test fun intervalInputsStayOnHalfSecondStepsWithinBounds() {
        for ((input, expected) in listOf(-1 to 500L, 0 to 500L, 749 to 500L, 750 to 1000L,
            1500 to 1500L, 20000 to 20000L, Int.MAX_VALUE to 20000L)) {
            val now = AtomicLong(100); val sent = CopyOnWriteArrayList<Sent>()
            MediaServerPlaybackReporter({ true }, now::get, { a, p, b -> sent += Sent(a, p, b) }).use { reporter ->
                reporter.setIntervalMs(input)
                reporter.observe("1", account(), context, state()); reporter.awaitIdle()
                now.addAndGet(expected - 1); reporter.observe("1", account(), context, state(1)); reporter.awaitIdle()
                assertEquals("Before interval for $input", 1, sent.size)
                now.incrementAndGet(); reporter.observe("1", account(), context, state(2)); reporter.awaitIdle()
                assertEquals("At interval for $input", 2, sent.size)
            }
        }
    }
    @Test fun localExternalTrackChangesReportWithoutInventingServerIndexes() {
        val sent = CopyOnWriteArrayList<Sent>()
        MediaServerPlaybackReporter({ true }, send = { a, p, b -> sent += Sent(a, p, b) }).use { reporter ->
            val external = state().copy(audio = null, subtitle = null, audioChoice = "6", subtitleChoice = "7")
            reporter.observe("1", account(), context, external); reporter.awaitIdle()
            reporter.observe("1", account(), context, external.copy(audioChoice = "8")); reporter.awaitIdle()
            assertEquals("AudioTrackChange", sent.last().body.getString("EventName"))
            assertFalse(sent.last().body.has("AudioStreamIndex"))
            reporter.observe("1", account(), context, external.copy(audioChoice = "8", subtitleChoice = "9")); reporter.awaitIdle()
            assertEquals("SubtitleTrackChange", sent.last().body.getString("EventName"))
            assertFalse(sent.last().body.has("SubtitleStreamIndex"))
        }
    }

    @Test fun privatePlaybackNeverBackfillsAndDisablingClosesAtLastAllowedPosition() {
        var allowed = false; val sent = CopyOnWriteArrayList<Sent>()
        MediaServerPlaybackReporter({ allowed }, send = { a, p, b -> sent += Sent(a, p, b) }).use { reporter ->
            reporter.observe("1", account(), context, state(60000)); reporter.awaitIdle()
            allowed = true; reporter.observe("1", account(), context, state(70000)); reporter.awaitIdle()
            assertTrue(sent.isEmpty())
            reporter.observe("2", account(), context, state(80000)); reporter.awaitIdle()
            allowed = false; reporter.privacyChanged(); reporter.observe("2", account(), context, state(90000)); reporter.awaitIdle()
            assertEquals(listOf("Sessions/Playing", "Sessions/Playing/Stopped"), sent.map { it.path })
            assertEquals(800000000L, sent.last().body.getLong("PositionTicks"))
            allowed = true; reporter.observe("2", account(), context, state(100000)); reporter.awaitIdle()
            assertEquals(2, sent.size)
        }
    }

    @Test fun slowNetworkConflatesProgressAndStopsOldSessionBeforeNextStart() {
        val entered = CountDownLatch(1); val release = CountDownLatch(1); val sent = CopyOnWriteArrayList<Sent>()
        MediaServerPlaybackReporter({ true }, send = { a, p, b ->
            sent += Sent(a, p, b)
            if (sent.size == 1) { entered.countDown(); assertTrue(release.await(10, TimeUnit.SECONDS)) }
        }).use { reporter ->
            reporter.observe("1", account(), context, state()); assertTrue(entered.await(10, TimeUnit.SECONDS))
            repeat(1000) { reporter.observe("1", account(), context, state(it.toLong()).copy(seek = it.toLong())) }
            reporter.stop("1")
            reporter.observe("2", account(), context.copy(itemId = "next"), state(50000))
            reporter.observe("1", account(), context, state(90000)) // A late old token cannot replace the new item.
            release.countDown(); reporter.awaitIdle()
            assertEquals(listOf("Sessions/Playing", "Sessions/Playing/Stopped", "Sessions/Playing"), sent.map { it.path })
            assertEquals(9990000L, sent[1].body.getLong("PositionTicks"))
            assertEquals("next", sent.last().body.getString("ItemId"))
            reporter.invalidate("server"); reporter.awaitIdle()
            assertEquals("Sessions/Playing/Stopped", sent.last().path)
        }
    }

    @Test fun aReopenWaitsUntilTheServerHasHeardOfTheStop() {
        val stopReached = CountDownLatch(1); val answer = CountDownLatch(1)
        val sent = CopyOnWriteArrayList<String>()
        MediaServerPlaybackReporter({ true }, send = { _, p, _ ->
            if (p.endsWith("Stopped")) { stopReached.countDown(); answer.await(5, TimeUnit.SECONDS) }
            sent += p
        }).use { reporter ->
            assertTrue("Nothing to wait for before the first film", reporter.awaitStopped("server", 0))
            reporter.observe("1", account(), context, state()); reporter.awaitIdle()
            assertTrue("A film still playing is not waited for", reporter.awaitStopped("server", 0))
            reporter.stop("1")
            assertTrue(stopReached.await(5, TimeUnit.SECONDS))
            assertTrue("Another server has nothing to say about it", reporter.awaitStopped("elsewhere", 0))
            assertFalse("A slow server is waited for only so long", reporter.awaitStopped("server", 30))
            val waited = java.util.concurrent.FutureTask { reporter.awaitStopped("server", 5000) }
            Thread(waited).apply { isDaemon = true }.start()
            answer.countDown()
            assertTrue(waited.get(5, TimeUnit.SECONDS))
            assertEquals("Sessions/Playing/Stopped", sent.last())
        }
    }

    @Test fun aStopTheServerDidNotTakeStillEndsTheWait() {
        MediaServerPlaybackReporter({ true }, send = { _, p, _ ->
            if (p.endsWith("Stopped")) throw MediaServerFailure("Server unavailable")
        }).use { reporter ->
            reporter.observe("1", account(), context, state()); reporter.awaitIdle()
            reporter.stop("1")
            assertTrue(reporter.awaitStopped("server", 5000))
        }
    }

    @Test fun transportFailuresDoNotRetryStartsOrBlockStateAndPauseUsesLastClock() {
        val sent = CopyOnWriteArrayList<Sent>()
        MediaServerPlaybackReporter({ true }, send = { a, p, b ->
            sent += Sent(a, p, b); throw MediaServerFailure("Server unavailable")
        }).use { reporter ->
            reporter.observe("1", account(), context, state(120000)); reporter.awaitIdle()
            reporter.observe("1", account(), context, state(120100)); reporter.awaitIdle()
            assertEquals(1, sent.size)
            reporter.pause(); reporter.awaitIdle()
            assertEquals("Pause", sent.last().body.getString("EventName"))
            reporter.stop("1"); reporter.awaitIdle()
            assertEquals(1, sent.count { it.path == "Sessions/Playing" })
            assertEquals(1201000000L, sent.last().body.getLong("PositionTicks"))
        }
    }

    @Test fun failedReportsAreLoggedOnceUntilTheyChangeAndSayNothingPrivate() {
        val lines = CopyOnWriteArrayList<String>(); val now = AtomicLong(0); var allowed = true
        var answer: () -> Unit = {}
        MediaServerPlaybackReporter({ allowed }, now::get, { _, _, _ -> answer() }, { lines += it }).use { reporter ->
            fun play(token: String, count: Int) { for (i in 0 until count) {
                now.addAndGet(10000); reporter.observe(token, account("jellyfin"), context, state(now.get())); reporter.awaitIdle()
            } }
            play("1", 3)
            assertEquals(listOf("media_server_report provider=jellyfin action=Playing result=ok failed=0"), lines.toList())
            lines.clear(); answer = { throw MediaServerFailure("Server authentication required", 401) }
            play("1", 12)
            assertEquals(listOf(1, 10), lines.map { it.substringAfter("failed=").toInt() })
            assertTrue(lines.all { it.startsWith("media_server_report provider=jellyfin action=Progress result=http_401 failed=") })
            lines.clear(); answer = { throw MediaServerFailure("Server unavailable", transportError = "SocketTimeoutException") }
            play("1", 1)
            answer = { throw java.io.IOException("http://192.168.1.5:8096/Sessions?api_key=secret") }
            play("1", 1)
            answer = {}
            play("1", 2)
            assertEquals(listOf("timeout failed=13", "failed failed=14", "ok failed=14"), lines.map { it.substringAfter("result=") })
            lines.clear(); allowed = false; reporter.privacyChanged(); reporter.awaitIdle()
            play("2", 3)
            assertEquals(listOf("media_server_report provider=jellyfin action=Playing result=history_off failed=0"), lines.toList())
            allowed = true; lines.clear()
            for (i in 0 until 200) { answer = if (i % 2 == 0) ({}) else ({ throw MediaServerFailure("Server unavailable", 502) }); play("3", 1) }
            assertTrue("a server that comes and goes must not fill the log: ${lines.size}", lines.size in 10..40)
        }
    }
}
