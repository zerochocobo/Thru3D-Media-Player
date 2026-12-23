package org.vrpassthroughplayer.plugin

import android.content.ContentUris
import android.content.Context
import android.os.Handler
import android.os.HandlerThread
import android.os.SystemClock
import android.provider.MediaStore
import android.util.Log
import java.util.concurrent.Executor
import kotlin.math.roundToInt
import org.json.JSONArray
import org.json.JSONObject

/** The video half of the spatial camera: one open camera, any number of clips.
 * Status fields shared with PhotoSession keep their names, so the panel reads both. */
internal class SpatialClipSession(private val context: Context, private val request: SpatialClipRequest,
    private val sound: Sound, io: Executor, private val clips: MutableList<SpatialClipRecorder.Clip>,
    private val source: (SpatialClipSource.Host) -> SpatialClipSource, private val external: Boolean) : SpatialClipSource.Host {
    /** NONE: this package never asks for a microphone. DENIED: the user said no. */
    enum class Sound { NONE, OFF, DENIED, ON }

    private val thread = HandlerThread("SpatialClip")
    override lateinit var handler: Handler
        private set
    override val gl = SpatialClipGl(external)
    private var camera: SpatialClipSource? = null // GL thread
    private var recorder: SpatialClipRecorder? = null // GL thread
    private var ended = false // GL thread
    private var lastPair = 0L // GL thread
    private var counted = 0 // GL thread
    private var countedFrom = 0L // GL thread
    @Volatile private var mode: SpatialClipSource.Mode? = null
    @Volatile private var problem: Pair<String,String>? = null
    @Volatile private var measured = 0.0
    @Volatile private var stopped = false
    /** The cameras are free again. */
    @Volatile var released = false
        private set
    @Volatile private var folder: List<Pair<String,String>> = emptyList()

    // Guarded by this. The recorder reports back from its saving thread.
    private var recording = false
    private var saving = 0
    private var accepted = 0
    private var saved = 0
    private var notice = ""
    private var elapsed: SpatialClipRecorder? = null

    init {
        io.execute {
            val known = synchronized(clips) { clips.toList() }
            runCatching { gallery() }.onSuccess { found ->
                folder = found
                // Clips deleted in the player since.
                val left = found.mapTo(HashSet()) { it.first }
                synchronized(clips) { clips.removeAll { it in known && it.uri !in left } }
            }
        }
    }

    fun start() {
        thread.start()
        handler = Handler(thread.looper)
        handler.post {
            try {
                gl.open()
                // Known before it opens, so that a failure halfway closes what is open already.
                val opening = source(this)
                camera = opening
                opening.open()
                lastPair = SystemClock.elapsedRealtime()
                handler.postDelayed(watchdog,1000)
            } catch (_: SecurityException) { fail("denied","permission") }
            catch (_: LinkageError) { fail("unsupported","camera") }
            catch (e: Exception) {
                Log.w(SpatialClipSource.TAG,"Video camera failed ${e.javaClass.simpleName} ${e.message?.take(120)}")
                fail("error","camera")
            }
        }
    }

    private val watchdog = object : Runnable {
        override fun run() {
            if (ended) return
            // A camera takes longer to start than it may pause between two pictures.
            val patience = if (measured > 0) 4000 else 10_000
            if (SystemClock.elapsedRealtime()-lastPair > patience) return fail("error","frames")
            if (recorder?.full == true) finishClip()
            handler.postDelayed(this,1000)
        }
    }

    override fun ready(mode: SpatialClipSource.Mode) {
        if (ended) return
        this.mode = mode
        Log.i(SpatialClipSource.TAG,"Video camera ready ${mode.w}x${mode.h} fps=${mode.fps} asked=${request.w}x${request.h}@${request.fps} rates=${mode.rates}")
    }

    override fun pair(timeNs: Long) {
        if (ended) return
        val now = SystemClock.elapsedRealtime()
        lastPair = now
        counted++
        if (countedFrom == 0L) {
            countedFrom = now
            counted = 0
        } else if (now-countedFrom >= 2000) {
            measured = counted*1000.0/(now-countedFrom)
            countedFrom = now
            counted = 0
        }
        val clip = recorder ?: return
        try { clip.frame(timeNs) }
        catch (e: Exception) {
            Log.w(SpatialClipSource.TAG,"Clip drawing failed ${e.javaClass.simpleName} ${e.message?.take(120)}")
            finishClip()
            return
        }
        if (clip.full) finishClip()
    }

    override fun fail(state: String, detail: String) {
        if (ended) return
        problem = state to detail
        Log.w(SpatialClipSource.TAG,"Video camera state=$state detail=$detail")
        release()
    }

    @Synchronized fun record(json: String): Boolean {
        val current = mode ?: return false
        if (stopped || problem != null || recording || saving > 0) return false
        if (SpatialClipRecorder.free() < SpatialClipRecorder.MIN_FREE) {
            notice = "storage"
            return false
        }
        val options = JSONObject(json)
        val warps = if (current.finder == null) Array(2) { SpatialClipPlan.PLAIN }
            else options.getJSONArray("configs").let { list -> Array(2) { SpatialClipPlan.warp(list.getJSONObject(it)) } }
        val clip = SpatialClipRecorder(context,gl,warps,current.w,current.h,current.fps,
            sound == Sound.ON && options.optBoolean("sound",true)) { result ->
            synchronized(this) {
                saving--
                notice = result.problem
                result.clip?.let {
                    saved++
                    synchronized(clips) {
                        clips.add(0,it)
                        if (clips.size > 24) clips.removeAt(clips.lastIndex)
                    }
                }
            }
        }
        recording = true
        accepted++
        notice = ""
        elapsed = clip
        if (!handler.post {
            if (ended) {
                synchronized(this) { recording = false }
                return@post
            }
            recorder = clip
            synchronized(this) { saving++ }
            clip.begin()
        }) {
            recording = false
            return false
        }
        return true
    }

    @Synchronized fun finish(): Boolean {
        if (!recording) return false
        accepted++
        return handler.post { finishClip() }
    }

    private fun finishClip() {
        val clip = recorder ?: return
        recorder = null
        synchronized(this) { recording = false }
        clip.finish()
    }

    private fun release() {
        if (ended) return
        ended = true
        handler.removeCallbacks(watchdog)
        // End the clip on what the camera has delivered. It is saved in the background.
        finishClip()
        runCatching { camera?.close() }
        runCatching { gl.close() }
        released = true
        // A camera that was still opening reports here and is closed then.
        handler.postDelayed({ thread.quitSafely() },3000)
    }

    fun stop() {
        stopped = true
        handler.post { release() }
    }

    fun thumbnail() = synchronized(clips) { clips.firstOrNull()?.thumbnail } ?: ByteArray(0)

    private fun gallery(): List<Pair<String,String>> {
        val collection = MediaStore.Video.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
        val columns = arrayOf(MediaStore.Video.Media._ID,MediaStore.Video.Media.DISPLAY_NAME)
        val found = mutableListOf<Pair<String,String>>()
        context.contentResolver.query(collection,columns,
            "${MediaStore.Video.Media.RELATIVE_PATH}=? AND ${MediaStore.Video.Media.IS_PENDING}=0",
            arrayOf("${SpatialClipRecorder.DIRECTORY}/"),
            "${MediaStore.Video.Media.DATE_ADDED} DESC, ${MediaStore.Video.Media._ID} DESC")?.use { cursor ->
            while (cursor.moveToNext()) {
                val name = cursor.getString(1) ?: continue
                if (SpatialClipPlan.ours(name)) found.add(ContentUris.withAppendedId(collection,cursor.getLong(0)).toString() to name)
            }
        }
        return found
    }

    fun files(): String {
        val fresh = synchronized(clips) { clips.map { it.uri to it.name } }
        val result = JSONArray()
        for ((uri,name) in (fresh+folder).distinctBy { it.first })
            result.put(JSONObject().put("uri",uri).put("title",name).put("kind","video"))
        return result.toString()
    }

    @Synchronized fun status(): String {
        problem?.let { (state,detail) -> return JSONObject().put("state",state).put("stereo",true).put("detail",detail).toString() }
        val current = mode ?: return """{"state":"starting","stereo":true}"""
        val latest = synchronized(clips) { clips.firstOrNull() }
        return JSONObject().put("state","ready").put("stereo",true).put("studio",true).put("video",true)
            .put("direct_photo",current.finder == null).put("finder",current.finder)
            .put("eye_width",current.w).put("eye_height",current.h).put("fps",current.fps)
            .put("sizes",SpatialClipPlan.list(current.sizes)).put("rates",JSONArray(current.rates))
            .put("sound",sound.name.lowercase()).put("measured_fps",(measured*10).roundToInt()/10.0)
            .put("recording",recording).put("elapsed_ms",if (recording) elapsed?.elapsedMs ?: 0L else 0L)
            .put("exposing",false).put("accepted",accepted).put("saved_count",saved).put("pending",if (recording) 0 else saving)
            .put("limit",1).put("failed",0).put("notice",notice).put("recent",0).put("editing",false).put("issue","")
            .put("rendering",false).put("revision",0)
            .put("latest",latest?.let { JSONObject().put("path",it.uri).put("name",it.name).put("layout",1)
                .put("aspect",it.aspect).put("duration_ms",it.durationMs) }).toString()
    }
}
