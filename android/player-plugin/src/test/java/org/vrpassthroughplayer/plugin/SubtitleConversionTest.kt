package org.vrpassthroughplayer.plugin

import org.junit.Assert.*
import org.junit.Test
import java.io.File
import java.net.URI

class SubtitleConversionTest {
    /** Each cue as "begin-end text", in seconds, with / for a line break. */
    private fun cues(name: String, text: String): List<String> {
        val blocks = SubtitleConversion.webVtt(name, text)!!.trimEnd('\n').split("\n\n")
        assertEquals("WEBVTT", blocks.first())
        return blocks.drop(1).map { block ->
            val lines = block.lines()
            val (from, to) = lines[0].split(" --> ").map { time -> time.split(':').fold(0.0) { sum, part -> sum * 60 + part.toDouble() } }
            "$from-$to " + lines.drop(1).joinToString("/")
        }
    }
    private fun ttml(body: String, root: String = "", head: String = "") = cues("film.ttml",
        """<?xml version="1.0" encoding="UTF-16"?>
           <tt xmlns="http://www.w3.org/ns/ttml" xmlns:ttp="http://www.w3.org/ns/ttml#parameter" xmlns:tts="http://www.w3.org/ns/ttml#styling" $root>
           <head>$head</head><body>$body</body></tt>""")

    @Test fun otherFilesAreLeftToTheLibrary() {
        for (name in listOf("film.srt", "film.vtt", "film.ass", "ttml", "film.ttml.srt")) assertNull(name, SubtitleConversion.webVtt(name, "1"))
    }

