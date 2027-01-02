package org.vrpassthroughplayer.plugin

import org.json.JSONArray
import org.json.JSONObject

/** Media-time policy, independent of Android/network/model execution. */
internal object ListeningPolicy {
    class AudioInput(val path: String,val stream: Int,val cacheTrack: Int,val origin: Double,val external: Boolean)
    /** Split web playback attaches its required original audio through audio-add.
     * ff-index belongs to that audio file, never to the video-only main input.
     * Accept only the primary location retained by this playback host. */
    fun audioInput(path: String,metadata: JSONObject,primaryAudio: String,origin: Double): AudioInput? {
        val stream=metadata.optInt("stream_index",-1)
        if(stream<0)return null
        if(!metadata.optBoolean("external"))return AudioInput(path,stream,stream,origin,false)
        if(stream==Int.MAX_VALUE||primaryAudio.isEmpty()||metadata.optString("filename")!=primaryAudio)return null
        // MPV rebases an external file to its own start time. The native reader
        // must probe that origin rather than inherit the video container's.
        // Reserve negative identities so external stream 0 cannot reuse cues
        // from embedded stream 0; local lease tokens never enter cache keys.
        return AudioInput(primaryAudio,stream,-2-stream,Double.NaN,true)
    }
    fun percent(done: Double,total: Double): Int =
        if(!done.isFinite()||!total.isFinite()||total<=0)-1 else (done/total*100).toInt().coerceIn(0,100)
    fun accept(cue: Cue,language: String): Boolean {
        val letters=cue.text.filter {it.isLetterOrDigit()}.lowercase()
        if(letters.isEmpty())return false
        // Keep short acknowledgements and ordinary repeated dialogue. Reject
        // only long decoder loops, never a blacklist of legitimate sentences.
        // The small zh/en models loop the same way (desktop probe 2026-11-23).
        if(letters.length>=12)for(size in 1..minOf(16,letters.length/4)){
            val unit=letters.take(size);var matched=size
            while(matched+size<=letters.length&&letters.regionMatches(matched,unit,0,size))matched+=size
            if(matched/size>=4&&matched>=letters.length*.9)return false
        }
        return true
    }
    // A unit of 2-16 characters repeated four or more times in a row inside an
    // otherwise real line ("五十円は五十円は…", "855-855-…") is a decoder loop.
    private val loop=Regex("""(.{2,16}?)\1{3,}""")
    // Japanese breath/moan chunk between spaces (ああ, うん, ふぅー, はぁ...). Words such
    // as はい, いい, いいえ, ええ, わあ stay: い, え, わ and a bare は are not listed.
    private val interjection=Regex("""^(?:[あぁうぅおぉんっーふアァウゥオォンッフ〜~…、。！!？?]|は[ぁー]|ハ[ァー])+$""")
    /** Whole-line loops are dropped; a loop inside a real line keeps one copy.
     * Japanese also drops breath-only chunks and lines faster than any speech. */
    fun clean(cue: Cue,language: String): Cue? {
        if(!accept(cue,language))return null
        var text=cue.text.replace(loop,"$1").trim()
        val spoken=if(language=="auto")cue.language.ifEmpty{"auto"} else ""
        if(language=="ja" || spoken=="ja"){
            text=text.split(Regex("""\s+""")).filter{it.isNotEmpty()&&!interjection.matches(it)}.joinToString(" ")
            // Above 12 characters per second is decoder garbage, not dialogue.
            if(text.count{it.isLetterOrDigit()}>12*maxOf(.5,cue.end-cue.start))return null
        }
        if(text.isEmpty())return null
        return if(text==cue.text && spoken==cue.language)cue else cue.copy(text=text,language=spoken)
    }
    /** The lines of a live stream (LiveCaptionNative.recognize), cleaned like those of films. */
    fun live(stretches: JSONArray,language: String): List<String> = (0 until stretches.length()).mapNotNull { index ->
        val stretch=stretches.getJSONObject(index)
        heard(Cue(0.0,stretch.getDouble("seconds"),stretch.getString("text").trim()),language)?.text
    }
    /** A line of the headset's small recognizer: it writes every stretch as if more came before, but each begins a
     * sentence. Turkish and Azerbaijani have a capital i of their own. */
    fun heard(cue: Cue,language: String): Cue? {
        val first=cue.text.indexOfFirst {it.isLetterOrDigit()}
        return clean(if(first<0)cue else cue.copy(text=cue.text.replaceRange(first,first+1,
            cue.text[first].titlecase(java.util.Locale.forLanguageTag(language)))),language)
    }
    fun failureState(stage: String, upstream: PlaybackFailure?): String = when {
        stage !in setOf("audio_open", "recognition") -> "listening_error"
        upstream?.sourceCode in setOf("cdn_connections_limited", "cdn_rate_limited") || upstream?.httpStatus in setOf(429,503) -> "source_busy"
        upstream != null -> "source_error"
        stage == "audio_open" -> "audio_error"
        else -> "listening_error"
    }
    /** media: the per-file settings key (sha256 hex) or empty; persist: the per-file
     * settings policy allows storing recognized text for this video. */
    data class Config(val enabled: Boolean=false,val language: String="ja",val lead: Int=12,val target: String="",
                      val media: String="",val persist: Boolean=false,val network: Boolean=true,
                      val backend: String=ListeningModels.BUILTIN,val request: Long=0,
                      val service: String="",val stand: String="") {
        /** The viewer's computer recognizes; [stand] is the headset's own model for when it does not answer, or empty. */
        val remote get()=backend==ListeningModels.REMOTE
        /** What has to be loaded again when it changes. */
        val engine get()=if(remote)"$backend:$language:$service:$stand" else "$backend:$language"
        /** Seconds to read ahead: whole pieces have to be sent and answered before they are due. */
        val ahead get()=if(remote)maxOf(25,lead+12) else lead
        val translation get()=target.isNotEmpty() && target!=language && !(language=="zh"&&target=="zh-Hans")
        companion object {
            fun parse(value: String): Config {
                require(value.length<=1024)
                val j=JSONObject(value)
                val backend=j.optString("backend",ListeningModels.BUILTIN)
                require(j.get("enabled") is Boolean && ListeningModels.supports(backend,j.getString("language")))
                val lead=j.getDouble("lead");require(lead in setOf(8.0,12.0,20.0))
                val target=j.optString("target","");require(target.length<=16&&target.all {it.isLetter()||it=='-'})
                val service=j.optString("service");require(service.matches(Regex("[0-9a-f]{0,64}")))
                val stand=j.optString("stand");require(stand.isEmpty()||stand!=ListeningModels.REMOTE&&ListeningModels.supports(stand,j.getString("language")))
                val media=j.optString("media","");require(media.isEmpty()||media.matches(Regex("[0-9a-f]{64}")))
                return Config(j.getBoolean("enabled"),j.getString("language"),lead.toInt(),target,
                    media,j.optBoolean("persist",false)&&media.isNotEmpty(),j.optBoolean("network",true),backend,j.optLong("request"),service,stand)
            }
        }
    }
    data class Cue(val start: Double,val end: Double,val text: String,val language: String="") {
        fun sameTarget(target: String) = language.isNotEmpty() && (language==target || language=="zh" && target=="zh-Hans")
        val key get()="$start:$end:$text"
        fun json()=JSONObject().put("start",start).put("end",end).put("text",text).also{if(language.isNotEmpty())it.put("language",language)}
        companion object {
            fun parse(j: JSONObject): Cue? {
                val a=j.optDouble("start");val b=j.optDouble("end");val text=j.optString("text").trim()
                if(!a.isFinite()||!b.isFinite()||a<0||b<=a||b-a>15||text.isEmpty()||text.length>1000)return null
                return Cue(a,b,text,j.optString("language").takeIf{ListeningModels.names(it)}.orEmpty())
            }
        }
    }
    fun horizon(position: Double,speed: Double,lead: Int)=position+lead*speed.coerceIn(1.0,3.0)
    fun workHorizon(anchor: Double,position: Double,holding: Boolean,speed: Double,lead: Int)=
        horizon(if(holding)maxOf(anchor,position) else position,speed,lead)
    fun visible(cue: Cue,position: Double)=position>=cue.start&&position<cue.end
    /** Recognition behind the audible clock only produces cues that can never show.
     * A forward seek may settle after the anchor was taken from the pre-seek clock. */
    fun behind(through: Double,position: Double)=position>through+5.0
    fun retain(cues: Collection<Cue>,position: Double)=cues.filter {it.end>position-.25&&it.start<position+65}.sortedBy {it.start}.take(64)
}
