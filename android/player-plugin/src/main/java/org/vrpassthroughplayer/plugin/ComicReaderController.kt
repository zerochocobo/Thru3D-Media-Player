package org.vrpassthroughplayer.plugin

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioTrack
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.util.concurrent.ThreadPoolExecutor
import java.util.concurrent.ArrayBlockingQueue
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicLong
import kotlin.math.max

/** Two-page, memory-only OCR/selection store. All image/model work stays off the VR thread. */
internal class ComicReaderController(private val context: ()->Context?,private val allowed: ()->Boolean,
    private val runtime: SharedNarrationEngine,private val audioChanged: ()->Unit) : AutoCloseable {
    private fun worker(name: String, capacity: Int)=ThreadPoolExecutor(1,1,0L,TimeUnit.MILLISECONDS,ArrayBlockingQueue<Runnable>(capacity),{Thread(it,name)},ThreadPoolExecutor.DiscardOldestPolicy())
    private val ocrWorker=worker("ComicOcr",2)
    private val speechWorker=worker("ComicSpeech",1)
    private val speech=ComicNarrationSession(runtime)
    private val lock=Any()
    private val focusLock=Any()
    private val ocrToken=AtomicLong()
    private val speechToken=AtomicLong()
    @Volatile private var closed=false
    @Volatile private var document=0L
    @Volatile private var handle=0L
    @Volatile private var audio: AudioTrack?=null
    @Volatile var wantsAudio=false;private set
    @Volatile private var audioAllowed=false
    private var revision=0L
    /** Utterances played to their end; a book reader advances on each one. */
    private var finished=0L
    /** Book pages are read in order: prepare their opening only, the reader asks for each next utterance. */
    private var ordered=false
    /** A strip or pages around the reader: many small pages come and go, and the player says which words come next. */
    private var sections=false
    /** The revision each page came with: a strip's status carries only what is new. */
    private val pageRevisions=HashMap<Int,Long>()
    private val pages=HashMap<Int,JSONObject>()
    private val pageKeys=HashMap<Int,String>()
    private val pageCache=ComicPageCache(ComicSpeechRouting.SECTIONS)
    private var cacheHits=0
    private var aheadReady=0
    private val aheadAudioKeys=HashSet<String>()
    private val requested=HashSet<Int>()
    private var state="idle"
    private var speechState="idle"
    /** Why the last utterance failed, as a short code; never the words. Shown in release logs too. */
    private var speechError=""
    private var voice="Xiaoyu"
    private var language="auto"
    @Volatile private var speed=1.0
    @Volatile private var speechEnabled=true
    private val routing=ComicSpeechRouting()
    private var hoverKey=""
    private var hoverAt=0L
    private var triggerAt=0L
    private var firstAudioMs=-1L
    private var hoverAudioMs=-1L
    private var warmHit=false
    @Volatile private var ocrVerifyMs=0L
    @Volatile private var ocrLoadMs=0L
    private val prefetch=ComicSpeechPrefetch(speech,{id->
        if(PersonalVoiceStore.isVoice(id))NarrationAssets.voices(context() ?: error("comic_unavailable")).load(id) else IntArray(0)
    },{synchronized(lock){revision++}})
    fun configure(selectedVoice: String,selectedLanguage: String): Boolean {
        if(closed||!allowed()||!validVoice(selectedVoice)||(selectedLanguage!="auto"&&selectedLanguage !in NarrationPolicy.languages))return false
        val changed=synchronized(lock){if(voice==selectedVoice&&language==selectedLanguage)false else {voice=selectedVoice;language=selectedLanguage;true}}
        if(changed){cancelSpeech();prefetch.clear();synchronized(lock){aheadAudioKeys.clear()};schedulePageAudio()}
        return true
    }
    fun setSpeed(value: Double): Boolean {
        if(closed||!allowed()||!value.isFinite()||value !in 0.5..2.0)return false
        if(speed!=value){speed=value;cancelSpeech()}
        return true
    }
    private fun validVoice(id: String)=PersonalVoiceStore.isVoice(id)||id in NarrationPolicy.voices.values.flatten()
    fun translationMode(mode: String,language: String): Boolean = synchronized(lock){
        if(closed||!allowed()||(language.isNotEmpty()&&language !in NarrationPolicy.languages))return false
        if(routing.mode(mode,language)){
            cancelSpeech();prefetch.clear();aheadAudioKeys.clear();revision++;schedulePageAudio()
        }
        true
    }
    fun translations(epoch: Long,mode: String,json: String): Boolean = synchronized(lock){
        if(closed||!allowed()||epoch!=document)return false
        if(!runCatching {routing.update(epoch,mode,JSONArray(json))}.getOrDefault(false))return false
        revision++;schedulePageAudio();true
    }
    fun setSpeechEnabled(value: Boolean) {
        synchronized(lock){
            if(speechEnabled==value)return
            speechEnabled=value
            if(!value){prefetch.clear(true);aheadAudioKeys.clear();revision++}
        }
        if(value)schedulePageAudio() else cancelSpeech()
    }
    private fun selected(epoch: Long,page: Int,block: Int): ComicSpeechPrefetch.Request? = synchronized(lock){
        if(epoch!=document)return null
        val rows=pages[page]?.optJSONArray("blocks") ?: return null
        val row=(0 until rows.length()).map {rows.getJSONObject(it)}.singleOrNull {it.optInt("id",-1)==block&&it.optBoolean("eligible")} ?: return null
        val lang=ComicSpeechRouting.originalLanguage(language,row.getString("language"),row.getString("text"))
        val text=routing.resolve(page,block,row.getString("text"),lang) ?: return null
        // Only a book's pages mark their rows "solid": the words come from the book, not from OCR.
        ComicSpeechPrefetch.Request(ComicPageCache.speechKey(pageKeys[page] ?: return null,block,voice,text.language)+text.suffix,text.text,text.language,voice,row.optBoolean("solid"))
    }
    private fun schedulePageAudio()=synchronized(lock){
        if(closed||!allowed()||!speechEnabled||document==0L||sections)return
        val requests=synchronized(lock){pages.toSortedMap().flatMap {(page,data)->val rows=data.optJSONArray("blocks") ?: JSONArray()
            (0 until rows.length()).mapNotNull {selected(document,page,rows.getJSONObject(it).optInt("id",-1))}}.take(if(ordered)2 else 8)}
        for(request in requests)prefetch.prepare(request,false)
    }
    fun prepare(epoch: Long,page: Int,block: Int): Boolean {
        if(closed||!allowed()||!speechEnabled)return false
        val request=selected(epoch,page,block) ?: return false
        synchronized(lock){hoverKey=request.key;hoverAt=System.nanoTime();firstAudioMs=-1;hoverAudioMs=-1;revision++}
        prefetch.prepare(request,true);return true
    }

    /** Queues a block behind current work, so the utterance being read keeps synthesizing. */
    fun queue(epoch: Long,page: Int,block: Int): Boolean {
        if(closed||!allowed()||!speechEnabled)return false
        prefetch.prepare(selected(epoch,page,block) ?: return false,false);return true
    }
    private fun speechStatus(value: String)=synchronized(lock){speechState=value;revision++}
    fun warm(){
        if(closed||!allowed())return
        val token=ocrToken.get()
        ocrWorker.execute {runCatching {ensureEngine { !closed&&allowed()&&ocrToken.get()==token }}}
        if(speechEnabled)prefetch.warm()
    }
    /** [ocr] is false for documents whose text arrives through [text]; no recognizer is loaded for them. */
    fun begin(epoch: Long,ocr: Boolean=true,manyPages: Boolean=false): Boolean {
        if(closed||!allowed()||epoch<=0)return false
        cancelSpeech();ocrWorker.queue.clear()
        synchronized(lock){document=epoch;sections=manyPages;routing.pages=if(manyPages)ComicSpeechRouting.SECTIONS else 2;routing.page(epoch);pages.clear();pageRevisions.clear();pageKeys.clear();requested.clear();aheadReady=0;aheadAudioKeys.clear();val token=ocrToken.incrementAndGet();ComicOcrNative.cancel(handle,token);state="recognizing";revision++}
        val token=ocrToken.get()
        ordered=!ocr
        if(!ocr){if(speechEnabled)prefetch.warm();return true}
        // Load/verify weights while Godot prepares the page pixels, not afterwards.
        ocrWorker.execute {runCatching {ensureEngine { !closed&&allowed()&&document==epoch&&ocrToken.get()==token }}}
        if(speechEnabled)prefetch.warm()
        return true
    }
    /** A section that is far away by now; its place may be given to another. */
    fun forget(epoch: Long,index: Int): Boolean=synchronized(lock){
        if(closed||epoch!=document||!sections)return false
        requested.remove(index);pageKeys.remove(index);pageRevisions.remove(index);routing.forget(index)
        pages.remove(index)!=null
    }
    private fun ensureEngine(active: ()->Boolean){
        check(active())
        if(handle!=0L)return
        val app=context() ?: error("comic_unavailable")
        val manifest=app.assets.open("comic-ocr/model.json").bufferedReader().use {JSONObject(it.readText())}
        val directory=File(app.filesDir,manifest.getString("directory")).canonicalFile
        require(directory.path.startsWith(app.filesDir.canonicalPath+File.separator))
        val started=System.nanoTime()
        NarrationModels.ensure(directory,manifest.getJSONObject("files"),{app.assets.open(manifest.getString("directory")+"/"+it)},active,{_ ->})
        ocrVerifyMs=(System.nanoTime()-started)/1_000_000
        check(active());val loading=System.nanoTime();handle=ComicOcrNative.create(directory.path);check(handle>0){"comic_unavailable"}
        ocrLoadMs=(System.nanoTime()-loading)/1_000_000
    }
    fun page(epoch: Long,index: Int,width: Int,height: Int,rgb: ByteArray,ahead: Boolean=false): Boolean {
        if(closed||!allowed()||epoch!=document||index !in 0 until routing.pages||width !in 16..1600||height !in 16..1600||rgb.size!=width*height*3)return false
        val token=synchronized(lock){if(epoch!=document||(!ahead&&!requested.add(index)))return false;ocrToken.get()}
        ocrWorker.execute {
            fun active()=!closed&&allowed()&&document==epoch&&ocrToken.get()==token
            if(!active())return@execute
            try {
                val key=ComicPageCache.key(width,height,rgb)
                val cached=pageCache.get(key)
                val result=if(cached!=null)JSONObject(cached) else {
                    ensureEngine(::active)
                    synchronized(lock){if(!active())return@execute;ComicOcrNative.cancel(handle,token)}
                    JSONObject(String(ComicOcrNative.analyze(handle,rgb,width,height,token,BuildConfig.DEBUG),Charsets.UTF_8))
                }
                synchronized(lock){
                    if(!active())return@execute
                    if(result.optString("state")=="ready")pageCache.put(key,result.toString())
                    if(ahead){
                        if(result.optString("state")=="ready")aheadReady++
                        // Current-page audio was queued first. Ahead work never requests audio focus.
                        val rows=result.optJSONArray("blocks") ?: JSONArray()
                        (0 until rows.length()).map {rows.getJSONObject(it)}.filter {speechEnabled&&!routing.translated&&it.optBoolean("eligible")}.take(4).forEach {row->
                            val lang=ComicSpeechRouting.originalLanguage(language,row.getString("language"),row.getString("text"))
                            val audioKey=ComicPageCache.speechKey(key,row.getInt("id"),voice,lang)
                            aheadAudioKeys.add(audioKey)
                            prefetch.prepare(ComicSpeechPrefetch.Request(audioKey,row.getString("text"),lang,voice),false)
                        }
                    } else {
                        if(cached!=null)cacheHits++
                        pageKeys[index]=key;pages[index]=result
                        state=if(result.optString("state")=="ready")"ready" else "unavailable"
                    }
                    revision++
                    if(!ahead)pageRevisions[index]=revision
                }
                if(active()&&!ahead)schedulePageAudio()
            } catch(_: Throwable){synchronized(lock){if(active()&&!ahead){pages[index]=JSONObject().put("state","error");state="unavailable";revision++;pageRevisions[index]=revision}}}
        }
        return true
    }
    /** A page whose blocks are already known. [key] identifies the page's text for the speech cache. */
    fun text(epoch: Long,index: Int,key: String,json: String,ahead: Boolean=false): Boolean {
        if(closed||!allowed()||epoch!=document||index !in 0..1||key.isEmpty())return false
        val result=runCatching {JSONObject(json)}.getOrNull() ?: return false
        synchronized(lock){
            if(epoch!=document)return false
            if(ahead){
                val rows=result.optJSONArray("blocks") ?: JSONArray()
                (0 until rows.length()).map {rows.getJSONObject(it)}.filter {speechEnabled&&!routing.translated&&it.optBoolean("eligible")}.take(2).forEach {row->
                    val lang=ComicSpeechRouting.originalLanguage(language,row.getString("language"),row.getString("text"))
                    prefetch.prepare(ComicSpeechPrefetch.Request(ComicPageCache.speechKey(key,row.getInt("id"),voice,lang),row.getString("text"),lang,voice,row.optBoolean("solid")),false)
                }
                return true
            }
            pageKeys[index]=key;pages[index]=result;state="ready";ordered=true;revision++
        }
        schedulePageAudio()
        return true
    }
    fun status(epoch: Long,known: Long): String=synchronized(lock){
        if(closed)return "{}"
        val cached=prefetch.snapshot()
        // A strip's many sections are not gone through ten times a second for a number.
        val keys=if(sections)emptyList() else pages.flatMap {(page,data)->val rows=data.optJSONArray("blocks") ?: JSONArray();(0 until rows.length()).mapNotNull {selected(document,page,rows.getJSONObject(it).optInt("id",-1))?.key}}
        val j=JSONObject().put("ready_audio",if(sections)cached.first else prefetch.readyCount(keys)).put("audio_bytes",cached.second).put("first_audio_ms",firstAudioMs).put("hover_audio_ms",hoverAudioMs).put("warm_hit",warmHit).put("epoch",document).put("revision",revision).put("state",state).put("speech",speechState).put("finished",finished)
        j.put("speech_error",speechError).put("preparation_error",prefetch.lastFailure).put("speech_runaways",speech.runaways)
        if(BuildConfig.DEBUG)j.put("tts_runtime",runtime.stats())
            .put("ocr_cache_hits",cacheHits).put("ocr_cache_pages",pageCache.size()).put("ahead_ready",aheadReady).put("ahead_audio_ready",prefetch.readyCount(aheadAudioKeys)).put("all_ready_audio",cached.first)
            .put("ocr_preparation_ms",JSONObject().put("verify",ocrVerifyMs).put("load",ocrLoadMs))
        if(epoch!=document)return j.toString()
        if(known!=revision){val array=JSONArray();pages.filterKeys {!sections||(pageRevisions[it] ?: 0L)>known}.toSortedMap().forEach {(id,page)->
            // Native raw lines/verification strings are diagnostic only; do not send them every frame.
            array.put(JSONObject().put("page",id).put("page_size",page.optJSONArray("page_size"))
                .put("blocks",page.optJSONArray("blocks") ?: JSONArray()).put("state",page.optString("state"))
                .also {if(BuildConfig.DEBUG)it.put("timings_ms",page.optJSONObject("timings_ms"))})};j.put("pages",array)}
        j.toString()
    }
    fun read(epoch: Long,page: Int,block: Int,voice: String,volume: Double): Boolean {
        if(closed||!allowed()||!speechEnabled||!volume.isFinite()||volume<=0||volume>1||voice!=this.voice)return false
        val request=selected(epoch,page,block) ?: return false
        return play(request,volume,epoch)
    }
    fun preview(selectedVoice: String,selectedLanguage: String,volume: Double): Boolean {
        if(!configure(selectedVoice,selectedLanguage)||!volume.isFinite()||volume<=0||volume>1)return false
        val lang=if(selectedLanguage=="auto")"zh" else selectedLanguage
        val text=mapOf("zh" to "你好，现在开始朗读漫画。","en" to "Hello. Let's read this comic.","ja" to "こんにちは。漫画を読みましょう。").getValue(lang)
        return play(ComicSpeechPrefetch.Request("preview:$selectedVoice:$lang",text,lang,selectedVoice),volume,document)
    }
    private fun play(request: ComicSpeechPrefetch.Request,volume: Double,epoch: Long): Boolean {
        cancelSpeech();val token=speechToken.get()
        val tempo=speed
        synchronized(lock){triggerAt=System.nanoTime();speechError="";firstAudioMs=-1;hoverAudioMs=-1;warmHit=prefetch.ready(request.key);if(hoverKey!=request.key)hoverAt=triggerAt}
        val buffer=prefetch.prepare(request,true)
        speechWorker.execute {
            fun active()=!closed&&allowed()&&document==epoch&&speechToken.get()==token
            try {
                check(active());speechStatus("preparing")
                val pcm=NarrationPcm(tempo)
                try {
                    // Counted when playback reaches the end: closing the output releases audio focus, which cancels this token.
                    val sink=output(token,volume,::active)
                    val counted=object:VoicePreviewStream.Output by sink {
                        override fun finish(samples: Int){sink.finish(samples);synchronized(lock){if(speechToken.get()==token)finished++}}
                    }
                    val output=VoicePreviewStream(::active,counted,9600)
                    output.use {stream->
                        fun drain(){
                            for(chunk in pcm.chunks){
                                var at=0
                                while(at<chunk.size){val end=minOf(at+VoicePreviewStream.BLOCK_LIMIT,chunk.size)
                                    stream.append(if(at==0&&end==chunk.size)chunk else chunk.copyOfRange(at,end));at=end}
                            }
                            pcm.chunks.clear()
                        }
                        buffer.read(::active){pcm.push(it);drain()}
                        pcm.finish();drain();stream.complete()
                    }
                    // Nothing to hear (a paragraph of symbols) is still read to its end: the book reads on.
                    if(!output.started&&active())synchronized(lock){if(speechToken.get()==token)finished++}
                } finally {pcm.close()}
                if(active())speechStatus("idle")
            } catch(error: Throwable){if(active()){synchronized(lock){speechError=(error.message ?: error.javaClass.simpleName).take(80)};speechStatus("error")}}
        }
        return true
    }
    fun audioFocus(granted: Boolean){audioAllowed=granted;if(!granted)cancelSpeech()}
    fun cancelSpeech(){speechWorker.queue.clear();synchronized(focusLock){speechToken.incrementAndGet();wantsAudio=false;audioAllowed=false;audio?.let {runCatching {it.pause();it.flush()}}};speechStatus("idle");audioChanged()}
    fun suspend(){cancelSpeech();synchronized(lock){prefetch.clear()}}
    fun clear(){cancelSpeech();ocrWorker.queue.clear();synchronized(lock){document=0;routing.page(0);prefetch.retainCompleted();ocrToken.incrementAndGet();ComicOcrNative.cancel(handle,ocrToken.get());pages.clear();pageKeys.clear();requested.clear();state="idle";hoverKey="";hoverAt=0;firstAudioMs=-1;hoverAudioMs=-1;revision++}}
    fun release(){
        clear()
        pageCache.clear()
        // Serialize disposal after current inference/output; a new page may retain warm weights.
        ocrWorker.execute {if(document==0L){val old=handle;handle=0;ComicOcrNative.destroy(old)}}
        prefetch.clear(true)
    }
    private fun output(token: Long,gain: Double,active: ()->Boolean)=object:VoicePreviewStream.Output {
        private val outputLock=Any();private var track: AudioTrack?=null;private var stopped=false;private var first=true;private var submitted=0L;private var firstSignal=-1L;private var measured=false
        override fun start(){
            synchronized(focusLock){check(active());audioAllowed=false;wantsAudio=true};audioChanged()
            val deadline=System.nanoTime()+2_000_000_000L
            while(!audioAllowed){check(active()&&System.nanoTime()<deadline){"audio_focus_timeout"};Thread.sleep(10)}
            val value=AudioTrack.Builder().setAudioAttributes(AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_MEDIA).setContentType(AudioAttributes.CONTENT_TYPE_SPEECH).build())
                .setAudioFormat(AudioFormat.Builder().setEncoding(AudioFormat.ENCODING_PCM_FLOAT).setSampleRate(48000).setChannelMask(AudioFormat.CHANNEL_OUT_STEREO).build())
                .setBufferSizeInBytes(max(76800,AudioTrack.getMinBufferSize(48000,AudioFormat.CHANNEL_OUT_STEREO,AudioFormat.ENCODING_PCM_FLOAT))).setTransferMode(AudioTrack.MODE_STREAM).build()
            synchronized(outputLock){if(stopped||!active()){value.release();error("voice_cancelled")};track=value;audio=value;value.setVolume(gain.toFloat())}
        }
        private fun measure(value: AudioTrack){
            if(measured||firstSignal<0||(value.playbackHeadPosition.toLong() and 0xffffffffL)<=firstSignal)return
            measured=true;val now=System.nanoTime()
            synchronized(lock){if(speechToken.get()==token){firstAudioMs=(now-triggerAt)/1_000_000;hoverAudioMs=(now-hoverAt)/1_000_000;speechState="speaking";revision++}}
        }
        override fun write(pcm: FloatArray){val value=track ?: error("voice_cancelled");var at=0
            if(firstSignal<0){val signal=pcm.indexOfFirst {kotlin.math.abs(it)>.001f};if(signal>=0)firstSignal=(submitted+signal)/2}
            submitted+=pcm.size
            while(at<pcm.size){check(active()&&audioAllowed);val n=value.write(pcm,at,minOf(4096,pcm.size-at),AudioTrack.WRITE_BLOCKING);check(n>0);at+=n
                if(first){check(active());first=false;value.play()};measure(value)}}
        override fun finish(samples: Int){val value=track ?: return;val deadline=System.nanoTime()+35_000_000_000L
            while((value.playbackHeadPosition.toLong() and 0xffffffffL)<samples/2){check(active()&&System.nanoTime()<deadline){"voice_drain_timeout"};measure(value);Thread.sleep(10)};measure(value)}
        override fun close(){synchronized(outputLock){if(stopped)return;stopped=true;track?.let {value->runCatching {value.pause();value.flush();value.release()};if(audio===value)audio=null};track=null}
            synchronized(focusLock){if(speechToken.get()==token)wantsAudio=false};audioChanged()}
    }
    override fun close(){if(closed)return;closed=true;clear();ocrWorker.execute {ComicOcrNative.destroy(handle);handle=0};ocrWorker.shutdown()
        prefetch.close();speechWorker.shutdown()}
}
