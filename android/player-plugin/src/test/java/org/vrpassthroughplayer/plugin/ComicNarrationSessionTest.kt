package org.vrpassthroughplayer.plugin

import org.junit.Assert.*
import org.junit.Test

class ComicNarrationSessionTest {
    @Test fun japaneseExpandedWordsAndMoraStayTogetherAtChunkBoundaries() {
        val text="でもあんなまぐれはもう一生ない気もする…"
        val chunks=ComicNarrationSession.speechSegments(text,"ja")
        assertTrue(chunks.any {"いっしょう" in it})
        assertFalse(chunks.any {it.startsWith('っ')||it.endsWith("い。")})
        val prepared=ComicJapaneseReading.prepare(ComicNarrationSession.spokenText(text,"ja"))
        assertEquals(prepared.text.replace("。",""),chunks.joinToString("").replace("。",""))
        assertTrue(chunks.all {it.codePointCount(0,it.length)<=25})
        for(n in 23..65){
            val kana="あ".repeat(n)+"きゃっとーだよ"
            val split=ComicNarrationSession.speechSegments(kana,"ja")
            assertEquals(kana,split.joinToString("").replace("。",""))
            assertTrue(split.none {it.first() in "ゃっー"})
        }
    }
    @Test fun japaneseHanPrefixesHaveReadingsBeforeSynthesisRegardlessOfVoice() {
        val examples=mapOf("先生！" to "せんせい!", "大丈夫？" to "だいじょうぶ?",
            "今日も学校に行きます。" to "きょうもがっこうにいきます。",
            "日本語を話してください。" to "にほんごをはなしてください。")
        for((text,expected) in examples)assertEquals(expected,ComicNarrationSession.speechSegments(text,"ja").joinToString(""))
        assertEquals("にほんご",ComicJapaneseReading.convert("日本語"))
        assertEquals("ABC 𠮷 😀!",ComicJapaneseReading.convert("ABC 𠮷 😀!"))
        assertEquals("さ、し、は、ら、リ、の!",ComicNarrationSession.speechSegments("さ！し！は！ら！リ！の！","ja").single())
        val text="今日は先生と一緒に学校に行きます。".repeat(6)
        val chunks=ComicNarrationSession.speechSegments(text,"ja")
        assertEquals(ComicJapaneseReading.convert(text).replace("。",""),chunks.joinToString("").replace("。",""))
        assertTrue(chunks.all {it.codePointCount(0,it.length)<=25&&it.endsWith("。")})
        assertEquals("今天去学校。",ComicNarrationSession.speechSegments("今天去学校。","zh").single())
        assertEquals("Hello!",ComicNarrationSession.speechSegments("Hello!","en").single())
    }
    @Test fun japaneseReadingReachesSharedEngineWithoutReplacingPresetOrClone() {
        val backend=FakeNarrationBackend();val texts=mutableListOf<String>();val voices=mutableListOf<String>()
        val runtime=SharedNarrationEngine(object:SharedNarrationEngine.Backend by backend {
            override fun synthesize(handle: Long,text: String,voice: String,token: Long,frames: Int,precision: Boolean,sink: NarrationNative.Sink,randomSkip: Int): String {
                texts+=text;voices+=voice
                return backend.synthesize(handle,text,voice,token,frames,precision,sink,randomSkip)
            }
        })
        val reader=ComicNarrationSession(runtime)
        val clone="custom:12345678-1234-1234-1234-123456789abc"
        for(voice in listOf("Mei","Xiaoyu",clone))reader.play("先生！","ja",voice,{IntArray(592)},1,{true},{Output()})
        assertEquals(listOf("せんせい!","せんせい!","せんせい!"),texts)
        assertEquals(listOf("Mei","Xiaoyu",clone),voices)
        reader.close();runtime.close()
    }
    @Test fun aPieceTheVoiceDoesNotEndIsCutAtItsBudgetAndReadingGoesOn() {
        // A book paragraph whose piece ran away used to fail, and the book read the paragraph again: three
        // times, the same run-away each time. Now the piece stops near its natural length and the next follows.
        val backend=FakeNarrationBackend();val budgets=mutableListOf<Int>()
        backend.eosFor={text,_,_->!text.startsWith("第一")}
        val runtime=SharedNarrationEngine(object:SharedNarrationEngine.Backend by backend {
            override fun synthesize(handle: Long,text: String,voice: String,token: Long,frames: Int,precision: Boolean,sink: NarrationNative.Sink,randomSkip: Int): String {
                budgets+=frames;return backend.synthesize(handle,text,voice,token,frames,precision,sink,randomSkip)
            }
        })
        val reader=ComicNarrationSession(runtime);val output=Output()
        val text="第一句话在这里结束了吗还是继续往下读。第二句话接着读下去一直读到最后为止。"
        reader.play(text,"zh","Xiaoyu",{IntArray(592)},1,{true},{output})
        assertEquals(ComicNarrationSession.speechSegments(text,"zh").size,budgets.size)
        assertTrue(budgets.size>=2&&budgets.all {it in 48 until 250})
        assertEquals(1,reader.runaways);assertEquals(1,output.finished);assertTrue(output.samples>0)
        reader.close();runtime.close()
    }
    @Test fun aBookSentenceIsCutAtItsPausesNeverInsideAWord() {
        // The bubble cut gave 望着来来往 / 往的人群 and "reached t" / "he harbour", each closed as a sentence.
        val zh="那天傍晚，雨下得很大，他站在车站门口，望着来来往往的人群，心里一直在想那封没有寄出去的信。"
        assertEquals(listOf("那天傍晚,雨下得很大,他站在车站门口,望着来来往往的人群,","心里一直在想那封没有寄出去的信。"),
            ComicNarrationSession.speechSegments(zh,"zh",true))
        val en="He had walked the same road every morning for twenty years, yet that day he noticed for the first time a small blue door half hidden behind the hedge."
        val pieces=ComicNarrationSession.speechSegments(en,"en",true)
        assertEquals(listOf("He had walked the same road every morning for twenty years,",
            "yet that day he noticed for the first time a small blue door half hidden behind the hedge."),pieces)
        val words=Regex("[A-Za-z]+").findAll(en).map {it.value}.toList()
        assertEquals(words,pieces.flatMap {Regex("[A-Za-z]+").findAll(it).map {m->m.value}.toList()})
        // No pause in reach: words stay whole; a short sentence stays one piece; bubbles keep their own cut.
        val run="a".repeat(5)+" "+"word ".repeat(40)
        assertTrue(ComicNarrationSession.bookSegments(run,"en").all {it.split(' ').all {w->w.isEmpty()||w=="word"||w=="aaaaa"}})
        assertEquals(1,ComicNarrationSession.speechSegments("她把旧书一页一页地翻过去。","zh",true).size)
        assertEquals(2,ComicNarrationSession.speechSegments(zh,"zh").size)
        val ja=ComicNarrationSession.speechSegments("その日の夕方、駅の前で彼女はずっと誰かを待っていたが、とうとう最後の電車が出てしまった。","ja",true)
        assertTrue(ja.size in 2..3&&ja.all {it.codePointCount(0,it.length)<=50})
        assertTrue(ja.dropLast(1).all {it.endsWith("、")&&!it.endsWith("、、")}&&ja.last().endsWith("。"))
        // A quote closing after the comma does not hide it; a piece cut between words still ends as a sentence.
        assertEquals("然后".repeat(8)+"他说:我们走吧,",
            ComicNarrationSession.speechSegments("然后".repeat(8)+"他说：“我们走吧，”"+"然后".repeat(10)+"。","zh",true).first())
        assertTrue(ComicNarrationSession.speechSegments(run,"en",true).first().endsWith("."))
    }
    @Test fun piecesWithNothingToSayAreNotSentToTheVoice() {
        // A book's long run of dashes or dots, cut at the segment size, used to reach synthesis on its own.
        val text="“你——"+"—".repeat(40)+"……………………………………………………”他说不出话来。"
        val chunks=ComicNarrationSession.speechSegments(text,"zh")
        assertTrue(chunks.isNotEmpty()&&chunks.all {chunk->chunk.any {it.isLetterOrDigit()}})
        assertTrue(chunks.joinToString("").contains("他说不出话来"))
        assertEquals(1,ComicNarrationSession.speechSegments("……","zh").size)
    }
    @Test fun kanaChantsAndShortDialogueKeepContextAndNeverLeaveSingleGlyphTails() {
        val chant="さ！し！は！ら！リ！の！"
        assertEquals(listOf(chant),ComicNarrationSession.segments(chant))
        assertEquals("さ、し、は、ら、リ、の!",ComicNarrationSession.spokenText(chant,"ja"))
        assertEquals("さ!し!は!ら!リ!の!",ComicNarrationSession.spokenText(chant,"zh"))
        assertEquals("それは!違う!",ComicNarrationSession.spokenText("それは！違う！","ja"))
        assertEquals("你好。",ComicNarrationSession.spokenText("「你好」","zh"))
        assertEquals(listOf("這個啊！這個！"),ComicNarrationSession.segments("這個啊！這個！"))
        for(n in 25..120){
            val text="字".repeat(n-2)+"！！"
            val chunks=ComicNarrationSession.segments(text)
            assertEquals(text,chunks.joinToString(""))
            assertTrue(chunks.all {it.codePointCount(0,it.length) in 6..24})
        }
    }
    private class Output: VoicePreviewStream.Output {
        var samples=0;var finished=0;var starts=0
        override fun start(){starts++}
        override fun write(pcm: FloatArray){assertTrue(pcm.all {it.isFinite()});samples+=pcm.size}
        override fun finish(samples: Int){assertEquals(this.samples,samples);finished++}
        override fun close(){}
    }
    @Test fun longDialogueAndSurrogatePairsAreNeverTruncatedOrSplit() {
        val text="這就是完整的對話。"+"今天也去教會嗎？".repeat(6)+"𠮷野！"
        val chunks=ComicNarrationSession.segments(text)
        assertEquals(text,chunks.joinToString(""));assertTrue(chunks.all {it.codePointCount(0,it.length)<=24})
        assertTrue(chunks.none {Character.isHighSurrogate(it.last())||Character.isLowSurrogate(it.first())})
        val expanded="Wait for me! ".repeat(30)
        assertEquals(expanded,ComicNarrationSession.segments(expanded).joinToString(""))
        assertThrows(IllegalArgumentException::class.java){ComicNarrationSession.segments("字".repeat(2001))}
    }
    @Test fun presetAndSavedCloneUseTheExistingSingleRuntimeAndStreamingOutput() {
        val backend=FakeNarrationBackend();var forwarded=IntArray(0)
        val runtime=SharedNarrationEngine(object:SharedNarrationEngine.Backend by backend {
            override fun register(handle: Long,voice: String,codes: IntArray){forwarded=codes.copyOf();backend.register(handle,voice,codes)}
        })
        val subtitle=runtime.acquire({true});val reader=ComicNarrationSession(runtime)
        val preset=Output();reader.play("今天也去教會嗎？","zh","Xiaoyu",{error("preset must not load clone codes")},1,{true},{preset})
        val clone="custom:12345678-1234-1234-1234-123456789abc";var loads=0
        val output=Output();reader.play("這是已保存的克隆音色。","zh",clone,{loads++;IntArray(592){it}},2,{true},{output})
        assertEquals(1,backend.created);assertEquals(listOf(clone),backend.registered);assertEquals(1,loads)
        assertArrayEquals(IntArray(592){it},forwarded)
        assertTrue(preset.samples>0&&output.samples>0);assertEquals(1,output.finished)
        reader.close();assertEquals(1,backend.live);subtitle.close();assertEquals(0,backend.live)
    }
    @Test fun PageCancellationRejectsObsoletePcmAndDoesNotFinishPlayback() {
        val backend=FakeNarrationBackend();val runtime=SharedNarrationEngine(backend);val reader=ComicNarrationSession(runtime)
        var active=true;backend.hook={active=false};val output=Output()
        assertThrows(IllegalStateException::class.java){reader.play("翻頁前的這段對話。","zh","Xiaoyu",{intArrayOf()},1,{active},{output})}
        assertEquals(0,output.samples);assertEquals(0,output.finished);reader.close();runtime.close()
    }
}
