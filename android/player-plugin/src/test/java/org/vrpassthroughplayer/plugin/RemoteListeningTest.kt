package org.vrpassthroughplayer.plugin

import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import java.nio.ByteBuffer
import java.nio.ByteOrder

class RemoteListeningTest {
    private val service = RemoteListening.Service("http://192.168.1.5:8080/v1", "", "")
    private fun said(start: Double, end: Double, text: String = "x", noSpeech: Double = 0.0, confidence: Double = 0.0, repetition: Double = 0.0) =
        RemoteListening.Sentence(start, end, text, noSpeech, confidence, repetition)
    /** Levels of [length] seconds with a voice in each of [voiced]. */
    private fun levels(length: Double, vararg voiced: ClosedFloatingPointRange<Double>) =
        FloatArray((length * 16000 / 512).toInt()) { i -> val at = (i + .5) * 512 / 16000; if (voiced.any { at in it }) .9f else .01f }

    @Test fun theServiceIsAnAddressAndItsIdentityHidesIt() {
        assertEquals("http://192.168.1.5:8080/v1/audio/transcriptions", service.url)
        assertEquals(service, RemoteListening.Service.parse(service.json().toString()))
        assertEquals("http://a.lan:8200/v1", RemoteListening.Service.parse("""{"base":"http://a.lan:8200/v1/"}""")!!.base)
        for (bad in listOf("", "{}", """{"base":"ftp://a/v1"}""", """{"base":"http://u@a/v1"}""", """{"base":"http://a/v1?x=1"}""",
            """{"base":"http://a b/v1"}""", """{"base":"http://a/v1","key":"a b"}""", """{"base":"http://a/v1","key":"a\nX: 1"}"""))
            assertNull(bad, RemoteListening.Service.parse(bad))
        assertTrue(service.id.matches(Regex("[0-9a-f]{32}")))
        assertNotEquals(service.id, service.copy(model = "large").id); assertNotEquals(service.id, service.copy(base = "http://192.168.1.6:8080/v1").id)
        assertEquals("A new key is still the same computer", service.id, service.copy(key = "k").id)
    }

    @Test fun aRequestHoldsTheAudioAndTheLanguageOnly() {
        val wav = RemoteListening.wav(shortArrayOf(9, 1, 2, -3, 9), 1, 3)
        val head = ByteBuffer.wrap(wav).order(ByteOrder.LITTLE_ENDIAN)
        assertEquals(50, wav.size); assertEquals("RIFF", String(wav, 0, 4)); assertEquals(42, head.getInt(4)); assertEquals("WAVEfmt ", String(wav, 8, 8))
        assertEquals(1, head.getShort(22).toInt()); assertEquals(16000, head.getInt(24)); assertEquals(6, head.getInt(40))
        assertEquals(listOf(1, 2, -3), (0 until 3).map { head.getShort(44 + it * 2).toInt() })
        val body = String(RemoteListening.body("b", wav, RemoteListening.fields(service, "ja")), Charsets.ISO_8859_1)
        for (part in listOf("name=\"language\"\r\n\r\nja\r\n", "name=\"response_format\"\r\n\r\nverbose_json\r\n", "name=\"temperature\"\r\n\r\n0\r\n",
            "name=\"timestamp_granularities[]\"\r\n\r\nsegment\r\n", "name=\"file\"; filename=\"audio.wav\"\r\nContent-Type: audio/wav\r\n\r\nRIFF")) assertTrue(part, body.contains(part))
        assertTrue(body.startsWith("--b\r\n") && body.endsWith("\r\n--b--\r\n")); assertFalse(body.contains("name=\"model\""))
        assertEquals("model" to "large", RemoteListening.fields(service.copy(model = "large"), "ja").first())
    }

