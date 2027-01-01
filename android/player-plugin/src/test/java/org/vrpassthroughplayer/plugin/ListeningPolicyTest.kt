package org.vrpassthroughplayer.plugin
import org.junit.Assert.*
import org.junit.Test
import org.json.JSONArray
import org.json.JSONObject

class ListeningPolicyTest {
    @Test fun liveStretchesBecomeLinesWithoutBreathOrDecoderLoops() {
        fun stretch(seconds: Double,vararg pieces: List<Pair<String,Boolean>>)=JSONObject().put("seconds",seconds).put("words",
            JSONArray(pieces.map {piece->JSONArray(piece.map {(text,join)->JSONObject().put("text",text).put("start",0.1).put("end",0.2).put("join",join)})}))
        fun lines(language: String,vararg stretches: JSONObject)=ListeningPolicy.live(JSONArray(stretches.toList()),language)
        // Words are spaced unless the recognizer joins them, also across the pieces of one stretch.
        assertEquals(listOf("Hello, it's me."),lines("en",stretch(2.0,listOf("Hello," to false,"it" to false,"'s" to true),listOf("me." to false))))
        assertEquals(listOf("你好吗"),lines("zh",stretch(1.0,listOf("你" to false,"好" to true,"吗" to true))))
        // One line for each stretch, in order; what is only breath says nothing.
        assertEquals(listOf("はい。","行こう"),lines("ja",stretch(1.0,listOf("はい。" to false)),stretch(1.0,listOf("あ。" to false)),
            stretch(1.0,listOf("んっ、あぁ…" to false)),stretch(1.0,listOf("あぁ" to false,"行こう" to false))))
        assertTrue(lines("ja",stretch(.6,listOf("ここまでとても長い文は話せません" to false))).isEmpty())
        // Other languages keep their interjections, and every language loses a stuck decoder.
        assertEquals(listOf("Ah."),lines("en",stretch(1.0,listOf("Ah." to false))))
        assertTrue(lines("en",stretch(4.0,List(8) {"again" to false})).isEmpty())
        assertTrue(lines("en",stretch(1.0,listOf("…" to false))).isEmpty());assertTrue(lines("en").isEmpty())
    }

    @Test fun ephemeralCaptionsCannotEnableDiskCacheWithoutAMediaIdentity() {
        val request=JSONObject().put("enabled",true).put("language","ja").put("lead",12)
            .put("target","zh-Hans").put("media","").put("persist",true).put("network",true)
        val cast=ListeningPolicy.Config.parse(request.toString())
        assertTrue(cast.enabled);assertTrue(cast.translation);assertTrue(cast.network)
        assertEquals("",cast.media);assertFalse(cast.persist)
        val library=ListeningPolicy.Config.parse(request.put("media","a".repeat(64)).toString())
        assertTrue(library.persist);assertEquals("a".repeat(64),library.media)
    }

