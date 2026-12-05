package org.vrpassthroughplayer.plugin

import android.content.Context
import android.os.Process
import android.util.Log
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit

/** Single bounded ahead-reader. No microphone, PCM files, transcript log or TTS. */
internal class ListeningController(private val context: ()->Context?,private val source: ()->Source?,
                                   private val playbackChanged: ()->Unit,
                                   private val prepareAudio: (String)->Unit = {},
                                   private val audioFailure: (String)->PlaybackFailure? = {null},
                                   private val retainAudio: (String,LongArray)->Unit = {_,_->},
                                   private val input: (String)->ListeningInput? = {null}):AutoCloseable {
    data class Source(val handle: Long,val path: String,val ca: String,val allowed: Boolean,
                      val disc: Boolean,val playlist: Int,val audioDelay: Double,val directAudio: Boolean=false,
                      val primaryAudio: String="",val blocked: String="")
    private val lock=Any()
    private val clock=Executors.newSingleThreadScheduledExecutor {Thread(it,"ListeningClock")}
    private val worker=Executors.newSingleThreadExecutor {Thread(it,"ListeningAudio")}
    private var config=ListeningPolicy.Config()
    private var epoch=0L
    private var identity=""
    private var state="off"
    private var failure=false
    private var busy=false
    @Volatile private var closed=false
    // Preparation tracks readiness only; it never owns playback pause.
    @Volatile private var preparing=false
    @Volatile private var deadline=0L
    private var anchor=0.0
    private var through=0.0
    private var readerThrough=0.0
    private var preroll=0.0
    private var readMs=0.0
    private var inferenceMs=0.0
    @Volatile private var verifiedBytes=0L
    @Volatile private var modelBytes=0L
    @Volatile private var modelLoads=0L
    private var filteredUpdates=0L
    // Why recognition restarted, and how often the playback clock arrived late.
    private val restarts=linkedMapOf<String,Long>()
    private var lateClocks=0L
    private var maxClockAge=0.0
    private var audioSpanCount=0
    private var audioGapMax=0L
    private var audioGapAverage=0L
    private var cacheHandle=0L
    private var sharedHandle=0L
    private var cacheSeconds=0.0
    @Volatile private var activeInput: ListeningInput?=null
    @Volatile private var phase="idle"
    // Diagnostics only: why the clock tick stopped before starting recognition,
    // read lock-free by status() so a stuck tick still reports itself.
    private val holds=java.util.concurrent.ConcurrentHashMap<String,Long>()
    @Volatile private var hold=""
    @Volatile private var holdSinceNs=0L
    @Volatile private var tickNs=0L
    @Volatile private var workerSinceNs=0L
    @Volatile private var cacheLoaded=false
    private var position=0.0
    private var speed=1.0
    private var playing=false
    private var eof=false
    private var buffered=false
    // Recognized cues per video: covered media time is never transcribed twice.
    private var cueCache: ListeningCueCache?=null
    private var coverFrom=0.0
    private var duration=0.0
    private var modelIdentity=""
    private var identityLanguage=""
    private var cacheMedia=""
    private var cacheLanguage=""
    private var cacheTrack=-1
    private var cachePlaylist=-1
    @Volatile private var readerEpoch=-1L
    private var modelLanguage=""
    @Volatile private var engine=0L
    @Volatile private var report="{\"state\":\"off\"}"
    private val cues=linkedMapOf<String,ListeningPolicy.Cue>()
    init {clock.scheduleWithFixedDelay({runCatching {tick()}.onFailure {error->diagnose("clock",error);synchronized(lock){fail("listening_error")}}},0,100,TimeUnit.MILLISECONDS)}
    // Log only the stage and exception type, never media paths or recognized text.
    private fun diagnose(stage: String,error: Throwable){
        val reason=error.message.orEmpty().takeIf {it.matches(Regex("listening_[a-z_]+(?::-?[0-9]+)?"))}.orEmpty()
        Log.e("ListeningController","stage=$stage error=${error.javaClass.simpleName} reason=$reason")
    }
    fun configure(value: String): Boolean {
        val next=runCatching {ListeningPolicy.Config.parse(value)}.getOrNull() ?: return false
        synchronized(lock){if(closed)return false;if(config==next)return true
            config=next;invalidate();identity="";failure=false;phase=if(next.enabled)"models" else "idle";through=position;state=if(next.enabled)"preparing" else "off";publish()
            if(!next.enabled)worker.execute {if(synchronized(lock){!config.enabled&&!busy})unload()}
        }
        playbackChanged();return true
    }
    fun ready(stamp: Long){synchronized(lock){if(stamp==epoch&&buffered&&preparing){preparing=false;state="ready";publish();playbackChanged()}}}
    fun status(): String {
        val snapshot=JSONObject(report)
        val observed=snapshot.optLong("observed_ns")
        val now=System.nanoTime()
        return snapshot.put("age",if(observed>0)(now-observed)/1e9 else 0.0)
            .put("holds",JSONObject(holds as Map<*,*>)).put("hold",hold).put("hold_s",if(hold.isNotEmpty()&&holdSinceNs>0)(now-holdSinceNs)/1e9 else 0.0)
            .put("tick_age",if(tickNs>0)(now-tickNs)/1e9 else -1.0).put("worker_s",workerSinceNs.let{if(it>0)(now-it)/1e9 else 0.0})
            .put("cache_loaded",cacheLoaded).toString()
    }
    fun transportChanged()=synchronized(lock){if(!closed&&config.enabled){invalidate();identity="";failure=false;state="preparing";publish();playbackChanged()}}
    private fun invalidate(){epoch++;cues.clear();buffered=false;eof=false;preparing=false;engine.takeIf {it>0}?.let {ListeningNative.cancel(it)}}
    private fun restart(reason: String){
        restarts[reason]=(restarts[reason] ?: 0)+1
        // Android Log stubs throw on the JVM test host.
        if(reason!="start")runCatching{Log.i("ListeningController","restart=$reason ahead=${"%.1f".format(java.util.Locale.ROOT,through-position)} late_clocks=$lateClocks")}
    }
    private fun fail(reason: String){invalidate();failure=true;state=reason;publish();playbackChanged()}
    private fun publish(){report=JSONObject().put("epoch",epoch).put("state",state).put("buffered",buffered)
        .put("read_ms",readMs).put("inference_ms",inferenceMs).put("audio_spans",audioSpanCount)
        .put("phase",phase).put("model_progress",ListeningPolicy.percent(verifiedBytes.toDouble(),modelBytes.toDouble()))
        .put("model_loads",modelLoads).put("model_instance",engine)
        .put("buffer_progress",ListeningPolicy.percent(maxOf(0.0,through-position),ListeningPolicy.horizon(0.0,speed,config.lead)))
        .put("required_ahead",ListeningPolicy.horizon(0.0,speed,config.lead))
        .put("filtered_updates",filteredUpdates).put("restarts",JSONObject(restarts as Map<*,*>))
        .put("late_clocks",lateClocks).put("max_clock_age",maxClockAge).put("io_bytes",activeInput?.bytesRead ?: 0L).put("io_reads",activeInput?.readCalls ?: 0L)
        .put("io_ms",(activeInput?.readNanos ?: 0L)/1e6)
        .put("source_io",JSONObject(activeInput?.snapshot?.invoke() ?: emptyMap<String,Long>()))
        .put("io_offset",activeInput?.offset ?: 0L).put("audio_gap_max",audioGapMax).put("audio_gap_average",audioGapAverage)
        .put("through",through).put("position",position).put("playing",playing).put("speed",speed).put("observed_ns",System.nanoTime())
        .put("cached_until",cueCache?.coveredEnd(position) ?: 0.0)
        .put("cache_key",cueCache?.key.orEmpty()).put("cache_instance",cueCache?.instance ?: 0L)
        .put("cache_complete",cueCache?.complete(duration) ?: false).put("cache_outdated",cueCache?.outdated ?: false).put("cache_persistent",cueCache?.persistent ?: false)
        .put("cache_progress",ListeningPolicy.percent(cueCache?.coveredSeconds(duration) ?: 0.0,duration))
        .put("translation_complete",cueCache?.let{it.complete(duration)&&it.translated(config.target)==it.count()&&it.translationsSaved()} ?: false)
        .put("ahead",maxOf(0.0,through-position)).put("cues",cueCache?.rows(cues.values.toList(),config.target) ?: JSONArray(cues.values.map {it.json()})).toString()}
    /** Counts one tick that stopped before recognition could start; [reason] is a fixed word. */
    private fun held(reason: String){
        holds.merge(reason,1L,Long::plus)
        if(hold!=reason){hold=reason;holdSinceNs=System.nanoTime()}
    }
    private fun tick()=synchronized(lock){
        tickNs=System.nanoTime()
        if(closed)return@synchronized
        if(preparing&&System.nanoTime()>=deadline){preparing=false;state="catching_up";publish();playbackChanged()}
        val current=source()
        updateReadAhead(current)
        if(!config.enabled||current==null||!current.allowed){
            if(config.enabled)held(if(current==null)"no_source" else current.blocked.ifEmpty {"not_allowed"})
            if(identity.isNotEmpty()){invalidate();identity="";state="off";publish();playbackChanged()}
            return@synchronized
        }
        if(failure){held("failure");return@synchronized}
        val outer=JSONObject(MpvSourceNative.narrationStatus(current.handle))
        val details=outer.optJSONObject("details") ?: run {held("no_details");return@synchronized}
        val mediaOrigin=details.optString("demuxer_start_time").toDoubleOrNull()?.takeIf {it.isFinite()} ?: Double.NaN
        val clockValue=NarrationPolicy.playbackClock(details.put("user_audio_delay_seconds",current.audioDelay))
        val age=(System.nanoTime()-clockValue.observedNs)/1e9
        val seek=outer.optLong("seeks_started")
        val seeking=seek!=outer.optLong("seeks_completed")
        if(seeking||age !in 0.0..0.5){
            // A late snapshot (busy MPV control loop) is not a seek. Hold this tick
            // and keep the reader and recognized cues; only a seek discards them.
            if(!seeking){lateClocks++;maxClockAge=maxOf(maxClockAge,age);held("late_clock")}
            else {held("seeking");if(cues.isNotEmpty()){restart("seek");invalidate();identity="";state="preparing";publish();playbackChanged()}}
            return@synchronized
        }
        speed=(details.optString("playback_speed").toDoubleOrNull() ?: 1.0).coerceIn(.25,3.0)
        playing=details.optString("paused")=="no"&&details.optString("paused_for_cache")!="yes"
        position=maxOf(0.0,clockValue.position-current.audioDelay+if(playing)age*speed else 0.0)
        duration=details.optString("duration_seconds").toDoubleOrNull()?.takeIf {it.isFinite()&&it>0} ?: 0.0
        val selected=details.optString("audio_track_id").toIntOrNull() ?: -1
        val tracks=details.optJSONArray("audio_tracks") ?: run {held("no_tracks");return@synchronized}
        val metadata=(0 until tracks.length()).map {tracks.getJSONObject(it)}.find {it.optInt("id")==selected} ?: run {held("no_selected_track");return@synchronized}
        val audio=ListeningPolicy.audioInput(current.path,metadata,current.primaryAudio,mediaOrigin)
        if(audio==null){fail("unsupported_audio");return@synchronized}
        val track=audio.cacheTrack
        // An ephemeral cast intentionally has no shared cache identity. Its
        // absence must not erase finalized ASR cues before every publish().
        val cacheChanged=if(config.media.isEmpty())cueCache!=null else
            cueCache?.revoked==true || cacheMedia!=config.media || cacheLanguage!=config.language || cacheTrack!=track || cachePlaylist!=current.playlist || cueCache?.persistent!=config.persist
        if(cacheChanged){
            val previous=cueCache;cueCache=null;cacheLoaded=false;cues.clear()
            if(previous!=null&&!previous.revoked&&previous.persistent==config.persist)worker.execute{previous.flush(true)}
        }
        val key="${current.handle}:$selected:$track:$seek:${current.playlist}:${config.language}:${config.target}:${config.lead}"
        // Fast seeks can settle on an earlier keyframe after the optimistic
        // target clock was published. Do not miss that speech or wait for an
        // anchor horizon which the current-position work limit cannot reach.
        // Only once this epoch's reader is open: model loading may legitimately
        // take longer than the gap, and restarting it would never finish.
        if(identity!=key||position<anchor-.5||readerEpoch==epoch&&ListeningPolicy.behind(through+preroll,position)){
            restart(when {identity.isEmpty()->"start";identity!=key->"transport";position<anchor-.5->"backward";else->"behind"})
            // Already recognized media time shows at once after a seek back.
            invalidate();identity=key;anchor=maxOf(0.0,position-.25);through=maxOf(anchor,cueCache?.coveredEnd(anchor) ?: anchor)
            deadline=System.nanoTime()+45_000_000_000;preparing=true;state="preparing";playbackChanged()
        }
        if(preparing&&System.nanoTime()>=deadline){preparing=false;state="catching_up";playbackChanged()}
        if(!busy)through=maxOf(through,cueCache?.coveredEnd(position) ?: 0.0)
        if(cueCache?.analyzed(duration)==true)eof=true
        cueCache?.cues(position-.25,minOf(through,position+65))?.forEach {cues[it.key]=it}
        val retained=ListeningPolicy.retain(cues.values,position);cues.clear();retained.forEach {cues[it.key]=it}
        // A seek may publish its settled position after the initial anchor.
        // Do not resume on a buffer which is already behind that position.
        buffered=eof||through>=ListeningPolicy.horizon(position,speed,config.lead)
        if(buffered&&preparing&&!config.translation){preparing=false;state="ready";playbackChanged()}
        if(!preparing)state=if(through<position+1&&!eof)"catching_up" else "ready"
        // A queued task for this film transcribes for both; say so instead of a stale stage.
        val handedOff=cueCache!=null && ListeningWorkGate.delegated(config.media,config.language,track,current.playlist)
        if(handedOff)phase="task" else if(phase=="task")phase="idle"
        publish()
        if(!busy && handedOff){
            if(engine>0){busy=true;worker.execute{try{releaseEngine()}finally{synchronized(lock){busy=false}}}}
            return@synchronized
        }
        // Past every hold: recognition may run, so the last hold no longer applies.
        hold=""
        if(busy||eof||through>=ListeningPolicy.workHorizon(anchor,position,preparing,speed,config.lead))return@synchronized
        val token=epoch;val requested=config;busy=true
        worker.execute {
            var stage="models"
            phase=stage;workerSinceNs=System.nanoTime()
            try {
                Process.setThreadPriority(Process.THREAD_PRIORITY_BACKGROUND)
                loadCueCache(requested,track,current.playlist)
                if(!synchronized(lock){!closed&&token==epoch})return@execute
                synchronized(lock){through=maxOf(through,cueCache?.coveredEnd(position) ?: 0.0);if(cueCache?.analyzed(duration)==true)eof=true}
                if(ListeningWorkGate.delegated(requested.media,requested.language,track,current.playlist)) { phase="task";releaseEngine();return@execute }
                // Cached text already covers the horizon: no model work, so no stale "checking model" stage.
                if(synchronized(lock){eof || through>=ListeningPolicy.workHorizon(anchor,position,preparing,speed,config.lead)}){phase="idle";return@execute}
                if(engine==0L||modelLanguage!=requested.language){
                    releaseEngine();val app=context() ?: error("listening_unavailable")
                    val manifest=app.assets.open("moonshine/model.json").bufferedReader().use {JSONObject(it.readText())}
                        .getJSONObject("models").getJSONObject(requested.language)
                    val directory=File(app.filesDir,"listening/${requested.language}")
                    val files=manifest.getJSONObject("files");verifiedBytes=0;modelBytes=files.keys().asSequence().sumOf {files.getJSONObject(it).getLong("bytes")}
                    NarrationModels.ensure(directory,files,{app.assets.open(manifest.getString("directory")+"/"+it)},
                        {synchronized(lock){!closed&&epoch==token}}, {verifiedBytes+=it})
                    stage="model_load";phase=stage
                    val vad=if(ListeningPolicy.segmented(requested.language))NarrationAssets.prepareVad(app){synchronized(lock){!closed&&epoch==token}}.path else ""
                    engine=synchronized(ListeningWorkGate.lock){ListeningNative.createAhead(directory.path,requested.language,vad)};check(engine>0);modelLoads++;modelLanguage=requested.language
                }
                if(!synchronized(lock){!closed&&token==epoch})return@execute
                stage="audio_open";phase=stage
                if(readerEpoch!=token){
                    // Models may take seconds to initialize while the film keeps
                    // playing. Start from the latest clock, not that old position,
                    // and after any media time this video already has cues for.
                    // The reader starts one settle window early for VAD context, but
                    // that pre-roll is not progress: through stays at coverFrom, or
                    // the behind() check restarts this epoch forever at 0%.
                    val readingFrom=synchronized(lock){
                        anchor=maxOf(0.0,position-.25);coverFrom=maxOf(anchor,cueCache?.coveredEnd(anchor) ?: anchor)
                        through=coverFrom;maxOf(0.0,coverFrom-ListeningCueCache.SETTLE_SECONDS).also{preroll=coverFrom-it}}
                    if(synchronized(lock){token==epoch&&through>=ListeningPolicy.workHorizon(anchor,position,preparing,speed,config.lead)}){phase="idle";return@execute}
                    prepareAudio(audio.path)
                    if(!synchronized(lock){
                        if(closed||token!=epoch)false else {
                            sharedHandle=current.handle;updateReadAhead(current)
                            ListeningNative.begin(engine);true
                        }
                    })return@execute
                    val directAudio=current.directAudio&&!audio.external
                    val directInput=if(directAudio)input(audio.path) else null
                    activeInput=directInput
                    try {
                    synchronized(ListeningWorkGate.lock){ListeningNative.openWithClock(engine,audio.path,audio.stream,current.ca,readingFrom,current.disc&&!audio.external,if(audio.external)-1 else current.playlist,audio.origin,directAudio,directInput)}
                    readerThrough=readingFrom
                    } catch(error: Throwable){directInput?.close();throw error}
                    val spans=ListeningNative.audioSpans(engine);retainAudio(audio.path,spans)
                    var totalGap=0L;audioGapMax=0L
                    for(i in 2 until spans.size step 2){val gap=spans[i]-spans[i-1];totalGap+=gap;audioGapMax=maxOf(audioGapMax,gap)}
                    audioGapAverage=if(spans.size>2)totalGap/(spans.size/2-1) else 0L
                    audioSpanCount=spans.size/2;readerEpoch=token
                }
                if(!synchronized(lock){!closed&&token==epoch})return@execute
                stage="recognition";phase=stage
                val result=JSONObject(synchronized(ListeningWorkGate.lock){ListeningNative.step(engine)})
                synchronized(lock){if(!closed&&token==epoch){
                    val end=result.getDouble("through");require(end.isFinite()&&end>=readerThrough&&end<=readerThrough+1.01)
                    readerThrough=end;through=maxOf(through,end);eof=result.optBoolean("eof")
                    readMs=result.optDouble("read_ms",0.0);inferenceMs=result.optDouble("inference_ms",0.0)
                    val rows=result.getJSONArray("cues")
                    for(i in 0 until minOf(rows.length(),128))ListeningPolicy.Cue.parse(rows.getJSONObject(i))?.let {raw->
                        val cue=ListeningPolicy.clean(raw,requested.language)
                        if(cue==null)filteredUpdates++
                        else {
                            if(cue.end<=through+.01&&cue.end>coverFrom)cueCache?.add(cue)
                            if(cue.end>position&&cue.end<=through+.01&&cue.start>=anchor)cues[cue.key]=cue
                        }
                    }
                    // A line still being spoken completes in a later step; only
                    // settled time counts as covered.
                    cueCache?.cover(coverFrom,result.optDouble("settled",if(eof)through else through-ListeningCueCache.SETTLE_SECONDS))
                    if(eof)cueCache?.finish(end,duration,result.optDouble("audio_end",0.0).takeIf{it>0} ?: duration)
                }}
            }catch(error: Throwable){
                val upstream=if(stage in setOf("audio_open","recognition")) runCatching {audioFailure(audio.path)}.getOrNull() else null
                synchronized(lock){if(!closed&&token==epoch){diagnose(stage,error);fail(ListeningPolicy.failureState(stage,upstream))}}
            }
            finally {
                flushCueCache(eof)
                workerSinceNs=0L
                synchronized(lock){busy=false};if(closed||!synchronized(lock){config.enabled})unload()
            }
        }
    }
    private fun unload(){
        flushCueCache(true);synchronized(lock){cueCache=null;cacheLoaded=false}
        releaseEngine()
    }
    private fun releaseEngine(){val previous=engine;engine=0;readerEpoch=-1;modelLanguage="";if(previous>0)synchronized(ListeningWorkGate.lock){ListeningNative.destroy(previous)};activeInput=null}
    /** Worker thread: file IO outside the lock. */
    private fun loadCueCache(requested: ListeningPolicy.Config,track: Int,playlist: Int){
        val (seconds,current)=synchronized(lock){duration to cueCache}
        if(identityLanguage!=requested.language){
            val app=context() ?: return
            modelIdentity=ListeningCueCache.modelIdentity(app.assets.open("moonshine/model.json").bufferedReader().use{JSONObject(it.readText())},requested.language)
            identityLanguage=requested.language
        }
        if(requested.media.isEmpty()||seconds<=0||modelIdentity.isEmpty()){synchronized(lock){cueCache=null;cacheLoaded=false};return}
        val key=ListeningCueCache.key(requested.media,seconds,requested.language,modelIdentity,track,playlist)
        if(current?.requested==key&&current.persistent==requested.persist)return
        flushCueCache(true)
        val directory=if(requested.persist)context()?.let {ListeningCueCache.directory(it.filesDir)} else null
        val loaded=ListeningCueCache.obtainFor(directory,requested.media,seconds,requested.language,modelIdentity,track,playlist,requested.network)
        synchronized(lock){if(!closed){cueCache=loaded;cacheLoaded=true;cacheMedia=requested.media;cacheLanguage=requested.language;cacheTrack=track;cachePlaylist=playlist}}
    }
    private fun flushCueCache(force: Boolean){
        synchronized(lock){cueCache}?.flush(force)
    }
    private fun updateReadAhead(current: Source?) {
        val handle=if(config.enabled&&!failure&&!closed&&current?.directAudio==true&&sharedHandle==current.handle)current.handle else 0L
        val seconds=if(handle>0)ListeningPolicy.horizon(0.0,speed,config.lead) else 0.0
        if(cacheHandle>0&&cacheHandle!=handle)runCatching {MpvSourceNative.setListeningCache(cacheHandle,0.0)}
        if(handle>0&&(handle!=cacheHandle||seconds!=cacheSeconds)){
            // A rejected command is not an applied policy. Retry against the
            // next valid source snapshot instead of silently retaining it.
            if(!runCatching {MpvSourceNative.setListeningCache(handle,seconds)}.getOrDefault(false))return
        }
        cacheHandle=handle;cacheSeconds=seconds
    }
    /** User asked to drop this film's recognized text (e.g. built by an older recognizer). */
    fun discardCache(){
        val dropped=synchronized(lock){if(closed)return;cueCache.also{cueCache=null;cacheLoaded=false;invalidate();identity="";state="preparing";publish()}}
        // Delete now: a load racing this call sees the revoked instance and reloads.
        dropped?.delete();playbackChanged()
    }
    override fun close(){synchronized(lock){if(closed)return;closed=true;invalidate();updateReadAhead(null);state="off";publish()};clock.shutdownNow();worker.execute {unload()};worker.shutdown();playbackChanged()}
}