    @Test fun answersAreReadOrExplained() {
        fun answer(code: Int, text: String, wait: String? = null) = RemoteListening.answer(code, text, wait, 7)
        val heard = answer(200, """{"text":"a b","segments":[{"start":2,"end":3.5,"text":" b"},{"start":0.5,"end":1.0,"text":" a ","no_speech_prob":0.5,"avg_logprob":-0.2},{"start":4,"end":5,"text":"  "}]}""")
            as RemoteListening.Outcome.Heard
        assertEquals(listOf(said(.5, 1.0, "a", .5, -.2), said(2.0, 3.5, "b")), heard.sentences)
        assertEquals(emptyList<Any>(), (answer(200, """{"text":"","segments":[]}""") as RemoteListening.Outcome.Heard).sentences)
        assertEquals(emptyList<Any>(), (answer(200, """{"text":" "}""") as RemoteListening.Outcome.Heard).sentences)
        fun reason(code: Int, text: String = "{}", wait: String? = null) = answer(code, text, wait) as RemoteListening.Outcome.Failed
        assertEquals("untimed", reason(200, """{"text":"words without times"}""").reason)
        assertEquals("untimed", reason(200, """{"segments":[{"text":"no times"}]}""").reason)
        for (text in listOf("<html>", "{}", """{"error":"x"}""", """{"segments":[1]}""")) assertEquals(text, "wrong", reason(200, text).reason)
        assertEquals("refused", reason(401).reason); assertEquals("refused", reason(403).reason); assertEquals("wrong", reason(404).reason)
        assertEquals("wrong", reason(302).reason); assertEquals("server", reason(500).reason)
        assertEquals(RemoteListening.Outcome.Failed("busy", 5000), reason(503, wait = "5")); assertEquals(0L, reason(429, wait = "Wed, 21 Oct").wait)
        assertEquals("busy", reason(429).reason); assertEquals(600_000L, reason(429, wait = "99999").wait)
    }

    @Test fun inventedLinesAreDroppedAndUnfinishedOnesAskedAgain() {
        // Music: one line to the end of the thirty seconds Whisper always looks at, and nobody speaking.
        assertEquals(RemoteListening.Cut(emptyList(), 10.0, 1), RemoteListening.cut(listOf(said(0.0, 30.0, "© someone", .53, -.34)), levels(10.0), 10.0, false))
        // The same overrun with a voice at the end is a line cut short.
        val long = RemoteListening.cut(listOf(said(1.0, 2.0), said(8.0, 30.0)), levels(10.0, 1.0..2.0, 8.0..10.0), 10.0, false)
        assertEquals(listOf(said(1.0, 2.0)), long.sentences); assertEquals(7.7, long.next, .001)
        // A line in a silent place, an unsure one and a stuck one.
        val odd = RemoteListening.cut(listOf(said(1.0, 2.0), said(4.0, 5.0), said(6.0, 7.0, "x", .7, -1.2), said(7.0, 8.0, "x", 0.0, 0.0, 3.0)),
            levels(10.0, 1.0..2.0, 6.0..8.0), 10.0, false)
        assertEquals(listOf(said(1.0, 2.0)), odd.sentences); assertEquals(3, odd.dropped); assertEquals(10.0, odd.next, 0.0)
        // Reaching the end: asked again from just before it.
        val tail = RemoteListening.cut(listOf(said(1.0, 2.0), said(6.0, 9.8)), levels(10.0, 1.0..2.0, 6.0..10.0), 10.0, false)
        assertEquals(1, tail.sentences.size); assertEquals(5.7, tail.next, .001)
        // A word begun in the last moment that was not answered at all.
        val begun = RemoteListening.cut(listOf(said(1.0, 2.0)), levels(10.0, 1.0..2.0, 9.6..10.0), 10.0, false)
        assertEquals(1, begun.sentences.size); assertEquals(9.28, begun.next, .05)
        // Ten seconds without a pause are taken as they are, or it would never move on.
        val endless = RemoteListening.cut(listOf(said(.2, 9.9)), levels(10.0, 0.0..10.0), 10.0, false)
        assertEquals(1, endless.sentences.size); assertEquals(10.0, endless.next, 0.0)
        // The film ends: nothing follows that could complete the line.
        val end = RemoteListening.cut(listOf(said(5.0, 30.0)), levels(7.0, 5.0..7.0), 7.0, true)
        assertEquals(listOf(said(5.0, 7.0)), end.sentences); assertEquals(7.0, end.next, 0.0)
    }