    @Test fun linesKeepTheirWordsAndBreaksWithoutTheLayoutOfTheFile() {
        assertEquals(listOf("5.0-9.0 One line/and another", "20.0-30.5 5 &lt; 6 &amp; \"quoted\" --&gt; here"), ttml("""<div>
            <p begin="00:00:05.000" end="00:00:09.000">
                One   <span tts:fontStyle="italic">line</span><br/>
                and another
            </p>
            <p begin="20s" dur="10.5s">5 &lt; 6 &amp; "quoted" --&gt; here</p>
            <p begin="40s" end="41s"> <br/> </p></div>"""))
        assertEquals(listOf("1.0-2.0   two  spaces/next"), ttml("""<div><p begin="1s" end="2s">  two  spaces
next</p></div>""", """xml:space="preserve""""))
    }

    @Test fun everyWayToWriteATimeIsRead() {
        fun at(time: String, root: String = "") = ttml("""<div><p begin="$time" end="9h">x</p></div>""", root).single().substringBefore('-')
        assertEquals("3723.5", at("01:02:03.5"))
        assertEquals("1.5", at("1500ms")); assertEquals("90.0", at("1.5m")); assertEquals("5400.0", at("1.5h"))
        assertEquals("12.345", at("123450000t", """ttp:tickRate="10000000""""))
        assertEquals("2.5", at("00:00:02:12", """ttp:frameRate="24""""))
        assertEquals("2.0", at("50f", """ttp:frameRate="25""""))
        assertEquals("10.501", at("00:00:10:12", """ttp:frameRate="24" ttp:frameRateMultiplier="1000 1001""""))
    }

    @Test fun smpteTimeCountsFrames() {
        val ntsc = """ttp:timeBase="smpte" ttp:frameRate="30" ttp:frameRateMultiplier="1000 1001""""
        assertEquals(listOf("3603.6-3604.601 x"), ttml("""<div><p begin="01:00:00:00" end="01:00:01:00">x</p></div>""", ntsc))
        // With dropped numbers the clock keeps up: 108 numbers an hour.
        assertEquals(listOf("3599.996-3600.997 x"), ttml("""<div><p begin="01:00:00:00" end="01:00:01:00">x</p></div>""", "$ntsc ttp:dropMode=\"dropNTSC\""))
    }

    @Test fun timesOfTheContainersCount() {
        assertEquals(listOf("11.0-12.0 a", "13.0-15.0 b"), ttml("""<div begin="10s" end="15s"><p begin="1s" end="2s">a</p><p begin="3s" end="99s">b</p></div>"""))
        assertEquals(listOf("2.0-4.0 a", "4.0-7.0 b"), ttml("""<div begin="2s" timeContainer="seq"><p dur="2s">a</p><p dur="3s">b</p></div>"""))
        assertEquals(listOf("1.0-4.0 only the container says when"), ttml("""<div begin="1s" end="4s"><p>only the container says when</p></div>"""))
        // No end: until the next line, or ten seconds.
        assertEquals(listOf("1.0-3.0 a", "3.0-13.0 b"), ttml("""<div><p begin="1s">a</p><p begin="3s">b</p></div>"""))
    }

    @Test fun partsOfALineAppearAtTheirOwnTimesAndLinesAtOneTimeAreOne() {
        assertEquals(listOf("1.0-2.0 One", "2.0-3.0 One two"), ttml("""<div><p begin="1s" end="3s">One<span begin="1s"> two</span></p></div>"""))
        assertEquals(listOf("1.0-2.0 top/bottom"), ttml("""<div><p begin="1s" end="2s" region="a">top</p><p begin="1s" end="2s" region="b">bottom</p></div>"""))
    }

    @Test fun readingAidsStayOut() {
        assertEquals(listOf("1.0-2.0 漢字だ"), ttml("""<div><p begin="1s" end="2s"><span tts:ruby="container"><span tts:ruby="base">漢字</span><span style="r">かんじ</span></span>だ</p></div>""",
            head = """<styling><style xml:id="r" tts:ruby="text"/></styling>"""))
    }

    @Test fun olderEditionsAndPrefixesAreTheSameFormat() {
        for (space in listOf("http://www.w3.org/2006/10/ttaf1", "http://www.w3.org/2006/04/ttaf1", "")) assertEquals(listOf("1.0-2.0 a"), cues("FILM.TTML",
            """<tt xmlns="$space"><body><div><p begin="1s" end="2s">a</p></div></body></tt>"""))
        assertEquals(listOf("2.0-3.0 a"), cues("film.ttml", """<tt:tt xmlns:tt="http://www.w3.org/ns/ttml" xmlns:p="http://www.w3.org/ns/ttml#parameter" p:frameRate="25">
            <tt:body><tt:div><tt:p begin="50f" end="75f">a</tt:p></tt:div></tt:body></tt:tt>"""))
    }

    @Test fun filesWithoutTextAndFilesThatReachOutAreRefused() {
        for (text in listOf("""<tt xmlns="http://www.w3.org/ns/ttml"><body><div begin="1s" end="2s"/></body></tt>""", "<html><body><p>x</p></body></html>", "1\n00:00:01,000", ""))
            assertThrows(text, Exception::class.java) { SubtitleConversion.webVtt("film.ttml", text) }
        val secret = File.createTempFile("secret", ".txt").apply { writeText("secret"); deleteOnExit() }
        val outcome = runCatching { SubtitleConversion.webVtt("film.ttml", """<!DOCTYPE tt [<!ENTITY x SYSTEM "${secret.toURI()}">]>
            <tt xmlns="http://www.w3.org/ns/ttml"><body><div><p begin="1s" end="2s">a&x;</p></div></body></tt>""") }.getOrNull()
        assertFalse(outcome.orEmpty().contains("secret"))
    }

    @Test fun youTubeSubtitlesKeepLinesThatBeginWithABracket() {
        assertEquals(listOf("1.0-3.0 [Music]", "5.0-9.0 [Anna] Hello/second line", "3610.0-3612.5 &gt;&gt; a/b"), cues("film.sbv",
            "0:00:01.000,0:00:03.000\r\n[Music]\r\n\r\n0:00:05.000,0:00:09.000\r\n[Anna] Hello\r\nsecond line\r\n\r\n1:00:10.000,1:00:12.500\r\n>> a[br]b\r\n"))
        assertThrows(Exception::class.java) { SubtitleConversion.webVtt("film.sbv", "no times here") }
    }

    @Test fun theFileIsConvertedWhateverItsEncodingAndKeepsItsName() {
        val original = """<?xml version="1.0"?><tt xmlns="http://www.w3.org/ns/ttml"><body><div><p begin="1s" end="2s">字幕</p></div></body></tt>"""
        for (charset in listOf("UTF-8", "UTF-16", "GB18030")) SubtitleTextSources { emptyList() }.use { sources ->
            val file = File.createTempFile("film", ".ttml").apply { writeBytes(original.toByteArray(charset(charset))); deleteOnExit() }
            val ready = sources.prepare(SidecarSubtitles.Track(file.path, file.name, "zh-cn"))
            assertEquals(charset, "WEBVTT\n\n00:00:01.000 --> 00:00:02.000\n字幕\n", URI(ready.location).toURL().readText())
            assertEquals(file.name, sources.get(ready.location)!!.identity)
            if (charset == "GB18030") assertEquals("WEBVTT\n\n00:00:01.000 --> 00:00:02.000\n字幕\n",
                URI(sources.recode(ready.location, charset).location).toURL().readText())
        }
        assertEquals(listOf("film.sbv", "film.ttml"), SidecarSubtitles.select("film.mkv", listOf("film.ttml", "film.sbv", "film.dfxp", "film.scc")))
    }
}