    @Test fun splitWebAudioUsesItsOwnInputStreamAndClock() {
        val video="http://127.0.0.1:32123/video.mp4"
        val audio="http://127.0.0.1:32123/audio.webm"
        val metadata=JSONObject().put("id",1).put("stream_index",0).put("external",true).put("filename",audio)
        val selected=ListeningPolicy.audioInput(video,metadata,audio,7.5)!!
        assertEquals(audio,selected.path);assertNotEquals(video,selected.path)
        assertEquals(0,selected.stream);assertTrue(selected.external);assertTrue(selected.origin.isNaN())
        val embedded=ListeningPolicy.audioInput(video,metadata.put("external",false),audio,7.5)!!
        assertEquals(video,embedded.path);assertEquals(0,embedded.cacheTrack)
        assertEquals(7.5,embedded.origin,0.0);assertFalse(embedded.external)
        assertNotEquals(embedded.cacheTrack,selected.cacheTrack)
    }
    @Test fun splitAudioCacheIdentitySurvivesLeaseRenewalButSeparatesStreams() {
        fun selected(path: String,stream: Int)=ListeningPolicy.audioInput("video",JSONObject()
            .put("external",true).put("filename",path).put("stream_index",stream),path,0.0)!!
        val first=selected("http://127.0.0.1:1234/first/audio.m4a",0)
        val renewed=selected("http://127.0.0.1:4321/new/audio.m4a",0)
        assertEquals(first.cacheTrack,renewed.cacheTrack)
        assertNotEquals(first.cacheTrack,selected(first.path,1).cacheTrack)
        fun key(track: Int)=ListeningCueCache.key("a".repeat(64),30.0,"en","model",track)
        assertEquals(key(first.cacheTrack),key(renewed.cacheTrack))
        assertNotEquals(key(0),key(first.cacheTrack))
    }
    @Test fun unownedExternalOrInvalidStreamsRemainUnsupported() {
        val audio="http://127.0.0.1:1234/audio.m4a"
        val metadata=JSONObject().put("external",true).put("filename",audio).put("stream_index",0)
        assertNull(ListeningPolicy.audioInput("video",metadata,"",0.0))
        assertNull(ListeningPolicy.audioInput("video",metadata,audio+"?other",0.0))
        assertNull(ListeningPolicy.audioInput("video",metadata.put("filename","https://cdn.test/private"),audio,0.0))
        metadata.put("filename",audio)
        for(stream in listOf(-1,Int.MAX_VALUE))assertNull(ListeningPolicy.audioInput("video",metadata.put("stream_index",stream),audio,0.0))
        metadata.remove("stream_index")
        assertNull(ListeningPolicy.audioInput("video",metadata,audio,0.0))
    }
    @Test fun progressUsesActualVerifiedBytesAndAudibleLookahead() {
        assertEquals(-1,ListeningPolicy.percent(0.0,0.0))
        assertEquals(25,ListeningPolicy.percent(3.0,12.0))
        assertEquals(100,ListeningPolicy.percent(13.0,12.0))
        assertEquals(0,ListeningPolicy.percent(-1.0,12.0))
    }
    @Test fun hallucinationCleanupKeepsNormalJapaneseDialogue() {
        fun accepted(text: String)=ListeningPolicy.accept(ListeningPolicy.Cue(1.0,5.0,text),"ja")
        assertFalse(accepted("……！？"))
        assertFalse(accepted("ありがとうございます。".repeat(4)))
        assertFalse(accepted("おやすみ".repeat(4)))
        assertTrue(accepted("はい、はい、はい、はい。"))
        assertTrue(accepted("ご視聴ありがとうございました。"))
        assertTrue(accepted("今日は駅で友達に会いました。"))
        assertTrue(accepted("いいえ、いいえ。私はそう思いません。"))
    }
    @Test fun decoderLoopsAreRemovedInEveryLanguage() {
        fun cleaned(text: String,language: String)=ListeningPolicy.clean(ListeningPolicy.Cue(1.0,5.0,text),language)?.text
        // Loops observed from the packaged zh/ja models in the 2026-11-23 desktop probe.
        assertEquals("うちの中学は弁当制で、持っていけない場合は、五十円は 50円の学校販売のパンを買う",
            cleaned("うちの中学は弁当制で、持っていけない場合は、"+"五十円は".repeat(10)+" 50円の学校販売のパンを買う","ja"))
        assertEquals("开放时间早上九点至下午 855-",cleaned("开放时间早上九点至下午 "+"855-".repeat(6),"zh"))
        assertNull(cleaned("谢谢大家".repeat(5),"zh"))
        assertNull(cleaned("thank you ".repeat(5),"en"))
        // Ordinary repetition in dialogue stays as spoken.
        assertEquals("No, no, no, no!",cleaned("No, no, no, no!","en"))
        assertEquals("走吧走吧走吧",cleaned("走吧走吧走吧","zh"))
        assertEquals("1000000円です",cleaned("1000000円です","ja"))
        assertEquals("はい、はい、はい、はい。",cleaned("はい、はい、はい、はい。","ja"))
    }
    @Test fun japaneseBreathChunksAndGarbageRatesAreDropped() {
        fun cleaned(text: String,seconds: Double=3.0)=ListeningPolicy.clean(ListeningPolicy.Cue(1.0,1.0+seconds,text),"ja")?.text
        // Shapes seen from Moonshine on Silero segments of Japanese films.
        assertEquals("なんか、新しいとこ気持ちいい",cleaned("なんか、新しいとこ気持ちいい ふぅ ふぅー ふぅー"))
        assertEquals("いただきます。",cleaned("うん いただきます。"))
        assertNull(cleaned("ああああああああ"))
        assertNull(cleaned("はぁ はぁ…"))
        assertNull(cleaned("んっ、あっ！"))
        // Short words that are real answers stay.
        for(word in listOf("はい","いい","いいえ","ええ","わあ、すごい","いや"))assertEquals(word,cleaned(word))
        // More characters than anyone can say in the time is decoder output.
        assertNull(cleaned("ちょっとしたほうが頼むやるか布団はしまっておいてね",1.0))
        assertEquals("ちょっとしたほうが頼むやるか布団はしまっておいてね",cleaned("ちょっとしたほうが頼むやるか布団はしまっておいてね",3.0))
        // Other languages keep breath words and are not rate limited.
        assertEquals("ah ah",ListeningPolicy.clean(ListeningPolicy.Cue(1.0,1.2,"ah ah"),"en")?.text)
    }
    @Test fun configHasOnlyExplicitLanguagesAndBoundedLead() {
        for(language in listOf("zh","en","ja"))for(lead in listOf(8,12,20)) {
            val c=ListeningPolicy.Config.parse("""{"enabled":true,"language":"$language","lead":$lead,"target":""}""")
            assertEquals(language,c.language);assertFalse(c.translation)
        }
        for(value in listOf("""{"enabled":true,"language":"auto","lead":12}""","""{"enabled":true,"language":"ja","lead":12.5}""","""{"enabled":"yes","language":"ja","lead":12}"""))
            assertTrue(runCatching {ListeningPolicy.Config.parse(value)}.isFailure)
        assertFalse(ListeningPolicy.Config(true,"zh",12,"zh-Hans").translation)
        assertTrue(ListeningPolicy.Config(true,"ja",12,"zh-Hans").translation)
    }
    @Test fun deadlinesAreMediaTimesNotArrivalTimes() {
        val c=ListeningPolicy.Cue(4.0,6.0,"こんにちは")
        assertFalse(ListeningPolicy.visible(c,3.99));assertTrue(ListeningPolicy.visible(c,4.0));assertFalse(ListeningPolicy.visible(c,6.0))
        assertEquals(46.0,ListeningPolicy.horizon(10.0,3.0,12),0.0)
        assertEquals(22.0,ListeningPolicy.horizon(10.0,.5,12),0.0)
    }
    @Test fun malformedLateAndUnboundedCuesAreRejected() {
        assertNull(ListeningPolicy.Cue.parse(JSONObject("""{"start":2,"end":1,"text":"old"}""")))
        assertNull(ListeningPolicy.Cue.parse(JSONObject("""{"start":1,"end":90,"text":"long"}""")))
        val cues=(0..500).map {ListeningPolicy.Cue(it.toDouble(),it+1.0,"$it")}
        val keep=ListeningPolicy.retain(cues,100.0)
        assertEquals(64,keep.size);assertTrue(keep.all {it.end>99.75&&it.start<165})
    }
    @Test fun earlierSeekLandingCannotStopWorkBeforeStartupBufferIsReady() {
        // Real fast-seek regression: target clock 151.737 settles at 148.182.
        val anchor=151.737;val landed=148.182;val through=160.737
        assertTrue(through>=ListeningPolicy.horizon(landed,1.0,12))
        assertTrue(through<ListeningPolicy.horizon(anchor,1.0,12))
        assertTrue(through<ListeningPolicy.workHorizon(anchor,landed,true,1.0,12))
        assertEquals(ListeningPolicy.horizon(anchor,1.0,12),ListeningPolicy.workHorizon(anchor,landed,true,1.0,12),0.0)
        assertEquals(ListeningPolicy.horizon(landed,1.0,12),ListeningPolicy.workHorizon(anchor,landed,false,1.0,12),0.0)
    }
    @Test fun forwardSeekCannotReleasePreparationUsingTheOldPosition() {
        val anchor=258.173833;val landed=285.5853;val through=277.173833
        assertTrue(through>=ListeningPolicy.horizon(anchor,1.0,12))
        assertTrue(through<landed)
        val readyAt=ListeningPolicy.workHorizon(anchor,landed,true,1.0,12)
        assertFalse(through>=readyAt)
        assertEquals(landed+12,readyAt,0.0)
    }
    @Test fun recognitionBehindTheClockRestartsAtThePlaybackPosition() {
        // v7 on Quest: a +120 s drag anchored at the pre-seek clock; ASR then
        // transcribed 140 s nobody would see while showing 0 % for 30 s.
        assertTrue(ListeningPolicy.behind(320.0,426.2))
        assertFalse(ListeningPolicy.behind(300.0,304.0)) // ordinary catching up
        assertFalse(ListeningPolicy.behind(312.0,300.0)) // lookahead
    }
}