    @Test fun linesStretchedOverMusicGetTheTimesOfTheVoice() {
        // What whisper.cpp b5907 answered for two sentences under louder music, with this detector's levels.
        val levels = levels(10.0, .26..2.43, 3.14..6.08, 7.26..7.33)
        val heard = RemoteListening.cut(listOf(said(0.0, 2.95, "We should leave before the storm arrives."), said(2.95, 10.0, "I told the captain to wait for us at the harbor.")), levels, 10.0, false)
        assertEquals(10.0, heard.next, 0.0); assertEquals(2, heard.sentences.size)
        assertEquals(0.0, heard.sentences[0].start, 0.0); assertEquals(2.95, heard.sentences[0].end, .01)
        assertEquals(2.95, heard.sentences[1].start, .01); assertEquals(6.5, heard.sentences[1].end, .05)
        // A pause before the line belongs to nobody.
        val late = RemoteListening.cut(listOf(said(1.0, 8.0, "Yes")), levels(10.0, 5.0..5.3), 10.0, false).sentences.single()
        assertEquals(4.8, late.start, .05); assertEquals(5.7, late.end, .05)
        // A voice under louder music is only heard now and then. Its sentence is cut off here and has to be asked for again.
        val faint = levels(10.0); for ((a, b) in listOf(7.92 to 8.14, 8.46 to 8.91, 9.49 to 9.87)) for (i in (a / .032).toInt()..(b / .032).toInt()) faint[i] = .4f
        val cutOff = RemoteListening.cut(listOf(said(0.0, 10.0, "我们得赶在暴风雨之前")), faint, 10.0, false)
        assertEquals(0, cutOff.sentences.size); assertEquals(7.4, cutOff.next, .05)
        // One window of music that looks like a voice does not make a line; faint speech throughout does.
        val music = FloatArray(312) { if (it == 25) .33f else if (it % 30 == 0) .12f else .02f }
        assertEquals(0, RemoteListening.cut(listOf(said(0.0, 10.0, "Thank you.")), music, 10.0, false).sentences.size)
        assertEquals(1, RemoteListening.cut(listOf(said(1.0, 3.0, "quietly")), FloatArray(312) { if (it in 30..95) .18f else .02f }, 10.0, false).sentences.size)
    }

    @Test fun shortLinesStayLongEnoughToBeRead() {
        fun line(a: Double, b: Double, text: String) = ListeningPolicy.Cue(a, b, text)
        val shown = RemoteListening.readable(listOf(line(1.0, 1.2, "はい"), line(1.7, 1.9, "Oh."), line(5.0, 6.0, "We should leave before the storm arrives."), line(20.0, 23.0, "Fine.")))
        assertEquals("Until the next one", 1.7, shown[0].end, .001); assertEquals("A second", 2.7, shown[1].end, .001)
        assertEquals("Long enough for its length", 5 + 41 / 17.0, shown[2].end, .001); assertEquals("Never shorter", 23.0, shown[3].end, 0.0)
        assertTrue(shown.zip(listOf(1.0, 1.7, 5.0, 20.0)).all { (cue, start) -> cue.start == start })
    }

    @Test fun quickJapaneseWithTightTimesIsKept() {
        // Ten characters in 0.7 s, as Thru3D Media Server times them; the same words as a runaway decoder's are not.
        for ((text, kept) in listOf("ありがとうございます" to 1, "それではあしたのあさはちじにえきのまえであいましょうねとかれはいった" to 0)) {
            var clock = 0L; var at = 0; var first = true
            val session = RemoteListeningSession(0.0, "ja", RemoteListening.Health { clock }, { _, done ->
                done(RemoteListening.Outcome.Heard(if (first) listOf(RemoteListening.Sentence(1.0, 1.7, text)) else emptyList(), 100)); first = false; AutoCloseable {}
            }, { _, speech -> speech.fill(.9f); at++; RemoteListeningSession.Read(16000, 31, at.toDouble(), at == 20, 20.0) }, null) { clock }
            val lines = ArrayList<ListeningPolicy.Cue>()
            repeat(60) { clock += 1_000_000_000; session.step(0.0, 1.0, 25); lines += session.take().first }
            assertEquals(text, kept, lines.size)
            if (kept > 0) assertEquals("Stored with its own time", 1.7, lines[0].end, .001)
        }
    }

    @Test fun wordsLeftOnTheLineBeforeGoBackToTheirSentence() {
        // whisper.cpp b5907, the first five seconds and then ten of the same two sentences.
        val first = RemoteListening.cut(listOf(said(0.0, 3.12, "We should leave before the storm arrives. I told the"), said(3.12, 5.0, "captain to wait for us at the")), levels(5.0, .26..2.43, 3.14..5.0), 5.0, false)
        assertEquals(listOf("We should leave before the storm arrives."), first.sentences.map { it.text })
        assertEquals(2.45, first.sentences[0].end, .05); assertEquals("The second is asked for again, whole", 2.84, first.next, .05)
        val both = RemoteListening.cut(listOf(said(0.0, 2.95, "We should leave before the storm arrives. I told the"), said(2.95, 10.0, "captain to wait for us at the harbor.")), levels(10.0, .26..2.43, 3.14..6.08), 10.0, false)
        assertEquals(listOf("We should leave before the storm arrives.", "I told the captain to wait for us at the harbor."), both.sentences.map { it.text })
        assertEquals(3.14, both.sentences[1].start, .05); assertEquals(10.0, both.next, 0.0)
        // No pause there, a title, or a whole sentence: the line stays as it came.
        for ((text, voices) in listOf("It rains. I told the" to arrayOf(.2..6.0), "Then I saw Mr. Smith at the" to arrayOf(.2..2.4, 3.1..6.0), "It rains. Come in." to arrayOf(.2..2.4, 3.1..6.0)))
            assertEquals(text, RemoteListening.cut(listOf(said(0.0, 3.0, text), said(3.0, 6.0, "station again.")), levels(10.0, *voices), 10.0, false).sentences[0].text)
        val chinese = RemoteListening.cut(listOf(said(0.0, 3.0, "我们得走了。我已经"), said(3.0, 6.0, "让船长等我们。")), levels(10.0, .2..2.4, 3.1..6.0), 10.0, false)
        assertEquals(listOf("我们得走了。", "我已经让船长等我们。"), chinese.sentences.map { it.text })
    }

    @Test fun aComputerThatIsOffIsAskedOnceAMinute() {
        var now = 0L; val health = RemoteListening.Health { now }
        assertTrue(health.allows()); health.failed(RemoteListening.Outcome.Failed("offline"))
        assertEquals("offline", health.problem); assertFalse(health.allows())
        now = 59_000_000_000; assertFalse(health.allows()); now = 60_000_000_000; assertTrue(health.allows())
        health.failed(RemoteListening.Outcome.Failed("timeout")); assertFalse("One more failure after a rest is enough", health.allows())
        now = 200_000_000_000; health.succeeded(); assertEquals("", health.problem)
        repeat(2) { health.failed(RemoteListening.Outcome.Failed("timeout")) }; assertTrue(health.allows()); assertEquals("", health.problem)
        health.failed(RemoteListening.Outcome.Failed("server")); assertFalse(health.allows())
        health.succeeded(); health.failed(RemoteListening.Outcome.Failed("busy", 5000)); now += 5_000_000_000; assertTrue(health.allows())
        health.succeeded(); health.failed(RemoteListening.Outcome.Failed("refused")); now += 10_000_000_000_000; assertFalse("Only saving again helps", health.allows())
    }

    /** A film whose sentences are known, a computer that hears them, and a headset model that hears them differently. */
    private class Film(private val sentences: List<Triple<Double, Double, String>>, val length: Double, start: Double = 0.0, own: Boolean = true,
                       stored: RemoteListeningSession.Stored = RemoteListeningSession.Stored.Nothing) {
        var clock = 0L; var respond = true; var failure: RemoteListening.Outcome? = null
        val asked = ArrayList<ClosedFloatingPointRange<Double>>(); var pending: (() -> Unit)? = null
        val lines = ArrayList<ListeningPolicy.Cue>(); val spans = ArrayList<DoubleArray>(); var fed = 0.0
        val health = RemoteListening.Health { clock }
        private var at = start; private var fedFrom = 0.0; private var heard = 0L; private var measured = 0L
        val session = RemoteListeningSession(start, "en", health, { wav, done ->
            // Every sample says which hundredth of a second of the film it is from.
            val samples = ByteBuffer.wrap(wav).order(ByteOrder.LITTLE_ENDIAN)
            val from = samples.getShort(44) / 100.0; val to = from + (wav.size - 44) / 32000.0
            asked.add(from..to)
            pending = {
                done(failure ?: RemoteListening.Outcome.Heard(sentences.filter { it.second > from + .05 && it.first < to - .05 }.map { (a, b, text) ->
                    RemoteListening.Sentence(maxOf(0.0, a - from), minOf(b, to) - from, if (a >= from - .05 && b <= to + .05) text else "part of $text") }, 900))
            }
            AutoCloseable { pending = null }
        }, { samples, speech ->
            val count = minOf(16000, ((length - at) * 16000).toInt())
            for (i in 0 until count) samples[i] = ((at + i / 16000.0) * 100).toInt().toShort()
            // A rest shorter than a window is measured with the next second, as the native meter does.
            heard += count; val windows = (heard / 512 - measured).toInt()
            for (i in 0 until windows) { val time = start + (measured + i + .5) * 512 / 16000; speech[i] = if (sentences.any { time >= it.first && time < it.second }) .9f else .01f }
            measured += windows; at += count / 16000.0
            RemoteListeningSession.Read(count, windows, at, at >= length - .001, length)
        }, if (!own) null else RemoteListeningSession.Local { samples, from, count, time, restart, _ ->
            if (count > 0) assertEquals("The headset gets the audio of the time it is told", time, samples[from] / 100.0, .02)
            if (restart) fedFrom = time
            fed += count / 16000.0
            sentences.filter { it.second > time && it.second <= time + count / 16000.0 && it.first >= fedFrom - .3 }.map { ListeningPolicy.Cue(it.first, it.second, "Own " + it.third) }
        }, stored) { clock }
        /** Plays from [from] to [to] in tenths of a second, working as the player's clock does. */
        fun play(from: Double, to: Double, seen: (Double, List<String>) -> Unit = { _, _ -> }) {
            var position = from
            while (position < to) {
                clock += 100_000_000
                if (respond) pending?.let { pending = null; it() }
                var steps = 0
                while (session.busy(position, 1.0, 25) && steps++ < 4) session.step(position, 1.0, 25)
                session.take().let { (new, covered) -> lines += new; spans += covered }
                seen(position, session.cues(position, emptyList()).filter { ListeningPolicy.visible(it, position) }.map { it.text })
                position += .1
            }
        }
    }
    private fun talk(length: Double): List<Triple<Double, Double, String>> {
        val rows = ArrayList<Triple<Double, Double, String>>(); var at = 1.3; var n = 0
        while (at + 4 < length) { val long = 1.1 + (n * 7 % 5) * .6; rows.add(Triple(at, at + long, "line ${n++}")); at += long + .5 + (n % 3) * .9 }
        return rows
    }

    @Test fun everyLineOfAFilmArrivesOnceAndWhole() {
        val truth = talk(120.0); val film = Film(truth, 120.0)
        film.play(0.0, 119.0)
        assertEquals(truth.map { it.third }, film.lines.map { it.text })
        for ((line, cue) in truth.zip(film.lines)) { assertEquals(line.first, cue.start, .05); assertEquals(line.second, cue.end, .05) }
        assertTrue(film.session.finished)
        // Stored time has no holes and no overlaps.
        var end = 0.0; for (span in film.spans) { assertEquals(end, span[0], .001); end = span[1] }; assertEquals(120.0, end, .001)
        assertTrue("Only what has to be asked twice is", film.asked.sumOf { it.endInclusive - it.start } < 160)
    }

    @Test fun theHeadsetSpeaksFirstAndHandsOver() {
        val truth = talk(90.0); val film = Film(truth, 90.0, 20.0); val seen = ArrayList<String>()
        film.respond = false
        film.play(20.0, 24.0) { _, now -> now.forEach { if (it !in seen) seen.add(it) } }
        assertTrue("Something shows before any answer", seen.isNotEmpty() && seen.all { it.startsWith("Own ") })
        film.respond = true
        var changes = 0; var last = emptyList<String>()
        film.play(24.0, 80.0) { _, now -> assertTrue(now.toString(), now.size <= 1)
            if (now.isNotEmpty() && last.isNotEmpty() && now != last && now[0].removePrefix("Own ") == last[0].removePrefix("Own ")) changes++; last = now }
        assertEquals("A line on screen is not replaced while it is read", 0, changes)
        assertTrue("The headset rests once the computer answers", film.fed < 30)
    }

    @Test fun withTheComputerOffTheHeadsetCoversEverything() {
        val truth = talk(200.0); val film = Film(truth, 200.0); film.failure = RemoteListening.Outcome.Failed("offline")
        val seen = LinkedHashSet<String>()
        film.play(0.0, 199.0) { _, now -> seen += now }
        assertEquals(truth.map { "Own " + it.third }, seen.toList()); assertTrue(film.lines.isEmpty() && film.spans.isEmpty())
        assertTrue("${film.asked.size} requests", film.asked.size in 3..5); assertEquals("offline", film.health.problem)
        assertTrue("Nothing is recognized over and over", film.fed < 260)
        // It comes back: the computer's lines take over and are stored from there on.
        val back = Film(talk(200.0), 200.0); back.failure = RemoteListening.Outcome.Failed("offline"); back.play(0.0, 50.0); back.failure = null; back.play(50.0, 199.0)
        assertTrue(back.lines.size > 20 && back.health.problem.isEmpty())
    }

    @Test fun oneLateAnswerIsBridged() {
        val truth = talk(100.0); val film = Film(truth, 100.0); val missing = ArrayList<Double>()
        film.play(0.0, 30.0); film.respond = false
        film.play(30.0, 60.0) { at, now -> truth.firstOrNull { at > it.first + .4 && at < it.second - .1 }?.let { if (now.isEmpty()) missing.add(at) } }
        assertTrue("No line is missing while the computer is stuck: $missing", missing.isEmpty())
    }

    @Test fun withoutAModelOnTheHeadsetTheComputerStillWorks() {
        val truth = talk(60.0); val film = Film(truth, 60.0, 0.0, false)
        film.play(0.0, 59.0)
        assertEquals(truth.map { it.third }, film.lines.map { it.text }); assertEquals(5.0, film.asked.first().endInclusive, .01)
        val off = Film(truth, 60.0, 0.0, false); off.failure = RemoteListening.Outcome.Failed("timeout"); off.play(0.0, 59.0)
        assertTrue(off.lines.isEmpty() && off.asked.size in 3..4)
    }

    @Test fun whatAnEarlierVisitStoredIsNotAskedAgain() {
        val truth = talk(120.0)
        val film = Film(truth, 120.0, 0.0, true, object : RemoteListeningSession.Stored {
            override fun end(at: Double) = if (at >= 33.0 && at < 71.0) 71.0 else null
            override fun next(at: Double) = if (at < 33.0) 33.0 else null
        })
        film.play(0.0, 119.0)
        assertTrue(film.asked.toString(), film.asked.none { it.start < 70.9 && it.endInclusive > 33.1 })
        assertTrue(film.asked.any { it.start in 70.9..71.1 }); assertTrue(film.session.finished)
    }

    @Test fun aSlowComputerSkipsWhatIsOver() {
        val film = Film(talk(200.0), 200.0); var answers = 0
        film.respond = false
        var at = 0.0
        while (at < 190) { film.play(at, at + 11.5); film.pending?.let { film.pending = null; it(); answers++ }; at += 11.5 }
        assertTrue(answers > 8); val report = film.session.report()
        assertTrue(report.toString(), report.getInt("answered") > 8)
        assertTrue("It keeps up with the film instead of falling behind", film.asked.last().endInclusive > 170)
    }

    @Test fun aSeekLeavesNothingRunning() {
        val film = Film(talk(60.0), 60.0); film.respond = false; film.play(0.0, 3.0)
        assertNotNull(film.pending); val late = film.pending!!
        film.session.cancel(); assertNull(film.pending); late()
        assertFalse(film.session.busy(3.0, 1.0, 25)); film.session.step(3.0, 1.0, 25); assertTrue(film.session.take().first.isEmpty())
    }

    @Test fun theSettingsNameTheComputerAndTheStandIn() {
        val config = ListeningPolicy.Config.parse("""{"enabled":true,"backend":"remote","language":"ja","lead":12,"service":"0a","stand":"tinyasr"}""")
        assertTrue(config.remote); assertEquals(25, config.ahead); assertEquals(32, config.copy(lead = 20).ahead)
        assertEquals("remote:ja:0a:tinyasr", config.engine)
        val own = ListeningPolicy.Config.parse("""{"enabled":true,"language":"ja","lead":12}""")
        assertFalse(own.remote); assertEquals(12, own.ahead); assertEquals("tinyasr:ja", own.engine)
        for (bad in listOf("remote", "other")) assertThrows(IllegalArgumentException::class.java) {
            ListeningPolicy.Config.parse("""{"enabled":true,"backend":"remote","language":"ja","lead":12,"stand":"$bad"}""") }
        // Whole films are done by the headset, whatever live captions use.
        fun task(backend: String) = ListeningTaskSpec.parse(JSONObject().put("media", "a".repeat(64)).put("uri", "file:///a.mp4").put("language", "ja")
            .put("duration", 60).put("track", 1).put("backend", backend))
        assertEquals("tinyasr", task("moonshine").backend)
        assertThrows(IllegalArgumentException::class.java) { task("remote") }
    }
}
